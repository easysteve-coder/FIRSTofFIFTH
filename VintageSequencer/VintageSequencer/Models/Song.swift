import Foundation
import Combine

// MARK: - Song (v1.14.0)
//
// Eine Folge von Szenen über allen Patterns. Szene = Pattern + Länge in Takten (Taktart des
// Projekts, v1.18.12; 4/4 = 96 Pulse je Takt). Wertetyp; Änderungen laufen über `SequencerEngine.setSongUndoable`.
// Persistiert als optionaler Preset-Schlüssel `song`.

/// Phase eines Clips (v1.20.165, Konzept „Zyklischer Clip“): wo der Zyklus einer Spur steht,
/// wenn ihr Clip beginnt.
enum ClipPhase: String, Codable, CaseIterable {
    /// Ab Clip: der Zyklus beginnt am Clipanfang.
    case clip
    /// Durchlaufend: der Zyklus rechnet ab Takt 1 des Stücks.
    case continuous
    /// Fortsetzen: der Zyklus läuft ab dem Beginn der Kette lückenloser Clips dieser Zeile weiter.
    case resume
}

/// Abweichung einer Zeile in einem Abschnitt (v1.20.165): andere Quelle als das Pattern des Abschnitts.
///
/// Seit R1a (v1.20.353) gespeichert als Liste von Regionen (`regions`); leere Liste = die Zeile schweigt ausdrücklich,
/// mit der Phase, die eine spätere Quelle wieder bekommt (`silentPhase`, Codex 91-2). Bis R1b entstehen nur Zellen in der
/// alten Form (eine Quelle, eine Phase, keine Schnitte); `pattern`/`phase`/`spans` sind deren Sicht. Zellen in alter Form
/// werden in den alten Schlüsseln geschrieben, damit ältere Versionen sie lesen (Codex 91-1).
struct SongRowCell: Equatable {
    var row: UUID
    var regions: [RowRegion]
    var silentPhase: ClipPhase? = nil

    init(row: UUID, regions: [RowRegion], silentPhase: ClipPhase? = nil) {
        self.row = row; self.regions = regions; self.silentPhase = regions.isEmpty ? silentPhase : nil
    }

    /// Alte Form: `pattern` −1 = still; `spans` nil = ganzer Abschnitt (mitlaufendes Ende).
    init(row: UUID, pattern: Int, phase: ClipPhase? = nil, spans: [BarSpan]? = nil) {
        self.row = row
        if pattern < 0 { regions = []; silentPhase = phase; return }
        regions = Self.regions(pattern, phase, spans)
        if regions.isEmpty { silentPhase = phase }
    }

    private static func regions(_ p: Int, _ phase: ClipPhase?, _ spans: [BarSpan]?) -> [RowRegion] {
        guard let spans else { return [RowRegion(pattern: p, from: 0, to: nil, phase: phase)] }
        return spans.map { RowRegion(pattern: p, from: $0.from, to: $0.to, phase: phase) }
    }

    /// Die Zelle passt in die alte Form: eine Quelle, eine Phase, keine Schnitte; mitlaufendes Ende nur als ganze Zelle.
    var isLegacyShaped: Bool {
        guard let f = regions.first else { return true }
        if regions.count == 1, f.from == 0, f.to == nil { return !f.cut }
        return regions.allSatisfy { $0.pattern == f.pattern && $0.phase == f.phase && !$0.cut && $0.to != nil }
    }

    /// Quelle (alte Sicht): −1 = still.
    var pattern: Int {
        get { regions.first?.pattern ?? -1 }
        set {
            if newValue < 0 { if !regions.isEmpty { silentPhase = phase; regions = [] }; return }
            if regions.isEmpty { regions = [RowRegion(pattern: newValue, from: 0, to: nil, phase: silentPhase)]; silentPhase = nil }
            else { for i in regions.indices { regions[i].pattern = newValue } }
        }
    }

    /// Phase (alte Sicht): die der Regionen, bei Stille die aufbewahrte.
    var phase: ClipPhase? {
        get { regions.isEmpty ? silentPhase : regions[0].phase }
        set {
            if regions.isEmpty { silentPhase = newValue } else { for i in regions.indices { regions[i].phase = newValue } }
        }
    }

    /// Bereiche (alte Sicht): nil = ganzer Abschnitt. Setzen in der alten Form; leer → still mit aufbewahrter Phase.
    var spans: [BarSpan]? {
        get {
            guard let f = regions.first else { return nil }
            if regions.count == 1, f.from == 0, f.to == nil { return nil }
            return regions.map { BarSpan(from: $0.from, to: $0.to ?? $0.from) }
        }
        set {
            guard let p = regions.first?.pattern else { return }
            let ph = phase
            regions = Self.regions(p, ph, newValue)
            if regions.isEmpty { silentPhase = ph }
        }
    }

    /// Die Zelle teilt den Abschnitt (R1b): mehr als eine ganze, ungeschnittene Quelle — Bereiche, mehrere Quellen oder ein
    /// Schnitt am Anfang. Ein solcher Abschnitt verschmilzt nie mit Nachbarn (`Song.windowsRepeat`), jeder Durchgang hat
    /// seine eigene Wechselkante; ein Vollschnitt braucht sie, damit der Neustart der Spur ausgewertet wird (Codex 91-4).
    var splitsSection: Bool {
        guard let f = regions.first else { return false }
        return !(regions.count == 1 && f.from == 0 && f.to == nil && !f.cut)
    }

    /// Alle Quellen der Zelle in Reihenfolge ihres ersten Einsatzes (R1b).
    var sources: [Int] {
        var out: [Int] = []
        for r in regions where !out.contains(r.pattern) { out.append(r.pattern) }
        return out
    }

    /// Bereiche in Takten, nil = ganzer Abschnitt (nach `Song.clamp` gültig).
    var windows: [Range<Int>]? {
        guard pattern >= 0, let spans, !spans.isEmpty else { return nil }
        let r = spans.compactMap { $0.to > $0.from ? $0.from..<$0.to : nil }
        return r.isEmpty ? nil : r
    }
}

/// Region einer Zeile im Abschnitt (R1a): Quelle `pattern`, Takte [from, to) ab Abschnittsanfang; `to` nil = bis zum
/// Abschnittsende (folgt einer Längenänderung). `phase` nil = wie Stück. `cut`: beginnt einen eigenen Clip, auch nach
/// einem lückenlosen Vorgänger derselben Spur (wirkt ab R1b).
struct RowRegion: Codable, Equatable, Hashable {
    var pattern: Int
    var from: Int
    var to: Int?
    var phase: ClipPhase?
    var cut: Bool = false

    enum CodingKeys: String, CodingKey { case pattern, from, to, phase, cut }
    init(pattern: Int, from: Int, to: Int?, phase: ClipPhase?, cut: Bool = false) {
        self.pattern = pattern; self.from = from; self.to = to; self.phase = phase; self.cut = cut
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pattern = try c.decode(Int.self, forKey: .pattern)
        from = try c.decode(Int.self, forKey: .from)
        to = try c.decodeIfPresent(Int.self, forKey: .to)
        phase = try c.decodeIfPresent(ClipPhase.self, forKey: .phase)   // unbekannte Phase: Fehler, kein Raten
        cut = try c.decodeIfPresent(Bool.self, forKey: .cut) ?? false
        guard pattern >= 0, from >= 0, to.map({ $0 > from }) ?? true else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "invalid region"))
        }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(pattern, forKey: .pattern)
        try c.encode(from, forKey: .from)
        try c.encodeIfPresent(to, forKey: .to)
        try c.encodeIfPresent(phase, forKey: .phase)
        if cut { try c.encode(cut, forKey: .cut) }
    }
}

extension SongRowCell: Codable {
    enum CodingKeys: String, CodingKey { case row, pattern, phase, spans, regions, silent }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let row = try c.decode(UUID.self, forKey: .row)
        if c.contains(.regions) {
            // Neue Form (R1a): streng — sortiert, ohne Überlappung (Codex 91-1: keine stille Ersetzung).
            let r = try c.decode([RowRegion].self, forKey: .regions)
            for (a, b) in zip(r, r.dropFirst()) {
                guard let end = a.to, end <= b.from else {
                    throw DecodingError.dataCorruptedError(forKey: .regions, in: c, debugDescription: "overlapping regions")
                }
            }
            self.init(row: row, regions: r, silentPhase: try c.decodeIfPresent(ClipPhase.self, forKey: .silent))
            return
        }
        self.init(row: row,
                  pattern: try c.decode(Int.self, forKey: .pattern),
                  phase: try c.decodeIfPresent(ClipPhase.self, forKey: .phase),
                  spans: try c.decodeIfPresent([BarSpan].self, forKey: .spans))
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(row, forKey: .row)
        if isLegacyShaped {
            try c.encode(pattern, forKey: .pattern)
            try c.encodeIfPresent(phase, forKey: .phase)
            try c.encodeIfPresent(spans, forKey: .spans)
        } else {
            try c.encode(regions, forKey: .regions)
            try c.encodeIfPresent(silentPhase, forKey: .silent)
        }
    }
}

/// Bereich einer Zelle in Takten ab Abschnittsanfang, [from, to).
struct BarSpan: Codable, Equatable, Hashable {
    var from: Int
    var to: Int
}

struct SongScene: Codable, Equatable, Identifiable {
    /// Nur für die Anzeige (SwiftUI-Identität); nicht persistiert, nicht Teil der Gleichheit.
    var id = UUID()
    var pattern: Int
    var bars:    Int
    /// Abweichende Zeilen (v1.20.165), je Zeile höchstens ein Eintrag. Optionaler Schlüssel `rows`.
    var rows: [SongRowCell] = []
    /// Tempo ab diesem Abschnitt (Etappe 8a); nil = wie der vorige Abschnitt, beim ersten das Projekttempo.
    /// Optionaler Schlüssel `bpm`.
    var bpm: Double? = nil
    /// Taktart dieses Abschnitts (Lineare Basis L2b, v1.20.337); nil = die des Patterns. Die Spuren behalten ihr
    /// Raster (Taktart ihres Patterns) und laufen als Polyrhythmus gegen den Takt des Abschnitts.
    /// Optionaler Schlüssel `meter` („7/8“).
    var meter: TimeSignature? = nil
    /// Nur in der Wiedergabefassung eines Arrangements (Z2a-2b, nie gespeichert): an diesem Abschnitt beginnt ein
    /// eigenständiger Clip desselben Patterns — kein Verschmelzen mit dem Vorgänger, kein Weiterlauf der Spuren.
    var restart = false
    /// Nur in der Wiedergabefassung (Z2a-2d): Grenze innerhalb eines Clips bzw. zu einem verbundenen Clip (Taktart-,
    /// Tempopunkt). Im direkten Lauf laufen Spuren und Aufnahme ohne musikalische Neuaktivierung weiter.
    var technicalJoin = false

    static func == (a: SongScene, b: SongScene) -> Bool {
        a.pattern == b.pattern && a.bars == b.bars && a.rows == b.rows && a.bpm == b.bpm && a.meter == b.meter
            && a.restart == b.restart && a.technicalJoin == b.technicalJoin
    }

    static let bpmRange = 20.0...300.0
    /// Gültiges Szenentempo: nicht endlich → nil, sonst auf 20…300 begrenzt.
    static func validBPM(_ v: Double?) -> Double? {
        guard let v, v.isFinite else { return nil }
        return min(bpmRange.upperBound, max(bpmRange.lowerBound, v))
    }

    func cell(for row: UUID) -> SongRowCell? { rows.first { $0.row == row } }

    /// Eine Zelle belegt nur einen Teil des Abschnitts (L3a).
    /// Seit R1b auch mehrere Quellen oder ein Schnitt (`SongRowCell.splitsSection`); für Zellen in alter Form gleich.
    var hasWindows: Bool { rows.contains { $0.splitsSection } }

    static let barOptions = [1, 2, 3, 4, 6, 8, 12, 16, 24, 32, 48, 64]
    static let barRange   = 1...64

    /// Stiller Abschnitt (Zeitachse Z1a, v1.20.388): kein Pattern klingt, Zeit, lineare Spuren, Automation und Klick
    /// laufen weiter. Nur in der abgeleiteten Wiedergabefassung (`Song.withTail`), nie im gespeicherten Modell.
    static let silentPattern = -1
    /// Feste Kennung des Nachlaufs: Karten der Sitzung (`SessionTempi`) und Vergleiche sehen dieselbe Szene.
    static let tailID = UUID(uuidString: "00000000-0000-0000-0000-00000000F0F0")!
    var isSilent: Bool { pattern < 0 }
}

struct Song: Codable, Equatable {
    var scenes:  [SongScene] = []
    /// Song-Modus: beim Start spielt die Engine die Szenenfolge statt eines Patterns.
    var enabled: Bool = false
    /// Am Ende von vorn (true) oder anhalten (false).
    var loops:   Bool = true
    /// Cycle-Bereich im Arrangement (v1.20.164): Takte [startBar, endBar), 0-basiert, in den
    /// Taktarten der Abschnitte. Ist er an, springt die Wiedergabe am Ende auf seinen Anfang.
    /// Optionaler Presetschlüssel `cycle`.
    var cycle:   SongCycle? = nil
    /// Phase neuer Clips (v1.20.165, Entscheidung 1: wählbar, ab Werk „Ab Clip“). Gilt für jeden
    /// Clip ohne eigene Phase. Optionaler Presetschlüssel `phase`.
    var phase:   ClipPhase = .clip

    static let maxScenes = 64
    /// Obergrenze des Cycle-Endes in Takten (Datei, Bedienung).
    static let maxCycleBar = Int(Int32.max)       // so weit wie der längste Nachlauf (Codex 110-7)
    /// Pulse je 4/4-Takt; die tatsächliche Länge kommt seit v1.18.12 aus der Taktart
    /// (`TimeSignature.pulsesPerBar`).
    static let pulsesPerBar = 96

    /// Spielbar: eingeschaltet und mindestens eine Szene.
    var isActive: Bool { enabled && !scenes.isEmpty }

    /// Wiedergabefassung mit stillem Nachlauf (Zeitachse Z1a): reicht der lineare Inhalt (`contentEnd`, Pulse des Stücks)
    /// über die Abschnitte hinaus, folgt ein stiller Abschnitt bis zum Taktstrich nach dem Inhaltsende, in der Taktart
    /// `meter` (die des letzten Abschnitts bzw. des Projekts). Ohne Abschnitte spielt das Stück einmal durch (wie in
    /// Logic); mit Abschnitten gilt deren Schleife weiter. Nie speichern: `isSilent`-Szenen gibt es nur hier.
    func withTail(contentEnd: Double, scenesEnd: Int, meter: TimeSignature) -> Song {
        // Rundung der Frame→Puls-Umrechnung (Audio, das genau am Abschnittsende aufhört) ergibt keinen Nachlauf.
        // Ohne Abschnitte zählt jeder positive Inhalt (Codex 109-4).
        let tol = scenesEnd > 0 ? Self.tailTolerance : 0
        guard enabled, contentEnd.isFinite, contentEnd > Double(scenesEnd) + tol else { return self }
        let ppb = max(1, meter.pulsesPerBar)
        let maxBars = (Self.maxTailPulses / Double(ppb)).rounded(.up)      // jede gültige Lage samt Dauer (Codex 111-5)
        let bars = Int(min(maxBars, ((contentEnd - Double(scenesEnd) - tol) / Double(ppb)).rounded(.up)))
        guard bars >= 1 else { return self }
        var s = self
        if s.scenes.isEmpty { s.loops = false }
        s.scenes.append(SongScene(id: SongScene.tailID, pattern: SongScene.silentPattern, bars: bars, meter: meter))
        return s
    }

    /// Um höchstens einen MIDI-Tick darf Inhalt über die Abschnitte reichen, ohne einen Nachlauf zu erzeugen (Rundung der
    /// Frame→Puls-Umrechnung, Audio, das am Abschnittsende aufhört).
    static let tailTolerance = 1.0 / Double(MIDITime.ticksPerPulse)
    /// Weiteste Lage des Nachlaufs: größte Startlage einer Region (2^31 Pulse) plus reichlich Dauer.
    static let maxTailPulses = Double(1 << 40)

    /// Gespeicherte Form: ohne stille Abschnitte der Wiedergabefassung (Schutz der Schreibwege).
    var withoutSilent: Song {
        guard scenes.contains(where: \.isSilent) else { return self }
        var s = self
        s.scenes.removeAll(where: \.isSilent)
        return s
    }

    /// Der Song, wie er klingt, wenn Szenentempi nicht wirken (Freischaltung aus oder externe Clock): ohne Tempi —
    /// kein Wechsel allein wegen des Tempos (Codex 43).
    var withoutTempi: Song {
        guard scenes.contains(where: { $0.bpm != nil }) else { return self }
        var s = self
        for i in s.scenes.indices { s.scenes[i].bpm = nil }
        return s
    }

    /// Wirksames Tempo der Szene `i` (Etappe 8a): letztes gesetztes Tempo bis einschließlich `i` in Song-Reihenfolge,
    /// unabhängig von Sprung oder Loop; 0 = Projekttempo.
    func tempo(at i: Int) -> Double {
        guard scenes.indices.contains(i) else { return 0 }
        for j in stride(from: i, through: 0, by: -1) { if let b = scenes[j].bpm { return b } }
        return 0
    }

    /// Lauf ab Szene `start`, während Pattern `playing` klingt: die Startszene zählt immer,
    /// danach jede direkt folgende Szene mit demselben Pattern — dort ist kein Wechsel nötig.
    /// Mit `loops` läuft der Lauf über das Ende hinweg (höchstens einmal rundum). Liefert die
    /// Länge in Takten und die Szene, auf die gewechselt wird: `.scene(i)`, `.end` (Songende,
    /// anhalten) oder `.never` (Loop, alle Szenen spielen `playing`).
    enum RunEnd: Equatable { case scene(Int), end, never }
    func run(from start: Int, playing: Int) -> (bars: Int, then: RunEnd) {
        guard scenes.indices.contains(start) else { return (0, .end) }
        var bars = scenes[start].bars, count = 1, i = start
        while true {
            i += 1
            if i == scenes.count {
                guard loops else { return (bars, .end) }
                i = 0
            }
            if count == scenes.count {   // einmal rundum, zurück bei `start`
                // Eigenständiger Clip (Codex 116-4): jeder Umlauf steigt dort neu ein.
                if scenes[start].restart { return (bars, .scene(start)) }
                // Fensterabschnitte (L3b) wechseln auch auf sich selbst: jeder Durchgang ist ein eigener Abschnitt.
                return (bars, scenes[start].pattern == playing && !scenes[start].hasWindows ? .never : .scene(start))
            }
            // Abweichende Zeilen (v1.20.165): nur Szenen mit gleichem Inhalt verschmelzen.
            // Tempo (Etappe 8a): ein anderes wirksames Tempo ist ein Wechsel.
            guard scenes[i].pattern == playing, !scenes[i].restart, scenes[i].rows == scenes[start].rows,
                  tempo(at: i) == tempo(at: start), scenes[i].meter == scenes[start].meter,
                  windowsRepeat(i, start) else { return (bars, .scene(i)) }
            bars += scenes[i].bars; count += 1
        }
    }

    /// Fensterabschnitte (L3b, Codex 83-2) verschmelzen nie: der Tick rechnet ihre Bereiche ab dem Anfang des
    /// gespielten Abschnitts, jeder Durchgang ist ein eigener Abschnitt mit eigenem Wechsel.
    func windowsRepeat(_ i: Int, _ start: Int) -> Bool {
        !scenes[start].hasWindows && !scenes[i].hasWindows
    }

    /// Übergang auf Szene `i` von ihrer Vorgängerin (zyklisch, bei einer Szene sie selbst), den ohne Fenster kein Wechsel
    /// trennte: getrennt nur, weil Fensterabschnitte nicht verschmelzen (L3a/L3b, Codex 82-1). Er gilt als Weiterlauf, auch
    /// über die Songnaht — wie ganze Spuren in einem verschmolzenen Lauf.
    func windowSplit(_ i: Int) -> Bool {
        guard scenes.indices.contains(i) else { return false }
        let p = (i + scenes.count - 1) % scenes.count
        guard i > 0 || loops, !scenes[i].restart else { return false }
        return scenes[i].pattern == scenes[p].pattern && scenes[i].rows == scenes[p].rows
            && tempo(at: i) == tempo(at: p) && scenes[i].meter == scenes[p].meter && !windowsRepeat(i, p)
    }

    /// Ein Abschnitt hat Fenster (L3a).
    var hasWindows: Bool { scenes.contains { $0.hasWindows } }

    /// Laufaufteilung (Codex 88-1): je Szene, ob sie mit ihrer Vorgängerin (zyklisch) ohne Wechsel weiterläuft — dieselbe
    /// Regel wie `run`. Ändert eine Bearbeitung sie im Lauf, kann eine schon vergangene Wechselkante entstehen.
    var runJoins: [Bool] {
        scenes.indices.map { i in
            let p = (i + scenes.count - 1) % scenes.count
            guard i > 0 || loops, scenes.count > 1 || !scenes[i].hasWindows, !scenes[i].restart else { return false }
            return scenes[i].pattern == scenes[p].pattern && scenes[i].rows == scenes[p].rows
                && tempo(at: i) == tempo(at: p) && scenes[i].meter == scenes[p].meter && windowsRepeat(i, p)
        }
    }

    /// Bereiche (L3b): auf 0 ≤ from < to ≤ Takte begrenzt, sortiert, überlappende und aneinanderstoßende verschmolzen;
    /// zwischen zwei Bereichen bleibt so immer eine Lücke. Ganzer Abschnitt → nil; nichts Gültiges (alle Bereiche hinter
    /// einem gekürzten Abschnitt) → leer, die Zelle schweigt dann.
    static func clampSpans(_ spans: [BarSpan]?, bars: Int) -> [BarSpan]? {
        guard let spans else { return nil }
        var out: [BarSpan] = []
        for s in spans.map({ BarSpan(from: max(0, $0.from), to: min(bars, $0.to)) }).filter({ $0.to > $0.from })
            .sorted(by: { $0.from < $1.from }) {
            if let last = out.last, s.from <= last.to { out[out.count - 1].to = max(last.to, s.to) } else { out.append(s) }
        }
        return out == [BarSpan(from: 0, to: bars)] ? nil : out
    }

    mutating func clamp(patternCount: Int) {
        if scenes.count > Self.maxScenes { scenes.removeLast(scenes.count - Self.maxScenes) }
        for i in scenes.indices {
            scenes[i].pattern = max(0, min(patternCount - 1, scenes[i].pattern))
            scenes[i].bars    = max(SongScene.barRange.lowerBound,
                                    min(SongScene.barRange.upperBound, scenes[i].bars))
            scenes[i].bpm     = SongScene.validBPM(scenes[i].bpm)
            var seen = Set<UUID>()
            scenes[i].rows = scenes[i].rows.filter { seen.insert($0.row).inserted }.map {
                var c = $0
                // Zellen in neuer Form (R1a): Regionen einzeln begrenzen, nie verschmelzen (Schnitte bleiben).
                if !c.isLegacyShaped {
                    let bars = scenes[i].bars
                    c.regions = c.regions.compactMap { r in
                        var r = r
                        r.pattern = min(patternCount - 1, r.pattern)
                        r.from = max(0, r.from)
                        if let t = r.to { r.to = min(bars, t) }
                        return r.from < (r.to ?? bars) ? r : nil
                    }
                    if c.regions.isEmpty { c.silentPhase = $0.regions.first?.phase }
                    return c
                }
                c.pattern = c.pattern < 0 ? -1 : min(patternCount - 1, c.pattern)
                // Fehlender Schlüssel = ganzer Abschnitt; eine leere oder ungültige Liste = still (Codex 84-3).
                c.spans = c.pattern < 0 ? nil : Self.clampSpans(c.spans, bars: scenes[i].bars)
                if c.spans?.isEmpty == true { c.pattern = -1; c.spans = nil }
                return c
            }
        }
        // Cycle auch über den Abschnitten hinaus, im Nachlauf der Zeitachse (Z1a, Codex 109-3): nur gültig geordnet; die
        // Wiedergabe begrenzt ihn auf die Länge ihrer Fassung (`ArrangementLayout.cyclePulses`).
        if let c = cycle {
            let start = max(0, min(c.startBar, Self.maxCycleBar - 1))
            let end = min(Self.maxCycleBar, max(start + 1, c.endBar))
            cycle = SongCycle(startBar: start, endBar: end, enabled: c.enabled)
        }
    }
}

extension SongScene {
    enum CodingKeys: String, CodingKey { case pattern, bars, rows, bpm, meter }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(pattern: try c.decode(Int.self, forKey: .pattern),
                  bars:    try c.decode(Int.self, forKey: .bars),
                  rows:    try Self.decodeRows(c),
                  bpm:     SongScene.validBPM(try? c.decodeIfPresent(Double.self, forKey: .bpm)),
                  meter:   (try? c.decodeIfPresent(TimeSignature.self, forKey: .meter)) ?? nil)
    }
    /// Zeilen: in alter Form tolerant wie bisher (fehlerhaft = keine Abweichung); enthält die Liste Regionen, ist ein
    /// Fehler ein Fehler der Datei (Codex 91-1: keine Rückkehr zur Füllung).
    private static func decodeRows(_ c: KeyedDecodingContainer<CodingKeys>) throws -> [SongRowCell] {
        do { return try c.decodeIfPresent([SongRowCell].self, forKey: .rows) ?? [] } catch {
            struct Probe: Decodable {
                let has: Bool
                enum K: String, CodingKey { case regions }
                init(from d: Decoder) throws { has = (try? d.container(keyedBy: K.self))?.contains(.regions) ?? false }
            }
            if let probes = try? c.decode([Probe].self, forKey: .rows), probes.contains(where: \.has) { throw error }
            return []
        }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(pattern, forKey: .pattern)
        try c.encode(bars,    forKey: .bars)
        if !rows.isEmpty { try c.encode(rows, forKey: .rows) }
        if let bpm { try c.encode(bpm, forKey: .bpm) }
        if let meter { try c.encode(meter, forKey: .meter) }
    }
}

extension Song {
    enum CodingKeys: String, CodingKey { case scenes, enabled, loops, cycle, phase }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Neue Form (R1a, Codex 91-1): `scenes` als Objekt mit Version; ältere Programmversionen lehnen die ganze Datei
        // ab, statt Regionen still zu verlieren. Unbekannte neuere Version: ebenso Fehler, nie Teilübernahme.
        if let wrapped = try? c.decode(VersionedScenes.self, forKey: .scenes) {
            guard wrapped.v <= VersionedScenes.current else {
                throw DecodingError.dataCorruptedError(forKey: .scenes, in: c,
                                                       debugDescription: "song format \(wrapped.v) is newer than this version")
            }
            scenes = wrapped.list
        } else if (try? c.decode(VersionProbe.self, forKey: .scenes)) != nil {
            // Ein Objekt, dessen Liste nicht lesbar ist: den eigentlichen Fehler melden.
            scenes = try c.decode(VersionedScenes.self, forKey: .scenes).list
        } else {
            // Alte Liste: Regionen gibt es dort nicht (Codex 92-1) — ein Schlüssel `regions` ist ein Dateifehler.
            if let probe = try? c.decodeIfPresent([SceneRegionsProbe].self, forKey: .scenes), probe.contains(where: \.has) {
                throw DecodingError.dataCorruptedError(forKey: .scenes, in: c, debugDescription: "regions outside song format 2")
            }
            scenes = try c.decodeIfPresent([SongScene].self, forKey: .scenes) ?? []
        }
        // Zellen in neuer Form lesen seit R1d (v1.20.359); ihre Belegung prüft das Laden des Projekts
        // (`SequencerEngine.songRegionViolation`), bevor etwas ersetzt wird.
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        loops   = try c.decodeIfPresent(Bool.self, forKey: .loops) ?? true
        cycle   = try? c.decodeIfPresent(SongCycle.self, forKey: .cycle)   // fehlerhaft = kein Cycle
        phase   = (try? c.decodeIfPresent(ClipPhase.self, forKey: .phase)) ?? .clip
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        // Alte Form, solange jede Zelle hineinpasst; sonst die versionierte (ältere Versionen öffnen sie nicht).
        if scenes.allSatisfy({ $0.rows.allSatisfy(\.isLegacyShaped) }) {
            try c.encode(scenes, forKey: .scenes)
        } else {
            try c.encode(VersionedScenes(v: VersionedScenes.current, list: scenes), forKey: .scenes)
        }
        try c.encode(enabled, forKey: .enabled)
        try c.encode(loops, forKey: .loops)
        try c.encodeIfPresent(cycle, forKey: .cycle)
        if phase != .clip { try c.encode(phase, forKey: .phase) }
    }
}

/// Szenenliste in der versionierten Form (R1a): ein Objekt statt einer Liste — der Decoder bis v1.20.352 erwartet eine
/// Liste und lehnt die Datei als Ganzes ab.
struct VersionedScenes: Codable {
    static let current = 2
    var v: Int
    var list: [SongScene]

    init(v: Int, list: [SongScene]) { self.v = v; self.list = list }
    enum CodingKeys: String, CodingKey { case v, list }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = try c.decode(Int.self, forKey: .v)
        // Neuere Fassung: Liste nicht lesen (ihr Inhalt kann anders aufgebaut sein); `Song` meldet den Grund.
        list = v > Self.current ? [] : try c.decode([StrictScene].self, forKey: .list).map(\.scene)
    }

    /// Szene der versionierten Form (Codex 92-2): vorhandene Zeilen streng, ein Fehler ist ein Fehler der Datei.
    private struct StrictScene: Decodable {
        let scene: SongScene
        enum K: String, CodingKey { case rows }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: K.self)
            let rows = try c.decodeIfPresent([SongRowCell].self, forKey: .rows)
            var s = try SongScene(from: decoder)
            if let rows { s.rows = rows }
            scene = s
        }
    }
}

/// Erkennt den Schlüssel `regions` in einer alten Szenenliste (Codex 92-1), tolerant gegen alles andere.
private struct SceneRegionsProbe: Decodable {
    let has: Bool
    enum K: String, CodingKey { case rows }
    struct Cell: Decodable {
        let has: Bool
        enum K: String, CodingKey { case regions }
        init(from d: Decoder) throws { has = (try? d.container(keyedBy: K.self))?.contains(.regions) ?? false }
    }
    init(from d: Decoder) throws {
        let c = try? d.container(keyedBy: K.self)
        has = (try? c?.decodeIfPresent([Cell].self, forKey: .rows))??.contains(where: \.has) ?? false
    }
}

/// Erkennt die versionierte Form, auch wenn ihre Liste fehlerhaft ist.
private struct VersionProbe: Decodable { let v: Int }

struct SongCycle: Codable, Equatable {
    var startBar: Int
    var endBar:   Int
    var enabled:  Bool
}

// MARK: - SongState

/// Isolierter UI-Zustand des Songs (@Published-Disziplin): nur die Song-Lane beobachtet ihn.
final class SongState: ObservableObject {
    @Published var song = Song()
    @Published var punch = false
    /// Szene, deren Lauf gerade spielt (Start des Laufs); nil im Stop oder ohne Song-Modus.
    @Published var playingScene: Int? = nil
    /// Startposition im Arrangement (v1.20.164): Takt (0-basiert), ab dem Play den Song spielt.
    /// Je Fenster, nicht gespeichert; außerhalb des Stücks gilt Takt 0.
    @Published var startBar = 0
    /// Arrangement als gespeicherte Zeitachse (Z2a-3a, Codex 118 §.400): einziger Eigentümer. nil = Altmodus (Song).
    /// Geschrieben nur über `SequencerEngine.installArrangement`.
    @Published fileprivate(set) var arrangement: ArrangementModel?
    /// Zählt jede Installation (Befehle prüfen ihren erwarteten Stand).
    fileprivate(set) var arrangementRevision = 0

    /// Einziger Schreibweg: nur mit dem Beleg, den allein der Installationscode der Engine erzeugen kann (Codex 124).
    func install(_ a: ArrangementModel?, _ token: ArrangementInstallToken) {
        arrangement = a
        arrangementRevision &+= 1
    }
}

/// Tempokarte einer Sitzung (Codex 43, R43-03/04): das aufgelöste Tempo jeder Szene beim Sitzungsbeginn, nach
/// Szenenidentität. Eine im Lauf eingefügte Szene erbt das Tempo ihres Vorgängers in der Karte (Kartentempo), ihr
/// eigenes Tempo wirkt erst in der nächsten Sitzung — ebenso geänderte Tempi, Projekttempo und Reihenfolge.
struct SessionTempi: Equatable {
    let base: Double
    let byScene: [UUID: Double]

    init(song: Song, base: Double) {
        self.base = base
        var m: [UUID: Double] = [:]
        for i in song.scenes.indices {
            let t = song.tempo(at: i)
            m[song.scenes[i].id] = t > 0 ? t : base
        }
        byScene = m
    }

    /// Tempo der Szene `i` im (möglicherweise geänderten) Song: aus der Karte, sonst vom nächsten bekannten Vorgänger.
    func tempo(at i: Int, in song: Song) -> Double {
        guard song.scenes.indices.contains(i) else { return base }
        for j in stride(from: i, through: 0, by: -1) { if let t = byScene[song.scenes[j].id] { return t } }
        return base
    }
}
