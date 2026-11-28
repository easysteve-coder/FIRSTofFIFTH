import Foundation
import AppKit

/// Geführte Einrichtung eines KI-Wegs (v1.20.145, Stephan: „da sollte eine Anleitung in dem KI-Bereich
/// von FoF liegen, oder ein Assistent, der hilft, die Verbindung herzustellen“).
///
/// Aus dem gemeldeten Programmstand (`AssistantModel.ProgramStatus`) werden die Schritte abgeleitet:
/// System passt, Programm installiert, mit dem Abo angemeldet. Installiert und angemeldet wird nie von
/// FoF selbst — FoF zeigt den offiziellen Befehl des Anbieters, kopiert ihn oder öffnet ihn auf Klick
/// im Terminal, und prüft danach erneut. Installationsbefehle und Anleitungen geprüft am 28.11.2026:
/// alle drei Programme landen in `~/.local/bin`, wo `AssistantCLIAdapter.locate` sucht.
enum AssistantSetup {

    enum StepState: Equatable { case done, todo, blocked, checking }

    enum StepKind: Equatable { case system, install, login }

    struct Step: Equatable {
        let kind: StepKind
        let state: StepState
        /// Befehl zum Kopieren bzw. Ausführen im Terminal (nur bei `.todo`).
        let command: String?
        /// Fehler, der den Schritt offen hält (für den genauen Text).
        let problem: AssistantError?
    }

    static func installCommand(_ kind: AssistantCLIAdapter.Kind) -> String {
        switch kind {
        case .claudeCode: return "curl -fsSL https://claude.ai/install.sh | bash"
        case .codex:      return "curl -fsSL https://chatgpt.com/codex/install.sh | sh"
        case .mistral:    return "curl -LsSf https://mistral.ai/vibe/install.sh | bash"
        }
    }

    /// Offizielle Anleitung des Anbieters.
    static func guide(_ kind: AssistantCLIAdapter.Kind) -> URL {
        switch kind {
        case .claudeCode: return URL(string: "https://code.claude.com/docs/en/setup")!
        case .codex:      return URL(string: "https://learn.chatgpt.com/docs/codex/cli")!
        case .mistral:    return URL(string: "https://docs.mistral.ai/vibe/code/cli/install-setup")!
        }
    }

    /// Schritte für einen Programmweg. `status == nil` oder `.checking`: Prüfung läuft.
    static func steps(_ kind: AssistantCLIAdapter.Kind, status: AssistantModel.ProgramStatus?,
                      supported: Bool) -> [Step] {
        guard supported else {
            return [Step(kind: .system, state: .blocked, command: nil, problem: .unsupportedSystem),
                    Step(kind: .install, state: .blocked, command: nil, problem: nil),
                    Step(kind: .login, state: .blocked, command: nil, problem: nil)]
        }
        let system = Step(kind: .system, state: .done, command: nil, problem: nil)
        switch status {
        case nil, .checking?:
            return [system, Step(kind: .install, state: .checking, command: nil, problem: nil),
                    Step(kind: .login, state: .checking, command: nil, problem: nil)]
        case .ready?:
            return [system, Step(kind: .install, state: .done, command: nil, problem: nil),
                    Step(kind: .login, state: .done, command: nil, problem: nil)]
        case .problem(let e)?:
            if e == .programMissing {
                return [system, Step(kind: .install, state: .todo, command: installCommand(kind), problem: e),
                        Step(kind: .login, state: .blocked, command: nil, problem: nil)]
            }
            if e == .unsupportedSystem {
                return steps(kind, status: nil, supported: false)
            }
            // Installiert; Anmeldung fehlt, ist kein Abo oder das Programm meldet einen Fehler.
            return [system, Step(kind: .install, state: .done, command: nil, problem: nil),
                    Step(kind: .login, state: .todo, command: kind.loginCommand, problem: e)]
        }
    }

    /// Alles erledigt?
    static func isReady(_ steps: [Step]) -> Bool { steps.allSatisfy { $0.state == .done } }

    // MARK: Terminal

    /// Öffnet `command` im Terminal (Main). Schreibt eine kleine `.command`-Datei in den Cache von FoF
    /// und lässt macOS sie öffnen — ohne Apple-Events-Berechtigung. Nur feste Befehle aus dieser Datei,
    /// nie Eingaben des Nutzers. Das Fenster bleibt danach offen (Anmeldung, Rückmeldungen lesen).
    /// Nur diese festen Befehle dürfen ins Terminal (nie Eingaben des Nutzers).
    static func isAllowed(_ command: String) -> Bool {
        AssistantCLIAdapter.Kind.allCases.contains { installCommand($0) == command || $0.loginCommand == command }
    }

    /// Inhalt der `.command`-Datei; nil für einen nicht zugelassenen Befehl. Das Fenster bleibt danach
    /// offen (Anmeldung, Rückmeldungen lesen).
    static func terminalScript(_ command: String, note: String) -> String? {
        guard isAllowed(command) else { return nil }
        let quotedNote = note.replacingOccurrences(of: "'", with: "'\\''")
        let quotedCommand = command.replacingOccurrences(of: "'", with: "'\\''")
        return """
        #!/bin/zsh -l
        clear
        echo '$ \(quotedCommand)'
        echo
        \(command)
        echo
        echo '\(quotedNote)'
        exec /bin/zsh -l

        """
    }

    @MainActor @discardableResult
    static func runInTerminal(_ command: String, note: String) -> Bool {
        guard let script = terminalScript(command, note: note) else { return false }
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FIRSTofFIFTH", isDirectory: true)
        let file = dir.appendingPathComponent("FoF-Einrichtung.command")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try script.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        } catch { return false }
        return NSWorkspace.shared.open(file)
    }
}
