import AVFoundation
import Testing
@testable import VintageSequencer

@MainActor @Suite(.serialized) struct ParameterHandTests {
    @Test func separateKeyAndLegacyRead() throws {
        var channel = InstrumentChannelData(name: "A")
        let ref = ParameterRef(address: 900, name: "Gain", component: "1-2-3")
        var lane = AutomationLane(target: .parameter(ref), points: [.init(pulse: 0, value: 0.75)])
        lane.hand = 0.125
        channel.automation = [lane]
        let data = try JSONEncoder().encode(channel)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"parameterAutomation\""))
        #expect(!text.contains("\"automation\""))
        #expect(try JSONDecoder().decode(InstrumentChannelData.self, from: data).automation == [lane])
        let old = Data(text.replacingOccurrences(of: "parameterAutomation", with: "automation").utf8)
        #expect(try JSONDecoder().decode(InstrumentChannelData.self, from: old).automation == [lane])
        let bad = Data(text.replacingOccurrences(of: "parameterAutomation", with: "ccAutomation").utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(InstrumentChannelData.self, from: bad) }
    }

    @Test func readAndImmediateDeleteNeverSaveTheModulatedSound() throws {
        let units: [AVAudioUnit] = [AVAudioUnitSampler(), AVAudioUnitDelay(), AVAudioUnitEQ(numberOfBands: 4),
            AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(componentType: kAudioUnitType_Effect,
                componentSubType: kAudioUnitSubType_LowPassFilter, componentManufacturer: kAudioUnitManufacturer_Apple,
                componentFlags: 0, componentFlagsMask: 0))]
        for unit in units {
            let tree = try #require(unit.auAudioUnit.parameterTree)
            let targets = ParameterCatalog.writableParameters(of: unit).filter { $0.readable && $0.independent }
            #expect(!targets.isEmpty)
            for info in targets {
                let p = try #require(tree.parameter(withAddress: info.address))
                let state = ParameterHandState()
                let before = p.value
                let other = tree.allParameters.filter { $0.address != info.address }
                let baseline = other.map(\.value)
                #expect(state.acquire(unit, address: p.address) == before)
                p.value = before == p.minValue ? p.maxValue : p.minValue
                let during = p.value
                #expect(during != before)
                #expect(other.map(\.value) == baseline)
                let saved = try #require(state.capture(unit))
                #expect(p.value == during)
                let input = ParamAutomationInput()
                let g = input.makeGeneration()
                #expect(input.bind(slot: 0, gen: g, epoch: 1, address: nil, hand: nil, at: 1, applyNow: false))
                state.release(unit, address: p.address, input: input, generation: g)
                #expect(state.capture(unit) == saved)
                let copy = try AUAudioUnit(componentDescription: unit.audioComponentDescription)
                copy.fullState = try #require(PropertyListSerialization.propertyList(from: saved, format: nil) as? [String: Any])
                let loaded = try #require(copy.parameterTree?.parameter(withAddress: p.address))
                #expect(abs(loaded.value - before) < 0.001)
                p.value = before
                for block in 1...2 {
                    input.render(epoch: 1, current: { 1 }, advance: 0, hostStart: UInt64(block * 100), hostValid: true,
                                 frames: 100, ticksPerFrame: 1) { _, _, _, _ in }
                    #expect(state.owns(unit) == (block == 1))
                }
            }
        }
    }
}

extension ParameterHandTests {
    @Test func mutedLegacyCCBlocksOnlyTheResolvedInsert() throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        rack.setMasterVolume(0)
        rack._instantiateOverride = { ref, done in
            if ref.type == kAudioUnitType_MusicDevice { done(AVAudioUnitSampler()) }
            else { done(AVAudioUnitDelay()) }
        }
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        let id = try #require(rack.addChannel(name: "A"))
        rack.setInstrument(PluginRef(description: AVAudioUnitSampler().audioComponentDescription, name: "Sampler"), for: id)
        let fx = PluginRef(description: AVAudioUnitDelay().audioComponentDescription, name: "Delay")
        rack.addEffect(fx, to: id)
        rack.addEffect(fx, to: id)
        let source = try #require(rack.parameterSources(for: id).first { $0.effectIndex == 1 })
        let info = try #require(rack.parameters(for: id, source: source).first { $0.address == 0 })
        let ref = InstrumentRack.parameterRef(info, of: source)
        let lane = AutomationLane(target: .parameter(ref), points: [.init(pulse: 0, value: 0.1)])
        rack.setAutomation(lane, target: lane.target, for: id)
        #expect(engine.parameterAutomationBlocksFreeze(id, sourceOnly: false))
        #expect(!engine.parameterAutomationBlocksFreeze(id, sourceOnly: true))
        let cc = try #require(engine.addTrack(kind: .cc).last?.track)
        cc.instrumentID = id
        cc.isMuted = true
        var legacy = ref
        legacy.effectInstance = nil
        cc.lane.ccParameter = legacy
        #expect(rack.paramAutomationSnapshots(blocked: engine.ccParameterTargets()).isEmpty)
        #expect(rack.paramAutomationStates[id]?[lane.target.key] == .conflict)
        rack.moveEffect(from: 1, to: 0, in: id)
        #expect(rack.paramAutomationSnapshots(blocked: engine.ccParameterTargets()).count == 1)
        #expect(engine.selfWrittenParameters(in: id).contains { $0.0 == "fx0" && $0.1 == 0 })
        rack.removeEffect(at: 0, from: id)
        #expect(rack.paramAutomationSnapshots(blocked: engine.ccParameterTargets()).isEmpty)
        #expect(rack.paramAutomationStates[id]?[lane.target.key] == .unresolved)
    }
}
