import SwiftUI
import AppKit

/// Geführte Einrichtung des gewählten KI-Wegs (v1.20.145): Schritte mit Haken, Befehl zum Kopieren
/// oder Ausführen im Terminal, Anleitung des Anbieters, erneute Prüfung — auch von selbst, sobald
/// FoF wieder nach vorn kommt (der Nutzer war im Terminal).
struct AssistantSetupView: View {
    @ObservedObject var model: AssistantModel
    let s: Str
    let close: () -> Void
    @State private var copied: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(s.setupTitle(s.assistantRouteTitle(model.route))).font(.headline)
            content
            Divider()
            HStack {
                if model.route.program != nil {
                    Button(s.setupRecheck) { model.refreshProgramStatus() }
                        .disabled(model.programStatus == .checking)
                }
                Spacer()
                Button(s.setupDone) { close() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 460)
        .onAppear { model.refreshProgramStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshProgramStatus()
        }
    }

    @ViewBuilder private var content: some View {
        if let kind = model.route.program {
            let steps = AssistantSetup.steps(kind, status: model.programStatus, supported: AssistantCLIAdapter.isSupported(kind))
            Text(s.setupIntro(kind.title, provider: kind.provider)).font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(steps.enumerated()), id: \.offset) { i, step in row(i + 1, step, kind) }
            if AssistantSetup.isReady(steps) {
                Label(s.setupReady, systemImage: "checkmark.seal.fill").foregroundColor(.green)
            }
            Button(s.setupGuide(kind.provider)) { NSWorkspace.shared.open(AssistantSetup.guide(kind)) }
                .buttonStyle(.link)
        } else if model.route == .server {
            Text(s.setupServer).font(.callout).fixedSize(horizontal: false, vertical: true)
        } else {
            Text(s.setupCopyRoute).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ n: Int, _ step: AssistantSetup.Step, _ kind: AssistantCLIAdapter.Kind) -> some View {
        HStack(alignment: .top, spacing: 10) {
            icon(step.state).frame(width: 18)
            VStack(alignment: .leading, spacing: 6) {
                Text("\(n). " + s.setupStepTitle(step.kind, program: kind.title)).font(.callout.weight(.semibold))
                if step.state == .todo || step.state == .blocked, let text = s.setupStepHelp(step, kind: kind) {
                    Text(text).font(.caption).foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if step.state == .todo, let command = step.command {
                    Text(command).font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.12)))
                    HStack(spacing: 8) {
                        Button(copied == command ? s.setupCopied : s.setupCopy(command)) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(command, forType: .string)
                            copied = command
                        }
                        Button(s.setupRunInTerminal) {
                            AssistantSetup.runInTerminal(command, note: s.setupTerminalNote)
                        }
                        .help(s.setupRunInTerminalHelp)
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    @ViewBuilder private func icon(_ state: AssistantSetup.StepState) -> some View {
        switch state {
        case .done: Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
        case .todo: Image(systemName: "circle").foregroundColor(.orange)
        case .blocked: Image(systemName: "minus.circle").foregroundColor(.secondary)
        case .checking: ProgressView().controlSize(.small)
        }
    }
}
