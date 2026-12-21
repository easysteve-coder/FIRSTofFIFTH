import AudioToolbox
import Foundation

enum EffectCategory: String, CaseIterable {
    case delay, reverb, dynamics, eq, filter, distortion, modulation, pitch, utility, other

    // MARK: Eigene Zuordnung (v1.20.475, Stephan: Hall und Kompressoren falsch einsortiert)

    static let overridesKey = "effectCategoryOverrides"
    static let changed = Notification.Name("FoFEffectCategoriesChanged")

    /// Vom Nutzer gesetzte Kategorie eines Plug-ins (Schlüssel = `ComponentInfo.id`).
    static func override(for key: String) -> Self? {
        (UserDefaults.standard.dictionary(forKey: overridesKey)?[key] as? String).flatMap(Self.init(rawValue:))
    }

    /// Setzt (oder entfernt mit nil) die eigene Kategorie und meldet die Änderung.
    static func setOverride(_ category: Self?, for key: String) {
        var d = UserDefaults.standard.dictionary(forKey: overridesKey) ?? [:]
        d[key] = category?.rawValue
        UserDefaults.standard.set(d, forKey: overridesKey)
        NotificationCenter.default.post(name: changed, object: nil)
    }

    static func classify(manufacturer: OSType, subtype: OSType, tags: [String],
                         typeName: String, name: String, key: String? = nil) -> Self {
        if let key, let own = override(for: key) { return own }
        if manufacturer == kAudioUnitManufacturer_Apple {
            switch subtype {
            case kAudioUnitSubType_Delay, kAudioUnitSubType_SampleDelay: return .delay
            case kAudioUnitSubType_MatrixReverb, kAudioUnitSubType_Reverb2: return .reverb
            case kAudioUnitSubType_PeakLimiter, kAudioUnitSubType_DynamicsProcessor,
                 kAudioUnitSubType_MultiBandCompressor: return .dynamics
            case kAudioUnitSubType_NBandEQ, kAudioUnitSubType_GraphicEQ, kAudioUnitSubType_ParametricEQ: return .eq
            case kAudioUnitSubType_LowPassFilter, kAudioUnitSubType_HighPassFilter, kAudioUnitSubType_BandPassFilter,
                 kAudioUnitSubType_LowShelfFilter, kAudioUnitSubType_HighShelfFilter, kAudioUnitSubType_AUFilter: return .filter
            case kAudioUnitSubType_Distortion: return .distortion
            case kAudioUnitSubType_Pitch, kAudioUnitSubType_NewTimePitch: return .pitch
            case kAudioUnitSubType_RoundTripAAC: return .utility
            default: break
            }
        }
        return match(tags.joined(separator: " ")) ?? match(typeName) ?? match(name) ?? .other
    }

    private static func match(_ text: String) -> Self? {
        let lower = text.lowercased()
        let words = lower.split { !$0.isLetter }
        func has(_ terms: String...) -> Bool { terms.contains { lower.contains($0) } }
        // Bekannte Bauarten ohne Gattungswort im Namen (1176, LA-2A, Fairchild, Pultec, Plate …).
        if has("1176", "la-2a", "la2a", "fairchild", "vari-mu", "varimu", "distressor", "opto", "dbx 160", "ssl g",
               "bus comp", "glue", "pro-c", "pro-l", "pro-mb", "mjuc", "cl 1b", "tube-tech", "teletronix")
            || words.contains("fet") || words.contains("leveler") || words.contains("leveling") { return .dynamics }
        if has("pultec", "eqp-1", "meq-5", "hlf-3", "pro-q", "neve 10", "api 5", "channel strip", "kanalzug")
            || words.contains("strip") { return .eq }
        if has("delay", "echo", "verzögerung", "echoboy", "space echo", "tape echo") { return .delay }
        if has("reverb", "nachhall", "verb", "plate", "spring", "shimmer", "room", "chamber", "ambience", "ambient",
               "space", "cathedral", "pro-r", "lexicon", "bricasti", "temperance", "valhalla")
            || words.contains("hall") { return .reverb }
        if has("dynam", "compress", "kompress", "limiter", "expander", "deesser", "de-ess", "noisegate", "transient")
            || words.contains("gate") || words.contains("comp") { return .dynamics }
        if has("equaliz", "equalis") || words.contains(where: { $0.hasSuffix("eq") && $0 != "freq" }) { return .eq }
        if has("tape", "oxide", "guitar", "saturat") || ["amp", "amps", "cab", "tube", "pedal", "nam"].contains(where: { words.contains(Substring($0)) }) {
            return .distortion
        }
        if has("filter", "lowpass", "highpass", "bandpass", "wah") { return .filter }
        if has("distort", "verzerr", "saturat", "overdrive", "fuzz", "bitcrush", "clipper") { return .distortion }
        if has("modulation", "chorus", "flang", "phaser", "tremolo", "vibrato", "rotary") { return .modulation }
        if has("pitch", "tonhöhe", "harmoniz", "harmonis", "octaver", "autotune", "auto-tune") { return .pitch }
        if has("stereo", "utilit", "werkzeug", "panner", "imager", "metering", "analyzer", "analyser")
            || words.contains("gain") || words.contains("meter") { return .utility }
        return nil
    }
}
