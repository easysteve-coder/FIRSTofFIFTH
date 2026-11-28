import Testing
import Foundation
import AVFoundation
import Combine
@testable import VintageSequencer

// MARK: - Codex-Prüfung 27 (v1.20.86)

@MainActor @Suite(.serialized) struct Review27RouteTests {
    /// R27-01: eine verwaiste Spur auf Solo stummt nicht alle anderen, sendet nichts extern.
    @Test func orphanSoloDoesNotSilenceTheOthers() {
        let engine = SequencerEngine()
        let p = engine.patterns[0]
        p.tracks[0].instrumentID = UUID()               // Kanal gibt es nicht
        p.tracks[0].isSolo = true
        let snap = engine._buildPatternSnapshot(0)
        #expect(snap.tracks[0].isMuted && !snap.tracks[0].isSolo)
        #expect(!snap.hasSolo)
        #expect(!snap.tracks[1].isMuted)
        #expect(engine.rack.resolve(p.tracks[0].output) == .missing)
        #expect(engine.previewRoute(for: p.tracks[0]) == nil)
        #expect(engine.rack.resolve(p.tracks[1].output) == .external && engine.previewRoute(for: p.tracks[1]) == -1)
    }

    @Test func realSoloStillWorks() throws {
        let engine = SequencerEngine()
        let p = engine.patterns[0]
        p.tracks[1].isSolo = true
        let snap = engine._buildPatternSnapshot(0)
        #expect(snap.hasSolo && snap.tracks[1].isSolo)
    }
}

@MainActor @Suite(.serialized) struct Review27SoundTests {
    static let sampler = PluginRef(description: AppleSampler.description, name: "Apple Sampler · Kit", state: Data([1, 2, 3]))

    /// R27-02: dasselbe Plug-in, das noch lädt, behält seinen gespeicherten Zustand; der Klang
    /// hängt sich an genau diesen Auftrag.
    @Test func samePluginWhileLoadingKeepsItsStateAndTakesTheSound() throws {
        let rack = InstrumentRack()
        var completions: [(AVAudioUnit?) -> Void] = []
        rack._instantiateOverride = { _, done in completions.append(done) }
        defer { rack._instantiateOverride = nil }
        let id = try #require(rack.addChannel(name: "Drums"))
        rack.setMuted(id, true)
        rack.setInstrument(Self.sampler, for: id)
        #expect(completions.count == 1 && rack.instrumentStatus[id] == .loading)
        let fresh = PluginRef(description: AppleSampler.description, name: "Apple Sampler", state: nil)
        var sound = AssistantSound(); sound.preset = "Kit 2"
        rack.assignAssistantInstrument(fresh, sound: sound, to: id)
        #expect(completions.count == 1)                                   // nicht neu geladen
        #expect(rack.channel(id)?.instrument?.state == Data([1, 2, 3]))   // Kit bleibt
        #expect(rack._pendingSound(id)?.preset == "Kit 2")       // Klang am laufenden Auftrag
        // Nur Effekte geändert, kein Klang: nichts am Instrument.
        rack.assignAssistantInstrument(fresh, sound: AssistantSound(), to: id)
        #expect(completions.count == 1 && rack._pendingSound(id)?.preset == "Kit 2")
    }

    @Test func samePluginThatFailedToLoadIsKeptAndTheSoundIsReported() throws {
        let rack = InstrumentRack()
        var completions: [(AVAudioUnit?) -> Void] = []
        rack._instantiateOverride = { _, done in completions.append(done) }
        defer { rack._instantiateOverride = nil }
        let id = try #require(rack.addChannel(name: "Drums"))
        rack.setMuted(id, true)
        rack.setInstrument(Self.sampler, for: id)
        completions[0](nil)                                               // Laden gescheitert
        #expect(rack.instrumentStatus[id] == .missing)
        var reports: [AssistantSoundReport] = []
        let sub = rack.soundReports.sink { reports.append($0) }
        defer { sub.cancel() }
        var sound = AssistantSound(); sound.preset = "Kit 2"
        rack.assignAssistantInstrument(PluginRef(description: AppleSampler.description, name: "Apple Sampler", state: nil), sound: sound, to: id)
        #expect(completions.count == 1 && rack.channel(id)?.instrument?.state == Data([1, 2, 3]))
        #expect(reports.count == 1 && reports[0].instrumentUnavailable && !reports[0].isClean)
    }

    @Test func otherPluginLoadsWithTheSoundBound() throws {
        let rack = InstrumentRack()
        var completions: [(AVAudioUnit?) -> Void] = []
        rack._instantiateOverride = { _, done in completions.append(done) }
        defer { rack._instantiateOverride = nil }
        let id = try #require(rack.addChannel(name: "Synth"))
        rack.setMuted(id, true)
        rack.setInstrument(Self.sampler, for: id)
        var other = Self.sampler; other.subType = 0x41424344; other.state = nil
        var sound = AssistantSound(); sound.preset = "Pad"
        rack.assignAssistantInstrument(other, sound: sound, to: id)
        #expect(completions.count == 2 && rack.channel(id)?.instrument?.subType == 0x41424344)
        #expect(rack._pendingSound(id)?.preset == "Pad")
    }
}

// MARK: - Rezeptform erzwingen (v1.20.86)

struct ForcedRecipeShapeTests {
    @Test func responseFormatOnlyWhenSwitchedOn() throws {
        var server = AssistantServer(endpoint: try AssistantEndpoint.parse("https://s.example/v1"), model: "q")
        var body = try JSONSerialization.jsonObject(with: server.request([AssistantMessage(.user, "x")]).httpBody!) as! [String: Any]
        #expect(body["response_format"] == nil)
        server.forceRecipeShape = true
        body = try JSONSerialization.jsonObject(with: server.request([AssistantMessage(.user, "x")]).httpBody!) as! [String: Any]
        let format = try #require(body["response_format"] as? [String: Any])
        #expect(format["type"] as? String == "json_schema")
        // Jedes Beispiel der Anleitung passt in das Schema: es macht kein gültiges Rezept unmöglich.
        for e in AssistantGuide.examples {
            let o = try JSONSerialization.jsonObject(with: Data(e.utf8))
            #expect(Self.problems(o, AssistantServer.recipeSchema, "root").isEmpty, "\(Self.problems(o, AssistantServer.recipeSchema, "root"))")
        }
        // Und ein falsches Rezept nicht.
        let bad = try JSONSerialization.jsonObject(with: Data(#"{"version":1,"patterns":[{"tracks":[{"name":"K","type":"synth","output":"midi","steps":99,"hits":"x?x"}]}]}"#.utf8))
        #expect(Self.problems(bad, AssistantServer.recipeSchema, "root").count == 3)
    }

    /// Kleiner Prüfer für die benutzten Schema-Teile (type, required, properties, items, enum,
    /// pattern, anyOf, minimum/maximum, minItems/maxItems).
    static func problems(_ v: Any, _ schema: [String: Any], _ path: String) -> [String] {
        if let any = schema["anyOf"] as? [[String: Any]] {
            return any.contains { problems(v, $0, path).isEmpty } ? [] : ["\(path): anyOf"]
        }
        var out: [String] = []
        switch schema["type"] as? String {
        case "object":
            guard let o = v as? [String: Any] else { return ["\(path): object"] }
            for r in schema["required"] as? [String] ?? [] where o[r] == nil { out.append("\(path).\(r): required") }
            for (k, sub) in schema["properties"] as? [String: [String: Any]] ?? [:] { if let x = o[k] { out += problems(x, sub, "\(path).\(k)") } }
        case "array":
            guard let a = v as? [Any] else { return ["\(path): array"] }
            if let m = schema["minItems"] as? Int, a.count < m { out.append("\(path): minItems") }
            if let m = schema["maxItems"] as? Int, a.count > m { out.append("\(path): maxItems") }
            if let item = schema["items"] as? [String: Any] { for (i, x) in a.enumerated() { out += problems(x, item, "\(path)[\(i)]") } }
        case "string":
            guard let t = v as? String else { return ["\(path): string"] }
            if let p = schema["pattern"] as? String, t.range(of: p, options: .regularExpression) == nil { out.append("\(path): pattern") }
            if let e = schema["enum"] as? [String], !e.contains(t) { out.append("\(path): enum") }
        case "integer", "number":
            guard let n = v as? NSNumber, !RecipeCompiler.isBoolean(n) else { return ["\(path): number"] }
            if schema["type"] as? String == "integer", n.doubleValue != n.doubleValue.rounded() { out.append("\(path): integer") }
            if let m = schema["minimum"] as? Int, n.doubleValue < Double(m) { out.append("\(path): minimum") }
            if let m = schema["maximum"] as? Int, n.doubleValue > Double(m) { out.append("\(path): maximum") }
            if let e = schema["enum"] as? [Int], !e.contains(n.intValue) { out.append("\(path): enum") }
        default: break
        }
        return out
    }
}

// MARK: - Modell für Claude und Codex (v1.20.87)

struct ProgramModelTests {
    let exe = URL(fileURLWithPath: "/usr/bin/true")

    @Test func claudeGetsTheModelOnlyWhenSet() {
        let plain = AssistantCLIAdapter(kind: .claudeCode, executable: exe).sendArguments(directory: "/d", answerFile: "/a")
        #expect(!plain.contains("--model"))
        let set = AssistantCLIAdapter(kind: .claudeCode, executable: exe, model: " opus ").sendArguments(directory: "/d", answerFile: "/a")
        #expect(set.suffix(2) == ["--model", "opus"])
        let bad = AssistantCLIAdapter(kind: .claudeCode, executable: exe, model: "op us; rm").sendArguments(directory: "/d", answerFile: "/a")
        #expect(!bad.contains("--model"))
    }

    @Test func codexGetsModelAndEffort() {
        let a = AssistantCLIAdapter(kind: .codex, executable: exe, model: "gpt-5.5", effort: "high").sendArguments(directory: "/d", answerFile: "/a", knownFeatures: [])
        #expect(a.contains("model_reasoning_effort=\"high\"") && a.suffix(2) == ["-m", "gpt-5.5"])
        let d = AssistantCLIAdapter(kind: .codex, executable: exe, effort: "maximal").sendArguments(directory: "/d", answerFile: "/a", knownFeatures: [])
        #expect(d.contains("model_reasoning_effort=\"medium\"") && !d.contains("-m"))
    }

    @MainActor @Test func settingsReachTheDestination() throws {
        let name = "fof.programModel.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let model = AssistantModel(engine: nil, defaults: defaults)
        model.route = .codex
        #expect(model.codexOwnSettings)                       // Vorgabe: eigene Codex-Einstellung
        model.codexSettingsReader = { ("gpt-6-astra", "high") }
        #expect(try model.destination() == .program(.codex, model: "gpt-6-astra", effort: "high"))
        model.codexSettingsReader = { (nil, nil) }
        #expect(try model.destination() == .program(.codex))
        model.codexOwnSettings = false
        model.codexModel = "gpt-5.5"; model.codexEffort = "xhigh"
        #expect(try model.destination() == .program(.codex, model: "gpt-5.5", effort: "xhigh"))
        #expect(model.activeModel == "gpt-5.5")
        model.route = .claudeCode
        #expect(try model.destination() == .program(.claudeCode))
        model.claudeModel = "sonnet"
        #expect(try model.destination() == .program(.claudeCode, model: "sonnet"))
        let again = AssistantModel(engine: nil, defaults: defaults)
        #expect(again.codexEffort == "xhigh" && !again.codexOwnSettings)
    }

    @Test func readsOnlyTheTopKeysOfTheCodexConfig() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("codexcfg-\(UUID())")
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".codex"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let text = "# eigene Einstellung\nmodel = \"gpt-6.2-sol\"   # Kommentar\nmodel_reasoning_effort = 'high'\n\n[profiles.x]\nmodel = \"anderes\"\n"
        try text.write(to: home.appendingPathComponent(".codex/config.toml"), atomically: true, encoding: .utf8)
        let c = AssistantCLIAdapter.codexUserSettings(home: home.path)
        #expect(c.model == "gpt-6.2-sol" && c.effort == "high")
        #expect(AssistantCLIAdapter.codexUserSettings(home: "/nirgends").model == nil)
    }
}
