import Testing
import Foundation
import AVFoundation
import Atomics
@testable import VintageSequencer

// v1.20.113 — Freeze wie in Logic: Abspielkern, Schleifenlänge, Offline-Rendern, Einfrieren/Auftauen.
@MainActor @Suite(.serialized) struct FreezeTests {

    private static let tpf = 1_000.0                 // Host-Ticks je Frame (Test)

    /// Take: Pattern 0 mit Rampe 1, 2, 3 … (`frames`), Inhalt bis `content`.
    private func take(frames: Int = 4000, content: Int = 1000, preroll: Int = 10) -> FreezeTake {
        let ramp = (0..<frames).map { Float($0 + 1) }
        return FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: preroll,
                          audio: [0: (ramp, ramp, content)])
    }

    private func render(_ core: FreezeCore, host: UInt64, frames: Int = 256) -> [Float] {
        var l = [Float](repeating: 0, count: frames), r = l
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            core.render(host: host, ticksPerFrame: Self.tpf, sampleRate: 48_000, frames: frames, l: lp.baseAddress!, r: rp.baseAddress!)
        } }
        return l
    }

    private func running() -> BarClock { let c = BarClock(); c.beginSession(); return c }

    @Test func voiceStartsAtTheTriggerOffset() {
        let core = FreezeCore(barClock: running())
        let epoch = core.bind(take())
        core.pushStart(pattern: 0, value: -1, at: 1_000_000 + 64_000, epoch: epoch)
        let out = render(core, host: 1_000_000)
        #expect(out[63] == 0 && out[64] == 1 && out[65] == 2, "\(out[62...66])")
        #expect(core.started.load(ordering: .relaxed) == 1)
    }

    @Test func joinStartsInsideTheLoop() {
        let core = FreezeCore(barClock: running())
        let epoch = core.bind(take())
        core.pushStart(pattern: 0, value: 3, at: 1_000_000, epoch: epoch)   // Puls 3 → 10 + 300
        let out = render(core, host: 1_000_000)
        #expect(out[0] == 311)
    }

    @Test func newLoopFadesTheOldContentButNotItsTail() {
        let core = FreezeCore(barClock: running())
        let epoch = core.bind(take(content: 1000))
        core.pushStart(pattern: 0, value: -1, at: 1_000_000, epoch: epoch)
        _ = render(core, host: 1_000_000)                      // Stimme A bei Frame 256
        core.pushStart(pattern: 0, value: -1, at: 1_256_000, epoch: epoch)
        var out: [Float] = []
        for b in 1...4 { out += render(core, host: 1_000_000 + UInt64(b * 256) * 1000) }
        // Nach der Ausblendung (480 Frames) klingt nur die neue Stimme: Rampe ab 1.
        #expect(out[600] == 601, "\(out[600])")
        #expect(core._activeVoices == 1)
        // Im Ausklang (Lage ≥ Inhalt) bleibt die alte Stimme.
        let core2 = FreezeCore(barClock: running())
        let e2 = core2.bind(take(content: 100))
        core2.pushStart(pattern: 0, value: -1, at: 1_000_000, epoch: e2)
        _ = render(core2, host: 1_000_000)
        core2.pushStart(pattern: 0, value: -1, at: 1_256_000, epoch: e2)
        let o2 = render(core2, host: 1_256_000)
        #expect(o2[10] == 257 + 10 + 11, "Ausklang (267) + neue Stimme (11): \(o2[10])")
        #expect(core2._activeVoices == 2)
    }

    @Test func cutAndTransportEndFadeOut() {
        let clock = running()
        let core = FreezeCore(barClock: clock)
        let epoch = core.bind(take(content: 3000))
        core.pushStart(pattern: 0, value: -1, at: 1_000_000, epoch: epoch)
        _ = render(core, host: 1_000_000)
        core.pushCut(at: 1_256_000, epoch: epoch)
        var out: [Float] = []
        for b in 1...3 { out += render(core, host: 1_000_000 + UInt64(b * 256) * 1000) }
        #expect(out[600] == 0 && core._activeVoices == 0)
        // Ende des Transports.
        core.pushStart(pattern: 0, value: -1, at: 2_000_000, epoch: epoch)
        _ = render(core, host: 2_000_000)
        clock.stop(at: 2_256_000)
        var o2: [Float] = []
        for b in 1...3 { o2 += render(core, host: 2_000_000 + UInt64(b * 256) * 1000) }
        #expect(o2[600] == 0 && core._activeVoices == 0)
    }

    @Test func staleTriggersOfAnOldTakeAreIgnored() {
        let core = FreezeCore(barClock: running())
        let old = core.bind(take())
        _ = core.bind(take())
        core.pushStart(pattern: 0, value: -1, at: 1_000_000, epoch: old)
        _ = render(core, host: 1_000_000)
        #expect(core.started.load(ordering: .relaxed) == 0)
        core.reclaim()
        #expect(!core.hasRetired)
    }

    // MARK: Schleifenlänge

    private func lane(steps: Int, pps: Double = 6, direction: PlayDirection = .forward) -> LaneSnapshot {
        let s = StepSnapshot(isActive: true, notes: [60], velocity: 100, gate: 0.5, probability: 1, ratchet: .x1)
        return LaneSnapshot(kind: .step, stepCount: steps, direction: direction, pulsesPerStep: pps,
                            payload: .step(steps: Array(repeating: s, count: steps)))
    }

    @Test func loopIsTheLeastCommonMultipleOfTheTracks() {
        #expect(SequencerEngine.freezeLoopPulses([lane(steps: 16)], maxPulses: 10_000) == 96)
        #expect(SequencerEngine.freezeLoopPulses([lane(steps: 16), lane(steps: 15)], maxPulses: 10_000) == 1440)
        #expect(SequencerEngine.freezeLoopPulses([lane(steps: 4, direction: .pingPong)], maxPulses: 10_000) == 36)
        #expect(SequencerEngine.freezeLoopPulses([lane(steps: 5, pps: 4.8)], maxPulses: 10_000) == 24)
        #expect(SequencerEngine.freezeLoopPulses([lane(steps: 16), lane(steps: 15)], maxPulses: 1000) == nil)
    }

    // MARK: Offline-Rendern

    private static let sampler = PluginRef(description: AudioComponentDescription(
        componentType: kAudioUnitType_MusicDevice, componentSubType: kAudioUnitSubType_Sampler, componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0, componentFlagsMask: 0), name: "AUSampler")

    @Test func offlineRenderPlacesTheNote() async throws {
        let u = try #require(await FreezeRenderer.instantiate(Self.sampler))
        let note = 4800
        let job = FreezeJob(instrument: Self.sampler, effects: [], sampleRate: 48_000, bpm: 120, prerollFrames: 0,
                            framesPerPulse: 1000, patterns: [
                                .init(index: 2, loopFrames: 24_000, events: [
                                    .init(frame: note, midi: (0x90, 60, 120)), .init(frame: note + 4800, midi: (0x80, 60, 0))],
                                      meter: .common, noteEnd: note + 4800)])
        let take = try FreezeRenderer.render(job, units: [u], progress: { _ in }, cancelled: { false })
        #expect(take.hasPattern(2) && !take.hasPattern(0))
        let l = take._samples(2).l
        #expect(l.count >= 24_000)
        let before = l[0..<(note - 64)].map(abs).max() ?? 0
        let after = l[note..<(note + 2400)].map(abs).max() ?? 0
        #expect(before < 1e-4, "vor der Note still: \(before)")
        #expect(after > 1e-3, "Note klingt: \(after)")
        let onset = l.firstIndex { abs($0) > 1e-4 } ?? -1
        #expect(abs(onset - note) < 256, "Einsatz bei \(onset), Note bei \(note)")
    }

    @Test func frozenKeyTravelsWithTheProject() throws {
        var d = InstrumentChannelData(name: "A")
        d.source = .instrument(Self.sampler)
        #expect(!String(decoding: try JSONEncoder().encode(d), as: UTF8.self).contains("frozen"))
        d.frozen = true
        let back = try JSONDecoder().decode(InstrumentChannelData.self, from: try JSONEncoder().encode(d))
        #expect(back.frozen == true)
    }

    // MARK: Einfrieren in der App

    @Test func freezeMutesTheTracksAndThawsOnChange() async throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        rack._instantiateOverride = { _, done in done(AVAudioUnitSampler()) }
        defer { rack._instantiateOverride = nil }
        let ch = try #require(rack.addChannel(name: "Frz"))
        rack.setMuted(ch, true)
        rack.setInstrument(Self.sampler, for: ch)
        try #require(rack.instrumentStatus[ch] == .ready)
        let t = engine.patterns[0].tracks[0]
        for x in engine.patterns[0].tracks { for i in x.lane.steps.indices { x.lane.steps[i].isActive = false } }
        t.instrumentID = ch
        t.lane.stepCount = 4
        t.lane.steps[0].isActive = true; t.lane.steps[0].notes = [60]; t.lane.steps[0].probability = 1
        engine.publishSnapshot()
        guard rack.outputSampleRate != nil else { Issue.record("kein Audiogerät"); return }
        #expect(rack.canFreeze(ch))
        engine.freezeChannel(ch)
        let deadline = Date().addingTimeInterval(60)
        while engine.freezeRecords[ch] == nil, engine.freezeJobs[ch] != nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try #require(engine.freezeRecords[ch] != nil, "nicht eingefroren")
        #expect(rack.isFrozen(ch) && rack.frozenChannels.contains(ch) && rack.channel(ch)?.frozen == true)
        #expect(engine.freezeRecords[ch]?.loopPulses[0] == 24)
        let snap = engine._buildPatternSnapshot(0)
        let route = rack.route(for: ch)
        #expect(snap.tracks[0].isMuted, "Spur des Kanals stumm")
        let frozen = snap.tracks.last
        if case let .frozen(loop, pattern, _)? = frozen?.lane.payload {
            #expect(loop == 24 && pattern == 0 && frozen?.route == route && frozen?.slot ?? -1 >= 0)
        } else { Issue.record("keine Freeze-Spur") }
        // Abspielen: der Kern startet Schleifen.
        let core = rack.freezeCore(route)
        engine.play()
        try await Task.sleep(nanoseconds: 600_000_000)
        engine.stop()
        #expect(core.started.load(ordering: .relaxed) >= 1, "keine Schleife gestartet")
        #expect(core.missing.load(ordering: .relaxed) == 0)
        // Änderung → auftauen.
        t.lane.steps[1].isActive = true
        engine.publishSnapshot()
        #expect(engine.freezeRecords[ch] == nil && !rack.isFrozen(ch) && rack.channel(ch)?.frozen == nil)
        #expect(!engine._buildPatternSnapshot(0).tracks[0].isMuted)
        #expect(engine._buildPatternSnapshot(0).tracks.count == engine.patterns[0].tracks.count)
    }

    @Test func editorOpensThawTheChannel() async throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        rack._instantiateOverride = { _, done in done(AVAudioUnitSampler()) }
        defer { rack._instantiateOverride = nil }
        let ch = try #require(rack.addChannel(name: "Frz"))
        rack.setMuted(ch, true)
        rack.setInstrument(Self.sampler, for: ch)
        let t = engine.patterns[0].tracks[0]
        t.instrumentID = ch
        t.lane.steps[0].isActive = true
        engine.publishSnapshot()
        guard rack.outputSampleRate != nil else { return }
        engine.freezeChannel(ch)
        let deadline = Date().addingTimeInterval(60)
        while engine.freezeRecords[ch] == nil, engine.freezeJobs[ch] != nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try #require(rack.isFrozen(ch))
        #expect(engine.liveKeysSlot(focus: t.id) == -1, "eingefroren: kein Keyboard")
        rack.wake(ch)
        #expect(!rack.isFrozen(ch) && engine.freezeRecords[ch] == nil)
    }
}
