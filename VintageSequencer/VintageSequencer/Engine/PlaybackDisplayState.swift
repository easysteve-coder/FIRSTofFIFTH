import Combine
import Foundation

/// Playhead einer Spur (v1.20.7). Nur die Blatt-Views dieser Spur beobachten ihn; ein
/// Step-Wechsel einer Spur weckt nicht mehr die LEDs aller Spuren (Codex GUI-P02).
final class TrackPlayhead: ObservableObject {
    /// Ein Anschlag (v1.20.19, Codex R15-06): Step, Beginn in Hostzeit (0 = unbekannt) und
    /// laufende Nummer. Ein wiederholter Step (Ein-Step-Spur) ist ein neuer Anschlag mit neuer
    /// Nummer; der Fortschritt langer Steps beginnt daran neu und rechnet ab `start`.
    struct Hit: Equatable {
        var step: Int = -1
        var start: UInt64 = 0
        var generation: UInt64 = 0
    }
    @Published fileprivate(set) var hit = Hit()
    /// Aktuell beleuchteter Step, −1 = keiner.
    var step: Int { hit.step }
}

/// Hochfrequenter Playback-Anzeigezustand, getrennt von `SequencerEngine`.
///
/// **Ab v1.20.7** je Track-Identität ein eigener `TrackPlayhead` statt eines Arrays über alle
/// Track-Indizes. Das Objekt selbst veröffentlicht nichts; wer es als `EnvironmentObject`
/// hält, wird nie durch Playhead-Wechsel invalidiert.
///
/// **Zustellung** (Codex GUI-P03): Updates kommen mit ihrem geplanten Tick-Zeitpunkt in eine
/// begrenzte Warteschlange; genau ein Wecker steht auf dem frühesten. Beim Wecken werden
/// alle fälligen Einträge angewandt, je Spur nur der neueste — veraltete Zwischenbilder
/// (Rückstau nach Main-Last) entfallen. `cancelPending` verwirft alles noch nicht Gezeigte
/// (Stop, neue Sitzung). Musikalisches Timing berührt das nicht: es ist reine Anzeige.
///
/// Nur Main-Thread.
final class PlaybackDisplayState: ObservableObject {

    private var heads: [UUID: TrackPlayhead] = [:]

    /// Playhead einer Spur; wird bei Bedarf angelegt.
    func playhead(for id: UUID) -> TrackPlayhead {
        if let h = heads[id] { return h }
        let h = TrackPlayhead()
        heads[id] = h
        return h
    }

    /// Aktueller Step einer Spur (−1 = keiner).
    func step(of id: UUID) -> Int { heads[id]?.step ?? -1 }

    /// Setzt den Step einer Spur; veröffentlicht nur bei Änderung. Mit `start` (Hostzeit des
    /// Anschlags) zählt auch derselbe Step mit neuem Beginn als Änderung.
    func set(_ id: UUID, step: Int, start: UInt64? = nil) {
        let h = playhead(for: id)
        if let start {
            guard h.hit.step != step || h.hit.start != start else { return }
            h.hit = TrackPlayhead.Hit(step: step, start: start, generation: h.hit.generation &+ 1)
        } else if h.hit.step != step {
            h.hit = TrackPlayhead.Hit(step: step, start: 0, generation: h.hit.generation &+ 1)
        }
    }

    /// Alle Playheads aus, außer den genannten Spuren (Patternwechsel: das neue Pattern darf
    /// schon Updates bekommen haben, bevor Main den Wechsel nachzieht).
    /// Noch nicht gezeigte Updates anderer Spuren fallen mit weg.
    func clearAll(except keep: Set<UUID> = []) {
        pending.removeAll { !keep.contains($0.id) }
        for (id, _) in heads where !keep.contains(id) { set(id, step: -1) }
    }

    /// Entfernt Playheads von Spuren, die es nicht mehr gibt — auch ihre noch nicht gezeigten
    /// Updates, sonst legte die Zustellung den gelöschten Playhead wieder an (Codex AR-03).
    func prune(keeping live: Set<UUID>) {
        for id in heads.keys where !live.contains(id) { heads[id] = nil }
        pending.removeAll { !live.contains($0.id) }
    }

    // MARK: Zustellung zum geplanten Zeitpunkt

    struct Pending { let due: UInt64; let id: UUID; let step: Int }
    /// Obergrenze der Warteschlange; darüber wird das älteste Update verworfen — nie vorzeitig
    /// angewandt (Codex AR-04). Reine Anzeige: die LED überspringt dann einen Step.
    static let capacity = 4096
    private(set) var pending: [Pending] = []
    private var wakeup: DispatchWorkItem?
    private var wakeupDue: UInt64 = .max
    /// Zeitquelle (Tests ersetzen sie).
    var now: () -> UInt64 = { mach_absolute_time() }
    /// Zahl der Wecker-Durchläufe (Diagnose/Tests).
    private(set) var deliveries = 0
    /// Kürzester Abstand zweier Zustellungen (v1.20.10): jede Zustellung löst einen Layout-/
    /// Render-Durchlauf des Fensters aus; Spuren mit eigenen Zeitpunkten (Polyrhythmik) ergäben
    /// sonst Hunderte pro Sekunde. Ein Bildschirmbild — feiner ist ohnehin nicht sichtbar.
    static let minDeliveryGap: UInt64 = HostTime.nanosToMachTime(16_000_000)
    private var lastDelivery: UInt64 = 0

    /// Merkt ein Update für `due` (Hostzeit) vor.
    func schedule(_ id: UUID, step: Int, at due: UInt64) {
        // Meist in Zeitordnung: anhängen; sonst sortiert einfügen.
        if let last = pending.last, last.due > due {
            let i = pending.firstIndex { $0.due > due } ?? pending.count
            pending.insert(Pending(due: due, id: id, step: step), at: i)
        } else {
            pending.append(Pending(due: due, id: id, step: step))
        }
        if pending.count > Self.capacity { pending.removeFirst(pending.count - Self.capacity) }
        armWakeup()
    }

    /// Verwirft alle noch nicht gezeigten Updates.
    func cancelPending() {
        pending.removeAll(keepingCapacity: true)
        wakeup?.cancel(); wakeup = nil; wakeupDue = .max
        lastDelivery = 0            // neue Sitzung: erste Zustellung ohne Drosselwartezeit
    }

    /// Wendet alles an, was bis `limit` fällig ist (je Spur der neueste Stand).
    func deliverDue() {
        wakeup = nil; wakeupDue = .max
        let t = now()
        lastDelivery = t
        apply(upTo: t)
        armWakeup()
    }

    private func apply(upTo limit: UInt64) {
        let n = pending.firstIndex { $0.due > limit } ?? pending.count
        guard n > 0 else { return }
        deliveries += 1
        var latest: [UUID: (step: Int, due: UInt64)] = [:]
        for p in pending[..<n] { latest[p.id] = (p.step, p.due) }
        pending.removeFirst(n)
        for (id, hit) in latest { set(id, step: hit.step, start: hit.due) }
    }

    private func armWakeup() {
        guard let first = pending.first else { return }
        let due = max(first.due, lastDelivery &+ Self.minDeliveryGap)
        guard due < wakeupDue else { return }
        wakeup?.cancel()
        let t = now()
        let delay = due > t ? Double(HostTime.machToNanos(due - t)) / 1e9 : 0
        let item = DispatchWorkItem { [weak self] in self?.deliverDue() }
        wakeup = item
        wakeupDue = due
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }
}
