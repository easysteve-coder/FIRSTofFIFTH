import AppKit
import AVFoundation
import Testing
@testable import VintageSequencer

@MainActor
struct PluginControlsTests {
    @Test func categories() {
        let cases: [(String, EffectCategory)] = [
            ("Tape Echo", .delay), ("Space Reverb", .reverb), ("Compressor", .dynamics),
            ("Pro-Q EQ 2", .eq), ("HighPass", .filter), ("Overdrive", .distortion),
            ("Chorus", .modulation), ("Pitch Shifter", .pitch), ("Stereo Imager", .utility),
            ("Frequency", .other), ("Mystery", .other)
        ]
        for (name, category) in cases {
            #expect(EffectCategory.classify(manufacturer: 0, subtype: kAudioUnitSubType_Delay,
                                            tags: [], typeName: "Effect", name: name) == category)
        }
        #expect(EffectCategory.classify(manufacturer: kAudioUnitManufacturer_Apple, subtype: kAudioUnitSubType_MatrixReverb,
                                        tags: ["Delay"], typeName: "", name: "") == .reverb)
        #expect(EffectCategory.classify(manufacturer: 0, subtype: 0, tags: ["Favorites", "Verzerrung"],
                                        typeName: "Filter", name: "Delay") == .distortion)
        #expect(EffectCategory.classify(manufacturer: 0, subtype: 0, tags: [],
                                        typeName: "Dynamics", name: "Delay") == .dynamics)
    }

    @Test func menuKeepsCommandsAndSelection() throws {
        var picked = ""
        let choices = [
            MixerSlotChoice(id: "0", title: "Empty", selected: false) {},
            MixerSlotChoice(id: "1", title: "A", selected: false, effectCategory: .other, manufacturer: "B") {},
            MixerSlotChoice(id: "2", title: "Room", selected: true, effectCategory: .reverb, manufacturer: "X") { picked = "X" },
            MixerSlotChoice(id: "3", title: "Room", selected: false, effectCategory: .reverb, manufacturer: "C") {}
        ]
        let menu = MixerSlotChoice.menu(choices, Str("de"))
        #expect(menu.items.map(\.title) == ["Empty", "Hall", "Sonstige"])
        let makers = try #require(menu.items[1].submenu)
        #expect(makers.items.map(\.title) == ["C", "X"])
        let products = try #require(makers.items[1].submenu)
        #expect(products.items.first?.state == .on)
        products.performActionForItem(at: 0)
        #expect(picked == "X")
    }

    private func parameter(_ id: UInt64, indexed: Bool = false) -> AUParameter {
        AUParameterTree.createParameter(withIdentifier: "p\(id)", name: "P\(id)", address: id,
            min: -2, max: 1, unit: indexed ? .indexed : .generic, unitName: nil,
            flags: [.flag_IsReadable, .flag_IsWritable], valueStrings: indexed ? ["a", "b", "c", "d"] : nil,
            dependentParameters: nil)
    }

    @Test func nestedSectionsAndScale() {
        let a = parameter(1), b = parameter(2, indexed: true)
        let inner = AUParameterTree.createGroup(withIdentifier: "inner", name: "B", children: [b])
        let outer = AUParameterTree.createGroup(withIdentifier: "outer", name: "A", children: [a, inner])
        let tree = AUParameterTree.createTree(withChildren: [outer, parameter(3)])
        let sections = PluginSection.sections(tree)
        #expect(sections.map(\.path) == [["A"], ["A", "B"], []])
        #expect(sections.flatMap(\.parameters).map(\.address) == [1, 2, 3])
        #expect(PluginSection.sections(nil).isEmpty)
        let scale = PluginScale(a)
        #expect(scale.value(0.5) == -0.5)
        #expect(scale.position(-0.5) == 0.5)
        #expect(scale.value(2) == 1)
        #expect(scale.position(.nan) == 0)
        #expect(PluginScale(b).value(0.5) == 0)
    }

    @Test func outOfProcessDelay() async throws {
        let description = AudioComponentDescription(componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_Delay, componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0, componentFlagsMask: 0)
        let unit = try await AVAudioUnit.instantiate(with: description, options: [.loadOutOfProcess])
        let tree = try #require(unit.auAudioUnit.parameterTree)
        let p = try #require(tree.parameter(withAddress: AUParameterAddress(kDelayParam_WetDryMix)))
        let control = PluginControlValue(p)
        control.start()
        defer { control.stop() }
        control.write(23)
        #expect(p.value == 23)
        p.setValue(67, originator: nil)
        try await waitUntil(3) { control.poll(); return control.value == 67 }
        #expect(control.value == 67)
        let reset = try #require(control.defaultValue(unit.audioUnit))
        control.write(reset)
        #expect(Double(p.value) == reset)
        control.stop()
        control.write(17)
        #expect(Double(p.value) == reset)
    }
}
