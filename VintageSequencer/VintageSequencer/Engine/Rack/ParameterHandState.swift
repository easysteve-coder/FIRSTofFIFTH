import AVFoundation

/// Nur Main. Jede AU-Installation hat ihren eigenen Handklang. Bei Aus und
/// Löschen bleibt er bis zur Bestätigung der Rückgabe durch Render erhalten.
final class ParameterHandState {
    static func supports(_ d: AudioComponentDescription, _ address: UInt64) -> Bool {
        guard d.componentManufacturer == kAudioUnitManufacturer_Apple else { return false }
        switch (d.componentType, d.componentSubType) {
        case (kAudioUnitType_MusicDevice, kAudioUnitSubType_Sampler): return (900...903).contains(address)
        case (kAudioUnitType_Effect, kAudioUnitSubType_LowPassFilter): return address <= 1
        case (kAudioUnitType_Effect, kAudioUnitSubType_Delay): return address <= 3
        case (kAudioUnitType_Effect, kAudioUnitSubType_NBandEQ): return (1000...1015).contains(address)
        default: return false
        }
    }

    private final class Sound {
        let data: Data
        var hands: [UInt64: Float] = [:]
        var releases: [UInt64: (ParamAutomationInput, UInt32)] = [:]
        init(_ data: Data) { self.data = data }
    }
    private let sounds = NSMapTable<AVAudioUnit, Sound>.weakToStrongObjects()

    private func current(_ unit: AVAudioUnit) -> Sound? {
        guard let sound = sounds.object(forKey: unit) else { return nil }
        for (address, release) in sound.releases where release.0.returned(through: release.1) {
            sound.releases[address] = nil
            sound.hands[address] = nil
        }
        if sound.hands.isEmpty { sounds.removeObject(forKey: unit); return nil }
        return sound
    }

    func acquire(_ unit: AVAudioUnit, address: UInt64) -> Float? {
        guard Self.supports(unit.audioComponentDescription, address),
              let p = unit.auAudioUnit.parameterTree?.parameter(withAddress: address),
              p.flags.contains(.flag_IsWritable), p.flags.contains(.flag_IsReadable) else { return nil }
        let sound: Sound
        if let prior = current(unit) { sound = prior }
        else {
            guard let data = PluginLifecycle.stateData(of: unit) else { return nil }
            sound = Sound(data)
        }
        let hand = sound.hands[address] ?? p.value
        guard hand.isFinite, hand >= p.minValue, hand <= p.maxValue else { return nil }
        sound.hands[address] = hand
        sound.releases[address] = nil
        sounds.setObject(sound, forKey: unit)
        return hand
    }

    func release(_ unit: AVAudioUnit, address: UInt64, input: ParamAutomationInput, generation: UInt32) {
        sounds.object(forKey: unit)?.releases[address] = (input, generation)
    }

    func hand(_ unit: AVAudioUnit, address: UInt64) -> Float? { current(unit)?.hands[address] }
    func owns(_ unit: AVAudioUnit) -> Bool { current(unit) != nil }

    func capture(_ unit: AVAudioUnit) -> Data? {
        current(unit)?.data ?? PluginLifecycle.stateData(of: unit)
    }
}
