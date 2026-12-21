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

    /// v1.20.152: Ein Plug-in, das nach dem Laden erst in Wanduhrzeit spielbereit wird (Decent
    /// Sampler, TUS), verliert die erste Note nicht: die Probe wartet, bis es klingt.
    @Test func lateLoadingInstrumentKeepsTheFirstNote() async throws {
        LateLoadTestInstrument.register()
        let ref = PluginRef(description: LateLoadTestInstrument.desc, name: "Late")
        let u = try await AVAudioUnit.instantiate(with: LateLoadTestInstrument.desc, options: [])
        let job = FreezeJob(instrument: ref, effects: [], sampleRate: 48_000, bpm: 120, prerollFrames: 0,
                            framesPerPulse: 1000, patterns: [
                                .init(index: 0, loopFrames: 24_000, events: [
                                    .init(frame: 0, midi: (0x90, 60, 100)), .init(frame: 4800, midi: (0x80, 60, 0))],
                                      meter: .common, noteEnd: 4800)])
        let take = try await Task.detached {
            try FreezeRenderer.render(job, units: [u], progress: { _ in }, cancelled: { false })
        }.value
        let l = take._samples(0).l
        let first = l[0..<2400].map(abs).max() ?? 0
        #expect(first > 0.1, "erste Note klingt: \(first)")
        #expect((l[6000..<20_000].map(abs).max() ?? 1) < 1e-4, "Probe klingt nicht in den Take")
    }

    /// v1.20.154: TUS-Emulatoren frieren in Echtzeit-Tempo ein (Erkennung über den Hersteller), andere schnell.
    @Test func emulatorsFreezeInRealTime() async throws {
        let tus = AudioComponentDescription(componentType: kAudioUnitType_MusicDevice, componentSubType: 0,
                                            componentManufacturer: 0x5475_7350, componentFlags: 0, componentFlagsMask: 0)
        #expect(FreezeRenderer.realtimeManufacturers.contains(tus.componentManufacturer))
        let u = try #require(await FreezeRenderer.instantiate(Self.sampler))
        #expect(!FreezeRenderer.needsRealtime([u]), "Apple Sampler rechnet schnell")
        FreezeRenderer._forcePaced = true
        defer { FreezeRenderer._forcePaced = false }
        let job = FreezeJob(instrument: Self.sampler, effects: [], sampleRate: 48_000, bpm: 120, prerollFrames: 0,
                            framesPerPulse: 1000, patterns: [.init(index: 0, loopFrames: 24_000, events: [],
                                                                    meter: .common, noteEnd: 0)])
        let t0 = Date()
        _ = try await Task.detached { try FreezeRenderer.render(job, units: [u], progress: { _ in }, cancelled: { false }) }.value
        #expect(Date().timeIntervalSince(t0) >= 0.45, "0,5 s Schleife dauert in Echtzeit mindestens so lange")
    }

    /// Gegenprobe: ohne Wartezeit fehlt die erste Note (so war es vor v1.20.152).
    @Test func withoutWaitingTheFirstNoteIsLost() async throws {
        LateLoadTestInstrument.register()
        let saved = FreezeRenderer.maxReadySeconds
        FreezeRenderer.maxReadySeconds = 0
        defer { FreezeRenderer.maxReadySeconds = saved }
        let ref = PluginRef(description: LateLoadTestInstrument.desc, name: "Late")
        let u = try await AVAudioUnit.instantiate(with: LateLoadTestInstrument.desc, options: [])
        let job = FreezeJob(instrument: ref, effects: [], sampleRate: 48_000, bpm: 120, prerollFrames: 0,
                            framesPerPulse: 1000, patterns: [
                                .init(index: 0, loopFrames: 24_000, events: [
                                    .init(frame: 0, midi: (0x90, 60, 100)), .init(frame: 4800, midi: (0x80, 60, 0))],
                                      meter: .common, noteEnd: 4800)])
        let take = try await Task.detached {
            try FreezeRenderer.render(job, units: [u], progress: { _ in }, cancelled: { false })
        }.value
        #expect((take._samples(0).l[0..<2400].map(abs).max() ?? 1) < 1e-4, "ohne Probe stumm")
    }

    /// v1.20.154: mehrere Kanäle frieren der Reihe nach ein, in Ankunftsreihenfolge.
    @Test @MainActor func freezeJobsRunOneAfterAnother() async throws {
        let turns = FreezeTurns()
        var running = 0, maxRunning = 0, order: [Int] = []
        var tasks: [Task<Void, Never>] = []
        for i in 0..<3 {
            tasks.append(Task { @MainActor in
                await turns.acquire()
                running += 1; maxRunning = max(maxRunning, running); order.append(i)
                try? await Task.sleep(nanoseconds: 20_000_000)
                running -= 1
                turns.release()
            })
            await Task.yield()
        }
        for t in tasks { await t.value }
        #expect(maxRunning == 1, "nur einer zur Zeit")
        #expect(order == [0, 1, 2])
        #expect(turns.waitingCount == 0)
        await turns.acquire(); turns.release()                         // frei danach
    }

    @Test func frozenKeyTravelsWithTheProject() throws {
        var d = InstrumentChannelData(name: "A")
        d.source = .instrument(Self.sampler)
        #expect(!String(decoding: try JSONEncoder().encode(d), as: UTF8.self).contains("frozen"))
        d.frozen = true
        let back = try JSONDecoder().decode(InstrumentChannelData.self, from: try JSONEncoder().encode(d))
        #expect(back.frozen == true)
        #expect(back.freezeSourceOnly == nil)
        d.freezeSourceOnly = true
        let src = try JSONDecoder().decode(InstrumentChannelData.self, from: try JSONEncoder().encode(d))
        #expect(src.freezeSourceOnly == true)
        d.frozen = nil                                        // aufgetaut: Modus wird nicht geschrieben
        #expect(!String(decoding: try JSONEncoder().encode(d), as: UTF8.self).contains("freezeSource"))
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

    /// v1.20.203 (Entscheidung Stephan „1 mit Hinweis“): spielt ein Abschnitt auf dem Kanal andere Spuren als sein
    /// Pattern, taut der Kanal auf und spielt live; Einfrieren wird dann mit Hinweis abgelehnt.
    @Test func deviatingSectionThawsTheChannel() async throws {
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
        engine.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 0, bars: 1)], enabled: true))
        engine.publishSnapshot()
        guard rack.outputSampleRate != nil else { Issue.record("kein Audiogerät"); return }
        #expect(engine.freezeDeviatingSection(ch) == nil)
        engine.freezeChannel(ch)
        let deadline = Date().addingTimeInterval(60)
        while engine.freezeRecords[ch] == nil, engine.freezeJobs[ch] != nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try #require(engine.freezeRecords[ch] != nil, "nicht eingefroren")
        // Abschnitt 2: die Zeile schweigt (−1) — der Take des Patterns passt dort nicht.
        engine.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1),
                                         SongScene(pattern: 0, bars: 1, rows: [SongRowCell(row: t.row, pattern: -1)])],
                                enabled: true))
        #expect(engine.freezeDeviatingSection(ch) == 1)
        engine.publishSnapshot()
        #expect(engine.freezeRecords[ch] == nil && !rack.isFrozen(ch), "aufgetaut")
        engine.freezeChannel(ch)
        #expect(engine.freezeJobs[ch] == nil && engine.freezeRecords[ch] == nil, "Einfrieren abgelehnt")
    }

    /// R1c (Codex 91-8): Der Take läuft nur weiter, wenn alle Kanalspuren weiterlaufen. Startet im Abschnitt nur eine von
    /// zwei Spuren des Kanals mit einem Schnitt neu, passt er dort nicht; schneiden beide, passt er.
    @Test func cutOnPartOfTheChannelDeviates() throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        rack._instantiateOverride = { _, done in done(AVAudioUnitSampler()) }
        defer { rack._instantiateOverride = nil }
        let ch = try #require(rack.addChannel(name: "Frz"))
        rack.setMuted(ch, true)
        rack.setInstrument(Self.sampler, for: ch)
        try #require(rack.instrumentStatus[ch] == .ready)
        for x in engine.patterns[0].tracks { for i in x.lane.steps.indices { x.lane.steps[i].isActive = false } }
        let a = engine.patterns[0].tracks[0], b = engine.patterns[0].tracks[1]
        for t in [a, b] {
            t.instrumentID = ch
            t.lane.stepCount = 4
            t.lane.steps[0].isActive = true; t.lane.steps[0].notes = [60]; t.lane.steps[0].probability = 1
        }
        func cut(_ t: TrackData) -> SongRowCell {
            SongRowCell(row: t.row, regions: [RowRegion(pattern: 0, from: 0, to: nil, phase: .clip, cut: true)])
        }
        engine.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 0, bars: 1, rows: [cut(a)])],
                                enabled: true))
        #expect(engine.freezeDeviatingSection(ch) == 1)
        engine.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 0, bars: 1, rows: [cut(a), cut(b)])],
                                enabled: true))
        #expect(engine.freezeDeviatingSection(ch) == nil)
    }

    /// Etappe 8a: Ein Take ist im Projekttempo gerechnet. Klingt der Kanal in einem Abschnitt mit anderem Tempo, taut er
    /// auf (Hinweis nennt das Tempo); gleiches Tempo oder nicht freigeschaltete Szenentempi lassen ihn eingefroren.
    @Test func sectionWithOtherTempoThawsTheChannel() async throws {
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
        engine.setBPM(120)
        engine.sceneTemposEnabled = true
        func song(_ second: Double?) -> Song {
            var b = SongScene(pattern: 0, bars: 1); b.bpm = second
            return Song(scenes: [SongScene(pattern: 0, bars: 1), b], enabled: true)
        }
        engine.replaceSong(song(120))
        engine.publishSnapshot()
        guard rack.outputSampleRate != nil else { Issue.record("kein Audiogerät"); return }
        #expect(engine.freezeDeviatingSection(ch) == nil, "gleiches Tempo passt")
        engine.freezeChannel(ch)
        let deadline = Date().addingTimeInterval(60)
        while engine.freezeRecords[ch] == nil, engine.freezeJobs[ch] != nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try #require(engine.freezeRecords[ch] != nil, "nicht eingefroren")
        engine.sceneTemposEnabled = false
        engine.replaceSong(song(60))
        #expect(engine.freezeDeviatingSection(ch) == nil, "ohne Freischaltung klingt das Szenentempo nicht")
        engine.publishSnapshot()
        #expect(engine.freezeRecords[ch] != nil, "bleibt eingefroren")
        engine.sceneTemposEnabled = true
        #expect(engine.freezeDeviatingSection(ch) == 1 && engine.freezeTempoDeviates(section: 1))
        engine.publishSnapshot()
        #expect(engine.freezeRecords[ch] == nil && !rack.isFrozen(ch), "aufgetaut")
        engine.freezeChannel(ch)
        #expect(engine.freezeJobs[ch] == nil && engine.freezeRecords[ch] == nil, "Einfrieren abgelehnt")
        // Codex 73: Spielt der Kanal im 60-BPM-Abschnitt nur eine leere Spur, klingt er dort nicht — kein Take, kein
        // Hindernis.
        let silent = engine.patterns[1].tracks[0]
        for x in engine.patterns[1].tracks { for i in x.lane.steps.indices { x.lane.steps[i].isActive = false } }
        silent.instrumentID = ch
        var b = SongScene(pattern: 1, bars: 1); b.bpm = 60
        engine.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), b], enabled: true))
        #expect(engine.freezeDeviatingSection(ch) == nil, "stummer Abschnitt mit anderem Tempo")
        silent.lane.steps[0].isActive = true; silent.lane.steps[0].notes = [62]; silent.lane.steps[0].probability = 1
        #expect(engine.freezeDeviatingSection(ch) == 1, "klingt er dort, passt der Take nicht")
    }

    /// Take folgt dem tatsächlichen Ursprung seiner Quellspuren (v1.20.209, R9zd/R9ze/R9zf).
    @Test func takeFollowsTheRunningSourceOrigin() {
        typealias S = TickKernel.FreezeSource
        var o = 0
        #expect(TickKernel.followSources(origin: &o, S(serial: 7, origin: 96, mixed: false), serial: 7) == (true, false))
        #expect(o == 96, "abweichender Ursprung wird übernommen, Einstieg mit Lage")
        #expect(TickKernel.followSources(origin: &o, S(serial: 7, origin: 96, mixed: false), serial: 7) == (false, false))
        #expect(TickKernel.followSources(origin: &o, S(serial: 6, origin: 0, mixed: false), serial: 7) == (false, false))
        #expect(o == 96, "ohne Meldung in diesem Tick bleibt der eigene Ursprung")
        #expect(TickKernel.followSources(origin: &o, S(serial: 7, origin: 0, mixed: true), serial: 7) == (false, true))
    }

    /// Leere Spuren tragen nicht zum Take bei (R9zh-03, R9zi-06): weder Ursprung noch Schleifenlänge.
    @Test func emptyTracksDoNotFeedTheTake() {
        let engine = SequencerEngine()
        let t = engine.patterns[0].tracks[0]
        for i in t.lane.steps.indices { t.lane.steps[i].isActive = false }
        #expect(!engine.trackFeeds(t, meter: .common))
        t.lane.steps[0].isActive = true
        #expect(engine.trackFeeds(t, meter: .common))
    }

    /// Spuren eingefrorener Kanäle behalten ihren Slot (v1.20.209): ihr Ursprung trägt den Take.
    @Test func frozenSourcesKeepTheirSlots() throws {
        let engine = SequencerEngine()
        let ch = UUID()
        let t = engine.patterns[0].tracks[1]
        t.instrumentID = ch
        let r = FreezeRecord(fingerprints: [:], loopPulses: [0: 96], preroll: 0)
        let ids = engine.runtimeIDs(of: 0, assuming: (ch, r))
        #expect(ids.contains(t.id))
    }

    /// Abgelehnte Anfrage (R9zc-04): der angeforderte Modus ändert das Projekt nicht.
    @Test @MainActor func refusedFreezeKeepsModeAndSavedState() throws {
        let engine = SequencerEngine()
        let ch = try #require(engine.rack.addChannel(name: "Leer"))      // ohne Instrument: nicht einfrierbar
        engine.presetEditorState.hasUnsavedChanges = false
        engine.freezeChannel(ch, sourceOnly: true)
        #expect(!engine.rack.freezeSourceOnly(ch) && engine.rack.freezeModeRequest.isEmpty)
        #expect(!engine.presetEditorState.hasUnsavedChanges)
    }

    /// Phase (R9za-02, R9zb-01): die Freeze-Spur übernimmt die Clip-Phase ihrer Kanalspuren; nur verschiedene Phasen
    /// der Kanalspuren in einem Abschnitt verhindern das Einfrieren.
    @Test func sectionWithMixedPhasesBlocksTheFreeze() throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        rack._instantiateOverride = { _, done in done(AVAudioUnitSampler()) }
        defer { rack._instantiateOverride = nil }
        let ch = try #require(rack.addChannel(name: "Frz"))
        rack.setMuted(ch, true)
        rack.setInstrument(Self.sampler, for: ch)
        try #require(rack.instrumentStatus[ch] == .ready)
        for p in engine.patterns.prefix(2) { for x in p.tracks { for i in x.lane.steps.indices { x.lane.steps[i].isActive = false } } }
        let t = engine.patterns[1].tracks[0], u = engine.patterns[1].tracks[1]
        for x in [t, u] {
            x.instrumentID = ch
            x.lane.stepCount = 5
            for i in 0..<5 { x.lane.steps[i].isActive = true; x.lane.steps[i].notes = [60 + i]; x.lane.steps[i].probability = 1 }
        }
        var song = Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 1, bars: 1)], enabled: true)
        song.phase = .continuous
        engine.replaceSong(song)
        #expect(engine.freezeDeviatingSection(ch) == nil, "gleiche Phase: der Take übernimmt sie")
        song.scenes[1].rows = [SongRowCell(row: u.row, pattern: 1, phase: .clip)]
        engine.replaceSong(song)
        #expect(engine.freezeDeviatingSection(ch) == 1, "Kanalspuren in verschiedener Phase")
    }

    /// v1.20.156 (Stephan: Xenia mit UADx verzerrt eingefroren): nur das Instrument einfrieren, die
    /// Effekte bleiben live hinter der Freeze-Quelle; ihr Editor taut nicht auf, CC-Spuren auf sie spielen weiter.
    @Test func instrumentOnlyFreezeKeepsTheEffectsLive() async throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        let delayRef = PluginRef(description: AVAudioUnitDelay().audioComponentDescription, name: "Delay")
        rack._instantiateOverride = { ref, done in
            done(ref.componentKey == delayRef.componentKey ? AVAudioUnitDelay() : AVAudioUnitSampler())
        }
        defer { rack._instantiateOverride = nil }
        let ch = try #require(rack.addChannel(name: "Frz"))
        rack.setMuted(ch, true)
        rack.setInstrument(Self.sampler, for: ch)
        rack.addEffect(delayRef, to: ch)
        try #require(rack.instrumentStatus[ch] == .ready && rack.effectStatus[ch] == [.ready])
        #expect(rack.hasActiveEffects(ch) && !rack.prefersSourceFreeze(ch))
        var uad = delayRef; uad.manufacturer = 0x5541_4478
        var d = InstrumentChannelData(name: "U"); d.effects = [uad]
        #expect(d.effects.contains { InstrumentRack.liveEffectManufacturers.contains($0.manufacturer) })
        let tracks = engine.patterns[0].tracks
        for x in tracks { for i in x.lane.steps.indices { x.lane.steps[i].isActive = false } }
        let t = tracks[0]
        t.instrumentID = ch
        t.lane.stepCount = 4
        t.lane.steps[0].isActive = true; t.lane.steps[0].notes = [60]; t.lane.steps[0].probability = 1
        engine.publishSnapshot()
        guard rack.outputSampleRate != nil else { Issue.record("kein Audiogerät"); return }
        engine.freezeChannel(ch, sourceOnly: true)
        #expect(rack.freezePlugins(ch)?.effects.isEmpty == true, "Offline nur das Instrument")
        let deadline = Date().addingTimeInterval(60)
        while engine.freezeRecords[ch] == nil, engine.freezeJobs[ch] != nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try #require(rack.isFrozen(ch), "Hinweis: \(engine.transportState.transportHint ?? "-")")
        let fx = try #require(rack._liveEffect(ch, at: 0))
        #expect(rack._nodeAfterFreeze(ch) === fx, "Freeze-Quelle spielt in den Effekt")
        rack.openEffectEditor(ch, index: 0)
        rack.closeEditors(ch)
        engine.publishSnapshot()
        #expect(rack.isFrozen(ch) && engine.freezeRecords[ch] != nil, "Effekt-Editor taut nicht auf")
        // Gespeichert mit Modus.
        let json = String(decoding: try JSONEncoder().encode(try #require(rack.channel(ch))), as: UTF8.self)
        #expect(json.contains("freezeSource"))
        // Voll einfrieren: Effekte mit im Take, Quelle direkt vor dem Gain.
        engine.thawChannel(ch, announce: false)
        #expect(rack._nodeAfterFreeze(ch) == nil || rack._nodeAfterFreeze(ch) !== fx)
        engine.freezeChannel(ch, sourceOnly: false)
        let deadline2 = Date().addingTimeInterval(60)
        while engine.freezeRecords[ch] == nil, engine.freezeJobs[ch] != nil, Date() < deadline2 {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try #require(rack.isFrozen(ch), "Hinweis 2: \(engine.transportState.transportHint ?? "-")")
        #expect(rack._nodeAfterFreeze(ch) === rack._gain(ch))
        #expect(rack._freezeAdvance(ch) == 0)
    }

    /// Während der Wiedergabe fertig gerechnet (R9zk): der Kanal spielt live weiter, der Take kommt beim Stopp.
    @Test @MainActor func takeFinishedDuringPlaybackWaitsForTheStop() async throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        rack._instantiateOverride = { _, done in done(AVAudioUnitSampler()) }
        defer { rack._instantiateOverride = nil }
        let ch = try #require(rack.addChannel(name: "Frz"))
        rack.setMuted(ch, true)
        rack.setInstrument(Self.sampler, for: ch)
        try #require(rack.instrumentStatus[ch] == .ready)
        let tracks = engine.patterns[0].tracks
        for x in tracks { for i in x.lane.steps.indices { x.lane.steps[i].isActive = false } }
        let t = tracks[0]
        t.instrumentID = ch
        t.lane.stepCount = 4
        t.lane.steps[0].isActive = true; t.lane.steps[0].notes = [60]; t.lane.steps[0].probability = 1
        engine.publishSnapshot()
        guard rack.outputSampleRate != nil else { Issue.record("kein Audiogerät"); return }
        engine.setClockMode(.external)
        engine.play()
        engine.freezeChannel(ch)
        let deadline = Date().addingTimeInterval(60)
        while engine.freezeParked[ch] == nil, engine.freezeJobs[ch] != nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(engine.freezeParked[ch] != nil && !rack.isFrozen(ch), "im Lauf nicht umgeschaltet")
        engine.stop()
        let deadline2 = Date().addingTimeInterval(10)
        while !rack.isFrozen(ch), Date() < deadline2 { try await Task.sleep(nanoseconds: 50_000_000) }
        #expect(rack.isFrozen(ch) && engine.freezeRecords[ch] != nil && engine.freezeParked.isEmpty)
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

/// Test-Instrument, das erst 0,3 s (Wanduhr) nach dem Anlegen der Renderressourcen klingt; danach 0,5 je
/// gehaltener Note.
final class LateLoadTestInstrument: AUAudioUnit {
    static let desc = AudioComponentDescription(componentType: kAudioUnitType_MusicDevice,
                                                componentSubType: 0x6C617465,       // 'late'
                                                componentManufacturer: 0x466F4674,  // 'FoFt'
                                                componentFlags: AudioComponentFlags.sandboxSafe.rawValue,
                                                componentFlagsMask: 0)
    private static let registered: Void = {
        AUAudioUnit.registerSubclass(LateLoadTestInstrument.self, as: desc, name: "FoF Test: Late", version: 1)
    }()
    static func register() { _ = registered }
    private let readyAt = ManagedAtomic<UInt64>(0)
    private let held = ManagedAtomic<Int>(0)
    private var outArray: AUAudioUnitBusArray!
    override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        try super.init(componentDescription: componentDescription, options: options)
        let bus = try AUAudioUnitBus(format: AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!)
        outArray = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [bus])
        maximumFramesToRender = 4096
    }
    override var outputBusses: AUAudioUnitBusArray { outArray }
    override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        readyAt.store(DispatchTime.now().uptimeNanoseconds + 300_000_000, ordering: .relaxed)   // „lädt nach“
    }
    override func reset() { held.store(0, ordering: .relaxed) }
    override var internalRenderBlock: AUInternalRenderBlock {
        let readyAt = readyAt, held = held
        return { _, _, frames, _, data, events, _ in
            let ready = DispatchTime.now().uptimeNanoseconds >= readyAt.load(ordering: .relaxed)
            var e = events
            while let ev = e {
                if ev.pointee.head.eventType == .MIDI {
                    let m = ev.pointee.MIDI
                    if m.data.0 & 0xF0 == 0x90, m.data.2 > 0, ready { held.store(1, ordering: .relaxed) }
                    if m.data.0 & 0xF0 == 0x80 || (m.data.0 & 0xF0 == 0x90 && m.data.2 == 0)
                        || (m.data.0 & 0xF0 == 0xB0 && m.data.1 == 123) { held.store(0, ordering: .relaxed) }
                }
                e = UnsafePointer(ev.pointee.head.next)
            }
            let v: Float = held.load(ordering: .relaxed) == 1 ? 0.5 : 0
            for buf in UnsafeMutableAudioBufferListPointer(data) {
                guard let p = buf.mData?.assumingMemoryBound(to: Float.self) else { continue }
                for i in 0..<Int(frames) { p[i] = v }
            }
            return noErr
        }
    }
}
