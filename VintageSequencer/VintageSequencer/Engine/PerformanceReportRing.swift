import Atomics

// MARK: - Meldungen des Takt-Threads für „Performance aufnehmen“ (v1.20.264, Codex 36)
//
// Die Mitschrift beruht nur auf dem, was der Takt-Thread wirklich gespielt hat: Er meldet den Beginn am Taktstrich,
// jeden Wechsel des klingenden Patterns und jeden neuen Stumm-/Solo-Stand (Kennung `perfStamp` des Bundles, Main
// führt zu jeder Kennung den Stand aller Patterns). Nach dem Stopp kommen keine Meldungen mehr; Eingaben danach
// erreichen die Aufnahme nicht.

struct PerformanceReport {
    /// Auftrag (Sitzung << 32 | Aufnahmekennung).
    var key: UInt64
    var pulse: Int
    /// Geplante Ausgabezeit des Pulses (Host-Zeit, mit Verspätungsverschiebung).
    var host: UInt64 = 0
    var pattern: Int
    var stamp: UInt32
    /// Beginn der Mitschrift (erster Taktstrich nach dem Einschalten).
    var start: Bool
    /// Tempo des Pulses unter INT (Codex 45); 0 unter EXT. Ein Wechsel erzeugt eine Meldung.
    var bpm: Double = 0
}

/// SPSC: Produzent Takt-Thread (im Tick-Zutritt), Konsument Main. Fester Speicher, wartefrei.
final class PerformanceReportRing {
    static let capacity = 1024                     // Zweierpotenz
    private let mask = PerformanceReportRing.capacity - 1
    private let slots: UnsafeMutablePointer<PerformanceReport>
    private let head = ManagedAtomic<Int>(0)
    private let tail = ManagedAtomic<Int>(0)
    /// Verlorene Meldungen (voller Ring): Auftrag der verlorenen Meldung, der größte gewinnt (Aufträge steigen). Nur
    /// diesem Auftrag zugerechnet (R38-03): ein später Verlust eines alten Auftrags verwirft keinen neuen.
    let lostKey = ManagedAtomic<UInt64>(0)

    init() {
        slots = .allocate(capacity: Self.capacity)
        slots.initialize(repeating: PerformanceReport(key: 0, pulse: 0, pattern: -1, stamp: 0, start: false),
                         count: Self.capacity)
    }
    deinit { slots.deallocate() }

    /// Takt-Thread.
    func push(_ r: PerformanceReport) {
        let t = tail.load(ordering: .relaxed)
        guard t &- head.load(ordering: .acquiring) < Self.capacity else {
            var cur = lostKey.load(ordering: .relaxed)
            while r.key > cur {
                let (done, seen) = lostKey.compareExchange(expected: cur, desired: r.key, ordering: .releasing)
                if done { break }
                cur = seen
            }
            return
        }
        slots[t & mask] = r
        tail.store(t &+ 1, ordering: .releasing)
    }

    /// Main: alle vorliegenden Meldungen.
    func drain() -> [PerformanceReport] {
        let h = head.load(ordering: .relaxed)
        let t = tail.load(ordering: .acquiring)
        guard t != h else { return [] }
        var out: [PerformanceReport] = []
        out.reserveCapacity(t &- h)
        var i = h
        while i != t { out.append(slots[i & mask]); i &+= 1 }
        head.store(t, ordering: .releasing)
        return out
    }
}
