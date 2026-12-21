import Foundation
import AudioToolbox
import AVFoundation
import Testing
@testable import VintageSequencer

@MainActor @Suite(.serialized) struct ChannelStripSettingTests {
    private func engine() -> SequencerEngine {
        let engine = SequencerEngine()
        engine.documentUndo.groupsByEvent = false
        engine.undoManager = engine.documentUndo
        engine.rack._instantiateOverride = { ref, done in
            if AppleSampler.isSampler(ref) { done(AVAudioUnitSampler()) }
            else if ref.subType == kAudioUnitSubType_Delay { done(AVAudioUnitDelay()) }
            else { done(nil) }
        }
        return engine
    }

    private var delay: PluginRef {
        PluginRef(description: AVAudioUnitDelay().audioComponentDescription, name: "AUDelay")
    }

    @Test func stripRoundTrip() throws {
        let e = engine(), rack = e.rack
        defer { rack.replaceAll([]) }
        let source = try #require(rack.addChannel(name: "Keys"))
        let bus = try #require(rack.addBusChannel(name: "Hall"))
        let sampler = PluginRef(description: AVAudioUnitSampler().audioComponentDescription, name: "Sampler")
        rack.setInstrument(sampler, for: source)
        let au = try #require(rack._liveInstrument(source) as? AVAudioUnitSampler)
        au.masterGain = -9
        rack.addEffect(delay, to: source)
        let fx = try #require(rack._liveEffect(source, at: 0) as? AVAudioUnitDelay)
        fx.feedback = 27
        var missing = delay
        missing.subType = 12345
        missing.name = "Absent"
        rack.addEffect(missing, to: source)
        var eq = ChannelEQ()
        eq.bands[2].gain = 4
        rack.setEQ(eq, for: source)
        rack.setSends([ChannelSend(bus: bus, level: 0.4, pre: true)], for: source)
        rack.setChannelOutput(bus, for: source)
        let data = try JSONEncoder().encode(ChannelStripSetting(rack: rack, id: source))
        #expect(!String(decoding: data, as: UTF8.self).contains(bus.uuidString))
        let setting = try ChannelStripSetting.read(data)
        rack.replaceAll([])
        let other = try #require(rack.addBusChannel(name: "Hall"))
        let id = try #require(rack.addChannel(name: "Bass"))
        rack.setPan(id, -0.5)
        rack.setMuted(id, true)
        rack.addEffect(delay, to: id)
        let original = try #require(rack.channel(id)?.effects.first?.instance)
        e.documentUndo.beginUndoGrouping()
        let warnings = try e.loadStrip(setting, into: id)
        e.documentUndo.endUndoGrouping()
        #expect(warnings.isEmpty)
        let c = try #require(rack.channel(id))
        #expect(c.out == other)
        #expect(c.sends == [ChannelSend(bus: other, level: 0.4, pre: true)])
        #expect(c.eq == eq)
        #expect(c.name == "Bass" && c.pan == -0.5 && c.isMuted)
        #expect(c.effects.map(\.name) == ["AUDelay", "Absent"])
        #expect(rack.effectStatus[id]?.last == .missing)
        let loaded = try #require(rack._liveEffect(id, at: 0) as? AVAudioUnitDelay)
        #expect(abs(loaded.feedback - 27) < 0.1)
        let restored = try #require(rack._liveInstrument(id) as? AVAudioUnitSampler)
        #expect(abs(restored.masterGain + 9) < 0.1)
        e.documentUndo.undo()
        #expect(rack.channel(id)?.instrument == nil)
        #expect(rack.channel(id)?.effects.first?.instance == original)
        #expect(rack.channel(id)?.out == nil)
        #expect(rack.channel(id)?.sends.isEmpty == true)
        #expect(rack.channel(id)?.eq == ChannelEQ())
        e.documentUndo.redo()
        #expect(rack.channel(id)?.effects.first?.instance == c.effects.first?.instance)
    }

    @Test func delayPresetAndUndo() throws {
        let e = engine(), rack = e.rack
        defer { rack.replaceAll([]) }
        let id = try #require(rack.addChannel(name: "Delay"))
        rack.addEffect(delay, to: id)
        let channel = try #require(rack.channel(id))
        let slot = try #require(PresetSlot(channel, effect: 0))
        let fx = try #require(rack._liveEffect(id, at: 0) as? AVAudioUnitDelay)
        fx.feedback = 37
        let state = try slot.state(rack)
        let xml = try AUPreset.export(state, ref: delay, name: "Echo")
        let dict = try AUPreset.dictionary(xml, for: delay)
        let exported = try #require(LogicExport.aupreset(state))
        let reference = try AUPreset.dictionary(exported, for: delay)
        #expect(dict["name"] as? String == "Echo")
        #expect(dict["version"] != nil)
        #expect(dict["data"] as? Data != nil)
        #expect(dict["data"] as? Data == reference["data"] as? Data)
        fx.feedback = 7
        for key in ["type", "subtype", "manufacturer"] {
            var bad = dict
            bad[key] = 123
            let bytes = try PropertyListSerialization.data(fromPropertyList: bad, format: .binary, options: 0)
            #expect(throws: SettingError.self) { try e.loadPreset(bytes, slot: slot) }
        }
        #expect(abs(fx.feedback - 7) < 0.1)
        e.documentUndo.beginUndoGrouping()
        try e.loadPreset(xml, slot: slot)
        e.documentUndo.endUndoGrouping()
        #expect(abs(fx.feedback - 37) < 0.1)
        e.documentUndo.undo()
        #expect(abs(fx.feedback - 7) < 0.1)
        e.documentUndo.redo()
        #expect(abs(fx.feedback - 37) < 0.1)
    }

    // Ohne Override: reguläre Aufträge einschließlich der Prozesseinstellung des Rechners.
    @Test func realDelayLoadJobs() async throws {
        let engine = SequencerEngine(), rack = engine.rack
        defer { rack.replaceAll([]) }
        let source = try #require(rack.addChannel(name: "Source"))
        let target = try #require(rack.addChannel(name: "Target"))
        rack.addEffect(delay, to: source)
        try await waitUntil(90) { rack.effectStatus[source]?.first != .loading }
        let address = AUParameterAddress(kDelayParam_Feedback)
        let a = try #require(rack._liveEffect(source, at: 0)?.auAudioUnit.parameterTree?.parameter(withAddress: address))
        a.value = 41
        let setting = try ChannelStripSetting(rack: rack, id: source)
        _ = try engine.loadStrip(ChannelStripSetting.read(JSONEncoder().encode(setting)), into: target)
        try await waitUntil(90) { rack.effectStatus[target]?.first != .loading }
        let b = try #require(rack._liveEffect(target, at: 0)?.auAudioUnit.parameterTree?.parameter(withAddress: address))
        #expect(abs(b.value - 41) < 0.1)
    }

    @Test func undoDuringHelperLoad() throws {
        let e = engine(), rack = e.rack
        defer { rack.replaceAll([]) }
        let id = try #require(rack.addChannel(name: "Delay"))
        rack.addEffect(delay, to: id)
        let channel = try #require(rack.channel(id))
        let slot = try #require(PresetSlot(channel, effect: 0))
        let fx = try #require(rack._liveEffect(id, at: 0) as? AVAudioUnitDelay)
        fx.feedback = 17
        let preset = try AUPreset.export(slot.state(rack), ref: delay, name: "Echo")
        fx.feedback = 52
        e.documentUndo.beginUndoGrouping()
        try e.loadPreset(preset, slot: slot)
        e.documentUndo.endUndoGrouping()
        let empty = try #require(rack.addChannel(name: "Empty"))
        let strip = try ChannelStripSetting(rack: rack, id: empty)
        e.documentUndo.beginUndoGrouping()
        _ = try e.loadStrip(strip, into: id)
        e.documentUndo.endUndoGrouping()
        var finish: ((AVAudioUnit?) -> Void)?
        rack._instantiateOverride = { _, done in finish = done }
        e.documentUndo.undo()
        #expect(rack.effectStatus[id]?.first == .loading)
        e.documentUndo.undo()
        let loaded = AVAudioUnitDelay()
        finish?(loaded)
        #expect(rack.effectStatus[id]?.first == .ready)
        #expect(abs(loaded.feedback - 52) < 0.1)
    }

    @Test func strictFormatAndPartialLoad() throws {
        let e = engine(), rack = e.rack
        defer { rack.replaceAll([]) }
        let source = try #require(rack.addChannel(name: "Keys"))
        let bus = try #require(rack.addBusChannel(name: "FX"))
        rack.setSend(0, bus: bus, for: source)
        rack.addEffect(delay, to: source)
        let data = try JSONEncoder().encode(ChannelStripSetting(rack: rack, id: source))
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["future"] = true
        let setting = try ChannelStripSetting.read(JSONSerialization.data(withJSONObject: json))
        rack.replaceAll([])
        let id = try #require(rack.addAudioLoopChannel(name: "Loop"))
        let target = try #require(rack.channel(id))
        let (next, warnings) = try setting.resolved(for: target, rack: rack)
        #expect(warnings == ["FX"])
        #expect(next.source == target.source && next.effects.count == 1 && next.sends.isEmpty)
        for (key, value) in [("version", 2 as Any), ("eq", false as Any), ("renderRate", 12 as Any)] {
            var broken = json
            broken[key] = value
            let bytes = try JSONSerialization.data(withJSONObject: broken)
            #expect(throws: (any Error).self) { try ChannelStripSetting.read(bytes) }
        }
    }
}
