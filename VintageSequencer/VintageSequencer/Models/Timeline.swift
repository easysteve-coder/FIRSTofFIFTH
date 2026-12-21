import Foundation

// MARK: - Lineare Basis, Etappe L1 (v1.20.335)
//
// Konzept `Docs/KONZEPT_LINEARE_BASIS_2026-12-12.md`: Das Stück ist ein Zeitstrahl, Patterns sind Material darauf.
// L1 ist die Vergleichsbasis (Codex): Der Zeitstrahl wird aus dem heutigen Song abgeleitet, nicht gespeichert und nicht
// gespielt. `TimelinePlan` löst ihn rein zeitbasiert auf — je Zeile entlang der Zeit, nicht je Szene — und muss genau
// das ergeben, was die Wiedergabe heute aus den Szenen spielt (`ArrangementLayout.cells`, Phase, Weiterlauf). Erst wenn
// das für jedes Projekt gilt, wird der Zeitstrahl in späteren Etappen zur Quelle der Wahrheit.
//
// Trennung nach Codex: Zeit (Taktart, Tempo, Länge) ist eine eigene Karte; Regionen ändern sie nie. Abschnitte sind
// Marker. Altprojekte füllen einen Marker mit den Zeilen eines Patterns (`fill`, die Mitgliedschaft folgt dem Pattern
// wie heute); neue Regionen nennen ihre Quelle ausdrücklich.

/// Das Stück als Zeitstrahl.
struct Timeline: Equatable {
    /// Abschnitt der Taktartspur: ab `startPulse` (Takt `startBar`) `bars` Takte in `meter`.
    struct MeterSpan: Equatable {
        let startPulse: Int
        let startBar: Int
        let bars: Int
        let meter: TimeSignature
        /// Eigene Taktart des Abschnitts (L2b): Spuren laufen dann im Raster ihres Patterns.
        var own = false
        var pulsesPerBar: Int { max(1, meter.pulsesPerBar) }
        var endPulse: Int { startPulse + bars * pulsesPerBar }
    }

    /// Punkt der Tempospur: ab `pulse` gilt `bpm`.
    struct TempoPoint: Equatable {
        let pulse: Int
        let bpm: Double
    }

    /// Abschnittsmarker [start, end). Nur Altprojekte: `fill` = Pattern, dessen Zeilen den Marker füllen, wo keine
    /// Region liegt; `silent` = Zeilen, die hier ausdrücklich schweigen.
    struct Marker: Equatable {
        let startPulse: Int
        let endPulse: Int
        let fill: Int?
        let silent: Set<UUID>
        /// Arrangement (Z2a-1): Clip, aus dem der Marker stammt.
        var clip: UUID? = nil
    }

    /// Pattern-Region: auf Zeile `row` spielt in [start, end) die Spur dieser Zeile aus Pattern `pattern`.
    /// `phase` nil = Phase des Stücks.
    struct Region: Equatable {
        let row: UUID
        let start: Int
        let end: Int
        let pattern: Int
        let phase: ClipPhase?
        /// Aus einem Bereich einer Szene (L3a/L3b); verschmilzt wie jede Region nur lückenlos mit derselben Spur.
        var windowed = false
    }

    var meters: [MeterSpan] = []
    var tempi: [TempoPoint] = []
    var markers: [Marker] = []
    var regions: [Region] = []
    var totalPulses = 0
    var totalBars = 0
    var loops = true
    var cycle: SongCycle?
    var phase: ClipPhase = .clip
    /// Arrangement (Z2a-1): Clipgrenzen, an denen dieselbe Spur neu einsteigt (zwei eigenständige Clips desselben
    /// Patterns), und Grenzen, an denen sie trotz Taktartwechsel weiterläuft (Teilung innerhalb eines Clips bzw.
    /// verbundener Clip). Aus Songs abgeleitet immer leer: Altverhalten unverändert.
    var restarts: Set<Int> = []
    var joins: Set<Int> = []
    /// Arrangement: am Cycle-Ende laufen Spuren weiter (umgewandelte alte Endlosschleife), sonst Neueinstieg.
    var cycleContinuesAtSeam = false

    init() {}

    /// Umwandlung des heutigen Songs: je Szene ein Marker (Füllpattern = Szenen-Pattern), ein Taktartabschnitt in der
    /// Taktart des Szenen-Patterns, ein Tempopunkt, wo die Szene ein Tempo setzt; abweichende Zeilen werden Regionen
    /// über die Szene, schweigende Zeilen bleiben am Marker.
    init(song: Song, patterns: [Pattern]) {
        var pulse = 0, bar = 0
        for scene in song.scenes {
            // Eigene Taktart des Abschnitts (L2b), sonst die des Patterns.
            let own = scene.meter.map { $0.clamped }
            let meter = own ?? (patterns.indices.contains(scene.pattern) ? patterns[scene.pattern].timeSignature : .common)
            let ppb = own != nil || patterns.indices.contains(scene.pattern) ? max(1, meter.pulsesPerBar) : Song.pulsesPerBar
            let bars = max(1, scene.bars)
            let span = MeterSpan(startPulse: pulse, startBar: bar, bars: bars,
                                 meter: ppb == meter.pulsesPerBar ? meter : .common, own: own != nil)
            meters.append(span)
            let end = pulse + bars * ppb
            var silent = Set<UUID>()
            var done = Set<UUID>()
            for c in scene.rows where done.insert(c.row).inserted {      // je Zeile gilt der erste Eintrag (`cell(for:)`)
                if c.pattern < 0 { silent.insert(c.row) }
                else if let ws = c.windows {
                    // Bereiche (L3a/L3b): je Bereich eine Region, im Rest des Abschnitts schweigt die Zeile.
                    silent.insert(c.row)
                    for w in ws {
                        let lo = min(end, pulse + w.lowerBound * ppb), hi = min(end, pulse + w.upperBound * ppb)
                        if hi > lo { regions.append(Region(row: c.row, start: lo, end: hi, pattern: c.pattern, phase: c.phase,
                                                            windowed: true)) }
                    }
                }
                else { regions.append(Region(row: c.row, start: pulse, end: end, pattern: c.pattern, phase: c.phase)) }
            }
            markers.append(Marker(startPulse: pulse, endPulse: end, fill: scene.pattern, silent: silent))
            if let b = scene.bpm { tempi.append(TempoPoint(pulse: pulse, bpm: b)) }
            pulse = end
            bar += bars
        }
        totalPulses = pulse
        totalBars = bar
        loops = song.loops
        cycle = song.cycle
        phase = song.phase
    }

    // MARK: Zeitkarte

    /// Taktartabschnitt an einer Lage (hinter dem Stück der letzte).
    func meterSpan(at p: Int) -> MeterSpan? {
        // Binäre Suche (Abschnitte aufsteigend): letzter mit Beginn ≤ p.
        var lo = 0, hi = meters.count
        while lo < hi { let m = (lo + hi) / 2; if meters[m].startPulse <= p { lo = m + 1 } else { hi = m } }
        return lo > 0 ? meters[lo - 1] : meters.first
    }

    /// Puls am Beginn von Takt `bar` (hinter dem Stück in der letzten Taktart weitergezählt).
    func pulse(ofBar bar: Int) -> Int {
        guard let m = meters.last(where: { $0.startBar <= bar }) else { return max(0, bar) * Song.pulsesPerBar }
        return m.startPulse + (bar - m.startBar) * m.pulsesPerBar
    }

    /// Takt an einer Lage (abgerundet, hinter dem Stück weitergezählt).
    func bar(atPulse p: Double) -> Int {
        guard let m = meters.last(where: { Double($0.startPulse) <= p }) else { return max(0, Int(p) / Song.pulsesPerBar) }
        return m.startBar + Int((p - Double(m.startPulse)) / Double(m.pulsesPerBar))
    }

    /// Tempo an einer Lage aus der Tempospur; nil = keins gesetzt (Projekttempo).
    func bpm(atPulse p: Int) -> Double? { tempi.last { $0.pulse <= p }?.bpm }
}

/// Auflösung des Zeitstrahls (rein, Main): Grenzen aus Markern, Taktarten und Regionen; je Teilstück und Zeile die
/// klingende Spur, ihr Vorlauf im Zyklus und ob sie aus dem vorigen Teilstück weiterläuft.
struct TimelinePlan: Equatable {
    struct Cell: Equatable {
        let row: UUID
        let pattern: Int
        let trackID: UUID
        /// Pulse, die der Zyklus am Beginn des Teilstücks schon gelaufen ist.
        let lead: Int
        /// Die Spur lief im vorigen Teilstück (gleiche Taktart) schon: kein Neustart.
        let continues: Bool
        /// Raster der Spur (L2b).
        var raster: TimeSignature = .common
        /// Aus einer Fensterregion (L3a).
        var windowed = false
    }

    struct Segment: Equatable {
        let start: Int
        let end: Int
        let meter: TimeSignature
        let cells: [Cell]
        /// Spielbar: kein Marker mit fehlendem Füllpattern (ein solcher Altabschnitt klingt heute nicht und reicht
        /// keinen Weiterlauf weiter).
        let playable: Bool
        /// Clip des Teilstücks (Arrangement), nil bei Lücke oder Altsong.
        var clip: UUID? = nil
    }

    /// Lückenlos belegter Einsatz einer Spur auf einer Zeile (Anzeige: Clip).
    struct Run: Equatable {
        let row: UUID
        let pattern: Int
        let trackID: UUID
        let start: Int
        let end: Int
        let phase: ClipPhase
        let phaseOrigin: Int
        let meter: TimeSignature
    }

    var segments: [Segment] = []
    var runs: [Run] = []
    var restarts: Set<Int> = []
    var joins: Set<Int> = []
    var cycleContinuesAtSeam = false
    /// Zeilen in der Reihenfolge ihres ersten Auftretens.
    var rows: [UUID] = []

    init(_ tl: Timeline, patterns: [Pattern]) {
        // Teilstücke: alle Grenzen von Markern, Taktarten und Regionen.
        var cuts = Set<Int>([0, tl.totalPulses])
        for m in tl.markers { cuts.insert(m.startPulse); cuts.insert(m.endPulse) }
        for m in tl.meters { cuts.insert(m.startPulse); cuts.insert(m.endPulse) }
        for r in tl.regions { cuts.insert(r.start); cuts.insert(r.end) }
        let bounds = cuts.filter { $0 >= 0 && $0 <= tl.totalPulses }.sorted()
        guard bounds.count > 1 else { return }
        let spans = zip(bounds, bounds.dropFirst()).map { ($0, $1) }

        // Zeilen: Füllpatterns in der Reihenfolge ihres ersten Auftretens, dann Regionszeilen.
        var seen = Set<UUID>()
        var fills: [Int] = []
        for m in tl.markers { if let f = m.fill, !fills.contains(f) { fills.append(f) } }
        for f in fills where patterns.indices.contains(f) {
            for t in patterns[f].tracks where seen.insert(t.row).inserted { rows.append(t.row) }
        }
        let rowSets = patterns.map { Set($0.tracks.map(\.row)) }
        for r in tl.regions where rowSets.indices.contains(r.pattern) && rowSets[r.pattern].contains(r.row) {
            if seen.insert(r.row).inserted { rows.append(r.row) }
        }

        struct Source { let pattern: Int; let track: TrackData; let phase: ClipPhase?; var windowed = false }
        // Indizes statt Suche je Zeile und Teilstück (Codex 126): Spur je (Pattern, Zeile), Region und Marker je Teilstück
        // mit „spätere gewinnt“ — Aufwand linear in belegten Zellen.
        let spanStarts = spans.map(\.0)
        func spanIndex(_ p: Int) -> Int {            // erstes Teilstück mit Beginn ≥ p
            var lo = 0, hi = spanStarts.count
            while lo < hi { let m = (lo + hi) / 2; if spanStarts[m] < p { lo = m + 1 } else { hi = m } }
            return lo
        }
        var trackOf: [Int: [UUID: TrackData]] = [:]
        func track(_ pattern: Int, _ row: UUID) -> TrackData? {
            guard patterns.indices.contains(pattern) else { return nil }
            if trackOf[pattern] == nil {
                var d: [UUID: TrackData] = [:]
                for t in patterns[pattern].tracks where d[t.row] == nil { d[t.row] = t }
                trackOf[pattern] = d
            }
            return trackOf[pattern]?[row]
        }
        var regionAt: [UUID: [Int: Int]] = [:]       // Zeile → Teilstück → Regionsindex
        for (ri, r) in tl.regions.enumerated() where r.start < r.end {
            var k = spanIndex(r.start)
            while k < spanStarts.count, spanStarts[k] < r.end { regionAt[r.row, default: [:]][k] = ri; k += 1 }
        }
        var markerAt = [Int?](repeating: nil, count: spans.count)
        for (mi, m) in tl.markers.enumerated() where m.startPulse < m.endPulse {
            var k = spanIndex(m.startPulse)
            while k < spanStarts.count, spanStarts[k] < m.endPulse { markerAt[k] = mi; k += 1 }
        }
        func source(_ row: UUID, _ k: Int) -> Source? {
            // Spätere Region gewinnt (zuletzt gelegt); in L1 liegt je Zeile und Stelle höchstens eine.
            if let ri = regionAt[row]?[k] {
                let r = tl.regions[ri]
                guard let t = track(r.pattern, row) else { return nil }
                return Source(pattern: r.pattern, track: t, phase: r.phase, windowed: r.windowed)
            }
            guard let mi = markerAt[k] else { return nil }
            let m = tl.markers[mi]
            guard !m.silent.contains(row), let f = m.fill, let t = track(f, row) else { return nil }
            return Source(pattern: f, track: t, phase: nil)
        }
        let meters = spans.map { tl.meterSpan(at: $0.0)?.meter ?? .common }
        let own = spans.map { tl.meterSpan(at: $0.0)?.own ?? false }
        func raster(_ k: Int, _ s: Source) -> TimeSignature {
            own[k] && patterns.indices.contains(s.pattern) ? patterns[s.pattern].timeSignature : meters[k]
        }

        // Je Zeile entlang der Zeit: Einsätze gleicher Spur und Taktart verschmelzen; die Phase des ersten Teilstücks
        // gilt; „Fortsetzen“ zählt ab dem Beginn der lückenlosen Belegung.
        let n = spans.count
        var leads = Array(repeating: [UUID: Int](), count: n)
        var srcs = Array(repeating: [UUID: Source](), count: n)
        for row in rows {
            let src = (0..<n).map { source(row, $0) }
            var i = 0, chainStart = 0
            while i < n {
                guard let first = src[i] else { i += 1; continue }
                if i == 0 || src[i - 1] == nil { chainStart = spans[i].0 }
                // Lückenlos dieselbe Spur ist ein Clip (L3b), auch über Regions- und Markergrenzen.
                var j = i + 1
                while j < n, !tl.restarts.contains(spans[j].0), let sj = src[j], sj.track.id == first.track.id,
                      meters[j] == meters[j - 1] || tl.joins.contains(spans[j].0),
                      raster(j, sj) == raster(i, first) { j += 1 }
                let phase = first.phase ?? tl.phase
                let origin: Int
                switch phase {
                case .clip:       origin = spans[i].0
                case .resume:     origin = chainStart
                case .continuous: origin = 0
                }
                for k in i..<j { leads[k][row] = spans[k].0 - origin; srcs[k][row] = src[k] }
                runs.append(Run(row: row, pattern: first.pattern, trackID: first.track.id, start: spans[i].0,
                                end: spans[j - 1].1, phase: phase, phaseOrigin: origin, meter: meters[i]))
                i = j
            }
        }
        restarts = tl.restarts
        joins = tl.joins
        cycleContinuesAtSeam = tl.cycleContinuesAtSeam
        var previous: (meter: TimeSignature, ids: [UUID: TimeSignature])?
        for k in 0..<n {
            let cells = rows.compactMap { row -> Cell? in
                guard let s = srcs[k][row] else { return nil }
                let r = raster(k, s)
                let start = spans[k].0
                let cont = !tl.restarts.contains(start)
                    && (previous.map { ($0.meter == meters[k] || tl.joins.contains(start)) && $0.ids[s.track.id] == r } ?? false)
                return Cell(row: row, pattern: s.pattern, trackID: s.track.id, lead: leads[k][row] ?? 0, continues: cont,
                            raster: r, windowed: s.windowed)
            }
            let marker = markerAt[k].map { tl.markers[$0] }
            let playable = marker?.fill.map { patterns.indices.contains($0) } ?? true
            segments.append(Segment(start: spans[k].0, end: spans[k].1, meter: meters[k], cells: cells,
                                    playable: playable, clip: marker?.clip))
            previous = playable ? (meters[k], Dictionary(cells.map { ($0.trackID, $0.raster) },
                                                         uniquingKeysWith: { a, _ in a })) : nil     // R76-03, R77-04
        }
    }

    /// Klingende Zeilen von Teilstück `k`, wenn davor Teilstück `previous` spielte (nil = Einstieg): Weiterlauf nur
    /// bei gleicher Taktart und derselben Spur im Vorgänger — auch an der Loop-Naht oder nach einem Sprung.
    func cells(_ k: Int, after previous: Int?) -> [Cell] {
        guard segments.indices.contains(k) else { return [] }
        let seg = segments[k]
        // Bereiche (L3b) laufen wie ganze Abschnitte weiter: dieselbe Spur im direkt gespielten Vorgänger.
        // Arrangement (Z2a-1): an einer Neueinstiegsgrenze nie, an einer Verbindungsgrenze trotz anderer Taktart weiter —
        // beides nur im direkten Lauf aus dem Teilstück davor.
        let direct = previous == k - 1
        if direct, restarts.contains(seg.start) { return seg.cells.map { $0.restarted } }
        let joined = direct && joins.contains(seg.start)
        let before: [UUID: TimeSignature] = previous.flatMap { p in
            segments.indices.contains(p) && segments[p].playable && (segments[p].meter == seg.meter || joined)
                ? Dictionary(segments[p].cells.map { ($0.trackID, $0.raster) }, uniquingKeysWith: { a, _ in a }) : nil
        } ?? [:]
        return seg.cells.map { Cell(row: $0.row, pattern: $0.pattern, trackID: $0.trackID, lead: $0.lead,
                                    continues: before[$0.trackID] == $0.raster, raster: $0.raster, windowed: $0.windowed) }
    }
}

extension TimelinePlan {
    /// Wie ein Teilstück betreten wird (Codex 113-5): die Eintrittsart steht nicht im Vorgängerindex.
    /// `cycleSeam(sameTempo:)`: wirksame Tempi der Sitzung an Ende und Anfang des Cycles gleich (Codex 114-1).
    enum Entry { case start, sequential, cycleSeam(sameTempo: Bool) }

    /// Klingende Zeilen beim Eintritt in Teilstück `k`: Start/Locate immer neu; direkter Lauf aus `k − 1`; Cycle-Naht aus
    /// `previous` nur bei einer umgewandelten Endlosschleife, sonst neu.
    func cells(_ k: Int, entry: Entry, previous: Int?) -> [Cell] {
        guard segments.indices.contains(k) else { return [] }
        switch entry {
        case .start: return segments[k].cells.map { $0.restarted }
        case .sequential: return cells(k, after: k - 1)
        case .cycleSeam(let same):
            return cycleContinuesAtSeam && same ? cells(k, after: previous) : segments[k].cells.map { $0.restarted }
        }
    }
}

extension TimelinePlan.Cell {
    var restarted: TimelinePlan.Cell {
        TimelinePlan.Cell(row: row, pattern: pattern, trackID: trackID, lead: lead, continues: false, raster: raster,
                          windowed: windowed)
    }
}
