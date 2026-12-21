import SwiftUI
import AppKit

/// ⌘C, ⌘X, ⌘V für Regionen linearer Spuren (v1.20.450), einmal je Fenster neben `StepSelectionCommands`. Wirkt nur, wenn
/// der Editor nicht aktiv ist (dort gehören die Kürzel den Steps); bearbeitet der Nutzer gerade Text, geht der Befehl an
/// das Textfeld weiter.
struct RegionKeyCommands: View {
    @ObservedObject var workspace: WorkspaceState
    @ObservedObject var selection: RegionSelectionState
    let engine: SequencerEngine

    var body: some View {
        let arrangement = workspace.arrangementActive
        let has = arrangement && !selection.isEmpty
        ZStack {
            key("c", enabled: has, text: #selector(NSText.copy(_:))) { engine.copySelectedRegions() }
            key("x", enabled: has, text: #selector(NSText.cut(_:))) { engine.cutSelectedRegions() }
            key("v", enabled: arrangement && selection.clipboard != nil, text: #selector(NSText.paste(_:))) { engine.pasteRegions() }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func key(_ k: KeyEquivalent, enabled: Bool, text: Selector, _ action: @escaping () -> Void) -> some View {
        Button("") {
            if NSApp.keyWindow?.firstResponder is NSText { NSApp.sendAction(text, to: nil, from: nil) } else { action() }
        }
        .keyboardShortcut(k, modifiers: .command)
        .disabled(!enabled)
    }
}
