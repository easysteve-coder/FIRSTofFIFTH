import Atomics

// MARK: - Übergabebeleg der Song-Lage (Etappe 8a Schritt 3, Codex 45)
//
// Der Tick bestätigt jeden gespielten Song-Puls mit einem Beleg: Sitzung, Kartenfassung, geplante Ausgabezeit, Lage im
// Stück, Pulsdauer und Art der Kante. Renderer und Recorder der linearen Audiospur rechnen daraus mit der `TempoMap`
// derselben Fassung Frames — nur über bestätigte Pulse, nie über eine Sollkante aus dem Plan.
//
// Ein Schreiber (Tick-Thread im Tick-Zutritt), beliebig viele Leser (Audio-Threads, Main). Je Platz ein Seqlock aus
// Atomics wie `BarClock`: ungerade während des Schreibens. Ein Leser fragt eine Sequenznummer ab und bekommt den Beleg
// nur, wenn der Platz genau diese Nummer trägt — überschriebene oder noch nicht geschriebene Belege meldet er als
// fehlend. Kein Allokieren, kein Warten.

struct SongPulseRecord: Equatable {
    enum Kind: UInt8 {
        /// Erster Puls eines Song-Laufs (Sitzungsbeginn oder Einstieg im Lauf).
        case entry = 1
        /// Folgepuls (Song-Puls = vorheriger + 1, gleicher Abschnitt).
        case pulse = 2
        /// Regulärer Abschnittswechsel (auch Tempokante): stetig in der Stückzeit.
        case section = 3
        /// Echter Sprung (Locate, Cycle, Song-Loop-Naht): Lage nicht Vorgänger + 1 oder erzwungener Sprung.
        case jump = 4
        /// Natürliches Songende: Endkante T (exklusiv), danach kein Beleg dieser Sitzung.
        case end = 5
        /// Ende an einer nicht ausführbaren Kartenkante (R46-01): wie `end`, mit eigenem Grund.
        case fault = 6
    }
    var seq: UInt64
    var session: UInt32
    /// Fassung der `TempoMap` (0 = Lauf ohne Karte).
    var map: UInt64
    /// Geplante Ausgabezeit des Pulses (Host-Zeit, mit Verspätungsverschiebung).
    var host: UInt64
    var songPulse: Int
    /// Nominale Pulsdauer ab diesem Puls in Host-Ticks (ungerundet).
    var pulseTicks: Double
    var kind: Kind
    /// Zählt echte Sprünge der Sitzung; steigt auch bei einem erzwungenen Sprung ohne Lageabweichung (volle 32 Bit).
    var jump: UInt32
    /// Zeitlücke vor diesem Beleg (R46-02): der Abstand zum vorigen weicht von dessen Pulsdauer ab — der Leser setzt hier
    /// neu an und lässt die Lücke stumm. Kann zugleich mit einem Sprung vorliegen.
    var gap: Bool = false
}

final class SongPulseRing {
    static let capacity = 512                      // Zweierpotenz; > 2 s Vorgeschichte bei 300 BPM (120 Pulse/s)
    private let mask = SongPulseRing.capacity - 1
    private let vers:  UnsafeMutablePointer<UnsafeAtomic<UInt64>>
    private let hosts: UnsafeMutablePointer<UnsafeAtomic<UInt64>>
    private let maps:  UnsafeMutablePointer<UnsafeAtomic<UInt64>>
    private let songs: UnsafeMutablePointer<UnsafeAtomic<Int>>
    private let ticks: UnsafeMutablePointer<UnsafeAtomic<UInt64>>
    /// session << 32 | gap << 8 | kind.
    private let metas: UnsafeMutablePointer<UnsafeAtomic<UInt64>>
    private let jumps: UnsafeMutablePointer<UnsafeAtomic<UInt32>>
    /// Höchste vollständig geschriebene Sequenznummer (0 = keine). Sequenzen sind < 2^62 (bei 120 Pulsen/s nach
    /// über 10^9 Jahren erreicht); Anfragen darüber oder über `latest` sind ungültig (R46-05).
    private let latest = ManagedAtomic<UInt64>(0)
    private var nextSeq: UInt64 = 1               // nur der Schreiber

    init() {
        let n = Self.capacity
        vers = .allocate(capacity: n); hosts = .allocate(capacity: n); maps = .allocate(capacity: n)
        songs = .allocate(capacity: n); ticks = .allocate(capacity: n); metas = .allocate(capacity: n)
        jumps = .allocate(capacity: n)
        for i in 0..<n {
            (vers + i).initialize(to: .create(0)); (hosts + i).initialize(to: .create(0))
            (maps + i).initialize(to: .create(0)); (songs + i).initialize(to: .create(-1))
            (ticks + i).initialize(to: .create(0)); (metas + i).initialize(to: .create(0))
            (jumps + i).initialize(to: .create(0))
        }
    }

    deinit {
        for i in 0..<Self.capacity {
            vers[i].destroy(); hosts[i].destroy(); maps[i].destroy(); songs[i].destroy(); ticks[i].destroy(); metas[i].destroy()
            jumps[i].destroy()
        }
        jumps.deallocate()
        vers.deallocate(); hosts.deallocate(); maps.deallocate(); songs.deallocate(); ticks.deallocate(); metas.deallocate()
    }

    /// Tick-Thread. Liefert die Sequenznummer des Belegs.
    @discardableResult
    func push(session: UInt32, map: UInt64, host: UInt64, songPulse: Int, pulseTicks: Double,
              kind: SongPulseRecord.Kind, jump: UInt32, gap: Bool = false) -> UInt64 {
        let seq = nextSeq
        nextSeq &+= 1
        let i = Int(truncatingIfNeeded: seq) & mask
        vers[i].store(seq &* 2 &- 1, ordering: .relaxed)            // ungerade: Schreiben läuft
        atomicMemoryFence(ordering: .releasing)
        hosts[i].store(host, ordering: .relaxed)
        maps[i].store(map, ordering: .relaxed)
        songs[i].store(songPulse, ordering: .relaxed)
        ticks[i].store(pulseTicks.bitPattern, ordering: .relaxed)
        metas[i].store(UInt64(session) << 32 | (gap ? 1 << 8 : 0) | UInt64(kind.rawValue), ordering: .relaxed)
        jumps[i].store(jump, ordering: .relaxed)
        vers[i].store(seq &* 2, ordering: .releasing)               // gerade: fertig
        latest.store(seq, ordering: .releasing)
        return seq
    }

    /// Beleg mit Sequenznummer `seq`; nil = noch nicht geschrieben, überschrieben oder gerade im Umbau.
    func record(_ seq: UInt64) -> SongPulseRecord? {
        guard seq > 0, seq <= latest.load(ordering: .acquiring) else { return nil }   // nie Künftiges (R46-05)
        let i = Int(truncatingIfNeeded: seq) & mask
        for _ in 0..<4 {
            let v1 = vers[i].load(ordering: .acquiring)
            guard v1 == seq &* 2 else { return nil }
            let host = hosts[i].load(ordering: .relaxed), map = maps[i].load(ordering: .relaxed)
            let sp = songs[i].load(ordering: .relaxed), pt = ticks[i].load(ordering: .relaxed)
            let meta = metas[i].load(ordering: .relaxed), jp = jumps[i].load(ordering: .relaxed)
            atomicMemoryFence(ordering: .acquiring)
            guard vers[i].load(ordering: .relaxed) == v1 else { continue }
            guard let kind = SongPulseRecord.Kind(rawValue: UInt8(meta & 0xFF)) else { return nil }
            return SongPulseRecord(seq: seq, session: UInt32(meta >> 32), map: map, host: host, songPulse: sp,
                                   pulseTicks: Double(bitPattern: pt), kind: kind, jump: jp,
                                   gap: (meta >> 8) & 1 == 1)
        }
        return nil
    }

    /// Höchste vollständig geschriebene Sequenznummer.
    var latestSeq: UInt64 { latest.load(ordering: .acquiring) }

    /// Jüngster vollständiger Beleg.
    func last() -> SongPulseRecord? { record(latest.load(ordering: .acquiring)) }
}

/// Endkanten der zuletzt beendeten Sitzungen (R49-01): vier Plätze, je Sitzung `session & 3`. Main trägt die Kante im
/// Stoppabschluss ein, bevor eine neue Sitzung beginnen kann; Audio-Callbacks lesen wartefrei. Ein Platz wird erst von der
/// vierten folgenden Sitzung überschrieben.
final class SessionEndHistory {
    private let slots: UnsafeMutablePointer<UnsafeAtomic<DoubleWord>>
    init() {
        slots = .allocate(capacity: 4)
        for i in 0..<4 { (slots + i).initialize(to: .create(DoubleWord(first: 0, second: 0))) }
    }
    deinit { for i in 0..<4 { slots[i].destroy() }; slots.deallocate() }

    /// Main. `edge`: Endbeleg (`second` = Sitzung | 1 << 32). Gehört er nicht zu `session`, gilt die Sitzung als ohne
    /// Kante beendet (Kante 0: abgelöste Puffer werden ganz verworfen).
    func record(session: UInt32, edge: DoubleWord) {
        let tag = UInt(session) | 1 << 32
        let v = edge.second == tag ? edge : DoubleWord(first: 0, second: tag)
        slots[Int(session & 3)].store(v, ordering: .sequentiallyConsistent)
    }

    /// Echtzeit: Kante der beendeten Sitzung oder nil (unbekannt).
    @inline(__always) func edge(of session: UInt32) -> UInt64? {
        if case .archived(let e) = state(of: session) { return e }
        return nil
    }

    enum State: Equatable {
        /// Abgelegt: endgültiges Ende der Sitzung (0 = ohne Kante beendet).
        case archived(UInt64)
        /// Noch nicht abgelegt: auf dem Platz steht eine frühere Sitzung (oder nichts). Solange gilt, ist keine spätere
        /// Sitzung gestartet — Main legt ab, bevor eine neue beginnen kann.
        case notYet
        /// Verdrängt: eine spätere Sitzung belegt den Platz; über diese Sitzung ist nichts mehr sicher (R53-01).
        case superseded
    }

    /// Echtzeit (R53-01): Stand der Sitzung im Platz. Sitzungsnummern laufen mit Überlauf; „später“ = positiver Abstand
    /// im Halbkreis (R54-03): gilt, solange ein Leser nicht über 2³¹ − 1 Sitzungen hinweg pausiert — bei einer
    /// Sitzung je Start und Stopp physikalisch ausgeschlossen. Genau 2³¹ Abstand gilt als früher (`.notYet`).
    @inline(__always) func state(of session: UInt32) -> State {
        let v = slots[Int(session & 3)].load(ordering: .sequentiallyConsistent)
        guard v.second & (1 << 32) != 0 else { return .notYet }
        let s = UInt32(truncatingIfNeeded: v.second)
        if s == session { return .archived(UInt64(v.first)) }
        return Int32(bitPattern: s &- session) > 0 ? .superseded : .notYet
    }
}
