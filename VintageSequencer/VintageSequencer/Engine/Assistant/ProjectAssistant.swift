import Foundation

// MARK: - ProjectAssistant (v1.20.54, KI-Assistent)
//
// Kern wie in Planarium (`PatchAssistant`): ein Wunsch in Alltagssprache wird zur Anfrage an
// ein Sprachmodell; die Antwort wird streng gelesen, vom Rezept-Compiler gebaut, durch den
// strikten Decoder des Projektformats geprüft und als Vorschlag eingefroren. Hier wird nichts
// gesendet, geladen oder gespielt.

enum ProjectAssistant {
    /// Steigt, wenn Anleitung, Beispiele oder Antwortregeln sich ändern.
    static let guideVersion = 14
    /// Anfragen je Wunsch (die erste plus Reparaturen).
    static let maximumRequests = 3
    static let maximumAnswerBytes = 256 * 1024
    static let maximumWishCharacters = 4000
    static let maximumNotesCharacters = 2000

    // MARK: Anfrage

    /// Die erste Anfrage: Regeln, Projekt, Wunsch, Anleitung, Beispiele.
    static let maximumInstalledListed = 200

    /// `previous`: das letzte Rezept dieses Gesprächs (v1.20.70); die KI ändert es, wenn der Wunsch darauf aufbaut.
    /// `plan`: der vereinbarte Plan (v1.20.92), `step`: Aufgabe eines Bauschritts (Pattern für Pattern).
    static func request(wish: String, context: AssistantContext, target: AssistantTarget,
                        previous: Data? = nil, plan: String? = nil, step: String? = nil) -> Result<String, RecipeProblems> {
        let wish = wish.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wish.isEmpty, wish.count <= maximumWishCharacters else {
            return .failure(RecipeProblems(["wish"]))
        }
        let channels = context.channels.isEmpty
            ? (context.installed.isEmpty ? "(none — every track uses \"output\": \"midi\")"
                                         : "(none — create the channels you need with \"instruments\", or use \"output\": \"midi\")")
            : context.channels.map { c in
                var line = "- \"\(c.name)\"" + (c.plugin.map { ": \($0)" } ?? ": no instrument loaded yet") + (c.drumKit ? " (drum kit)" : "")
                if !c.presets.isEmpty { line += "\n  factory presets: " + c.presets.map { "\"\($0)\"" }.joined(separator: ", ") }
                if !c.parameters.isEmpty { line += "\n  parameters: " + c.parameters.map { "\"\($0.name)\"" }.joined(separator: ", ") }
                if !c.effects.isEmpty { line += "\n  effects: " + c.effects.joined(separator: ", ") }
                if !c.sends.isEmpty {
                    line += "\n  sends: " + c.sends.map { "\"\($0.busName)\" \(Int($0.decibels.rounded())) dB" + ($0.pre ? " pre" : "") }.joined(separator: ", ")
                }
                return line
            }.joined(separator: "\n")
        let busses = context.busses.isEmpty
            ? "(none — create one with \"busses\" when several channels should share a reverb or delay)"
            : context.busses.map { b in
                "- \"\(b.name)\"" + (b.effects.isEmpty ? ": no effects" : ": " + b.effects.joined(separator: ", "))
            }.joined(separator: "\n")
        let installed = context.installed.isEmpty
            ? "(none — leave out \"instruments\")"
            : context.installed.prefix(maximumInstalledListed).map { "- \($0.label)" }.joined(separator: "\n")
        let room = "At most \(context.freeChannels) new instrument channels can be added."
        let installedFX = context.installedEffects.isEmpty
            ? "(none)"
            : context.installedEffects.prefix(maximumInstalledListed).map { "- \($0.label)" }.joined(separator: "\n")
        let catalog = context.catalog.isEmpty ? "" : "\n\nSounds from the user's sound catalog that fit the wish (load one with \"sound\" and the plugin named here):\n"
            + context.catalog.map { p in
                let label = context.installed.first { $0.ref.componentKey == p.sound.componentKey }?.label ?? p.sound.synth
                var t = "- \"\(p.sound.name)\" — plugin \(label)"
                let about = p.sound.groups + p.sound.traits
                if !about.isEmpty { t += " (" + about.joined(separator: ", ") + ")" }
                return t
            }.joined(separator: "\n")
        let trimmedNotes = String(context.notes.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maximumNotesCharacters))
        var notes = trimmedNotes.isEmpty ? "" : "\n\nNotes from the user about the instruments and sounds (follow them):\n" + trimmedNotes
        if !context.drums.isEmpty { notes += "\n\nDrums (the user's choice, follow it):\n" + context.drums }
        let earlier = previous.flatMap { String(data: $0, encoding: .utf8) }.map {
            """

            Your previous recipe in this conversation (change it if the wish builds on it, otherwise start fresh):
            ```json
            \($0)
            ```
            """
        } ?? ""
        let task: String
        switch target {
        case .newProject:
            task = """
            Write a complete new project: "tempo" (and optionally "swing"), 1–16 patterns and optionally a "song".
            The new project keeps only the instrument channels listed below (it may be none); load every other
            instrument it needs into a new channel with "instruments", chosen for this music. Keep the same track
            order in every pattern: track n of each pattern is the same row of the sequencer.
            """
        case .extendPattern(let slot):
            let name = Pattern.slotNames[max(0, min(Pattern.slotNames.count - 1, slot))]
            task = """
            EXTEND pattern \(name) of the open project (\(context.defaultMeter(for: target).label), \(format(context.tempo)) BPM). Its tracks
            are listed below. Write exactly ONE pattern that contains ONLY the tracks to add or to change:
            - a track with a new name is added;
            - a track with the same name as an existing track replaces that track;
            - every existing track you do not write stays exactly as it is — do not repeat unchanged tracks.
            To delete existing tracks, list their names in a top-level "remove": ["Name"]. Leave out "tempo", "swing",
            "song", "timeSignature" and "grouping"; the new tracks fit the existing ones (same meter, matching lengths).

            Existing tracks of pattern \(name) (recipe form, for reading only):
            ```json
            \(context.existing?.recipe ?? "[]")
            ```
            """
        case .pattern(let slot):
            let name = Pattern.slotNames[max(0, min(Pattern.slotNames.count - 1, slot))]
            task = """
            Write exactly ONE pattern. It replaces pattern \(name) of the open project, which plays at \(format(context.tempo)) BPM;
            pattern \(name) is in \(context.defaultMeter(for: target).label) unless you set "timeSignature". Leave out "tempo", "swing" and "song".
            """
        }
        let text = """
        You write one recipe for FIRSTofFIFTH (recipe version \(RecipeCompiler.version)), a polyrhythmic MIDI step sequencer for
        macOS. Each track has its own number of steps and its own step length; tracks of different lengths run against
        each other. Tracks play external MIDI or an instrument channel of the project.

        Rules for your answer:
        - Answer with exactly one JSON object: the recipe, "version": \(RecipeCompiler.version). Either the object alone or the
          object in exactly one ```json code block (text outside that block is ignored). No other code blocks, no
          comments inside the JSON, no key twice in one object.
        - Use only the keys of the guide. Unknown keys are refused.
        - For "output" use "midi", exactly one of the instrument channel names listed below, or a channel you create
          in "instruments".
        - "instruments" loads installed AU instruments into channels and sets their sound. Use only instruments from the
          installed list, written exactly as listed.
        - FIRSTofFIFTH checks the structure; it does not listen. Do not claim that something sounds a certain way.

        Your task:
        \(task)

        Instrument channels of the open project:
        \(channels)

        Bus channels of the open project (targets of "sends"; they stay in a new project too):
        \(busses)

        Installed AU instruments (\(room)):
        \(installed)

        Installed AU effects:
        \(installedFX)\(catalog)\(notes)
        \(earlier)

        The wish (in the user's words):
        \(wish)\(plan.map { "\n\nThe agreed plan (follow it: patterns, track names, instruments, sounds, chords):\n```json\n\($0)\n```" } ?? "")\(step.map { "\n\nThis request: " + $0 } ?? "")

        ===== Guide (guide version \(guideVersion)) =====
        \(AssistantGuide.text)
        \(context.installed.contains { CardinalCatalog.isCardinalSynth($0.ref) } ? CardinalCatalog.guideText + "\n" : "")===== Example recipes =====
        \(AssistantGuide.examples.map { "```json\n\($0)\n```" }.joined(separator: "\n"))
        """
        return .success(text)
    }

    private static func format(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }

    /// Rückfrage nach einer Ablehnung: nur die Fehler des Rezepts.
    static func repairRequest(problems: [String]) -> String {
        """
        FIRSTofFIFTH refused your recipe. Fix exactly these problems and answer again with the complete recipe
        (one JSON object, same rules as before):
        \(problems.map { "- " + $0 }.joined(separator: "\n"))
        """
    }

    // MARK: Antwort lesen

    enum AnswerError: Error, Equatable, Sendable { case empty, tooLarge, noJSON, severalBlocks, notAnObject }

    /// Genau ein JSON-Objekt: die ganze Antwort oder der Inhalt genau eines Codeblocks.
    /// Kein Suchen nach Klammern, keine Reparatur.
    static func recipeData(fromAnswer answer: String) throws -> Data {
        guard answer.utf8.count <= maximumAnswerBytes else { throw AnswerError.tooLarge }
        let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw AnswerError.empty }
        let candidate: String
        if text.hasPrefix("{") {
            candidate = text
        } else {
            let parts = text.components(separatedBy: "```")
            guard parts.count >= 3 else { throw AnswerError.noJSON }
            guard parts.count == 3 else { throw AnswerError.severalBlocks }
            var body = parts[1]
            if let newline = body.firstIndex(of: "\n") {
                let info = body[..<newline].trimmingCharacters(in: .whitespaces)
                guard info.isEmpty || info.lowercased() == "json" else { throw AnswerError.noJSON }
                body = String(body[body.index(after: newline)...])
            }
            candidate = body.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard candidate.hasPrefix("{"), candidate.hasSuffix("}") else { throw AnswerError.notAnObject }
        guard let object = try? JSONSerialization.jsonObject(with: Data(candidate.utf8)), object is [String: Any] else {
            throw AnswerError.notAnObject
        }
        return Data(candidate.utf8)
    }

    // MARK: Vorschlag

    /// Geprüfter Vorschlag, eingefroren. Übernommen werden genau diese Bytes.
    struct Proposal {
        let name: String
        let target: AssistantTarget
        /// Neues Projekt: `PresetFile` ohne Instrumente; Pattern: ein `Pattern`.
        let data: Data
        let preview: AssistantPreview
        /// Wogegen geprüft wurde (`AssistantContext.fingerprint(for:)`).
        let fingerprint: String
        let recipe: Data
        /// Kanalbelegungen und Klang (v1.20.70), beim Übernehmen angewandt.
        var instruments: [AssistantInstrumentPlan] = []
        /// Erweitern: zu entfernende Spuren (v1.20.78).
        var removeTracks: [String] = []
        /// Von FoF selbst behobene Zählfehler (v1.20.83).
        var corrections: [RecipeCorrection] = []
        /// Neues Projekt: Kanäle, die bleiben (v1.20.91); nil = alle.
        var keepChannels: Set<UUID>?
        /// Busse und Sends (v1.20.160), beim Übernehmen angewandt.
        var routing = AssistantRouting()
    }

    enum Outcome {
        case proposal(Proposal)
        /// Vom Rezept verursacht: der Text darf an die KI zurück.
        case repair(problems: [String], request: String)
        /// Keine Rezeptantwort.
        case unreadable(AnswerError)
    }

    /// Antwort → Rezept-Compiler → Kodieren → strikter Decoder des Projektformats → Vorschlag.
    static func check(answer: String, context: AssistantContext, target: AssistantTarget,
                      arrangementMode: Bool = ArrangementSwitch.isOn) -> Outcome {
        let recipe: Data
        do { recipe = try recipeData(fromAnswer: answer) }
        catch let e as AnswerError { return .unreadable(e) }
        catch { return .unreadable(.noJSON) }
        func repair(_ p: [String]) -> Outcome { .repair(problems: p, request: repairRequest(problems: p)) }
        let compiled: CompiledRecipe
        switch RecipeCompiler.compile(recipe, context: context, target: target) {
        case .failure(let p): return repair(p.lines)
        case .success(let c): compiled = c
        }
        let data: Data
        switch target {
        case .newProject:
            // Mit Umschaltung (Codex 118 §.402): die Rezeptfolge über denselben Konverter wie Altdateien; ohne Folge ein
            // leeres Arrangement — keine erfundenen Clips.
            var arrangement: ArrangementModel?
            var song = compiled.song ?? Song()
            if arrangementMode {
                // Auch ohne Folge über den Konverter (Codex 128-5): Taktart des ersten Patterns, Modus wie bisher, keine
                // Clips oder Marker. Plätze wie beim Laden in der Projekttaktart aufgefüllt.
                let meter = compiled.patterns.first?.timeSignature ?? .common
                let fill = Array(Pattern.defaultSlots().dropFirst(compiled.patterns.count))
                for p in fill { p.timeSignature = meter }
                do {
                    arrangement = try ArrangementModel.convertLegacy(
                        song: song, patterns: compiled.patterns + fill, projectMeter: meter, contentEnd: 0).0
                } catch { return repair(["the song could not be placed on the timeline: \(error)"]) }
                song = Song(enabled: song.enabled)
            }
            guard let encoded = PresetManager().encode(bpm: compiled.tempo ?? context.tempo, swing: compiled.swing ?? 50,
                                                       patterns: compiled.patterns, song: song,
                                                       timeSignature: compiled.patterns.first?.timeSignature ?? .common,
                                                       switchOnBar: true, arrangement: arrangement)
            else { return repair(["the recipe could not be encoded"]) }
            // Derselbe strikte Decoder wie beim Öffnen einer Datei.
            switch PresetManager().decode(encoded) {
            case .success(.modern): data = encoded
            case .success(.legacy): return repair(["the recipe did not build a project"])
            case .failure(let e): return repair([PresetManager.describe(e)])
            }
        case .pattern, .extendPattern:
            guard let p = compiled.patterns.first, let encoded = try? JSONEncoder().encode(p) else {
                return repair(["the recipe could not be encoded"])
            }
            do { _ = try JSONDecoder().decode(Pattern.self, from: encoded) }
            catch { return repair([PresetManager.describe(error)]) }
            data = encoded
        }
        let name = compiled.name.isEmpty ? "Assistant" : compiled.name
        return .proposal(Proposal(name: name, target: target, data: data,
                                  preview: AssistantPreview(compiled, context: context),
                                  fingerprint: context.fingerprint(for: target), recipe: recipe,
                                  instruments: compiled.instruments, removeTracks: compiled.removeTracks,
                                  corrections: compiled.corrections, routing: compiled.routing))
    }
}

// MARK: - Vorschau

/// Was die Vorschau zeigt: Patterns, Spuren, Steps — aus demselben Bau wie die Daten.
struct AssistantPreview: Equatable {
    enum Cell: Equatable { case rest, hit(velocity: Int), hold, value(Int) }
    struct Track: Equatable {
        let name: String
        let output: String
        let detail: String
        let cells: [Cell]
        let colorIndex: Int
    }
    struct PatternView: Equatable {
        let title: String
        let tracks: [Track]
    }
    let tempo: Double?
    let swing: Double?
    let patterns: [PatternView]
    /// Song als Text („A×4 B×4“), nil ohne Song.
    let song: String?
    struct Instrument: Equatable {
        let channel: String
        let plugin: String
        let isNew: Bool
        let preset: String?
        /// Klang aus dem Katalog (v1.20.75).
        var sound: String? = nil
        /// Cardinal-Patch (v1.20.161): Module, Kabel, Stimmen, Erklärung.
        var cardinal: CardinalPatch? = nil
        let parameters: Int
        let effects: [String]
    }
    var instruments: [Instrument] = []
    /// Busse und Sends (v1.20.160).
    struct Bus: Equatable { let name: String; let isNew: Bool; let effects: [String]? }
    struct Send: Equatable { let from: String; let to: String; let decibels: Double; let pre: Bool }
    var busses: [Bus] = []
    var sends: [Send] = []

    init(_ c: CompiledRecipe, context: AssistantContext) {
        busses = c.routing.busses.map { Bus(name: $0.name, isNew: $0.isNew, effects: $0.effects == nil ? nil : $0.effectLabels) }
        sends = c.routing.sends.map { Send(from: $0.channel, to: $0.bus, decibels: $0.decibels, pre: $0.pre) }
        tempo = c.tempo
        swing = c.swing.map { ($0 - 50) * 4 }
        instruments = c.instruments.map {
            Instrument(channel: $0.channel, plugin: $0.pluginLabel, isNew: $0.isNew, preset: $0.sound.preset,
                       sound: $0.sound.catalogName, cardinal: $0.sound.cardinal,
                       parameters: $0.sound.parameters.count, effects: $0.effectLabels)
        }
        let names = Dictionary((context.channels.map { ($0.id, $0.name) }) + c.instruments.map { ($0.channelID, $0.channel) },
                               uniquingKeysWith: { a, _ in a })
        patterns = c.patterns.map { p in
            PatternView(title: "\(p.name) · \(p.timeSignature.label)", tracks: p.tracks.map { t in
                let out: String
                switch t.output {
                case .instrument(let id): out = names[id] ?? "?"
                case .midi, .audioLoop: out = "MIDI \(t.midiChannel)"
                }
                let f = TrackData.wholeFraction(num: t.lane.stepLengthNumerator, den: t.lane.stepLengthDenominator)
                let length = f.q == 1 ? "\(f.p)" : "\(f.p)/\(f.q)"
                let cells: [Cell]
                switch t.lane.kind {
                case .cc:
                    cells = t.lane.ccValues.prefix(t.lane.stepCount).map { .value($0) }
                case .step:
                    cells = t.lane.steps.prefix(t.lane.stepCount).map { s in
                        !s.isActive ? .rest : s.isHold ? .hold : .hit(velocity: s.velocity)
                    }
                case .midi:
                    cells = []      // KI-Rezepte bauen keine MIDI-Spuren
                }
                let kind = t.lane.kind == .cc ? "CC \(t.lane.ccNumber)" : t.isDrum ? "Drums" : "Notes"
                return Track(name: t.name, output: out, detail: "\(kind) · \(t.lane.stepCount) × \(length)",
                             cells: cells, colorIndex: t.colorIndex)
            })
        }
        song = c.song.map { s in
            s.scenes.map { "\(Pattern.slotNames[min($0.pattern, Pattern.slotNames.count - 1)])×\($0.bars)" }.joined(separator: " ")
        }
    }
}
