import Testing
import Foundation
import AVFoundation
import AudioToolbox
import Atomics
@testable import VintageSequencer

// MARK: - Effekt aus dem Insert entfernen (Meldung 30.11.: Epic Hall klang nach dem Entfernen weiter)
//
// Drei Fälle getrennt: Kanal live, Kanal voll eingefroren (Effekte im Take), Kanal nur mit eingefrorenem
// Instrument (Effekte live hinter der Freeze-Quelle). Gemessen an der Pegelanzeige des Kanals (nach dem
// Fader) und der Summe (vor dem Summenregler); die Summe steht auf 0, aus dem Lautsprecher kommt nichts.

/// Test-Instrument: 220-Hz-Sinus, solange eine Note gehalten wird.
final class SineTestInstrument: AUAudioUnit {
    static let desc = AudioComponentDescription(componentType: kAudioUnitType_MusicDevice,
                                                componentSubType: 0x73696E65,       // 'sine'
                                                componentManufacturer: 0x466F4674,  // 'FoFt'
                                                componentFlags: AudioComponentFlags.sandboxSafe.rawValue,
                                                componentFlagsMask: 0)
    private static let registered: Void = {
        AUAudioUnit.registerSubclass(SineTestInstrument.self, as: desc, name: "FoF Test: Sine", version: 1)
    }()
    static func register() { _ = registered }
    private let held = ManagedAtomic<Int>(0)
    /// Gerechnete Frames (Tests: wie oft die Engine abruft).
    let renderedFrames = ManagedAtomic<Int>(0)
    private var outArray: AUAudioUnitBusArray!
    override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        try super.init(componentDescription: componentDescription, options: options)
        let bus = try AUAudioUnitBus(format: AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!)
        outArray = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [bus])
        maximumFramesToRender = 4096
    }
    override var outputBusses: AUAudioUnitBusArray { outArray }
    override func reset() { held.store(0, ordering: .relaxed) }
    override var internalRenderBlock: AUInternalRenderBlock {
        let held = held, rendered = renderedFrames
        var phase = 0.0
        return { _, _, frames, _, data, events, _ in
            rendered.wrappingIncrement(by: Int(frames), ordering: .relaxed)
            var e = events
            while let ev = e {
                if ev.pointee.head.eventType == .MIDI {
                    let m = ev.pointee.MIDI
                    if m.data.0 & 0xF0 == 0x90, m.data.2 > 0 { held.store(1, ordering: .relaxed) }
                    if m.data.0 & 0xF0 == 0x80 || (m.data.0 & 0xF0 == 0x90 && m.data.2 == 0)
                        || (m.data.0 & 0xF0 == 0xB0 && m.data.1 == 123) { held.store(0, ordering: .relaxed) }
                }
                e = UnsafePointer(ev.pointee.head.next)
            }
            let on = held.load(ordering: .relaxed) == 1
            let buffers = UnsafeMutableAudioBufferListPointer(data)
            for i in 0..<Int(frames) {
                let v: Float = on ? Float(0.5 * sin(phase)) : 0
                phase += 2 * .pi * 220 / 48_000
                if phase > 2 * .pi { phase -= 2 * .pi }
                for buf in buffers { buf.mData?.assumingMemoryBound(to: Float.self)[i] = v }
            }
            return noErr
        }
    }
}

/// Messprotokoll der Epic-Hall-Probe (Test-Ausgaben erscheinen nicht im Ergebnisbündel).
private func probeLog(_ text: String) {
    let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("fof-epic-hall-probe.txt")
    let line = Data((text + "\n").utf8)
    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line); try? h.close() }
    else { try? line.write(to: url) }
}

@MainActor @Suite(.serialized) struct EffectRemovalTests {
    static let sine = PluginRef(description: SineTestInstrument.desc, name: "Sine")
    static let reverbRef = PluginRef(description: AVAudioUnitReverb().audioComponentDescription, name: "Reverb")
    static let epicHall = PluginRef(description: AudioComponentDescription(componentType: 0x61756678, componentSubType: 0x45706832,
                                                                           componentManufacturer: 0x53745363, componentFlags: 0, componentFlagsMask: 0),
                                    name: "Epic Hall")
    static var epicInstalled: Bool {
        AVAudioUnitComponentManager.shared().components(matching: epicHall.componentDescription).first != nil
    }

    /// Rack mit Sinus-Kanal und einem Effekt; `outOfProcess` lädt den Effekt wie FoF standardmäßig im Hilfsprozess.
    func rack(effect: PluginRef, outOfProcess: Bool = false) async throws -> (InstrumentRack, UUID)? {
        SineTestInstrument.register()
        let rack = InstrumentRack()
        rack.setMasterVolume(0)
        rack._instantiateOverride = { ref, done in
            if ref.componentKey == Self.sine.componentKey {
                AVAudioUnit.instantiate(with: SineTestInstrument.desc, options: []) { u, _ in done(u) }
            } else if ref.componentKey == Self.reverbRef.componentKey {
                let r = AVAudioUnitReverb(); r.loadFactoryPreset(.largeHall2); r.wetDryMix = 100; done(r)
            } else {
                AVAudioUnit.instantiate(with: ref.componentDescription, options: outOfProcess ? .loadOutOfProcess : []) { u, _ in done(u) }
            }
        }
        let a = try #require(rack.addChannel(name: "A"))
        rack.setInstrument(Self.sine, for: a)
        rack.addEffect(effect, to: a)
        let deadline = Date().addingTimeInterval(15)
        while (rack.instrumentStatus[a] != .ready || rack.effectStatus[a] != [.ready]), Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        try #require(rack.instrumentStatus[a] == .ready && rack.effectStatus[a] == [.ready])
        guard rack.outputSampleRate != nil, rack._graphIsRunning else { Issue.record("kein Audiogerät"); return nil }
        return (rack, a)
    }

    /// Höchster Pegel der Kanal- und der Summenanzeige über `seconds`.
    func levels(_ rack: InstrumentRack, _ a: UUID, seconds: Double) async throws -> (channel: Float, master: Float) {
        let meter = try #require(rack.meter(for: a))
        _ = meter.take(); _ = rack.masterMeter.take()
        try await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
        let c = meter.take(), m = rack.masterMeter.take()
        return (max(c.left, c.right), max(m.left, m.right))
    }

    /// Fall 1, live: Hallfahne läuft, Effekt raus — Kanal und Summe sofort still (Instrument schweigt schon).
    @Test func removingAReverbSilencesTheChannelAtOnce() async throws {
        guard let (rack, a) = try await rack(effect: Self.reverbRef) else { return }
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        let route = rack.route(for: a)
        _ = rack.sendFromMain(route: route, 0x90, 60, 100)
        try await Task.sleep(nanoseconds: 600_000_000)
        _ = rack.sendFromMain(route: route, 0x80, 60, 0)
        let tail = try await levels(rack, a, seconds: 0.2)
        #expect(tail.channel > 0.01, "Hallfahne nach dem Loslassen: \(tail)")
        rack.removeEffect(at: 0, from: a)
        _ = try await levels(rack, a, seconds: 0.1)                     // Block, der beim Entfernen lief
        let after = try await levels(rack, a, seconds: 0.4)
        #expect(after.channel < 0.0005 && after.master < 0.0005, "nach dem Entfernen: \(after)")
        #expect(rack._liveEffect(a, at: 0) == nil && rack.channel(a)?.effects.isEmpty == true)
    }

    /// Fall 1 mit dem echten Epic Hall (falls installiert), im eigenen Prozess und im Hilfsprozess: Freeze an,
    /// Effekt raus. Protokolliert Parameter und Pegel.
    @Test(arguments: [false, true]) func removingEpicHallWithFreezeOn(outOfProcess: Bool) async throws {
        guard Self.epicInstalled else { probeLog("Epic Hall nicht installiert – übersprungen"); return }
        guard let (rack, a) = try await rack(effect: Self.epicHall, outOfProcess: outOfProcess) else { return }
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        let unit = try #require(rack._liveEffect(a, at: 0))
        let params = unit.auAudioUnit.parameterTree?.allParameters ?? []
        probeLog("Epic Hall (\(outOfProcess ? "Hilfsprozess" : "eigener Prozess")) Parameter: "
                 + params.map { "\($0.displayName)=\($0.value)" }.joined(separator: ", "))
        let freeze = params.first { $0.displayName.localizedCaseInsensitiveContains("freeze") }
        let route = rack.route(for: a)
        _ = rack.sendFromMain(route: route, 0x90, 60, 100)
        try await Task.sleep(nanoseconds: 800_000_000)
        if let freeze { freeze.value = freeze.maxValue }
        try await Task.sleep(nanoseconds: 200_000_000)
        _ = rack.sendFromMain(route: route, 0x80, 60, 0)
        let held = try await levels(rack, a, seconds: 1.0)
        probeLog("Epic Hall gehalten (Freeze \(freeze == nil ? "fehlt" : "an")): \(held)")
        rack.removeEffect(at: 0, from: a)
        _ = try await levels(rack, a, seconds: 0.1)
        let after = try await levels(rack, a, seconds: 0.5)
        probeLog("Epic Hall nach dem Entfernen: \(after)")
        #expect(after.channel < 0.0005 && after.master < 0.0005, "nach dem Entfernen: \(after), gehalten: \(held)")
    }

    /// Stephans Ablauf (iMac): Epic Hall mit Freeze im Platz durch Gravity ersetzt (Menü am Platz, `assignEffect`).
    /// Ohne Eingangssignal darf danach nichts mehr kommen — weder während Gravity lädt noch danach.
    @Test func replacingEpicHallWithGravityDropsTheFrozenHall() async throws {
        let gravity = PluginRef(description: AudioComponentDescription(componentType: 0x61756678, componentSubType: 0x47727632,
                                                                       componentManufacturer: 0x53745363, componentFlags: 0, componentFlagsMask: 0),
                                name: "Gravity")
        guard Self.epicInstalled, AVAudioUnitComponentManager.shared().components(matching: gravity.componentDescription).first != nil
        else { probeLog("Gravity/Epic Hall nicht installiert – übersprungen"); return }
        guard let (rack, a) = try await rack(effect: Self.epicHall, outOfProcess: true) else { return }
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        let unit = try #require(rack._liveEffect(a, at: 0))
        let freeze = unit.auAudioUnit.parameterTree?.allParameters.first { $0.displayName == "Freeze" }
        let route = rack.route(for: a)
        _ = rack.sendFromMain(route: route, 0x90, 60, 100)
        try await Task.sleep(nanoseconds: 800_000_000)
        freeze?.value = freeze?.maxValue ?? 1
        try await Task.sleep(nanoseconds: 200_000_000)
        _ = rack.sendFromMain(route: route, 0x80, 60, 0)
        let held = try await levels(rack, a, seconds: 0.5)
        rack.assignEffect(gravity, at: 0, in: a)
        let loading = try await levels(rack, a, seconds: 0.05)
        let deadline = Date().addingTimeInterval(15)
        while rack.effectStatus[a] != [.ready], Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        let ready = rack.effectStatus[a] == [.ready]
        _ = try await levels(rack, a, seconds: 0.1)
        let after = try await levels(rack, a, seconds: 0.6)
        probeLog("Ersetzt durch Gravity: gehalten \(held), während des Ladens \(loading), Gravity bereit \(ready), danach \(after)")
        #expect(ready && after.channel < 0.0005, "nach dem Ersetzen ohne Eingang: \(after)")
        // Mit Eingang hallt Gravity selbst.
        _ = rack.sendFromMain(route: route, 0x90, 60, 100)
        try await Task.sleep(nanoseconds: 500_000_000)
        _ = rack.sendFromMain(route: route, 0x80, 60, 0)
        let own = try await levels(rack, a, seconds: 1.0)
        probeLog("Gravity mit neuer Note, nach dem Loslassen: \(own)")
    }

    /// Gegenprobe zur Audio-Spur (v1.20.162): ein Instrument mit Send wird je Gerätezeit einmal gerechnet.
    @Test func instrumentWithASendRendersAtDeviceRate() async throws {
        guard let (rack, a) = try await rack(effect: Self.reverbRef) else { return }
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        rack.removeEffect(at: 0, from: a)
        let unit = try #require(rack._liveInstrument(a)?.auAudioUnit as? SineTestInstrument)
        let rate = try #require(rack.outputSampleRate)
        func perSecond() async throws -> Double {
            let t0 = Date(), f0 = unit.renderedFrames.load(ordering: .relaxed)
            try await Task.sleep(nanoseconds: 1_000_000_000)
            return Double(unit.renderedFrames.load(ordering: .relaxed) - f0) / Date().timeIntervalSince(t0)
        }
        let alone = try await perSecond()
        let bus = try #require(rack.addBusChannel(name: "Bus"))
        rack.setSend(0, bus: bus, for: a)
        try await Task.sleep(nanoseconds: 200_000_000)
        let post = try await perSecond()
        rack.setSendPre(0, true, for: a)
        try await Task.sleep(nanoseconds: 200_000_000)
        let pre = try await perSecond()
        let text = "Gerät \(rate); Instrument allein \(Int(alone)), Post \(Int(post)), Pre \(Int(pre))"
        #expect(abs(alone / rate - 1) < 0.1 && abs(post / rate - 1) < 0.1 && abs(pre / rate - 1) < 0.1, "\(text)")
    }

    /// Fall 2 und 3: eingefroren. Voll eingefroren (Hall im Take) taut das Entfernen auf; nur Instrument
    /// eingefroren bleibt eingefroren, die Freeze-Quelle hängt danach direkt am Gain.
    @Test(arguments: [false, true]) func removingAnEffectFromAFrozenChannel(sourceOnly: Bool) async throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        rack._instantiateOverride = { ref, done in
            done(ref.componentKey == Self.reverbRef.componentKey ? AVAudioUnitReverb() : AVAudioUnitSampler())
        }
        defer { rack._instantiateOverride = nil }
        let ch = try #require(rack.addChannel(name: "Frz"))
        rack.setMuted(ch, true)
        rack.setInstrument(PluginRef(description: AudioComponentDescription(componentType: kAudioUnitType_MusicDevice, componentSubType: kAudioUnitSubType_Sampler, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0), name: "AUSampler"), for: ch)
        rack.addEffect(Self.reverbRef, to: ch)
        try #require(rack.instrumentStatus[ch] == .ready && rack.effectStatus[ch] == [.ready])
        for x in engine.patterns[0].tracks { for i in x.lane.steps.indices { x.lane.steps[i].isActive = false } }
        let t = engine.patterns[0].tracks[0]
        t.instrumentID = ch
        t.lane.stepCount = 4
        t.lane.steps[0].isActive = true; t.lane.steps[0].notes = [60]; t.lane.steps[0].probability = 1
        engine.publishSnapshot()
        guard rack.outputSampleRate != nil else { Issue.record("kein Audiogerät"); return }
        engine.freezeChannel(ch, sourceOnly: sourceOnly)
        let deadline = Date().addingTimeInterval(60)
        while engine.freezeRecords[ch] == nil, engine.freezeJobs[ch] != nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try #require(rack.isFrozen(ch))
        let fx = try #require(rack._liveEffect(ch, at: 0))
        rack.removeEffect(at: 0, from: ch)
        engine.publishSnapshot()
        if sourceOnly {
            #expect(rack.isFrozen(ch) && engine.freezeRecords[ch] != nil, "Effekte live: Entfernen taut nicht auf")
            #expect(rack._nodeAfterFreeze(ch) === rack._gain(ch), "Freeze-Quelle direkt am Gain")
        } else {
            #expect(!rack.isFrozen(ch) && engine.freezeRecords[ch] == nil, "Hall im Take: Entfernen taut auf")
        }
        #expect(fx.engine == nil, "entfernter Effekt hängt nicht mehr im Graph")
    }
}
