import Testing
import Foundation
import AVFoundation
import Atomics
@testable import VintageSequencer

// v1.20.116 — Nachbesserung Freeze nach Codex-Prüfung 29 (R29-01 … R29-05, R29-08, R29-13).
// In der Suite von FreezeTests (seriell): Offline-Engines und Rack-Engines nicht gleichzeitig.
extension FreezeTests {

    private static let reviewSampler = PluginRef(description: AudioComponentDescription(
        componentType: kAudioUnitType_MusicDevice, componentSubType: kAudioUnitSubType_Sampler, componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0, componentFlagsMask: 0), name: "AUSampler")

    private func renderReview(_ core: FreezeCore, host: UInt64, frames: Int = 256) -> [Float] {
        var l = [Float](repeating: 0, count: frames), r = l
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            core.render(host: host, ticksPerFrame: 1000, sampleRate: 48_000, frames: frames, l: lp.baseAddress!, r: rp.baseAddress!)
        } }
        return l
    }

    /// Engine mit einem Sampler-Kanal und zwei Spuren darauf (Töne 60 und 72), übrige Spuren leer.
    private func setup() throws -> (SequencerEngine, UUID, TrackData, TrackData) {
        let engine = SequencerEngine()
        let rack = engine.rack
        rack._instantiateOverride = { _, done in done(AVAudioUnitSampler()) }
        let ch = try #require(rack.addChannel(name: "Frz"))
        rack.setMuted(ch, true)
        rack.setInstrument(Self.reviewSampler, for: ch)
        try #require(rack.instrumentStatus[ch] == .ready)
        for x in engine.patterns[0].tracks { for i in x.lane.steps.indices { x.lane.steps[i].isActive = false } }
        let a = engine.patterns[0].tracks[0], b = engine.patterns[0].tracks[1]
        for (t, n) in [(a, 60), (b, 72)] {
            t.instrumentID = ch
            t.lane.stepCount = 4
            t.lane.steps[0].isActive = true; t.lane.steps[0].notes = [n]; t.lane.steps[0].probability = 1
        }
        engine.publishSnapshot()
        return (engine, ch, a, b)
    }

    private func waitFrozen(_ engine: SequencerEngine, _ ch: UUID) async throws {
        let deadline = Date().addingTimeInterval(60)
        while engine.freezeRecords[ch] == nil, engine.freezeJobs[ch] != nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    private func onPitches(_ job: FreezeJob) -> Set<UInt8> {
        Set(job.patterns.flatMap { $0.events.compactMap { e in e.midi.flatMap { $0.0 == 0x90 ? $0.1 : nil } } })
    }

    // R29-01/08: eine neue Transportsitzung blendet die Stimmen der alten aus.
    @Test func newSessionFadesTheOldVoices() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        let ramp = (0..<48_000).map { _ in Float(1) }
        let epoch = core.bind(FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (ramp, ramp, 100)]))
        core.pushStart(pattern: 0, value: -1, at: 1_000_000, epoch: epoch)
        _ = renderReview(core, host: 1_000_000)
        _ = renderReview(core, host: 1_256_000)                     // Stimme im Ausklang (Inhalt endet bei 100)
        #expect(core._activeVoices == 1)
        clock.stop(at: 0); clock.beginSession()               // Stopp → Start zwischen zwei Blöcken
        for b in 2...5 { _ = renderReview(core, host: 1_000_000 + UInt64(b * 256) * 1000) }
        #expect(core._activeVoices == 0, "alte Stimme ausgeblendet")
    }

    // R29-03: Solo innerhalb des Kanals — offline nur die soloe Spur, Solo-Wechsel taut auf.
    @Test func soloInsideTheChannelRendersOnlyTheSoloTrack() throws {
        let (engine, ch, a, b) = try setup()
        defer { engine.rack._instantiateOverride = nil }
        guard let sr = engine.rack.outputSampleRate, let plugins = engine.rack.freezePlugins(ch) else { return }
        #expect(onPitches(try engine.buildFreezeJob(channel: ch, plugins: plugins, sampleRate: sr).0) == [60, 72])
        let before = engine.freezeFingerprint(channel: ch, pattern: 0)
        a.isSolo = true
        #expect(onPitches(try engine.buildFreezeJob(channel: ch, plugins: plugins, sampleRate: sr).0) == [60])
        let soloA = engine.freezeFingerprint(channel: ch, pattern: 0)
        a.isSolo = false; b.isSolo = true
        #expect(onPitches(try engine.buildFreezeJob(channel: ch, plugins: plugins, sampleRate: sr).0) == [72])
        let soloB = engine.freezeFingerprint(channel: ch, pattern: 0)
        #expect(Set([before, soloA, soloB]).count == 3, "jede Auswahl ein eigener Fingerabdruck")
    }

    // R29-02: Klangänderung während des Auftrags bricht ab; nach dem Einfrieren taut sie auf.
    @Test func soundChangeCancelsAndThaws() async throws {
        let (engine, ch, _, _) = try setup()
        defer { engine.rack._instantiateOverride = nil }
        guard engine.rack.outputSampleRate != nil else { return }
        engine.freezeChannel(ch)
        try #require(engine.freezeJobs[ch] != nil)
        engine.rack.soundWillChange(ch)
        #expect(engine.freezeJobs[ch] == nil && engine.rack.freezeProgress[ch] == nil, "Auftrag abgebrochen")
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(engine.freezeRecords[ch] == nil && !engine.rack.isFrozen(ch))
        engine.freezeChannel(ch)
        try await waitFrozen(engine, ch)
        try #require(engine.rack.isFrozen(ch))
        let fp = engine.freezeFingerprint(channel: ch, pattern: 0)
        engine.rack.soundWillChange(ch)
        #expect(!engine.rack.isFrozen(ch) && engine.freezeRecords[ch] == nil)
        #expect(engine.freezeFingerprint(channel: ch, pattern: 0) != fp, "Revision im Fingerabdruck")
    }

    // R29-02: ein Auftrag aus einem abgelösten Dokument setzt nichts ein.
    @Test func newDocumentDropsRunningJobs() async throws {
        let (engine, ch, _, _) = try setup()
        defer { engine.rack._instantiateOverride = nil }
        guard engine.rack.outputSampleRate != nil else { return }
        engine.freezeChannel(ch)
        try #require(engine.freezeJobs[ch] != nil)
        #expect(engine.resetToNewProject())
        #expect(engine.freezeJobs.isEmpty && engine.freezeRecords.isEmpty)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        #expect(engine.freezeRecords.isEmpty && engine.rack.frozenChannels.isEmpty)
    }

    // R29-08 / v1.20.154: Spuren eines eingefrorenen Kanals behalten ihren Slot (stumm, Lauflichter),
    // solange das Pattern in die Grenze passt; Freeze-Spur nur mit Take.
    @Test func frozenTracksKeepTheirSlotsForTheLights() async throws {
        let (engine, ch, a, b) = try setup()
        defer { engine.rack._instantiateOverride = nil }
        guard engine.rack.outputSampleRate != nil else { return }
        let countBefore = engine.runtimeIDs(of: 0).count
        engine.freezeChannel(ch)
        try await waitFrozen(engine, ch)
        try #require(engine.rack.isFrozen(ch))
        let ids = engine.runtimeIDs(of: 0)
        #expect(ids.contains(a.id) && ids.contains(b.id), "eingefrorene Spuren laufen stumm mit (Lauflichter)")
        #expect(ids.count == countBefore + 1, "dazu die Freeze-Spur")
        #expect(!engine.runtimeIDs(of: 1).contains(SequencerEngine.freezeTrackID(channel: ch, pattern: 1)), "Pattern ohne Take")
        let snap = engine._buildPatternSnapshot(0)
        #expect(snap.tracks[0].slot >= 0 && snap.tracks[1].slot >= 0 && snap.tracks[0].isMuted && snap.tracks[1].isMuted)
        #expect((snap.tracks.last?.slot ?? -1) >= 0)
        #expect(engine._buildPatternSnapshot(1).tracks.count == engine.patterns[1].tracks.count)
    }

    // R29-13: ein neuer Aux-Ausgang taut auf; R29-04: eigene Abtastrate lässt sich nicht einfrieren.
    @Test func auxAndRenderRateBlockFreeze() async throws {
        let (engine, ch, _, _) = try setup()
        defer { engine.rack._instantiateOverride = nil }
        guard let dev = engine.rack.outputSampleRate else { return }
        engine.freezeChannel(ch)
        try await waitFrozen(engine, ch)
        try #require(engine.rack.isFrozen(ch))
        if let aux = engine.rack.addAuxChannel(for: ch) {
            #expect(!engine.rack.isFrozen(ch) && engine.freezeRecords[ch] == nil, "Aux braucht das Plug-in")
            #expect(!engine.rack.canFreeze(ch))
            engine.rack.removeChannel(aux)
        } else {
            #expect(engine.rack.isFrozen(ch), "kein Aux möglich (ein Ausgang): bleibt eingefroren")
            engine.thawChannel(ch)
        }
        #expect(engine.rack.canFreeze(ch))
        engine.rack.setRenderRate(dev == 48_000 ? 44_100 : 48_000, for: ch)
        #expect(!engine.rack.canFreeze(ch), "eigene Rate")
    }

    // R29-05: Bedarf vor dem Rendern geschätzt; ungültige Latenz bricht nicht ab.
    @Test func memoryEstimateCoversTheTake() {
        let job = FreezeJob(instrument: Self.reviewSampler, effects: [], sampleRate: 48_000, bpm: 120, prerollFrames: 480,
                            framesPerPulse: 1000, patterns: [.init(index: 0, loopFrames: 96_000, events: [], meter: .common, noteEnd: 0)])
        let est = FreezeRenderer.estimatedBytes(job)
        #expect(est >= 8 * (480 + 96_000 + Int(FreezeRenderer.maxTailSeconds * 48_000)))
        #expect(est < 8 * (480 + 96_000 + Int((2 + FreezeRenderer.maxTailSeconds) * 48_000)))
    }
}
