import Foundation
import os
import Darwin
import Security

// MARK: - AssistantCLIAdapter (v1.20.54 Claude Code, v1.20.55 Codex)
//
// Schickt die Anfrage über das unveränderte Programm Claude Code oder Codex des Benutzers,
// angemeldet mit seinem Abo (Stephan: „Claude Abo“, „codex ist auch als clouddienst via Abo“).
// Übernommen aus Planarium (`PatchCLIAdapter`). FoF liest, kopiert oder vermittelt nie eine
// Anmeldung: das Programm startet in einem leeren temporären Ordner mit neu gebauter, minimaler
// Umgebung (keine API-Schlüssel-, Gateway- oder Anbieter-Variablen), alle Werkzeuge und
// Anpassungen aus. Gesendet wird erst, wenn der eigene Status des Programms eine Abo-Anmeldung
// meldet; alles andere (API-Schlüssel, anderer Anbieter, unbekannter Status) wird vorher
// abgelehnt. Kein bezahlter Ersatzweg.

/// Wie ein Senden ohne Antwort enden kann. Die Texte sind fest (`Str.assistantError`): kein
/// Inhalt der Anfrage oder Antwort gelangt hinein.
enum AssistantError: Error, Hashable, Sendable {
    case requestTooLarge, responseTooLarge, timedOut, cancelled, malformed
    case truncated, refused, empty, unexpectedContent
    case programMissing, unsupportedSystem, notSignedIn, notSubscription, programFailed
    /// Programm endete mit Fehlercode (v1.20.71): Code und die letzte aussagekräftige Zeile seiner Fehlerausgabe.
    case programExited(code: Int32, detail: String)
    // Server (OpenAI-kompatibel, v1.20.55)
    case invalidAddress, invalidModel, redirected, unauthorized, rateLimited, rejected(Int), server(Int), transport

    /// Vor dem Senden abgelehnt: nichts hat den Rechner verlassen, die Anfrage zählt nicht.
    var isLocal: Bool {
        switch self {
        case .requestTooLarge, .programMissing, .unsupportedSystem, .notSignedIn, .notSubscription,
             .invalidAddress, .invalidModel: return true
        default: return false
        }
    }
}

/// Ein Gesprächsschritt: die eingefrorene Anfrage, die Antworten des Modells, Reparaturhinweise.
struct AssistantMessage: Sendable, Equatable {
    enum Role: String, Sendable { case user, assistant }
    let role: Role
    let text: String
    init(_ role: Role, _ text: String) { self.role = role; self.text = text }
}

struct AssistantCLIAdapter: Sendable {
    enum Kind: String, Sendable, CaseIterable {
        /// `mistral` = Mistral Vibe (v1.20.80, Stephan: „ein Mistral Abo habe ich ja auch noch“).
        case claudeCode, codex, mistral
        var title: String {
            switch self { case .claudeCode: return "Claude Code"; case .codex: return "Codex"; case .mistral: return "Mistral Vibe" }
        }
        var provider: String {
            switch self { case .claudeCode: return "Anthropic"; case .codex: return "OpenAI"; case .mistral: return "Mistral" }
        }
        var programName: String {
            switch self { case .claudeCode: return "claude"; case .codex: return "codex"; case .mistral: return "vibe" }
        }
        /// Befehl zum Anmelden im Terminal.
        var loginCommand: String {
            switch self { case .claudeCode: return "claude"; case .codex: return "codex login"; case .mistral: return "vibe --setup" }
        }
    }

    /// Was der eigene Status des Programms meldet, entschieden vor jedem Senden.
    enum Login: Equatable, Sendable { case subscription, notSignedIn, notSubscription }

    static let systemText = "You write recipes for the FIRSTofFIFTH step sequencer. Follow the instructions in the message exactly and answer with text only. You have no tools and no files."
    static let maximumPromptBytes = 1024 * 1024
    static let maximumAnswerBytes = 256 * 1024
    /// Für `codex exec` abgeschaltete Werkzeuge und Erweiterungen. Ein Name, den die installierte
    /// Fassung nicht kennt, lässt Codex anhalten (v1.20.73: 0.153 kennt `unified_exec_tty` nicht);
    /// abgeschaltet wird deshalb nur, was `codex features list` nennt — was die Fassung nicht hat,
    /// kann sie auch nicht einschalten. Ohne lesbare Liste gehen alle Namen mit.
    static let codexDisabledFeatures = ["shell_tool", "unified_exec", "unified_exec_tty", "apps", "browser_use",
                                        "browser_use_external", "in_app_browser", "image_generation", "hooks", "plugins",
                                        "remote_plugin", "view_image", "sleep_tool", "tool_suggest", "skill_search",
                                        "shell_snapshot", "computer_use"]
    /// In Statusprüfung und Lauf fest: geprüft wird die Anmeldung, die auch benutzt wird.
    static let codexAuthStore = ["-c", "cli_auth_credentials_store=\"auto\""]
    /// Bekannte Claude-Abos (Codex R11-04): ein unbekannter Wert gilt nicht als Abo.
    static let knownClaudePlans: Set<String> = ["pro", "max", "team", "enterprise"]

    let kind: Kind
    let executable: URL
    /// Leer = Vorgabemodell des Programms.
    let model: String
    /// Denktiefe bei Codex (v1.20.87): low, medium, high oder xhigh. Anderes = medium.
    var effort: String = "medium"
    static let codexEfforts = ["minimal", "low", "medium", "high", "xhigh"]

    /// Modell und Denktiefe aus der eigenen Codex-Einstellung (`~/.codex/config.toml`, nur die
    /// beiden Schlüssel oben in der Datei, vor dem ersten Abschnitt). FoF startet Codex mit
    /// `--ignore-user-config` (keine fremden Werkzeuge, Regeln, MCP-Server) und reicht deshalb
    /// nur diese zwei Werte weiter (v1.20.88). Fehlt etwas: nil.
    static func codexUserSettings(home: String = NSHomeDirectory()) -> (model: String?, effort: String?) {
        let url = URL(fileURLWithPath: home).appendingPathComponent(".codex/config.toml")
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count <= 1 << 20,
              let text = String(data: data, encoding: .utf8) else { return (nil, nil) }
        var model: String?, effort: String?
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { break }
            guard !line.hasPrefix("#"), let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if let hash = value.range(of: " #") { value = String(value[..<hash.lowerBound]).trimmingCharacters(in: .whitespaces) }
            guard value.count >= 2, value.first == "\"" || value.first == "'", value.last == value.first else { continue }
            value = String(value.dropFirst().dropLast())
            if key == "model", isValidModel(value) { model = value }
            if key == "model_reasoning_effort", codexEfforts.contains(value) { effort = value }
        }
        return (model, effort)
    }
    /// Ohne Zeitgrenze (v1.20.79, Stephan: „Die Zeitlimits sollten komplett wegfallen“): die KI
    /// arbeitet, bis sie fertig ist oder „Abbrechen“ gedrückt wird. Tests setzen eine Frist.
    var deadline: TimeInterval = .infinity
    let home: String

    init(kind: Kind, executable: URL, model: String = "", effort: String = "medium", home: String = NSHomeDirectory()) {
        self.kind = kind; self.executable = executable; self.home = home
        // Nur ein sauberer Name geht an das Programm; sonst dessen Vorgabe.
        let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = Self.isValidModel(m) ? m : ""
        self.effort = Self.codexEfforts.contains(effort) ? effort : "medium"
    }

    // MARK: Programm finden

    /// Claude Code braucht macOS 13 oder neuer; Codex läuft ab macOS 12.
    static func isSupported(_ kind: Kind, on version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> Bool {
        kind != .claudeCode || version.majorVersion >= 13
    }

    static func candidates(_ kind: Kind, home: String) -> [String] {
        let name = kind.programName
        var list = ["/opt/homebrew/bin/\(name)", "/usr/local/bin/\(name)", "\(home)/.local/bin/\(name)"]
        if kind == .claudeCode { list.append("\(home)/.claude/local/claude") }
        return list
    }

    /// Das erste installierte Programm (Verweise aufgelöst), das eine ausführbare Datei ist.
    /// Installiert wird nie etwas.
    static func locate(_ kind: Kind, home: String = NSHomeDirectory()) -> URL? {
        for path in candidates(kind, home: home) {
            let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            var info = stat()
            guard stat(resolved.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, access(resolved.path, X_OK) == 0 else { continue }
            return resolved
        }
        return nil
    }

    static func isValidModel(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 100 else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._:/-")
        return name.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    // MARK: Prozessvertrag

    /// Neu gebaute Umgebung: nur, was das Programm für seine Anmeldung und Laufzeit braucht.
    static func environment(home: String, executable: URL, kind: Kind = .claudeCode) -> [String: String] {
        let user = NSUserName()
        let path = ([executable.deletingLastPathComponent().path, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"])
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: ":")
        var env = ["HOME": home, "USER": user, "LOGNAME": user, "LANG": "en_US.UTF-8", "TMPDIR": NSTemporaryDirectory(), "PATH": path]
        if kind == .mistral { env.merge(vibeOverrides) { $1 } }
        return env
    }

    /// Vibe für diesen einen Lauf (Konfigurationsschicht `VIBE_*`, nichts wird in seine Datei
    /// geschrieben): kein Sitzungsprotokoll der Anfrage, Zwischenablage unberührt, kein
    /// Projektkontext aus dem Ordner, keine Verbinder, Meldungen, Aktualisierungsprüfung,
    /// Telemetrie oder Experimente.
    static let vibeOverrides = [
        "VIBE_SESSION_LOGGING__ENABLED": "false", "VIBE_AUTOCOPY_TO_CLIPBOARD": "false",
        "VIBE_INCLUDE_PROJECT_CONTEXT": "false", "VIBE_ENABLE_CONNECTORS": "false",
        "VIBE_ENABLE_NOTIFICATIONS": "false", "VIBE_ENABLE_UPDATE_CHECKS": "false",
        "VIBE_ENABLE_TELEMETRY": "false", "VIBE_EXPERIMENTS__ENABLE": "false",
    ]
    /// Ein Werkzeugname, den es nicht gibt: `--enabled-tools` schaltet im Programmmodus alle anderen ab.
    static let vibeNoTools = "fof_no_tools"

    /// Vibe hat keinen Statusbefehl: angemeldet ist es, wenn sein Schlüssel im Schlüsselbund
    /// (`ai.mistral.vibe`, älter `vibe`) oder in `~/.vibe/.env` steht. Gelesen werden nur die
    /// Merkmale, nie der Schlüssel (keine Rückfrage des Schlüsselbunds). Ein Vibe-Schlüssel gehört
    /// zum Mistral-Konto des Benutzers (Le Chat Pro); ein Abo lässt sich daran nicht von
    /// Bezahlung je Nutzung unterscheiden.
    static func mistralLogin(home: String, keychain: (String) -> Bool = mistralKeychainHasKey) -> Login {
        if ["ai.mistral.vibe", "vibe"].contains(where: keychain) { return .subscription }
        let env = (try? String(contentsOfFile: home + "/.vibe/.env", encoding: .utf8)) ?? ""
        let hasKey = env.split(whereSeparator: \.isNewline).contains {
            let line = $0.trimmingCharacters(in: .whitespaces)
            return line.hasPrefix("MISTRAL_API_KEY=") && line.count > "MISTRAL_API_KEY=".count + 2
        }
        return hasKey ? .subscription : .notSignedIn
    }

    static func mistralKeychainHasKey(service: String) -> Bool {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: "MISTRAL_API_KEY", kSecMatchLimit as String: kSecMatchLimitOne,
                                    kSecReturnAttributes as String: true]
        var out: CFTypeRef?
        return SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess
    }

    func statusArguments() -> [String] {
        switch kind {
        case .claudeCode: return ["auth", "status", "--json"]
        case .codex: return ["login", "status"] + Self.codexAuthStore
        case .mistral: return []
        }
    }

    /// Die abzuschaltenden Namen, die diese Codex-Fassung kennt; nil = Liste nicht lesbar → alle.
    static func codexFeaturesToDisable(known: Set<String>?) -> [String] {
        guard let known, !known.isEmpty else { return codexDisabledFeatures }
        return codexDisabledFeatures.filter(known.contains)
    }

    /// Erste Spalte von `codex features list`.
    static func codexFeatureNames(_ stdout: Data) -> Set<String> {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789_")
        return Set(String(decoding: stdout, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap { line in
            guard let name = line.split(separator: " ").first.map(String.init), !name.isEmpty,
                  name.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
            return name
        })
    }

    func sendArguments(directory: String, answerFile: String, knownFeatures: Set<String>? = nil) -> [String] {
        switch kind {
        case .claudeCode:
            // Ereignisstrom statt eines einzigen Ergebnisses: zum Mitlesen (v1.20.79).
            var args = ["-p", "--safe-mode", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                        "--tools", "", "--strict-mcp-config",
                        "--disable-slash-commands", "--no-session-persistence", "--system-prompt", Self.systemText]
            if !model.isEmpty { args += ["--model", model] }
            return args
        case .codex:
            var args = ["exec"] + Self.codexAuthStore
            for feature in Self.codexFeaturesToDisable(known: knownFeatures) { args += ["--disable", feature] }
            args += ["-c", "web_search=\"disabled\"", "-c", "project_doc_max_bytes=0", "-c", "model_reasoning_effort=\"\(effort)\"",
                     "-c", "model_reasoning_summary=\"auto\"", "--json",
                     "--ignore-user-config", "--ignore-rules", "--sandbox", "read-only", "--skip-git-repo-check", "--ephemeral",
                     "--color", "never", "-C", directory, "--output-last-message", answerFile]
            if !model.isEmpty { args += ["-m", model] }
            return args
        case .mistral:
            // Anfrage über stdin (nicht in der Prozessliste), eine Runde, keine Werkzeuge.
            return ["-p", "--output", "streaming", "--max-turns", "1", "--enabled-tools", Self.vibeNoTools, "--workdir", directory]
        }
    }

    /// Nur eine genau erkannte Abo-Anmeldung zählt. Exit 0 allein heißt „irgendwie angemeldet“,
    /// das kann ein API-Schlüssel sein.
    static func login(_ kind: Kind, status: Int32, stdout: Data, stderr: Data = Data()) -> Login {
        switch kind {
        case .claudeCode:
            guard let object = try? JSONSerialization.jsonObject(with: stdout) as? [String: Any] else { return status == 0 ? .notSubscription : .notSignedIn }
            guard object["loggedIn"] as? Bool == true else { return .notSignedIn }
            guard status == 0 else { return .notSubscription }
            guard object["authMethod"] as? String == "claude.ai", object["apiProvider"] as? String == "firstParty",
                  let plan = object["subscriptionType"] as? String, knownClaudePlans.contains(plan.lowercased()) else { return .notSubscription }
            return .subscription
        case .codex:
            // Codex meldet den Status auf stderr (ältere Fassungen auf stdout): beide lesen.
            let text = (String(data: stderr, encoding: .utf8) ?? "") + "\n" + (String(data: stdout, encoding: .utf8) ?? "")
            let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            if status == 0, lines.contains("Logged in using ChatGPT") { return .subscription }
            return lines.contains { $0.hasPrefix("Logged in") } ? .notSubscription : .notSignedIn
        case .mistral:
            return .notSignedIn                       // kein Statusbefehl, siehe `mistralLogin`
        }
    }

    /// Das Gespräch als eine Anfrage: eine einzelne geht unverändert, spätere zitieren die
    /// früheren zwischen festen Markierungen.
    static func prompt(_ messages: [AssistantMessage]) -> String {
        guard messages.count > 1 else { return messages.first?.text ?? "" }
        var text = "This is a continuing conversation, quoted between markers. Answer only the LAST user message now. The earlier messages are context: the first one holds the rules and the guide that still apply, and your earlier answers are what the last message refers to.\n"
        for message in messages {
            text += "\n<<<\(message.role == .user ? "USER" : "ASSISTANT")>>>\n\(message.text)\n<<<END>>>\n"
        }
        return text
    }

    static func claudeAnswer(_ data: Data) throws -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], object["type"] as? String == "result" else {
            throw AssistantError.malformed
        }
        guard object["is_error"] as? Bool == false, object["subtype"] as? String == "success" else { throw AssistantError.programFailed }
        if let stop = object["stop_reason"] as? String {
            if stop == "max_tokens" { throw AssistantError.truncated }
            if stop == "refusal" { throw AssistantError.refused }
        }
        guard let text = object["result"] as? String else { throw AssistantError.malformed }
        return try checkedAnswer(text)
    }

    static func checkedAnswer(_ text: String) throws -> String {
        guard text.utf8.count <= maximumAnswerBytes else { throw AssistantError.responseTooLarge }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AssistantError.empty }
        return text
    }

    static func codexAnswer(file: URL) throws -> String {
        var info = stat()
        guard lstat(file.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { throw AssistantError.empty }
        guard info.st_size <= off_t(maximumAnswerBytes) else { throw AssistantError.responseTooLarge }
        guard let data = FileManager.default.contents(atPath: file.path), data.count <= maximumAnswerBytes,
              let text = String(data: data, encoding: .utf8) else { throw AssistantError.malformed }
        return try checkedAnswer(text)
    }

    // MARK: Ausführen

    static let log = Logger(subsystem: "com.firstoffifth.sequencer", category: "assistant")

    /// Fehlerausgabe ohne das Echo der Anfrage (Codex wiederholt sie zwischen <stdin> … </stdin>).
    static func diagnosticTail(_ stderr: Data, limit: Int = 4000) -> String {
        var text = String(decoding: stderr, as: UTF8.self)
        if let a = text.range(of: "<stdin>"), let b = text.range(of: "</stdin>", range: a.upperBound..<text.endIndex) {
            text.replaceSubrange(a.lowerBound..<b.upperBound, with: "<stdin …>")
        }
        return String(text.suffix(limit))
    }

    /// Die aussagekräftigste Zeile für den Chat: eine mit „error“, sonst die letzte nicht leere.
    static func failureDetail(_ stderr: Data, stdout: Data) -> String {
        let lines = (diagnosticTail(stderr) + "\n" + String(decoding: stdout.suffix(2000), as: UTF8.self))
            .split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let pick = lines.last { $0.localizedCaseInsensitiveContains("error") } ?? lines.last ?? ""
        return String(pick.prefix(300))
    }

    private func preflight() throws {
        guard Self.isSupported(kind) else { throw AssistantError.unsupportedSystem }
        var info = stat()
        guard stat(executable.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, access(executable.path, X_OK) == 0 else {
            throw AssistantError.programMissing
        }
    }

    /// Führt `body` in einem frischen privaten Ordner aus, der danach entfernt wird.
    private func inFreshFolder<T>(_ body: (URL) async throws -> T) async throws -> T {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory.appendingPathComponent("fof-assistant-\(UUID().uuidString)", isDirectory: true)
        do { try fileManager.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]) }
        catch { throw AssistantError.programFailed }
        defer { try? fileManager.removeItem(at: directory) }
        do { return try await body(directory) }
        catch let error as AssistantError { throw error }
        catch let failure as AssistantChildProcess.Failure {
            switch failure {
            case .launch: throw AssistantError.programMissing
            case .timedOut: throw AssistantError.timedOut
            case .cancelled: throw AssistantError.cancelled
            case .stdoutTooLarge: throw AssistantError.responseTooLarge
            }
        } catch { throw AssistantError.cancelled }
    }

    private func login(in directory: URL, until end: TimeInterval) async throws -> Login {
        if kind == .mistral { return Self.mistralLogin(home: home) }
        let status = try await AssistantChildProcess(executable: executable.path, arguments: statusArguments(),
                                                     environment: Self.environment(home: home, executable: executable),
                                                     directory: directory.path, stdoutLimit: 64 * 1024, stderrLimit: 64 * 1024)
            .run(until: min(end, AssistantChildProcess.now() + 20))
        return Self.login(kind, status: status.status, stdout: status.stdout, stderr: status.stderr)
    }

    /// Welche Funktionen die installierte Codex-Fassung kennt (lokal, nichts geht ins Netz).
    private func codexFeatures(in directory: URL, until end: TimeInterval) async throws -> Set<String>? {
        let out = try await AssistantChildProcess(executable: executable.path, arguments: ["features", "list"],
                                                  environment: Self.environment(home: home, executable: executable),
                                                  directory: directory.path, stdoutLimit: 256 * 1024, stderrLimit: 64 * 1024)
            .run(until: min(end, AssistantChildProcess.now() + 20))
        guard out.status == 0 else { return nil }
        let names = Self.codexFeatureNames(out.stdout)
        return names.isEmpty ? nil : names
    }

    /// Der Anmeldestatus des Programms, ohne etwas an ein Modell zu schicken.
    func checkLogin() async throws -> Login {
        try preflight()
        return try await inFreshFolder { try await login(in: $0, until: AssistantChildProcess.now() + 20) }
    }

    /// Prüft die Anmeldung (Teil derselben Frist), dann einmal senden. Wirft nur
    /// `AssistantError`; die lokalen Ablehnungen (`isLocal`) geschehen vor dem Senden.
    func send(_ messages: [AssistantMessage]) async throws -> String {
        try preflight()
        guard model.isEmpty || Self.isValidModel(model) else { throw AssistantError.invalidModel }
        // Vibe hat keinen Schalter für einen eigenen Systemtext: er steht vorn in der Anfrage.
        let prompt = Data(((kind == .mistral ? Self.systemText + "\n\n" : "") + Self.prompt(messages)).utf8)
        guard prompt.count <= Self.maximumPromptBytes else { throw AssistantError.requestTooLarge }
        let end = AssistantChildProcess.now() + deadline
        return try await inFreshFolder { directory in
            switch try await login(in: directory, until: end) {
            case .subscription: break
            case .notSignedIn: throw AssistantError.notSignedIn
            case .notSubscription: throw AssistantError.notSubscription
            }
            try Task.checkCancellation()
            let answerFile = directory.appendingPathComponent("answer.txt")
            let known = kind == .codex ? try await codexFeatures(in: directory, until: end) : nil
            try Task.checkCancellation()
            var run = AssistantChildProcess(executable: executable.path,
                                            arguments: sendArguments(directory: directory.path, answerFile: answerFile.path, knownFeatures: known),
                                            environment: Self.environment(home: home, executable: executable, kind: kind), directory: directory.path)
            run.input = prompt
            let sink = AssistantLive.sink, kind = self.kind
            run.onStdoutLine = { line in
                switch kind {
                case .claudeCode: return Self.claudeStreamLine(line, sink: sink)
                case .codex: return Self.codexStreamLine(line, sink: sink)
                case .mistral: return Self.vibeStreamLine(line, sink: sink)
                }
            }
            sink?.phase(.waiting)
            if kind == .mistral, let m = Self.vibeActiveModel(home: home) { sink?.model(m) }
            let output = try await run.run(until: end)
            guard output.status == 0 else {
                let detail = Self.failureDetail(output.stderr, stdout: output.stdout)
                Self.log.error("\(kind.title, privacy: .public) exit \(output.status, privacy: .public): \(Self.diagnosticTail(output.stderr), privacy: .public)")
                throw AssistantError.programExited(code: output.status, detail: detail)
            }
            switch kind {
            case .claudeCode: return try Self.claudeStreamAnswer(output.stdout)
            case .codex: return try Self.codexAnswer(file: answerFile)
            case .mistral: return try Self.vibeAnswer(output.stdout)
            }
        }
    }
}
