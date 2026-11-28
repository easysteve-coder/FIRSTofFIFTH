import Testing
import Foundation
import AVFoundation
import Atomics
@testable import VintageSequencer

// v1.20.118 — Nachprüfung 29b: Freeze-Speicher bis zur Freigabe, Spurgrenze nach Freeze, Gates vor dem
// Notenbuch (in der seriellen Suite von FreezeTests: Offline- und Rack-Engines nicht gleichzeitig).
extension FreezeTests {

    private static let review2Sampler = PluginRef(description: AudioComponentDescription(
        componentType: kAudioUnitType_MusicDevice, componentSubType: kAudioUnitSubType_Sampler, componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0, componentFlagsMask: 0), name: "AUSampler")

    private func review2Setup() throws -> (SequencerEngine, UUID, TrackData) {
        let engine = SequencerEngine()
        let rack = engine.rack
        rack._instantiateOverride = { _, done in done(AVAudioUnitSampler()) }
        let ch = try #require(rack.addChannel(name: "Frz"))
        rack.setMuted(ch, true)
        rack.setInstrument(Self.review2Sampler, for: ch)
        try #require(rack.instrumentStatus[ch] == .ready)
        for x in engine.patterns[0].tracks { for i in x.lane.steps.indices { x.lane.steps[i].isActive = false } }
        let a = engine.patterns[0].tracks[0]
        a.instrumentID = ch
        a.lane.stepCount = 4
        a.lane.steps[0].isActive = true; a.lane.steps[0].notes = [60]; a.lane.steps[0].probability = 1
        engine.publishSnapshot()
        return (engine, ch, a)
    }

    // R29b-03: Takes zählen bis zur Freigabe im Kern.
    @Test func coreCountsHeldTakeBytes() {
        let core = FreezeCore(barClock: BarClock())
        let a = FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: ([1, 2, 3], [1, 2, 3], 3)])
        let b = FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: ([1, 2], [1, 2], 2)])
        core.bind(a)
        #expect(core.heldBytes == a.bytes)
        core.bind(b)
        #expect(core.heldBytes == b.bytes, "alter Take freigegeben (kein Leser)")
        core.bind(nil)
        #expect(core.heldBytes == 0)
    }

    // R29b-03: ein abgebrochener Auftrag bleibt reserviert, bis sein Renderer zurück ist.
    @Test func cancelledJobKeepsItsReservationUntilItReturns() async throws {
        let (engine, ch, _) = try review2Setup()
        defer { engine.rack._instantiateOverride = nil }
        guard engine.rack.outputSampleRate != nil else { return }
        engine.freezeChannel(ch)
        try #require(engine.freezeJobs[ch] != nil)
        engine.thawChannel(ch)
        #expect(engine.freezeJobs[ch] == nil, "nicht mehr einsetzbar")
        #expect(engine.freezeReserved.count == 1, "Speicher weiter reserviert")
        let deadline = Date().addingTimeInterval(60)
        while !engine.freezeReserved.isEmpty, Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
        #expect(engine.freezeReserved.isEmpty && engine.freezeRecords[ch] == nil)
    }

    // R29b-04: nach dem Einfrieren wächst kein Pattern über die Zahl der Runtime-Slots.
    @Test func trackGrowthAfterFreezeRespectsTheSlotLimit() async throws {
        let (engine, ch, _) = try review2Setup()
        defer { engine.rack._instantiateOverride = nil }
        guard engine.rack.outputSampleRate != nil else { return }
        engine.freezeChannel(ch)
        let deadline = Date().addingTimeInterval(60)
        while engine.freezeRecords[ch] == nil, engine.freezeJobs[ch] != nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try #require(engine.rack.isFrozen(ch))
        for _ in 0..<300 where !engine.addTrack().isEmpty {}
        for p in engine.patterns.indices {
            #expect(engine.runtimeIDs(of: p).count <= SequencerEngine.maxTracksPerPattern, "Pattern \(p)")
        }
    }

    // R29b-06: Mindestdauer vor dem Notenbuch — ein Neuanschlag kürzt, nichts verlängert danach.
    @Test func freezeGatesComeBeforeTheNoteBook() throws {
        let (engine, ch, a) = try review2Setup()
        defer { engine.rack._instantiateOverride = nil }
        a.lane.steps[0].isActive = false
        let td = try #require(engine.addTrack(kind: .midi).first { $0.pattern === engine.patterns[0] }?.track)
        td.instrumentID = ch
        td.lane.stepLengthNumerator = 16
        td.lane.regions = [MIDIRegion(name: "r", start: 0, length: 3840, notes: [
            MIDINote(start: 0, length: 2, pitch: 64, velocity: 100), MIDINote(start: 2, length: 2, pitch: 64, velocity: 100)])]
        guard let sr = engine.rack.outputSampleRate, let plugins = engine.rack.freezePlugins(ch) else { return }
        let job = try engine.buildFreezeJob(channel: ch, plugins: plugins, sampleRate: sr).0
        let ev = try #require(job.patterns.first?.events.filter { $0.midi?.1 == 64 })
        let ons = ev.filter { $0.midi?.0 == 0x90 }.map(\.frame), offs = ev.filter { $0.midi?.0 == 0x80 }.map(\.frame)
        try #require(ons.count == 2 && offs.count == 2)
        #expect(offs.min()! <= ons.max()!, "erste Note endet spätestens beim Neuanschlag")
        let fiveMs = Int(0.005 * sr)
        #expect(offs.max()! - ons.min()! >= fiveMs, "letztes Ende nach der Mindestdauer")
    }

    // R29b-07: Controller hinter dem Songende fallen weg.
    @Test func exportDropsControllersPastTheEnd() {
        let engine = SequencerEngine()
        for t in engine.patterns[0].tracks {
            for i in t.lane.steps.indices { t.lane.steps[i].isActive = false }
            t.lane.stepCount = 4; t.lane.stepLengthNumerator = 1; t.lane.stepLengthDenominator = 1
        }
        engine.patterns[0].tracks[0].lane.steps[0].isActive = true      // Inhalt, sonst kein Abschnitt
        let cc = engine.addTrack(kind: .cc).first { $0.pattern === engine.patterns[0] }?.track
        cc?.lane.ccIsMuted = false; cc?.isMuted = false
        if let cc {
            cc.lane.stepCount = 4; cc.lane.stepLengthNumerator = 1; cc.lane.stepLengthDenominator = 1
            for i in 0..<cc.lane.stepCount { cc.lane.ccValues[i] = 64 }
        }
        let x0 = engine.renderForLogic()
        for t in engine.patterns[0].tracks { t.timingOffset = TrackData.maxTimingOffset }
        engine.swing = 75
        let x = engine.renderForLogic()
        #expect(x.lanes.contains { !$0.controls.isEmpty }, "CC-Spur exportiert")
        #expect(x.lanes.allSatisfy { $0.controls.allSatisfy { $0.tick < x.endTick } })
        #expect(x.endTick == x0.endTick)
    }
}
