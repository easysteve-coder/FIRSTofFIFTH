import SwiftUI
import AppKit

// MARK: - StepSelectionCommands

/// Tastenbefehle der Step-Markierung, einmal je Fenster (v1.20.17; vorher je Zeile in der
/// Aktionsleiste über den Steps, die es nicht mehr gibt).
///
///   ⌘A alle Steps der markierten bzw. zuletzt berührten Spur · ⌘C kopieren · ⌘V einfügen ·
///   ⌫ leeren · ⌘I Mehrfacheditor (wie „Informationen" im Finder) · ⎋ Markierung aufheben.
///
/// Unsichtbare Tasten im Fenster fangen ihr Kürzel vor dem Menü ab. Bearbeitet der Nutzer
/// gerade Text (Spurname, Suchfeld), geht der Befehl an das Textfeld weiter — sonst ginge dort
/// ⌘A/⌘C/⌘V/⌫ verloren. Ziel ist `StepSelectionState.target`.
struct StepSelectionCommands: View {
    /// Im Arrangement gehört ⌫ den Clips und Regionen (L5b, Codex 89-9).
    @ObservedObject var workspace: WorkspaceState
    @EnvironmentObject private var selection: StepSelectionState
    @EnvironmentObject private var pes: PresetEditorState
    @Environment(\.sequencerEngine) private var engineRef
    @Environment(\.documentUndo) private var undoManager
    @AppStorage("appLanguage") private var lang: String = "en"
    private let writer = ModelWriter()
    private var s: Str { Str(lang) }

    private var hasSelection: Bool { selection.count > 0 }

    var body: some View {
        ZStack {
            // Auch ⌘A und Escape nur mit aktivem Editor (Codex 97-3): sonst wüchse oder schwände eine alte Auswahl.
            key("a", .command, enabled: workspace.editorActive, text: #selector(NSText.selectAll(_:))) {
                selection.target?.selectAll()
            }
            key("c", .command, enabled: hasSelection && workspace.editorActive, text: #selector(NSText.copy(_:))) { copy() }
            key("v", .command, enabled: hasSelection && workspace.editorActive && !pes.stepClipboard.isEmpty,
                text: #selector(NSText.paste(_:))) { paste() }
            key(.delete, [], enabled: hasSelection && workspace.editorActive, text: #selector(NSText.deleteBackward(_:))) { clear() }
            key("i", .command, enabled: hasSelection && workspace.editorActive, text: nil) {
                selection.active?.showMultiEdit = true
            }
            key(.escape, [], enabled: hasSelection && workspace.editorActive, text: nil) {
                selection.active?.selectedSteps = []
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func key(_ k: KeyEquivalent, _ mods: EventModifiers, enabled: Bool, text: Selector?,
                     _ action: @escaping () -> Void) -> some View {
        Button("") {
            if let text, NSApp.keyWindow?.firstResponder is NSText {
                NSApp.sendAction(text, to: nil, from: nil)
            } else {
                action()
            }
        }
        .keyboardShortcut(k, modifiers: mods)
        .disabled(!enabled)
    }

    private func copy() {
        guard let grid = selection.active, let track = grid.model, let engine = engineRef else { return }
        engine.copySteps(from: track.data, at: Array(grid.selectedSteps))
    }

    private func paste() {
        guard let grid = selection.active, let track = grid.model, let engine = engineRef else { return }
        engine.pasteSteps(to: track.data, at: Array(grid.selectedSteps).sorted())
        grid.selectedSteps = []
    }

    private func clear() {
        guard let grid = selection.active, let track = grid.model else { return }
        let old = track.lane.steps
        var steps = old
        for i in grid.selectedSteps where steps.indices.contains(i) { steps[i] = Step() }
        writer.apply(.setSteps(trackID: track.id, oldSteps: old, newSteps: steps, actionName: s.undoClear),
                     to: track.data, undoManager: undoManager)
        grid.selectedSteps = []
    }
}

// MARK: - StepSelectionStatus

/// Hinweis in der Statusleiste, solange Steps markiert sind (v1.20.17).
struct StepSelectionStatus: View {
    @ObservedObject var workspace: WorkspaceState
    @EnvironmentObject private var selection: StepSelectionState
    @EnvironmentObject private var pes: PresetEditorState
    @AppStorage("appLanguage") private var lang: String = "en"

    var body: some View {
        if selection.count > 0, workspace.editorActive {
            Text(Str(lang).stepSelectionStatus(selection.count, canPaste: !pes.stepClipboard.isEmpty))
                .font(VintageTheme.monoSmall)
                .foregroundColor(Color(red: 0.45, green: 0.70, blue: 1.0))
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }
}

// MARK: - LaneFocusRing

/// Rahmen um die zuletzt berührte Step-Spur (v1.20.17). Blatt-View: nur er beobachtet den Fokus,
/// die Zeile nicht. Farbe wie markierte Steps.
struct LaneFocusRing: View {
    @ObservedObject var focus: LaneFocus
    let trackID: UUID

    static let color = Color(red: 0.3, green: 0.6, blue: 1.0)

    var body: some View {
        RoundedRectangle(cornerRadius: 7)
            .strokeBorder(Self.color.opacity(focus.trackID == trackID ? 0.9 : 0), lineWidth: 1.5)
            .allowsHitTesting(false)
    }
}
