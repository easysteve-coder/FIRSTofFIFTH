import AudioToolbox
import Testing
@testable import VintageSequencer

/// v1.20.475: Plug-ins ohne Gattungswort im Namen (Stephans iMac) landen in der richtigen Gruppe; eigene Zuordnung gewinnt.
struct EffectCategoryTests {
    private func cat(_ name: String, type: String = "Effect") -> EffectCategory {
        EffectCategory.classify(manufacturer: 0x55414420, subtype: 0x61626364, tags: [], typeName: type, name: name)
    }

    @Test func knownNamesFromStephansPlugins() {
        for n in ["UA 1176", "Teletronix LA-2A Tube", "Fairchild 670", "fxChap FET", "fxChap Opto", "fxChap Vari-Mu"] {
            #expect(cat(n) == .dynamics, "\(n)")
        }
        for n in ["Pure Plate", "fxChap Epic Hall", "fxChap Spring", "fxChap Shimmer", "fxChap Parallel Space",
                  "fxChap Reverse Reverb", "Temperance Lite"] {
            #expect(cat(n) == .reverb, "\(n)")
        }
        for n in ["Galaxy Tape Echo", "EchoBoy Jr", "fxChap Prism Echo"] { #expect(cat(n) == .delay, "\(n)") }
        for n in ["Pultec EQP-1A", "Pultec MEQ-5", "Century Channel Strip"] { #expect(cat(n) == .eq, "\(n)") }
        #expect(cat("Oxide Tape") == .distortion)
        #expect(cat("LazyWheel Rotary") == .modulation)
        #expect(cat("AUDynamicsProcessor") == .dynamics)
    }

    @Test func ownCategoryWins() {
        let key = "test-\(UUID().uuidString)"
        defer { EffectCategory.setOverride(nil, for: key) }
        EffectCategory.setOverride(.modulation, for: key)
        #expect(EffectCategory.classify(manufacturer: 0, subtype: 0, tags: [], typeName: "", name: "Pure Plate", key: key) == .modulation)
        EffectCategory.setOverride(nil, for: key)
        #expect(EffectCategory.classify(manufacturer: 0, subtype: 0, tags: [], typeName: "", name: "Pure Plate", key: key) == .reverb)
    }
}
