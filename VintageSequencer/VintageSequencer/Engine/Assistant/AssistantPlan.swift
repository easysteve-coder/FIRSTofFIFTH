import Foundation

// MARK: - Erst planen, dann bauen (v1.20.92)
//
// Stephan: „könnte man nicht auch erst mal mit dem das Vorgehen planen und dann schritt für schritt
// … umsetzen?“ Die KI schreibt zuerst einen kurzen Plan (Stil, Tempo, Patterns mit Akkorden, Ablauf,
// Spuren mit Instrument und Klangwunsch, Rückfragen). Der Plan ist klein, Stephan liest und ändert
// ihn im Chat. Danach baut die KI nach dem Plan: in einem Zug oder Pattern für Pattern; FoF setzt
// die Stücke zusammen und prüft jedes sofort. Rein: hier wird nichts gesendet.

struct AssistantPlan: Equatable, Sendable {
    struct PatternPlan: Equatable, Sendable {
        var name: String
        var bars: Int?
        var idea: String
        var chords: String
    }
    struct TrackPlan: Equatable, Sendable {
        var name: String
        var role: String
        var instrument: String
        var sound: String
        /// Patterns (1-basiert), in denen die Spur spielt; leer = alle.
        var patterns: [Int]
    }
    struct Scene: Equatable, Sendable { var pattern: Int; var bars: Int }

    var name: String = ""
    var style: String = ""
    var tempo: Double?
    var timeSignature: String = ""
    var swing: Double?
    var questions: [String] = []
    var patterns: [PatternPlan] = []
    var song: [Scene] = []
    var tracks: [TrackPlan] = []

    static let maximumPatterns = 16
    static let maximumTracks = 32

    // MARK: Lesen

    enum ReadError: Error, Equatable { case unreadable(ProjectAssistant.AnswerError), notAPlan }

    /// Ein JSON-Objekt wie beim Rezept; nachsichtig bei den Feldern (ein Plan wird nicht gebaut,
    /// nur gelesen und weitergegeben), streng nur bei der Grundform.
    static func read(_ answer: String) -> Result<AssistantPlan, ReadError> {
        let data: Data
        do { data = try ProjectAssistant.recipeData(fromAnswer: answer) }
        catch let e as ProjectAssistant.AnswerError { return .failure(.unreadable(e)) }
        catch { return .failure(.unreadable(.noJSON)) }
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .failure(.notAPlan) }
        func str(_ v: Any?) -> String { (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? (v as? NSNumber).map { "\($0)" } ?? "" }
        func num(_ v: Any?) -> Double? { (v as? NSNumber).map(\.doubleValue) ?? (v as? String).flatMap(Double.init) }
        var p = AssistantPlan()
        p.name = String(str(o["name"]).prefix(60))
        p.style = String(str(o["style"]).prefix(400))
        p.tempo = num(o["tempo"]).map { max(20, min(300, $0)) }
        p.timeSignature = str(o["timeSignature"])
        p.swing = num(o["swing"]).map { max(0, min(100, $0)) }
        p.questions = ((o["questions"] as? [Any]) ?? []).map(str).filter { !$0.isEmpty }.prefix(5).map { String($0.prefix(300)) }
        p.patterns = ((o["patterns"] as? [Any]) ?? []).compactMap { $0 as? [String: Any] }.prefix(maximumPatterns).enumerated().map { i, d in
            PatternPlan(name: String((str(d["name"]).isEmpty ? Pattern.slotNames[i] : str(d["name"])).prefix(40)),
                        bars: num(d["bars"]).map { max(1, min(64, Int($0))) },
                        idea: String(str(d["idea"]).prefix(400)), chords: String(str(d["chords"]).prefix(400)))
        }
        p.tracks = ((o["tracks"] as? [Any]) ?? []).compactMap { $0 as? [String: Any] }.prefix(maximumTracks).compactMap { d in
            let name = String(str(d["name"]).prefix(40))
            guard !name.isEmpty else { return nil }
            let pats = ((d["patterns"] as? [Any]) ?? []).compactMap(num).map(Int.init).filter { $0 >= 1 }
            return TrackPlan(name: name, role: String(str(d["role"]).prefix(60)), instrument: String(str(d["instrument"]).prefix(120)),
                             sound: String(str(d["sound"]).prefix(200)), patterns: pats)
        }
        p.song = ((o["song"] as? [Any]) ?? []).compactMap { $0 as? [String: Any] }.prefix(64).compactMap { d in
            guard let pat = num(d["pattern"]).map(Int.init), let bars = num(d["bars"]).map(Int.init),
                  pat >= 1, pat <= p.patterns.count else { return nil }
            return Scene(pattern: pat, bars: max(1, min(64, bars)))
        }
        // Ein Plan braucht wenigstens ein Pattern und eine Spur — oder Rückfragen.
        guard (!p.patterns.isEmpty && !p.tracks.isEmpty) || !p.questions.isEmpty else { return .failure(.notAPlan) }
        return .success(p)
    }

    // MARK: Weitergeben

    /// Der Plan als JSON für die Bauanfrage, mit Klangvorschlägen je Spur (ohne Rückfragen).
    func json(candidates: [String: [String]] = [:]) -> String {
        var o: [String: Any] = [:]
        if !name.isEmpty { o["name"] = name }
        if !style.isEmpty { o["style"] = style }
        if let tempo { o["tempo"] = tempo }
        if !timeSignature.isEmpty { o["timeSignature"] = timeSignature }
        if let swing { o["swing"] = swing }
        o["patterns"] = patterns.map { p -> [String: Any] in
            var d: [String: Any] = ["name": p.name, "idea": p.idea]
            if let b = p.bars { d["bars"] = b }
            if !p.chords.isEmpty { d["chords"] = p.chords }
            return d
        }
        if !song.isEmpty { o["song"] = song.map { ["pattern": $0.pattern, "bars": $0.bars] } }
        o["tracks"] = tracks.map { t -> [String: Any] in
            var d: [String: Any] = ["name": t.name, "role": t.role, "instrument": t.instrument]
            if !t.sound.isEmpty { d["sound"] = t.sound }
            if !t.patterns.isEmpty { d["patterns"] = t.patterns }
            if let c = candidates[t.name], !c.isEmpty { d["choose the sound from"] = c }
            return d
        }
        let data = (try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// Ablauf als Rezept-"song" (gültige Szenen) oder nil.
    var songRecipe: [[String: Int]]? {
        let s = song.filter { $0.pattern >= 1 && $0.pattern <= patterns.count }
        return s.isEmpty ? nil : s.map { ["pattern": $0.pattern, "bars": $0.bars] }
    }

    // MARK: Anfragen

    /// Die Planungsanfrage: kurz, ohne die ganze Rezeptanleitung (wenig Eingabe für lokale Modelle).
    static func request(wish: String, context: AssistantContext, catalogSynths: [String]) -> String {
        let channels = context.channels.isEmpty ? "(none — the new project creates its own channels)"
            : context.channels.map { "- \"\($0.name)\"" + ($0.plugin.map { ": \($0)" } ?? "") + ($0.drumKit ? " (drum kit)" : "") }.joined(separator: "\n")
        let installed = context.installed.isEmpty ? "(none — every track plays external MIDI)"
            : context.installed.prefix(ProjectAssistant.maximumInstalledListed).map { "- \($0.label)" }.joined(separator: "\n")
        let notes = context.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let catalog = catalogSynths.isEmpty ? "" : """


        The user's sound catalog knows the sounds of: \(catalogSynths.joined(separator: ", ")). For tracks on these
        instruments describe the wanted sound in "sound" in a few plain words (e.g. "warm round electric piano,
        soft attack"); FIRSTofFIFTH looks up matching sounds and offers them when the recipe is written.
        """
        return """
        You plan a piece of music for FIRSTofFIFTH, a polyrhythmic MIDI step sequencer for macOS. Do NOT write the
        recipe yet: first write a short plan. The user reads it, may answer your questions or change it, and only
        then the recipe is written from the plan.

        What FIRSTofFIFTH can do:
        - 1–16 patterns (A, B, C …), each with up to 32 tracks. A track loops on its own length: up to 64 steps,
          a step is a note value from 1/96 to eight whole notes (64 steps of 1/16 = 4 bars in 4/4, 16 steps of 1/4
          = 4 bars). Tracks of different lengths run against each other (polyrhythms).
        - Track types: notes (melody, bass, chords as events with several notes), drums (one drum sound per
          track is best), cc (a controller curve).
        - A song plays the patterns in order; "bars" counts real bars of the meter, not repeats.
        - Instruments: the channels listed below, or installed AU instruments loaded into new channels.

        Instrument channels the new project keeps:
        \(channels)

        Installed AU instruments (write them exactly as listed):
        \(installed)\(catalog)\(context.drums.isEmpty ? "" : "\n\nDrums (the user's choice, follow it):\n" + context.drums)\(notes.isEmpty ? "" : "\n\nNotes from the user about instruments and sounds (follow them):\n" + notes)

        The wish (in the user's words):
        \(wish)

        Answer with exactly one JSON object, nothing else:
        {"name": "short title", "style": "one or two sentences", "tempo": 92, "timeSignature": "4/4", "swing": 0,
         "questions": [],
         "patterns": [{"name": "Intro", "bars": 4, "idea": "what happens", "chords": "Fm9 | Fm9 | Db9 | Db9"}],
         "song": [{"pattern": 1, "bars": 4}],
         "tracks": [{"name": "Kick", "role": "drums", "instrument": "channel name, installed instrument or midi",
                     "sound": "plain words", "patterns": [1, 2]}]}
        - "questions": ask only when something important is really unclear (at most 3 short questions); otherwise [].
        - Every track keeps its name in all patterns where it plays; different instruments get different names.
        - "chords" per pattern as chord symbols per bar, or "" for patterns without harmony.
        - Plan song sections like a band (intro, verse, chorus, bridge, outro) with rising and falling energy; say in
          "idea" how the drums change per section (e.g. "side stick and closed hat", "ride, more kick, fill into the
          chorus"). A pattern can hold a 4- or 8-bar phrase with its own fill in the last bar, so fills need no extra
          patterns.
        - For band-like styles the drums can come from real drummers in the groove library (track role "groove",
          instrument the drum channel): name the library style and whether verse and chorus use different variants.
        \(GrooveLibrary.guideText)
        - Keep it short: no notes or steps yet.

        \(PadChords.guideText)
        \(AssistantHarmony.text)
        \(ChordChain.guideText)
        """
    }

    /// Nachricht für eine Änderung des Plans (Antworten auf Rückfragen eingeschlossen).
    static func revision(_ text: String) -> String {
        """
        The user answers or changes the plan:
        \(text)

        Write the complete plan again in the same JSON form (questions only if something important is still unclear).
        """
    }

    /// Aufgabe eines Bauschritts (Pattern für Pattern). `channels`: Kanäle aus Schritt 1.
    static func step(_ index: Int, of plan: AssistantPlan, channels: [String]) -> String {
        let n = plan.patterns.count, p = plan.patterns[index]
        if index == 0 {
            return """
            Step 1 of \(n). Write a new-project recipe with "name", "tempo", "swing" (and "timeSignature" in the pattern),
            ALL "instruments" (and any "busses" and "sends") the plan needs for every pattern, and ONLY pattern 1 ("\(p.name)") in "patterns".
            Leave out "song" — FIRSTofFIFTH adds it from the plan at the end.
            """
        }
        return """
        Step \(index + 1) of \(n). Patterns 1–\(index) are written already. Write a recipe with "version" and ONLY pattern
        \(index + 1) ("\(p.name)") in "patterns". Leave out "name", "tempo", "swing", "song", "instruments", "busses" and "sends": the channels
        exist already (\(channels.isEmpty ? "none, use \"midi\"" : channels.map { "\"\($0)\"" }.joined(separator: ", "))). Use the
        track names of the plan; a track that plays in several patterns has the same name, type and output everywhere.
        """
    }

    static func stepRepair(problems: [String], index: Int) -> String {
        """
        FIRSTofFIFTH refused this step (pattern numbers count all patterns; yours is pattern \(index + 1)). Fix exactly
        these problems and answer again with the recipe of this step only (one JSON object):
        \(problems.map { "- " + $0 }.joined(separator: "\n"))
        """
    }

    // MARK: Zusammensetzen

    /// Erstes Stück (Kopf + Pattern 1) und weitere Patterns zu einem Rezept, optional mit Ablauf.
    static func assemble(first: [String: Any], patterns: [[String: Any]], song: [[String: Int]]?) -> String {
        var o = first
        o["version"] = RecipeCompiler.version
        o["patterns"] = patterns
        o.removeValue(forKey: "song")
        if let song { o["song"] = song }
        let data = (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// Die Patterns eines Stücks (Rezeptobjekt) — nur die Objekte, ungeprüft.
    static func piece(_ answer: String) -> (object: [String: Any], patterns: [[String: Any]])? {
        guard let data = try? ProjectAssistant.recipeData(fromAnswer: answer),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pats = o["patterns"] as? [[String: Any]], !pats.isEmpty else { return nil }
        return (o, pats)
    }
}
