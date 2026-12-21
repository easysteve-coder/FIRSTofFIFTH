import Foundation
import Combine

// MARK: - Arrangement, Etappe 1 (v1.20.163)
//
// Konzept `Docs/KONZEPT_LOOP_UND_LINEAR_2026-12-04.md`: „Ein Zyklus ist eine Region, die sich
// wiederholt.“ Etappe 1 zeigt das Stück auf einem Zeitstrahl. Der Zeitstrahl wird rein aus der
// Song-Spur und den Patterns abgeleitet und nicht gespeichert. Jede Szene ist ein Abschnitt,
// jede Spur des Szenen-Patterns ein zyklischer Clip in ihrer Zeile (`TrackData.row`).
// Folgen gleiche Patterns direkt aufeinander, läuft der Zyklus durch (wie `Song.run`): ein Clip
// über beide Abschnitte. Die Wiedergabe bleibt beim Song-Planer.

/// Isolierter UI-Zustand der Arbeitsfläche (@Published-Disziplin): nur MainView, die Umschalttasten und die
/// Step-Tastenbefehle beobachten ihn. Persistiert als optionale Presetschlüssel `view` (alt) und `layout` (v1.20.366).
final class WorkspaceState: ObservableObject {
    let barPreview = ZoomPreview()
    let heightPreview = ZoomPreview()
    /// Aufteilung des Hauptfensters (Plan A2, v1.20.366): Arrangement oben, Pattern-Editor unten, oder eins davon groß.
    enum Layout: String { case split, arrangement, pattern, mixer }
    /// Bereich, in den zuletzt geklickt wurde: Ziel der Step-Tastenbefehle und (A3) des nächsten Starts.
    enum Area { case arrangement, editor }

    @Published var layout: Layout = .split
    @Published private(set) var focus: Area = .arrangement
    /// Fokuswechsel durch Bedienung: meldet sich bei der Engine (Plan A3: Play folgt dem Fokus).
    /// Jeder Klick meldet sich, auch in denselben Bereich: so greift der Modus auch, wenn der erste Abschnitt entsteht
    /// (die Engine prüft billig und handelt nur bei Abweichung).
    func focus(_ area: Area) {
        if focus != area { focus = area }
        if dividerHasKeys { dividerHasKeys = false }   // Klick in einen Bereich nimmt dem Trenner die Tasten (Codex 101)
        onFocusChange?(area)
    }
    /// Ohne Meldung (Laden: der Modus kommt aus der Datei).
    func setFocusQuietly(_ area: Area) { if focus != area { focus = area } }
    var onFocusChange: ((Area) -> Void)?

    var showsEditor: Bool { layout == .pattern || layout == .split }

    // Der abgelöste Mixer zählt nicht als Inhalt des Hauptfensters.
    func canToggle(_ area: Area, docked: Bool) -> Bool {
        docked || layout == .split || (area == .editor ? !showsEditor : !showsArrangement)
    }

    func toggle(_ area: Area, docked: Bool) {
        guard canToggle(area, docked: docked) else { return }
        let visible = area == .editor ? showsEditor : showsArrangement
        let target: Area = visible ? (area == .editor ? .arrangement : .editor) : area
        if visible && layout != .split {
            layout = .mixer   // Play behält das letzte Ziel.
            dividerHasKeys = false
            return
        }
        layout = visible || layout == .mixer ? (target == .editor ? .pattern : .arrangement) : .split
        focus(target)
        if focus != target { layout = .split } // A3: Transport hat den Wechsel abgewiesen.
    }

    func restoreWorkArea() {
        if layout == .mixer { layout = focus == .editor ? .pattern : .arrangement }
    }
    /// Zeitstrahl sichtbar (bisherige Bedeutung von `view == arrangement`).
    var showsArrangement: Bool {
        get { layout == .split || layout == .arrangement }
        set { layout = newValue ? (layout == .pattern ? .split : layout) : .pattern }
    }
    /// Pattern-Zeilen mit aufgeklappter Automation (Plan B2); Ansichtszustand, beim Laden und bei Neu zu.
    @Published var automationOpen: Set<UUID> = []
    /// Der Trenner hat den Tastaturfokus (Codex 101): Step-Befehle ruhen, der Bereich für Play bleibt.
    @Published var dividerOwner: UUID?
    var dividerHasKeys: Bool {
        get { dividerOwner != nil }
        set { dividerOwner = newValue ? UUID() : nil }
    }
    /// Step-Befehle (Löschen, Einfügen …) wirken nur bei sichtbarem Editor mit Fokus (Codex A-9), nicht bei Tastaturfokus
    /// auf dem Trenner (Codex 101).
    var editorActive: Bool { showsEditor && (focus == .editor || layout == .pattern) && !dividerHasKeys }
    /// Befehle der Arrangement-Regionen (⌘C/⌘X/⌘V, v1.20.450): sichtbares Arrangement mit Fokus, nicht bei Tastaturfokus
    /// auf dem Trenner (Codex 164-6).
    var arrangementActive: Bool { showsArrangement && (focus == .arrangement || layout == .arrangement) && !dividerHasKeys }

    /// Flächen im Fensterraum (oben links), von der Ansicht gemeldet; nicht beobachtet. Zuordnung von Klicks (Fokus)
    /// und horizontalem Scrollen.
    var headerGripFrame: CGRect = .zero
    var arrangementFrame: CGRect = .zero
    var editorFrame: CGRect = .zero
    /// Empfänger einer laufenden Wischgeste samt Momentum, bei Gestenbeginn bestimmt (Codex 97-4).
    var lanesTakeScroll = false
    /// Horizontales Scrollen geht über dem Editor an die Lanes.
    func lanesScroll(at p: CGPoint) -> Bool { area(at: p) == .editor }
    func area(at p: CGPoint) -> Area? {
        if showsEditor, editorFrame.contains(p) { return .editor }
        if showsArrangement, !headerGripFrame.contains(p), arrangementFrame.contains(p) { return .arrangement }
        return nil
    }

    /// Anteil des Editors an der Höhe (je Rechner).
    static let fractionKey = "editorFraction"
    static let arrangementKey = "arrangement"
    static let patternKey = "pattern"
}

/// Laufender Song-Lauf für den Abspielpunkt (v1.20.164): Lauf (Szene, Puls am Szenenanfang,
/// Einstieg in Pulsen), Puls eines ausstehenden Sprungs oder Einstiegs und der Lauf davor.
struct SongRunAnchor: Equatable {
    struct Run: Equatable { var scene: Int; var startPulse: Int; var offset: Int }
    var run: Run
    var entryPulse: Int?
    var previous: Run?
}

struct ArrangementLayout: Equatable {
    struct Section: Equatable {
        let scene: Int
        let pattern: Int
        let startPulse: Int
        let pulses: Int
        /// Erster Takt (0-basiert) und Zahl der Takte in der Taktart des Patterns.
        let startBar: Int
        let bars: Int
        let pulsesPerBar: Int
        /// Taktart des Abschnitts aus der Zeitkarte (L2a, v1.20.336); in Altprojekten die des Szenen-Patterns.
        var meter: TimeSignature = .common
    }

    struct Row: Equatable, Identifiable {
        let id: UUID
        let name: String
        let colorIndex: Int
        let customColor: String?
        let kind: LaneKind
        let isAudioLoop: Bool
    }

    struct Clip: Equatable {
        let row: UUID
        /// Erste Szene des Clips; ein Clip überspannt alle direkt folgenden Abschnitte, in denen die
        /// Zeile dieselbe Spur spielt.
        let scene: Int
        let pattern: Int
        let trackID: UUID
        let startPulse: Int
        let pulses: Int
        /// Länge eines Durchlaufs der Spur in Pulsen; nil = unbekannt (Audio-Loop).
        let cyclePulses: Double?
        /// Phase des Clips und Lage im Stück, ab der sein Zyklus zählt (Striche der Durchläufe).
        let phase: ClipPhase
        let phaseOrigin: Int
        /// Der Clip beginnt mit einer abweichenden Zeile (nicht das Pattern des Abschnitts).
        let overridden: Bool
    }

    /// Klingende Zeile eines Abschnitts (v1.20.165): Quelle und wie weit ihr Zyklus am Beginn des
    /// Abschnitts schon gelaufen ist (`lead`, Pulse; 0 = beginnt hier).
    struct Cell: Equatable {
        let row: UUID
        let pattern: Int
        let trackID: UUID
        let lead: Int
        /// Bereiche im Abschnitt in Pulsen ab seinem Anfang mit der Zykluslage an ihrem Beginn (L3a/L3b); leer = ganzer
        /// Abschnitt. `lead` ist dann die des ersten Bereichs.
        var spans: [Span] = []
        /// Der erste Einsatz der Spur im Abschnitt beginnt einen eigenen Clip (R1b, `RowRegion.cut`): kein Weiterlauf aus
        /// dem vorigen Abschnitt, auch wenn dieselbe Spur dort lückenlos bis zum Ende spielte.
        var cut = false
        var windowed: Bool { !spans.isEmpty }
        /// Die Spur spielt bis zum Abschnittsende (reicht einen Weiterlauf weiter).
        func reachesEnd(_ pulses: Int) -> Bool { spans.last.map { $0.range.upperBound >= pulses } ?? true }
        /// Die Spur spielt ab dem Abschnittsanfang (kann einen Weiterlauf übernehmen).
        var startsAtZero: Bool { spans.first.map { $0.range.lowerBound == 0 } ?? true }
    }

    struct Span: Equatable, Hashable {
        let range: Range<Int>
        let lead: Int
    }

    var sections: [Section] = []
    var rows: [Row] = []
    var clips: [Clip] = []
    /// Je Abschnitt die klingenden Zeilen (gleiche Reihenfolge wie `sections`).
    var cells: [[Cell]] = []
    var totalPulses = 0
    var totalBars = 0

    /// Baut den Zeitstrahl. `fallbackPattern` liefert die Zeilen, solange der Song leer ist.
    static func build(song: Song, patterns: [Pattern], fallbackPattern: Int) -> ArrangementLayout {
        var layout = ArrangementLayout()
        // Zeit aus der Zeitkarte (Lineare Basis L2a): je Szene ein Taktartabschnitt.
        let time = Timeline(song: song, patterns: patterns)
        for (i, scene) in song.scenes.enumerated() {
            let m = time.meters[i]
            layout.sections.append(Section(scene: i, pattern: scene.pattern, startPulse: m.startPulse,
                                           pulses: m.endPulse - m.startPulse, startBar: m.startBar, bars: m.bars,
                                           pulsesPerBar: m.pulsesPerBar, meter: m.meter))
        }
        layout.totalPulses = time.totalPulses
        layout.totalBars = time.totalBars

        // Zeilen in der Reihenfolge ihres ersten Auftretens: erst die Patterns des Songs, dann Zeilen
        // aus abweichenden Quellen; ohne Song das Rückfall-Pattern.
        var order: [Int] = []
        for s in layout.sections where !order.contains(s.pattern) { order.append(s.pattern) }
        if order.isEmpty { order = [fallbackPattern] }
        var seen = Set<UUID>()
        func addRow(_ t: TrackData) {
            guard seen.insert(t.row).inserted else { return }
            layout.rows.append(Row(id: t.row, name: t.name, colorIndex: t.colorIndex,
                                   customColor: t.customColor, kind: t.lane.kind, isAudioLoop: t.isAudioLoop))
        }
        for p in order where patterns.indices.contains(p) { patterns[p].tracks.forEach(addRow) }
        for scene in song.scenes {
            for c in scene.rows {
                for p in c.sources where patterns.indices.contains(p) {
                    if let t = patterns[p].tracks.first(where: { $0.row == c.row }) { addRow(t) }
                }
            }
        }

        let n = layout.sections.count
        typealias Source = (pattern: Int, track: TrackData)
        func sectionMeter(_ i: Int) -> TimeSignature { layout.sections[i].meter }
        // Raster einer Spur (L2b, Codex R77-04): mit eigener Abschnittstaktart die ihres Patterns, sonst die des Abschnitts.
        func raster(_ i: Int, _ s: Source) -> TimeSignature {
            song.scenes[i].meter != nil && patterns.indices.contains(s.pattern) ? patterns[s.pattern].timeSignature : sectionMeter(i)
        }
        // Teilstücke je Zeile entlang der Zeit (L3b, R1b): ein ganzer Abschnitt (Füllung oder ganze Region) oder ein Bereich
        // einer Region, je mit eigener Quelle, Phase und Schnitt. `whole`: folgt dem Abschnitt (mitlaufendes Ende ab 0).
        struct Piece {
            let scene: Int; let start: Int; let end: Int; let src: Source
            let phase: ClipPhase?; let cut: Bool; let whole: Bool
        }
        func pieces(_ i: Int, _ row: UUID) -> [Piece] {
            let scene = song.scenes[i], sec = layout.sections[i], s0 = sec.startPulse
            func src(_ p: Int) -> Source? {
                guard patterns.indices.contains(p), let t = patterns[p].tracks.first(where: { $0.row == row }) else { return nil }
                return (p, t)
            }
            guard let cell = scene.cell(for: row) else {
                return src(scene.pattern).map {
                    [Piece(scene: i, start: s0, end: s0 + sec.pulses, src: $0, phase: nil, cut: false, whole: true)]
                } ?? []
            }
            return cell.regions.compactMap { r in
                guard let s = src(r.pattern) else { return nil }
                let lo = min(sec.pulses, r.from * sec.pulsesPerBar)
                let hi = r.to.map { min(sec.pulses, $0 * sec.pulsesPerBar) } ?? sec.pulses
                guard hi > lo else { return nil }
                return Piece(scene: i, start: s0 + lo, end: s0 + hi, src: s, phase: r.phase, cut: r.cut,
                             whole: r.from == 0 && r.to == nil)
            }
        }
        // Lückenlos aufeinander folgende Teilstücke derselben Spur in gleicher Abschnittstaktart und gleichem Raster bilden
        // einen Clip (auch über eine Abschnittsgrenze); die Phase des ersten gilt. Ein Schnitt beginnt einen neuen Clip
        // (R1b), ebenso im selben Abschnitt eine andere eigene Phase (Codex 91-3: keine übergangene Phase). Nach einer
        // Lücke beginnt eine neue Kette („Fortsetzen“); ein Schnitt ohne Lücke nicht.
        var leads = Array(repeating: [UUID: Int](), count: n)
        var spanLeads = Array(repeating: [UUID: [Span]](), count: n)
        var cuts = Array(repeating: [UUID: Bool](), count: n)
        var cellOrder = Array(repeating: [(row: UUID, src: Source, start: Int)](), count: n)
        for row in layout.rows {
            var pcs: [Piece] = []
            for i in 0..<n { pcs += pieces(i, row.id) }
            var a = 0, chainStart = 0
            while a < pcs.count {
                let first = pcs[a]
                if a == 0 || pcs[a - 1].end != first.start { chainStart = first.start }
                // Ein Clip endet auch, wo die Taktart des Abschnitts wechselt (Codex ARR-04): Spuren
                // laufen im Raster ihres Abschnitts, Striche und Einstieg rechnen in derselben Taktart.
                let meter = sectionMeter(first.scene)
                var b = a + 1
                // Eigenständiger Clip (Arrangement, `restart`, Codex 116-3): neuer Ursprung am Abschnittsanfang.
                while b < pcs.count, pcs[b].start == pcs[b - 1].end, pcs[b].src.track.id == first.src.track.id, !pcs[b].cut,
                      pcs[b].scene == pcs[b - 1].scene || !song.scenes[pcs[b].scene].restart,
                      pcs[b].scene != pcs[b - 1].scene || pcs[b].phase == pcs[b - 1].phase,
                      sectionMeter(pcs[b].scene) == meter, raster(pcs[b].scene, pcs[b].src) == raster(first.scene, first.src) {
                    b += 1
                }
                let phase = first.phase ?? song.phase
                let origin: Int
                switch phase {
                case .clip:       origin = first.start
                case .resume:     origin = chainStart
                case .continuous: origin = 0
                }
                let id = first.src.track.id
                for k in a..<b {
                    let p = pcs[k], s0 = layout.sections[p.scene].startPulse
                    if leads[p.scene][id] == nil {
                        leads[p.scene][id] = p.start - origin
                        cuts[p.scene][id] = p.cut
                        cellOrder[p.scene].append((row.id, p.src, p.start))
                    }
                    guard !p.whole else { continue }
                    let range = (p.start - s0)..<(p.end - s0)
                    // Lückenlos fortgesetzt im selben Clip und Abschnitt: ein Bereich, kein Neueinstieg im Tick (Codex 91-3).
                    if k > a, pcs[k - 1].scene == p.scene, var last = spanLeads[p.scene][id]?.last,
                       last.range.upperBound == range.lowerBound {
                        last = Span(range: last.range.lowerBound..<range.upperBound, lead: last.lead)
                        spanLeads[p.scene][id]![spanLeads[p.scene][id]!.count - 1] = last
                    } else {
                        spanLeads[p.scene][id, default: []].append(Span(range: range, lead: p.start - origin))
                    }
                }
                layout.clips.append(Clip(row: row.id, scene: first.scene, pattern: first.src.pattern, trackID: id,
                                         startPulse: first.start, pulses: pcs[b - 1].end - first.start,
                                         // Eigene Abschnittstaktart (L2b): die Spur läuft im Raster ihres Patterns.
                                         cyclePulses: cyclePulses(first.src.track, meter: raster(first.scene, first.src)),
                                         phase: phase, phaseOrigin: origin,
                                         overridden: song.scenes[first.scene].cell(for: row.id) != nil))
                a = b
            }
        }
        // Je Abschnitt genau eine Zelle je Spur (Codex 91-5): Zeilen in Layoutreihenfolge, darin die Quellen in der
        // Reihenfolge ihres ersten Einsatzes.
        layout.cells = (0..<n).map { i in
            let rowIndex = Dictionary(layout.rows.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
            return cellOrder[i].sorted { (rowIndex[$0.row] ?? 0, $0.start) < (rowIndex[$1.row] ?? 0, $1.start) }.map { e in
                let id = e.src.track.id
                return Cell(row: e.row, pattern: e.src.pattern, trackID: id, lead: leads[i][id] ?? 0,
                            spans: spanLeads[i][id] ?? [], cut: cuts[i][id] ?? false)
            }
        }
        return layout
    }

    /// Länge eines Durchlaufs wie im Lane-Snapshot (`buildLaneSnapshot`), ohne Ereignisse zu bauen.
    static func cyclePulses(_ t: TrackData, meter: TimeSignature) -> Double? {
        if t.isAudioLoop { return nil }
        let lane = t.lane
        switch lane.kind {
        case .midi:
            return Double(lane.midiLoopTicks) / Double(MIDITime.ticksPerPulse)
        case .step, .cc:
            let count = max(1, min(64, lane.stepCount))
            if lane.stepGroup {
                let g = lane.groupSixteenths(meter).map { max(0.001, 6.0 * Double($0)) }
                guard !g.isEmpty else { break }
                if g.count == 1 { return g[0] * Double(count) }
                let used = Array(g.prefix(8))
                return (0..<count).reduce(0.0) { $0 + used[$1 % used.count] }
            }
            let pps = max(0.001, 6.0 * Double(max(1, lane.stepLengthNumerator))
                                 / Double(max(1, lane.stepLengthDenominator)))
            return pps * Double(count)
        }
        return nil
    }

    /// Lage des Abspielpunkts im Stück (Pulse ab Takt 1) aus dem laufenden Song-Lauf:
    /// Szene und Puls, auf dem der Lauf am Szenenanfang begonnen hätte, und Puls jetzt (alle seit
    /// Sitzungsbeginn). nil, wenn der Lauf noch nicht begonnen hat oder die Szene fehlt.
    /// `cycle`: hat der Lauf vor dem Cycle-Ende begonnen, bleibt die Lage im Cycle — Main zieht
    /// einen Cycle-Sprung des Ticks erst kurz danach nach.
    func songPosition(runScene: Int, runStartPulse: Int, pulse: Double,
                      runOffset: Int = 0, cycle: Range<Int>? = nil) -> Double? {
        guard sections.indices.contains(runScene), totalPulses > 0,
              pulse >= Double(runStartPulse + max(0, runOffset)) else { return nil }
        let entry = sections[runScene].startPulse + max(0, runOffset)
        var p = Double(sections[runScene].startPulse) + (pulse - Double(runStartPulse))
        if let c = cycle, entry < c.upperBound, p >= Double(c.upperBound) {
            p = Double(c.lowerBound) + (p - Double(c.upperBound)).truncatingRemainder(dividingBy: Double(c.count))
        }
        return p.truncatingRemainder(dividingBy: Double(totalPulses))
    }

    /// Lage im Stück aus dem Anker der Engine (`SequencerEngine.songRunAnchor`): vor einem
    /// ausstehenden Sprung oder Einstieg der bisherige Lauf, sonst der neue.
    func songPosition(_ anchor: SongRunAnchor, pulse: Double, cycle: Range<Int>?) -> Double? {
        let run = anchor.entryPulse.map { pulse < Double($0) } == true ? anchor.previous : anchor.run
        guard let run else { return nil }
        return songPosition(runScene: run.scene, runStartPulse: run.startPulse, pulse: pulse,
                            runOffset: run.offset, cycle: cycle)
    }

    /// Abschnitt an einer Lage im Stück.
    func section(at pulse: Double) -> Int? {
        sections.lastIndex { Double($0.startPulse) <= pulse }
    }

    /// Song-Puls am Beginn von Takt `bar` (hinter dem Stück in der Taktart des letzten Abschnitts).
    func pulse(ofBar bar: Int) -> Int {
        guard let sec = sections.last(where: { $0.startBar <= bar }) else { return max(0, bar) * Song.pulsesPerBar }
        return sec.startPulse + (bar - sec.startBar) * sec.pulsesPerBar
    }

    /// Takt an einer Lage im Stück (abgerundet; hinter dem Stück weitergezählt).
    func bar(atPulse p: Double) -> Int {
        guard let sec = sections.last(where: { Double($0.startPulse) <= p }) else {
            return max(0, Int(p) / Song.pulsesPerBar)
        }
        return sec.startBar + Int((p - Double(sec.startPulse)) / Double(sec.pulsesPerBar))
    }

    /// Szene und Versatz in Pulsen an einer Lage im Stück; nil außerhalb.
    func scene(atPulse p: Int) -> (scene: Int, offset: Int)? {
        guard p >= 0, p < totalPulses, let i = section(at: Double(p)) else { return nil }
        return (sections[i].scene, p - sections[i].startPulse)
    }

    /// Lage der Szenenanfänge im Stück (für die Planung).
    var sceneStarts: [Int] { sections.map(\.startPulse) }

    /// Cycle-Bereich in Pulsen des Stücks; nil ohne eingeschalteten, gültigen Cycle.
    func cyclePulses(_ cycle: SongCycle?) -> Range<Int>? {
        guard let c = cycle, c.enabled, c.endBar > c.startBar, c.startBar < totalBars else { return nil }
        let lo = pulse(ofBar: c.startBar), hi = min(totalPulses, pulse(ofBar: min(c.endBar, totalBars)))
        return hi > lo ? lo..<hi : nil
    }
}
