import Foundation
import Combine

// MARK: - Mitlesen, was die KI tut (v1.20.79)
//
// Stephan: „Gibt es eine Möglichkeit zu sehen, ob die KI noch arbeitet oder was sie gerade denkt?“
// Alle drei Wege melden unterwegs: Claude Code als Ereignisstrom (`stream-json`), Codex als
// JSON-Zeilen (`--json`), der eigene Server als Server-Sent Events (`stream: true`). Die Leser
// laufen im Hintergrund und schreiben in eine `AssistantLiveSink`; die bündelt und reicht höchstens
// alle 150 ms einen Stand an Main weiter. Anzeige nur — die Antwort selbst wird wie bisher aus dem
// Endergebnis gelesen und streng geprüft. Nie im Tick- oder Audiopfad.

enum AssistantLivePhase: Equatable, Sendable {
    /// Programm startet / Anmeldung wird geprüft.
    case starting
    /// Anfrage ist unterwegs, noch kein Zeichen zurück.
    case waiting
    case thinking
    case writing
}

struct AssistantLiveSnapshot: Equatable, Sendable {
    var phase: AssistantLivePhase = .starting
    /// Ende des Nachdenkens bzw. der Zwischenschritte (gekappt).
    var thinking = ""
    /// Ende des bisher geschriebenen Antworttexts (gekappt).
    var text = ""
    /// Zeichen der Antwort insgesamt.
    var written = 0
    /// Modell, wie es der Dienst selbst meldet (v1.20.81); nil = nicht gemeldet.
    var model: String?
}

/// Hintergrund schreibt, Main bekommt gebündelte Stände. Sperre nur um kleine Kopien.
final class AssistantLiveSink: @unchecked Sendable {
    static let tail = 6000
    private let lock = NSLock()
    private var state = AssistantLiveSnapshot()
    private var scheduled = false
    private let deliver: @Sendable (AssistantLiveSnapshot) -> Void

    /// `deliver` läuft auf Main.
    init(deliver: @escaping @Sendable (AssistantLiveSnapshot) -> Void) { self.deliver = deliver }

    func phase(_ p: AssistantLivePhase) { change { if $0.phase != p { $0.phase = p } } }

    func think(_ s: String) {
        guard !s.isEmpty else { return }
        change { $0.phase = .thinking; Self.append(s, to: &$0.thinking) }
    }

    /// Zwischenschritt als eigene Zeile (Codex meldet ganze Schritte, keine Bruchstücke).
    func step(_ s: String) {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        change { $0.phase = .thinking; Self.append(($0.thinking.isEmpty ? "" : "\n\n") + t, to: &$0.thinking) }
    }

    func write(_ s: String) {
        guard !s.isEmpty else { return }
        change { $0.phase = .writing; $0.written += s.count; Self.append(s, to: &$0.text) }
    }

    func model(_ name: String) {
        let n = String(name.prefix(80))
        guard !n.isEmpty else { return }
        change { if $0.model != n { $0.model = n } }
    }

    var snapshot: AssistantLiveSnapshot { lock.lock(); defer { lock.unlock() }; return state }

    private static func append(_ s: String, to target: inout String) {
        target += s
        if target.count > tail + 1000 { target = String(target.suffix(tail)) }
    }

    private func change(_ body: (inout AssistantLiveSnapshot) -> Void) {
        lock.lock()
        body(&state)
        let fire = !scheduled
        scheduled = true
        lock.unlock()
        guard fire else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [self] in
            lock.lock(); let s = state; scheduled = false; lock.unlock()
            deliver(s)
        }
    }
}

enum AssistantLive {
    /// Die Meldestelle der laufenden Anfrage; ohne sie melden die Leser nichts.
    @TaskLocal static var sink: AssistantLiveSink?
}

/// Main: was der Chat gerade zeigt. Eigenes Objekt, damit häufige Stände nur die Anzeige des
/// Wartens neu zeichnen, nicht den ganzen Chat (@Published-Disziplin).
final class AssistantLiveState: ObservableObject {
    @Published private(set) var snapshot = AssistantLiveSnapshot()
    @Published private(set) var started: Date?

    func begin() { snapshot = AssistantLiveSnapshot(); started = Date() }
    func update(_ s: AssistantLiveSnapshot) { if s != snapshot { snapshot = s } }
    func end() { started = nil }
}

// MARK: - Leser der drei Wege

extension AssistantCLIAdapter {
    /// Eine Zeile von `claude -p --output-format stream-json --include-partial-messages`.
    /// Wahr = Zeile behalten (nur das Endergebnis `type: result`).
    static func claudeStreamLine(_ line: Data, sink: AssistantLiveSink?) -> Bool {
        guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let type = o["type"] as? String else { return false }
        switch type {
        case "result": return true
        case "system":
            sink?.phase(.waiting)
            if let m = o["model"] as? String { sink?.model(m) }
        case "stream_event":
            guard let e = o["event"] as? [String: Any] else { return false }
            switch e["type"] as? String {
            case "message_start":
                if let m = (e["message"] as? [String: Any])?["model"] as? String { sink?.model(m) }
            case "content_block_start":
                if (e["content_block"] as? [String: Any])?["type"] as? String == "thinking" { sink?.phase(.thinking) }
            case "content_block_delta":
                guard let d = e["delta"] as? [String: Any] else { return false }
                switch d["type"] as? String {
                case "text_delta": sink?.write(d["text"] as? String ?? "")
                case "thinking_delta": sink?.think(d["thinking"] as? String ?? "")
                default: break
                }
            default: break
            }
        default: break
        }
        return false
    }

    /// Das Endergebnis aus dem Strom: die letzte Zeile vom Typ `result`.
    static func claudeStreamAnswer(_ data: Data) throws -> String {
        for line in data.split(separator: UInt8(ascii: "\n")).reversed() {
            let d = Data(line)
            if let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], o["type"] as? String == "result" {
                return try claudeAnswer(d)
            }
        }
        throw AssistantError.malformed
    }

    /// Eine Zeile von `codex exec --json`. Wahr = behalten (Fehlermeldungen für die Diagnose).
    static func codexStreamLine(_ line: Data, sink: AssistantLiveSink?) -> Bool {
        guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let type = o["type"] as? String else { return false }
        switch type {
        case "turn.started": sink?.phase(.thinking)
        case "item.completed":
            guard let item = o["item"] as? [String: Any], let text = item["text"] as? String else { return false }
            switch item["type"] as? String {
            case "reasoning": sink?.step(text)
            case "agent_message": sink?.write(text)
            default: break
            }
        case "error", "turn.failed": return true
        default: break
        }
        return false
    }
}

extension AssistantCLIAdapter {
    /// Eine Zeile von `vibe -p --output streaming`: je Nachricht ein JSON-Objekt. Wahr = behalten
    /// (die Antworten des Assistenten).
    static func vibeStreamLine(_ line: Data, sink: AssistantLiveSink?) -> Bool {
        guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let type = o["type"] as? String else { return false }
        switch type {
        case "reasoning": sink?.step(o["text"] as? String ?? "")
        case "message":
            guard o["role"] as? String == "assistant" else { sink?.phase(.waiting); return false }
            sink?.write(vibeText(o))
            return true
        default: break
        }
        return false
    }

    /// Das in Vibe eingestellte Modell (`active_model` in `~/.vibe/config.toml`), nur zur Anzeige.
    static func vibeActiveModel(home: String = NSHomeDirectory()) -> String? {
        guard let text = try? String(contentsOfFile: home + "/.vibe/config.toml", encoding: .utf8) else { return nil }
        for line in text.split(whereSeparator: \.isNewline) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("active_model"), let eq = t.firstIndex(of: "=") else { continue }
            let v = t[t.index(after: eq)...].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            return v.isEmpty ? nil : String(v.prefix(80))
        }
        return nil
    }

    static func vibeText(_ o: [String: Any]) -> String {
        if let s = o["content"] as? String { return s }
        return (o["content"] as? [[String: Any]] ?? []).compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined()
    }

    /// Die letzte Nachricht des Assistenten; Werkzeugaufrufe gibt es nicht (keine Werkzeuge).
    static func vibeAnswer(_ data: Data) throws -> String {
        for line in data.split(separator: UInt8(ascii: "\n")).reversed() {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  o["type"] as? String == "message", o["role"] as? String == "assistant" else { continue }
            if let status = o["generationStatus"] as? String, status != "completed" { throw AssistantError.truncated }
            return try checkedAnswer(vibeText(o))
        }
        throw AssistantError.empty
    }
}

/// Server-Sent Events einer OpenAI-kompatiblen Antwort (`stream: true`), Zeile für Zeile.
/// Dieselben Regeln wie `AssistantServer.answerText`: nur reiner Text des Assistenten, normal beendet.
struct AssistantServerStream {
    private(set) var content = ""
    private(set) var finish: String?
    private(set) var done = false
    private var bytes = 0
    /// Jedes Stück trägt rund 200 Bytes Verpackung für oft nur ein Wort, dazu das Nachdenken:
    /// begrenzt wird deshalb der Antworttext selbst (`maximumResponseBytes`), der ganze Strom
    /// nur grob gegen Endlosschleifen, jede Zeile für sich (v1.20.82, Stephan: „qwen: The answer
    /// was too large“).
    static let maximumStreamBytes = 256 * 1024 * 1024
    static let maximumLineBytes = 256 * 1024

    mutating func consume(_ line: String, sink: AssistantLiveSink?) throws {
        let n = line.utf8.count
        bytes += n + 1
        guard n <= Self.maximumLineBytes, bytes <= Self.maximumStreamBytes else { throw AssistantError.responseTooLarge }
        guard line.hasPrefix("data:") else { return }                 // Kommentare, event:, id:
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { done = true; return }
        guard let o = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { throw AssistantError.malformed }
        if o["error"] != nil { throw AssistantError.malformed }
        if let m = o["model"] as? String { sink?.model(m) }
        guard let choices = o["choices"] as? [[String: Any]] else { throw AssistantError.malformed }
        guard choices.count <= 1 else { throw AssistantError.unexpectedContent }
        guard let c = choices.first else { return }                   // z. B. reine Nutzungszeile
        if let f = c["finish_reason"] as? String { finish = f }
        guard let d = c["delta"] as? [String: Any] else { return }
        if let role = d["role"] as? String, role != "assistant" { throw AssistantError.unexpectedContent }
        if let calls = d["tool_calls"], !(calls is NSNull), (calls as? [Any])?.isEmpty != true { throw AssistantError.unexpectedContent }
        if let call = d["function_call"], !(call is NSNull) { throw AssistantError.unexpectedContent }
        for key in ["reasoning", "reasoning_content"] { if let r = d[key] as? String { sink?.think(r) } }
        if let t = d["content"] as? String, !t.isEmpty {
            content += t
            guard content.utf8.count <= AssistantServer.maximumResponseBytes else { throw AssistantError.responseTooLarge }
            if inThink { sink?.think(t) } else { sink?.write(t) }
        }
    }

    /// Qwen schreibt sein Nachdenken teils als `<think>…</think>` in den Text.
    private var inThink: Bool {
        let head = content.prefix(64).trimmingCharacters(in: .whitespacesAndNewlines)
        return head.hasPrefix("<think>") && !content.contains("</think>")
    }

    func answer() throws -> String {
        switch finish {
        case "stop": break
        case "length": throw AssistantError.truncated
        case "content_filter": throw AssistantError.refused
        default: throw done || finish != nil ? AssistantError.unexpectedContent : AssistantError.transport
        }
        return try AssistantCLIAdapter.checkedAnswer(AssistantServer.stripThinking(content))
    }
}
