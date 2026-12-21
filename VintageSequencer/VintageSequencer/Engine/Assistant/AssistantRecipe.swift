import Foundation

// MARK: - Rezept des KI-Assistenten (v1.20.54)
//
// Die KI schreibt nie das FoF-Format selbst, sondern ein einfaches Rezept (Version 1). Der
// Compiler liest es streng (unbekannte Schlüssel, falsche Typen und Bereiche sind Fehler mit
// Pfad, nichts wird still geklemmt), vergibt Identitäten, Zeilen und Farben und baut daraus
// echte `Pattern`. Die Fehlerliste geht als Reparaturhinweis an die KI zurück. Das Ergebnis
// läuft danach noch durch den strikten Decoder des Projektformats (`ProjectAssistant.check`).
// Nur Main oder Hintergrund, nie Tick- oder Audiopfad.

/// Was der Assistent vom offenen Projekt weiß. Auf Main erfasst; geht als Liste an die KI
/// (Kanalnamen und Plug-in-Namen, keine Pfade, keine Klangzustände).
struct AssistantContext: Equatable, Sendable {
    struct Channel: Equatable, Sendable {
        let id: UUID
        let name: String
        /// Name des Instruments (nil = noch keins gewählt).
        let plugin: String?
        /// Instrument mit Drum-Gruppen (EXS im Apple Sampler).
        let drumKit: Bool
        /// Werks-Presets und Parameter des geladenen Instruments (v1.20.70; leer, solange nichts geladen ist).
        var presets: [String] = []
        /// Schreibbare Parameter des geladenen Instruments: Ziele einer CC-Spur mit "parameter".
        var parameters: [Param] = []
        /// Effektkette des Kanals (Namen).
        var effects: [String] = []
        /// Kennung des geladenen Instruments (gleiches Plug-in: Klang ohne Neuladen).
        var componentKey: String? = nil
        /// Sends des Kanals (v1.20.160).
        var sends: [Send] = []
    }
    /// Send eines Kanals, wie die KI ihn sieht: Busname, Pegel in dB, Abgriff.
    struct Send: Equatable, Sendable {
        let bus: UUID
        let busName: String
        let decibels: Double
        let pre: Bool
    }
    /// Bus-Kanal des Projekts (v1.20.160): Ziel von Sends.
    struct Bus: Equatable, Sendable {
        let id: UUID
        let name: String
        var effects: [String] = []
    }
    /// Bus-Kanäle des offenen Projekts; sie bleiben auch in einem neuen Projekt.
    var busses: [Bus] = []
    /// Ein installiertes AU-Instrument, wie die KI es wählt („Hersteller: Name“).
    struct Installed: Equatable, Sendable {
        let label: String
        let ref: PluginRef
    }
    struct Param: Equatable, Sendable { let name: String; let address: UInt64 }
    /// Klang aus dem Klangkatalog, der zum Wunsch passt (v1.20.75), samt SysEx-Paket.
    struct CatalogPick: Equatable, Sendable {
        let sound: CatalogSound
        let data: Data
    }
    var installed: [Installed] = []
    /// Kandidaten aus dem Klangkatalog für diesen Wunsch (leer ohne Katalog).
    var catalog: [CatalogPick] = []
    /// Hinweise des Nutzers für die KI (v1.20.77), z. B. welches Instrument Drums spielt.
    var notes: String = ""
    /// Inhalt je Pattern-Platz als Kennwert (v1.20.78): ein Erweitern gilt nur für den Stand, den die KI sah.
    var patternDigests: [String] = []
    /// Das zu erweiternde Pattern (v1.20.78): seine Spuren in Rezeptform (nur zum Lesen) und ihre Namen.
    struct ExistingPattern: Equatable, Sendable {
        let slot: Int
        let recipe: String
        let trackNames: [String]
    }
    var existing: ExistingPattern?
    var installedEffects: [Installed] = []
    /// Vorgabe des Nutzers für die Drums (v1.20.91), als Satz für die KI; leer = KI entscheidet.
    var drums: String = ""

    /// Neues Projekt mit eigenen Kanälen (v1.20.91): nur die genannten Kanäle bleiben (z. B. der
    /// gewählte Drum-Kanal mit seinem Kit), alle anderen legt das Rezept neu an. nil = alle bleiben.
    /// Engine und Modell rechnen beide damit, so passt der Fingerabdruck.
    func keepingChannels(_ keep: Set<UUID>?) -> AssistantContext {
        guard let keep else { return self }
        var c = self
        c.channels = channels.filter { keep.contains($0.id) }
        c.freeChannels = max(0, InstrumentRack.maxChannels - 2 * c.channels.count - c.busses.count)   // Aux je Kanal, Busse bleiben
        return c
    }
    /// Offenes Dokument (`documentEpoch`, R26-06): ein Vorschlag gilt nur für das Projekt seiner Anfrage.
    var document: Int = 0
    /// Wie viele Kanäle noch dazukommen dürfen.
    var freeChannels: Int = 0
    /// Nur Instrumentenkanäle (keine Loop- und Aux-Kanäle): Ziele von Noten- und CC-Spuren.
    var channels: [Channel] = []
    var tempo: Double = 120
    /// Swing wie der Regler: 0 … 100.
    var swing: Double = 0
    var meter: TimeSignature = .common
    /// Taktart je Pattern-Platz: Vorgabe eines Pattern-Ziels ist die seines Platzes (R11-06).
    var patternMeters: [TimeSignature] = Array(repeating: .common, count: Pattern.slotNames.count)
    var patternNames: [String] = Pattern.slotNames
    /// Plätze mit mindestens einem aktiven Step oder CC-Wert ≠ 64.
    var usedSlots: Set<Int> = []

    /// Taktart, die ein Ziel ohne eigene Angabe bekommt.
    func defaultMeter(for target: AssistantTarget) -> TimeSignature {
        switch target {
        case .newProject: return .common
        case .pattern(let i), .extendPattern(let i): return patternMeters.indices.contains(i) ? patternMeters[i] : .common
        }
    }

    /// Wovon ein Vorschlag abhängt (R11-06): Kanäle samt Instrument und Drum-Kennung, beim
    /// Pattern-Ziel dessen Taktart. Ändert sich etwas davon, wird neu angefragt.
    func fingerprint(for target: AssistantTarget) -> String {
        // Mit Komponente und Reglerkatalog (R26-04): ändert sich die Belegung, passt eine CC-Bindung nicht mehr.
        let ch = channels.map { c in
            "\(c.id.uuidString):\(c.name):\(c.plugin ?? "-"):\(c.drumKit):\(c.componentKey ?? "-"):"
                + c.parameters.map { "\($0.address)=\($0.name)" }.joined(separator: ",")
                + ":" + c.sends.map(\.bus.uuidString).joined(separator: ",")
        }.joined(separator: ";") + "|busses " + busses.map { "\($0.id.uuidString):\($0.name)" }.joined(separator: ";")
            + "|free \(freeChannels)|doc \(document)"
        var content = ""
        if case .extendPattern(let i) = target { content = "|content " + (patternDigests.indices.contains(i) ? patternDigests[i] : "-") }
        return ch + "|" + defaultMeter(for: target).label + (defaultMeter(for: target).grouping.map(TimeSignature.groupingText) ?? "") + content
    }
}

/// Wohin ein Vorschlag geht (Stephan: „sowohl als auch möglich“).
enum AssistantTarget: Hashable, Sendable {
    /// Neues Projekt mit den Instrumentenkanälen des offenen Projekts.
    case newProject
    /// Ein Pattern-Platz des offenen Projekts (0 = A), mit Rückgängig.
    case pattern(Int)
    /// Ein Pattern-Platz erweitern (v1.20.78): neue Spuren dazu, gleichnamige ersetzen, genannte
    /// entfernen; alle anderen Spuren bleiben unverändert. Mit Rückgängig.
    case extendPattern(Int)

    var slot: Int? {
        switch self {
        case .newProject: return nil
        case .pattern(let i), .extendPattern(let i): return i
        }
    }
    var isExtension: Bool { if case .extendPattern = self { return true } else { return false } }
}

/// Eine eindeutige Korrektur, die FoF selbst vorgenommen hat (v1.20.83), statt die KI erneut zu fragen.
struct RecipeCorrection: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// Am Ende standen nur überzählige Pausen: abgeschnitten.
        case trimmedRests
        /// Am Ende fehlten höchstens zwei Schritte: mit Pausen aufgefüllt.
        case paddedRests
    }
    let track: String
    let pattern: Int
    let wrote: Int
    let steps: Int
    let kind: Kind
}

/// Gebautes Rezept.
struct CompiledRecipe {
    let name: String
    /// Kanalbelegungen (v1.20.70), in Rezeptfolge.
    var instruments: [AssistantInstrumentPlan] = []
    /// nil im Pattern-Modus (Tempo und Swing des Projekts bleiben).
    let tempo: Double?
    /// Gespeicherter Swing (50 … 75), nil im Pattern-Modus.
    let swing: Double?
    let patterns: [Pattern]
    let song: Song?
    /// Erweitern: Namen bestehender Spuren, die entfallen (v1.20.78).
    var removeTracks: [String] = []
    /// Von FoF selbst behobene Zählfehler (v1.20.83), in der Vorschau genannt.
    var corrections: [RecipeCorrection] = []
    /// Busse und Sends (v1.20.160).
    var routing = AssistantRouting()
}

enum RecipeCompiler {
    static let version = 1
    static let maxPatterns = 16
    static let maxTracks = 32
    static let maxNameLength = 40

    static let directions: [String: PlayDirection] = ["forward": .forward, "reverse": .reverse, "pingpong": .pingPong, "random": .random]
    /// Rezeptnamen der Skalen in der Reihenfolge von `TrackData.scales`.
    static let scaleKeys = ["chromatic", "major", "minor", "dorian", "phrygian", "lydian", "mixolydian",
                            "harmonicMinor", "pentaMajor", "pentaMinor", "blues", "wholeTone"]

    /// JSON-Wahrheitswert. `as? Bool` hilft nicht: aus JSONSerialization kommt jede Zahl als
    /// NSNumber, und 0/1 lassen sich auch als Bool lesen.
    static func isBoolean(_ value: Any) -> Bool {
        guard let n = value as? NSNumber else { return false }
        return CFGetTypeID(n) == CFBooleanGetTypeID()
    }

    /// Ganze JSON-Zahl ohne Überlauf (Codex R11-01): nur endliche, ganzzahlige Werte bis ±10⁹;
    /// alles andere ist keine ganze Zahl im Sinn des Rezepts. Nie `Int(_:)` auf freie Werte.
    static func exactInt(_ value: Any) -> Int? {
        guard !isBoolean(value), let n = value as? NSNumber else { return nil }
        let d = n.doubleValue
        guard d.isFinite, d == d.rounded(), abs(d) <= 1_000_000_000 else { return nil }
        return Int(d)
    }

    /// Notenname „C4“ = 60, „F#2“, „Bb1“, „C-1“ = 0; oder die Zahl selbst.
    static func noteNumber(_ value: Any) -> Int? {
        if let n = exactInt(value) { return (0...127).contains(n) ? n : nil }
        guard let text = value as? String else { return nil }
        let chars = Array(text.trimmingCharacters(in: .whitespaces))
        guard let first = chars.first, let base = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11][String(first).uppercased()] else { return nil }
        var i = 1, pc = base
        if i < chars.count, chars[i] == "#" || chars[i] == "♯" { pc += 1; i += 1 }
        else if i < chars.count, chars[i] == "b" || chars[i] == "♭" { pc -= 1; i += 1 }
        // Oktave vor der Rechnung begrenzen (R11-01): nur -1 … 9 ergeben MIDI-Noten.
        guard i < chars.count, chars.count - i <= 2, let octave = Int(String(chars[i...])), (-1...9).contains(octave) else { return nil }
        let n = (octave + 1) * 12 + pc
        return (0...127).contains(n) ? n : nil
    }

    // MARK: Lesen

    /// Sammelt Fehler mit Pfad, statt beim ersten abzubrechen.
    final class Reader {
        var problems: [String] = []
        var corrections: [RecipeCorrection] = []
        func fail(_ path: String, _ text: String) { problems.append("\(path): \(text)") }

        func object(_ value: Any?, _ path: String) -> [String: Any]? {
            guard let o = value as? [String: Any] else { fail(path, "expected an object"); return nil }
            return o
        }
        func keys(_ o: [String: Any], allowed: Set<String>, _ path: String) {
            for k in o.keys.sorted() where !allowed.contains(k) { fail(path, "unknown key \"\(k)\"") }
        }
        func int(_ o: [String: Any], _ key: String, _ path: String, range: ClosedRange<Int>, default d: Int? = nil) -> Int? {
            guard let raw = o[key] else {
                if d == nil { fail(path, "missing \"\(key)\"") }
                return d
            }
            guard let n = RecipeCompiler.exactInt(raw) else {
                fail("\(path).\(key)", "expected a whole number"); return nil
            }
            guard range.contains(n) else { fail("\(path).\(key)", "\(n) is outside \(range.lowerBound)…\(range.upperBound)"); return nil }
            return n
        }
        func number(_ o: [String: Any], _ key: String, _ path: String, range: ClosedRange<Double>, default d: Double? = nil) -> Double? {
            guard let raw = o[key] else {
                if d == nil { fail(path, "missing \"\(key)\"") }
                return d
            }
            guard !RecipeCompiler.isBoolean(raw), let n = (raw as? NSNumber)?.doubleValue, n.isFinite else {
                fail("\(path).\(key)", "expected a number"); return nil
            }
            guard range.contains(n) else { fail("\(path).\(key)", "\(n) is outside \(range.lowerBound)…\(range.upperBound)"); return nil }
            return n
        }
        func string(_ o: [String: Any], _ key: String, _ path: String, required: Bool = false) -> String? {
            guard let raw = o[key] else {
                if required { fail(path, "missing \"\(key)\"") }
                return nil
            }
            guard let s = raw as? String else { fail("\(path).\(key)", "expected a string"); return nil }
            return s
        }
    }

    /// Notenwert als Bruch einer ganzen Note („1/16“, „3/8“, „1/12“, „2“): Zähler 1…128,
    /// Nenner 1…128, genau ein „/“ oder keiner, keine leeren Teile (R11-01/R11-05).
    static func fraction(_ text: String) -> (p: Int, q: Int)? {
        let parts = text.replacingOccurrences(of: " ", with: "").split(separator: "/", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.count <= 3 && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }) else { return nil }
        guard let p = Int(parts[0]), let q = parts.count == 2 ? Int(parts[1]) : 1, (1...128).contains(p), (1...128).contains(q) else { return nil }
        return (p, q)
    }

    /// Bruch einer ganzen Note in Sechzehnteln.
    static func sixteenths(_ text: String) -> Double? {
        fraction(text).map { 16 * Double($0.p) / Double($0.q) }
    }

    /// Steplänge in Sechzehnteln (Zähler/Nenner gekürzt): 1 Puls (1/96) … 128 Sechzehntel
    /// (8 Takte 4/4), wie `TrackData.parseFraction`, aber mit begrenzten Eingaben.
    static func stepLength(_ text: String) -> (num: Int, den: Int)? {
        guard let f = fraction(text) else { return nil }
        let r = TrackData.ratio(whole: f.p, f.q)
        let sixteenths = Double(r.num) / Double(r.den)
        guard sixteenths * 6 >= 1, sixteenths <= Double(TrackData.maxLongSixteenths) / 16,
              TrackData.isValidLength(num: r.num, den: r.den) else { return nil }
        return r
    }

    // MARK: Bauen

    /// Rezept → Pattern. Bei Fehlern die vollständige Liste (für die KI).
    static func compile(_ data: Data, context: AssistantContext, target: AssistantTarget) -> Result<CompiledRecipe, RecipeProblems> {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return .failure(RecipeProblems(["root: not valid JSON"])) }
        let r = Reader()
        guard let top = r.object(root, "root") else { return .failure(RecipeProblems(r.problems)) }
        let isProject = target == .newProject
        r.keys(top, allowed: ["version", "name", "tempo", "swing", "patterns", "song", "instruments", "remove", "busses", "sends"], "root")
        if let v = r.int(top, "version", "root", range: 1...1000), v != version { r.fail("root.version", "write \"version\": \(version)") }
        let name = (r.string(top, "name", "root") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if name.count > 60 { r.fail("root.name", "at most 60 characters") }
        var tempo: Double?, swing: Double?
        if isProject {
            tempo = r.number(top, "tempo", "root", range: 20...300)
            swing = r.number(top, "swing", "root", range: 0...100, default: 0).map { 50 + $0 / 4 }
        } else {
            if top["tempo"] != nil { r.fail("root.tempo", "leave tempo out: a single pattern keeps the project tempo") }
            if top["swing"] != nil { r.fail("root.swing", "leave swing out: a single pattern keeps the project swing") }
            if top["song"] != nil { r.fail("root.song", "leave song out: write exactly one pattern") }
        }
        guard let rawPatterns = top["patterns"] as? [Any] else {
            r.fail("root.patterns", "expected a list of patterns")
            return .failure(RecipeProblems(r.problems))
        }
        let allowedCount = isProject ? 1...maxPatterns : 1...1
        if !allowedCount.contains(rawPatterns.count) {
            r.fail("root.patterns", isProject ? "write 1…\(maxPatterns) patterns" : "write exactly one pattern")
        }
        // Instrumente zuerst: Spuren dürfen neue Kanäle als "output" nennen.
        let plans = top["instruments"].map { instruments($0, context: context, reader: r) } ?? []
        var outputs = context
        for plan in plans where plan.isNew {
            outputs.channels.append(.init(id: plan.channelID, name: plan.channel, plugin: plan.plugin.name, drumKit: false))
        }
        // Busse und Sends (v1.20.160): Busse zählen zum Platz der neuen Kanäle.
        let newInstruments = plans.filter(\.isNew).count
        let busPlans = top["busses"].map { busses($0, context: context, room: context.freeChannels - newInstruments, reader: r) } ?? []
        let sendPlans = top["sends"].map { sends($0, channels: outputs.channels, busses: context.busses, plans: busPlans, reader: r) } ?? []
        // Ein neues oder anderes Instrument: seine Regler kennt FoF erst nach dem Laden. Ein Preset kann
        // den Reglerbaum ändern (R26-04): auch dann keine Bindung im selben Rezept.
        for i in outputs.channels.indices {
            if let plan = plans.first(where: { $0.channelID == outputs.channels[i].id }),
               plan.isNew || outputs.channels[i].componentKey != plan.plugin.componentKey || plan.sound.preset != nil {
                outputs.channels[i].parameters = []
                outputs.channels[i].componentKey = nil
            }
        }
        var patterns: [Pattern] = []
        for (pi, rawPattern) in rawPatterns.prefix(maxPatterns).enumerated() {
            let slot: Int
            slot = target.slot ?? pi
            if let p = pattern(rawPattern, path: "patterns[\(pi)]", slot: slot, target: target, context: outputs, reader: r) { patterns.append(p) }
        }
        var song: Song?
        if isProject, let rawSong = top["song"] {
            song = Self.song(rawSong, patternCount: rawPatterns.count, reader: r)
        }
        // Erweitern (v1.20.78): Taktart bleibt, gleichnamige Spuren eindeutig, Spurzahl im Rahmen.
        var removeTracks: [String] = []
        if let raw = top["remove"] {
            if !target.isExtension { r.fail("root.remove", "only when extending a pattern") }
            else if let list = raw as? [Any], list.count <= maxTracks, list.allSatisfy({ $0 is String }) {
                removeTracks = list.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            } else { r.fail("root.remove", "expected a list of existing track names") }
        }
        if target.isExtension, let p = patterns.first {
            let existing = context.existing?.trackNames ?? []
            if p.timeSignature != context.defaultMeter(for: target) {
                r.fail("patterns[0].timeSignature", "leave out timeSignature and grouping: the pattern keeps its meter")
            }
            for name in removeTracks where !existing.contains(name) {
                r.fail("root.remove", "\"\(name)\" is not an existing track of the pattern")
            }
            var count = existing.filter { !removeTracks.contains($0) }.count
            for (ti, t) in p.tracks.enumerated() {
                let same = existing.filter { $0 == t.name }.count
                if same > 1 { r.fail("patterns[0].tracks[\(ti)].name", "several existing tracks are called \"\(t.name)\"; use a new name") }
                if removeTracks.contains(t.name) { r.fail("patterns[0].tracks[\(ti)].name", "\"\(t.name)\" is also listed in \"remove\"") }
                if same == 0 { count += 1 }
            }
            let names = p.tracks.map(\.name)
            if Set(names).count != names.count { r.fail("patterns[0].tracks", "every track name may appear only once when extending") }
            if count > maxTracks { r.fail("patterns[0].tracks", "the extended pattern would have \(count) tracks; at most \(maxTracks)") }
        }
        guard r.problems.isEmpty else { return .failure(RecipeProblems(r.problems)) }
        // Zeilen nach Namen (v1.20.85): gleichnamige Spuren der Patterns sind eine Spur.
        if isProject { Pattern.assignRowsByName(patterns) }
        return .success(CompiledRecipe(name: name, instruments: plans, tempo: tempo, swing: swing, patterns: patterns, song: song,
                                       removeTracks: removeTracks, corrections: r.corrections,
                                       routing: AssistantRouting(busses: busPlans, sends: sendPlans)))
    }

    static let maxInstruments = 16
    static let maxSoundParameters = 64

    /// "instruments": Kanal (bestehend oder neu) + installiertes Instrument + optional Klang.
    private static func instruments(_ raw: Any, context: AssistantContext, reader r: Reader) -> [AssistantInstrumentPlan] {
        guard let list = raw as? [Any] else { r.fail("root.instruments", "expected a list"); return [] }
        if list.count > maxInstruments { r.fail("root.instruments", "at most \(maxInstruments) instruments") }
        var plans: [AssistantInstrumentPlan] = []
        var names = Set<String>()
        var newCount = 0
        for (i, rawItem) in list.prefix(maxInstruments).enumerated() {
            let path = "root.instruments[\(i)]"
            guard let o = r.object(rawItem, path) else { continue }
            r.keys(o, allowed: ["channel", "plugin", "preset", "sound", "parameters", "effects", "cardinal"], path)
            let channel = (r.string(o, "channel", path, required: true) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if channel.isEmpty || channel.count > maxNameLength { r.fail("\(path).channel", "1…\(maxNameLength) characters"); continue }
            guard names.insert(channel).inserted else { r.fail("\(path).channel", "\"\(channel)\" appears twice in \"instruments\""); continue }
            let pluginText = (r.string(o, "plugin", path, required: true) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let installed = context.installed.filter { $0.label == pluginText }
            let byName = context.installed.filter { $0.ref.name == pluginText }
            let chosen = installed.count == 1 ? installed[0] : byName.count == 1 ? byName[0] : nil
            if chosen == nil, !pluginText.isEmpty {
                r.fail("\(path).plugin", byName.count > 1
                       ? "several installed instruments are called \"\(pluginText)\"; write it as \"Manufacturer: Name\" from the list"
                       : "\"\(pluginText)\" is not one of the installed instruments listed")
            }
            var sound = AssistantSound()
            if let preset = r.string(o, "preset", path) {
                let t = preset.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.isEmpty || t.count > 80 { r.fail("\(path).preset", "1…80 characters") } else { sound.preset = t }
            }
            if let soundName = r.string(o, "sound", path) {
                // Klang aus dem Katalog (v1.20.75): genau ein gelisteter Klang des gewählten Plug-ins.
                let t = soundName.trimmingCharacters(in: .whitespacesAndNewlines)
                let named = context.catalog.filter { $0.sound.name == t }
                let fitting = named.filter { $0.sound.componentKey == chosen?.ref.componentKey }
                if sound.preset != nil {
                    r.fail("\(path).sound", "use either \"preset\" or \"sound\", not both")
                } else if fitting.count == 1 {
                    sound.setCatalog(fitting[0].sound, data: fitting[0].data)
                } else if let other = named.first, chosen != nil, fitting.isEmpty {
                    let label = context.installed.first { $0.ref.componentKey == other.sound.componentKey }?.label ?? other.sound.synth
                    r.fail("\(path).sound", "\"\(t)\" is a sound of \"\(label)\"; write that plugin or another sound")
                } else if chosen != nil {
                    r.fail("\(path).sound", fitting.count > 1 ? "several catalog sounds are called \"\(t)\""
                                                            : "\"\(t)\" is not one of the catalog sounds listed")
                }
            }
            if let rawPatch = o["cardinal"] {
                // Cardinal-Patch (v1.20.161): nur für Cardinal Synth, nicht mit Preset oder Katalogklang.
                if let chosen, !CardinalCatalog.isCardinalSynth(chosen.ref) {
                    r.fail("\(path).cardinal", "only with the instrument \"DISTRHO: Cardinal Synth\"")
                } else if sound.preset != nil || sound.catalogName != nil {
                    r.fail("\(path).cardinal", "use \"cardinal\" without \"preset\" and \"sound\"")
                } else {
                    sound.cardinal = cardinal(rawPatch, path: "\(path).cardinal", reader: r)
                }
            }
            if let rawParams = o["parameters"] {
                if let params = r.object(rawParams, "\(path).parameters") {
                    if params.count > maxSoundParameters { r.fail("\(path).parameters", "at most \(maxSoundParameters) parameters") }
                    for key in params.keys.sorted().prefix(maxSoundParameters) {
                        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !k.isEmpty, k.count <= 80 else { r.fail("\(path).parameters", "parameter names 1…80 characters"); continue }
                        if let v = r.number(params, key, "\(path).parameters", range: 0...1) {
                            sound.parameters.append(AssistantSoundParameter(name: k, value: v))
                        }
                    }
                }
            }
            var effects: [PluginRef]?
            var effectLabels: [String] = []
            if let rawFX = o["effects"], let fx = effectList(rawFX, path: "\(path).effects", context: context, reader: r) {
                effects = fx.refs; effectLabels = fx.labels
            }
            let existing = context.channels.filter { $0.name == channel }
            if existing.count > 1 { r.fail("\(path).channel", "several instrument channels are called \"\(channel)\"; choose another name"); continue }
            if existing.isEmpty {
                newCount += 1
                if newCount > context.freeChannels { r.fail("\(path).channel", "no room for another channel (at most \(context.freeChannels) new ones)"); continue }
            }
            guard let chosen else { continue }
            plans.append(AssistantInstrumentPlan(channelID: existing.first?.id ?? UUID(), channel: channel, isNew: existing.isEmpty,
                                                 plugin: { var ref = chosen.ref; ref.state = nil; ref.instance = nil; return ref }(),
                                                 pluginLabel: chosen.label, sound: sound,
                                                 effects: effects, effectLabels: effectLabels))
        }
        return plans
    }

    static let maxBusses = 8
    /// Pegel eines Sends in dB (v1.20.160): −60 dB … 0 dB (`InstrumentRack.maxSendLevel`).
    static let sendDecibels: ClosedRange<Double> = -60...0

    /// "busses": Bus-Kanäle nach Namen, bestehend oder neu, optional mit Effektkette.
    private static func busses(_ raw: Any, context: AssistantContext, room: Int, reader r: Reader) -> [AssistantBusPlan] {
        guard let list = raw as? [Any] else { r.fail("root.busses", "expected a list"); return [] }
        if list.count > maxBusses { r.fail("root.busses", "at most \(maxBusses) busses") }
        var plans: [AssistantBusPlan] = []
        var names = Set<String>(), newCount = 0
        for (i, rawItem) in list.prefix(maxBusses).enumerated() {
            let path = "root.busses[\(i)]"
            guard let o = r.object(rawItem, path) else { continue }
            r.keys(o, allowed: ["name", "effects"], path)
            let name = (r.string(o, "name", path, required: true) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty || name.count > maxNameLength { r.fail("\(path).name", "1…\(maxNameLength) characters"); continue }
            guard names.insert(name).inserted else { r.fail("\(path).name", "\"\(name)\" appears twice in \"busses\""); continue }
            if context.channels.contains(where: { $0.name == name }) {
                r.fail("\(path).name", "\"\(name)\" is an instrument channel; give the bus another name"); continue
            }
            var effects: [PluginRef]?, labels: [String] = []
            if let rawFX = o["effects"] {
                if let fx = effectList(rawFX, path: "\(path).effects", context: context, reader: r) { effects = fx.refs; labels = fx.labels }
            }
            let existing = context.busses.filter { $0.name == name }
            if existing.count > 1 { r.fail("\(path).name", "several busses are called \"\(name)\"; choose another name"); continue }
            if existing.isEmpty {
                newCount += 1
                if newCount > room { r.fail("\(path).name", "no room for another channel"); continue }
                if effects == nil { r.fail("\(path).effects", "a new bus needs its effects, e.g. a reverb or a delay from the installed effects"); continue }
            }
            plans.append(AssistantBusPlan(channelID: existing.first?.id ?? UUID(), name: name, isNew: existing.isEmpty,
                                          effects: effects, effectLabels: labels))
        }
        return plans
    }

    /// "sends": Instrumentenkanal → Bus mit Pegel in dB und optional "pre".
    private static func sends(_ raw: Any, channels: [AssistantContext.Channel], busses: [AssistantContext.Bus],
                              plans: [AssistantBusPlan], reader r: Reader) -> [AssistantSendPlan] {
        guard let list = raw as? [Any] else { r.fail("root.sends", "expected a list"); return [] }
        let limit = InstrumentRack.maxSendsPerChannel * RecipeCompiler.maxInstruments
        if list.count > limit { r.fail("root.sends", "at most \(limit) sends") }
        // Ziele: bestehende Busse und die des Rezepts (gleicher Name = derselbe Bus).
        var targets: [(id: UUID, name: String)] = plans.map { ($0.channelID, $0.name) }
        for b in busses where !targets.contains(where: { $0.name == b.name }) { targets.append((b.id, b.name)) }
        var out: [AssistantSendPlan] = []
        for (i, rawItem) in list.prefix(limit).enumerated() {
            let path = "root.sends[\(i)]"
            guard let o = r.object(rawItem, path) else { continue }
            r.keys(o, allowed: ["from", "to", "level", "pre"], path)
            let from = (r.string(o, "from", path, required: true) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let to = (r.string(o, "to", path, required: true) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let db = r.number(o, "level", path, range: sendDecibels)
            var pre = false
            if let raw = o["pre"] {
                if RecipeCompiler.isBoolean(raw), let b = raw as? Bool { pre = b } else { r.fail("\(path).pre", "expected true or false") }
            }
            let source = channels.filter { $0.name == from }
            let bus = targets.filter { $0.name == to }
            if source.count != 1 {
                r.fail("\(path).from", source.isEmpty ? "\"\(from)\" is not one of the instrument channels listed or created in \"instruments\""
                                                    : "several instrument channels are called \"\(from)\"")
            }
            if bus.count != 1 {
                r.fail("\(path).to", bus.isEmpty ? "\"\(to)\" is not one of the busses listed or created in \"busses\""
                                                : "several busses are called \"\(to)\"")
            }
            guard source.count == 1, bus.count == 1, let db else { continue }
            if out.contains(where: { $0.channelID == source[0].id && $0.busID == bus[0].id }) {
                r.fail(path, "\"\(from)\" already sends to \"\(to)\" in this recipe"); continue
            }
            let level = Float(pow(10, db / 20))
            out.append(AssistantSendPlan(channelID: source[0].id, channel: from, busID: bus[0].id, bus: to,
                                         level: min(InstrumentRack.maxSendLevel, level), pre: pre))
        }
        // Je Kanal höchstens `maxSendsPerChannel` Sends, bestehende auf andere Busse eingerechnet.
        let routing = AssistantRouting(sends: out)
        for ch in Set(out.map(\.channelID)) {
            let existing = (channels.first { $0.id == ch }?.sends ?? []).map { ChannelSend(bus: $0.bus, level: 1) }
            if routing.sends(for: ch, from: existing) == nil {
                let name = out.first { $0.channelID == ch }?.channel ?? "?"
                r.fail("root.sends", "\"\(name)\" would have more than \(InstrumentRack.maxSendsPerChannel) sends (its existing sends count too)")
            }
        }
        return out
    }

    /// Effektliste (Instrumente und Busse): installierte Effekte, genau wie gelistet.
    private static func effectList(_ raw: Any, path: String, context: AssistantContext, reader r: Reader) -> (refs: [PluginRef], labels: [String])? {
        guard let list = raw as? [Any], list.count <= InstrumentRack.maxEffectsPerChannel else {
            r.fail(path, "expected a list of 0…\(InstrumentRack.maxEffectsPerChannel) installed effects"); return nil
        }
        var refs: [PluginRef] = [], labels: [String] = []
        for (fi, item) in list.enumerated() {
            let t = ((item as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let byLabel = context.installedEffects.filter { $0.label == t }
            let byName = context.installedEffects.filter { $0.ref.name == t }
            if let fx = byLabel.count == 1 ? byLabel[0] : byName.count == 1 ? byName[0] : nil {
                var ref = fx.ref; ref.state = nil; ref.instance = nil
                refs.append(ref); labels.append(fx.label)
            } else {
                r.fail("\(path)[\(fi)]", "\"\(t)\" is not one of the installed effects listed")
            }
        }
        return (refs, labels)
    }

    private static func pattern(_ raw: Any, path: String, slot: Int, target: AssistantTarget, context: AssistantContext, reader r: Reader) -> Pattern? {
        guard let o = r.object(raw, path) else { return nil }
        r.keys(o, allowed: ["timeSignature", "grouping", "tracks"], path)
        var meter = context.defaultMeter(for: target)
        if let text = r.string(o, "timeSignature", path) {
            let parts = text.split(separator: "/", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count == 2, let n = parts[0], let d = parts[1], TimeSignature(numerator: n, denominator: d).isValid {
                meter = TimeSignature(numerator: n, denominator: d)
            } else {
                r.fail("\(path).timeSignature", "expected e.g. \"4/4\", \"7/8\": numerator 1…16, denominator 2, 4, 8 or 16")
            }
        }
        if let g = r.string(o, "grouping", path) {
            if let groups = TimeSignature.parseGrouping(g), TimeSignature.isValidGrouping(groups, numerator: meter.numerator) {
                meter.grouping = groups
            } else {
                r.fail("\(path).grouping", "expected 2…\(TimeSignature.maxGroups) groups like \"3+4\" that add up to the numerator \(meter.numerator)")
            }
        }
        guard let rawTracks = o["tracks"] as? [Any] else { r.fail("\(path).tracks", "expected a list of tracks"); return nil }
        if !(1...maxTracks).contains(rawTracks.count) { r.fail("\(path).tracks", "write 1…\(maxTracks) tracks") }
        let p = Pattern(name: Pattern.slotNames[max(0, min(Pattern.slotNames.count - 1, slot))], trackCount: 0)
        p.timeSignature = meter
        var fromGroove = Set<String>()
        for (ti, rawTrack) in rawTracks.prefix(maxTracks).enumerated() {
            let tp = "\(path).tracks[\(ti)]"
            if let o = rawTrack as? [String: Any], o["type"] as? String == "groove" {
                let made = grooveTracks(o, path: tp, firstIndex: p.tracks.count, meter: meter, context: context, reader: r)
                fromGroove.formUnion(made.map(\.name))
                p.tracks.append(contentsOf: made)
            } else if let t = track(rawTrack, path: tp, index: ti, meter: meter, context: context, reader: r) { p.tracks.append(t) }
        }
        if p.tracks.count > maxTracks { r.fail("\(path).tracks", "\(p.tracks.count) tracks with the groove tracks, at most \(maxTracks)") }
        // Groove-Spuren tragen feste Namen; eine eigene Spur gleichen Namens im selben Pattern wäre doppelt.
        var seenNames = Set<String>()
        for t in p.tracks where !seenNames.insert(t.name).inserted && fromGroove.contains(t.name) {
            r.fail("\(path).tracks", "two tracks called \"\(t.name)\": the groove makes \(GrooveLibrary.trackOrder.joined(separator: ", ")); leave one out with \"parts\" or rename your own track")
        }
        let sounding = p.tracks.contains { t in
            t.lane.kind == .cc || t.lane.steps.prefix(t.lane.stepCount).contains { $0.isActive }
        }
        if !p.tracks.isEmpty, !sounding { r.fail(path, "the pattern plays nothing: at least one track needs hits") }
        p.nextTrackOrdinal = p.tracks.count + 1
        return p
    }

    private static func track(_ raw: Any, path: String, index: Int, meter: TimeSignature,
                              context: AssistantContext, reader r: Reader) -> TrackData? {
        guard let o = r.object(raw, path) else { return nil }
        let kindText = r.string(o, "type", path, required: true)
        let common: Set<String> = ["name", "type", "output", "midiChannel", "steps", "stepLength", "direction"]
        let isCC = kindText == "cc"
        switch kindText {
        case "notes"?, "drums"?: r.keys(o, allowed: common.union(["scale", "hits", "on", "accents", "ghosts", "note", "velocity",
                                                                   "ghost", "gate", "events", "offsetMs", "humanizeMs",
                                                                   "humanizeVelocity", "repeat", "variations"]), path)
        case "cc"?: r.keys(o, allowed: common.union(["controller", "parameter", "values"]), path)
        case let other?: r.fail("\(path).type", "\"\(other)\" is not one of notes, drums, groove, cc"); return nil
        case nil: return nil
        }
        let isDrum = kindText == "drums"
        let name = (r.string(o, "name", path, required: true) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name.count > maxNameLength { r.fail("\(path).name", "1…\(maxNameLength) characters") }
        let steps = r.int(o, "steps", path, range: 1...64) ?? 16
        // Wiederholen mit Abweichungen (v1.20.325, KI als Drummer Schritt 2): "steps" ist die Länge einer Phrase,
        // "repeat" spielt sie mehrmals hintereinander auf derselben Spur, "variations" ersetzt einzelne Durchgänge
        // (z. B. ein Fill im vierten Takt). Die Spur ist dann steps × repeat lang (höchstens 64).
        var repeatCount = 1
        if o["repeat"] != nil, !isCC, let n = r.int(o, "repeat", path, range: 1...64) {
            if steps * n > 64 { r.fail("\(path).repeat", "\(steps) steps × \(n) = \(steps * n), at most 64 steps in all") } else { repeatCount = n }
        }
        let lane = LaneData(stepCount: steps * repeatCount, kind: isCC ? .cc : .step)
        let td = TrackData(name: name, stepCount: steps * repeatCount, midiChannel: 1, colorIndex: index % 16, lane: lane)
        td.isDrum = isDrum

        // Ausgabe
        applyOutput(o, to: td, path: path, isDrum: isDrum, context: context, reader: r)

        // Steplänge, Richtung
        if let text = r.string(o, "stepLength", path) {
            if let ratio = stepLength(text) {
                lane.stepLengthNumerator = ratio.num; lane.stepLengthDenominator = ratio.den
            } else {
                r.fail("\(path).stepLength", "expected a note value like \"1/16\", \"1/8\", \"1/12\", \"1/4\", \"1\" (from 1/96 up to \"8\" = 128 sixteenths)")
            }
        }
        if let d = r.string(o, "direction", path) {
            if let dir = directions[d] { lane.direction = dir } else { r.fail("\(path).direction", "one of forward, reverse, pingpong, random") }
        }

        if isCC {
            if let wanted = r.string(o, "parameter", path) {
                // Regler des Instruments der Spur (v1.20.70): nur bei einem geladenen Instrument.
                if o["controller"] != nil { r.fail("\(path).parameter", "write either \"controller\" or \"parameter\", not both") }
                let ch: AssistantContext.Channel? = {
                    if case .instrument(let id) = td.output { return context.channels.first { $0.id == id } }
                    return nil
                }()
                if let ch, let key = ch.componentKey, !ch.parameters.isEmpty {
                    let norm = AssistantSoundApplier.normalized(wanted)
                    let exact = ch.parameters.filter { $0.name == wanted }
                    let loose = ch.parameters.filter { AssistantSoundApplier.normalized($0.name) == norm }
                    if exact.count > 1 || (exact.isEmpty && loose.count > 1) {
                        r.fail("\(path).parameter", "several parameters of \"\(ch.name)\" are called \"\(wanted)\"; use \"controller\" instead")
                    } else if let p = exact.first ?? loose.first {
                        lane.ccParameter = ParameterRef(address: p.address, name: p.name, component: key)
                        lane.ccLabel = String(p.name.prefix(12))
                    } else {
                        r.fail("\(path).parameter", "\"\(wanted)\" is not one of the parameters listed for \"\(ch.name)\"")
                    }
                } else {
                    r.fail("\(path).parameter", "only for an instrument channel whose instrument is already loaded and keeps its instrument and preset in this recipe; use \"controller\" instead")
                }
            } else {
                lane.ccNumber = r.int(o, "controller", path, range: 0...127) ?? 74
                lane.ccLabel = "CC\(lane.ccNumber)"
            }
            if let values = o["values"] as? [Any] {
                if values.count != steps { r.fail("\(path).values", "\(values.count) values, expected \(steps) (one per step)") }
                for (i, v) in values.prefix(64).enumerated() {
                    if let n = exactInt(v), (0...127).contains(n) {
                        lane.ccValues[i] = n
                    } else { r.fail("\(path).values[\(i)]", "expected 0…127") }
                }
            } else { r.fail("\(path).values", "expected a list of \(steps) numbers 0…127") }
            return td
        }

        // Skala
        if let raw = o["scale"] {
            if let s = r.object(raw, "\(path).scale") {
                r.keys(s, allowed: ["root", "mode"], "\(path).scale")
                let root = (r.string(s, "root", "\(path).scale", required: true)).flatMap { noteNumber("\($0)0").map { $0 % 12 } }
                let mode = r.string(s, "mode", "\(path).scale", required: true).flatMap { scaleKeys.firstIndex(of: $0) }
                if root == nil { r.fail("\(path).scale.root", "expected C, C#, Db … B") }
                if mode == nil { r.fail("\(path).scale.mode", "one of \(scaleKeys.joined(separator: ", "))") }
                if let root, let mode { td.scaleRoot = root; td.scaleIndex = mode }
            }
        }

        // Grundwerte der Treffer
        let stepSixteenths = lane.stepSixteenths
        var baseNotes = [60]
        if let raw = o["note"] {
            if let n = noteNumber(raw) { baseNotes = [n] } else { r.fail("\(path).note", "expected a MIDI note 0…127 or a name like \"C2\"") }
        } else if isDrum { baseNotes = [36] }
        let velocity = r.int(o, "velocity", path, range: 1...127, default: 100) ?? 100
        // Gefühl (v1.20.324, „die KI als guter Drummer“): leise Zwischenschläge, Lage der ganzen Spur, Humanize.
        let ghost = r.int(o, "ghost", path, range: 1...127, default: 35) ?? 35
        if o["offsetMs"] != nil, let ms = r.number(o, "offsetMs", path, range: -TrackData.maxTimingOffset * 1000...TrackData.maxTimingOffset * 1000) {
            td.timingOffset = ms / 1000
        }
        let hms = r.number(o, "humanizeMs", path, range: 0...Humanize.maxTime * 1000, default: 0) ?? 0
        let hvel = r.int(o, "humanizeVelocity", path, range: 0...Humanize.maxVelocity, default: 0) ?? 0
        td.humanize = Humanize(time: hms / 1000, velocity: hvel).clamped
        var gate = 0.5
        if let text = r.string(o, "gate", path) {
            if let g = gateSteps(text, stepSixteenths: stepSixteenths) { gate = g } else { r.fail("\(path).gate", gateHint(stepSixteenths)) }
        }
        func hit(_ i: Int, velocity v: Int) {
            lane.steps[i].isActive = true; lane.steps[i].notes = baseNotes
            lane.steps[i].velocity = v; lane.steps[i].gate = gate
        }

        let patternIndex = Int(path.split(separator: "]").first?.split(separator: "[").last ?? "") ?? 0
        /// Schläge einer Phrase aus "hits", "on"/"accents"/"ghosts" und "events" in die Steps offset ..< offset + count.
        func content(_ o: [String: Any], offset: Int, count steps: Int, path: String) {
            // hits: ein Zeichen je Step
            if let hits = r.string(o, "hits", path) {
                var chars = Array(hits.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "|", with: ""))
                // Eindeutige Zählfehler behebt FoF selbst (v1.20.83, Stephan: „es braucht … ein Tool,
                // das es zur korrekten Bearbeitung zwingt“): überzählige Pausen am Ende fallen weg,
                // fehlen höchstens zwei Schritte am Ende, kommen Pausen dazu. Alles andere geht zurück.
                if chars.count > steps, chars[steps...].allSatisfy({ $0 == "." }) {
                    r.corrections.append(RecipeCorrection(track: name, pattern: patternIndex, wrote: chars.count, steps: steps, kind: .trimmedRests))
                    chars = Array(chars[..<steps])
                } else if chars.count < steps, steps - chars.count <= 2, !chars.isEmpty {
                    r.corrections.append(RecipeCorrection(track: name, pattern: patternIndex, wrote: chars.count, steps: steps, kind: .paddedRests))
                    chars += Array(repeating: ".", count: steps - chars.count)
                }
                if chars.count != steps {
                    // Gruppiert zurückmelden (v1.20.82): so sieht das Modell, wo es sich verzählt hat.
                    // Die eigenen Gruppen der KI mit ihren Größen; ohne Gruppen in Vierern.
                    let own = hits.split(whereSeparator: { $0 == " " || $0 == "|" }).map(String.init)
                    let groups = own.count > 1 ? own
                        : stride(from: 0, to: chars.count, by: 4).map { String(chars[$0..<min($0 + 4, chars.count)]) }
                    let sizes = groups.map { "\($0.count)" }.joined(separator: "+")
                    r.fail("\(path).hits", "\(chars.count) characters, expected \(steps) (one per step; spaces and | are ignored). You wrote \"\(groups.joined(separator: " "))\" = \(sizes) = \(chars.count); the groups must add up to \(steps)")
                }
                for (k, c) in chars.prefix(steps).enumerated() {
                    let i = offset + k
                    switch c {
                    case "x": hit(i, velocity: velocity)
                    case "X": hit(i, velocity: 127)
                    case "g": hit(i, velocity: ghost)
                    case ".": break
                    case "-":
                        if i == 0 || !lane.steps[i - 1].isActive { r.fail("\(path).hits", "\"-\" at step \(k + 1) holds nothing: it must follow a hit or another \"-\"") }
                        lane.steps[i].isActive = true; lane.steps[i].isHold = true
                    default: r.fail("\(path).hits", "\"\(c)\" at step \(k + 1): use x (hit), X (accent), g (ghost note), - (hold the previous note), . (rest)")
                    }
                }
            }

            // on/accents/ghosts: Schläge als Stepnummern, ohne Zeichen zu zählen (v1.20.83).
            if o["on"] != nil || o["accents"] != nil || o["ghosts"] != nil {
                if o["hits"] != nil { r.fail(path, "use either \"hits\" or \"on\", not both") }
                func numbers(_ key: String) -> [Int] {
                    guard let raw = o[key] else { return [] }
                    guard let list = raw as? [Any] else { r.fail("\(path).\(key)", "expected a list of step numbers 1…\(steps)"); return [] }
                    var out: [Int] = []
                    for v in list.prefix(64) {
                        guard let n = RecipeCompiler.exactInt(v), (1...steps).contains(n) else {
                            r.fail("\(path).\(key)", "\(v) is not a step number 1…\(steps)"); continue
                        }
                        if out.contains(n) { r.fail("\(path).\(key)", "step \(n) appears twice") } else { out.append(n) }
                    }
                    return out
                }
                let on = numbers("on"), accents = numbers("accents"), ghosts = numbers("ghosts")
                for n in accents where !on.contains(n) && o["on"] != nil {
                    r.fail("\(path).accents", "step \(n) is not in \"on\"")
                }
                for n in ghosts where accents.contains(n) { r.fail("\(path).ghosts", "step \(n) is also an accent") }
                for n in Set(on).union(accents) { hit(offset + n - 1, velocity: accents.contains(n) ? 127 : velocity) }
                for n in ghosts { hit(offset + n - 1, velocity: ghost) }
            }

            // events: einzelne Steps mit eigenen Werten
            if let raw = o["events"] {
                guard let events = raw as? [Any] else { r.fail("\(path).events", "expected a list"); return }
                if events.count > steps { r.fail("\(path).events", "\(events.count) events, at most one per step (\(steps))") }
                var seenSteps = Set<Int>()
                for (ei, rawEvent) in events.prefix(64).enumerated() {
                    let ep = "\(path).events[\(ei)]"
                    guard let e = r.object(rawEvent, ep) else { continue }
                    r.keys(e, allowed: ["step", "notes", "velocity", "gate", "probability", "ratchet", "nudge"], ep)
                    guard let s = r.int(e, "step", ep, range: 1...steps) else { continue }
                    guard seenSteps.insert(s).inserted else { r.fail("\(ep).step", "step \(s) already has an event; write a chord as one event with several notes"); continue }
                    let i = offset + s - 1
                    var notes = baseNotes
                    if let rawNotes = e["notes"] {
                        let list = (rawNotes as? [Any]) ?? [rawNotes]
                        let parsed = list.map(noteNumber)
                        let valid = parsed.compactMap { $0 }
                        if list.isEmpty || list.count > 8 || valid.count != list.count {
                            r.fail("\(ep).notes", "1…8 MIDI notes 0…127 or names like \"A2\"")
                        } else if Set(valid).count != valid.count {
                            r.fail("\(ep).notes", "the same note twice")
                        } else { notes = valid.sorted() }
                    }
                    lane.steps[i].isActive = true; lane.steps[i].isHold = false
                    lane.steps[i].notes = notes
                    lane.steps[i].velocity = r.int(e, "velocity", ep, range: 1...127, default: velocity) ?? velocity
                    lane.steps[i].gate = gate
                    if let text = r.string(e, "gate", ep) {
                        if let g = gateSteps(text, stepSixteenths: stepSixteenths) { lane.steps[i].gate = g } else { r.fail("\(ep).gate", gateHint(stepSixteenths)) }
                    }
                    lane.steps[i].probability = (r.number(e, "probability", ep, range: 0...100, default: 100) ?? 100) / 100
                    // Nudge in Prozent des Steps: − früher, + später (v1.20.324).
                    lane.steps[i].nudge = (r.number(e, "nudge", ep, range: -Step.maxNudge * 100...Step.maxNudge * 100, default: 0) ?? 0) / 100
                    if let n = r.int(e, "ratchet", ep, range: 1...4, default: 1) {
                        if let rc = RatchetCount(rawValue: n) { lane.steps[i].ratchet = rc } else { r.fail("\(ep).ratchet", "1, 2 or 4") }
                    }
                }
            }
        }
        content(o, offset: 0, count: steps, path: path)
        // Wiederholungen: frische Steps (eigene Identität) mit den Werten der ersten Phrase.
        for k in 1..<repeatCount {
            for i in 0..<steps {
                var c = lane.steps[i]; c.id = UUID()
                lane.steps[k * steps + i] = c
            }
        }
        if let raw = o["variations"] {
            if repeatCount < 2 { r.fail("\(path).variations", "only with \"repeat\" of 2 or more") }
            else if let list = raw as? [Any] {
                var seen = Set<Int>()
                for (vi, rawVar) in list.prefix(64).enumerated() {
                    let vp = "\(path).variations[\(vi)]"
                    guard let v = r.object(rawVar, vp) else { continue }
                    r.keys(v, allowed: ["bar", "hits", "on", "accents", "ghosts", "events"], vp)
                    guard let bar = r.int(v, "bar", vp, range: 1...repeatCount) else { continue }
                    guard seen.insert(bar).inserted else { r.fail("\(vp).bar", "repeat \(bar) already has a variation"); continue }
                    if v["hits"] == nil, v["on"] == nil, v["events"] == nil {
                        r.fail(vp, "give it \"hits\", \"on\" or \"events\" (only rests = the track pauses in this repeat)")
                    }
                    let offset = (bar - 1) * steps
                    for i in offset..<offset + steps { lane.steps[i] = Step() }
                    content(v, offset: offset, count: steps, path: vp)
                }
            } else { r.fail("\(path).variations", "expected a list like [{\"bar\": 4, \"hits\": \"…\"}]") }
        }
        // Nur Pausen sind erlaubt, wenn sie ausdrücklich in "hits" stehen: eine Spur setzt im Break
        // aus (v1.20.82). Ohne "hits" und "events" bleibt es ein Fehler.
        if !lane.steps.prefix(steps).contains(where: { $0.isActive && !$0.isHold }), o["hits"] == nil, o["on"] == nil {
            r.fail(path, "the track plays nothing: give it \"hits\" or \"events\" (only rests in \"hits\" = the track pauses here)")
        }
        return td
    }

    /// "output" und "midiChannel" einer Spur.
    private static func applyOutput(_ o: [String: Any], to td: TrackData, path: String, isDrum: Bool,
                                    context: AssistantContext, reader r: Reader) {
        let output = r.string(o, "output", path, required: true) ?? "midi"
        if output == "midi" {
            td.output = .midi
            td.midiChannel = r.int(o, "midiChannel", path, range: 1...16, default: isDrum ? 10 : 1) ?? 1
        } else {
            let matches = context.channels.filter { $0.name == output }
            if matches.count == 1 {
                td.output = .instrument(matches[0].id)
                if o["midiChannel"] != nil { r.fail("\(path).midiChannel", "only for \"output\": \"midi\"; an instrument channel always plays channel 1") }
            } else if matches.isEmpty {
                r.fail("\(path).output", "\"\(output)\" is neither \"midi\" nor one of the instrument channels listed")
            } else {
                r.fail("\(path).output", "several instrument channels are called \"\(output)\"; use \"midi\" or another channel")
            }
        }
    }

    /// Groove aus der Bibliothek (v1.20.327): eine Rezeptzeile wird zu den Spuren Kick, Snare, Hat, Toms, Ride, Crash
    /// mit dem Spiel eines echten Drummers (Anschläge, Timing als Nudge, Wirbel als Ratchet).
    private static func grooveTracks(_ o: [String: Any], path: String, firstIndex: Int, meter: TimeSignature,
                                     context: AssistantContext, reader r: Reader) -> [TrackData] {
        r.keys(o, allowed: ["type", "output", "midiChannel", "style", "tempo", "variant", "cymbal", "feel", "bars", "fill",
                            "crash", "parts"], path)
        let meterText = "\(meter.numerator)/\(meter.denominator)"
        let style = r.string(o, "style", path, required: true) ?? ""
        let tempo = r.number(o, "tempo", path, range: 20...300, default: 100) ?? 100
        let variant = r.int(o, "variant", path, range: 1...999, default: 1) ?? 1
        var cymbal: String?
        if let c = r.string(o, "cymbal", path) {
            if ["hat", "ride"].contains(c) { cymbal = c } else { r.fail("\(path).cymbal", "\"hat\" or \"ride\"") }
        }
        var shuffle: Bool?
        if let f = r.string(o, "feel", path) {
            if f == "straight" { shuffle = false } else if f == "shuffle" { shuffle = true } else { r.fail("\(path).feel", "\"straight\" or \"shuffle\"") }
        }
        let bars = r.int(o, "bars", path, range: 1...4, default: 2) ?? 2
        var crash = false
        if let raw = o["crash"] {
            if RecipeCompiler.isBoolean(raw), let b = raw as? Bool { crash = b } else { r.fail("\(path).crash", "true or false") }
        }
        var parts = GrooveLibrary.trackOrder
        if let raw = o["parts"] {
            let list = (raw as? [Any])?.compactMap { $0 as? String } ?? []
            let wrong = list.filter { !GrooveLibrary.trackOrder.contains($0) }
            if list.isEmpty || !wrong.isEmpty || (raw as? [Any])?.count != list.count {
                r.fail("\(path).parts", "a list of track names from \(GrooveLibrary.trackOrder.joined(separator: ", "))")
            } else { parts = GrooveLibrary.trackOrder.filter(list.contains) }
        }
        func explain(_ e: GrooveLibrary.PickError, _ key: String, _ style: String) {
            switch e {
            case .unknownStyle: r.fail("\(path).\(key)", "\"\(style)\" is not one of \(GrooveLibrary.styles.joined(separator: ", "))")
            case .noMatch(let why): r.fail(path, "no groove matches: \(why)")
            case .variantTooHigh(let n): r.fail("\(path).\(key == "style" ? "variant" : "fill.variant")", "only \(n) matching grooves; write 1…\(n)")
            }
        }
        // Aufnahme in der Taktart des Patterns, sonst Baukasten aus einem geraden 4/4-Groove (v1.20.328).
        let native = meterText == "4/4" || GrooveLibrary.all.contains { $0.style == style && $0.kind == "beat" && $0.meter == meterText }
        if !native, shuffle == true {
            r.fail("\(path).feel", "\"shuffle\" needs a \(meterText) recording of \(style); built \(meterText) grooves are straight"); return []
        }
        let groove: Groove
        switch GrooveLibrary.pick(style: style, kind: "beat", meter: native ? meterText : "4/4", tempo: tempo, cymbal: cymbal,
                                  shuffle: native ? shuffle : false, variant: variant) {
        case .success(let g): groove = g
        case .failure(let e): explain(e, "style", style); return []
        }
        var fill: Groove?
        if let raw = o["fill"] {
            if bars < 2 { r.fail("\(path).fill", "a fill replaces the last bar: write \"bars\": 2 or more") }
            else if let f = r.object(raw, "\(path).fill") {
                r.keys(f, allowed: ["variant", "style"], "\(path).fill")
                let fs = r.string(f, "style", "\(path).fill") ?? style
                let fv = r.int(f, "variant", "\(path).fill", range: 1...999, default: 1) ?? 1
                // Fills gibt es nur in 4/4; in anderen Taktarten zählt ihr Ende (gerades Raster).
                switch GrooveLibrary.pick(style: fs, kind: "fill", meter: "4/4", tempo: tempo, cymbal: nil,
                                          shuffle: meterText == "4/4" ? nil : false, variant: fv) {
                case .success(let g): fill = g
                case .failure(let e): explain(e, "fill.style", fs)
                }
            }
        }
        // Steps je Takt: Aufnahme wie aufgenommen, gebaute Takte in Sechzehnteln.
        let grid = native ? groove.grid : meter.sixteenthsPerBar
        let unit = native ? groove.unit : 16
        let steps = bars * grid
        if steps > 64 { r.fail("\(path).bars", "\(bars) bars of \(grid) steps = \(steps), at most 64 steps: write \"bars\": 1…\(max(1, 64 / grid))"); return [] }
        typealias Placed = GrooveLibrary.Placed
        let sourceBars = GrooveLibrary.bars(of: groove)
        var barsOut: [[String: [Int: Placed]]] = (0..<bars).map { b in
            let src = sourceBars[b % sourceBars.count]
            return native ? src : GrooveLibrary.assembleBar(src, meter: meter)
        }
        if let fill, let lastBar = barsOut.last {
            if native && meterText == "4/4" {
                // Gleiche Taktart: der ganze Fill-Takt, auf das Raster des Grooves umgerechnet (Raster können abweichen).
                var bar: [String: [Int: Placed]] = [:]
                for (name, hits) in GrooveLibrary.bars(of: fill).last ?? [:] {
                    for (i, h) in hits {
                        let pos = (Double(i) + Double(h.nudge) / 100) / Double(fill.grid) * Double(grid)
                        let step = min(grid - 1, max(0, Int(pos.rounded())))
                        let nudge = max(-50, min(50, Int(((pos - Double(step)) * 100).rounded())))
                        if let old = bar[name]?[step], old.velocity >= h.velocity { continue }
                        bar[name, default: [:]][step] = Placed(notes: h.notes, velocity: h.velocity, nudge: nudge, ratchet: h.ratchet)
                    }
                }
                barsOut[bars - 1] = bar
            } else if unit == 16, fill.unit == 16 {
                barsOut[bars - 1] = GrooveLibrary.tail(of: fill, length: grid, lead: lastBar)
            } else {
                r.fail("\(path).fill", "fills fit only straight sixteenth grooves in \(meterText)")
            }
        }
        var placed: [String: [Int: Placed]] = [:]
        for (b, bar) in barsOut.enumerated() {
            for (name, hits) in bar { for (i, h) in hits where i < grid { placed[name, default: [:]][b * grid + i] = h } }
        }
        if crash, placed["Crash"]?[0] == nil {
            placed["Crash", default: [:]][0] = Placed(notes: [49], velocity: 112, nudge: 0, ratchet: 1)
        }
        let length = stepLength("1/\(unit)") ?? (1, 1)
        let template = TrackData(name: "Groove")          // Ausgabe einmal prüfen, für alle Spuren gleich
        applyOutput(o, to: template, path: path, isDrum: true, context: context, reader: r)
        var out: [TrackData] = []
        for name in parts {
            guard let m = placed[name], !m.isEmpty else { continue }
            let lane = LaneData(stepCount: steps, kind: .step)
            lane.stepLengthNumerator = length.num; lane.stepLengthDenominator = length.den
            let td = TrackData(name: name, stepCount: steps, midiChannel: 1, colorIndex: (firstIndex + out.count) % 16, lane: lane)
            td.isDrum = true
            td.output = template.output; td.midiChannel = template.midiChannel
            for (i, h) in m where i < steps {
                lane.steps[i].isActive = true
                lane.steps[i].notes = Array(Set(h.notes)).sorted()
                lane.steps[i].velocity = h.velocity
                lane.steps[i].gate = 0.5
                lane.steps[i].nudge = Double(h.nudge) / 100
                lane.steps[i].ratchet = RatchetCount(rawValue: h.ratchet) ?? .x1
            }
            out.append(td)
        }
        if out.isEmpty { r.fail(path, "the chosen parts play nothing in this groove") }
        return out
    }

    /// Gate als Notenwert → Vielfaches eines Steps (Modellgrenze 0,001 … 8 Steps).
    static func gateSteps(_ text: String, stepSixteenths: Double) -> Double? {
        guard let s = sixteenths(text) else { return nil }
        let g = s / max(stepSixteenths, 1e-9)
        return (0.001...8).contains(g) ? g : nil
    }

    private static func gateHint(_ stepSixteenths: Double) -> String {
        let longest = 8 * stepSixteenths
        return "expected a note value like \"1/32\", \"1/16\", \"1/8\", at most 8 steps of this track (\(longest == longest.rounded() ? String(Int(longest)) : String(longest))/16)"
    }

    private static func song(_ raw: Any, patternCount: Int, reader r: Reader) -> Song? {
        guard let list = raw as? [Any] else { r.fail("root.song", "expected a list of scenes"); return nil }
        if !(1...Song.maxScenes).contains(list.count) { r.fail("root.song", "1…\(Song.maxScenes) scenes") }
        var song = Song(); song.enabled = true; song.loops = true
        for (i, rawScene) in list.prefix(Song.maxScenes).enumerated() {
            let p = "root.song[\(i)]"
            guard let o = r.object(rawScene, p) else { continue }
            r.keys(o, allowed: ["pattern", "bars"], p)
            let pattern = r.int(o, "pattern", p, range: 1...max(1, patternCount))
            let bars = r.int(o, "bars", p, range: SongScene.barRange)
            if let pattern, let bars { song.scenes.append(SongScene(pattern: pattern - 1, bars: bars)) }
        }
        return song
    }
}

/// Fehler eines Rezepts, je einer mit Pfad.
struct RecipeProblems: Error, Equatable {
    let lines: [String]
    init(_ lines: [String]) { self.lines = lines }
}
