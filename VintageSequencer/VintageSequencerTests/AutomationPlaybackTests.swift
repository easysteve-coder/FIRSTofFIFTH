import Testing
import Foundation
import AVFoundation
import Atomics
@testable import VintageSequencer

// v1.20.240 — Automation hörbar (Read, Lautstärke): Stufe, Snapshot, Rack.

@MainActor @Suite(.serialized) struct AutomationPlaybackTests {

    private static let tps: Double = {
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
        return 1_000_000_000.0 * Double(tb.denom) / Double(tb.numer)
    }()

    /// Rendert einen Block der Stufe direkt (Eingang konstant 1) und liefert die Ausgabe links.
    private func render(_ u: AutomationStageUnit, host: UInt64, frames: Int) -> [Float] {
        let block = u.internalRenderBlock
        let abl = AudioBufferList.allocate(maximumBuffers: 2)
        defer { for b in abl { b.mData?.deallocate() }; free(abl.unsafeMutablePointer) }
        for i in 0..<2 {
            abl[i] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4),
                                 mData: UnsafeMutableRawPointer.allocate(byteCount: frames * 4, alignment: 4))
        }
        var ts = AudioTimeStamp()
        ts.mHostTime = host; ts.mFlags = [.hostTimeValid]
        var flags = AudioUnitRenderActionFlags()
        let pull: AURenderPullInputBlock = { _, _, n, _, data in
            for b in UnsafeMutableAudioBufferListPointer(data) {
                let p = b.mData!.assumingMemoryBound(to: Float.self)
                for k in 0..<Int(n) { p[k] = 1 }
            }
            return noErr
        }
        #expect(block(&flags, &ts, AUAudioFrameCount(frames), 0, abl.unsafeMutablePointer, nil, pull) == noErr)
        let p = abl[0].mData!.assumingMemoryBound(to: Float.self)
        return Array(UnsafeBufferPointer(start: p, count: frames))
    }

    private func stage() throws -> (AutomationStageUnit, AutomationRing) {
        AutomationStageUnit.register()
        let u = try AutomationStageUnit(componentDescription: AutomationStageUnit.componentDescription)
        let ring = AutomationRing()
        u.ring = ring
        ring.epoch.store(7, ordering: .relaxed)
        try u.allocateRenderResources()
        return (u, ring)
    }
    private let tpf = tps / 48_000
    private let base: UInt64 = 1_000_000_000
    private func at(_ f: Int) -> UInt64 { base + UInt64(Double(f) * tpf) }
    private func run(_ u: AutomationStageUnit, blocks: Range<Int>) -> [Float] {
        blocks.flatMap { render(u, host: at($0 * 512), frames: 512) }
    }

    @Test func stageFollowsPointsLinearlyAndReturnsToTheFader() throws {
        let (u, ring) = try stage()
        defer { u.deallocateRenderResources() }
        #expect(render(u, host: base &- UInt64(512 * tpf), frames: 512).allSatisfy { abs($0 - 1) < 1e-6 }, "ohne Punkte: Fader")
        // Kurve: Schnitt bei Frame 100 auf 0, linear auf 1 bei Frame 1100.
        ring.push(host: at(100), value: 0, flags: .cut, session: 1, epoch: 7)
        ring.push(host: at(1100), value: 1, session: 1, epoch: 7)
        var out = run(u, blocks: 0..<3)
        #expect(abs(out[99] - 1) < 1e-3, "vor dem ersten Punkt noch der Fader")
        #expect(out[100] < 1 && out[100] > 0.99, "Überblendung statt Sprung: \(out[100])")
        #expect(abs(out[600] - 0.5) < 0.01, "linear in der Mitte: \(out[600])")
        #expect(abs(out[1100] - 1) < 0.01 && abs(out[1500] - 1) < 0.01)
        // Halte-Stufe innerhalb des Laufs: alter Wert 1 Frame davor, dann Sprung, höchstens 5 ms Überblendung.
        ring.push(host: at(1599), value: 1, session: 1, epoch: 7)
        ring.push(host: at(1600), value: 0.25, session: 1, epoch: 7)
        out += run(u, blocks: 3..<6)
        #expect(out[1600] > 0.99 && abs(out[1600 + 200] - 0.25) < 1e-3, "Sprung entknackt: \(out[1600]), \(out[1800])")
        // Schnitt (Cycle): bis zu seiner Zeit kein Vorziehen.
        ring.push(host: at(3200), value: 0.25, session: 1, epoch: 7)
        ring.push(host: at(3300), value: 1, flags: .cut, session: 1, epoch: 7)
        out += run(u, blocks: 6..<8)
        #expect(abs(out[3299] - 0.25) < 1e-3, "kein Vorziehen zum Schnitt: \(out[3299])")
        #expect(abs(out[3300 + 260] - 1) < 1e-3)
        // Stoppkante der Sitzung 1 bei Frame 4200: danach der Fader (0,5); Punkte dieser Sitzung danach wirken nicht.
        ring.hand.store(Float(0.5).bitPattern, ordering: .relaxed)
        ring.releaseSession.store(1, ordering: .relaxed)
        ring.releaseAt.store(at(4200), ordering: .releasing)
        ring.push(host: at(4300), value: 0, session: 1, epoch: 7)
        out += run(u, blocks: 8..<10)
        #expect(abs(out[4199] - 1) < 1e-3 && abs(out[4199 + 300] - 0.5) < 1e-3, "Rückgabe an der Kante: \(out[4199]), \(out[4499])")
        // Neue Sitzung sofort danach: gilt trotz der Stoppkante der alten.
        ring.push(host: at(5200), value: 0, flags: .cut, session: 2, epoch: 7)
        out += run(u, blocks: 10..<12)
        #expect(abs(out[5200 + 300]) < 1e-3, "neue Sitzung: \(out[5500])")
        // Rückgabe aus dem Tick (Song aus) und fremde Belegung.
        ring.push(host: at(6200), value: 0, flags: .release, session: 2, epoch: 7)
        ring.push(host: at(6300), value: 0, flags: .cut, session: 2, epoch: 3)
        out += run(u, blocks: 12..<14)
        #expect(abs(out[6199]) < 1e-3 && abs(out[6200 + 300] - 0.5) < 1e-3, "Song aus: Fader; andere Belegung wirkt nicht")
        #expect(ring.pending == 0)
        // Aus: Fader, auch mit Punkten.
        ring.push(host: at(7200), value: 0, flags: .cut, session: 2, epoch: 7)
        ring.enabled.store(false, ordering: .relaxed)
        out += run(u, blocks: 14..<16)
        #expect(abs(out[7200 + 300] - 0.5) < 1e-3)
        // Wieder ein (R21-05): ohne neuen Stützpunkt bleibt der Fader; erst der nächste Punkt macht die Kurve hörbar.
        ring.enabled.store(true, ordering: .relaxed)
        out += run(u, blocks: 16..<17)
        #expect(abs(out[16 * 512 + 400] - 0.5) < 1e-3, "kein alter Kurvenwert")
        ring.push(host: at(17 * 512 + 10), value: 0, flags: .cut, session: 2, epoch: 7)
        out += run(u, blocks: 17..<18)
        #expect(abs(out[17 * 512 + 10 + 300]) < 1e-3)
    }

    @Test func touchOverridesAndNewAttachmentStartsClean() throws {
        let (u, ring) = try stage()
        defer { u.deallocateRenderResources() }
        ring.push(host: at(0), value: 0.2, flags: .cut, session: 1, epoch: 7)
        _ = run(u, blocks: 0..<1)
        ring.touchValue.store(Float(0.8).bitPattern, ordering: .relaxed)
        ring.touching.store(true, ordering: .relaxed)
        let touched = run(u, blocks: 1..<2)
        #expect(abs(touched[511] - 0.8) < 1e-3)
        ring.touching.store(false, ordering: .relaxed)
        let back = run(u, blocks: 2..<3)
        #expect(abs(back[511] - 0.2) < 1e-3, "nach dem Loslassen wieder die Kurve")
        // Neubelegung: alter Zustand und alte Punkte gelten nicht.
        ring.push(host: at(2000), value: 0, flags: .cut, session: 1, epoch: 7)
        ring.epoch.store(8, ordering: .relaxed)
        ring.reset.wrappingIncrement(ordering: .releasing)
        ring.hand.store(Float(1).bitPattern, ordering: .relaxed)
        let fresh = run(u, blocks: 3..<6)
        #expect(abs(fresh.last! - 1) < 1e-3, "neue Belegung beginnt beim Fader")
    }

    @Test func snapshotValuesLeftAndRight() {
        let a = AutomationSnapshot(slot: 0, pulses: [0, 24, 48], values: [0, 1, 0.5], hold: [false, true, false])
        #expect(a.value(at: 12) == 0.5)
        #expect(a.value(at: 30) == 1, "gehalten")
        #expect(a.value(at: 48) == 0.5 && a.value(at: 48, left: true) == 1, "Halte-Sprung: links der alte Wert")
        #expect(a.value(at: 24, left: true) == 1 && a.value(at: 24) == 1, "linear: stetig")
        #expect(a.value(at: -5) == 0 && a.value(at: 1000) == 0.5)
        #expect(a.index(atOrBefore: 23.9) == 0 && a.index(atOrBefore: 24) == 1 && a.index(atOrBefore: -1) == -1)
    }

    @Test func rackInstallsTheStageAndTheFileKeepsTheCurve() throws {
        let rack = InstrumentRack()
        rack.setMasterVolume(0)
        rack._instantiateOverride = { _, done in done(AVAudioUnitSampler()) }
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        let a = try #require(rack.addChannel(name: "A"))
        rack.setInstrument(PluginRef(description: AVAudioUnitSampler().audioComponentDescription, name: "Sampler"), for: a)
        #expect(rack._autoStage(a) == nil && rack.automationSnapshots().isEmpty)
        let lane = AutomationLane(target: .volume, points: [.init(pulse: 0, value: 0.2), .init(pulse: 96, value: 1)])
        rack.setAutomation(lane, target: .volume, for: a)
        let stage = try #require(rack._autoStage(a))
        #expect(stage.ring === rack.automationRing(try #require(rack._slot(a))))
        let snap = try #require(rack.automationSnapshots().first)
        #expect(snap.pulses == [0, 96] && abs(snap.values[1] - InstrumentRack.mixerVolume(1)) < 1e-6)
        #expect(rack._isHooked(a) || !rack._graphIsRunning)
        // Fader: Handwert in der Stufe, Mixer nur Stumm/Solo.
        rack.setVolume(a, 0.5)
        let r = rack.automationRing(try #require(rack._slot(a)))
        #expect(Float(bitPattern: r.hand.load(ordering: .relaxed)) == InstrumentRack.mixerVolume(0.5))
        // Datei.
        let data = try #require(rack.channel(a))
        let back = try JSONDecoder().decode(InstrumentChannelData.self, from: try JSONEncoder().encode(data))
        #expect(back.automation == [lane])
        // Hüllkurve aus: Stufe bleibt (kein Umbau, R18-05), spielt den Fader, nichts im Snapshot.
        var off = lane; off.enabled = false
        rack.setAutomation(off, target: .volume, for: a)
        #expect(rack._autoStage(a) != nil && rack.automationSnapshots().isEmpty)
        let enabledNow = r.enabled.load(ordering: .relaxed)
        #expect(!enabledNow)
        // Entfernen: Stufe weg (Stillstand).
        rack.setAutomation(nil, target: .volume, for: a)
        #expect(rack._autoStage(a) == nil)
        #expect(rack._outputQueryFaults == 0)
    }
}

// v1.20.243 — Panorama in derselben Stufe.
extension AutomationPlaybackTests {
    private func renderLR(_ u: AutomationStageUnit, host: UInt64, frames: Int) -> ([Float], [Float]) {
        let block = u.internalRenderBlock
        let abl = AudioBufferList.allocate(maximumBuffers: 2)
        defer { for b in abl { b.mData?.deallocate() }; free(abl.unsafeMutablePointer) }
        for i in 0..<2 {
            abl[i] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4),
                                 mData: UnsafeMutableRawPointer.allocate(byteCount: frames * 4, alignment: 4))
        }
        var ts = AudioTimeStamp()
        ts.mHostTime = host; ts.mFlags = [.hostTimeValid]
        var flags = AudioUnitRenderActionFlags()
        let pull: AURenderPullInputBlock = { _, _, n, _, data in
            for b in UnsafeMutableAudioBufferListPointer(data) {
                let p = b.mData!.assumingMemoryBound(to: Float.self)
                for k in 0..<Int(n) { p[k] = 1 }
            }
            return noErr
        }
        #expect(block(&flags, &ts, AUAudioFrameCount(frames), 0, abl.unsafeMutablePointer, nil, pull) == noErr)
        let l = abl[0].mData!.assumingMemoryBound(to: Float.self), r = abl[1].mData!.assumingMemoryBound(to: Float.self)
        return (Array(UnsafeBufferPointer(start: l, count: frames)), Array(UnsafeBufferPointer(start: r, count: frames)))
    }

    @Test func panLaneBalancesWithinFiveMilliseconds() throws {
        AutomationStageUnit.register()
        let u = try AutomationStageUnit(componentDescription: AutomationStageUnit.componentDescription)
        let gain = AutomationRing(), pan = AutomationRing()
        u.ring = gain; u.panRing = pan
        pan.hand.store(Float(0).bitPattern, ordering: .relaxed)
        pan.epoch.store(3, ordering: .relaxed)
        try u.allocateRenderResources()
        defer { u.deallocateRenderResources() }
        let tpf = Self.tps / 48_000, base: UInt64 = 1_000_000_000
        // Handwert Mitte: beide Seiten voll.
        let (l0, r0) = renderLR(u, host: base, frames: 512)
        #expect(abs(l0[511] - 1) < 1e-6 && abs(r0[511] - 1) < 1e-6)
        // Kurve ganz links ab Frame 600: rechts stumm, links voll, Übergang ≤ 5 ms (240 Frames).
        pan.push(host: base + UInt64(600 * tpf), value: -1, flags: .cut, session: 1, epoch: 3)
        var L: [Float] = l0, R: [Float] = r0
        for b in 1..<3 { let (l, r) = renderLR(u, host: base + UInt64(Double(b * 512) * tpf), frames: 512); L += l; R += r }
        #expect(abs(R[599] - 1) < 1e-3, "vor dem Punkt Mitte")
        #expect(abs(R[600 + 241]) < 1e-3 && abs(L[600 + 241] - 1) < 1e-6, "links: \(L[841]) rechts: \(R[841])")
        let p = Float(bitPattern: u.currentPan.load(ordering: .relaxed))
        #expect(abs(p + 1) < 1e-6)
    }

    @Test func rackPanLaneUsesTheStageAndCentresTheMixer() throws {
        let rack = InstrumentRack()
        rack.setMasterVolume(0)
        rack._instantiateOverride = { _, done in done(AVAudioUnitSampler()) }
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        let a = try #require(rack.addChannel(name: "A"))
        rack.setInstrument(PluginRef(description: AVAudioUnitSampler().audioComponentDescription, name: "Sampler"), for: a)
        rack.setPan(a, 0.4)
        let lane = AutomationLane(target: .pan, points: [.init(pulse: 0, value: -0.5), .init(pulse: 96, value: 0.5)])
        rack.setAutomation(lane, target: .pan, for: a)
        let stage = try #require(rack._autoStage(a))
        let slot = try #require(rack._slot(a))
        #expect(stage.panRing === rack.automationRing(slot, lane: 1))
        let snaps = rack.automationSnapshots()
        #expect(snaps.count == 1 && snaps[0].lane == 1 && snaps[0].values == [-0.5, 0.5], "Panorama roh, nur die eingeschaltete Kurve")
        #expect(Float(bitPattern: rack.automationRing(slot, lane: 1).hand.load(ordering: .relaxed)) == 0.4, "Handwert in der Stufe")
        #expect(rack._mixerPan(a) == 0, "Mixer in der Mitte, das Panorama trägt die Stufe")
        let enabledPan = rack.automationRing(slot, lane: 1).enabled.load(ordering: .relaxed)
        let enabledVol = rack.automationRing(slot, lane: 0).enabled.load(ordering: .relaxed)
        #expect(enabledPan && !enabledVol)
        rack.setAutomation(nil, target: .pan, for: a)
        #expect(rack._autoStage(a) == nil)
        #expect(rack._mixerPan(a) == 0.4, "ohne Stufe wieder im Mixer")
    }
}

// v1.20.244 — Speichern während eines Schreibdurchgangs übernimmt das Bisherige und schreibt nahtlos weiter (R20-01).
@MainActor @Suite(.serialized) struct AutomationSessionCommitTests {
    @Test func saveFlushKeepsTheTakeAndContinues() throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        let a = try #require(rack.addChannel(name: "A"))
        defer { rack.replaceAll([]) }
        var lane = AutomationLane(target: .volume, points: [.init(pulse: 0, value: 1)])
        lane.mode = .latch
        rack.setAutomation(lane, target: .volume, for: a)
        let k = AutomationKey(a, .volume)
        let sess = AutomationWriteSession(mode: .latch, value: 0.3)
        sess.segments = [[(24, 0.3), (48, 0.3)]]
        engine.automationSessions[k] = sess
        engine.flushAutomationSessions(keepOpen: true)
        let l1 = try #require(rack.channel(a)?.automationLane(.volume))
        #expect(abs((l1.value(at: 36) ?? 0) - 0.3) < 1e-9, "Bisheriges übernommen")
        #expect(engine.automationSessions[k] === sess)
        #expect(sess.segments.count == 1 && sess.segments[0].count == 1 && sess.segments[0][0].pulse == 48)
        // Weiter geschrieben bis 96, dann Stopp: ein durchgehender Abschnitt.
        sess.segments[0].append((96, 0.3))
        engine.commitAutomationSessions([k])
        let l2 = try #require(rack.channel(a)?.automationLane(.volume))
        #expect(abs((l2.value(at: 72) ?? 0) - 0.3) < 1e-9 && abs((l2.value(at: 36) ?? 0) - 0.3) < 1e-9)
        #expect(engine.automationSessions[k] == nil)
    }

    /// R20-03: Moduswechsel übernimmt den offenen Durchgang zuerst; der Wechsel wirkt auf die übernommene Kurve.
    @Test func modeChangeCommitsTheTakeFirst() throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        let a = try #require(rack.addChannel(name: "A"))
        defer { rack.replaceAll([]) }
        var lane = AutomationLane(target: .pan, points: [.init(pulse: 0, value: 0)])
        lane.mode = .latch
        rack.setAutomation(lane, target: .pan, for: a)
        let k = AutomationKey(a, .pan)
        let sess = AutomationWriteSession(mode: .latch, value: -0.8)
        sess.segments = [[(24, -0.8), (48, -0.8)]]
        engine.automationSessions[k] = sess
        var read = lane; read.mode = .read
        engine.setChannelAutomation(a, target: .pan, lane: read, actionName: "x")
        let now = try #require(rack.channel(a)?.automationLane(.pan))
        #expect(now.mode == .read)
        #expect(abs((now.value(at: 36) ?? 0) + 0.8) < 1e-9, "Take ist in der Kurve")
        #expect(engine.automationSessions[k] == nil)
    }

    /// R21-01: Am Punktlimit bleibt beim Speichern der ganze Take in der Sitzung.
    @Test func rejectedTakeSurvivesASave() throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        let a = try #require(rack.addChannel(name: "A"))
        defer { rack.replaceAll([]) }
        var lane = AutomationLane(target: .volume,
                                  points: (0..<AutomationLane.maxPoints).map { .init(pulse: Double($0), value: 0.5) })
        lane.mode = .latch
        rack.setAutomation(lane, target: .volume, for: a)
        let k = AutomationKey(a, .volume)
        let sess = AutomationWriteSession(mode: .latch, value: 0.1)
        sess.segments = [[(100.25, 0.1), (100.5, 0.9), (100.75, 0.1)]]
        engine.automationSessions[k] = sess
        engine.flushAutomationSessions(keepOpen: true)
        #expect(rack.channel(a)?.automationLane(.volume) == lane, "Kurve unverändert")
        #expect(engine.automationSessions[k] === sess && sess.segments[0].count == 3, "Take erhalten")
    }

    /// R21-03: Wechsel Latch → Touch löst die hörbare Übersteuerung auch ohne Sitzung.
    @Test func modeChangeReleasesTheOverride() throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        rack._instantiateOverride = { _, done in done(AVAudioUnitSampler()) }
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        let a = try #require(rack.addChannel(name: "A"))
        rack.setInstrument(PluginRef(description: AVAudioUnitSampler().audioComponentDescription, name: "Sampler"), for: a)
        var lane = AutomationLane(target: .pan, points: [.init(pulse: 0, value: 0)])
        lane.mode = .latch
        engine.setChannelAutomation(a, target: .pan, lane: lane, actionName: "x")
        let slot = try #require(rack._slot(a))
        rack.setAutomationTouch(a, target: .pan, value: -0.7)
        let before = rack.automationRing(slot, lane: 1).touching.load(ordering: .acquiring)
        #expect(before)
        var touch = lane; touch.mode = .touch
        engine.setChannelAutomation(a, target: .pan, lane: touch, actionName: "x")
        let after = rack.automationRing(slot, lane: 1).touching.load(ordering: .acquiring)
        #expect(!after)
    }

    /// R22-03: Ein von der Engine beendeter Griff verstellt mit späten Werten nicht den Handwert.
    @Test func orphanedGripDoesNotChangeTheHandValue() throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        let a = try #require(rack.addChannel(name: "A"))
        defer { rack.replaceAll([]) }
        rack.setPan(a, 0.2)
        let k = AutomationKey(a, .pan)
        engine.automationOrphanGrips.insert(k)
        rack.setPan(a, -0.9)
        #expect(rack.channel(a)?.pan == 0.2, "späte Ausgabe verpufft")
        let accepted = rack.panTouched(a, began: false)
        #expect(!accepted && !engine.automationOrphanGrips.contains(k))
        rack.setPan(a, -0.9)
        #expect(rack.channel(a)?.pan == -0.9, "danach wieder normal")
    }

    /// R22-07: Eine Punktänderung während Latch lässt den Durchgang offen.
    @Test func pointEditKeepsTheOpenTake() throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        let a = try #require(rack.addChannel(name: "A"))
        defer { rack.replaceAll([]) }
        var lane = AutomationLane(target: .volume, points: [.init(pulse: 0, value: 1)])
        lane.mode = .latch
        rack.setAutomation(lane, target: .volume, for: a)
        let k = AutomationKey(a, .volume)
        let sess = AutomationWriteSession(mode: .latch, value: 0.3)
        sess.segments = [[(24, 0.3), (48, 0.3)]]
        engine.automationSessions[k] = sess
        var edited = lane
        edited.set(.init(pulse: 960, value: 0.7))
        engine.setChannelAutomation(a, target: .volume, lane: edited, actionName: "x")
        #expect(engine.automationSessions[k] === sess, "Durchgang offen")
        engine.commitAutomationSessions([k])
        let now = try #require(rack.channel(a)?.automationLane(.volume))
        #expect(abs((now.value(at: 36) ?? 0) - 0.3) < 1e-9 && now.points.contains { $0.pulse == 960 }, "Take und Punkt")
    }
}
