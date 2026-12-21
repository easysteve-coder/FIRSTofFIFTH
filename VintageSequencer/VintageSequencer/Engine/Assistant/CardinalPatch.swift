import Foundation
import AVFoundation

// MARK: - Cardinal-Patches aus dem KI-Rezept (v1.20.161)
//
// Stephan: „KI-Assistent auch für Cardinal (wer soll da durchblicken?)“. Die KI beschreibt einen Patch
// mit benannten Modulen, Reglern und Kabeln; FoF prüft ihn gegen eine feste Modultabelle und baut daraus
// die `patch.json` von Cardinal (VCV-Rack-Format). Cardinal nimmt sie als Zustand „patch“ an
// (DPF-AU: `fullState["data"]["states"]`, Wert Base64; ohne zstd-Kennung als `patch.json` gelesen).
//
// Die Tabelle stammt aus den Quellen der Fassungen, die Cardinal mitbringt (CardinalModules/Fundamental
// 5931591, ValleyRackFree f306afe, Cardinal Host-Module): Nummern der Regler und Buchsen, Bereiche,
// Grundwerte, Breite in HP. Regler mit nichtlinearer Skala nimmt die KI in Hz bzw. Sekunden; FoF rechnet
// auf den Reglerwert um. Nur Main oder Hintergrund, nie Tick- oder Audiopfad.

/// Ein Regler eines Cardinal-Moduls, wie die KI ihn schreibt.
struct CardinalParam {
    let name: String
    let id: Int
    /// Bereich in der Einheit der KI (Hz, s, Halbtöne oder Reglerwert).
    let range: ClosedRange<Double>
    let unit: String
    /// Einheit der KI → Reglerwert des Moduls.
    var native: (Double) -> Double = { $0 }
    init(_ name: String, _ id: Int, _ range: ClosedRange<Double>, _ unit: String = "", native: @escaping (Double) -> Double = { $0 }) {
        self.name = name; self.id = id; self.range = range; self.unit = unit; self.native = native
    }
}

struct CardinalModuleSpec {
    let type: String
    let plugin: String
    let model: String
    let version: String
    let hp: Int
    let about: String
    let params: [CardinalParam]
    let inputs: [(String, Int)]
    let outputs: [(String, Int)]
    var data: [String: Any]? = nil

    func param(_ name: String) -> CardinalParam? {
        params.first { $0.name == name } ?? params.first { AssistantSoundApplier.normalized($0.name) == AssistantSoundApplier.normalized(name) }
    }
    func input(_ name: String) -> Int? { Self.port(name, in: inputs) }
    func output(_ name: String) -> Int? { Self.port(name, in: outputs) }
    private static func port(_ name: String, in list: [(String, Int)]) -> Int? {
        list.first { $0.0 == name }?.1 ?? list.first { AssistantSoundApplier.normalized($0.0) == AssistantSoundApplier.normalized(name) }?.1
    }
}

enum CardinalCatalog {
    /// Cardinal Synth (DISTRHO): Instrument `aumu`/`DcnS`/`Dstr`.
    static let synthKey = "\(0x61756d75 as UInt32)-\(0x44636e53 as UInt32)-\(0x44737472 as UInt32)"
    static func isCardinalSynth(_ ref: PluginRef) -> Bool { ref.componentKey == synthKey }

    static let rackVersion = "2.1.1"
    static let maxModules = 24
    static let maxCables = 64
    static let maxVoices = 16
    static let maxAboutCharacters = 600

    // Umrechnungen aus den `configParam`-Anzeigen der Module.
    private static let c4 = 261.6256
    /// Hüllkurven und Delay: s = 1 ms · 10000^v.
    private static func seconds(_ s: Double) -> Double { log10(s * 1000) / 4 }
    /// VCF: Hz = C4/32 · 1024^v.
    private static func cutoff(_ hz: Double) -> Double { log2(hz / (c4 / 32)) / 10 }

    static let midi = CardinalModuleSpec(
        type: "midi", plugin: "Cardinal", model: "HostMIDI", version: "2.0", hp: 9,
        about: "notes from FIRSTofFIFTH (fixed module, always there)", params: [], inputs: [],
        outputs: [("V/Oct", 0), ("Gate", 1), ("Velocity", 2), ("Aftertouch", 3), ("Pitchbend", 4), ("Mod wheel", 5),
                  ("Retrigger", 6), ("Clock", 7), ("Start", 9), ("Stop", 10)])
    static let out = CardinalModuleSpec(
        type: "out", plugin: "Cardinal", model: "HostAudio2", version: "2.0", hp: 8,
        about: "audio to FIRSTofFIFTH (fixed module, always there); Left alone plays on both sides",
        params: [CardinalParam("Level", 0, 0...2)], inputs: [("Left", 0), ("Right", 1)], outputs: [],
        data: ["dcFilter": true])

    static let modules: [CardinalModuleSpec] = [
        CardinalModuleSpec(type: "VCO", plugin: "Fundamental", model: "VCO", version: "2.0", hp: 9,
            about: "oscillator, polyphonic",
            params: [CardinalParam("Frequency", 2, -54...54, "semitones from C4"),
                     CardinalParam("Pulse width", 5, 0.01...0.99),
                     CardinalParam("FM amount", 4, -1...1),
                     CardinalParam("PWM amount", 6, -1...1),
                     CardinalParam("Linear FM", 7, 0...1, "0 = 1V/oct, 1 = linear"),
                     CardinalParam("Hard sync", 1, 0...1, "0 = soft, 1 = hard")],
            inputs: [("V/Oct", 0), ("FM", 1), ("Sync", 2), ("PWM", 3)],
            outputs: [("Sine", 0), ("Triangle", 1), ("Saw", 2), ("Square", 3)]),
        CardinalModuleSpec(type: "VCF", plugin: "Fundamental", model: "VCF", version: "2.0", hp: 7,
            about: "ladder filter, lowpass and highpass",
            params: [CardinalParam("Cutoff", 0, 9...7900, "Hz", native: cutoff),
                     CardinalParam("Resonance", 2, 0...1),
                     CardinalParam("Drive", 4, -1...1),
                     CardinalParam("Cutoff CV amount", 3, -1...1),
                     CardinalParam("Resonance CV amount", 5, -1...1),
                     CardinalParam("Drive CV amount", 6, -1...1)],
            inputs: [("In", 3), ("Cutoff CV", 0), ("Resonance CV", 1), ("Drive CV", 2)],
            outputs: [("Lowpass", 0), ("Highpass", 1)]),
        CardinalModuleSpec(type: "VCA-1", plugin: "Fundamental", model: "VCA-1", version: "2.0", hp: 3,
            about: "amplifier: In × CV (patch an envelope into CV)",
            params: [CardinalParam("Level", 0, 0...1), CardinalParam("Linear", 1, 0...1, "0 = exponential, 1 = linear")],
            inputs: [("In", 1), ("CV", 0)], outputs: [("Out", 0)]),
        CardinalModuleSpec(type: "VCA", plugin: "Fundamental", model: "VCA", version: "2.0", hp: 5,
            about: "two amplifiers",
            params: [CardinalParam("Level 1", 0, 0...1), CardinalParam("Level 2", 1, 0...1)],
            inputs: [("In 1", 2), ("Lin CV 1", 1), ("Exp CV 1", 0), ("In 2", 5), ("Lin CV 2", 4), ("Exp CV 2", 3)],
            outputs: [("Out 1", 0), ("Out 2", 1)]),
        CardinalModuleSpec(type: "ADSR", plugin: "Fundamental", model: "ADSR", version: "2.0", hp: 9,
            about: "envelope 0–10 V, polyphonic",
            params: [CardinalParam("Attack", 0, 0.001...10, "s", native: seconds),
                     CardinalParam("Decay", 1, 0.001...10, "s", native: seconds),
                     CardinalParam("Sustain", 2, 0...1),
                     CardinalParam("Release", 3, 0.001...10, "s", native: seconds)],
            inputs: [("Gate", 4), ("Retrigger", 5), ("Attack CV", 0), ("Decay CV", 1), ("Sustain CV", 2), ("Release CV", 3)],
            outputs: [("Envelope", 0)]),
        CardinalModuleSpec(type: "LFO", plugin: "Fundamental", model: "LFO", version: "2.0", hp: 9,
            about: "low frequency oscillator",
            params: [CardinalParam("Frequency", 2, 0.004...1000, "Hz", native: { log2($0) }),
                     CardinalParam("Unipolar", 0, 0...1, "0 = −5…+5 V, 1 = 0…10 V"),
                     CardinalParam("Invert", 1, 0...1),
                     CardinalParam("Pulse width", 5, 0.01...0.99),
                     CardinalParam("FM amount", 3, -1...1),
                     CardinalParam("PWM amount", 6, -1...1)],
            inputs: [("FM", 0), ("Reset", 2), ("PWM", 3), ("Clock", 4)],
            outputs: [("Sine", 0), ("Triangle", 1), ("Saw", 2), ("Square", 3)]),
        CardinalModuleSpec(type: "Delay", plugin: "Fundamental", model: "Delay", version: "2.0", hp: 9,
            about: "delay with feedback",
            params: [CardinalParam("Time", 0, 0.001...10, "s", native: seconds),
                     CardinalParam("Feedback", 1, 0...1),
                     CardinalParam("Tone", 2, 0...1, "0.5 = neutral"),
                     CardinalParam("Mix", 3, 0...1, "0 = dry, 1 = wet")],
            inputs: [("In", 4), ("Time CV", 0), ("Feedback CV", 1), ("Tone CV", 2), ("Mix CV", 3), ("Clock", 5)],
            outputs: [("Mix", 0), ("Wet", 1)]),
        CardinalModuleSpec(type: "Mixer", plugin: "Fundamental", model: "Mixer", version: "2.0", hp: 3,
            about: "six inputs summed",
            params: [CardinalParam("Level", 0, 0...1)],
            inputs: (1...6).map { ("In \($0)", $0 - 1) }, outputs: [("Out", 0)]),
        CardinalModuleSpec(type: "VCMixer", plugin: "Fundamental", model: "VCMixer", version: "2.0", hp: 9,
            about: "four channels with levels",
            params: [CardinalParam("Mix level", 0, 0...2)] + (1...4).map { CardinalParam("Level \($0)", $0, 0...1.41) },
            inputs: (1...4).map { ("In \($0)", $0) } + (1...4).map { ("CV \($0)", $0 + 4) } + [("Mix CV", 0)],
            outputs: [("Mix", 0)] + (1...4).map { ("Out \($0)", $0) }),
        CardinalModuleSpec(type: "Noise", plugin: "Fundamental", model: "Noise", version: "2.0", hp: 3,
            about: "noise source", params: [], inputs: [],
            outputs: [("White", 0), ("Pink", 1), ("Red", 2), ("Violet", 3), ("Blue", 4), ("Gray", 5), ("Black", 6)]),
        CardinalModuleSpec(type: "Octave", plugin: "Fundamental", model: "Octave", version: "2.0", hp: 3,
            about: "shifts a pitch by octaves",
            params: [CardinalParam("Shift", 0, -4...4, "octaves")],
            inputs: [("V/Oct", 0), ("Shift CV", 1)], outputs: [("V/Oct", 0)]),
        CardinalModuleSpec(type: "Plateau", plugin: "ValleyAudio", model: "Plateau", version: "2.0", hp: 12,
            about: "stereo plate reverb",
            params: [CardinalParam("Dry", 0, 0...1), CardinalParam("Wet", 1, 0...1),
                     CardinalParam("Pre-delay", 2, 0...0.5, "s"), CardinalParam("Size", 5, 0...1),
                     CardinalParam("Diffusion", 6, 0...10), CardinalParam("Decay", 7, 0.1...0.9999),
                     CardinalParam("Input low cut", 3, 0...10), CardinalParam("Input high cut", 4, 0...10),
                     CardinalParam("Reverb high cut", 8, 0...10), CardinalParam("Reverb low cut", 9, 0...10),
                     CardinalParam("Mod speed", 10, 0...1), CardinalParam("Mod shape", 11, 0...1),
                     CardinalParam("Mod depth", 12, 0...16)],
            inputs: [("Left", 0), ("Right", 1)], outputs: [("Left", 0), ("Right", 1)]),
    ]

    static func spec(_ type: String) -> CardinalModuleSpec? {
        modules.first { $0.type == type } ?? modules.first { $0.type.lowercased() == type.lowercased() }
    }

    /// Die Modultabelle für die Anfrage an die KI.
    static var guideText: String {
        func line(_ m: CardinalModuleSpec) -> String {
            var t = "- \(m.type) (\(m.about))"
            if !m.params.isEmpty {
                t += "\n  params: " + m.params.map { p in
                    let r = "\(fmt(p.range.lowerBound))…\(fmt(p.range.upperBound))"
                    return "\"\(p.name)\" \(r)" + (p.unit.isEmpty ? "" : " \(p.unit)")
                }.joined(separator: ", ")
            }
            if !m.inputs.isEmpty { t += "\n  inputs: " + m.inputs.map(\.0).joined(separator: ", ") }
            if !m.outputs.isEmpty { t += "\n  outputs: " + m.outputs.map(\.0).joined(separator: ", ") }
            return t
        }
        return """
        ## Cardinal patches (only with the instrument "DISTRHO: Cardinal Synth")
        An "instruments" entry with that plugin may carry "cardinal" instead of "preset"/"sound": a modular patch that
        FIRSTofFIFTH builds and loads into Cardinal. It replaces the whole patch of that channel.
        "cardinal": {"voices": 1–16 (polyphony, default 1; chords need several),
                     "modules": [{"name": your short name (1–20 characters), "type": a module type below,
                                  "params": {param name: value in the unit given}}] (1–\(maxModules) modules),
                     "cables": [{"from": "module.output", "to": "module.input"}] (1–\(maxCables)),
                     "about": a short explanation for the user of what the patch does and which knobs matter (at most \(maxAboutCharacters) characters)}
        Two modules are always there and must not be listed: "midi" (the notes of the track) and "out" (audio to FIRSTofFIFTH).
        Every input takes at most one cable; an output may feed several inputs. Something must reach "out.Left".
        Signals: pitch 1 V/octave, gate and envelopes 0–10 V, audio ±5 V. A typical voice:
        midi.V/Oct → VCO.V/Oct, VCO.Saw → VCF.In, VCF.Lowpass → VCA-1.In, midi.Gate → ADSR.Gate,
        ADSR.Envelope → VCA-1.CV, VCA-1.Out → out.Left. Unset params keep their defaults.
        Modules:
        \(line(midi))
        \(line(out))
        \(modules.map(line).joined(separator: "\n"))
        """
    }

    private static func fmt(_ v: Double) -> String {
        v == v.rounded() && abs(v) < 1e6 ? String(Int(v)) : String(format: "%g", v)
    }
}

/// Geprüfter Patch: die Bytes der `patch.json` und was die Vorschau zeigt.
struct CardinalPatch: Equatable, Sendable {
    let json: Data
    let modules: Int
    let cables: Int
    let voices: Int
    let about: String
}

extension RecipeCompiler {
    /// "cardinal" eines Instrumenteneintrags → `patch.json`. Fehler mit Pfad.
    static func cardinal(_ raw: Any, path: String, reader r: Reader) -> CardinalPatch? {
        guard let o = r.object(raw, path) else { return nil }
        r.keys(o, allowed: ["voices", "modules", "cables", "about"], path)
        let voices = r.int(o, "voices", path, range: 1...CardinalCatalog.maxVoices, default: 1) ?? 1
        let about = (r.string(o, "about", path) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if about.count > CardinalCatalog.maxAboutCharacters { r.fail("\(path).about", "at most \(CardinalCatalog.maxAboutCharacters) characters") }
        guard let rawModules = o["modules"] as? [Any], (1...CardinalCatalog.maxModules).contains(rawModules.count) else {
            r.fail("\(path).modules", "expected a list of 1…\(CardinalCatalog.maxModules) modules"); return nil
        }
        // Feste Module: Ausgang (1) und Noten (2); die der KI ab 10.
        var named: [String: (spec: CardinalModuleSpec, id: Int)] = ["out": (CardinalCatalog.out, 1), "midi": (CardinalCatalog.midi, 2)]
        var moduleJSON: [[String: Any]] = []
        var x = 0
        func place(_ spec: CardinalModuleSpec, id: Int, params: [[String: Any]], data: [String: Any]?) {
            var m: [String: Any] = ["id": id, "plugin": spec.plugin, "model": spec.model, "version": spec.version,
                                    "params": params, "pos": [x, 0]]
            if let data { m["data"] = data }
            moduleJSON.append(m)
            x += spec.hp
        }
        place(CardinalCatalog.midi, id: 2, params: [],
              data: ["pwRange": 0.0, "smooth": false, "channels": voices, "polyMode": 0, "lastPitch": 8192, "lastMod": 0,
                     "inputChannel": 0, "outputChannel": 0])
        for (i, item) in rawModules.enumerated() {
            let mp = "\(path).modules[\(i)]"
            guard let m = r.object(item, mp) else { continue }
            r.keys(m, allowed: ["name", "type", "params"], mp)
            let name = (r.string(m, "name", mp, required: true) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let type = (r.string(m, "type", mp, required: true) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty || name.count > 20 || name.contains(".") { r.fail("\(mp).name", "1…20 characters without \".\""); continue }
            if named[name] != nil { r.fail("\(mp).name", "\"\(name)\" is used twice (\"midi\" and \"out\" are fixed)"); continue }
            guard let spec = CardinalCatalog.spec(type) else {
                r.fail("\(mp).type", "\"\(type)\" is not one of \(CardinalCatalog.modules.map(\.type).joined(separator: ", "))"); continue
            }
            var params: [[String: Any]] = []
            if let rawParams = m["params"] {
                if let ps = r.object(rawParams, "\(mp).params") {
                    for key in ps.keys.sorted() {
                        guard let p = spec.param(key) else {
                            r.fail("\(mp).params", "\"\(key)\" is not a param of \(spec.type): \(spec.params.map(\.name).joined(separator: ", "))"); continue
                        }
                        guard let v = r.number(ps, key, "\(mp).params", range: p.range) else { continue }
                        params.append(["id": p.id, "value": p.native(v)])
                    }
                }
            }
            let id = 10 + i
            named[name] = (spec, id)
            place(spec, id: id, params: params, data: spec.data)
        }
        place(CardinalCatalog.out, id: 1, params: [["id": 0, "value": 0.794]], data: CardinalCatalog.out.data)

        guard let rawCables = o["cables"] as? [Any], (1...CardinalCatalog.maxCables).contains(rawCables.count) else {
            r.fail("\(path).cables", "expected a list of 1…\(CardinalCatalog.maxCables) cables"); return nil
        }
        func end(_ text: String, _ cp: String, output: Bool) -> (module: Int, port: Int)? {
            let parts = text.split(separator: ".", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, let m = named[parts[0]] else {
                r.fail(cp, "\"\(text)\": write \"module.port\" with a module name of this patch, \"midi\" or \"out\""); return nil
            }
            let ports = output ? m.spec.outputs : m.spec.inputs
            guard let port = output ? m.spec.output(parts[1]) : m.spec.input(parts[1]) else {
                r.fail(cp, "\"\(parts[1])\" is not an \(output ? "output" : "input") of \(parts[0]) (\(m.spec.type)): "
                       + (ports.isEmpty ? "it has none" : ports.map(\.0).joined(separator: ", ")))
                return nil
            }
            return (m.id, port)
        }
        var cables: [[String: Any]] = []
        var usedInputs = Set<String>()
        let colors = ["#ff5252", "#ffd452", "#52ff7d", "#52beff", "#a852ff", "#ff9352"]
        for (i, item) in rawCables.enumerated() {
            let cp = "\(path).cables[\(i)]"
            guard let c = r.object(item, cp) else { continue }
            r.keys(c, allowed: ["from", "to"], cp)
            guard let fromText = r.string(c, "from", cp, required: true), let toText = r.string(c, "to", cp, required: true),
                  let from = end(fromText, "\(cp).from", output: true), let to = end(toText, "\(cp).to", output: false) else { continue }
            guard usedInputs.insert("\(to.module).\(to.port)").inserted else {
                r.fail("\(cp).to", "\"\(toText)\" already has a cable; an input takes one cable (use a Mixer to combine)"); continue
            }
            cables.append(["id": 100 + i, "outputModuleId": from.module, "outputId": from.port,
                           "inputModuleId": to.module, "inputId": to.port, "color": colors[i % colors.count]])
        }
        if !usedInputs.contains("1.0") { r.fail("\(path).cables", "nothing reaches \"out.Left\": the patch would be silent") }
        let patch: [String: Any] = ["version": CardinalCatalog.rackVersion, "zoom": 1.0, "modules": moduleJSON, "cables": cables]
        guard let json = try? JSONSerialization.data(withJSONObject: patch, options: [.sortedKeys]) else {
            r.fail(path, "the patch could not be encoded"); return nil
        }
        return CardinalPatch(json: json, modules: rawModules.count, cables: cables.count, voices: voices, about: about)
    }
}

extension PluginLifecycle {
    /// Patch an Cardinal (DPF): Zustand „patch“ in `fullState["data"]["states"]`, Base64 der `patch.json`.
    /// Übrige Zustände (Kommentar, Fenstergröße) bleiben. Falsch = kein DPF-Zustand gefunden.
    static func applyCardinalPatch(_ json: Data, to unit: AVAudioUnit) -> Bool {
        guard var dict = unit.auAudioUnit.fullState else { return false }
        var data = dict["data"] as? [String: Any] ?? [:]
        var states = (data["states"] as? [[String: Any]] ?? []).filter { $0["patch"] == nil }
        states.append(["patch": json.base64EncodedString()])
        data["states"] = states
        dict["data"] = data
        unit.auAudioUnit.fullState = dict
        return true
    }
}
