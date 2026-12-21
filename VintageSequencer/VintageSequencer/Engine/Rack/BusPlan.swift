import Foundation

// MARK: - Latenzausgleich der Busse (v1.20.238, Abstimmung 17)
//
// Ohne Ausgleich kommt das Effektsignal eines Busses um dessen Kettenlatenz `L_b` nach dem trockenen Signal seiner
// Sender. Rechnung nach Codex A17 (gruppenweise): Quellen und Busse, die über bestätigte Sends verbunden sind, bilden
// eine Gruppe. Je Gruppe `L = max L_b` (Frames). Alle Quellen der Gruppe planen um `L` früher (Notenqueue, Loop-,
// Linear-Vorlauf), ihr trockener Abgang hinter dem Kanalmixer verzögert um `L`, jeder Bus der Gruppe um `L − L_b`.
// Dann treffen alle Bus-Eingänge gemeinsam bei `G − L` ein, trockene Wege und Returns gemeinsam bei `G`. Quellen ohne
// Send bleiben unverändert.
//
// Erste Fassung (Codex A17, Entscheidung für den ersten Slice): Gruppen mit einer Multi-Out-Quelle (Instrument mit
// Aux oder Aux-Kanal) oder einem eingefrorenen Sender bleiben im bisherigen Modus und zeigen den Grund. Ebenso Gruppen,
// deren Gesamtvorlauf einer Quelle 250 ms übersteigt (`tooLarge`) oder in denen eine Latenzangabe unbrauchbar ist.
// Live-Spiel bekommt den vollen Ausgleich (Stephan 08.12.2026: „wie Logic“).

struct BusPlan: Equatable {
    enum Status: Equatable {
        /// Kein bestätigter Sender: nichts auszugleichen.
        case idle
        case aligned
        /// Multi-Out oder Freeze in der Gruppe: bisheriger Modus.
        case unsupported
        /// Gesamtvorlauf einer Quelle oder Verzögerung über der Grenze; `seconds` = benötigter Vorlauf.
        case tooLarge(seconds: Double)
        case invalid
    }

    /// Eine Quelle mit bestätigten Sends.
    struct Source: Equatable {
        let id: UUID
        /// Eigener Vorlauf ohne Busausgleich (Instrument + Kette, ungekappt; Sekunden). NaN = ungültig.
        let base: Double
        /// Busse, auf die sie bestätigt sendet (Pre oder Post).
        let buses: Set<UUID>
        /// Multi-Out- oder eingefrorene Quelle: nicht in dieser Fassung.
        let eligible: Bool
    }

    /// Anzeige am Bus: eingesetzter Zustand oder „ausstehend“ (Wunsch weicht vom eingesetzten Plan ab).
    enum Display: Equatable { case status(Status), pending }

    /// Zusätzlicher Vorlauf = Verzögerung des trockenen Abgangs je Quelle (Frames).
    var extra: [UUID: Int] = [:]
    /// Verzögerung je Bus (Frames).
    var busDelays: [UUID: Int] = [:]
    var status: [UUID: Status] = [:]
    var rate: Double = 0

    func extraSeconds(_ id: UUID) -> Double { rate > 0 ? Double(extra[id] ?? 0) / rate : 0 }
    func busDelaySeconds(_ id: UUID) -> Double { rate > 0 ? Double(busDelays[id] ?? 0) / rate : 0 }

    /// - Parameters:
    ///   - buses: alle Bus-Kanäle mit ihrer Kettenlatenz (Effekte, Gates; Sekunden, ungekappt; NaN = ungültig)
    ///   - capacityFrames: größte Verzögerung einer Stufe
    ///   - maxTotal: größter Gesamtvorlauf einer Quelle (Sekunden)
    static func compute(sources: [Source], buses: [UUID: Double], rate: Double,
                        capacityFrames: Int, maxTotal: Double) -> BusPlan {
        var plan = BusPlan(rate: rate)
        for b in buses.keys { plan.busDelays[b] = 0; plan.status[b] = .idle }
        let senders = sources.filter { s in s.buses.contains { buses[$0] != nil } }
        for s in senders { plan.extra[s.id] = 0 }
        guard !senders.isEmpty else { return plan }
        let rateOK = rate.isFinite && rate >= 1_000 && rate <= 1_536_000

        // Gruppen: Union-Find über Quellen und Busse.
        var parent: [UUID: UUID] = [:]
        func find(_ x: UUID) -> UUID {
            var r = x
            while let p = parent[r], p != r { r = p }
            var y = x
            while let p = parent[y], p != r { parent[y] = r; y = p }
            return r
        }
        func union(_ a: UUID, _ b: UUID) {
            if parent[a] == nil { parent[a] = a }
            if parent[b] == nil { parent[b] = b }
            let ra = find(a), rb = find(b)
            if ra != rb { parent[ra] = rb }
        }
        for s in senders { for b in s.buses where buses[b] != nil { union(s.id, b) } }
        var groups: [UUID: (sources: [Source], buses: [UUID])] = [:]
        for s in senders { groups[find(s.id), default: ([], [])].sources.append(s) }
        for b in buses.keys where parent[b] != nil { groups[find(b), default: ([], [])].buses.append(b) }

        for g in groups.values {
            func mark(_ st: Status) { for b in g.buses { plan.status[b] = st } }
            guard g.sources.allSatisfy(\.eligible) else { mark(.unsupported); continue }
            let lat = g.buses.map { buses[$0] ?? .nan }
            guard rateOK, lat.allSatisfy(BranchPlan.valid), g.sources.allSatisfy({ BranchPlan.valid($0.base) }) else {
                mark(.invalid); continue
            }
            // Erst je Bus auf Frames quantisieren, dann Differenzen (wie `BranchPlan`).
            var frames: [UUID: Int] = [:]
            for b in g.buses { frames[b] = Int(((buses[b] ?? 0) * rate).rounded()) }
            let l = frames.values.max() ?? 0
            let need = (g.sources.map(\.base).max() ?? 0) + Double(l) / rate
            let limit = min(capacityFrames, Int((BranchPlan.maxDelay * rate).rounded(.down)))
            guard l <= limit, need <= maxTotal + 0.5 / rate else { mark(.tooLarge(seconds: need)); continue }
            for s in g.sources { plan.extra[s.id] = l }
            for b in g.buses { plan.busDelays[b] = l - (frames[b] ?? 0) }
            mark(.aligned)
        }
        return plan
    }
}
