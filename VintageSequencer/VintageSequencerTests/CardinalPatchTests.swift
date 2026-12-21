import Testing
import Foundation
import AVFoundation
import AudioToolbox
@testable import VintageSequencer

// MARK: - Cardinal-Patches aus dem KI-Rezept (v1.20.161)

@MainActor @Suite(.serialized) struct CardinalPatchTests {
    static let cardinal = PluginRef(description: AudioComponentDescription(componentType: 0x61756d75, componentSubType: 0x44636e53,
                                                                           componentManufacturer: 0x44737472, componentFlags: 0, componentFlagsMask: 0),
                                    name: "Cardinal Synth")

    func context() -> AssistantContext {
        var c = AssistantContext()
        c.installed = [.init(label: "DISTRHO: Cardinal Synth", ref: Self.cardinal),
                       .init(label: "Acme: Synth One", ref: AssistantInstrumentTests.synth)]
        c.freeChannels = 4
        return c
    }

    func recipe(_ cardinal: String, plugin: String = "DISTRHO: Cardinal Synth") -> String {
        #"{"version":1,"tempo":120,"instruments":[{"channel":"Modular","plugin":""# + plugin + #"","cardinal":"# + cardinal
            + #"}],"patterns":[{"tracks":[{"name":"Lead","type":"notes","output":"Modular","steps":4,"hits":"x..."}]}]}"#
    }

    func problems(_ json: String) -> String {
        if case .failure(let p) = RecipeCompiler.compile(Data(json.utf8), context: context(), target: .newProject) { return p.lines.joined(separator: "\n") }
        return ""
    }

    static let voice = #"""
    {"voices":4,"about":"Saw through a filter.",
     "modules":[{"name":"osc","type":"VCO","params":{"Frequency":-12,"Pulse width":0.3}},
                {"name":"filter","type":"VCF","params":{"Cutoff":261.6256,"Resonance":0.4}},
                {"name":"env","type":"ADSR","params":{"Attack":0.01,"Release":1}},
                {"name":"amp","type":"VCA-1"}],
     "cables":[{"from":"midi.V/Oct","to":"osc.V/Oct"},{"from":"osc.Saw","to":"filter.In"},
               {"from":"filter.Lowpass","to":"amp.In"},{"from":"midi.Gate","to":"env.Gate"},
               {"from":"env.Envelope","to":"amp.CV"},{"from":"amp.Out","to":"out.Left"}]}
    """#

    @Test func recipeBuildsAPatchWithNumbersAndConvertedValues() throws {
        guard case .success(let c) = RecipeCompiler.compile(Data(recipe(Self.voice).utf8), context: context(), target: .newProject) else {
            Issue.record("\(problems(recipe(Self.voice)))"); return
        }
        let patch = try #require(c.instruments.first?.sound.cardinal)
        #expect(patch.modules == 4 && patch.cables == 6 && patch.voices == 4 && patch.about == "Saw through a filter.")
        let o = try #require(try JSONSerialization.jsonObject(with: patch.json) as? [String: Any])
        let modules = try #require(o["modules"] as? [[String: Any]])
        func module(_ model: String) -> [String: Any]? { modules.first { $0["model"] as? String == model } }
        #expect((module("HostMIDI")?["data"] as? [String: Any])?["channels"] as? Int == 4)
        #expect(module("HostAudio2")?["id"] as? Int == 1)
        func param(_ model: String, _ id: Int) -> Double? {
            (module(model)?["params"] as? [[String: Any]])?.first { $0["id"] as? Int == id }?["value"] as? Double
        }
        #expect(param("VCO", 2) == -12 && param("VCO", 5) == 0.3)
        #expect(abs((param("VCF", 0) ?? 0) - 0.5) < 1e-6)             // 261,6 Hz = Mitte
        #expect(abs((param("ADSR", 0) ?? 0) - 0.25) < 1e-6)            // 10 ms
        #expect(abs((param("ADSR", 3) ?? 0) - 0.75) < 1e-6)            // 1 s
        // Positionen nebeneinander, ohne Überlappung.
        let xs = modules.compactMap { ($0["pos"] as? [Int])?.first }
        #expect(xs == xs.sorted() && Set(xs).count == xs.count)
        let cables = try #require(o["cables"] as? [[String: Any]])
        let toOut = cables.first { $0["inputModuleId"] as? Int == 1 }
        #expect(toOut?["inputId"] as? Int == 0 && toOut?["outputId"] as? Int == 0)
        let pitch = cables.first { $0["outputModuleId"] as? Int == 2 && $0["outputId"] as? Int == 0 }
        #expect(pitch?["inputId"] as? Int == 0)
        // Vorschau nennt den Patch.
        let preview = AssistantPreview(c, context: context())
        #expect(preview.instruments.first?.cardinal == patch)
        #expect(Str("de").assistantInstrumentLine(preview.instruments[0]).contains("Cardinal-Patch: 4 Module, 6 Kabel"))
    }

    @Test func wrongPatchesAreRefusedWithAHint() {
        #expect(problems(recipe(Self.voice, plugin: "Acme: Synth One")).contains("only with the instrument \"DISTRHO: Cardinal Synth\""))
        let bad = #"""
        {"modules":[{"name":"osc","type":"Moog"},{"name":"f","type":"VCF","params":{"Cutoff":20000,"Q":1}},{"name":"midi","type":"VCO"}],
         "cables":[{"from":"midi.Gate","to":"f.Input"},{"from":"f.Lowpass","to":"out.Right"},{"from":"midi.V/Oct","to":"out.Right"},
                   {"from":"nowhere.X","to":"f.In"}]}
        """#
        let p = problems(recipe(bad))
        #expect(p.contains("\"Moog\" is not one of"))
        #expect(p.contains("20000.0 is outside"))
        #expect(p.contains("\"Q\" is not a param of VCF"))
        #expect(p.contains("\"midi\" is used twice"))
        #expect(p.contains("\"Input\" is not an input of f (VCF): In, Cutoff CV"))
        #expect(p.contains("\"out.Right\" already has a cable"))
        #expect(p.contains("\"nowhere.X\": write \"module.port\""))
        #expect(p.contains("nothing reaches \"out.Left\""))
        let both = recipe(Self.voice).replacingOccurrences(of: #""cardinal":"#, with: #""preset":"Init","cardinal":"#)
        #expect(problems(both).contains("without \"preset\""))
    }

    @Test func guideListsTheModulesOnlyWithCardinalInstalled() throws {
        let with = try ProjectAssistant.request(wish: "x", context: context(), target: .newProject).get()
        #expect(with.contains("## Cardinal patches") && with.contains("- Plateau (stereo plate reverb)"))
        #expect(with.contains("\"Cutoff\" 9…7900 Hz"))
        let without = try ProjectAssistant.request(wish: "x", context: AssistantContext(), target: .newProject).get()
        #expect(!without.contains("## Cardinal patches"))
    }

    /// Echter Cardinal (falls installiert): der Patch kommt an. Rauschen direkt auf den Ausgang klingt ohne
    /// Noten; der Werkspatch (VCO, Hüllkurve, VCA) schweigt ohne Noten.
    @Test func cardinalPlaysTheLoadedPatch() async throws {
        guard AVAudioUnitComponentManager.shared().components(matching: Self.cardinal.componentDescription).first != nil else { return }
        let unit = try await AVAudioUnit.instantiate(with: Self.cardinal.componentDescription, options: [])
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let engine = AVAudioEngine()
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
        engine.attach(unit)
        engine.connect(unit, to: engine.mainMixerNode, format: format)
        try engine.start()
        defer { engine.stop() }
        func level() throws -> Float {
            let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 512)!
            var peak: Float = 0
            for _ in 0..<40 {
                _ = try engine.renderOffline(512, to: buffer)
                let ch = buffer.floatChannelData![0]
                for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(ch[i])) }
            }
            return peak
        }
        #expect(try level() < 0.001)
        let json = #"{"modules":[{"name":"n","type":"Noise"}],"cables":[{"from":"n.White","to":"out.Left"}]}"#
        let r = RecipeCompiler.Reader()
        let patch = try #require(RecipeCompiler.cardinal(try JSONSerialization.jsonObject(with: Data(json.utf8)), path: "c", reader: r))
        #expect(r.problems.isEmpty)
        #expect(PluginLifecycle.applyCardinalPatch(patch.json, to: unit))
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(try level() > 0.01)

        // Eine Stimme aus dem Rezept: schweigt ohne Note, klingt mit Note (Noten-, Hüllkurven- und VCA-Buchsen stimmen).
        let r2 = RecipeCompiler.Reader()
        let voice = try #require(RecipeCompiler.cardinal(try JSONSerialization.jsonObject(with: Data(Self.voice.utf8)), path: "c", reader: r2))
        #expect(r2.problems.isEmpty)
        #expect(PluginLifecycle.applyCardinalPatch(voice.json, to: unit))
        try await Task.sleep(nanoseconds: 300_000_000)
        _ = try level()                                        // Ausklingen des Rauschens
        #expect(try level() < 0.001)
        let midi = try #require(unit.auAudioUnit.scheduleMIDIEventBlock)
        let on: [UInt8] = [0x90, 60, 110]
        on.withUnsafeBufferPointer { midi(AUEventSampleTimeImmediate, 0, 3, $0.baseAddress!) }
        #expect(try level() > 0.01)
    }
}
