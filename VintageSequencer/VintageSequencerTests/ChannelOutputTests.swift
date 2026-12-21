import Atomics
import Testing
import Foundation
import AVFoundation
@testable import VintageSequencer

@MainActor @Suite(.serialized) struct ChannelOutputTests {
    @Test func projectRoundTripAndInvalidDestinations() throws {
        let engine = SequencerEngine(), rack = engine.rack
        defer { rack.replaceAll([]) }
        let source = try #require(rack.addChannel(name: "Keys"))
        let bus = try #require(rack.addBusChannel(name: "Group"))
        let other = try #require(rack.addBusChannel(name: "Other"))
        rack.setChannelOutput(bus, for: source)
        rack.setChannelOutput(other, for: bus)
        #expect(rack.channel(bus)?.out == nil)
        let data = try #require(engine.saveData())
        #expect(engine.loadData(data))
        #expect(rack.channel(source)?.out == bus)
        #expect(engine.loadWarning == nil)
        let json = String(decoding: data, as: UTF8.self)
        for invalid in [source.uuidString, UUID().uuidString, "wrong"] {
            // Nur den Ausgang umschreiben, unabhängig von der Schlüsselreihenfolge.
            let fixed = json.replacingOccurrences(of: "(\\\"out\\\"\\s*:\\s*\\\")" + bus.uuidString,
                                                  with: "$1" + invalid, options: .regularExpression)
            #expect(engine.loadData(Data(fixed.utf8)))
            #expect(rack.channel(source)?.out == nil)
            #expect(engine.loadWarning?.contains("Keys") == true)
        }
    }

    @Test(arguments: [true, false]) func undoRestoresBusAndAllSourcesTogether(loaded: Bool) throws {
        let engine = SequencerEngine(), rack = engine.rack
        let um = DocumentUndoManager()
        um.engine = engine
        um.groupsByEvent = false
        engine.undoManager = um
        defer { rack.replaceAll([]) }
        let a = try #require(rack.addChannel(name: "A"))
        rack._instantiateOverride = { _, done in done(AVAudioUnitSampler()) }
        defer { rack._instantiateOverride = nil }
        let instrument = PluginRef(description: AVAudioUnitSampler().audioComponentDescription, name: "Sampler")
        if loaded { rack.setInstrument(instrument, for: a) }
        let bus = try #require(rack.addBusChannel(name: "B"))
        let b = try #require(rack.addAudioLoopChannel(name: "Loop"))
        rack.setChannelOutput(bus, for: b)
        rack.setSend(0, bus: bus, for: a)
        rack.setSendPre(0, true, for: a)
        if loaded { #expect(rack._sendTargets(a).first?.pre == true && rack._preStage(a).feedsMixer) }
        else { #expect(!rack._isHooked(a)) }
        let sends = rack.channel(a)?.sends
        um.beginUndoGrouping()
        engine.setChannelOutputUndoable(bus, for: a)
        um.endUndoGrouping()
        #expect(rack.channel(a)?.out == bus)
        if loaded { #expect(rack._sendTargets(a).first?.pre == true && rack._preStage(a).feedsMixer) }
        else { #expect(!rack._isHooked(a)) }
        um.beginUndoGrouping()
        engine.removeBusUndoable(bus)
        um.endUndoGrouping()
        #expect(rack.channel(bus) == nil && rack.channel(a)?.out == nil && rack.channel(b)?.out == nil)
        #expect(rack.channel(a)?.sends.isEmpty == true)
        #expect(rack.engineError == nil && rack._outputQueryFaults == 0)
        #expect(rack._dryNode(b) == nil && rack._isHooked(b))
        um.undo()
        #expect(rack.channels.map(\.id) == [a, bus, b])
        #expect(rack.channel(a)?.out == bus && rack.channel(b)?.out == bus)
        #expect(rack.channel(a)?.sends == sends)
        #expect(rack._dryNode(b) != nil && !rack._dryFeedsSum(b))
        um.undo()
        #expect(rack.channel(a)?.out == nil && rack.channel(b)?.out == bus)
        um.redo()
        um.redo()
        #expect(rack.channel(bus) == nil && rack.channel(a)?.out == nil)
        um.undo()
        if !loaded { rack.setInstrument(instrument, for: a) }
        #expect(rack._sendTargets(a).first?.pre == true && rack._preStage(a).feedsMixer)
        #expect(rack._dryNode(a) != nil && !rack._dryFeedsSum(a))
        #expect(rack._outputQueryFaults == 0)
    }

    @Test(arguments: [false, true])
    func replaceAllWithBusOutput(send: Bool) throws {
        for _ in 0..<4 { try exerciseBusRemoval(send: send, deleteBus: false) }
    }

    @Test func deleteBusWithOutputAndSend() throws {
        for _ in 0..<4 { try exerciseBusRemoval(send: true, deleteBus: true) }
    }

    /// Während eines Bounce schläft kein Instrument ein und ein schlafendes wacht auf (v1.20.484, Abbruch „Kennung 8“).
    @Test func bounceKeepsInstrumentsAwake() throws {
        let rack = InstrumentRack()
        rack.setMasterVolume(0)
        rack._instantiateOverride = { _, done in done(AVAudioUnitSampler()) }
        let a = try #require(rack.addChannel(name: "Keys"))
        rack.setInstrument(PluginRef(description: AVAudioUnitSampler().audioComponentDescription, name: "Sampler"), for: a)
        let key = InstrumentRack.sleepDefaultsKey
        let saved = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        rack.neededChannels = { [] }
        var now = Date()
        rack._sleepNow = { now }
        rack.sleepAllowed = true
        now.addTimeInterval(InstrumentRack.sleepSilence + 1)
        rack.updateSleep()
        try #require(rack._isSleeping(a))
        rack.bounceKeepsAwake = true
        #expect(!rack._isSleeping(a))
        now.addTimeInterval(InstrumentRack.sleepSilence + 1)
        rack.updateSleep()
        #expect(!rack._isSleeping(a))
        rack.bounceKeepsAwake = false
        now.addTimeInterval(InstrumentRack.sleepSilence + 1)
        rack.updateSleep()
        #expect(rack._isSleeping(a))
    }

    private func exerciseBusRemoval(send: Bool, deleteBus: Bool) throws {
        let rack = InstrumentRack()
        rack.setMasterVolume(0)
        rack._instantiateOverride = { _, done in done(AVAudioUnitSampler()) }
        let a = try #require(rack.addChannel(name: "Keys"))
        let bus = try #require(rack.addBusChannel(name: "Group"))
        rack.setInstrument(PluginRef(description: AVAudioUnitSampler().audioComponentDescription, name: "Sampler"), for: a)
        let key = InstrumentRack.sleepDefaultsKey
        let saved = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        rack.neededChannels = { [] }
        var now = Date()
        rack._sleepNow = { now }
        rack.sleepAllowed = true
        func sleepInstrument() throws {
            now.addTimeInterval(InstrumentRack.sleepSilence + 1)
            rack.updateSleep()
            try #require(rack._isSleeping(a))
        }
        try sleepInstrument()
        rack.setChannelOutput(bus, for: a)
        let input = try #require(rack._busInput(bus))
        let dry = try #require(rack._dryNode(a))
        let engine = try #require(input.engine)
        func checkRoute(_ withSend: Bool) throws {
            let targets = rack._mixerTargets(a)
            try #require(targets.contains { $0 === dry })
            let main = try #require(engine.outputConnectionPoints(for: dry, outputBus: 0).first)
            #expect(main.node === input)
            #expect(targets.count == (withSend ? 2 : 1))
            if withSend {
                #expect(rack._sendTargets(a).map(\.bus) == [bus])
                let mixer = try #require(rack._liveMixer(a))
                let post = try #require(engine.outputConnectionPoints(for: mixer, outputBus: 0).first { $0.node === input })
                #expect(main.bus != post.bus)
            }
        }
        try checkRoute(false)
        if send {
            for active in [true, false, true] {
                try sleepInstrument()
                rack.setSend(0, bus: active ? bus : nil, for: a)
                try checkRoute(active)
            }
            try sleepInstrument()
            rack.setChannelOutput(nil, for: a)
            #expect(rack._dryFeedsSum(a))
            #expect(rack._sendTargets(a).map(\.bus) == [bus])
            try sleepInstrument()
            rack.setChannelOutput(bus, for: a)
            try checkRoute(true)
        }
        try sleepInstrument()
        if deleteBus {
            rack.removeChannel(bus)
            #expect(input.engine == nil)
            #expect(rack.channel(a)?.out == nil && rack.channel(a)?.sends.isEmpty == true)
            #expect(rack._mixerTargets(a).first === engine.mainMixerNode)
        }
        rack.replaceAll([])
        #expect(input.engine == nil && dry.engine == nil)
        #expect(rack.channels.isEmpty)
        #expect(rack._outputQueryFaults == 0 && rack.engineError == nil)
    }

    @Test func outputFeedsOnlyBusAndExportUsesSameMix() async throws {
        LateLoadTestInstrument.register()
        let engine = SequencerEngine(), rack = engine.rack
        rack.setMasterVolume(0)
        rack._instantiateOverride = { _, done in
            AVAudioUnit.instantiate(with: LateLoadTestInstrument.desc, options: []) { u, _ in done(u) }
        }
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        let a = try #require(rack.addChannel(name: "Keys"))
        let bus = try #require(rack.addBusChannel(name: "Group"))
        rack.setInstrument(PluginRef(description: LateLoadTestInstrument.desc, name: "Late"), for: a)
        try await waitUntil(20) { rack.instrumentStatus[a] == .ready }
        try #require(rack.instrumentStatus[a] == .ready)
        rack.setVolume(a, 0.6)
        rack.setVolume(bus, 0.5)
        rack.setChannelOutput(bus, for: a)
        let meter = try #require(rack.meter(for: bus))
        try #require(rack._mixerTargets(a).count == 1)
        #expect(rack._mixerTargets(a).first === rack._dryNode(a))
        #expect(!rack._dryFeedsSum(a))
        let export = engine.dawProject(title: "Test")
        let doc = try XMLDocument(xmlString: export.build().project)
        func attr(_ name: String, _ path: String) throws -> String {
            try #require(try doc.nodes(forXPath: "//Track[@name='" + name + "']/Channel/" + path).first?.stringValue)
        }
        #expect(try attr("Keys", "@destination") == attr("Group", "@id"))
        #expect(try attr("Group", "@destination") == attr("Master", "@id"))
        let gain = try #require(Float(try attr("Keys", "Volume/@value")))
        let group = try #require(Float(try attr("Group", "Volume/@value")))
        // Pegel abwarten statt fester Fristen (im Volllauf belegen andere Messungen die Rechenzeit).
        // LateLoadTestInstrument verwirft frühe Noten auch nach .ready.
        let route = rack.route(for: a)
        var level: Float = 0
        try await waitUntil(20, step: 100_000_000) {
            level = meter.take().left
            if level == 0 { _ = rack.sendFromMain(route: route, 0x90, 60, 100) }
            return abs(level - 0.5 * gain * group) < 0.005
        }
        _ = rack.sendFromMain(route: route, 0x80, 60, 0)
        #expect(level > 0.01)
        #expect(abs(level - 0.5 * gain * group) < 0.005)
        rack.setSend(0, bus: bus, for: a)
        #expect(rack._sendTargets(a).map(\.bus) == [bus])
        #expect(!rack._dryFeedsSum(a))
        rack.setChannelOutput(nil, for: a)
        #expect(rack._dryFeedsSum(a))
        rack.setChannelOutput(bus, for: a)
        #expect(rack._sendTargets(a).map(\.bus) == [bus])
        #expect(!rack._dryFeedsSum(a))
    }

    @Test func linearAndAuxSwitchBusesAndRecoverFromRejectedConnection() async throws {
        MultiOutTestInstrument.register()
        let unit = try await AVAudioUnit.instantiate(with: MultiOutTestInstrument.desc, options: [])
        let rack = InstrumentRack()
        rack.setMasterVolume(0)
        rack._instantiateOverride = { _, done in done(unit) }
        defer { rack._connectFault = nil; rack._instantiateOverride = nil; rack.replaceAll([]) }
        let parent = try #require(rack.addChannel(name: "Multi"))
        rack.setInstrument(PluginRef(description: MultiOutTestInstrument.desc, name: "Multi"), for: parent)
        let aux = try #require(rack.addAuxChannel(for: parent))
        let linear = try #require(rack.addLinearChannel(name: "Audio"))
        let a = try #require(rack.addBusChannel(name: "A"))
        let b = try #require(rack.addBusChannel(name: "B"))
        for source in [aux, linear] {
            rack.setChannelOutput(a, for: source)
            let node = try #require(rack._dryNode(source))
            let e = try #require(node.engine)
            var reject = true
            rack._connectFault = { n in
                guard n === node, reject else { return nil }
                reject = false
                return "rejected"
            }
            rack.setChannelOutput(b, for: source)
            #expect(!reject && rack.channel(source)?.out == a)
            #expect(e.outputConnectionPoints(for: node, outputBus: 0).first?.node === rack._busInput(a))
            rack._connectFault = nil
            rack.setChannelOutput(b, for: source)
            #expect(e.outputConnectionPoints(for: node, outputBus: 0).first?.node === rack._busInput(b))
        }
        #expect(rack.appliedBusPlan.status[b] == .unsupported)
        let taken = try #require(rack.takeLinearChannel(linear))
        rack.putLinearChannel(taken.data, index: taken.index)
        #expect(rack._dryNode(linear) != nil && !rack._dryFeedsSum(linear))
        #expect(rack._outputQueryFaults == 0)
    }

    @Test func freezeThawAndRebuildKeepTheOutput() throws {
        let rack = InstrumentRack()
        rack.setMasterVolume(0)
        rack._instantiateOverride = { _, done in done(AVAudioUnitSampler()) }
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        let a = try #require(rack.addChannel(name: "Keys"))
        let bus = try #require(rack.addBusChannel(name: "Group"))
        rack.setInstrument(PluginRef(description: AVAudioUnitSampler().audioComponentDescription, name: "Sampler"), for: a)
        rack.setChannelOutput(bus, for: a)
        let samples = [Float](repeating: 0.1, count: 4096)
        let take = FreezeTake(sampleRate: try #require(rack.outputSampleRate), framesPerPulse: 100, prerollFrames: 0,
                              audio: [0: (samples, samples, 4000)])
        try #require(rack.setFreeze(a, take: take) != nil)
        #expect(rack.appliedBusPlan.status[bus] == .unsupported)
        #expect(!rack._dryFeedsSum(a))
        _ = rack.setFreeze(a, take: nil)
        rack._rebuildGraph()
        rack.updateRouteLatencies()
        #expect(rack.appliedBusPlan.status[bus] == .aligned)
        #expect(rack._isHooked(a) && !rack._dryFeedsSum(a))
        #expect(rack._outputQueryFaults == 0)
    }

    @Test func busAdvanceWithoutDryDelay() async throws {
        LatencyTestEffect.register()
        LatencyTestEffect.nextLatency = 0.040
        let fx = try await AVAudioUnit.instantiate(with: LatencyTestEffect.desc, options: [])
        let rack = InstrumentRack()
        rack.setMasterVolume(0)
        rack._instantiateOverride = { ref, done in
            if ref.subType == LatencyTestEffect.desc.componentSubType { done(fx) } else { done(AVAudioUnitSampler()) }
        }
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        let a = try #require(rack.addChannel(name: "A"))
        rack.setInstrument(PluginRef(description: AVAudioUnitSampler().audioComponentDescription, name: "Sampler"), for: a)
        let bus = try #require(rack.addBusChannel(name: "Bus"))
        rack.addEffect(PluginRef(description: LatencyTestEffect.desc, name: "Delay"), to: bus)
        rack.setChannelOutput(bus, for: a)
        #expect(abs((rack.routeLatency[a] ?? 0) - 0.040) < 0.0001)
        #expect(rack._liveDryDelay(a)?.delayFrames.load(ordering: .relaxed) == 0)
        rack.transportStarted()
        rack.setChannelOutput(nil, for: a)
        #expect(rack.channel(a)?.out == bus)
        rack.transportStopped()
        rack.removeChannel(bus)
        #expect(rack.channel(a)?.out == nil)
        #expect((rack.routeLatency[a] ?? 1) == 0)
    }
}
