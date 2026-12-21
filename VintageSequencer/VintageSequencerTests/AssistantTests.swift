import Testing
import Foundation
import AudioToolbox
import AppKit
@testable import VintageSequencer

// MARK: - KI-Assistent (v1.20.54): Rezept, Prüfung, Claude Code, Zustandsmaschine, Übernahme

private func compile(_ json: String, context: AssistantContext = AssistantContext(),
                     target: AssistantTarget = .newProject) -> Result<CompiledRecipe, RecipeProblems> {
    RecipeCompiler.compile(Data(json.utf8), context: context, target: target)
}

private func problems(_ json: String, context: AssistantContext = AssistantContext(), target: AssistantTarget = .newProject) -> [String] {
    if case .failure(let p) = compile(json, context: context, target: target) { return p.lines }
    return []
}

private let minimal = #"{"version":1,"tempo":120,"patterns":[{"tracks":[{"name":"Kick","type":"drums","output":"midi","steps":4,"hits":"x..."}]}]}"#

struct AssistantRecipeTests {

    @Test func guideExamplesCompile() throws {
        for example in AssistantGuide.examples {
            guard case .success(let c) = compile(example) else {
                Issue.record("Beispiel ungültig: \(problems(example))"); continue
            }
            #expect(!c.patterns.isEmpty)
            // Und als ganzer Vorschlag durch den strikten Decoder.
            guard case .proposal = ProjectAssistant.check(answer: example, context: AssistantContext(), target: .newProject) else {
                Issue.record("Beispiel kein Vorschlag"); continue
            }
        }
    }

    @Test func minimalRecipeBuildsTheTrack() throws {
        guard case .success(let c) = compile(minimal) else { Issue.record("\(problems(minimal))"); return }
        let t = c.patterns[0].tracks[0]
        #expect(c.tempo == 120)
        #expect(c.swing == 50)
        #expect(t.isDrum && t.midiChannel == 10)
        #expect(t.lane.stepCount == 4)
        #expect(t.lane.steps[0].isActive && t.lane.steps[0].notes == [36])
        #expect(!t.lane.steps[1].isActive)
    }

    @Test func hugeOrOddNumbersAreRecipeErrorsNotCrashes() {
        // Codex R11-01: Werte außerhalb von Int, Oktaven mit Überlauf, riesige Brüche.
        let base = #"{"version":1,"tempo":120,"patterns":[{"tracks":[{"name":"K","type":"notes","output":"midi","steps":STEPS,"stepLength":"LEN","hits":"x","events":[{"step":1,"notes":[NOTE],"velocity":VEL}]}]}]}"#
        func json(steps: String = "1", len: String = "1/16", note: String = "60", vel: String = "100") -> String {
            base.replacingOccurrences(of: "STEPS", with: steps).replacingOccurrences(of: "LEN", with: len)
                .replacingOccurrences(of: "NOTE", with: note).replacingOccurrences(of: "VEL", with: vel)
        }
        #expect(problems(json(steps: "1e300")).contains { $0.contains("steps") })
        #expect(problems(json(steps: "-9.3e18")).contains { $0.contains("steps") })
        #expect(problems(json(vel: "1.5")).contains { $0.contains("velocity") })
        #expect(problems(json(note: "1e20")).contains { $0.contains("notes") })
        #expect(problems(json(note: "\"C99999999999999999999\"")).contains { $0.contains("notes") })
        #expect(problems(json(note: "\"C-9223372036854775808\"")).contains { $0.contains("notes") })
        #expect(problems(json(len: "9223372036854775807/1")).contains { $0.contains("stepLength") })
        #expect(problems(json(len: "1/99999999999")).contains { $0.contains("stepLength") })
        #expect(problems(json(len: "1//16")).contains { $0.contains("stepLength") })
        #expect(problems(json(len: "16/")).contains { $0.contains("stepLength") })
        #expect(problems(json(len: "9")).contains { $0.contains("stepLength") })
        if case .failure(let p) = compile(json(len: "8")) { Issue.record("8 ganze Noten abgelehnt: \(p.lines)") }
        let cc = #"{"version":1,"tempo":120,"patterns":[{"tracks":[{"name":"C","type":"cc","output":"midi","steps":1,"controller":1e19,"values":[1e40]}]}]}"#
        let p = problems(cc)
        #expect(p.contains { $0.hasPrefix("patterns[0].tracks[0].controller") })
        #expect(p.contains { $0.hasPrefix("patterns[0].tracks[0].values[0]") })
        let meter = #"{"version":1,"tempo":120,"patterns":[{"timeSignature":"4//4","tracks":[{"name":"K","type":"drums","output":"midi","steps":1,"hits":"x"}]}]}"#
        #expect(problems(meter).contains { $0.hasPrefix("patterns[0].timeSignature") })
    }

    @Test func eventsAreOnePerStepWithDistinctNotes() {
        let twice = #"{"version":1,"tempo":120,"patterns":[{"tracks":[{"name":"B","type":"notes","output":"midi","steps":2,"events":[{"step":1,"notes":["C2"]},{"step":1,"notes":["E2"]}]}]}]}"#
        #expect(problems(twice).contains { $0.hasPrefix("patterns[0].tracks[0].events[1].step") })
        let same = #"{"version":1,"tempo":120,"patterns":[{"tracks":[{"name":"B","type":"notes","output":"midi","steps":2,"events":[{"step":1,"notes":["C2",36]}]}]}]}"#
        #expect(problems(same).contains { $0.contains("the same note twice") })
        let many = #"{"version":1,"tempo":120,"patterns":[{"tracks":[{"name":"B","type":"notes","output":"midi","steps":1,"events":[{"step":1},{"step":1}]}]}]}"#
        #expect(problems(many).contains { $0.hasPrefix("patterns[0].tracks[0].events:") })
    }

    @Test func patternTargetDefaultsToTheMeterOfItsSlot() {
        var ctx = AssistantContext()
        ctx.patternMeters[1] = TimeSignature(numerator: 7, denominator: 8)
        let single = #"{"version":1,"patterns":[{"tracks":[{"name":"K","type":"drums","output":"midi","steps":4,"hits":"x..."}]}]}"#
        guard case .success(let c) = compile(single, context: ctx, target: .pattern(1)) else { Issue.record("abgelehnt"); return }
        #expect(c.patterns[0].timeSignature == TimeSignature(numerator: 7, denominator: 8))
        #expect(ctx.fingerprint(for: .pattern(1)) != ctx.fingerprint(for: .pattern(0)))
        var other = ctx
        other.channels = [.init(id: UUID(), name: "S", plugin: "A", drumKit: false)]
        var swapped = other
        swapped.channels = [.init(id: other.channels[0].id, name: "S", plugin: "B", drumKit: false)]
        #expect(other.fingerprint(for: .newProject) != swapped.fingerprint(for: .newProject))
    }

    @Test func noteNames() {
        #expect(RecipeCompiler.noteNumber("C4") == 60)
        #expect(RecipeCompiler.noteNumber("C-1") == 0)
        #expect(RecipeCompiler.noteNumber("F#2") == 42)
        #expect(RecipeCompiler.noteNumber("Bb1") == 34)
        #expect(RecipeCompiler.noteNumber(36) == 36)
        #expect(RecipeCompiler.noteNumber("H2") == nil)
        #expect(RecipeCompiler.noteNumber(128) == nil)
        #expect(RecipeCompiler.noteNumber("G9") == 127)
        #expect(RecipeCompiler.noteNumber("A9") == nil)
    }

    @Test func gateAndLengthAreNoteValues() {
        let json = #"{"version":1,"tempo":100,"swing":100,"patterns":[{"tracks":[{"name":"Bass","type":"notes","output":"midi","steps":4,"stepLength":"1/8","gate":"1/16","hits":"x-x.","events":[{"step":4,"notes":["A1","E2"],"gate":"1/4","probability":50,"ratchet":2}]}]}]}"#
        guard case .success(let c) = compile(json) else { Issue.record("\(problems(json))"); return }
        let lane = c.patterns[0].tracks[0].lane
        #expect(c.swing == 75)
        #expect(lane.stepLengthNumerator == 2 && lane.stepLengthDenominator == 1)
        #expect(lane.steps[0].gate == 0.5)            // 1/16 bei Achtel-Steps
        #expect(lane.steps[1].isActive && lane.steps[1].isHold)
        #expect(lane.steps[3].notes == [33, 40])
        #expect(lane.steps[3].gate == 2)              // 1/4 = zwei Achtel
        #expect(lane.steps[3].probability == 0.5)
        #expect(lane.steps[3].ratchet == .x2)
    }

    @Test func refusalsCarryAPath() {
        let wrongLength = #"{"version":1,"tempo":120,"patterns":[{"tracks":[{"name":"K","type":"drums","output":"midi","steps":4,"hits":"x..x.x"}]}]}"#
        #expect(problems(wrongLength).contains { $0.hasPrefix("patterns[0].tracks[0].hits") })

        let unknownKey = #"{"version":1,"tempo":120,"bpm":3,"patterns":[{"tracks":[{"name":"K","type":"drums","output":"midi","steps":4,"hits":"x...","color":"red"}]}]}"#
        let p = problems(unknownKey)
        #expect(p.contains("root: unknown key \"bpm\""))
        #expect(p.contains("patterns[0].tracks[0]: unknown key \"color\""))

        let silent = #"{"version":1,"tempo":120,"patterns":[{"tracks":[{"name":"K","type":"drums","output":"midi","steps":4,"hits":"...."}]}]}"#
        #expect(problems(silent).contains { $0.contains("the pattern plays nothing") })
        // Eine Spur darf ausdrücklich pausieren, wenn eine andere spielt (v1.20.82).
        let pause = #"{"version":1,"tempo":120,"patterns":[{"tracks":[{"name":"K","type":"drums","output":"midi","steps":4,"hits":"x..."},{"name":"B","type":"notes","output":"midi","steps":4,"hits":"...."}]}]}"#
        #expect(problems(pause).isEmpty)
        let nothing = #"{"version":1,"tempo":120,"patterns":[{"tracks":[{"name":"K","type":"drums","output":"midi","steps":4,"hits":"x..."},{"name":"B","type":"notes","output":"midi","steps":4}]}]}"#
        #expect(problems(nothing).contains { $0.contains("the track plays nothing") })

        let badHold = #"{"version":1,"tempo":120,"patterns":[{"tracks":[{"name":"K","type":"notes","output":"midi","steps":4,"hits":"-x.."}]}]}"#
        #expect(problems(badHold).contains { $0.contains("holds nothing") })

        let noTempo = #"{"version":1,"patterns":[{"tracks":[{"name":"K","type":"drums","output":"midi","steps":4,"hits":"x..."}]}]}"#
        #expect(problems(noTempo).contains("root: missing \"tempo\""))

        let wrongVersion = minimal.replacingOccurrences(of: "\"version\":1", with: "\"version\":3")
        #expect(problems(wrongVersion).contains { $0.hasPrefix("root.version") })

        let badMeter = #"{"version":1,"tempo":120,"patterns":[{"timeSignature":"7/9","grouping":"3+3","tracks":[{"name":"K","type":"drums","output":"midi","steps":4,"hits":"x..."}]}]}"#
        #expect(problems(badMeter).contains { $0.hasPrefix("patterns[0].timeSignature") })
    }

    @Test func outputsResolveByChannelName() {
        let synth = UUID(), sampler = UUID()
        var ctx = AssistantContext()
        ctx.channels = [.init(id: synth, name: "Synth", plugin: "Surge XT", drumKit: false),
                        .init(id: sampler, name: "Drums", plugin: "AUSampler", drumKit: true)]
        let ok = #"{"version":1,"tempo":120,"patterns":[{"tracks":[{"name":"K","type":"drums","output":"Drums","steps":4,"hits":"x..."},{"name":"L","type":"notes","output":"Synth","steps":2,"hits":"xx"}]}]}"#
        guard case .success(let c) = compile(ok, context: ctx) else { Issue.record("\(problems(ok, context: ctx))"); return }
        #expect(c.patterns[0].tracks[0].output == .instrument(sampler))
        #expect(c.patterns[0].tracks[1].output == .instrument(synth))
        // Spur n jedes Patterns teilt eine Zeile, Zeilen verschiedener Spuren sind verschieden.
        #expect(c.patterns[0].tracks[0].row != c.patterns[0].tracks[1].row)

        let unknown = ok.replacingOccurrences(of: "\"output\":\"Synth\"", with: "\"output\":\"Piano\"")
        #expect(problems(unknown, context: ctx).contains { $0.hasPrefix("patterns[0].tracks[1].output") })
        let channelOnInstrument = ok.replacingOccurrences(of: "\"output\":\"Synth\"", with: "\"output\":\"Synth\",\"midiChannel\":3")
        #expect(problems(channelOnInstrument, context: ctx).contains { $0.hasPrefix("patterns[0].tracks[1].midiChannel") })
    }

    @Test func patternTargetTakesExactlyOnePatternWithoutTempo() {
        #expect(problems(minimal, target: .pattern(2)).contains { $0.hasPrefix("root.tempo") })
        let single = #"{"version":1,"patterns":[{"tracks":[{"name":"K","type":"drums","output":"midi","steps":4,"hits":"x..."}]}]}"#
        guard case .success(let c) = compile(single, target: .pattern(2)) else { Issue.record("\(problems(single, target: .pattern(2)))"); return }
        #expect(c.tempo == nil && c.swing == nil)
        #expect(c.patterns[0].name == "C")
        let two = #"{"version":1,"patterns":[{"tracks":[{"name":"K","type":"drums","output":"midi","steps":4,"hits":"x..."}]},{"tracks":[{"name":"K","type":"drums","output":"midi","steps":4,"hits":"x..."}]}]}"#
        #expect(problems(two, target: .pattern(0)).contains("root.patterns: write exactly one pattern"))
    }

    @Test func songScenes() {
        let json = #"{"version":1,"tempo":120,"patterns":[{"tracks":[{"name":"K","type":"drums","output":"midi","steps":4,"hits":"x..."}]}],"song":[{"pattern":1,"bars":8}]}"#
        guard case .success(let c) = compile(json) else { Issue.record("\(problems(json))"); return }
        #expect(c.song?.scenes == [SongScene(pattern: 0, bars: 8)])
        #expect(c.song?.enabled == true)
        let bad = json.replacingOccurrences(of: "\"pattern\":1", with: "\"pattern\":2")
        #expect(problems(bad).contains { $0.hasPrefix("root.song[0].pattern") })
    }

    @Test func ccTrackValues() {
        let json = #"{"version":1,"tempo":120,"patterns":[{"tracks":[{"name":"Cut","type":"cc","output":"midi","steps":4,"controller":74,"values":[0,40,80,127]}]}]}"#
        guard case .success(let c) = compile(json) else { Issue.record("\(problems(json))"); return }
        let lane = c.patterns[0].tracks[0].lane
        #expect(lane.kind == .cc && lane.ccNumber == 74)
        #expect(Array(lane.ccValues.prefix(4)) == [0, 40, 80, 127])
        let wrong = json.replacingOccurrences(of: "[0,40,80,127]", with: "[0,40,300]")
        let p = problems(wrong)
        #expect(p.contains { $0.hasPrefix("patterns[0].tracks[0].values:") })
        #expect(p.contains { $0.hasPrefix("patterns[0].tracks[0].values[2]") })
    }
}

struct AssistantAnswerTests {

    @Test func recipeDataReadsOneObjectOrOneBlock() throws {
        #expect(throws: Never.self) { try ProjectAssistant.recipeData(fromAnswer: "{\"a\":1}") }
        #expect(throws: Never.self) { try ProjectAssistant.recipeData(fromAnswer: "Here it is:\n```json\n{\"a\":1}\n```\nEnjoy") }
        #expect(throws: ProjectAssistant.AnswerError.severalBlocks) {
            try ProjectAssistant.recipeData(fromAnswer: "```json\n{}\n```\n```json\n{}\n```")
        }
        #expect(throws: ProjectAssistant.AnswerError.noJSON) { try ProjectAssistant.recipeData(fromAnswer: "no recipe") }
        #expect(throws: ProjectAssistant.AnswerError.notAnObject) { try ProjectAssistant.recipeData(fromAnswer: "```json\n[1]\n```") }
        #expect(throws: ProjectAssistant.AnswerError.empty) { try ProjectAssistant.recipeData(fromAnswer: "  ") }
    }

    @Test func requestNamesChannelsButNoPaths() throws {
        var ctx = AssistantContext()
        ctx.channels = [.init(id: UUID(), name: "Lead", plugin: "Surge XT", drumKit: false)]
        guard case .success(let text) = ProjectAssistant.request(wish: "Acid", context: ctx, target: .pattern(1)) else {
            Issue.record("keine Anfrage"); return
        }
        #expect(text.contains("- \"Lead\": Surge XT"))
        #expect(text.contains("replaces pattern B"))
        #expect(text.contains("Acid"))
        #expect(!text.contains("/Users/"))
        if case .success = ProjectAssistant.request(wish: "   ", context: ctx, target: .newProject) { Issue.record("leerer Wunsch angenommen") }
    }

    @Test func repairOutcomeCarriesTheProblems() {
        let answer = "```json\n" + minimal.replacingOccurrences(of: "\"hits\":\"x...\"", with: "\"hits\":\"x..x.x\"") + "\n```"
        guard case .repair(let problems, let request) = ProjectAssistant.check(answer: answer, context: AssistantContext(), target: .newProject) else {
            Issue.record("keine Reparatur"); return
        }
        #expect(!problems.isEmpty)
        #expect(request.contains(problems[0]))
    }

    @Test func projectProposalDecodesWithTheStrictDecoder() {
        guard case .proposal(let p) = ProjectAssistant.check(answer: minimal, context: AssistantContext(), target: .newProject) else {
            Issue.record("kein Vorschlag"); return
        }
        guard case .success(.modern(let file)) = PresetManager().decode(p.data) else { Issue.record("nicht lesbar"); return }
        #expect(file.bpm == 120)
        #expect(file.patterns.count == 1)
        #expect(p.preview.patterns[0].tracks[0].cells == [.hit(velocity: 100), .rest, .rest, .rest])
    }
}

struct AssistantCLIAdapterTests {

    @Test func onlyASubscriptionLoginCounts() {
        let sub = Data(#"{"loggedIn":true,"authMethod":"claude.ai","apiProvider":"firstParty","subscriptionType":"max"}"#.utf8)
        #expect(AssistantCLIAdapter.login(.claudeCode, status: 0, stdout: sub) == .subscription)
        #expect(AssistantCLIAdapter.login(.claudeCode, status: 1, stdout: sub) == .notSubscription)
        let key = Data(#"{"loggedIn":true,"authMethod":"api_key","apiProvider":"firstParty"}"#.utf8)
        #expect(AssistantCLIAdapter.login(.claudeCode, status: 0, stdout: key) == .notSubscription)
        let bedrock = Data(#"{"loggedIn":true,"authMethod":"claude.ai","apiProvider":"bedrock","subscriptionType":"pro"}"#.utf8)
        #expect(AssistantCLIAdapter.login(.claudeCode, status: 0, stdout: bedrock) == .notSubscription)
        #expect(AssistantCLIAdapter.login(.claudeCode, status: 0, stdout: Data(#"{"loggedIn":false}"#.utf8)) == .notSignedIn)
        #expect(AssistantCLIAdapter.login(.claudeCode, status: 1, stdout: Data("x".utf8)) == .notSignedIn)
    }

    @Test func sendSwitchesToolsOff() {
        let args = AssistantCLIAdapter(kind: .claudeCode, executable: URL(fileURLWithPath: "/bin/echo")).sendArguments(directory: "/tmp/x", answerFile: "/tmp/x/a")
        let tools = args.firstIndex(of: "--tools")
        #expect(tools != nil && args[tools! + 1] == "")
        for flag in ["-p", "--safe-mode", "--strict-mcp-config", "--disable-slash-commands", "--no-session-persistence"] {
            #expect(args.contains(flag))
        }
        let env = AssistantCLIAdapter.environment(home: "/tmp/h", executable: URL(fileURLWithPath: "/opt/homebrew/bin/claude"))
        #expect(Set(env.keys) == ["HOME", "USER", "LOGNAME", "LANG", "TMPDIR", "PATH"])
    }

    @Test func answerEnvelope() throws {
        let ok = Data(#"{"type":"result","subtype":"success","is_error":false,"result":"{}","stop_reason":"end_turn"}"#.utf8)
        #expect(try AssistantCLIAdapter.claudeAnswer(ok) == "{}")
        let cut = Data(#"{"type":"result","subtype":"success","is_error":false,"result":"{","stop_reason":"max_tokens"}"#.utf8)
        #expect(throws: AssistantError.truncated) { try AssistantCLIAdapter.claudeAnswer(cut) }
        let failed = Data(#"{"type":"result","subtype":"error_during_execution","is_error":true}"#.utf8)
        #expect(throws: AssistantError.programFailed) { try AssistantCLIAdapter.claudeAnswer(failed) }
        #expect(throws: AssistantError.malformed) { try AssistantCLIAdapter.claudeAnswer(Data("[]".utf8)) }
    }

    @Test func promptQuotesEarlierTurns() {
        #expect(AssistantCLIAdapter.prompt([AssistantMessage(.user, "a")]) == "a")
        let p = AssistantCLIAdapter.prompt([AssistantMessage(.user, "a"), AssistantMessage(.assistant, "b"), AssistantMessage(.user, "c")])
        #expect(p.contains("<<<USER>>>\na\n<<<END>>>"))
        #expect(p.contains("<<<ASSISTANT>>>\nb\n<<<END>>>"))
        #expect(p.hasSuffix("<<<USER>>>\nc\n<<<END>>>\n"))
    }

    @Test func childProcessPipesAndDeadline() async throws {
        let dir = FileManager.default.temporaryDirectory.path
        var cat = AssistantChildProcess(executable: "/bin/cat", arguments: [], environment: ["PATH": "/bin"], directory: dir)
        cat.input = Data("hello".utf8)
        let out = try await cat.run(until: AssistantChildProcess.now() + 30)
        #expect(out.status == 0 && out.stdout == Data("hello".utf8))
        let sleep = AssistantChildProcess(executable: "/bin/sleep", arguments: ["5"], environment: [:], directory: dir)
        await #expect(throws: AssistantChildProcess.Failure.timedOut) { try await sleep.run(until: AssistantChildProcess.now() + 0.3) }
    }
}

@MainActor @Suite(.serialized) struct AssistantModelTests {

    private func defaults() -> UserDefaults {
        let name = "fof-assistant-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        d.set(AssistantModel.Route.claudeCode.rawValue, forKey: AssistantModel.routeKey)
        d.set(AssistantModel.Workflow.oneShot.rawValue, forKey: AssistantModel.workflowKey)   // Rezept in einem Zug
        return d
    }

    private func waitUntil(_ condition: @escaping () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    /// v1.20.70: keine Rückfrage — Senden geht sofort los, die Nachricht steht im Chat, das Feld ist leer.
    @Test func sendGoesOutWithoutConsentAndShowsTheChat() async {
        let d = defaults()
        let model = AssistantModel(engine: nil, defaults: d, context: { AssistantContext() },
                                   sender: { _, _ in minimal }, statusChecker: { _ in .ready }, copy: { _ in })
        model.wish = "four on the floor"
        model.submit()
        #expect(model.wish.isEmpty)
        await waitUntil { !model.isBusy }
        #expect(model.state == .proposal)
        #expect(model.requestsUsed == 1)
        #expect(model.proposal != nil)
        #expect(!model.canAdopt)              // ohne Engine nicht übernehmbar
        guard model.chat.count == 2, case .user(let t) = model.chat[0].kind, case .proposal = model.chat[1].kind else {
            Issue.record("Chat: \(model.chat.map(\.kind))"); return
        }
        #expect(t == "four on the floor")
        #expect(model.proposalEntry == model.chat[1].id)
    }

    /// Fehlerhafte Rezepte korrigiert die KI selbst, höchstens drei Anfragen je Nachricht.
    @Test func repairsRunByThemselvesAndStopAfterThreeRequests() async {
        let d = defaults()
        let broken = minimal.replacingOccurrences(of: "\"hits\":\"x...\"", with: "\"hits\":\"x..x.x\"")
        let sent = SentLog()
        let model = AssistantModel(engine: nil, defaults: d, context: { AssistantContext() },
                                   sender: { _, m in await sent.add(m.count); return broken }, statusChecker: { _ in .ready }, copy: { _ in })
        model.wish = "x"
        model.send()
        // Gezählte Durchläufe statt Uhrzeit: ein XCTest kann Main lange belegen; jeder Durchlauf braucht Main.
        for _ in 0..<3000 where model.requestsUsed < 3 || model.isBusy { try? await Task.sleep(nanoseconds: 10_000_000) }
        guard case .repair = model.state else {
            Issue.record("keine Reparatur: \(model.state) used \(model.requestsUsed) sent \(await sent.counts)"); return
        }
        #expect(model.requestsUsed == 3)
        #expect(!model.canRepair)
        #expect(await sent.counts == [1, 3, 5])     // Reparaturen schicken das Gespräch mit
        #expect(model.chat.filter { if case .repairing = $0.kind { return true }; return false }.count == 2)
    }

    @Test func localRefusalGivesTheRequestBack() async {
        let d = defaults()
        let model = AssistantModel(engine: nil, defaults: d, context: { AssistantContext() },
                                   sender: { _, _ in throw AssistantError.notSignedIn }, statusChecker: { _ in .ready }, copy: { _ in })
        model.wish = "x"
        model.send()
        await waitUntil { !model.isBusy }
        #expect(model.state == .failed(.notSignedIn))
        #expect(model.requestsUsed == 0)
    }

    /// v1.20.71: „Verbindung prüfen“ holt die Modelle des Servers; genau eins wird eingetragen.
    @Test func checkServerListsModels() async throws {
        let d = defaults()
        let model = AssistantModel(engine: nil, defaults: d, context: { AssistantContext() },
                                   sender: { _, _ in minimal }, statusChecker: { _ in .ready },
                                   modelLister: { e in #expect(e.modelsURL?.absoluteString == "https://s.example:443/v1/models"); return ["qwen-32k"] },
                                   copy: { _ in })
        model.serverBase = "https://s.example/v1"
        model.checkServer()
        await waitUntil { model.serverCheck != .checking }
        #expect(model.serverCheck == .models(["qwen-32k"]) && model.serverModel == "qwen-32k")
        model.serverBase = "ftp://x/v1"
        model.checkServer()
        #expect(model.serverCheck == .failed(.invalidAddress))
        let data = Data(#"{"data":[{"id":"b"},{"id":"a"},{"id":"a"},{"id":"bad name;"}]}"#.utf8)
        #expect(try AssistantServer.modelIDs(data) == ["a", "b"])
    }

    /// v1.20.72: Fehlercode eines Programms nennt die aussagekräftige Zeile, ohne das Echo der Anfrage.
    @Test func programFailureShowsItsMessage() {
        let err = Data("<stdin>\nmy secret wish error\n</stdin>\nmodel: x\nERROR: stream disconnected before completion\ntokens used\n".utf8)
        #expect(AssistantCLIAdapter.failureDetail(err, stdout: Data()) == "ERROR: stream disconnected before completion")
        #expect(!AssistantCLIAdapter.diagnosticTail(err).contains("secret"))
    }

    /// Folgewunsch: das letzte Rezept geht als Grundlage mit; der alte Vorschlag ist nicht mehr übernehmbar.
    @Test func followUpCarriesThePreviousRecipe() async {
        let d = defaults()
        let sent = MessageLog()
        let model = AssistantModel(engine: nil, defaults: d, context: { AssistantContext() },
                                   sender: { _, m in await sent.add(m.last?.text ?? ""); return minimal },
                                   statusChecker: { _ in .ready }, copy: { _ in })
        model.wish = "x"; model.send()
        await waitUntil { !model.isBusy }
        let first = model.proposalEntry
        model.wish = "Kick lauter"; model.send()
        await waitUntil { !model.isBusy }
        let texts = await sent.texts
        #expect(texts.count == 2)
        #expect(!texts[0].contains("Your previous recipe"))
        #expect(texts[1].contains("Your previous recipe") && texts[1].contains("\"Kick\""))
        #expect(model.proposalEntry != first && model.proposalEntry != nil)
        model.clearChat()
        #expect(model.chat.isEmpty && model.proposalEntry == nil)
    }

    @Test func copyRouteChecksThePastedAnswer() async {
        let d = defaults()
        d.set(AssistantModel.Route.copy.rawValue, forKey: AssistantModel.routeKey)
        var copied = ""
        let model = AssistantModel(engine: nil, defaults: d, context: { AssistantContext() },
                                   sender: { _, _ in "" }, statusChecker: { _ in .ready }, copy: { copied = $0 })
        model.checkAnswer()
        #expect(model.state == .needRequest)
        model.wish = "x"
        model.submit()
        #expect(copied.contains("FIRSTofFIFTH"))
        #expect(model.state == .copied(used: 1))
        model.answer = minimal
        model.checkAnswer()
        await waitUntil { !model.isBusy }
        #expect(model.state == .proposal)
    }
}


struct AssistantCodexAndServerTests {

    @Test func codexNeedsTheChatGPTLogin() {
        let ok = Data("Logged in using ChatGPT\n".utf8)
        #expect(AssistantCLIAdapter.login(.codex, status: 0, stdout: Data(), stderr: ok) == .subscription)
        #expect(AssistantCLIAdapter.login(.codex, status: 0, stdout: ok) == .subscription)
        #expect(AssistantCLIAdapter.login(.codex, status: 1, stdout: Data(), stderr: ok) == .notSubscription)
        let key = Data("Logged in using an API key - sk-…\n".utf8)
        #expect(AssistantCLIAdapter.login(.codex, status: 0, stdout: Data(), stderr: key) == .notSubscription)
        #expect(AssistantCLIAdapter.login(.codex, status: 1, stdout: Data(), stderr: Data("Not logged in".utf8)) == .notSignedIn)
        #expect(AssistantCLIAdapter.isSupported(.codex, on: OperatingSystemVersion(majorVersion: 12, minorVersion: 7, patchVersion: 6)))
        #expect(!AssistantCLIAdapter.isSupported(.claudeCode, on: OperatingSystemVersion(majorVersion: 12, minorVersion: 7, patchVersion: 6)))
    }

    /// v1.20.73: nur Namen abschalten, die die installierte Fassung kennt (0.153 ohne unified_exec_tty).
    @Test func codexDisablesOnlyKnownFeatures() {
        let list = Data("apps                stable  true\nshell_tool          stable  true\nunified_exec  stable true\nNot A Feature!\n".utf8)
        let known = AssistantCLIAdapter.codexFeatureNames(list)
        #expect(known == ["apps", "shell_tool", "unified_exec"])
        let off = AssistantCLIAdapter.codexFeaturesToDisable(known: known)
        #expect(off == ["shell_tool", "unified_exec", "apps"])
        #expect(AssistantCLIAdapter.codexFeaturesToDisable(known: nil) == AssistantCLIAdapter.codexDisabledFeatures)
        let args = AssistantCLIAdapter(kind: .codex, executable: URL(fileURLWithPath: "/bin/echo"))
            .sendArguments(directory: "/tmp/d", answerFile: "/tmp/d/a.txt", knownFeatures: known)
        #expect(!args.contains("unified_exec_tty") && args.contains("shell_tool"))
    }

    @Test func codexRunsReadOnlyWithoutTools() {
        let args = AssistantCLIAdapter(kind: .codex, executable: URL(fileURLWithPath: "/bin/echo")).sendArguments(directory: "/tmp/d", answerFile: "/tmp/d/a.txt")
        #expect(args.first == "exec")
        for f in AssistantCLIAdapter.codexDisabledFeatures { #expect(args.contains(f)) }
        let sandbox = args.firstIndex(of: "--sandbox")
        #expect(sandbox != nil && args[sandbox! + 1] == "read-only")
        for flag in ["--ignore-user-config", "--ignore-rules", "--ephemeral", "--skip-git-repo-check"] { #expect(args.contains(flag)) }
        let out = args.firstIndex(of: "--output-last-message")
        #expect(out != nil && args[out! + 1] == "/tmp/d/a.txt")
    }

    @Test func serverAddresses() throws {
        let tls = try AssistantEndpoint.parse("https://chap.example.ts.net:8443/v1/")
        #expect(tls.url.absoluteString == "https://chap.example.ts.net:8443/v1/chat/completions")
        #expect(!tls.isLoopback)
        let local = try AssistantEndpoint.parse("http://127.0.0.1:11434/v1")
        #expect(local.isLoopback)
        for bad in ["http://192.168.1.5:11434/v1", "https://server/api", "https://u:p@server/v1", "https://server/v1?x=1", "ftp://server/v1", "server/v1", ""] {
            #expect(throws: AssistantError.invalidAddress) { try AssistantEndpoint.parse(bad) }
        }
    }

    @Test func serverRequestAndAnswer() throws {
        let server = AssistantServer(endpoint: try AssistantEndpoint.parse("https://s.example/v1"), model: "qwen3:32b")
        let r = try server.request([AssistantMessage(.user, "hi")])
        #expect(r.httpMethod == "POST")
        #expect(r.value(forHTTPHeaderField: "authorization") == nil)
        let body = try JSONSerialization.jsonObject(with: r.httpBody!) as! [String: Any]
        #expect(body["model"] as? String == "qwen3:32b")
        #expect(body["stream"] as? Bool == true)
        let messages = body["messages"] as! [[String: String]]
        #expect(messages.map { $0["role"]! } == ["system", "user"])
        #expect(throws: AssistantError.invalidModel) {
            try AssistantServer(endpoint: try AssistantEndpoint.parse("https://s.example/v1"), model: "").request([])
        }

        func answer(_ content: String, finish: String = "stop") -> Data {
            try! JSONSerialization.data(withJSONObject: ["choices": [["finish_reason": finish, "message": ["role": "assistant", "content": content]]]])
        }
        #expect(try AssistantServer.answerText(answer("{}")) == "{}")
        #expect(try AssistantServer.answerText(answer("<think>hmm {</think>\n{\"a\":1}")) == "\n{\"a\":1}")
        #expect(throws: AssistantError.truncated) { try AssistantServer.answerText(answer("{", finish: "length")) }
        #expect(throws: AssistantError.malformed) { try AssistantServer.answerText(Data("{}".utf8)) }
    }

    @MainActor @Test func serverRouteSendsWithoutConsentAndChecksTheAddress() async {
        let name = "fof-assistant-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        d.set(AssistantModel.Route.server.rawValue, forKey: AssistantModel.routeKey)
        d.set("qwen3:32b", forKey: AssistantModel.serverModelKey)
        d.set("https://s.example/v1", forKey: AssistantModel.serverBaseKey)
        d.set(AssistantModel.Workflow.oneShot.rawValue, forKey: AssistantModel.workflowKey)
        let seen = DestinationLog()
        let model = AssistantModel(engine: nil, defaults: d, context: { AssistantContext() },
                                   sender: { dest, _ in await seen.add(dest); return minimal }, statusChecker: { _ in .ready }, copy: { _ in })
        model.serverBase = "http://127.0.0.1:11434/v1"
        model.wish = "x"
        model.send()
        for _ in 0..<200 where model.isBusy || model.state == .idle || model.state == .sessionEnded { try? await Task.sleep(nanoseconds: 10_000_000) }
        #expect(model.state == .proposal)
        let first = await seen.list.first
        if case .server(let e, let m, _)? = first { #expect(e.isLoopback && m == "qwen3:32b") } else { Issue.record("kein Serverziel") }
        model.serverBase = "http://10.0.0.2/v1"
        model.wish = "y"
        model.send()
        #expect(model.state == .failed(.invalidAddress))
        #expect(model.wish == "y", "abgelehnte Adresse: Nachricht bleibt im Feld")
    }
}

private actor DestinationLog {
    var list: [AssistantModel.Destination] = []
    func add(_ d: AssistantModel.Destination) { list.append(d) }
}

private actor MessageLog {
    var texts: [String] = []
    func add(_ t: String) { texts.append(t) }
}

private actor SentLog {
    var counts: [Int] = []
    func add(_ n: Int) { counts.append(n) }
}

@MainActor @Suite(.serialized) struct AssistantAdoptTests {

    @Test func patternAdoptIsOneUndoStepWithFreshIdentities() throws {
        let engine = SequencerEngine()
        let um = engine.documentUndo; um.groupsByEvent = false
        engine.undoManager = um
        let ctx = engine.assistantContext()
        let json = #"{"version":1,"patterns":[{"timeSignature":"7/8","tracks":[{"name":"Kick","type":"drums","output":"midi","steps":14,"hits":"x.....x......."}]}]}"#
        guard case .proposal(let p) = ProjectAssistant.check(answer: json, context: ctx, target: .pattern(1)) else {
            Issue.record("kein Vorschlag"); return
        }
        let old = engine.patterns[1]
        um.beginUndoGrouping()
        #expect(engine.adoptAssistantPattern(p.data, at: 1, fingerprint: p.fingerprint) == .adopted)
        um.endUndoGrouping()
        let new = engine.patterns[1]
        #expect(new !== old)
        #expect(new.name == "B")
        #expect(new.tracks.count == 1 && new.tracks[0].name == "Kick")
        #expect(!engine.patterns[0].tracks.contains { $0.row == new.tracks[0].row })   // „Kick“ gab es noch nicht: neue Zeile
        #expect(new.timeSignature == TimeSignature(numerator: 7, denominator: 8))
        #expect(engine.currentPatternIndex == 1)
        #expect(engine.hasUnsavedChanges)
        // Zweimal übernehmen ergibt verschiedene Identitäten.
        // Ohne offene Gruppe wirft der UndoManager (groupsByEvent = false) eine ObjC-Ausnahme.
        guard case .proposal(let p2) = ProjectAssistant.check(answer: json, context: engine.assistantContext(), target: .pattern(2)) else {
            Issue.record("kein Vorschlag C"); return
        }
        um.beginUndoGrouping()
        #expect(engine.adoptAssistantPattern(p2.data, at: 2, fingerprint: p2.fingerprint) == .adopted)
        um.endUndoGrouping()
        #expect(engine.patterns[2].tracks[0].id != new.tracks[0].id)
        um.undo()          // Platz C
        um.undo()          // Platz B
        #expect(engine.patterns[1] === old)
    }

    @Test func changedChannelsAreRefusedBeforeReplacing() throws {
        let engine = SequencerEngine()
        let json = #"{"version":1,"patterns":[{"tracks":[{"name":"Kick","type":"drums","output":"midi","steps":4,"hits":"x..."}]}]}"#
        guard case .proposal(let p) = ProjectAssistant.check(answer: json, context: engine.assistantContext(), target: .pattern(1)) else {
            Issue.record("kein Vorschlag"); return
        }
        _ = engine.rack.addChannel(name: "Neu")
        let before = engine.patterns[1]
        #expect(engine.adoptAssistantPattern(p.data, at: 1, fingerprint: p.fingerprint) == .changed)
        #expect(engine.patterns[1] === before)
    }

    @Test func projectAdoptKeepsInstrumentsAndTheirAuxButNoLoops() throws {
        let engine = SequencerEngine()
        var inst = InstrumentChannelData(name: "Synth")
        inst.volume = 0.5
        let aux = InstrumentChannelData(name: "Synth 3", source: .aux(AuxInput(channel: inst.id, bus: 2)))
        let orphan = InstrumentChannelData(name: "Weg", source: .aux(AuxInput(channel: UUID(), bus: 1)))
        engine.rack.replaceAll([inst, aux, orphan])
        _ = engine.rack.addAudioLoopChannel(name: "Loop")
        guard case .proposal(let p) = ProjectAssistant.check(answer: minimal, context: engine.assistantContext(), target: .newProject) else {
            Issue.record("kein Vorschlag"); return
        }
        engine.switchPattern(3)
        #expect(engine.loadAssistantProject(p.data))
        #expect(engine.rack.channels.map(\.name) == ["Synth", "Synth 3"])
        #expect(engine.rack.channels.first?.volume == 0.5)
        #expect(engine.currentPatternIndex == 0)
    }

    @Test func projectAdoptKeepsInstrumentChannelsAndIsUnsaved() throws {
        let engine = SequencerEngine()
        let ctx = engine.assistantContext()
        guard case .proposal(let p) = ProjectAssistant.check(answer: AssistantGuide.examples[0], context: ctx, target: .newProject) else {
            Issue.record("kein Vorschlag"); return
        }
        #expect(engine.loadAssistantProject(p.data))
        #expect(engine.bpm == 124)
        #expect(engine.patterns.count == Pattern.slotNames.count)
        #expect(engine.patterns[0].tracks.map(\.name) == ["Kick", "Clap", "Hat", "Bass", "Cutoff"])
        #expect(engine.arrangementModel?.clips.isEmpty == false && engine.playSong.isActive)
        #expect(engine.hasUnsavedChanges)
        #expect(engine.currentPresetURL == nil)
    }
}

// MARK: - Prüfung 12

struct AssistantGroupingTests {
    @Test func groupingNumbersCannotOverflowOrBeEmpty() {
        func json(_ g: String) -> String {
            #"{"version":1,"tempo":120,"patterns":[{"timeSignature":"7/8","grouping":"G","tracks":[{"name":"K","type":"drums","output":"midi","steps":7,"hits":"x......"}]}]}"#
                .replacingOccurrences(of: "G", with: g)
        }
        for g in ["9223372036854775807+9223372036854775807", "9223372036854775807+1", "3++4", "+3+4", "3+4+", "4+4", "7+0"] {
            #expect(problems(json(g)).contains { $0.hasPrefix("patterns[0].grouping") }, "\(g)")
        }
        if case .failure(let p) = compile(json("3+4")) { Issue.record("3+4 abgelehnt: \(p.lines)") }
        #expect(!TimeSignature.isValidGrouping([Int.max, Int.max], numerator: 7))
        #expect(TimeSignature.parseGrouping("3++4") == nil)
    }
}

/// Antwort eines gedachten Servers über die `protocolClasses`-Naht (echter URLSession-Pfad).
final class StubServerProtocol: URLProtocol {
    struct Reply { var status: Int; var headers: [String: String] = [:]; var chunks: [Data] }
    nonisolated(unsafe) static var reply = Reply(status: 200, chunks: [])
    nonisolated(unsafe) static var delivered = 0
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let r = Self.reply
        let response = HTTPURLResponse(url: request.url!, statusCode: r.status, httpVersion: "HTTP/1.1", headerFields: r.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for c in r.chunks { Self.delivered += c.count; client?.urlProtocol(self, didLoad: c) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite(.serialized) struct AssistantServerTransferTests {
    let server = AssistantServer(endpoint: try! AssistantEndpoint.parse("https://example.invalid/v1"), model: "qwen")
    let messages = [AssistantMessage(.user, "Wunsch")]
    func run(_ reply: StubServerProtocol.Reply) async -> Result<String, AssistantError> {
        StubServerProtocol.reply = reply
        StubServerProtocol.delivered = 0
        let session = AssistantServer.makeSession(protocolClasses: [StubServerProtocol.self])
        defer { session.invalidateAndCancel() }
        do { return .success(try await server.send(messages, session: session)) }
        catch let e as AssistantError { return .failure(e) }
        catch { return .failure(.transport) }
    }
    static func body(_ text: String) -> Data {
        try! JSONSerialization.data(withJSONObject: ["choices": [["finish_reason": "stop", "message": ["role": "assistant", "content": text]]]])
    }

    @Test func normalAnswerInSeveralChunks() async {
        let d = Self.body("```json\n{\"version\":1}\n```")
        let half = d.count / 2
        let r = await run(.init(status: 200, chunks: [d.prefix(half), d.suffix(from: half)]))
        guard case .success(let text) = r else { Issue.record("\(r)"); return }
        #expect(text.contains("\"version\""))
    }

    @Test func oversizedAnswerWithoutLengthIsRefused() async {
        let chunk = Data(repeating: 0x20, count: 256 * 1024)
        let r = await run(.init(status: 200, chunks: Array(repeating: chunk, count: 6)))
        #expect(r == .failure(.responseTooLarge))
    }

    @Test func announcedOversizeIsRefusedBeforeTheBody() async {
        let r = await run(.init(status: 200, headers: ["Content-Length": "\(8 * 1024 * 1024)"], chunks: [Data("{}".utf8)]))
        #expect(r == .failure(.responseTooLarge))
    }

    @Test func largeErrorPageEndsWithTheStatus() async {
        let r = await run(.init(status: 500, chunks: Array(repeating: Data(repeating: 0x41, count: 512 * 1024), count: 4)))
        #expect(r == .failure(.server(500)))
    }

    @Test func redirectAndAuthChallengeAreRefused() async {
        #expect(await run(.init(status: 302, headers: ["Location": "https://elsewhere.invalid/v1/chat/completions"], chunks: [])) == .failure(.redirected))
        #expect(await run(.init(status: 401, headers: ["WWW-Authenticate": "Basic realm=x"], chunks: [])) == .failure(.unauthorized))
    }

    @Test func onlyPlainAssistantTextCounts() {
        func parse(_ message: [String: Any]) -> AssistantError? {
            let d = try! JSONSerialization.data(withJSONObject: ["choices": [["finish_reason": "stop", "message": message]]])
            do { _ = try AssistantServer.answerText(d); return nil } catch let e as AssistantError { return e } catch { return .transport }
        }
        #expect(parse(["role": "assistant", "content": "{\"version\":1}"]) == nil)
        #expect(parse(["role": "assistant", "content": "{\"version\":1}", "tool_calls": NSNull()]) == nil)
        #expect(parse(["role": "tool", "content": "{}"]) == .unexpectedContent)
        #expect(parse(["role": "assistant", "content": "{}", "function_call": ["name": "x"]]) == .unexpectedContent)
        #expect(parse(["role": "assistant", "content": "{}", "tool_calls": [["id": "1"]]]) == .unexpectedContent)
    }
}

@MainActor @Suite(.serialized) struct AssistantTransportTests {
    static let sevenEighths = #"{"version":1,"patterns":[{"timeSignature":"7/8","tracks":[{"name":"Kick","type":"drums","output":"midi","steps":14,"hits":"x.....x......."}]}]}"#
    static let fiveFour = #"{"version":1,"patterns":[{"timeSignature":"5/4","tracks":[{"name":"Rim","type":"drums","output":"midi","steps":20,"hits":"x...................","note":37}]}]}"#

    func proposal(_ json: String, _ engine: SequencerEngine, slot: Int) -> ProjectAssistant.Proposal? {
        guard case .proposal(let p) = ProjectAssistant.check(answer: json, context: engine.assistantContext(), target: .pattern(slot)) else { return nil }
        return p
    }

    /// Codex R12-03 (2): 0xFA im Besitzfenster beim Tausch auf einen anderen Platz startet den
    /// neuen Platz mit dem neuen Inhalt.
    @Test func externalStartInTheWindowStartsTheNewSlot() throws {
        let engine = SequencerEngine()
        engine.setClockMode(.external)
        defer { engine.stop() }
        let p = try #require(proposal(Self.sevenEighths, engine, slot: 2))
        engine._armPausePoint = { engine._receiveRT(.start) }
        #expect(engine.adoptAssistantPattern(p.data, at: 2, fingerprint: p.fingerprint) == .adopted)
        engine._armPausePoint = nil
        #expect(engine._isPlayingRT)
        let active = try #require(engine._publishedActive)
        #expect(active.pattern == 2 && active.tracks == 1)
        #expect(active.meter == TimeSignature(numerator: 7, denominator: 8))
        #expect(engine.currentPatternIndex == 2)
    }

    /// Codex R12-05: jede Vorbereitung einer EXT-Sitzung beim Projektwechsel sieht den fertigen Stand.
    @Test func newProjectArmsOnlyTheFinishedProject() throws {
        let engine = SequencerEngine()
        engine.setClockMode(.external)
        defer { engine.stop() }
        engine.switchPattern(3)
        let json = #"{"version":1,"tempo":120,"patterns":[{"tracks":[{"name":"Neu","type":"drums","output":"midi","steps":4,"hits":"x..."}]}]}"#
        guard case .proposal(let p) = ProjectAssistant.check(answer: json, context: engine.assistantContext(), target: .newProject) else {
            Issue.record("kein Vorschlag"); return
        }
        var seen: [(String?, Int)] = []
        engine._armPausePoint = { seen.append((engine.patterns[0].tracks.first?.name, engine.currentPatternIndex)) }
        #expect(engine.loadAssistantProject(p.data))
        engine._armPausePoint = nil
        #expect(!seen.isEmpty)
        #expect(seen.allSatisfy { $0.0 == "Neu" && $0.1 == 0 }, "\(seen)")
        #expect(engine._extArmed)
    }

}

@MainActor @Suite(.serialized) struct AssistantSaveBindingTests {
    /// Codex R12-02: ein alter Speicherrückruf ändert das inzwischen geöffnete Dokument nicht.
    @Test func staleSaveCallbackDoesNotTouchTheOpenDocument() async throws {
        let engine = SequencerEngine()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("A.fof")
        engine.currentPresetURL = a
        engine.hasUnsavedChanges = true
        var resume: (() -> Void)?
        engine._parkSave = { resume = $0 }
        var result: Bool?
        engine.savePresetInPlace { result = $0 }
        let r = try #require(resume)
        // Inzwischen B: sauber geladen, gleiches (leeres) Rack.
        let b = try #require(engine.saveData())
        #expect(engine.loadData(b))
        let bURL = dir.appendingPathComponent("B.fof")
        engine.currentPresetURL = bURL
        #expect(!engine.hasUnsavedChanges)
        engine.hasUnsavedChanges = true
        r()
        #expect(result == false)
        #expect(engine.currentPresetURL == bURL)
        #expect(engine.hasUnsavedChanges, "Änderung von B bleibt markiert")
    }

    /// Ein zurückgenommener Vorschlag ersetzt nichts.
    @Test func withdrawnProposalReplacesNothing() throws {
        let engine = SequencerEngine()
        guard case .proposal(let p) = ProjectAssistant.check(answer: minimal, context: engine.assistantContext(), target: .newProject) else {
            Issue.record("kein Vorschlag"); return
        }
        let before = engine.patterns[0]
        var outcome: AssistantAdoptOutcome?
        engine.adoptAssistantProject(p.data, fingerprint: p.fingerprint, isWanted: { false }) { outcome = $0 }
        #expect(outcome == .cancelled)
        #expect(engine.patterns[0] === before)
    }
}

// MARK: - Prüfung 13

@MainActor @Suite(.serialized) struct AssistantProjectOwnershipTests {
    /// Codex R13-01: ohne Besitz des ruhenden Transports wird kein Projekt ersetzt.
    @Test func projectChangeWithoutOwnershipIsRefused() {
        let engine = SequencerEngine()
        engine.setClockMode(.external)
        defer { engine.stop() }
        guard case .proposal(let p) = ProjectAssistant.check(answer: minimal, context: engine.assistantContext(), target: .newProject) else {
            Issue.record("kein Vorschlag"); return
        }
        let before = engine.patterns
        engine._quiescentDecideHook = { engine._receiveRT(.start) }
        #expect(!engine.loadAssistantProject(p.data))
        #expect(engine._isPlayingRT)
        #expect(zip(engine.patterns, before).allSatisfy { $0 === $1 })
        #expect(engine.lastErrorMessage == engine.strings.errPresetLoad(engine.strings.errTransportBusy))
    }

    /// Codex R13-03: ein alter Speichervorgang schreibt nicht über die Datei, aus der das offene
    /// Dokument inzwischen neu geladen wurde.
    @Test func staleSaveDoesNotOverwriteTheReloadedFile() throws {
        let engine = SequencerEngine()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("A.fof")
        let original = try #require(engine.saveData())
        try original.write(to: a)
        engine.currentPresetURL = a
        engine.bpm = 133
        engine.hasUnsavedChanges = true
        var resume: (() -> Void)?
        engine._parkSave = { resume = $0 }
        var result: Bool?
        engine.savePresetInPlace { result = $0 }
        let r = try #require(resume)
        #expect(engine.loadData(try Data(contentsOf: a)))
        engine.currentPresetURL = a
        r()
        #expect(result == false)
        #expect(try Data(contentsOf: a) == original, "Datei unverändert")
        #expect(!engine.hasUnsavedChanges)
    }
}

// MARK: - Prüfung 14

// MARK: - Taktvertrag „nur im Stillstand“ (v1.20.62)

@MainActor @Suite(.serialized) struct StoppedOnlyMeterTests {
    static let three = TimeSignature(numerator: 3, denominator: 4)
    static let seven = TimeSignature(numerator: 7, denominator: 8)
    static let sevenRecipe = #"{"version":1,"patterns":[{"timeSignature":"7/8","tracks":[{"name":"Kick","type":"drums","output":"midi","steps":14,"hits":"x.....x......."}]}]}"#
    static let commonRecipe = #"{"version":1,"patterns":[{"tracks":[{"name":"Kick","type":"drums","output":"midi","steps":16,"hits":"x...x...x...x..."}]}]}"#

    func proposal(_ json: String, _ engine: SequencerEngine, slot: Int) -> ProjectAssistant.Proposal? {
        guard case .proposal(let p) = ProjectAssistant.check(answer: json, context: engine.assistantContext(), target: .pattern(slot)) else { return nil }
        return p
    }
    func grouped(_ um: UndoManager, _ body: () -> Void) { um.beginUndoGrouping(); body(); um.endUndoGrouping() }

    /// R24-03: Eine noch abschließende Aufnahme sperrt auch im Stillstand jedes geschützte Undo/Redo;
    /// die ältere Taktart-Gruppe bleibt erhalten, bis die Aufnahme da ist.
    @Test func undoWaitsForAFinishingTakeEvenWhenStopped() {
        let engine = SequencerEngine()
        let um = engine.documentUndo; um.groupsByEvent = false
        engine.undoManager = um
        grouped(um) { engine.setTimeSignatureUndoable(Self.three, actionName: "T") }
        #expect(engine.patterns[0].timeSignature == Self.three)
        engine.rack.loops._holdTakeUnsettled = true
        um.undo(); um.undo()
        #expect(engine.patterns[0].timeSignature == Self.three, "zweites Undo überholt die Aufnahme nicht")
        #expect(um.canUndo)
        #expect(engine.transportState.transportHint == engine.strings.undoTakeFinishing)
        engine.rack.loops._holdTakeUnsettled = false
        um.undo()
        #expect(engine.patterns[0].timeSignature == .common)
        engine.rack.loops._holdTakeUnsettled = true
        um.redo()
        #expect(engine.patterns[0].timeSignature == .common, "Redo ebenso gesperrt")
        engine.rack.loops._holdTakeUnsettled = false
    }

    /// Während der Wiedergabe ändert eine Taktwahl nichts, auch keinen Undo-Stapel.
    @Test func meterChoiceWhilePlayingChangesNothing() {
        let engine = SequencerEngine()
        let um = engine.documentUndo; um.groupsByEvent = false
        engine.undoManager = um
        let lane = engine.patterns[0].tracks[0].lane
        lane.stepLengthNumerator = 16; lane.stepLengthDenominator = 1
        engine.play()
        defer { engine.stop() }
        #expect(!engine.canChangeMeter)
        grouped(um) { engine.setTimeSignatureUndoable(Self.three, actionName: "T") }
        #expect(engine.patterns[0].timeSignature == .common && lane.stepLengthNumerator == 16)
        #expect(engine._publishedActive?.meter == .common)
        #expect(engine.transportState.pendingTimeSignature == nil)
        #expect(!um.canUndo || um.undoActionName != "T")
    }

    /// EXT-Standby: gewinnt der Start vor dem Besitz, bleibt die Taktart.
    @Test func meterChoiceLosingTheStartRaceChangesNothing() {
        let engine = SequencerEngine()
        engine.setClockMode(.external)
        defer { engine.stop() }
        engine._quiescentDecideHook = { engine._receiveRT(.start) }
        engine.setTimeSignatureUndoable(Self.three, actionName: "T")
        #expect(engine._isPlayingRT)
        #expect(engine.patterns[0].timeSignature == .common && engine._publishedActive?.meter == .common)
    }

    /// EXT-Standby: ein Start im Fenster der Vorbereitung startet schon mit der neuen Taktart.
    @Test func meterChoiceInStandbyArmsTheNewMeter() {
        let engine = SequencerEngine()
        engine.setClockMode(.external)
        defer { engine.stop() }
        engine._armPausePoint = { engine._receiveRT(.start) }
        engine.setTimeSignatureUndoable(Self.seven, actionName: "T")
        engine._armPausePoint = nil
        #expect(engine._isPlayingRT)
        #expect(engine.patterns[0].timeSignature == Self.seven && engine._publishedActive?.meter == Self.seven)
    }

    /// Assistent während der Wiedergabe: andere Taktart abgelehnt, gleiche sofort.
    @Test func assistantWhilePlayingOnlyInTheSlotMeter() throws {
        let engine = SequencerEngine()
        let seven = try #require(proposal(Self.sevenRecipe, engine, slot: 0))
        let common = try #require(proposal(Self.commonRecipe, engine, slot: 0))
        engine.play()
        defer { engine.stop() }
        let before = engine.patterns[0]
        #expect(engine.adoptAssistantPattern(seven.data, at: 0, fingerprint: seven.fingerprint) == .meterWhilePlaying)
        #expect(engine.patterns[0] === before)
        // Ab v1.20.65 auch bei gleicher Taktart: ganzes Pattern nur im Stillstand.
        #expect(engine.adoptAssistantPattern(common.data, at: 0, fingerprint: common.fingerprint) == .meterWhilePlaying)
        #expect(engine.patterns[0] === before)
    }

    /// Start gewinnt vor dem Besitz: ein Pattern mit anderer Taktart wird nicht eingesetzt.
    @Test func assistantLosingTheStartRaceIsRefused() throws {
        let engine = SequencerEngine()
        engine.setClockMode(.external)
        defer { engine.stop() }
        let p = try #require(proposal(Self.sevenRecipe, engine, slot: 0))
        let before = engine.patterns[0]
        engine._quiescentDecideHook = { engine._receiveRT(.start) }
        #expect(engine.adoptAssistantPattern(p.data, at: 0, fingerprint: p.fingerprint) == .busy)
        #expect(engine._isPlayingRT && engine.patterns[0] === before)
    }

    /// Pattern einsetzen (⌘V) mit anderer Taktart während der Wiedergabe: abgelehnt, nicht modal.
    @Test func pasteWithOtherMeterWhilePlayingIsRefused() {
        let engine = SequencerEngine()
        engine.switchPattern(1)
        engine.setTimeSignatureUndoable(Self.seven, actionName: "T")
        engine.copyCurrentPattern()
        engine.switchPattern(0)
        let before = engine.patterns[0]
        engine.play()
        defer { engine.stop() }
        engine.pasteToCurrentPattern()
        #expect(engine.patterns[0] === before)
        #expect(engine.transportState.transportHint == engine.strings.patternStopFirst)
    }

    /// Undo/Redo einer Taktänderung während der Wiedergabe halten zuerst an und wirken dann.
    @Test func undoOfAMeterChangeStopsAndApplies() {
        let engine = SequencerEngine()
        let um = engine.documentUndo; um.groupsByEvent = false
        engine.undoManager = um
        let lane = engine.patterns[0].tracks[0].lane
        lane.stepLengthNumerator = 16; lane.stepLengthDenominator = 1
        grouped(um) { engine.setTimeSignatureUndoable(Self.three, actionName: "T") }
        let converted = lane.stepLengthNumerator
        engine.play()
        defer { engine.stop() }
        um.undo()
        #expect(!engine.isPlaying)
        #expect(engine.patterns[0].timeSignature == .common && lane.stepLengthNumerator == 16)
        engine.play()
        um.redo()
        #expect(!engine.isPlaying)
        #expect(engine.patterns[0].timeSignature == Self.three && lane.stepLengthNumerator == converted)
        #expect(engine._unguardedTransportUndo == 0)
    }

    /// Undo eines Assistenten-Patterns mit anderer Taktart während der Wiedergabe: anhalten, dann wirken.
    @Test func undoOfAnAdoptedPatternWithOtherMeterStopsAndApplies() throws {
        let engine = SequencerEngine()
        let um = engine.documentUndo; um.groupsByEvent = false
        engine.undoManager = um
        let original = engine.patterns[0]
        let p = try #require(proposal(Self.sevenRecipe, engine, slot: 0))
        grouped(um) { #expect(engine.adoptAssistantPattern(p.data, at: 0, fingerprint: p.fingerprint) == .adopted) }
        #expect(engine.patterns[0].timeSignature == Self.seven)
        engine.play()
        defer { engine.stop() }
        um.undo()
        #expect(!engine.isPlaying && engine.patterns[0] === original)
        #expect(engine._publishedActive?.meter == .common)
    }

    /// R19: der Master gewinnt das Besitzfenster des Undo — nichts geändert, der Stapel bleibt,
    /// Hinweis; ein zweites Undo hält an und wirkt.
    @Test func undoLosingOwnershipToTheMasterChangesNothing() {
        let engine = SequencerEngine()
        let um = engine.documentUndo; um.groupsByEvent = false
        engine.undoManager = um
        engine.setClockMode(.external)
        defer { engine.stop() }
        grouped(um) { engine.setTimeSignatureUndoable(Self.seven, actionName: "T") }
        engine._quiescentDecideHook = { engine._receiveRT(.start) }
        um.undo()
        #expect(engine._isPlayingRT)
        #expect(engine.patterns[0].timeSignature == Self.seven && engine._publishedActive?.meter == Self.seven)
        #expect(um.canUndo && !um.canRedo && TransportUndoTag.plain(um.undoActionName) == "T")
        #expect(engine.transportState.transportHint == engine.strings.undoTransportBusy)
        um.undo()
        #expect(engine.patterns[0].timeSignature == .common && engine._publishedActive?.meter == .common)
        #expect(um.canRedo && engine._unguardedTransportUndo == 0)
    }

    /// R19-01: ein abgelehntes Undo bleibt nicht liegen — Laden danach ändert nichts am neuen Projekt.
    @Test func refusedUndoLeavesNothingForTheNextDocument() throws {
        let engine = SequencerEngine()
        let um = engine.documentUndo; um.groupsByEvent = false
        engine.undoManager = um
        engine.setClockMode(.external)
        defer { engine.stop() }
        let data = try #require(engine.saveData())
        let p = try #require(proposal(Self.sevenRecipe, engine, slot: 0))
        grouped(um) { #expect(engine.adoptAssistantPattern(p.data, at: 0, fingerprint: p.fingerprint) == .adopted) }
        engine._quiescentDecideHook = { engine._receiveRT(.start) }
        um.undo()                                                   // abgelehnt
        engine.stop()
        #expect(engine.loadData(data))
        let loaded = engine.patterns[0]
        #expect(engine.patterns[0] === loaded && !engine.hasUnsavedChanges)
        #expect(engine.patterns[0].timeSignature == .common)
    }

    /// R18-03: eine abgelehnte Taktwahl lässt Undo- und Redo-Stapel unberührt; im Stillstand
    /// entsteht danach genau ein Eintrag.
    @Test func refusedMeterKeepsTheHistory() {
        let engine = SequencerEngine()
        let um = engine.documentUndo; um.groupsByEvent = false
        engine.undoManager = um
        grouped(um) { engine.setTimeSignatureUndoable(Self.seven, actionName: "A") }
        grouped(um) { engine.setTimeSignatureUndoable(Self.three, actionName: "B") }
        um.undo()                                                  // B auf Redo
        engine.play()
        #expect(!engine.setTimeSignatureUndoable(.common, actionName: "C"))
        #expect(engine.transportState.transportHint == engine.strings.meterStopFirst)
        #expect(TransportUndoTag.plain(um.undoActionName) == "A" && TransportUndoTag.plain(um.redoActionName) == "B")
        engine.stop()
        #expect(engine.patterns[0].timeSignature == Self.seven)
        grouped(um) { #expect(engine.setTimeSignatureUndoable(.common, actionName: "C")) }
        #expect(TransportUndoTag.plain(um.undoActionName) == "C" && !um.canRedo)
        um.undo()
        #expect(TransportUndoTag.plain(um.undoActionName) == "A")
    }

    /// R18-02: Patternwahl, während der Master gerade startet: nichts gewählt, Hinweis.
    @Test func patternChoiceLosingTheStartRaceIsRefused() {
        let engine = SequencerEngine()
        engine.setClockMode(.external)
        defer { engine.stop() }
        engine.switchPattern(1)
        engine.setTimeSignatureUndoable(Self.seven, actionName: "T")
        engine.switchPattern(0)
        engine._quiescentDecideHook = { engine._receiveRT(.start) }
        engine.switchPattern(1)
        #expect(engine._isPlayingRT && engine.currentPatternIndex == 0)
        #expect(engine._publishedActive?.meter == .common && engine.timeSignature == .common)
        #expect(engine.transportState.transportHint == engine.strings.patternSwitchBusy)
    }

    /// R20-03: auch ein Pattern gleicher Taktart nur im Stillstand; Undo davon hält zuerst an.
    @Test func sameMeterPasteWhilePlayingIsRefusedAndItsUndoStops() {
        let engine = SequencerEngine()
        let um = engine.documentUndo; um.groupsByEvent = false
        engine.undoManager = um
        engine.copyCurrentPattern()
        let before = engine.patterns[0]
        engine.play()
        grouped(um) { engine.pasteToCurrentPattern() }
        #expect(engine.patterns[0] === before && engine.isPlaying)
        #expect(engine.transportState.transportHint == engine.strings.patternStopFirst)
        engine.stop()
        grouped(um) { engine.pasteToCurrentPattern() }
        #expect(engine.patterns[0] !== before)
        engine.play()
        defer { engine.stop() }
        um.undo()
        #expect(engine.patterns[0] === before && !engine.isPlaying)
    }

    /// R20-01: eine Gruppe aus Taktwahl und gewöhnlicher Eingabe behält den Transportvertrag,
    /// gleich in welcher Reihenfolge; ohne Besitz bleiben Modell und beide Stapel.
    @Test(arguments: [false, true]) func mixedGroupKeepsTheContract(meterFirst: Bool) {
        let engine = SequencerEngine()
        let um = engine.documentUndo; um.groupsByEvent = false
        engine.undoManager = um
        engine.setClockMode(.external)
        defer { engine.stop() }
        let td = engine.patterns[0].tracks[0]
        let oldCount = td.lane.stepCount
        grouped(um) {
            func edit() { ModelWriter().apply(.setStepCount(trackID: td.id, old: oldCount, new: 8), to: td, undoManager: um) }
            if !meterFirst { edit() }
            engine.setTimeSignatureUndoable(Self.seven, actionName: "T")
            if meterFirst { edit() }
        }
        #expect(TransportUndoTag.isMarked(um.undoActionName))
        engine._quiescentDecideHook = { engine._receiveRT(.start) }
        um.undo()
        #expect(td.lane.stepCount == 8 && engine.patterns[0].timeSignature == Self.seven)
        #expect(um.canUndo && !um.canRedo)
        um.undo()                                                       // jetzt mit Anhalten
        #expect(td.lane.stepCount == oldCount && engine.patterns[0].timeSignature == .common)
        #expect(TransportUndoTag.isMarked(um.redoActionName), "auch die Gegenrichtung")
    }

    /// Nach einer markierten Gruppe ist die nächste, gewöhnliche Gruppe nicht markiert; ihr Undo
    /// läuft im Lauf ohne Anhalten.
    @Test func markDoesNotLeakIntoTheNextGroup() {
        let engine = SequencerEngine()
        let um = DocumentUndoManager(); um.groupsByEvent = false
        engine.undoManager = um
        grouped(um) { engine.setTimeSignatureUndoable(Self.seven, actionName: "T") }
        let td = engine.patterns[0].tracks[0]
        let n = td.lane.stepCount
        grouped(um) { ModelWriter().apply(.setStepCount(trackID: td.id, old: n, new: 8), to: td, undoManager: um) }
        #expect(!TransportUndoTag.isMarked(um.undoActionName))
        engine.play()
        defer { engine.stop() }
        um.undo()
        #expect(engine.isPlaying && td.lane.stepCount == n)
        #expect(TransportUndoTag.isMarked(um.undoActionName))
    }

    /// R21-04: auch ein Redo der Mischgruppe wird ohne Besitz abgewiesen; danach ist die nächste
    /// gewöhnliche Gruppe unmarkiert, Laden leert alles.
    @Test func refusedRedoKeepsBothStacks() throws {
        let engine = SequencerEngine()
        let um = engine.documentUndo; um.groupsByEvent = false
        engine.undoManager = um
        engine.setClockMode(.external)
        defer { engine.stop() }
        let data = try #require(engine.saveData())
        let td = engine.patterns[0].tracks[0]
        let n = td.lane.stepCount
        grouped(um) {
            engine.setTimeSignatureUndoable(Self.seven, actionName: "T")
            ModelWriter().apply(.setStepCount(trackID: td.id, old: n, new: 8), to: td, undoManager: um)
        }
        um.undo()
        #expect(engine.patterns[0].timeSignature == .common && td.lane.stepCount == n && um.canRedo)
        engine._quiescentDecideHook = { engine._receiveRT(.start) }
        um.redo()
        #expect(engine.patterns[0].timeSignature == .common && td.lane.stepCount == n)
        #expect(um.canRedo && !um.canUndo && TransportUndoTag.isMarked(um.redoActionName))
        engine.stop()
        grouped(um) { ModelWriter().apply(.setStepCount(trackID: td.id, old: n, new: 4), to: td, undoManager: um) }
        #expect(!TransportUndoTag.isMarked(um.undoActionName))
        #expect(engine.loadData(data))
        #expect(!um.canUndo && !um.canRedo)
    }

    /// R21-02: Menütitel kommen nachgelagert, nie aus der Checkpoint-Mitteilung selbst.
    @Test func menuTitlesFollowAfterTheChange() async throws {
        let engine = SequencerEngine()
        let um = engine.documentUndo; um.groupsByEvent = false
        engine.undoManager = um
        grouped(um) { engine.setTimeSignatureUndoable(Self.seven, actionName: "T") }
        for _ in 0..<5 { _ = um.canRedo; _ = um.canUndo }
        try await Task.sleep(nanoseconds: 20_000_000)
        #expect(um.menuState.undoTitle?.contains("T") == true && um.menuState.redoTitle == nil)
        um.undo()
        try await Task.sleep(nanoseconds: 20_000_000)
        #expect(um.menuState.undoTitle == nil && um.menuState.redoTitle?.contains("T") == true)
        um.removeAllActions()
        try await Task.sleep(nanoseconds: 20_000_000)
        #expect(um.menuState.undoTitle == nil && um.menuState.redoTitle == nil)
        // R22-02: ohne neue Änderung keine weiteren Auffrischungen, obwohl Main weiterläuft.
        let n = um._menuRefreshCount
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(um._menuRefreshCount == n)
    }

    /// R20-02: ein fremder Undo-Manager bekommt keinen Schritt mit Transportvertrag.
    @Test func foreignUndoManagerGetsNoGuardedStep() {
        let engine = SequencerEngine()
        let um = UndoManager(); um.groupsByEvent = false
        engine.undoManager = um
        grouped(um) { engine.setTimeSignatureUndoable(Self.seven, actionName: "T") }
        #expect(engine.patterns[0].timeSignature == Self.seven && um.undoActionName.isEmpty)
    }

    /// Speichern sieht immer genau das Modell, das auch spielt.
    @Test func savedMeterIsThePlayedMeter() throws {
        let engine = SequencerEngine()
        engine.setTimeSignatureUndoable(Self.seven, actionName: "T")
        engine.play()
        defer { engine.stop() }
        guard let d = engine.saveData(), case .success(.modern(let f)) = PresetManager().decode(d) else { Issue.record("nicht lesbar"); return }
        #expect(f.patterns[0].timeSignature == Self.seven && engine._publishedActive?.meter == Self.seven)
        #expect(f.timeSignature == Self.seven)
    }


    /// R14-02: Paste im EXT-Standby mit gleicher Taktart — die vorbereitete Sitzung trägt das neue Pattern.
    @Test func pasteInExternalStandbyPreparesTheNewPattern() throws {
        let engine = SequencerEngine()
        engine.setClockMode(.external)
        defer { engine.stop() }
        let copy = Pattern(name: "X")
        engine.clipboard = copy
        let before = engine._publishedSession
        engine.pasteToCurrentPattern()
        #expect(engine._extArmed)
        #expect(engine._publishedSession != before, "neue Sitzung vorbereitet")
        #expect(try #require(engine._publishedActive).tracks == engine.patterns[0].tracks.count)
    }


    /// R14-03: „Neu“ ohne Besitz des ruhenden Transports ersetzt nichts.
    @Test func newProjectWithoutOwnershipIsRefused() {
        let engine = SequencerEngine()
        engine.setClockMode(.external)
        defer { engine.stop() }
        let before = engine.patterns
        engine._quiescentDecideHook = { engine._receiveRT(.start) }
        #expect(!engine.resetToNewProject())
        #expect(engine._isPlayingRT)
        #expect(zip(engine.patterns, before).allSatisfy { $0 === $1 })
    }
}

// MARK: - Instrumente, Effekte, CC-Regler (v1.20.70)

@MainActor @Suite(.serialized) struct AssistantInstrumentTests {
    static func ref(_ type: UInt32, _ sub: UInt32, _ name: String) -> PluginRef {
        PluginRef(description: AudioComponentDescription(componentType: type, componentSubType: sub, componentManufacturer: 0x41636d65,
                                                         componentFlags: 0, componentFlagsMask: 0), name: name)
    }
    static let synth = ref(0x61756d75, 0x53796e31, "Synth One")
    static let delay = ref(0x61756678, 0x446c7931, "Echo")

    func context(loadedLead: Bool = true) -> AssistantContext {
        var c = AssistantContext()
        c.installed = [.init(label: "Acme: Synth One", ref: Self.synth)]
        c.installedEffects = [.init(label: "Acme: Echo", ref: Self.delay)]
        c.freeChannels = 2
        var lead = AssistantContext.Channel(id: UUID(), name: "Lead", plugin: "Synth One", drumKit: false)
        if loadedLead {
            lead.componentKey = Self.synth.componentKey
            lead.parameters = [.init(name: "Cutoff", address: 7), .init(name: "Resonance", address: 8)]
        }
        c.channels = [lead]
        return c
    }

    @Test func recipeCreatesChannelWithInstrumentSoundAndEffects() throws {
        let json = #"""
        {"version":1,"tempo":120,
         "instruments":[{"channel":"Bass","plugin":"Acme: Synth One","preset":"Fat Bass","parameters":{"Cutoff":0.3},"effects":["Echo"]}],
         "patterns":[{"tracks":[{"name":"Bass","type":"notes","output":"Bass","steps":4,"hits":"x..."}]}]}
        """#
        guard case .success(let c) = compile(json, context: context()) else { Issue.record("\(problems(json, context: context()))"); return }
        let plan = try #require(c.instruments.first)
        #expect(plan.isNew && plan.channel == "Bass" && plan.plugin.isSameComponent(as: Self.synth) && plan.plugin.state == nil)
        #expect(plan.sound.preset == "Fat Bass" && plan.sound.parameters == [AssistantSoundParameter(name: "Cutoff", value: 0.3)])
        #expect(plan.effects?.count == 1 && plan.effects?.first?.isSameComponent(as: Self.delay) == true)
        #expect(c.patterns[0].tracks[0].output == .instrument(plan.channelID))
    }

    @Test func unknownPluginsEffectsAndRoomAreRefused() {
        let json = #"""
        {"version":1,"tempo":120,
         "instruments":[{"channel":"A","plugin":"Nope"},{"channel":"B","plugin":"Synth One","effects":["Reverb X"]},
                        {"channel":"C","plugin":"Synth One"},{"channel":"D","plugin":"Synth One"}],
         "patterns":[{"tracks":[{"name":"K","type":"drums","output":"midi","steps":4,"hits":"x..."}]}]}
        """#
        let p = problems(json, context: context()).joined(separator: "\n")
        #expect(p.contains("\"Nope\" is not one of the installed instruments"))
        #expect(p.contains("\"Reverb X\" is not one of the installed effects"))
        #expect(p.contains("no room for another channel"))
    }

    @Test func ccTrackBindsANamedParameterOfALoadedInstrument() {
        let json = #"{"version":1,"tempo":120,"patterns":[{"tracks":[{"name":"Sweep","type":"cc","output":"Lead","steps":4,"parameter":"cutoff","values":[0,40,80,127]}]}]}"#
        let ctx = context()
        guard case .success(let c) = compile(json, context: ctx) else { Issue.record("\(problems(json, context: ctx))"); return }
        let ref = c.patterns[0].tracks[0].lane.ccParameter
        #expect(ref?.address == 7 && ref?.name == "Cutoff" && ref?.component == Self.synth.componentKey)
        // Nicht geladen oder im selben Rezept ausgetauscht: abgelehnt mit Hinweis.
        #expect(problems(json, context: context(loadedLead: false)).joined().contains("already loaded"))
        let unknown = json.replacingOccurrences(of: "cutoff", with: "Drive")
        #expect(problems(unknown, context: ctx).joined().contains("\"Drive\" is not one of the parameters"))
    }

    @Test func requestListsInstalledPluginsPresetsAndPreviousRecipe() throws {
        var ctx = context()
        ctx.channels[0].presets = ["Warm Pad"]
        let text = try ProjectAssistant.request(wish: "x", context: ctx, target: .newProject, previous: Data(minimal.utf8)).get()
        #expect(text.contains("- Acme: Synth One") && text.contains("- Acme: Echo"))
        #expect(text.contains("factory presets: \"Warm Pad\"") && text.contains("parameters: \"Cutoff\""))
        #expect(text.contains("Your previous recipe") && text.contains("At most 2 new instrument channels"))
    }

    /// Pattern-Ziel: neuer Kanal entsteht beim Übernehmen, die Spur spielt ihn; der Klang wartet aufs Laden.
    @Test func adoptingAPatternAddsTheChannel() throws {
        let engine = SequencerEngine()
        var ctx = engine.assistantContext()
        ctx.installed = [.init(label: "Acme: Synth One", ref: Self.synth)]
        let json = #"""
        {"version":1,"instruments":[{"channel":"Bass","plugin":"Synth One","preset":"Fat"}],
         "patterns":[{"tracks":[{"name":"Bass","type":"notes","output":"Bass","steps":4,"hits":"x..."}]}]}
        """#
        guard case .proposal(let p) = ProjectAssistant.check(answer: json, context: ctx, target: .pattern(1)) else { Issue.record("kein Vorschlag"); return }
        let plan = try #require(p.instruments.first)
        #expect(engine.adoptAssistantPattern(p.data, at: 1, fingerprint: p.fingerprint, instruments: p.instruments) == .adopted)
        #expect(engine.rack.channel(plan.channelID)?.name == "Bass")
        #expect(engine.rack.channel(plan.channelID)?.instrument?.isSameComponent(as: Self.synth) == true)
        #expect(engine.patterns[1].tracks[0].output == .instrument(plan.channelID))
        engine.rack.removeChannel(plan.channelID)
    }

    /// R26-01: Eine Spur mit fehlendem Kanal bleibt im Snapshot stumm statt auf externes MIDI zu fallen.
    @Test func trackOnAMissingChannelIsMutedNotExternal() {
        let engine = SequencerEngine()
        engine.currentPattern.tracks[0].output = .instrument(UUID())
        engine.publishSnapshot()
        let t = engine._publishedTrack(0)
        #expect(t?.route == -1 && t?.muted == true)
        engine.currentPattern.tracks[0].output = .midi
        engine.publishSnapshot()
        #expect(engine._publishedTrack(0)?.muted == false)
    }

    /// R26-01: EXT — die Vorbereitung im Besitzfenster sieht Pattern UND neuen Kanal; kein Teilstand.
    @Test func externalArmSeesPatternAndNewChannelTogether() throws {
        let engine = SequencerEngine()
        engine.setClockMode(.external)
        defer { engine.stop() }
        var ctx = engine.assistantContext()
        ctx.installed = [.init(label: "Acme: Synth One", ref: Self.synth)]
        let json = #"""
        {"version":1,"instruments":[{"channel":"Bass","plugin":"Synth One"}],
         "patterns":[{"tracks":[{"name":"Bass","type":"notes","output":"Bass","steps":4,"hits":"x..."}]}]}
        """#
        guard case .proposal(let p) = ProjectAssistant.check(answer: json, context: ctx, target: .pattern(1)) else { Issue.record("kein Vorschlag"); return }
        let id = try #require(p.instruments.first?.channelID)
        var seenAtArm: (channel: Bool, route: Int?)?
        engine._armPausePoint = {
            seenAtArm = (engine.rack.channel(id) != nil, engine._publishedTrack(0)?.route)
            engine._receiveRT(.start)
        }
        #expect(engine.adoptAssistantPattern(p.data, at: 1, fingerprint: p.fingerprint, instruments: p.instruments) == .adopted)
        engine._armPausePoint = nil
        #expect(seenAtArm?.channel == true, "Kanal steht vor der Vorbereitung")
        #expect((seenAtArm?.route ?? -1) >= 0, "Spur zeigt schon auf den neuen Kanal")
        engine.stop()
        engine.rack.removeChannel(id)
    }

    /// R26-01: nicht einsetzbare Belegung (Kanal weg) → nichts ändern.
    @Test func unusablePlanChangesNothing() throws {
        let engine = SequencerEngine()
        let gone = engine.rack.addChannel(name: "Lead")!
        var ctx = engine.assistantContext()
        ctx.installed = [.init(label: "Acme: Synth One", ref: Self.synth)]
        let json = #"{"version":1,"instruments":[{"channel":"Lead","plugin":"Synth One"}],"patterns":[{"tracks":[{"name":"L","type":"notes","output":"Lead","steps":4,"hits":"x..."}]}]}"#
        guard case .proposal(let p) = ProjectAssistant.check(answer: json, context: ctx, target: .pattern(2)) else { Issue.record("kein Vorschlag"); return }
        engine.rack.removeChannel(gone)
        let before = engine.patterns[2]
        #expect(engine.adoptAssistantPattern(p.data, at: 2, fingerprint: p.fingerprint, instruments: p.instruments) == .changed)
        #expect(engine.patterns[2] === before)
    }

    /// R26-02: Der KI-Klang hängt am Ladeauftrag; ein Austausch durch den Nutzer verwirft ihn.
    @Test func soundBelongsToItsLoadRequest() {
        let engine = SequencerEngine()
        let id = engine.rack.addChannel(name: "X")!
        defer { engine.rack.removeChannel(id) }
        let sound = AssistantSound(preset: "Fat")
        engine.rack.setInstrument(Self.synth, for: id, sound: sound)
        #expect(engine.rack._pendingSound(id) == sound || engine.rack.instrumentStatus[id] == .missing)
        engine.rack.setInstrument(Self.delay, for: id)               // Nutzer wählt anderes Instrument
        #expect(engine.rack._pendingSound(id) == nil)
        engine.rack.soundsForNextReplace = [id: sound]
        engine.rack.replaceAll([])                                   // verbraucht und leert
        #expect(engine.rack.soundsForNextReplace.isEmpty)
    }

    /// R26-03/04/05: Effektgrenze aus dem Rack, CC-Regler nicht mit Preset im selben Rezept, eindeutige Namen.
    @Test func limitsAndAmbiguity() {
        let fx = Array(repeating: "\"Echo\"", count: InstrumentRack.maxEffectsPerChannel + 1).joined(separator: ",")
        let tooMany = #"{"version":1,"tempo":120,"instruments":[{"channel":"Bass","plugin":"Synth One","effects":["# + fx + #"]}],"patterns":[{"tracks":[{"name":"K","type":"drums","output":"midi","steps":4,"hits":"x..."}]}]}"#
        #expect(problems(tooMany, context: context()).joined().contains("0…\(InstrumentRack.maxEffectsPerChannel) installed effects"))
        #expect(AssistantGuide.text.contains("(0–\(InstrumentRack.maxEffectsPerChannel))"))
        let withPreset = #"{"version":1,"tempo":120,"instruments":[{"channel":"Lead","plugin":"Synth One","preset":"Warm"}],"patterns":[{"tracks":[{"name":"S","type":"cc","output":"Lead","steps":2,"parameter":"Cutoff","values":[0,127]}]}]}"#
        #expect(problems(withPreset, context: context()).joined().contains("keeps its instrument and preset"))
        var twin = context()
        twin.channels[0].parameters.append(.init(name: "Cutoff", address: 9))
        let cc = #"{"version":1,"tempo":120,"patterns":[{"tracks":[{"name":"S","type":"cc","output":"Lead","steps":2,"parameter":"Cutoff","values":[0,127]}]}]}"#
        #expect(problems(cc, context: twin).joined().contains("several parameters"))
    }

    /// R26-06: Ein Vorschlag gehört zum Dokument seiner Anfrage.
    @Test func fingerprintCarriesTheDocument() {
        var a = context(); a.document = 1
        var b = a; b.document = 2
        #expect(a.fingerprint(for: .pattern(0)) != b.fingerprint(for: .pattern(0)))
    }
}

/// v1.20.74: Mausverfolgung der Mixer-Plätze meldet nur Wechsel und setzt den Hilfetext der Zone.
@MainActor struct HoverTrackerTests {
    @Test func reportsOnlyChangesAndShowsTheTipOfTheZone() {
        var seen: [Int?] = []
        let v = HoverTracker.View(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
        v.tips = ["an", "editor", "wahl"]
        v.changed = { seen.append($0) }
        v.set(1); v.set(1); v.set(2); v.set(nil); v.set(nil)
        #expect(seen == [1, 2, nil])
        #expect(v.toolTip == nil)
        v.set(0)
        #expect(v.toolTip == "an")
        #expect(v.hitTest(NSPoint(x: 10, y: 10)) == nil)
    }
}
