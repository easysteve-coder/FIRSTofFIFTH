import Testing
import Foundation
import AVFoundation
@testable import VintageSequencer

// v1.20.155 — Absturz iMac 21:35 (Projektladen): ein Kanal hängt erst an der Summe, wenn Instrument
// und alle Effekte geladen sind. Vorher rechnet durch seine Kette nichts, das Einhängen der Effekte
// trennt kein rechnendes Plug-in.

@MainActor @Suite(.serialized) struct LoadHookHoldTests {

    @Test func channelJoinsTheSumOnlyWhenItsChainIsLoaded() async throws {
        MultiOutTestInstrument.register()
        let rack = InstrumentRack()
        rack.setMasterVolume(0)
        let inst = try await AVAudioUnit.instantiate(with: MultiOutTestInstrument.desc, options: [])
        let delay = AVAudioUnitDelay()
        var pendingEffect: ((AVAudioUnit?) -> Void)?
        rack._instantiateOverride = { ref, done in
            if ref.componentKey == PluginRef(description: MultiOutTestInstrument.desc, name: "").componentKey { done(inst) }
            else { pendingEffect = done }
        }
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        var data = InstrumentChannelData(name: "A")
        data.source = .instrument(PluginRef(description: MultiOutTestInstrument.desc, name: "Multi"))
        data.effects = [PluginRef(description: delay.audioComponentDescription, name: "Delay")]
        rack.replaceAll([data])
        let id = try #require(rack.channels.first?.id)
        #expect(rack.instrumentStatus[id] == .ready)
        #expect(!rack._isHooked(id), "Effekt lädt noch: Kanal nicht an der Summe")
        let finish = try #require(pendingEffect)
        finish(delay)
        #expect(rack.effectStatus[id] == [.ready])
        #expect(rack._isHooked(id), "Kette vollständig: jetzt an der Summe")
    }

    @Test func missingEffectAlsoReleasesTheChannel() async throws {
        MultiOutTestInstrument.register()
        let rack = InstrumentRack()
        rack.setMasterVolume(0)
        let inst = try await AVAudioUnit.instantiate(with: MultiOutTestInstrument.desc, options: [])
        rack._instantiateOverride = { ref, done in
            done(ref.name == "Multi" ? inst : nil)                          // Effekt fehlt
        }
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        var data = InstrumentChannelData(name: "A")
        data.source = .instrument(PluginRef(description: MultiOutTestInstrument.desc, name: "Multi"))
        data.effects = [PluginRef(description: AVAudioUnitDelay().audioComponentDescription, name: "Delay")]
        rack.replaceAll([data])
        let id = try #require(rack.channels.first?.id)
        #expect(rack.effectStatus[id] == [.missing])
        #expect(rack._isHooked(id))
    }
}
