import Foundation
import CoreFoundation
import AudioToolbox
import AVFoundation

enum SettingError: Error { case invalid, component, unavailable, output, running }

enum AUPreset {
    static func dictionary(_ data: Data, for ref: PluginRef, requireIdentity: Bool = true) throws -> [String: Any] {
        guard let dict = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              !dict.isEmpty else { throw SettingError.invalid }
        for (key, value) in [("type", ref.type), ("subtype", ref.subType), ("manufacturer", ref.manufacturer)] {
            if !requireIdentity && dict[key] == nil { continue }
            guard let number = dict[key] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number == NSNumber(value: value) else { throw SettingError.component }
        }
        return dict
    }

    static func export(_ state: Data, ref: PluginRef, name: String) throws -> Data {
        var dict = try dictionary(state, for: ref, requireIdentity: false)
        dict["type"] = ref.type
        dict["subtype"] = ref.subType
        dict["manufacturer"] = ref.manufacturer
        dict["name"] = name
        if dict["version"] == nil { dict["version"] = 0 }
        return try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
    }
}

// Keine Projekt- oder Instanz-IDs im Dateiformat. Eigener Decoder-Vertrag statt
// der fehlertoleranten Migration älterer Projektdateien in PluginRef.
struct ChannelStripSetting: Codable {
    struct Component: Codable {
        let type, subType, manufacturer: UInt32
        let name: String
        let state: Data?
        let bypassed: Bool
        let drumMap: DrumMap?

        init(_ ref: PluginRef) {
            type = ref.type
            subType = ref.subType
            manufacturer = ref.manufacturer
            name = ref.name
            state = ref.state
            bypassed = ref.bypassed
            drumMap = ref.drumMap
        }

        func plugin(instrument: Bool) throws -> PluginRef {
            let allowed = instrument ? [kAudioUnitType_MusicDevice] : [kAudioUnitType_Effect, kAudioUnitType_MusicEffect]
            guard allowed.contains(type),
                  subType != 0, manufacturer != 0, !name.isEmpty else { throw SettingError.invalid }
            let description = AudioComponentDescription(componentType: type, componentSubType: subType,
                componentManufacturer: manufacturer, componentFlags: 0, componentFlagsMask: 0)
            var ref = PluginRef(description: description, name: name, state: state)
            guard drumMap == nil || AppleSampler.isSampler(ref) else { throw SettingError.invalid }
            ref.drumMap = drumMap
            ref.bypassed = bypassed
            if !instrument { ref.instance = UUID() }
            if let state { _ = try AUPreset.dictionary(state, for: ref, requireIdentity: false) }
            return ref
        }
    }

    struct Send: Codable {
        let bus: String
        let level: Float
        let pre: Bool
    }

    let version: Int
    let instrumentChannel: Bool
    let instrument: Component?
    let effects: [Component]
    let eq: ChannelEQ
    let renderRate: Double?
    let sends: [Send]
    let output: String?

    init(rack: InstrumentRack, id: UUID) throws {
        rack.captureStates(only: id)
        guard let c = rack.channel(id) else { throw SettingError.unavailable }
        func busName(_ bus: UUID) throws -> String {
            guard let b = rack.channel(bus), b.source.isBus else { throw SettingError.invalid }
            return b.name
        }
        version = 1
        instrumentChannel = c.source.isInstrument
        instrument = c.instrument.map(Component.init)
        effects = c.effects.map(Component.init)
        eq = c.eq
        renderRate = c.renderRate
        sends = try c.sends.map { Send(bus: try busName($0.bus), level: $0.level, pre: $0.pre) }
        output = try c.out.map(busName)
        try validate()
    }

    static func read(_ data: Data) throws -> Self {
        let setting = try JSONDecoder().decode(Self.self, from: data)
        try setting.validate()
        return setting
    }

    private func validate() throws {
        var checked = eq
        checked.clamp()
        guard version == 1, checked == eq,
              instrumentChannel || (instrument == nil && renderRate == nil),
              renderRate.map(InstrumentChannelData.renderRates.contains) ?? true,
              effects.count <= InstrumentRack.maxEffectsPerChannel,
              sends.count <= InstrumentRack.maxSendsPerChannel,
              Set(sends.map(\.bus)).count == sends.count, output?.isEmpty != true,
              sends.allSatisfy({ !$0.bus.isEmpty && (0...InstrumentRack.maxSendLevel).contains($0.level) })
        else { throw SettingError.invalid }
        _ = try instrument?.plugin(instrument: true)
        for fx in effects { _ = try fx.plugin(instrument: false) }
    }

    func resolved(for c: InstrumentChannelData, rack: InstrumentRack) throws -> (InstrumentChannelData, [String]) {
        var next = c
        var warnings: [String] = []
        let buses = rack.channels.filter { $0.source.isBus }
        func resolve(_ name: String) -> UUID? {
            let matching = buses.filter { $0.name == name }
            guard matching.count == 1 else {
                if !warnings.contains(name) { warnings.append(name) }
                return nil
            }
            return matching.first?.id
        }
        if instrumentChannel && c.source.isInstrument {
            next.instrument = try instrument?.plugin(instrument: true)
            next.renderRate = renderRate
        }
        next.effects = try effects.map { try $0.plugin(instrument: false) }
        next.eq = eq
        if !c.source.isBus {
            next.sends = sends.compactMap { send in
                resolve(send.bus).map { ChannelSend(bus: $0, level: send.level, pre: send.pre) }
            }
            if !instrumentChannel || c.source.isInstrument {
                if let output { next.out = resolve(output) ?? c.out } else { next.out = nil }
            }
        }
        return (next, warnings)
    }
}

// Ein Effekt folgt beim Umordnen seiner Projektinstanz. Keine AU im Undo-Verlauf festhalten.
struct PresetSlot {
    let channel: UUID
    private(set) var ref: PluginRef
    let effect: Bool

    init?(_ c: InstrumentChannelData, effect index: Int?) {
        channel = c.id
        effect = index != nil
        if let index {
            guard c.effects.indices.contains(index), c.effects[index].instance != nil else { return nil }
            ref = c.effects[index]
        } else {
            guard let instrument = c.instrument else { return nil }
            ref = instrument
        }
        ref.state = nil
    }

    func target(_ rack: InstrumentRack) -> (index: Int?, unit: AVAudioUnit?)? {
        guard let c = rack.channel(channel) else { return nil }
        if effect {
            guard let i = c.effects.firstIndex(where: { $0.instance == ref.instance }),
                  c.effects[i].isSameComponent(as: ref) else { return nil }
            let slots = rack.catalogEffects(channel)
            return (i, slots.indices.contains(i) && slots[i].ready ? slots[i].unit : nil)
        }
        guard c.instrument?.isSameComponent(as: ref) == true else { return nil }
        let slot = rack.catalogInstrument(channel)
        return (nil, slot.ready ? slot.unit : nil)
    }

    func state(_ rack: InstrumentRack) throws -> Data {
        guard let unit = target(rack)?.unit, let state = rack.storedState(of: unit)
        else { throw SettingError.unavailable }
        return state
    }

    func restore(_ data: Data, rack: InstrumentRack) {
        guard let t = target(rack) else { return }
        if let unit = t.unit { PluginLifecycle.restoreState(data, into: unit) }
        rack.storePreset(data, channel: channel, effect: t.index)
    }
}

extension SequencerEngine {
    func loadStrip(_ setting: ChannelStripSetting, into id: UUID) throws -> [String] {
        rack.captureStates(only: id)
        guard let old = rack.channel(id), !rack.isFrozen(id), rack.freezeProgress[id] == nil
        else { throw SettingError.unavailable }
        let (next, missing) = try setting.resolved(for: old, rack: rack)
        let instrument = setting.instrumentChannel && old.source.isInstrument
        let routing = old.out != next.out
        var applied = false
        let apply: () -> Void = { applied = self.rack.applyStrip(next, instrument: instrument) }
        if routing {
            guard withQuiescentTransport(rearmExternal: true, apply) else { throw SettingError.running }
        } else { apply() }
        guard applied else { throw SettingError.output }
        if let um = undoManager {
            registerReversibleUndo(um: um, target: self, actionName: strings.stripLoad,
                tag: routing ? .quiet : nil,
                forward: { _ = $0.rack.applyStrip(next, instrument: instrument) },
                backward: { _ = $0.rack.applyStrip(old, instrument: instrument) })
        }
        return missing
    }

    func loadPreset(_ data: Data, slot: PresetSlot) throws {
        _ = try AUPreset.dictionary(data, for: slot.ref)
        try changePreset(slot) { PluginLifecycle.restoreState(data, into: $0) }
    }

    func changePreset(_ slot: PresetSlot, change: (AVAudioUnit) -> Void) throws {
        guard !rack.isFrozen(slot.channel), rack.freezeProgress[slot.channel] == nil,
              let t = slot.target(rack), let unit = t.unit else { throw SettingError.unavailable }
        let before = try slot.state(rack)
        change(unit)
        guard let after = PluginLifecycle.stateData(of: unit) else {
            PluginLifecycle.restoreState(before, into: unit)
            throw SettingError.unavailable
        }
        rack.storePreset(after, channel: slot.channel, effect: t.index)
        if let um = undoManager {
            registerReversibleUndo(um: um, target: self, actionName: strings.auPresetLoad,
                forward: { slot.restore(after, rack: $0.rack) },
                backward: { slot.restore(before, rack: $0.rack) })
        }
    }
}
