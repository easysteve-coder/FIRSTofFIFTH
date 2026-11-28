import Testing
import Foundation
@testable import VintageSequencer

// v1.20.145 — geführte Einrichtung des KI-Wegs: Schritte aus dem Programmstand, nur feste Befehle
// fürs Terminal, Skript syntaktisch gültig (geprüft mit `zsh -n`, nichts wird ausgeführt).
struct AssistantSetupTests {

    private func states(_ steps: [AssistantSetup.Step]) -> [AssistantSetup.StepState] { steps.map(\.state) }

    @Test func stepsFollowTheProgramStatus() {
        let k = AssistantCLIAdapter.Kind.claudeCode
        #expect(states(AssistantSetup.steps(k, status: .checking, supported: true)) == [.done, .checking, .checking])
        #expect(states(AssistantSetup.steps(k, status: .ready, supported: true)) == [.done, .done, .done])
        #expect(AssistantSetup.isReady(AssistantSetup.steps(k, status: .ready, supported: true)))
        let missing = AssistantSetup.steps(k, status: .problem(.programMissing), supported: true)
        #expect(states(missing) == [.done, .todo, .blocked])
        #expect(missing[1].command == AssistantSetup.installCommand(k))
        let login = AssistantSetup.steps(k, status: .problem(.notSignedIn), supported: true)
        #expect(states(login) == [.done, .done, .todo] && login[2].command == "claude")
        let key = AssistantSetup.steps(.codex, status: .problem(.notSubscription), supported: true)
        #expect(states(key) == [.done, .done, .todo] && key[2].command == "codex login" && key[2].problem == .notSubscription)
        #expect(!AssistantSetup.isReady(key))
    }

    @Test func anOldSystemBlocksEveryStep() {
        let s = AssistantSetup.steps(.claudeCode, status: .problem(.unsupportedSystem), supported: true)
        #expect(states(s) == [.blocked, .blocked, .blocked])
        #expect(states(AssistantSetup.steps(.claudeCode, status: .ready, supported: false)) == [.blocked, .blocked, .blocked])
    }

    @Test func onlyFixedCommandsReachTheTerminal() {
        for k in AssistantCLIAdapter.Kind.allCases {
            #expect(AssistantSetup.isAllowed(AssistantSetup.installCommand(k)))
            #expect(AssistantSetup.isAllowed(k.loginCommand))
        }
        #expect(!AssistantSetup.isAllowed("rm -rf ~"))
        #expect(AssistantSetup.terminalScript("echo hi; rm -rf ~", note: "x") == nil)
    }

    @Test func terminalScriptsAreValidZsh() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fof-setup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let commands = AssistantCLIAdapter.Kind.allCases.flatMap { [AssistantSetup.installCommand($0), $0.loginCommand] }
        for (i, c) in commands.enumerated() {
            let script = try #require(AssistantSetup.terminalScript(c, note: "Fertig — zurück zu FoF, it's done."))
            #expect(script.contains("\n\(c)\n"))
            let file = dir.appendingPathComponent("s\(i).command")
            try script.write(to: file, atomically: true, encoding: .utf8)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = ["-n", file.path]
            try p.run(); p.waitUntilExit()
            #expect(p.terminationStatus == 0, "Syntax: \(c)")
        }
    }

    @Test func everyStepHasHelpWhereItIsOpen() {
        for lang in ["en", "de"] {
            let s = Str(lang)
            for k in AssistantCLIAdapter.Kind.allCases {
                for status in [AssistantModel.ProgramStatus.problem(.programMissing), .problem(.notSignedIn),
                               .problem(.notSubscription), .problem(.programFailed)] {
                    for step in AssistantSetup.steps(k, status: status, supported: true) where step.state == .todo {
                        #expect(!(s.setupStepHelp(step, kind: k) ?? "").isEmpty, "\(lang) \(k) \(status)")
                    }
                }
            }
        }
    }
}
