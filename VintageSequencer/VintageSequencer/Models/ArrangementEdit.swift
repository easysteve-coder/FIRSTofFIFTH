import Foundation

// MARK: - Zeitachse Z2a-3a (v1.20.404, Bauplan Codex 118 §.400)
//
// Bearbeitungen des Arrangements als reine Funktionen: aus einem Modell und einer Operation entsteht ein Kandidat, den
// die Engine prüft und erst dann installiert. Koordinaten in ganzen Takten ab 0 (Ende exklusiv), Tempo in Stückpulsen.
// Regeln der Verbindungen (`joinsPrevious`): eine Verbindung bleibt nur, wenn derselbe Vorgänger weiterhin passend
// angrenzt; eine neue Nachbarschaft erzeugt nie eine; eine eigene Phase trennt sie (auch zum Nachfolger).

enum ArrangementEdit: Equatable {
    case insertClip(ArrangementClip)
    /// Kopie mit neuer Kennung an `toBar`, ohne Verbindung.
    case copyClip(UUID, toBar: Int)
    case moveClip(UUID, toBar: Int)
    case resizeClip(UUID, bars: Int)
    case setPattern(UUID, pattern: Int)
    case setPhase(UUID, phase: ClipPhase?)
    case deleteClip(UUID)
    case setMarker(ArrangementMarker)
    case deleteMarker(UUID)
    /// Taktartkarte; Tempopunkte behalten ihre Taktlage (ihre Pulse werden neu gerechnet).
    case setMeters([MeterPoint])
    case setTempi([TempoPoint])
    case setCycle(SongCycle?)
    case setLoopsWholePiece(Bool)

    /// Ändert nur Marker (kein Neuaufbau der Wiedergabe nötig; Undo nur der Markerliste).
    var isMarkerOnly: Bool {
        switch self { case .setMarker, .deleteMarker: return true; default: return false }
    }

    enum Failure: Error, Equatable { case unknownClip, unknownMarker, overflow, invalid(ArrangementModel.Invalid) }

    /// Kandidat aus `model`; wirft bei unbekannten Kennungen, Überlauf und ungültigem Ergebnis.
    func apply(to model: ArrangementModel, patternCount: Int) throws -> ArrangementModel {
        var m = model
        // Vorgänger jeder verbundenen Clips vor der Operation (Verbindungsregel).
        let before = Self.predecessors(model)
        var cutJoins = Set<UUID>()
        func index(_ id: UUID) throws -> Int {
            guard let i = m.clips.firstIndex(where: { $0.id == id }) else { throw Failure.unknownClip }
            return i
        }
        func checkedEnd(_ start: Int, _ bars: Int) throws {
            let (_, o) = start.addingReportingOverflow(bars)
            guard !o, start >= 0, bars >= 1 else { throw Failure.overflow }
        }
        switch self {
        case .insertClip(var c):
            try checkedEnd(c.startBar, c.bars)
            c.joinsPrevious = false
            m.clips.append(c)
        case .copyClip(let id, let bar):
            var c = m.clips[try index(id)]
            try checkedEnd(bar, c.bars)
            c.id = UUID(); c.startBar = bar; c.joinsPrevious = false
            m.clips.append(c)
        case .moveClip(let id, let bar):
            let i = try index(id)
            try checkedEnd(bar, m.clips[i].bars)
            m.clips[i].startBar = bar
        case .resizeClip(let id, let bars):
            let i = try index(id)
            try checkedEnd(m.clips[i].startBar, bars)
            m.clips[i].bars = bars
        case .setPattern(let id, let p):
            m.clips[try index(id)].pattern = p
        case .setPhase(let id, let phase):
            let i = try index(id)
            // Nur eine tatsächlich geänderte Phase trennt beide Seiten (Codex 123-5).
            if m.clips[i].phase != phase {
                m.clips[i].phase = phase
                cutJoins.insert(id)
                if let next = before.first(where: { $0.value == id })?.key { cutJoins.insert(next) }
            }
        case .deleteClip(let id):
            m.clips.remove(at: try index(id))
        case .setMarker(let marker):
            if let i = m.markers.firstIndex(where: { $0.id == marker.id }) { m.markers[i] = marker }
            else { m.markers.append(marker) }
            m.markers.sort { ($0.bar, $0.name) < ($1.bar, $1.name) }
        case .deleteMarker(let id):
            guard let i = m.markers.firstIndex(where: { $0.id == id }) else { throw Failure.unknownMarker }
            m.markers.remove(at: i)
        case .setMeters(let points):
            // Erst die Karte selbst (Codex 123-1): keine Pulsrechnung mit ungültiger Taktart.
            let points = points.sorted { $0.bar < $1.bar }
            guard ArrangementModel.validMeters(points) else { throw Failure.invalid(.meters) }
            // Tempopunkte bleiben an ihrem Takt (Codex 118 §.404).
            let bars = model.tempi.map { t -> Int? in model.isBarStart(t.pulse) ? model.barCovering(Double(t.pulse)) : nil }
            m.meters = points
            var tempi: [TempoPoint] = []
            for (t, bar) in zip(model.tempi, bars) {
                guard let bar, let p = m.pulse(ofBar: bar) else { throw Failure.overflow }
                tempi.append(TempoPoint(pulse: p, bpm: t.bpm))
            }
            m.tempi = tempi
        case .setTempi(let points):
            m.tempi = points.sorted { $0.pulse < $1.pulse }
        case .setCycle(let c):
            m.cycle = c
        case .setLoopsWholePiece(let on):
            m.loopsWholePiece = on
        }
        // Marker ändern nur die Markerliste (Codex 123-3): keine Normalisierung der Clips.
        if isMarkerOnly {
            do { try m.validate(patternCount: patternCount) } catch let e as ArrangementModel.Invalid { throw Failure.invalid(e) }
            return m
        }
        m.clips.sort { $0.startBar < $1.startBar }
        // Verbindungen nur mit demselben, weiterhin passend angrenzenden Vorgänger.
        let after = Self.predecessors(m, all: true)
        for i in m.clips.indices where m.clips[i].joinsPrevious {
            let c = m.clips[i]
            let keep = !cutJoins.contains(c.id) && before[c.id] != nil && after[c.id] == before[c.id]
                && i > 0 && m.clips[i - 1].endBar == c.startBar && m.clips[i - 1].pattern == c.pattern
                && (m.clips[i - 1].phase ?? m.phase) == (c.phase ?? m.phase)
                && (c.startBar == 0 || m.meter(atBar: c.startBar) == m.meter(atBar: c.startBar - 1))
            if !keep { m.clips[i].joinsPrevious = false }
        }
        // Nahtrecht nur, solange die Endlosschleife besteht und Anfang und Ende baulich gleich bleiben.
        if m.cycleContinuesAtSeam {
            let first = m.clips.first, last = m.clips.last
            let same = first != nil && last != nil && first!.pattern == last!.pattern && first!.startBar == 0
                && (first!.phase ?? m.phase) == (last!.phase ?? m.phase) && m.meter(atBar: 0) == m.meter(atBar: max(0, last!.endBar - 1))
            let unchanged = model.clips.first?.id == first?.id && model.clips.last?.id == last?.id
            if !m.loopsWholePiece || !same || !unchanged { m.cycleContinuesAtSeam = false }
        }
        do { try m.validate(patternCount: patternCount) } catch let e as ArrangementModel.Invalid { throw Failure.invalid(e) }
        return m
    }

    /// Unmittelbarer Vorgänger (nach Startlage) jedes verbundenen Clips; `all`: jedes Clips.
    private static func predecessors(_ m: ArrangementModel, all: Bool = false) -> [UUID: UUID] {
        let sorted = m.clips.sorted { $0.startBar < $1.startBar }
        var out: [UUID: UUID] = [:]
        for (p, c) in zip(sorted, sorted.dropFirst()) where all || c.joinsPrevious { out[c.id] = p.id }
        return out
    }
}
