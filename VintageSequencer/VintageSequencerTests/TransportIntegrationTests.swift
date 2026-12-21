import Testing
import Foundation
@testable import VintageSequencer

// v1.20.0 — Integrations-Gates des Transportbesitzes (Codex v5b „Verbindliche Nachweise“):
// atomare Hülle mit erzwungenen Verlusten, Aktivierungstoken alter Pulse, Stoppzeit gegen
// Songende, Messung der Wiederholungen. Ton aus (Master 0, kein Gerät nötig).

private func arm(_ engine: SequencerEngine) {
    let lane = engine.patterns[0].tracks[0].lane
    lane.stepCount = 16
    for i in 0..<16 { lane.steps[i].isActive = true; lane.steps[i].notes = [60]; lane.steps[i].probability = 1 }
}
private let gap: UInt64 = 20_000_000
private func future() -> UInt64 { mach_absolute_time() + 5_000_000_000 }

@MainActor @Suite(.serialized) struct TransportIntegrationTests {

    /// Gate 1: Ein Befehl, dessen CAS verliert, entscheidet mit dem neu gelesenen Wert neu —
    /// auch mehrfach. FC liest `mainBusy·f`, Main verlässt inzwischen nach `running`: FC stoppt.
    @Test func lostCASIsDecidedAgainWithTheNewValue() {
        let engine = SequencerEngine()
        engine.setClockMode(.external)
        defer { engine.stop() }
        let armed = engine._transportWord
        var busy = armed; busy.phase = .mainBusy; busy.follow = true
        engine._storeTransport(busy)
        var calls = 0
        var running = busy; running.phase = .running; running.follow = false; running.activation = busy.nextActivation()
        let r = engine._transition { w in
            calls += 1
            if calls == 1 { engine._storeTransport(running) }        // Main gewinnt dazwischen
            if calls == 2 { var x = running; x.activation = x.nextActivation(); engine._storeTransport(x) }   // erneut
            return TransportCore.midi(.stop, w)
        }
        #expect(calls == 3, "zweimal verloren, dreimal entschieden")
        #expect(r?.1.phase == .stopping, "\(String(describing: r))")
        #expect(engine._maxTransportRetries >= 2)
        // No-op: keine Wirkung, kein CAS, keine Wiederholung.
        engine._storeTransport(armed)
        calls = 0
        #expect(engine._transition { w in calls += 1; return TransportCore.midi(.stop, w) } == nil)
        #expect(calls == 1)
    }

    /// Gate 6: Ein vor einem Neustart erfasster EXT-Puls und ein INT-Token aus einer früheren
    /// INT-Aktivierung (INT→EXT→INT) werden abgewiesen; das aktuelle Token wird zugelassen.
    @Test func oldTokensAreRejectedAfterRestartAndSourceReturn() {
        let engine = SequencerEngine()
        engine.setClockMode(.external)
        defer { engine.stop() }
        engine._receive(.start)
        let a0 = engine._transportWord.activation
        #expect(engine._probeTick(.ext(a0)))
        engine._receive(.start)                                      // Neustart (Entscheidung A)
        let a1 = engine._transportWord.activation
        #expect(engine._transportWord.phase == .running && a1 != a0)
        #expect(!engine._probeTick(.ext(a0)), "alter Puls in der neuen Sitzung")
        #expect(engine._probeTick(.ext(a1)))
        engine.setClockMode(.internal)
        let i0 = engine._transportWord.activation
        engine.setClockMode(.external)
        engine.setClockMode(.internal)
        let i1 = engine._transportWord.activation
        #expect(i1 != i0)
        #expect(!engine._probeTick(.int(i0)), "alter INT-Callback nach INT→EXT→INT")
        #expect(!engine._probeTick(.ext(a1)), "EXT-Token in INT")
    }

    /// Gate 3/4 (Codex TP5-01): Songende für T geplant, Benutzer stoppt vor T → regulärer
    /// sofortiger Stopp (Flush, 0xFC jetzt). Neustart vor T: der Songende-Auftrag der alten
    /// Sitzung stoppt die neue nicht. Natürliches Ende bei T: ohne Flush.
    @Test func stopBeforeScheduledSongEndIsARegularStop() {
        let engine = SequencerEngine()
        arm(engine)
        engine.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1)], enabled: true, loops: false))
        engine.setClockMode(.external)
        engine.play()
        defer { engine.stop() }
        let t0 = future()
        for p in 0...96 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        let end = t0 + 96 * gap
        engine._stopIfSongEnded(now: end - 1)
        #expect(engine.isPlaying && engine._pendingSongStopHost == end)
        let out = observe(engine)
        engine._stopClock = end - 1
        engine.stop()                                                // vor T
        engine._stopClock = nil
        #expect(engine._lastStopWasNatural == false, "Benutzer-Stopp vor T: Flush und 0xFC")
        #expect(out.count(0xFC) == 1, "0xFC jetzt")
        engine.play()                                                // neue Sitzung vor T
        engine._stopIfSongEnded(now: end)
        #expect(engine.isPlaying, "alter Songende-Auftrag stoppt die neue Sitzung nicht")
        // Natürliches Ende der neuen Sitzung.
        let t1 = future()
        for p in 0...96 { engine._rt3aDriveOneExternalTick(at: t1 + UInt64(p) * gap) }
        let end1 = t1 + 96 * gap
        engine._stopIfSongEnded(now: end1 - 1)
        engine._stopIfSongEnded(now: end1)
        #expect(!engine.isPlaying && engine._lastStopWasNatural == true)
    }

    /// Gate 2: Stopp mit festgehaltenem Tick — UI sofort beendet, Abschluss aufgeschoben und
    /// gebunden an die Sitzung; ein 0xFA im Fenster setzt nur den Folgestart; nach dem Tick läuft
    /// genau eine neue Sitzung, die alte wurde genau einmal abgeschlossen.
    @Test func deferredStopWithFollowStartRunsOnceAfterTheTick() async throws {
        let engine = SequencerEngine()
        arm(engine)
        engine.setClockMode(.external)
        engine._receive(.start)
        defer { engine.stop() }
        let s0 = engine._transportWord.session
        let inside = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        engine._rt3aPausePoint = { inside.signal(); resume.wait() }
        let t = future()
        let tick = Thread { engine._rt3aDriveOneExternalTick(at: t) }
        tick.start()
        inside.wait()
        engine._receiveRT(.stop)
        engine.reconcileTransport()                                   // Spin läuft ab (150 ms), dann aufgeschoben
        #expect(!engine.isPlaying, "UI sofort beendet")
        #expect(engine._rt3bCleanupPending && engine._transportWord.phase == .stopping)
        engine._receiveRT(.start)                                     // nur Folgestart
        #expect(engine._transportWord.follow && engine._transportWord.session == s0)
        resume.signal()
        var waited = 0
        while engine._rt3bCleanupPending, waited < 2_000 { try await Task.sleep(nanoseconds: 10_000_000); waited += 10 }
        let w = engine._transportWord
        #expect(w.phase == .running && w.session != s0, "\(w)")
        #expect(engine.isPlaying)
    }

    /// Ausgaben beider Sendewege (RT und Main) mitzählen.
    final class Out: @unchecked Sendable {
        let lock = NSLock(); var bytes: [UInt8] = []
        func add(_ b: UInt8) { lock.lock(); bytes.append(b); lock.unlock() }
        func count(_ b: UInt8) -> Int { lock.lock(); defer { lock.unlock() }; return bytes.filter { $0 == b }.count }
    }
    private func observe(_ engine: SequencerEngine) -> Out {
        let o = Out()
        engine.midi._testSendObserver = { b0, _, _, _, _ in if b0 >= 0xF8 || b0 == 0xFA || b0 == 0xFC { o.add(b0) } }
        engine.midi._testMainSendObserver = { b, _ in if let f = b.first, f >= 0xF0 { o.add(f) } }
        return o
    }

    /// Codex TI-01: T ist schon vorbei, Main hat das Songende noch nicht abgearbeitet; ein
    /// Benutzer-Stopp gewinnt den CAS. Das Ende ist in den Ausgaben geschehen: kein Flush, kein
    /// zweites 0xFC.
    @Test func userStopAfterThePlannedEndKeepsTheEnding() {
        let engine = SequencerEngine()
        arm(engine)
        engine.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1)], enabled: true, loops: false))
        engine.setClockMode(.external)
        engine.play()
        let t0 = future()
        for p in 0...96 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        let end = t0 + 96 * gap
        let out = observe(engine)
        let flushes = engine.midi._flushCount
        engine._stopClock = end + 1                                  // Stopp-Abschluss nach T
        defer { engine._stopClock = nil }
        engine.stop()
        #expect(engine._lastStopWasNatural == true)
        #expect(engine.midi._flushCount == flushes, "kein Flush")
        #expect(out.count(0xFC) == 0, "kein zweites 0xFC")
    }

    /// Externer Stopp (R9e-05, R9j-02, R9k-01): Audio endet auf Paketzeit plus Vorlauf des siegreichen Stopps; ein
    /// zweiter Stopp ändert sie nicht, und jede Folgesitzung nimmt nur die Kante ihres eigenen Stopps.
    @Test func externalStopEdgeBelongsToItsSession() {
        let engine = SequencerEngine()
        engine.setClockMode(.external)
        defer { engine.stop(); engine._stopClock = nil }
        let base = mach_absolute_time() &+ 1_000_000_000
        engine._stopClock = base &+ 900_000_000                        // Main schließt deutlich später ab
        engine._receive(.start)
        #expect(engine.isPlaying)
        // Neustart in Sitzung A: Kante A.
        engine._receive(.start, packetTime: base)
        let edgeA = engine._lastAudioStopAt ?? 0
        #expect(edgeA > base && edgeA < base &+ 900_000_000)
        #expect(engine.isPlaying)
        // Stopp der Folgesitzung B: ihre eigene Kante, nicht die von A und nicht Mains Uhrzeit.
        engine._receive(.stop, packetTime: base &+ 100_000_000)
        let edgeB = engine._lastAudioStopAt ?? 0
        #expect(edgeB &- edgeA == 100_000_000)
        #expect(!engine.isPlaying)
        // Zweiter Stopp ohne laufende Sitzung: keine neue Kante, kein Abschluss.
        engine._lastAudioStopAt = nil
        engine._receive(.stop, packetTime: base &+ 200_000_000)
        #expect(engine._lastAudioStopAt == nil)
    }

    /// Codex TI-02: Ausgabe nach Ursprung. Externer Neustart und externer Stopp geben keine
    /// Transportbefehle aus; lokaler Stopp gibt 0xFC, lokales Play während eines Abschlusses im
    /// EXT-Modus 0xFA beim Start der Folgesitzung.
    @Test func transportOutputFollowsTheOrigin() async throws {
        let engine = SequencerEngine()
        engine.setClockMode(.external)
        defer { engine.stop() }
        engine._receive(.start)
        let out = observe(engine)
        engine._receive(.start)                                       // externer Neustart
        #expect(engine.isPlaying)
        #expect(out.count(0xFC) == 0 && out.count(0xFA) == 0, "externer Neustart: nichts ausgegeben")
        engine._receive(.stop)                                        // externer Stopp
        #expect(!engine.isPlaying && out.count(0xFC) == 0)
        engine._receive(.start)
        engine.stop()                                                 // lokaler Stopp
        #expect(out.count(0xFC) == 1)
        // Lokales Play während eines aufgeschobenen Abschlusses.
        engine._receive(.start)
        let inside = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        engine._rt3aPausePoint = { inside.signal(); resume.wait() }
        let t = future()
        let tick = Thread { engine._rt3aDriveOneExternalTick(at: t) }
        tick.start(); inside.wait()
        engine.stop()                                                 // aufgeschoben (Tick hängt)
        engine.play()                                                 // Folgestart
        let fa = out.count(0xFA)
        resume.signal()
        var waited = 0
        while engine._rt3bCleanupPending, waited < 2_000 { try await Task.sleep(nanoseconds: 10_000_000); waited += 10 }
        #expect(engine.isPlaying)
        #expect(out.count(0xFA) == fa + 1, "0xFA beim Start der Folgesitzung")
    }

    /// Codex TI-03: das Diagnose-Maximum sinkt nie, auch bei konkurrierenden Meldungen.
    @Test func retryMaximumNeverDecreases() async {
        let engine = SequencerEngine()
        engine._noteRetries(10)
        engine._noteRetries(2)
        #expect(engine._maxTransportRetries == 10)
        await withTaskGroup(of: Void.self) { g in
            for n in 0..<64 { g.addTask { await engine._noteRetries(n % 17 == 0 ? 40 : n % 13) } }
        }
        #expect(engine._maxTransportRetries == 40)
    }

    /// Codex TIR2-01/TIR3-02: Kontrollfluss im Fenster zwischen Zeitentscheidung und Flush. Die
    /// einmal getroffene Entscheidung „regulär“ bleibt: Flush wird aufgerufen, ein lokales 0xFC
    /// gesendet. Belegt nur den Kontrollfluss — keine Empfängerzeit, keine Zustellung.
    @Test func decisionBeforeTheFlushStaysRegularInTheWindow() {
        let engine = SequencerEngine()
        arm(engine)
        engine.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1)], enabled: true, loops: false))
        engine.setClockMode(.external)
        engine.play()
        let t0 = future()
        for p in 0...96 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        let end = t0 + 96 * gap
        let out = observe(engine)
        let flushes = engine.midi._flushCount
        engine._stopClock = end                                       // 0xFC (T+1) liegt noch vor uns
        engine._beforeFlushHook = { engine._stopClock = end + 10 }    // T verstreicht im Fenster
        defer { engine._stopClock = nil; engine._beforeFlushHook = nil }
        engine.stop()
        #expect(engine._lastStopWasNatural == false)
        #expect(engine.midi._flushCount == flushes + 1 && out.count(0xFC) == 1)
    }

    /// Codex TIR2-02: lokales Play setzt den Folgestart, 0xFC vom Master storniert ihn, 0xFA vom
    /// Master setzt ihn neu — der Start stammt vom Master, FoF gibt kein 0xFA aus. Ein lokaler
    /// Folgestart gibt genau ein 0xFA aus; ein Quellenwechsel verwirft ihn ohne Ausgabe.
    @Test func followStartOriginTravelsWithTheFollowBit() async throws {
        let engine = SequencerEngine()
        engine.setClockMode(.external)
        defer { engine.stop() }
        func holdStop(_ between: () -> Void) async throws {
            engine._receive(.start)
            let inside = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
            engine._rt3aPausePoint = { inside.signal(); resume.wait() }
            let t = future()
            Thread { engine._rt3aDriveOneExternalTick(at: t) }.start()
            inside.wait()
            engine.stop()                                             // aufgeschoben
            between()
            resume.signal()
            var waited = 0
            while engine._rt3bCleanupPending, waited < 2_000 { try await Task.sleep(nanoseconds: 10_000_000); waited += 10 }
        }
        let out = observe(engine)
        try await holdStop { engine.play(); engine._receiveRT(.stop); engine._receiveRT(.start) }
        #expect(engine.isPlaying && out.count(0xFA) == 0, "Start vom Master: kein 0xFA")
        try await holdStop { engine.play() }
        #expect(engine.isPlaying && out.count(0xFA) == 1, "lokaler Folgestart: ein 0xFA")
        try await holdStop { engine.play(); engine.setClockMode(.internal) }
        #expect(!engine.isPlaying && out.count(0xFA) == 1, "Quellenwechsel verwirft den Folgestart")
        engine.setClockMode(.external)
    }

    /// Codex TIR3-01: lokaler Start gewinnt den CAS, Main wird vor dem eigenen 0xFA unterbrochen,
    /// ein 0xFC vom Master wird vollständig verarbeitet. Danach: eigenes 0xFA, dann eigenes 0xFC —
    /// kein unbeendetes eigenes Startsignal. Für direkten Start und lokalen Folgestart.
    @Test func ownStartIsAlwaysFollowedByOwnStop() async throws {
        let engine = SequencerEngine()
        engine.setClockMode(.external)
        defer { engine.stop() }
        final class Seq: @unchecked Sendable { let l = NSLock(); var b: [UInt8] = []
            func add(_ x: UInt8) { l.lock(); b.append(x); l.unlock() }
            var all: [UInt8] { l.lock(); defer { l.unlock() }; return b } }
        let seq = Seq()
        engine.midi._testMainSendObserver = { b, _ in if let f = b.first, f == 0xFA || f == 0xFC { seq.add(f) } }
        engine.midi._testSendObserver = { b0, _, _, _, _ in if b0 == 0xFA || b0 == 0xFC { seq.add(b0) } }
        // Direkter lokaler Start.
        engine._afterStartCASHook = { engine._receiveRT(.stop) }      // Master stoppt im Fenster
        engine.play()
        engine._afterStartCASHook = nil
        engine.reconcileTransport()
        #expect(!engine.isPlaying)
        #expect(seq.all == [0xFA, 0xFC], "\(seq.all)")
        // Lokaler Folgestart nach einem aufgeschobenen Abschluss.
        engine._receive(.start)
        let inside = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        engine._rt3aPausePoint = { inside.signal(); resume.wait() }
        let t = future()
        Thread { engine._rt3aDriveOneExternalTick(at: t) }.start()
        inside.wait()
        engine.stop(); engine.play()                                   // lokaler Stopp + Folgestart
        engine._afterStartCASHook = { engine._receiveRT(.stop) }
        resume.signal()
        var waited = 0
        while engine._rt3bCleanupPending || engine._afterStartCASHook != nil, waited < 2_000 {
            try await Task.sleep(nanoseconds: 10_000_000); waited += 10
        }
        engine._afterStartCASHook = nil
        engine.reconcileTransport()
        #expect(!engine.isPlaying)
        #expect(seq.all == [0xFA, 0xFC, 0xFC, 0xFA, 0xFC], "lokaler Stopp, eigener Start, eigener Abschluss: \(seq.all)")
    }

    /// Codex TIR4-01: eigene INT-Startausgabe (vom Tick gesendet) wird nach Quellenwechsel und
    /// externem Stopp bzw. Neustart mit eigenem 0xFC abgeschlossen; eine danach rein vom Master
    /// gestartete Sitzung erbt den Beleg nicht. Stopp vor dem ersten INT-0xFA: kein 0xFC.
    @Test func ownInternalStartIsClosedAfterSourceSwitchAndExternalStop() {
        final class Seq: @unchecked Sendable { let l = NSLock(); var b: [UInt8] = []
            func add(_ x: UInt8) { l.lock(); b.append(x); l.unlock() }
            var all: [UInt8] { l.lock(); defer { l.unlock() }; return b }
            func clear() { l.lock(); b = []; l.unlock() } }
        let engine = SequencerEngine()
        defer { engine.stop() }
        let seq = Seq()
        engine.midi._testMainSendObserver = { b, _ in if let f = b.first, f == 0xFA || f == 0xFC { seq.add(f) } }
        engine.midi._testSendObserver = { b0, _, _, _, _ in if b0 == 0xFA || b0 == 0xFC { seq.add(b0) } }
        for restart in [false, true] {
            seq.clear()
            engine.setClockMode(.internal)
            engine.play()
            engine.clockTick(at: future())                           // erster INT-Tick: 0xFA
            #expect(seq.all.first == 0xFA)
            engine.setClockMode(.external)                            // Sitzung läuft weiter
            engine._receive(restart ? .start : .stop)                 // Master stoppt bzw. startet neu
            #expect(seq.all == [0xFA, 0xFC], "restart \(restart): \(seq.all)")
            #expect(engine.isPlaying == restart)
            if restart {                                              // neue Master-Sitzung: erbt nichts
                engine._receive(.stop)
                #expect(seq.all == [0xFA, 0xFC], "kein eigenes 0xFC für die Master-Sitzung")
            }
        }
        // Quellenwechsel vor dem ersten tatsächlichen INT-0xFA (Codex R5, deterministisch: die
        // ClockSource wird zurückgehalten, das 0xFA bleibt nur vorgemerkt): externer Stopp gibt
        // weder Start noch Abschluss aus — kein erfundener Startbeleg.
        seq.clear()
        engine.setClockMode(.internal)
        engine._holdClockSource = true
        engine.play()
        #expect(engine._s01MidiStartPending, "0xFA vorgemerkt, nicht gesendet")
        engine.setClockMode(.external)
        engine._holdClockSource = false
        engine._receive(.stop)
        #expect(seq.all.isEmpty, "\(seq.all)")
    }
}
