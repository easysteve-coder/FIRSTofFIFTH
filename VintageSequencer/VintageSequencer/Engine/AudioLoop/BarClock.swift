import Foundation
import Atomics

// MARK: - BarClock (v1.15.0)
//
// Taktanker vom Tick-Thread an die Audio-Threads der Audio-Loops: „Takt n beginnt zur
// Host-Zeit t". Der Tick-Thread schreibt bei jedem Takt-Puls (Puls % 96 == 0) einen Anker mit
// dem vorausgeplanten Tick-Zeitpunkt; Wiedergabe und Aufnahme rechnen daraus ihren Ort im
// Loop. Damit folgen Loops derselben Zeitbasis wie MIDI-Ereignisse und gehostete
// Instrumente (Host-Zeitstempel), ohne dass Audio-Thread und Tick-Thread einander berühren.
//
// Speicher: vier Ankerplätze (Takt n liegt in Platz n % 4) mit je einer Sequenznummer
// (Seqlock). Einziger Schreiber der Anker: der Tick-Thread — auch der Sitzungsbeginn
// (`beginSession`) läuft dort, im selben Tick, der den Pulszähler auf 0 setzt (v1.15.1,
// Codex H4: vorher setzte Main zurück, der MIDI-Startpfad gar nicht). Main setzt nur das
// Sitzungsende (`stop(at:)`). Leser: beliebig viele, wartefrei mit begrenzter Wiederholung.
//
// Ende: Anker gelten nur für Host-Zeiten vor `endHost`. Beim Songende ist das der
// vorausgeplante Tick-Zeitpunkt des Endpulses (nicht der Moment, in dem Main reagiert).

final class BarClock {

    struct Anchor: Equatable {
        var bar:  Int
        var host: UInt64
        /// Puls (96 je Ganze) seit Sitzungsbeginn am Taktbeginn und Pulse dieses Takts (v1.20.35,
        /// feste Länge verkürzter Loops über Taktartwechsel). −1 = unbekannt (Tests ohne Tick).
        var pulse: Int = -1
        var barPulses: Int = 96
        /// Host-Ticks je Puls zu Taktbeginn (Tempo, v1.20.38); 0 = unbekannt.
        var pulseTicks: Int = 0
        /// Lage im Stück am Taktbeginn (Song-Puls, v1.20.167); −1 = kein Song-Lauf.
        var songPulse: Int = -1
        static let none = Anchor(bar: -1, host: 0)
        var isValid: Bool { bar >= 0 }
    }

    /// Die bis zu vier jüngsten Anker, einmal je Audio-Block gelesen.
    struct Window {
        var a0 = Anchor.none, a1 = Anchor.none, a2 = Anchor.none, a3 = Anchor.none
        /// Sitzungsende: ab hier keine Anker mehr (UInt64.max = läuft).
        var end: UInt64 = 0
        /// Sitzungsnummer (v1.20.49, Codex R8-05): jede `beginSession` zählt weiter.
        var session: UInt64 = 0
        /// Kein konsistentes Fenster lesbar (Sitzungswechsel im Gange): kein Zustandswechsel.
        var unstable = false
        /// Kartenfassung der Sitzung (Etappe 8a Schritt 3, Codex R47-06; 0 = ohne Karte): die Anker allein beschreiben
        /// die Lage im Stück nicht — lineare Aufnahme rechnet sie mit der Karte genau dieser Fassung (v1.20.313).
        /// Gehört zur Sitzung (gleicher Seqlock).
        var mapVersion: UInt64 = 0
        var mapped: Bool { mapVersion != 0 }

        /// Keine Sitzung bzw. zur Host-Zeit `h` beendet.
        @inline(__always)
        func isStopped(at h: UInt64) -> Bool {
            h >= end || !(a0.isValid || a1.isValid || a2.isValid || a3.isValid)
        }

        /// Teilblock ab Frame `from` eines Blocks (erster Frame zur Host-Zeit `h0`, `tpf` Ticks je Frame,
        /// `n` Frames): Ende bis zum nächsten Anker oder zum Sitzungsende im Block und der Anker, der für
        /// den Teilblock gilt (`.none` = keine Sitzung bzw. noch kein Anker; v1.20.177, Codex R9b-01).
        @inline(__always)
        func segment(h0: UInt64, tpf: Double, from: Int, count n: Int) -> (end: Int, anchor: Anchor) {
            let h = h0 &+ UInt64(Double(from) * tpf)
            var seg = n
            @inline(__always) func cut(_ t: UInt64) {
                guard t > h else { return }
                let k = Int((Double(t &- h0) / tpf).rounded(.up))
                if k > from, k < seg { seg = k }
            }
            if a0.isValid { cut(a0.host) }
            if a1.isValid { cut(a1.host) }
            if a2.isValid { cut(a2.host) }
            if a3.isValid { cut(a3.host) }
            if end != .max { cut(end) }
            return (seg, anchor(at: h))
        }

        /// Jüngster Anker mit `host ≤ h` (Takt, in dem `h` liegt).
        @inline(__always)
        func anchor(at h: UInt64) -> Anchor {
            guard h < end else { return .none }
            var best = Anchor.none
            if a0.isValid, a0.host <= h, a0.bar > best.bar { best = a0 }
            if a1.isValid, a1.host <= h, a1.bar > best.bar { best = a1 }
            if a2.isValid, a2.host <= h, a2.bar > best.bar { best = a2 }
            if a3.isValid, a3.host <= h, a3.bar > best.bar { best = a3 }
            return best
        }
    }

    // Je Platz: Sequenznummer, Takt, Host-Zeit. Rohspeicher mit `UnsafeAtomic` — im Tick- und
    // Audio-Pfad kein ARC-Verkehr.
    private let sessionA = ManagedAtomic<UInt64>(0)
    private let mappedA = ManagedAtomic<UInt64>(0)
    private let seqs  = UnsafeMutablePointer<UnsafeAtomic<UInt64>>.allocate(capacity: 4)
    private let bars  = UnsafeMutablePointer<UnsafeAtomic<Int>>.allocate(capacity: 4)
    private let hosts = UnsafeMutablePointer<UnsafeAtomic<UInt64>>.allocate(capacity: 4)
    private let pulses = UnsafeMutablePointer<UnsafeAtomic<Int>>.allocate(capacity: 4)
    private let barPulsesA = UnsafeMutablePointer<UnsafeAtomic<Int>>.allocate(capacity: 4)
    private let pulseTicksA = UnsafeMutablePointer<UnsafeAtomic<Int>>.allocate(capacity: 4)
    private let songPulsesA = UnsafeMutablePointer<UnsafeAtomic<Int>>.allocate(capacity: 4)
    /// Ende und die Sitzung, zu der es gehört, als ein Doppelwort (ab v1.20.185, Codex R9i-01, R9j-01): ein Ende für
    /// eine abgelöste Sitzung kann nie in eine neue geschrieben werden — der Vergleich-und-Tausch prüft beides auf
    /// einmal. `first` = Host-Zeit (`.max` = läuft), `second` = Transportsitzung << 32 | untere 32 Bit der (geraden)
    /// Ankersitzung (R9l-01: ein externer Stopp trifft das Fenster seiner Transportsitzung, auch wenn es erst nach ihm
    /// beginnt).
    private let endA = UnsafeAtomic<DoubleWord>.create(DoubleWord(first: 0, second: 0))

    /// Transportwort und Kante des externen Stopps (v1.20.191, R9p-01): ein Leser nimmt eine gewonnene externe Kante
    /// seiner Transportsitzung selbst aus dem Wort, ab dem CAS — ohne auf das Senken des Endes zu warten. Einmal von
    /// Main gesetzt, bevor eine Sitzung beginnt; gehalten (retained) bis zum Ende der Uhr.
    private var transportRef: Unmanaged<ManagedAtomic<UInt64>>?
    private var edgeRef: Unmanaged<ManagedAtomic<DoubleWord>>?
    func attachTransport(_ transport: ManagedAtomic<UInt64>, edge: ManagedAtomic<DoubleWord>) {
        precondition(transportRef == nil)
        transportRef = .passRetained(transport); edgeRef = .passRetained(edge)
    }

    /// Kante eines gewonnenen externen Stopps der Transportsitzung `ts`, sonst `.max`. RT-sicher.
    @inline(__always) private func wonExternalEdge(_ ts: UInt32) -> UInt64 {
        guard ts != 0, let t = transportRef, let e = edgeRef else { return .max }
        let w = TransportWord(packed: t._withUnsafeGuaranteedRef { $0.load(ordering: .sequentiallyConsistent) })
        guard w.phase == .stopping, w.extStop, w.session == ts else { return .max }
        let edge = e._withUnsafeGuaranteedRef { $0.load(ordering: .sequentiallyConsistent) }
        return edge.second == UInt(ts) | 1 << 32 ? UInt64(edge.first) : .max
    }

    /// Läuft eine Sitzung (Ende noch nicht gesetzt)?
    var isRunning: Bool { endA.load(ordering: .acquiring).first == .max }

    init() {
        for i in 0..<4 {
            (seqs + i).initialize(to: .create(0))
            (bars + i).initialize(to: .create(-1))
            (hosts + i).initialize(to: .create(0))
            (pulses + i).initialize(to: .create(-1))
            (barPulsesA + i).initialize(to: .create(96))
            (pulseTicksA + i).initialize(to: .create(0))
            (songPulsesA + i).initialize(to: .create(-1))
        }
    }

    deinit {
        transportRef?.release(); edgeRef?.release()
        for i in 0..<4 { seqs[i].destroy(); bars[i].destroy(); hosts[i].destroy() }
        seqs.deallocate(); bars.deallocate(); hosts.deallocate()
        for i in 0..<4 { pulses[i].destroy(); barPulsesA[i].destroy(); pulseTicksA[i].destroy() }
        pulses.deallocate(); barPulsesA.deallocate(); pulseTicksA.deallocate()
        for i in 0..<4 { songPulsesA[i].destroy() }
        songPulsesA.deallocate()
        endA.destroy()
    }

    // MARK: Schreiber (Tick-Thread)

    /// Takt `bar` beginnt zur Host-Zeit `host`. RT-sicher: nur Atomics.
    func publish(bar: Int, host: UInt64, pulse: Int = -1, barPulses: Int = 96, pulseTicks: Int = 0,
                 songPulse: Int = -1) {
        let i = bar & 3
        seqs[i].wrappingIncrement(ordering: .acquiringAndReleasing)   // ungerade: Schreiben läuft
        bars[i].store(bar, ordering: .relaxed)
        hosts[i].store(host, ordering: .relaxed)
        pulses[i].store(pulse, ordering: .relaxed)
        barPulsesA[i].store(barPulses, ordering: .relaxed)
        pulseTicksA[i].store(pulseTicks, ordering: .relaxed)
        songPulsesA[i].store(songPulse, ordering: .relaxed)
        seqs[i].wrappingIncrement(ordering: .releasing)               // gerade: fertig
    }

    /// Neue Sitzung (Tick-Thread, im Tick mit Puls 0, vor dessen `publish`): alte Anker
    /// verwerfen, Ende aufheben. RT-sicher.
    func beginSession(transport: UInt32 = 0, mapVersion: UInt64 = 0) {
        // Sitzung als Seqlock (v1.20.50, Codex R9-02): ungerade während des Umbaus; ein Fenster
        // gilt nur, wenn die Nummer vor und nach dem Lesen der Anker gleich und gerade ist.
        let next = sessionA.wrappingIncrementThenLoad(ordering: .acquiringAndReleasing) &+ 1   // künftige (gerade) Nummer
        defer { sessionA.wrappingIncrement(ordering: .releasing) }
        atomicMemoryFence(ordering: .releasing)
        mappedA.store(mapVersion, ordering: .relaxed)
        for i in 0..<4 {
            seqs[i].wrappingIncrement(ordering: .acquiringAndReleasing)
            bars[i].store(-1, ordering: .relaxed); hosts[i].store(0, ordering: .relaxed)
            seqs[i].wrappingIncrement(ordering: .releasing)
        }
        endA.store(DoubleWord(first: .max, second: UInt(transport) << 32 | UInt(next & 0xFFFF_FFFF)), ordering: .sequentiallyConsistent)
    }

    // MARK: Main

    /// Sitzungsende zur Host-Zeit `host` (Standard: jetzt). Ein späteres Ende verschiebt ein
    /// früheres nicht. Leser hören dort auf; eine laufende Aufnahme endet.
    /// Auch vom Tick-Thread (Songende, v1.20.177): nur nach unten, als Vergleich-und-Tausch, RT-sicher.
    func stop(at host: UInt64 = mach_absolute_time()) { lower(to: host, session: nil) }

    /// Ende senken (nur nach unten); mit `session` nur, solange das Ende zu dieser Sitzung gehört.
    @inline(__always) private func lower(to host: UInt64, session: UInt64? = nil, transport: UInt32? = nil) {
        var current = endA.load(ordering: .sequentiallyConsistent)
        while UInt(host) < current.first {
            if let session, current.second & 0xFFFF_FFFF != UInt(session & 0xFFFF_FFFF) { return }
            if let transport, current.second >> 32 != UInt(transport) { return }
            let (done, seen) = endA.compareExchange(expected: current, desired: DoubleWord(first: UInt(host), second: current.second),
                                                    ordering: .acquiringAndReleasing)
            if done { break }
            current = seen
        }
    }

    /// Nummer der laufenden Sitzung (gerade = stabil). RT-sicher.
    var sessionNumber: UInt64 { sessionA.load(ordering: .acquiring) }

    /// Ende nur für die Sitzung `session` (MIDI-Thread, externer Stopp; R9h-03, R9i-01, R9j-01): wirkt nur, solange das
    /// Ende dieser Sitzung gehört — geprüft im selben Vergleich-und-Tausch. RT-sicher.
    func stop(at host: UInt64, session: UInt64) {
        guard session & 1 == 0 else { return }
        lower(to: host, session: session)
    }

    /// Ende für das Fenster der Transportsitzung `transport` (≠ 0; externer Stopp, R9l-01). Gehört das laufende Fenster
    /// einer anderen, nichts — beginnt das Fenster erst danach, übernimmt der Tick die Kante selbst. RT-sicher.
    func stop(at host: UInt64, transport: UInt32) {
        guard transport != 0 else { return }
        lower(to: host, transport: transport)
    }

    // MARK: Leser (Audio-Threads)

    @inline(__always)
    private func read(_ i: Int) -> Anchor {
        for _ in 0..<4 {
            let s1 = seqs[i].load(ordering: .acquiring)
            guard s1 & 1 == 0 else { continue }
            let bar = bars[i].load(ordering: .relaxed), host = hosts[i].load(ordering: .relaxed)
            let pulse = pulses[i].load(ordering: .relaxed), bp = barPulsesA[i].load(ordering: .relaxed)
            let pt = pulseTicksA[i].load(ordering: .relaxed), sp = songPulsesA[i].load(ordering: .relaxed)
            atomicMemoryFence(ordering: .acquiring)
            if seqs[i].load(ordering: .relaxed) == s1 {
                return Anchor(bar: bar, host: host, pulse: pulse, barPulses: bp, pulseTicks: pt, songPulse: sp)
            }
        }
        return .none
    }

    /// Sitzungsnummer (Seqlock-Zähler, ungerade = im Umbau). RT-sicher (Freeze, v1.20.116).
    var sessionCounter: UInt64 { sessionA.load(ordering: .acquiring) }

    /// Sitzungsende in Host-Zeit (`.max` = läuft, 0 = nie gestartet). RT-sicher (Freeze, v1.20.113).
    var endHostTime: UInt64 { UInt64(endA.load(ordering: .acquiring).first) }

    /// Momentaufnahme aller Anker; leer, solange der Transport steht. RT-sicher.
    func window() -> Window {
        for _ in 0..<4 {
            let s1 = sessionA.load(ordering: .acquiring)
            guard s1 & 1 == 0 else { continue }
            let e = endA.load(ordering: .acquiring)
            guard e.second & 0xFFFF_FFFF == UInt(s1 & 0xFFFF_FFFF) else { continue }   // Ende einer anderen Sitzung
            // Gewonnener externer Stopp dieser Transportsitzung: seine Kante gilt ab dem CAS (R9p-01).
            let ts = UInt32(truncatingIfNeeded: e.second >> 32)
            let x = wonExternalEdge(ts)
            let end = min(UInt64(e.first), x)
            guard end > 0 else { return Window() }
            var w = Window(a0: read(0), a1: read(1), a2: read(2), a3: read(3), end: end, session: s1 / 2)
            w.mapVersion = mappedA.load(ordering: .relaxed)
            atomicMemoryFence(ordering: .acquiring)
            // Auch das Ende gehört zur Momentaufnahme (R9m-02): wurde es gesenkt, während die Anker gelesen wurden
            // (etwa vor dem ersten Anker), noch einmal lesen — ein neuer Anker kommt nie mit einem überholten Ende.
            // … und auch eine inzwischen gewonnene externe Kante (R9q-02): ein nach dem CAS veröffentlichter Anker kommt
            // nie mit dem Ende von davor. Erst die Kante, dann das Ende (R9r-01): Main senkt das Ende, bevor er die Kante
            // löscht — ist sie schon gelöscht, sieht das folgende Lesen des Endes die Senkung.
            // Verglichen wird das wirksame Ende, nicht die Einzelwerte (R9s-01): bleibt es gleich, ist das Fenster gültig.
            let x2 = wonExternalEdge(ts)
            if sessionA.load(ordering: .sequentiallyConsistent) == s1 {
                let e2 = endA.load(ordering: .sequentiallyConsistent)
                if e2.second == e.second, min(UInt64(e2.first), x2) == end { return w }
            }
        }
        var w = Window(); w.unstable = true             // Sitzungswechsel im Gange: Block auslassen
        return w
    }
}
