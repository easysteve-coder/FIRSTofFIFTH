import Testing
import Foundation
import AudioToolbox
@testable import VintageSequencer

// MARK: - KI-Assistent: Busse und Sends (v1.20.160)

@MainActor @Suite(.serialized) struct AssistantRoutingTests {
    static let synth = AssistantInstrumentTests.synth
    static let delay = AssistantInstrumentTests.delay

    func context() -> AssistantContext {
        var c = AssistantContext()
        c.installed = [.init(label: "Acme: Synth One", ref: Self.synth)]
        c.installedEffects = [.init(label: "Acme: Echo", ref: Self.delay)]
        c.freeChannels = 4
        c.channels = [AssistantContext.Channel(id: UUID(), name: "Lead", plugin: "Synth One", drumKit: false)]
        return c
    }

    func compile(_ json: String, _ ctx: AssistantContext, target: AssistantTarget = .newProject) -> Result<CompiledRecipe, RecipeProblems> {
        RecipeCompiler.compile(Data(json.utf8), context: ctx, target: target)
    }
    func problems(_ json: String, _ ctx: AssistantContext) -> String {
        if case .failure(let p) = compile(json, ctx) { return p.lines.joined(separator: "\n") }
        return ""
    }
    static let tracks = #""patterns":[{"tracks":[{"name":"K","type":"drums","output":"midi","steps":4,"hits":"x..."}]}]"#

    @Test func recipeCreatesABusAndSendsFromOldAndNewChannels() throws {
        let ctx = context()
        let json = #"""
        {"version":1,"tempo":120,
         "instruments":[{"channel":"Pad","plugin":"Synth One"}],
         "busses":[{"name":"Hall","effects":["Echo"]}],
         "sends":[{"from":"Lead","to":"Hall","level":-6},{"from":"Pad","to":"Hall","level":0,"pre":true}],
        """# + Self.tracks + "}"
        guard case .success(let c) = compile(json, ctx) else { Issue.record("\(problems(json, ctx))"); return }
        let bus = try #require(c.routing.busses.first)
        #expect(bus.isNew && bus.name == "Hall" && bus.effects?.first?.isSameComponent(as: Self.delay) == true)
        #expect(c.routing.sends.count == 2)
        let lead = c.routing.sends[0], pad = c.routing.sends[1]
        #expect(lead.channelID == ctx.channels[0].id && lead.busID == bus.channelID && !lead.pre)
        #expect(abs(lead.level - 0.501) < 0.01)
        #expect(pad.channelID == c.instruments[0].channelID && pad.level == 1 && pad.pre)
        // Vorschau nennt beides.
        let preview = AssistantPreview(c, context: ctx)
        #expect(preview.busses == [.init(name: "Hall", isNew: true, effects: ["Acme: Echo"])])
        #expect(preview.sends.map(\.to) == ["Hall", "Hall"])
    }

    @Test func wrongBussesAndSendsAreRefusedWithAHint() {
        var ctx = context()
        let other1 = UUID(), other2 = UUID()
        ctx.busses = [.init(id: other1, name: "Delay"), .init(id: other2, name: "Chorus")]
        ctx.channels[0].sends = [.init(bus: other1, busName: "Delay", decibels: -6, pre: false),
                                 .init(bus: other2, busName: "Chorus", decibels: -6, pre: false)]
        let json = #"""
        {"version":1,"tempo":120,
         "busses":[{"name":"Hall"},{"name":"Lead","effects":[]}],
         "sends":[{"from":"Lead","to":"Room","level":-6},{"from":"Nobody","to":"Delay","level":-80},
                  {"from":"Lead","to":"Delay","level":-6,"pre":1}],
        """# + Self.tracks + "}"
        let p = problems(json, ctx)
        #expect(p.contains("a new bus needs its effects"))
        #expect(p.contains("\"Lead\" is an instrument channel"))
        #expect(p.contains("\"Room\" is not one of the busses"))
        #expect(p.contains("\"Nobody\" is not one of the instrument channels"))
        #expect(p.contains("root.sends[1].level"))
        #expect(p.contains("root.sends[2].pre: expected true or false"))
        // Volle Send-Plätze (v1.20.473: 8) auf andere Busse: ein weiterer passt nicht, derselbe Bus ersetzt.
        var full = ctx
        let extra = (2..<InstrumentRack.maxSendsPerChannel).map { i in (UUID(), "Bus \(i)") }
        full.busses += extra.map { .init(id: $0.0, name: $0.1) }
        full.channels[0].sends += extra.map { .init(bus: $0.0, busName: $0.1, decibels: -6, pre: false) }
        let third = #"{"version":1,"tempo":120,"busses":[{"name":"Hall","effects":[]}],"sends":[{"from":"Lead","to":"Hall","level":-6}],"# + Self.tracks + "}"
        #expect(problems(third, full).contains("more than \(InstrumentRack.maxSendsPerChannel) sends"))
        #expect(!problems(third, ctx).contains("more than \(InstrumentRack.maxSendsPerChannel) sends"), "zwei bestehende lassen Platz")
        let replace = #"{"version":1,"tempo":120,"sends":[{"from":"Lead","to":"Delay","level":-3}],"# + Self.tracks + "}"
        #expect(problems(replace, ctx).isEmpty)
    }

    @Test func requestListsBussesAndSends() throws {
        var ctx = context()
        let hall = UUID()
        ctx.busses = [.init(id: hall, name: "Hall", effects: ["Echo"])]
        ctx.channels[0].sends = [.init(bus: hall, busName: "Hall", decibels: -12, pre: true)]
        let text = try ProjectAssistant.request(wish: "x", context: ctx, target: .newProject).get()
        #expect(text.contains("- \"Hall\": Echo"))
        #expect(text.contains("sends: \"Hall\" -12 dB pre"))
        #expect(text.contains("\"busses\": optional list of bus channels"))
    }

    /// Pattern-Ziel: Bus entsteht beim Übernehmen, der Send hängt am bestehenden Kanal.
    @Test func adoptingAPatternAddsTheBusAndTheSend() throws {
        let engine = SequencerEngine()
        let lead = try #require(engine.rack.addChannel(name: "Lead"))
        defer { engine.rack.replaceAll([]) }
        let ctx = engine.assistantContext()
        let json = #"""
        {"version":1,"busses":[{"name":"Hall","effects":[]}],"sends":[{"from":"Lead","to":"Hall","level":-12,"pre":true}],
         "patterns":[{"tracks":[{"name":"Lead","type":"notes","output":"Lead","steps":4,"hits":"x..."}]}]}
        """#
        guard case .proposal(let p) = ProjectAssistant.check(answer: json, context: ctx, target: .pattern(1)) else { Issue.record("kein Vorschlag"); return }
        let busID = try #require(p.routing.busses.first?.channelID)
        #expect(engine.adoptAssistantPattern(p.data, at: 1, fingerprint: p.fingerprint, instruments: p.instruments, routing: p.routing) == .adopted)
        #expect(engine.rack.channel(busID)?.source.isBus == true && engine.rack.channel(busID)?.name == "Hall")
        let send = try #require(engine.rack.channel(lead)?.sends.first)
        #expect(send.bus == busID && send.pre && abs(send.level - 0.251) < 0.01)
    }

    /// Neues Projekt: bestehender Bus bleibt, sein Send wird ersetzt; neuer Bus mit Send vom neuen Kanal.
    @Test func newProjectKeepsBussesAndAppliesSends() throws {
        let engine = SequencerEngine()
        var lead = InstrumentChannelData(name: "Lead")
        let hall = InstrumentChannelData(name: "Hall", source: .bus)
        lead.sends = [ChannelSend(bus: hall.id, level: 0.2)]
        engine.rack.replaceAll([lead, hall])
        defer { engine.rack.replaceAll([]) }
        var ctx = engine.assistantContext()
        ctx.installed = [.init(label: "Acme: Synth One", ref: Self.synth)]
        let json = #"""
        {"version":1,"tempo":110,"instruments":[{"channel":"Pad","plugin":"Synth One"}],
         "busses":[{"name":"Echo Bus","effects":[]}],
         "sends":[{"from":"Lead","to":"Hall","level":0},{"from":"Pad","to":"Echo Bus","level":-6}],
         "patterns":[{"tracks":[{"name":"Pad","type":"notes","output":"Pad","steps":4,"hits":"x..."}]}]}
        """#
        guard case .proposal(let p) = ProjectAssistant.check(answer: json, context: ctx, target: .newProject) else { Issue.record("kein Vorschlag"); return }
        #expect(engine.loadAssistantProject(p.data, instruments: p.instruments, routing: p.routing))
        let names = engine.rack.channels.map(\.name)
        #expect(names.contains("Hall") && names.contains("Echo Bus") && names.contains("Pad"))
        let newLead = try #require(engine.rack.channels.first { $0.name == "Lead" })
        #expect(newLead.sends == [ChannelSend(bus: hall.id, level: 1)])
        let pad = try #require(engine.rack.channels.first { $0.name == "Pad" })
        let echo = try #require(engine.rack.channels.first { $0.name == "Echo Bus" })
        #expect(echo.source.isBus && pad.sends.map(\.bus) == [echo.id])
    }

    /// Ändern sich die Busse nach der Prüfung, wird nichts übernommen.
    @Test func changedBussesInvalidateTheProposal() throws {
        let engine = SequencerEngine()
        _ = try #require(engine.rack.addChannel(name: "Lead"))
        defer { engine.rack.replaceAll([]) }
        let json = #"{"version":1,"busses":[{"name":"Hall","effects":[]}],"sends":[{"from":"Lead","to":"Hall","level":-6}],"patterns":[{"tracks":[{"name":"Lead","type":"notes","output":"Lead","steps":4,"hits":"x..."}]}]}"#
        guard case .proposal(let p) = ProjectAssistant.check(answer: json, context: engine.assistantContext(), target: .pattern(1)) else { Issue.record("kein Vorschlag"); return }
        _ = engine.rack.addBusChannel(name: "Room")
        #expect(engine.adoptAssistantPattern(p.data, at: 1, fingerprint: p.fingerprint, instruments: p.instruments, routing: p.routing) == .changed)
        #expect(!engine.rack.channels.contains { $0.name == "Hall" })
    }
}
