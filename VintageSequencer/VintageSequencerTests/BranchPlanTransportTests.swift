import Testing
import Foundation
import AVFoundation
import Atomics
@testable import VintageSequencer

// v1.19.0 — Multi-Out, Schritt 4 (Codex M7-01/M7-02): Zweigpläne greifen nur bei nachweislich
// ruhendem Transport — Tor beim Transportbesitzer (Engine), nicht der Main-Spiegel des Racks.
// Summe auf 0, nichts ist zu hören. Main wartet per `Task.sleep`, nie per Schlaf oder RunLoop.

@MainActor @Suite(.serialized) struct BranchPlanTransportTests {

    private func setUp(_ rack: InstrumentRack, effects: [Double]) async throws -> (UUID, UUID) {
        MultiOutTestInstrument.register(); LatencyTestEffect.register()
        rack.setMasterVolume(0)
        var inst = [try await AVAudioUnit.instantiate(with: MultiOutTestInstrument.desc, options: [])]
        var fx: [AVAudioUnit] = []
        for l in effects {
            LatencyTestEffect.nextLatency = l
            fx.append(try await AVAudioUnit.instantiate(with: LatencyTestEffect.desc, options: []))
        }
        rack._instantiateOverride = { ref, done in
            if ref.subType == LatencyTestEffect.desc.componentSubType { done(fx.isEmpty ? nil : fx.removeFirst()) }
            else { done(inst.isEmpty ? nil : inst.removeFirst()) }
        }
        let id = try #require(rack.addChannel(name: "Inst"))
        rack.setInstrument(BranchDelayTests.multi, for: id)
        let aux = try #require(rack.addAuxChannel(for: id))
        return (id, aux)
    }

    private func frames(_ s: Double, _ rack: InstrumentRack) -> Int {
        Int((s * (rack.outputSampleRate ?? 48_000)).rounded())
    }

    /// v1.20.0: Main hält beim Einsetzen `mainBusy`. Ein 0xFA in diesem Fenster setzt nur den
    /// Folgestart; gestartet wird beim Verlassen, nach dem Einsetzen (Start nicht verloren).
    @Test func externalStartDuringPlanInstallationStartsAfterIt() {
        let engine = SequencerEngine()
        engine.setClockMode(.external)
        defer { engine.stop() }
        #expect(engine._extArmed)
        let session = engine._transportWord.session
        var ran = false
        let ok = engine.withQuiescentTransport {
            ran = true
            #expect(engine._transportWord.phase == .mainBusy, "Besitz während des Einsetzens")
            #expect(engine._receiveRT(.start))                    // 0xFA im Fenster: nur Folgestart
            #expect(!engine._isPlayingRT, "kein Tick während des Einsetzens")
        }
        #expect(ok && ran)
        #expect(engine._isPlayingRT && engine._transportWord.session == session,
                "danach läuft genau die vorbereitete Sitzung")
        engine.reconcileTransport()
        #expect(engine.isPlaying)
        // Ein laufender Transport ist nicht ruhend.
        #expect(!engine.withQuiescentTransport { Issue.record("darf nicht laufen") })
    }

    /// 0xFA und danach 0xFC im Fenster: der Folgestart ist storniert, die Sitzung bleibt bereit.
    @Test func externalStopDuringPlanInstallationCancelsTheStart() {
        let engine = SequencerEngine()
        engine.setClockMode(.external)
        defer { engine.stop() }
        #expect(engine.withQuiescentTransport {
            engine._receiveRT(.start); engine._receiveRT(.stop)
        })
        #expect(engine._extArmed && !engine.isPlaying)
    }

    /// Neu-Vorbereiten und 0xFA (Codex M9-01, jetzt TP4-04): ein 0xFA während der Vorbereitung
    /// startet beim Verlassen genau die neu vorbereitete Sitzung.
    @Test func externalStartDuringPreparationStartsTheNewSession() {
        let engine = SequencerEngine()
        engine.setClockMode(.external)
        defer { engine.stop() }
        let before = engine._transportWord.session
        engine._armPausePoint = { engine._receiveRT(.start) }
        engine.armExternalStart()
        engine._armPausePoint = nil
        let w = engine._transportWord
        #expect(w.phase == .running && w.session != before, "\(w)")
        #expect(engine.isPlaying, "Nachbereitung hat die UI übernommen")
    }

    /// Codex M9-02 neu (v1.20.0): extern gestartet, dann Wechsel auf INT — die Sitzung läuft mit
    /// neuer Aktivierung weiter, die ClockSource übernimmt. Wechsel im Abschluss mit gemerktem
    /// externem Folgestart: der Folgestart verfällt (TP4-03).
    @Test func switchToInternalKeepsARunningSessionAndDropsAnExternalFollowStart() {
        let engine = SequencerEngine()
        engine.setClockMode(.external)
        engine._receiveRT(.start)                                   // läuft, Main hat noch nichts getan
        let w0 = engine._transportWord
        engine.setClockMode(.internal)
        let w1 = engine._transportWord
        #expect(w1.phase == .running && w1.source == .int && w1.session == w0.session)
        #expect(w1.activation != w0.activation, "alte EXT-Pulse ungültig")
        #expect(engine.isPlaying)
        engine.stop()
        #expect(!engine.isPlaying && engine._transportWord.phase == .stopped)
        // Abschluss mit gemerktem externem Folgestart, dann INT: gestoppt.
        engine.setClockMode(.external)
        engine._receiveRT(.start)
        let inside = ManagedAtomic<Bool>(false)
        _ = inside
        engine._receiveRT(.start)                                   // Neustart: stopping·f
        #expect(engine._transportWord.phase == .stopping && engine._transportWord.follow)
        engine.setClockMode(.internal)                              // f verfällt, Abschluss läuft
        #expect(engine._transportWord.phase == .stopped && !engine.isPlaying, "\(engine._transportWord)")
    }

    /// Codex M9-03: eine negative Einzelangabe versteckt sich nicht in einer positiven Summe.
    @Test func negativeSingleLatencyMakesThePlanInvalid() async throws {
        let rack = InstrumentRack()
        let (id, aux) = try await setUp(rack, effects: [-0.010, 0.020])
        defer { rack.replaceAll([]) }
        rack.addEffect(BranchDelayTests.latencyFX, to: aux)
        rack.addEffect(BranchDelayTests.latencyFX, to: aux)
        #expect(rack.auxRouting.compensation[id] == .invalid)
        #expect(rack._appliedBranchPlan(id)?.delays.values.allSatisfy { $0 == 0 } == true)
    }

    /// Stopp mit festgehaltenem Tick: das Aufräumen wird aufgeschoben, der neue Plan wartet;
    /// erst nach dem Ende des Ticks und dem Aufräumen greift er.
    @Test func planWaitsForTheDeferredCleanup() async throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        let (id, aux) = try await setUp(rack, effects: [0.010])
        defer { rack.replaceAll([]) }
        #expect(rack._appliedBranchPlan(id)?.delays[id] == 0)
        engine.setClockMode(.external)
        engine.play()
        let inside = ManagedAtomic<Bool>(false), resume = DispatchSemaphore(value: 0)
        engine._rt3aPausePoint = { inside.store(true, ordering: .releasing); resume.wait() }
        let ts = mach_absolute_time() + SequencerEngine.nanosToMachTime(50_000_000)
        DispatchQueue.global().async { engine._rt3aDriveOneExternalTick(at: ts) }
        while !inside.load(ordering: .acquiring) { try await Task.sleep(nanoseconds: 1_000_000) }

        rack.addEffect(BranchDelayTests.latencyFX, to: aux)
        #expect(rack.auxRouting.compensation[id] == .pending)
        engine.stop()                                    // Tick hängt noch: Aufräumen aufgeschoben
        #expect(engine._rt3bCleanupPending)
        #expect(rack.auxRouting.compensation[id] == .pending, "kein Einsetzen vor dem Ende des Ticks")
        #expect(rack._liveBranchDelay(id)?.delayFrames.load(ordering: .relaxed) == 0)

        resume.signal()
        var waited = 0
        while engine._rt3bCleanupPending, waited < 2_000 { try await Task.sleep(nanoseconds: 5_000_000); waited += 5 }
        #expect(!engine._rt3bCleanupPending)
        #expect(rack._appliedBranchPlan(id)?.delays[id] == frames(0.010, rack), "nach dem Aufräumen eingesetzt")
        guard case .aligned = rack.auxRouting.compensation[id] else { Issue.record("nicht eingesetzt"); return }
    }

    /// Codex M8-02: Aux zwischen zwei eingerichteten Instrumenten umhängen, beide Kanalreihenfolgen.
    /// Der neue Plan bestimmt Verzögerung und Effekt-Vorlauf; das Aufräumen des alten überschreibt
    /// ihn nicht.
    @Test(arguments: [false, true]) func movedAuxKeepsTheNewOwnersDelay(slowFirst: Bool) async throws {
        MultiOutTestInstrument.register(); LatencyTestEffect.register()
        let rack = InstrumentRack()
        rack.setMasterVolume(0)
        defer { rack.replaceAll([]) }
        var inst: [AVAudioUnit] = []
        for _ in 0..<2 { inst.append(try await AVAudioUnit.instantiate(with: MultiOutTestInstrument.desc, options: [])) }
        LatencyTestEffect.nextLatency = 0.010
        var fx = [try await AVAudioUnit.instantiate(with: LatencyTestEffect.desc, options: [])]
        rack._instantiateOverride = { ref, done in
            if ref.subType == LatencyTestEffect.desc.componentSubType { done(fx.isEmpty ? nil : fx.removeFirst()) }
            else { done(inst.isEmpty ? nil : inst.removeFirst()) }
        }
        // „Langsam“ (10 ms Hauptkette) und „schnell“ (0 ms), in wählbarer Reihenfolge.
        func make(_ name: String) throws -> UUID {
            let id = try #require(rack.addChannel(name: name))
            rack.setInstrument(BranchDelayTests.multi, for: id)
            return id
        }
        let slow: UUID, fast: UUID
        if slowFirst { slow = try make("Slow"); fast = try make("Fast") } else { fast = try make("Fast"); slow = try make("Slow") }
        rack.addEffect(BranchDelayTests.latencyFX, to: slow)
        _ = try #require(rack.addAuxChannel(for: slow))                 // Bus 1
        _ = try #require(rack.addAuxChannel(for: fast))                 // Bus 1
        let moved = try #require(rack.addAuxChannel(for: fast))         // Bus 2, wird umgehängt
        #expect(rack._liveBranchDelay(moved)?.delayFrames.load(ordering: .relaxed) == 0)
        rack.setAuxInput(AuxInput(channel: slow, bus: 2), for: moved)
        let d = frames(0.010, rack)
        #expect(rack.auxRouting.states[moved] == .connected)
        #expect(rack._appliedBranchPlan(slow)?.delays[moved] == d)
        #expect(rack._appliedBranchPlan(fast)?.delays[moved] == nil)
        #expect(rack._liveBranchDelay(moved)?.delayFrames.load(ordering: .relaxed) == d,
                "Verzögerung des neuen Besitzers (Reihenfolge \(slowFirst ? "langsam zuerst" : "schnell zuerst"))")
    }

    /// Letzter Aux während der Wiedergabe entfernt (Codex M7-02): Stufe, Verzögerung und Vorlauf
    /// des Hauptzweigs bleiben bis zum Stopp; danach gemeinsam auf den Zustand ohne Aux.
    @Test func removingTheLastAuxWaitsForTheStop() async throws {
        let rack = InstrumentRack()
        let (id, aux) = try await setUp(rack, effects: [0.010])
        defer { rack.replaceAll([]) }
        rack.addEffect(BranchDelayTests.latencyFX, to: aux)
        let d = frames(0.010, rack)
        #expect(rack._liveBranchDelay(id)?.delayFrames.load(ordering: .relaxed) == d)
        let advance = rack.routeLatency[id]
        rack.transportStarted()
        rack.removeChannel(aux)
        #expect(rack._liveBranchDelay(id) != nil, "Stufe bleibt bis zum Stopp")
        #expect(rack._liveBranchDelay(id)?.delayFrames.load(ordering: .relaxed) == d)
        #expect(rack.routeLatency[id] == advance, "Vorlauf bleibt")
        #expect(rack.auxRouting.compensation[id] == .pending)
        rack.transportStopped()
        #expect(rack._liveBranchDelay(id) == nil, "nach dem Stopp abgebaut")
        #expect(rack._appliedBranchPlan(id) == nil && rack.auxRouting.compensation[id] == nil)
        #expect((rack.routeLatency[id] ?? 1) < 0.000_1, "Vorlauf ohne Aux")
        #expect(rack._liveInstrument(id).flatMap { u in u.engine?.outputConnectionPoints(for: u, outputBus: 0).count } == 1)
    }

    /// Codex TI/Gate 5: der Besitz-CAS der Planinstallation verliert gegen einen RT-Start; danach
    /// zwei Soll-Änderungen während der Wiedergabe. Der eingesetzte Plan bleibt bis zum Stopp,
    /// der Abschluss setzt den neuesten Soll-Plan ein, bevor die nächste Sitzung bereit ist.
    @Test func planLostToAnExternalStartIsInstalledAtTheNextStop() async throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        let (id, aux) = try await setUp(rack, effects: [0.010, 0.020])
        defer { rack.replaceAll([]) }
        engine.setClockMode(.external)
        #expect(rack._appliedBranchPlan(id)?.delays[id] == 0)
        // Echter Aufruf (Codex TIR2-03): die Soll-Änderung startet die Planinstallation; zwischen
        // Laden und CAS ihres Besitzes gewinnt ein RT-Start. Der Installationsrumpf läuft nicht.
        engine._quiescentDecideHook = { engine._receiveRT(.start) }
        rack.addEffect(BranchDelayTests.latencyFX, to: aux)            // Soll 1: 10 ms
        #expect(engine._quiescentDecideHook == nil, "Besitz-CAS der Installation wurde versucht")
        #expect(engine._isPlayingRT, "läuft: Planinstallation entfällt")
        #expect(rack._appliedBranchPlan(id)?.delays[id] == 0, "Rumpf nicht ausgeführt")
        engine.reconcileTransport()
        rack.addEffect(BranchDelayTests.latencyFX, to: aux)            // Soll 2: 30 ms
        #expect(rack._appliedBranchPlan(id)?.delays[id] == 0, "alter Plan bleibt während der Wiedergabe")
        #expect(rack.auxRouting.compensation[id] == .pending)
        engine.stop()
        #expect(engine._extArmed)
        #expect(rack._appliedBranchPlan(id)?.delays[id] == frames(0.030, rack), "neuester Plan nach dem Stopp")
    }
}
