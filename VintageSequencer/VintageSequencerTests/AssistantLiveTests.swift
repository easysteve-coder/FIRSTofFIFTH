import Testing
import Foundation
import AVFoundation
@testable import VintageSequencer

// MARK: - Mitlesen und ohne Zeitgrenze (v1.20.79)

/// Sammelt die Stände einer Meldestelle (auf Main).
@MainActor private final class Seen {
    var last = AssistantLiveSnapshot()
    var count = 0
}

@MainActor private func wait(_ done: () -> Bool) async {
    for _ in 0..<300 where !done() { try? await Task.sleep(nanoseconds: 10_000_000) }
}

@MainActor @Suite(.serialized) struct AssistantLiveTests {

    @Test func noTimeLimitByDefault() throws {
        #expect(AssistantCLIAdapter(kind: .codex, executable: URL(fileURLWithPath: "/bin/echo")).deadline == .infinity)
        #expect(AssistantServer(endpoint: try AssistantEndpoint.parse("https://s.example/v1"), model: "q").deadline == .infinity)
        let r = try AssistantServer(endpoint: try AssistantEndpoint.parse("https://s.example/v1"), model: "q").request([AssistantMessage(.user, "x")])
        #expect(r.timeoutInterval >= 24 * 3600)
    }

    @Test func sinkBundlesOnMain() async {
        let seen = Seen()
        let sink = AssistantLiveSink { s in MainActor.assumeIsolated { seen.last = s; seen.count += 1 } }
        sink.phase(.waiting)
        sink.think("hmm ")
        sink.write("{\"ver")
        sink.write("sion\":1}")
        await wait { seen.last.written == 13 }
        #expect(seen.last.phase == .writing && seen.last.thinking == "hmm " && seen.last.text == "{\"version\":1}")
        #expect(seen.count == 1)                          // vier Meldungen, ein Stand
    }

    @Test func claudeStreamIsReadLineByLine() throws {
        let sink = AssistantLiveSink { _ in }
        func line(_ s: String) -> Bool { AssistantCLIAdapter.claudeStreamLine(Data(s.utf8), sink: sink) }
        #expect(!line(#"{"type":"system","subtype":"status","status":"requesting"}"#))
        #expect(!line(#"{"type":"stream_event","event":{"type":"content_block_start","index":0,"content_block":{"type":"thinking"}}}"#))
        #expect(!line(#"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"Erst die Kick."}}}"#))
        #expect(!line(#"{"type":"stream_event","event":{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"{}"}}}"#))
        let result = #"{"type":"result","subtype":"success","is_error":false,"result":"{}","stop_reason":"end_turn"}"#
        #expect(line(result))
        #expect(!line("kein json"))
        let s = sink.snapshot
        #expect(s.thinking == "Erst die Kick." && s.text == "{}" && s.phase == .writing)
        let stream = Data((#"{"type":"assistant"}"# + "\n" + result + "\n").utf8)
        #expect(try AssistantCLIAdapter.claudeStreamAnswer(stream) == "{}")
        #expect(throws: AssistantError.malformed) { try AssistantCLIAdapter.claudeStreamAnswer(Data("{\"type\":\"assistant\"}\n".utf8)) }
    }

    @Test func codexEventsShowStepsAndKeepErrors() {
        let sink = AssistantLiveSink { _ in }
        func line(_ s: String) -> Bool { AssistantCLIAdapter.codexStreamLine(Data(s.utf8), sink: sink) }
        #expect(!line(#"{"type":"turn.started"}"#))
        #expect(sink.snapshot.phase == .thinking)
        #expect(!line(#"{"type":"item.completed","item":{"id":"item_0","type":"reasoning","text":"**Plan** Kick, dann Bass"}}"#))
        #expect(!line(#"{"type":"item.completed","item":{"id":"item_1","type":"agent_message","text":"{\"version\":1}"}}"#))
        #expect(line(#"{"type":"turn.failed","error":{"message":"x"}}"#))
        #expect(sink.snapshot.thinking == "**Plan** Kick, dann Bass" && sink.snapshot.text == "{\"version\":1}")
        let args = AssistantCLIAdapter(kind: .codex, executable: URL(fileURLWithPath: "/bin/echo")).sendArguments(directory: "/tmp/d", answerFile: "/tmp/d/a.txt")
        #expect(args.contains("--json"))
        let claude = AssistantCLIAdapter(kind: .claudeCode, executable: URL(fileURLWithPath: "/bin/echo")).sendArguments(directory: "/tmp/d", answerFile: "/tmp/d/a")
        let f = claude.firstIndex(of: "--output-format")
        #expect(f != nil && claude[f! + 1] == "stream-json" && claude.contains("--include-partial-messages"))
    }

    @Test func childProcessHandsOverLinesAndKeepsOnlyChosenOnes() async throws {
        let dir = FileManager.default.temporaryDirectory.path
        var sh = AssistantChildProcess(executable: "/bin/sh", arguments: ["-c", "printf 'a\\nkeep 1\\nb\\nkeep 2'"],
                                       environment: ["PATH": "/bin:/usr/bin"], directory: dir)
        let seen = LineLog()
        sh.onStdoutLine = { line in seen.add(line); return line.starts(with: Data("keep".utf8)) }
        let out = try await sh.run(until: .infinity)
        #expect(out.status == 0)
        #expect(String(decoding: out.stdout, as: UTF8.self) == "keep 1\nkeep 2\n")
        #expect(seen.lines == ["a", "keep 1", "b", "keep 2"])
        // Eine einzelne Zeile über der Grenze bricht ab.
        var long = AssistantChildProcess(executable: "/bin/sh", arguments: ["-c", "head -c 5000 /dev/zero | tr '\\\\0' x"],
                                         environment: ["PATH": "/bin:/usr/bin"], directory: dir)
        long.stdoutLimit = 1000
        long.onStdoutLine = { _ in true }
        await #expect(throws: AssistantChildProcess.Failure.stdoutTooLarge) { try await long.run(until: .infinity) }
    }

    @Test func serverStreamRules() throws {
        func run(_ lines: [String]) -> Result<String, AssistantError> {
            var s = AssistantServerStream()
            do {
                for l in lines { try s.consume(l, sink: nil); if s.done { break } }
                return .success(try s.answer())
            } catch let e as AssistantError { return .failure(e) } catch { return .failure(.transport) }
        }
        func chunk(_ delta: [String: Any], finish: String? = nil) -> String {
            var c: [String: Any] = ["delta": delta]
            c["finish_reason"] = finish ?? NSNull()
            return "data: " + String(decoding: try! JSONSerialization.data(withJSONObject: ["choices": [c]]), as: UTF8.self)
        }
        let ok = [chunk(["role": "assistant", "content": ""]), chunk(["content": "{\"vers"]), chunk(["content": "ion\":1}"]),
                  chunk([:], finish: "stop"), "data: [DONE]"]
        #expect(run(ok) == .success("{\"version\":1}"))
        #expect(run([chunk(["content": "<think>hm</think>{}"]), chunk([:], finish: "stop")]) == .success("{}"))
        #expect(run([chunk(["content": "{"]), chunk([:], finish: "length")]) == .failure(.truncated))
        #expect(run([chunk(["content": "{"])]) == .failure(.transport))            // Verbindung vor dem Ende weg
        #expect(run([chunk(["role": "tool", "content": "{}"])]) == .failure(.unexpectedContent))
        #expect(run([chunk(["tool_calls": [["id": "1"]]])]) == .failure(.unexpectedContent))
        #expect(run([": ping", "event: x", chunk(["content": "{}"]), chunk([:], finish: "stop")]) == .success("{}"))
        // Nachdenken (Ollama `reasoning`, Qwen `<think>`) erscheint beim Mitlesen, nicht in der Antwort.
        let sink = AssistantLiveSink { _ in }
        var s = AssistantServerStream()
        try s.consume(chunk(["reasoning": "Ich überlege"]), sink: sink)
        try s.consume(chunk(["content": "<think>noch mehr"]), sink: sink)
        try s.consume(chunk(["content": "</think>{}"]), sink: sink)
        #expect(sink.snapshot.thinking.hasPrefix("Ich überlege<think>noch mehr") && sink.snapshot.text == "</think>{}")
    }

    @Test func serverAnswersAsEventStream() async throws {
        let server = AssistantServer(endpoint: try AssistantEndpoint.parse("https://example.invalid/v1"), model: "qwen")
        let body = "data: {\"choices\":[{\"delta\":{\"role\":\"assistant\",\"content\":\"{\\\"version\\\"\"},\"finish_reason\":null}]}\n\n"
            + "data: {\"choices\":[{\"delta\":{\"content\":\":1}\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n"
        let d = Data(body.utf8)
        StubServerProtocol.reply = .init(status: 200, headers: ["Content-Type": "text/event-stream"], chunks: [d.prefix(40), d.suffix(from: 40)])
        StubServerProtocol.delivered = 0
        let session = AssistantServer.makeSession(protocolClasses: [StubServerProtocol.self])
        defer { session.invalidateAndCancel() }
        let seen = Seen()
        let sink = AssistantLiveSink { s in MainActor.assumeIsolated { seen.last = s } }
        let text = try await AssistantLive.$sink.withValue(sink) { try await server.send([AssistantMessage(.user, "x")], session: session) }
        #expect(text == "{\"version\":1}")
        await wait { seen.last.written == 13 }
        #expect(seen.last.text == "{\"version\":1}")
    }
}

private final class LineLog: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    func add(_ d: Data) { lock.lock(); list.append(String(decoding: d, as: UTF8.self)); lock.unlock() }
    var lines: [String] { lock.lock(); defer { lock.unlock() }; return list }
}

// MARK: - Fader ohne Knacksen (v1.20.79)

@Suite struct FaderRampTests {
    /// Grundannahme des Umbaus: `AVAudioMixerNode.outputVolume` gleitet, `AVAudioUnitEQ.globalGain`
    /// springt. Offline gerendert, kein Audiogerät.
    @Test func mixerVolumeGlidesButEQGainJumps() throws {
        func firstSamples(_ useMixer: Bool) throws -> [Float] {
            let fmt = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
            let e = AVAudioEngine()
            let src = AVAudioSourceNode(format: fmt) { _, _, n, abl in
                for b in UnsafeMutableAudioBufferListPointer(abl) {
                    let p = b.mData!.assumingMemoryBound(to: Float.self)
                    for i in 0..<Int(n) { p[i] = 0.5 }
                }
                return noErr
            }
            let eq = AVAudioUnitEQ(numberOfBands: 0)
            let mx = AVAudioMixerNode()
            [src, eq, mx].forEach { e.attach($0) }
            e.connect(src, to: eq, format: fmt); e.connect(eq, to: mx, format: fmt); e.connect(mx, to: e.mainMixerNode, format: fmt)
            try e.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: 512)
            try e.start()
            defer { e.stop() }
            let buf = AVAudioPCMBuffer(pcmFormat: e.manualRenderingFormat, frameCapacity: 512)!
            for _ in 0..<2 { _ = try e.renderOffline(512, to: buf) }
            if useMixer { mx.outputVolume = 0.25 } else { eq.globalGain = -12 }
            _ = try e.renderOffline(512, to: buf)
            return Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: 512))
        }
        let mixer = try firstSamples(true)
        #expect(mixer[0] > 0.49 && mixer[1] > 0.49)       // gleitet los
        #expect(mixer[511] < 0.45)                          // und kommt an
        let eq = try firstSamples(false)
        #expect(eq[0] < 0.2)                                // springt sofort
    }

    @Test func faderMapsIntoTheMixerBehindFixedHeadroom() {
        #expect(InstrumentRack.mixerVolume(InstrumentRack.maxGain) == 1)
        #expect(abs(InstrumentRack.mixerVolume(1) - 1 / InstrumentRack.maxGain) < 1e-6)
        #expect(InstrumentRack.mixerVolume(0) == 0)
        #expect(InstrumentRack.mixerVolume(5) == 1)
    }
}

// MARK: - Mistral Vibe (v1.20.80)

@MainActor @Suite(.serialized) struct MistralVibeTests {
    @Test func argumentsAndEnvironment() {
        let a = AssistantCLIAdapter(kind: .mistral, executable: URL(fileURLWithPath: "/bin/echo"))
        let args = a.sendArguments(directory: "/tmp/d", answerFile: "/tmp/d/a")
        #expect(args.first == "-p" && args[1] == "--output")             // -p ohne Text: Anfrage über stdin
        let tools = args.firstIndex(of: "--enabled-tools")
        #expect(tools != nil && args[tools! + 1] == AssistantCLIAdapter.vibeNoTools)
        let turns = args.firstIndex(of: "--max-turns")
        #expect(turns != nil && args[turns! + 1] == "1")
        let env = AssistantCLIAdapter.environment(home: "/tmp/h", executable: URL(fileURLWithPath: "/x/vibe"), kind: .mistral)
        #expect(env["VIBE_SESSION_LOGGING__ENABLED"] == "false" && env["VIBE_AUTOCOPY_TO_CLIPBOARD"] == "false")
        #expect(env["MISTRAL_API_KEY"] == nil)
        #expect(AssistantCLIAdapter.environment(home: "/tmp/h", executable: URL(fileURLWithPath: "/x/claude"))["VIBE_AUTOCOPY_TO_CLIPBOARD"] == nil)
        #expect(AssistantModel.Route.mistral.program == .mistral && AssistantCLIAdapter.isSupported(.mistral))
    }

    @Test func loginFromKeychainOrEnvFile() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("fof-vibe-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(AssistantCLIAdapter.mistralLogin(home: home.path, keychain: { _ in false }) == .notSignedIn)
        #expect(AssistantCLIAdapter.mistralLogin(home: home.path, keychain: { $0 == "ai.mistral.vibe" }) == .subscription)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".vibe"), withIntermediateDirectories: true)
        try "MISTRAL_API_KEY=\n".write(to: home.appendingPathComponent(".vibe/.env"), atomically: true, encoding: .utf8)
        #expect(AssistantCLIAdapter.mistralLogin(home: home.path, keychain: { _ in false }) == .notSignedIn)
        try "X=1\nMISTRAL_API_KEY=abcdef\n".write(to: home.appendingPathComponent(".vibe/.env"), atomically: true, encoding: .utf8)
        #expect(AssistantCLIAdapter.mistralLogin(home: home.path, keychain: { _ in false }) == .subscription)
    }

    @Test func streamLinesAndAnswer() throws {
        let sink = AssistantLiveSink { _ in }
        let user = #"{"type":"message","role":"user","content":[{"type":"text","text":"Wunsch"}],"generationStatus":"completed"}"#
        let think = #"{"type":"reasoning","text":"Erst die Kick.","generationStatus":"completed"}"#
        let answer = #"{"type":"message","role":"assistant","content":[{"type":"text","text":"{\"version\":1}"}],"generationStatus":"completed"}"#
        #expect(!AssistantCLIAdapter.vibeStreamLine(Data(user.utf8), sink: sink))
        #expect(!AssistantCLIAdapter.vibeStreamLine(Data(think.utf8), sink: sink))
        #expect(AssistantCLIAdapter.vibeStreamLine(Data(answer.utf8), sink: sink))
        #expect(sink.snapshot.thinking == "Erst die Kick." && sink.snapshot.text == "{\"version\":1}")
        #expect(try AssistantCLIAdapter.vibeAnswer(Data((answer + "\n").utf8)) == "{\"version\":1}")
        #expect(throws: AssistantError.empty) { try AssistantCLIAdapter.vibeAnswer(Data((user + "\n").utf8)) }
        let cut = answer.replacingOccurrences(of: "\"completed\"", with: "\"interrupted\"")
        #expect(throws: AssistantError.truncated) { try AssistantCLIAdapter.vibeAnswer(Data(cut.utf8)) }
    }

    /// Ganzer Weg mit einem nachgebauten `vibe`: Anfrage kommt über stdin an (mit Systemtext vorn),
    /// die Antwort aus dem Strom zurück.
    @Test func sendThroughAFakeVibe() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("fof-vibe-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".vibe"), withIntermediateDirectories: true)
        try "MISTRAL_API_KEY=abcdef\n".write(to: home.appendingPathComponent(".vibe/.env"), atomically: true, encoding: .utf8)
        let seen = home.appendingPathComponent("stdin.txt")
        let script = home.appendingPathComponent("vibe")
        try """
        #!/bin/sh
        cat > '\(seen.path)'
        echo '{"type":"reasoning","text":"denke","generationStatus":"completed"}'
        echo '{"type":"message","role":"assistant","content":[{"type":"text","text":"{\\"version\\":1}"}],"generationStatus":"completed"}'
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let adapter = AssistantCLIAdapter(kind: .mistral, executable: script, home: home.path)
        let text = try await adapter.send([AssistantMessage(.user, "Mein Wunsch")])
        #expect(text == "{\"version\":1}")
        let input = try String(contentsOf: seen, encoding: .utf8)
        #expect(input.hasPrefix(AssistantCLIAdapter.systemText) && input.hasSuffix("Mein Wunsch"))
    }
}

// MARK: - Wer ist aktiv (v1.20.81)

@MainActor struct ActiveRouteTests {
    @Test func servicesReportTheirModel() throws {
        let sink = AssistantLiveSink { _ in }
        _ = AssistantCLIAdapter.claudeStreamLine(Data(#"{"type":"stream_event","event":{"type":"message_start","message":{"model":"claude-opus-5-5"}}}"#.utf8), sink: sink)
        #expect(sink.snapshot.model == "claude-opus-5-5")
        var s = AssistantServerStream()
        let other = AssistantLiveSink { _ in }
        try s.consume(#"data: {"model":"qwen3:32b","choices":[{"delta":{"content":"{"},"finish_reason":null}]}"#, sink: other)
        #expect(other.snapshot.model == "qwen3:32b")
    }

    @Test func vibeModelFromItsConfig() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("fof-vibe-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(AssistantCLIAdapter.vibeActiveModel(home: home.path) == nil)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".vibe"), withIntermediateDirectories: true)
        try "theme = \"x\"\nactive_model = \"mistral-medium-3.5\"\n".write(to: home.appendingPathComponent(".vibe/config.toml"), atomically: true, encoding: .utf8)
        #expect(AssistantCLIAdapter.vibeActiveModel(home: home.path) == "mistral-medium-3.5")
    }

    @Test func activeLineText() {
        let s = Str("de")
        #expect(s.assistantActive(s.assistantRouteTitle(.mistral), model: "mistral-medium-3.5") == "Aktiv: Mistral Vibe · mistral-medium-3.5")
        #expect(s.assistantActive(s.assistantRouteTitle(.codex), model: nil) == "Aktiv: Codex")
        // Uhr vorn, damit sie bei schmalem Chat sichtbar bleibt (v1.20.84).
        #expect(s.assistantLivePhase(.writing, who: "Eigener Server", written: 5566, seconds: 754)
                == "12:34 · Eigener Server: schreibt die Antwort (5566 Zeichen) …")
    }
}

// MARK: - Zählhilfe und großer Strom (v1.20.82)

struct CountingAndStreamSizeTests {
    @Test func longThinkingStreamIsNotTooLarge() throws {
        // 20 000 Stücke Nachdenken à ~200 Bytes Verpackung (≈ 4 MB), dann eine kurze Antwort.
        var s = AssistantServerStream()
        let think = #"data: {"id":"chatcmpl-1","object":"chat.completion.chunk","created":1,"model":"qwen3:32b","system_fingerprint":"fp_ollama","choices":[{"index":0,"delta":{"role":"assistant","content":"","reasoning":"Hmm "},"finish_reason":null}]}"#
        for _ in 0..<20_000 { try s.consume(think, sink: nil) }
        try s.consume(#"data: {"choices":[{"delta":{"content":"{}"},"finish_reason":"stop"}]}"#, sink: nil)
        #expect(try s.answer() == "{}")
    }

    @Test func tooLongAnswerTextIsStillRefused() throws {
        var s = AssistantServerStream()
        let piece = String(repeating: "a", count: 60_000)
        let line = #"data: {"choices":[{"delta":{"content":""# + piece + #""},"finish_reason":null}]}"#
        #expect(throws: AssistantError.responseTooLarge) { for _ in 0..<20 { try s.consume(line, sink: nil) } }
    }

    @Test func wrongCountIsShownInGroups() {
        let json = #"{"version":1,"patterns":[{"tracks":[{"name":"Hat","type":"drums","output":"midi","steps":16,"hits":"x.x.x.x.x.x.x.x.x."}]}]}"#
        guard case .failure(let p) = RecipeCompiler.compile(Data(json.utf8), context: AssistantContext(), target: .newProject) else {
            Issue.record("angenommen"); return
        }
        #expect(p.lines.contains { $0.contains("\"x.x. x.x. x.x. x.x. x.\" = 4+4+4+4+2 = 18") && $0.contains("add up to 16") })
        #expect(AssistantGuide.text.contains("groups of 4"))
        // Eigene Gruppen (11/8 als 3+3+3+2, eine zu viel) werden so zurückgemeldet, wie sie geschrieben sind.
        let odd = #"{"version":1,"patterns":[{"timeSignature":"11/8","tracks":[{"name":"Hat","type":"drums","output":"midi","steps":11,"stepLength":"1/8","hits":"x.. x.. x.. x.x"}]}]}"#
        guard case .failure(let q) = RecipeCompiler.compile(Data(odd.utf8), context: AssistantContext(), target: .newProject) else {
            Issue.record("angenommen"); return
        }
        #expect(q.lines.contains { $0.contains("= 3+3+3+3 = 12") })
    }
}

// MARK: - Selbstkorrektur und Stepnummern (v1.20.83)

struct RecipeSelfCorrectionTests {
    func compile(_ tracks: String, meter: String = "") -> Result<CompiledRecipe, RecipeProblems> {
        let ts = meter.isEmpty ? "" : #""timeSignature":""# + meter + #"","#
        return RecipeCompiler.compile(Data((#"{"version":1,"tempo":120,"patterns":[{"# + ts + #""tracks":["# + tracks + "]}]}").utf8),
                                      context: AssistantContext(), target: .newProject)
    }

    @Test func extraRestsAreTrimmedAndNamed() throws {
        guard case .success(let c) = compile(#"{"name":"Hat","type":"drums","output":"midi","steps":16,"hits":"x.x. x.x. x.x. x.x. .."}"#) else {
            Issue.record("abgelehnt"); return
        }
        #expect(c.corrections == [RecipeCorrection(track: "Hat", pattern: 0, wrote: 18, steps: 16, kind: .trimmedRests)])
        #expect(c.patterns[0].tracks[0].lane.steps.prefix(16).filter(\.isActive).count == 8)
        #expect(Str("de").assistantCorrection(c.corrections[0]).contains("18 statt 16"))
    }

    @Test func oneOrTwoMissingStepsArePadded() throws {
        guard case .success(let c) = compile(#"{"name":"K","type":"drums","output":"midi","steps":11,"stepLength":"1/8","hits":"x.. x.. x.."}"#, meter: "11/8") else {
            Issue.record("abgelehnt"); return
        }
        #expect(c.corrections.first?.kind == .paddedRests && c.corrections.first?.wrote == 9)
    }

    @Test func ambiguousErrorsStillGoBack() {
        // Überzählige Schläge am Ende: nicht eindeutig.
        guard case .failure = compile(#"{"name":"K","type":"drums","output":"midi","steps":16,"hits":"x... x... x... x... x."}"#) else {
            Issue.record("angenommen"); return
        }
        // Drei fehlende Schritte: nicht eindeutig.
        guard case .failure = compile(#"{"name":"K","type":"drums","output":"midi","steps":16,"hits":"x... x... x... x"}"#) else {
            Issue.record("angenommen"); return
        }
    }

    @Test func stepNumbersInsteadOfCharacters() throws {
        // Akzent 15 steht nicht in "on": Fehler.
        guard case .failure(let p) = compile(#"{"name":"K","type":"drums","output":"midi","steps":28,"on":[1,5,9],"accents":[1,15]}"#) else {
            Issue.record("angenommen"); return
        }
        #expect(p.lines.contains { $0.contains("step 15 is not in \"on\"") })
        guard case .success(let c) = compile(#"{"name":"K","type":"drums","output":"midi","steps":28,"on":[1,5,9,13,17,21,25],"accents":[1,17]}"#) else {
            Issue.record("abgelehnt"); return
        }
        let steps = c.patterns[0].tracks[0].lane.steps
        #expect(steps.prefix(28).filter(\.isActive).count == 7)
        #expect(steps[0].velocity == 127 && steps[4].velocity == 100 && steps[16].velocity == 127)
        // Beides zugleich, doppelte und falsche Nummern.
        if case .failure(let q) = compile(#"{"name":"K","type":"drums","output":"midi","steps":8,"hits":"x...x...","on":[1,1,9]}"#) {
            #expect(q.lines.contains { $0.contains("not both") } && q.lines.contains { $0.contains("appears twice") }
                    && q.lines.contains { $0.contains("9 is not a step number") })
        } else { Issue.record("angenommen") }
        // "on": [] = Pause, solange eine andere Spur spielt.
        guard case .success = compile(#"{"name":"K","type":"drums","output":"midi","steps":4,"hits":"x..."},{"name":"B","type":"notes","output":"midi","steps":4,"on":[]}"#) else {
            Issue.record("Pause abgelehnt"); return
        }
    }
}
