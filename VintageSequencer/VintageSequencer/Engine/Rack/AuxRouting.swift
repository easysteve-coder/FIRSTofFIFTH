import AVFoundation
import Combine

// MARK: - AuxRouting (v1.19.0, Multi-Out wie in Logic)
//
// Einziger Besitzer der Verbindungen „weiterer Ausgangsbus eines Instruments → Aux-Kanal“ (Main).
// Das Rack verdrahtet Ketten; welche Aux-Eingänge verbunden sein sollen, wie sie heißen und warum
// einer keinen Eingang hat, entscheidet nur diese Klasse. Kein Echtzeitpfad: Aux sind reine
// Graph-Knoten, kein Snapshot-Feld, keine Route (Entwurf `.agent_handoff/design_multiout_v1.19.md`).

final class AuxRouting: ObservableObject {

    /// Zustand eines Aux-Eingangs (Anzeige im Kanalzug).
    enum State: Equatable {
        case connected
        /// Zielkanal gibt es nicht (mehr) — z. B. Instrumentenkanal gelöscht.
        case missing
        /// Ziel ist kein Instrumentenkanal (Aux, Loop, der Aux selbst).
        case notInstrument
        /// Instrumentenkanal ohne geladenes Instrument.
        case noInstrument
        /// Das geladene Instrument hat diesen Bus nicht.
        case busMissing
        /// Ein anderer Aux (früher in der Kanalreihenfolge) hat diesen Bus schon.
        case duplicate
        /// Bus mit nicht unterstützter Kanalzahl (nur Mono/Stereo).
        case format
        /// Verbinden scheiterte; bleibt so bis neue Eltern-Generation, Eingangswahl oder „Erneut
        /// verbinden“ (kein automatischer Wiederholversuch).
        case failed(String)
        /// Graph außer Betrieb (v1.18.38).
        case outOfService
        /// Soll verbunden sein, die Verbindung steht aber (noch) nicht — z. B. noch keine Engine.
        case waiting

        var isConnected: Bool { self == .connected }
    }

    /// Was die Auflösung über einen Instrumentenkanal wissen muss.
    struct ParentInfo: Equatable {
        /// Steigt mit jeder Installation eines Instruments auf dem Kanal.
        var generation: UInt64
        /// Ausgangsbusse des geladenen Instruments (0 = keins geladen).
        var busCount: Int
        /// Kanalzahl je Bus.
        var busChannels: [Int]
        /// Busnamen des Plug-ins (leer, wenn es keine meldet).
        var busNames: [String?]
    }

    /// Bestehende Verbindung eines Aux-Eingangs.
    struct Link {
        let parent: UUID
        let generation: UInt64
        let bus: Int
        /// Format der Verbindung (Rate des Instruments, Kanalzahl des Busses).
        let rate: Double
        let channels: Int
        weak var source: AVAudioUnit?
        weak var target: AVAudioNode?
    }

    /// Angezeigter Ist-Zustand: `.connected` nur mit bestätigter Verbindung (Codex M4-01).
    @Published private(set) var states: [UUID: State] = [:]

    /// Zweigausgleich je Instrument mit Aux (Schritt 4): eingesetzt, ausstehend (Transport
    /// läuft) oder nicht möglich (Unterschied über der Kapazität).
    enum Compensation: Equatable {
        case aligned(total: Double)
        case pending
        case tooLarge(seconds: Double)
        /// Latenzangabe oder Rate unbrauchbar: kein Zweigausgleich.
        case invalid
    }
    /// Schlüssel: Elternkanal.
    @Published private(set) var compensation: [UUID: Compensation] = [:]
    func setCompensation(_ new: [UUID: Compensation]) { if new != compensation { compensation = new } }
    /// Busausgleich je Bus-Kanal (v1.20.238).
    @Published private(set) var busCompensation: [UUID: BusPlan.Display] = [:]
    func setBusCompensation(_ new: [UUID: BusPlan.Display]) { if new != busCompensation { busCompensation = new } }
    /// Soll-Zustand aus der letzten Auflösung.
    private(set) var desired: [UUID: State] = [:]
    private(set) var links: [UUID: Link] = [:]
    /// Revision je Aux: steigt bei Eingangswahl/Neuzuordnung.
    private(set) var revisions: [UUID: UInt64] = [:]
    /// Gescheiterte Verbindung je Aux, gebunden an (Eltern-Generation, Revision).
    private var failures: [UUID: (generation: UInt64, revision: UInt64, reason: String)] = [:]

    // MARK: Auflösung (rein)

    /// Soll-Zustand jedes Aux aus Kanalliste und Elterninfo. Doppelte (Kanal, Bus): der in der
    /// Kanalreihenfolge erste bekommt den Eingang, weitere `duplicate`.
    static func resolve(_ channels: [InstrumentChannelData],
                        parent: (UUID) -> ParentInfo?) -> [UUID: State] {
        var out: [UUID: State] = [:]
        var taken = Set<String>()
        let byID = Dictionary(channels.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for c in channels {
            guard case .aux(let input) = c.source else { continue }
            guard let target = byID[input.channel] else { out[c.id] = .missing; continue }
            guard target.source.isInstrument, target.id != c.id else { out[c.id] = .notInstrument; continue }
            guard let info = parent(target.id), info.busCount > 0 else { out[c.id] = .noInstrument; continue }
            guard input.bus >= 1, input.bus < info.busCount else { out[c.id] = .busMissing; continue }
            let ch = info.busChannels.indices.contains(input.bus) ? info.busChannels[input.bus] : 0
            guard (1...2).contains(ch) else { out[c.id] = .format; continue }
            guard taken.insert("\(input.channel)-\(input.bus)").inserted else { out[c.id] = .duplicate; continue }
            out[c.id] = .connected
        }
        return out
    }

    /// Anzeigename eines Busses: Name des Plug-ins, sonst „Out 3-4“ (Stereo) bzw. „Out 3“ (Mono)
    /// nach der Lage seiner Kanäle hinter den vorigen Bussen.
    static func busName(_ bus: Int, info: ParentInfo) -> String {
        if info.busNames.indices.contains(bus), let n = info.busNames[bus]?.trimmingCharacters(in: .whitespaces),
           !n.isEmpty { return n }
        let first = info.busChannels.prefix(bus).reduce(0, +) + 1
        let n = info.busChannels.indices.contains(bus) ? info.busChannels[bus] : 2
        return n >= 2 ? "Out \(first)-\(first + n - 1)" : "Out \(first)"
    }

    /// Nächster freier Bus eines Instrumentenkanals (≥ 1), nil wenn alle belegt sind.
    static func nextFreeBus(of parent: UUID, info: ParentInfo, channels: [InstrumentChannelData]) -> Int? {
        let used = Set(channels.compactMap { $0.auxInput }.filter { $0.channel == parent }.map(\.bus))
        return (1..<max(1, info.busCount)).first { !used.contains($0) && (1...2).contains(info.busChannels[$0]) }
    }

    // MARK: Zustand (Main)

    /// Neuer Soll-Zustand; der angezeigte folgt aus Soll, bestätigten Verbindungen und Sperren.
    func setDesired(_ new: [UUID: State]) {
        desired = new
        publishActual()
    }

    func publishActual() {
        var out: [UUID: State] = [:]
        for (id, d) in desired {
            if let f = failures[id], d == .connected { out[id] = .failed(f.reason); continue }
            out[id] = d == .connected ? (links[id] != nil ? .connected : .waiting) : d
        }
        if out != states { states = out }
    }

    func outOfService() {
        let all = Dictionary(uniqueKeysWithValues: desired.keys.map { ($0, State.outOfService) })
        links.removeAll()
        desired = all
        if all != states { states = all }
    }

    func revision(_ aux: UUID) -> UInt64 { revisions[aux] ?? 0 }
    func bumpRevision(_ aux: UUID) {
        revisions[aux, default: 0] &+= 1
        failures[aux] = nil
    }

    /// „Erneut verbinden“: hebt die Sperre nach einem Fehler auf.
    func clearFailure(_ aux: UUID) { failures[aux] = nil }

    /// Ist die Sperre für diese Eltern-Generation und Revision noch gültig?
    func isLocked(_ aux: UUID, generation: UInt64) -> Bool {
        guard let f = failures[aux] else { return false }
        if f.generation == generation, f.revision == revision(aux) { return true }
        failures[aux] = nil                     // neue Generation oder Eingangswahl: Sperre weg
        return false
    }

    func recordFailure(_ aux: UUID, generation: UInt64, reason: String) {
        failures[aux] = (generation, revision(aux), reason)
        links[aux] = nil
        publishActual()
    }

    func recordLink(_ aux: UUID, _ link: Link) {
        links[aux] = link
        failures[aux] = nil
        publishActual()
    }

    func dropLink(_ aux: UUID) { links[aux] = nil; publishActual() }

    /// Alle Verbindungen einer Elterninstanz sind mit ihr verschwunden (Detach der AU löst alle
    /// ihre Verbindungen).
    func dropLinks(parent: UUID) {
        for (aux, l) in links where l.parent == parent { links[aux] = nil }
        publishActual()
    }

    func forget(_ aux: UUID) {
        links[aux] = nil; revisions[aux] = nil; failures[aux] = nil; desired[aux] = nil
        publishActual()
    }

    /// Besteht die Verbindung noch so, wie sie jetzt sein soll (Quelle, Generation, Bus, Ziel,
    /// Format)? Ein Ratewechsel des Instruments verlangt damit eine neue Verbindung (Codex M4-02).
    func isCurrent(_ aux: UUID, source: AVAudioUnit, generation: UInt64, bus: Int, target: AVAudioNode,
                   rate: Double, channels: Int) -> Bool {
        guard let l = links[aux] else { return false }
        return l.source === source && l.generation == generation && l.bus == bus && l.target === target
            && l.rate == rate && l.channels == channels
    }
}
