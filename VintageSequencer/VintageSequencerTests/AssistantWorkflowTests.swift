import Testing
import Foundation
import AudioToolbox
@testable import VintageSequencer

// MARK: - Eigene Kanäle und Drum-Wahl (v1.20.91)

@MainActor @Suite(.serialized) struct OwnChannelsTests {
    static let minimal = #"{"version":1,"tempo":100,"patterns":[{"tracks":[{"name":"K","type":"drums","output":"midi","steps":4,"hits":"x..."}]}]}"#

    private func rack(_ engine: SequencerEngine) -> (drums: InstrumentChannelData, synth: InstrumentChannelData) {
        let drums = InstrumentChannelData(name: "Shortcircuit")
        let synth = InstrumentChannelData(name: "Synth")
        let aux = InstrumentChannelData(name: "Shortcircuit 3", source: .aux(AuxInput(channel: drums.id, bus: 2)))
        engine.rack.replaceAll([drums, synth, aux])
        return (drums, synth)
    }

    @Test func newProjectKeepsOnlyTheChosenDrumChannel() throws {
        let engine = SequencerEngine()
        let (drums, _) = rack(engine)
        let keep: Set<UUID> = [drums.id]
        let ctx = engine.assistantContext().keepingChannels(keep)
        #expect(ctx.channels.map(\.name) == ["Shortcircuit"])
        guard case .proposal(let p) = ProjectAssistant.check(answer: Self.minimal, context: ctx, target: .newProject) else {
            Issue.record("kein Vorschlag"); return
        }
        #expect(p.fingerprint == engine.assistantContext().keepingChannels(keep).fingerprint(for: .newProject))
        #expect(engine.loadAssistantProject(p.data, keep: keep))
        #expect(engine.rack.channels.map(\.name) == ["Shortcircuit", "Shortcircuit 3"])
    }

    @Test func newProjectWithoutKeepStartsWithoutOldChannels() throws {
        let engine = SequencerEngine()
        _ = rack(engine)
        let ctx = engine.assistantContext().keepingChannels([])
        guard case .proposal(let p) = ProjectAssistant.check(answer: Self.minimal, context: ctx, target: .newProject) else {
            Issue.record("kein Vorschlag"); return
        }
        #expect(engine.loadAssistantProject(p.data, keep: []))
        #expect(engine.rack.channels.isEmpty)
    }

    @Test func modelChoosesWhatStaysAndTellsTheAI() throws {
        let name = "fof.ownChannels.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let drumID = UUID()
        var ctx = AssistantContext()
        ctx.channels = [.init(id: drumID, name: "Shortcircuit", plugin: "Shortcircuit XT", drumKit: false),
                        .init(id: UUID(), name: "Synth", plugin: "Surge XT", drumKit: false)]
        ctx.installed = [.init(label: "Surge Synth Team: Surge XT", ref: PluginRef(description: AppleSampler.description, name: "Surge XT"))]
        let model = AssistantModel(engine: nil, defaults: defaults, context: { ctx })
        #expect(model.newProjectKeep(ctx) == [])                  // Vorgabe: eigene Kanäle
        model.drumChoice = "channel:Shortcircuit"
        #expect(model.newProjectKeep(ctx) == [drumID])
        #expect(AssistantModel.drumsRule(model.drumChoice, context: ctx).contains("\"Shortcircuit\""))
        #expect(AssistantModel.drumsRule("plugin:Surge Synth Team: Surge XT", context: ctx).contains("new instrument channel \"Drums\""))
        #expect(AssistantModel.drumsRule("plugin:Gibt es nicht", context: ctx).isEmpty)
        model.reuseChannels = true
        #expect(model.newProjectKeep(ctx) == nil)
        model.target = .pattern(0)
        model.reuseChannels = false
        #expect(model.newProjectKeep(ctx) == nil)                 // Pattern-Ziele behalten immer alles
        #expect(model.drumOptions().map(\.tag).contains("channel:Shortcircuit"))
    }

    @Test func requestCarriesTheDrumRule() throws {
        var ctx = AssistantContext()
        ctx.drums = "Play every drum track on the instrument channel \"Shortcircuit\"."
        guard case .success(let text) = ProjectAssistant.request(wish: "Trip-Hop", context: ctx, target: .newProject) else {
            Issue.record("keine Anfrage"); return
        }
        #expect(text.contains("Drums (the user's choice, follow it):"))
        #expect(text.contains("keeps only the instrument channels listed below"))
    }
}

// MARK: - Erst planen, dann bauen (v1.20.92)

/// Antwortet der Reihe nach mit den gegebenen Texten und merkt sich die Anfragen.
actor ScriptedSender {
    private var answers: [String]
    private(set) var requests: [[AssistantMessage]] = []
    init(_ answers: [String]) { self.answers = answers }
    func next(_ m: [AssistantMessage]) -> String { requests.append(m); return answers.isEmpty ? "{}" : answers.removeFirst() }
}

struct AssistantPlanReadTests {
    static let plan = #"""
    {"name":"Night Drive","style":"dark synthwave","tempo":96,"timeSignature":"4/4","questions":[],
     "patterns":[{"name":"Intro","bars":4,"idea":"pads only","chords":"Am | F | C | G"},
                 {"name":"Groove","bars":4,"idea":"drums and bass","chords":"Am | F | C | G"}],
     "song":[{"pattern":1,"bars":4},{"pattern":2,"bars":8},{"pattern":9,"bars":4}],
     "tracks":[{"name":"Kick","role":"drums","instrument":"midi","patterns":[2]},
               {"name":"Pad","role":"pad","instrument":"Surge Synth Team: Surge XT","sound":"warm wide pad"}]}
    """#

    @Test func readsAPlanAndDropsBadScenes() throws {
        guard case .success(let p) = AssistantPlan.read(Self.plan) else { Issue.record("kein Plan"); return }
        #expect(p.name == "Night Drive" && p.tempo == 96 && p.patterns.count == 2 && p.tracks.count == 2)
        #expect(p.song.count == 2)                                 // Pattern 9 gibt es nicht
        #expect(p.tracks[0].patterns == [2])
        let json = p.json(candidates: ["Pad": ["\"Warm Pad\" — plugin Surge"]])
        #expect(json.contains("choose the sound from") && !json.contains("questions"))
    }

    @Test func questionsAloneAreAPlanAndGarbageIsNot() {
        guard case .success(let q) = AssistantPlan.read(#"{"questions":["Welche Tonart?"]}"#) else { Issue.record("keine Rückfrage"); return }
        #expect(q.questions == ["Welche Tonart?"])
        #expect(AssistantPlan.read(#"{"patterns":[]}"#) == .failure(.notAPlan))
        if case .failure(.unreadable) = AssistantPlan.read("kein JSON") {} else { Issue.record("sollte unlesbar sein") }
    }

    @Test func assemblesPiecesWithSongAtTheEnd() throws {
        let first: [String: Any] = ["version": 1, "tempo": 96, "song": [["pattern": 1, "bars": 1]],
                                    "patterns": [["tracks": []]]]
        let text = AssistantPlan.assemble(first: first, patterns: [["tracks": []], ["tracks": []]], song: [["pattern": 2, "bars": 8]])
        let o = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        #expect((o["patterns"] as? [Any])?.count == 2)
        #expect((o["song"] as? [[String: Int]])?.first?["bars"] == 8)
    }

    @Test func planRequestIsShortAndCarriesTheProgressions() {
        var ctx = AssistantContext()
        ctx.drums = "Play every drum track on the instrument channel \"Shortcircuit\"."
        let text = AssistantPlan.request(wish: "Trip-Hop", context: ctx, catalogSynths: ["Osirus"])
        #expect(text.contains("Do NOT write the") && text.contains("Chord progressions from the books"))
        #expect(text.contains("Shortcircuit") && text.contains("Osirus"))
        #expect(!text.contains("===== Guide"))                     // ohne die ganze Rezeptanleitung
    }
}

@MainActor @Suite(.serialized) struct AssistantPlanFlowTests {
    private func model(_ sender: ScriptedSender, workflow: AssistantModel.Workflow) throws -> (AssistantModel, UserDefaults, String) {
        let name = "fof.planFlow.\(UUID())"
        let d = try #require(UserDefaults(suiteName: name))
        d.set(AssistantModel.Route.claudeCode.rawValue, forKey: AssistantModel.routeKey)
        d.set(workflow.rawValue, forKey: AssistantModel.workflowKey)
        let m = AssistantModel(engine: nil, defaults: d, context: { AssistantContext() },
                               sender: { _, msgs in await sender.next(msgs) }, statusChecker: { _ in .ready }, copy: { _ in })
        return (m, d, name)
    }
    private func waitUntil(_ condition: @escaping () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    static let twoPatternPlan = #"{"name":"T","tempo":100,"patterns":[{"name":"A","idea":"x"},{"name":"B","idea":"y"}],"song":[{"pattern":1,"bars":2},{"pattern":2,"bars":2}],"tracks":[{"name":"Kick","role":"drums","instrument":"midi"}]}"#
    static let piece1 = #"{"version":1,"name":"T","tempo":100,"patterns":[{"tracks":[{"name":"Kick","type":"drums","output":"midi","steps":4,"hits":"x..."}]}]}"#
    static let piece2bad = #"{"version":1,"patterns":[{"tracks":[{"name":"Kick","type":"drums","output":"midi","steps":4,"hits":"x?.."}]}]}"#
    static let piece2 = #"{"version":1,"patterns":[{"tracks":[{"name":"Kick","type":"drums","output":"midi","steps":4,"hits":"x.x."}]}]}"#

    @Test func planThenQuestionThenBuildInOneGo() async throws {
        let sender = ScriptedSender([#"{"questions":["Welches Tempo?"]}"#, Self.twoPatternPlan, minimalProject])
        let (m, d, name) = try model(sender, workflow: .plan)
        defer { d.removePersistentDomain(forName: name) }
        m.wish = "Techno"; m.send()
        await waitUntil { m.openPlan != nil }
        #expect(m.openPlan?.questions == ["Welches Tempo?"])
        m.wish = "100 BPM"; m.send()                              // Antwort = Änderung des Plans
        await waitUntil { m.openPlan?.patterns.count == 2 }
        let second = await sender.requests[1]
        #expect(second.count == 3 && second.last?.text.contains("100 BPM") == true)
        m.buildFromPlan()
        await waitUntil { m.proposal != nil }
        let build = await sender.requests[2]
        #expect(build.count == 1 && build[0].text.contains("The agreed plan") && build[0].text.contains("===== Guide"))
        #expect(m.proposal != nil)
    }

    @Test func stepwiseBuildsPatternByPatternAndRepairsOnlyTheStep() async throws {
        let sender = ScriptedSender([Self.twoPatternPlan, Self.piece1, Self.piece2bad, Self.piece2])
        let (m, d, name) = try model(sender, workflow: .stepwise)
        defer { d.removePersistentDomain(forName: name) }
        m.wish = "Techno"; m.send()
        await waitUntil { m.openPlan != nil }
        m.buildFromPlan()
        await waitUntil { m.proposal != nil }
        let reqs = await sender.requests
        #expect(reqs.count == 4)
        #expect(reqs[1][0].text.contains("Step 1 of 2") && reqs[2][0].text.contains("Step 2 of 2"))
        #expect(reqs[3].count == 3 && reqs[3][2].text.contains("yours is pattern 2"))
        let p = try #require(m.proposal)
        #expect(p.preview.patterns.count == 2)
        #expect(p.preview.song != nil)
    }

    @Test func patternTargetsAndTheCopyRouteNeverPlan() throws {
        let sender = ScriptedSender([])
        let (m, d, name) = try model(sender, workflow: .stepwise)
        defer { d.removePersistentDomain(forName: name) }
        #expect(m.effectiveWorkflow == .stepwise)
        m.target = .pattern(0)
        #expect(m.effectiveWorkflow == .oneShot)
        m.target = .newProject; m.route = .copy
        #expect(m.effectiveWorkflow == .oneShot)
        m.route = .server; m.workflow = .auto
        #expect(m.effectiveWorkflow == .stepwise)
        m.route = .codex
        #expect(m.effectiveWorkflow == .plan)
    }
}

private let minimalProject = #"{"version":1,"tempo":100,"patterns":[{"tracks":[{"name":"Kick","type":"drums","output":"midi","steps":4,"hits":"x..."}]}]}"#

@MainActor @Suite(.serialized) struct PlanSoundCandidateTests {
    @Test func eachTrackGetsSoundsOfItsOwnInstrument() async throws {
        let (catalog, dir) = try makeCatalog()
        defer { try? FileManager.default.removeItem(at: dir) }
        let name = "fof.planSounds.\(UUID())"
        let d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        d.set(AssistantModel.Route.claudeCode.rawValue, forKey: AssistantModel.routeKey)
        d.set(AssistantModel.Workflow.plan.rawValue, forKey: AssistantModel.workflowKey)
        var ctx = AssistantContext()
        let osirus = PluginRef(description: AudioComponentDescription(componentType: 1, componentSubType: 2, componentManufacturer: 3,
                                                                      componentFlags: 0, componentFlagsMask: 0), name: "Osirus")
        ctx.installed = [.init(label: "TUS: Osirus", ref: osirus)]
        let plan = #"{"tempo":90,"patterns":[{"name":"A","idea":"x"}],"tracks":[{"name":"Bass","role":"bass","instrument":"TUS: Osirus","sound":"dunkler Bass"},{"name":"Kick","role":"drums","instrument":"midi","sound":"tight kick"}]}"#
        let sender = ScriptedSender([plan, #"{"version":1,"tempo":90,"patterns":[{"tracks":[{"name":"Bass","type":"notes","output":"midi","steps":4,"hits":"x..."}]}]}"#])
        let m = AssistantModel(engine: nil, defaults: d, context: { ctx }, catalog: catalog,
                               sender: { _, msgs in await sender.next(msgs) }, statusChecker: { _ in .ready }, copy: { _ in })
        m.wish = "Dub"; m.send()
        for _ in 0..<400 where m.openPlan == nil { try? await Task.sleep(nanoseconds: 10_000_000) }
        let candidates = m.candidates(for: try #require(m.openPlan)).0
        #expect(candidates["Bass"]?.first?.contains("Deep Bass") == true)
        #expect(candidates["Kick"] == nil)                         // MIDI-Spur: kein Katalog
        m.buildFromPlan()
        for _ in 0..<400 where m.proposal == nil && m.state != .idle { try? await Task.sleep(nanoseconds: 10_000_000) }
        let build = await sender.requests.last?.first?.text ?? ""
        #expect(build.contains("choose the sound from") && build.contains("Deep Bass"))
    }
}

/// Antwort auf einen Vorschlag (Stephan 25.11.): überarbeitet das letzte Rezept, statt neu zu planen.
@MainActor @Suite(.serialized) struct ProposalReplyTests {
    @Test func replyToProposalRevisesTheRecipeWithoutNewPlan() async throws {
        let name = "fof.proposalReply.\(UUID())"
        let d = try #require(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        d.set(AssistantModel.Route.claudeCode.rawValue, forKey: AssistantModel.routeKey)
        d.set(AssistantModel.Workflow.plan.rawValue, forKey: AssistantModel.workflowKey)
        let plan = #"{"tempo":100,"patterns":[{"name":"A","idea":"x"}],"tracks":[{"name":"Kick","role":"drums","instrument":"midi","sound":""}]}"#
        let revised = #"{"version":1,"tempo":100,"patterns":[{"tracks":[{"name":"Kick","type":"drums","output":"midi","steps":4,"hits":"x.x."}]}]}"#
        let sender = ScriptedSender([plan, minimalProject, revised])
        let m = AssistantModel(engine: nil, defaults: d, context: { AssistantContext() },
                               sender: { _, msgs in await sender.next(msgs) }, statusChecker: { _ in .ready }, copy: { _ in })
        m.wish = "Four on the floor"; m.send()
        for _ in 0..<400 where m.openPlan == nil { try? await Task.sleep(nanoseconds: 10_000_000) }
        m.buildFromPlan()
        for _ in 0..<400 where m.proposal == nil { try? await Task.sleep(nanoseconds: 10_000_000) }
        let first = try #require(m.proposalEntry)
        m.wish = "Kick doppelt so oft"; m.send()
        for _ in 0..<400 where m.proposalEntry == first || m.proposalEntry == nil { try? await Task.sleep(nanoseconds: 10_000_000) }
        let requests = await sender.requests
        #expect(requests.count == 3)
        let last = requests.last?.last?.text ?? ""
        #expect(last.contains("Change your previous recipe") && last.contains("Kick doppelt so oft"))
        #expect(last.contains("Your previous recipe"), "das letzte Rezept geht als Grundlage mit")
        #expect(m.openPlan == nil && m.proposal != nil, "neuer Vorschlag, kein neuer Plan")
    }
}
