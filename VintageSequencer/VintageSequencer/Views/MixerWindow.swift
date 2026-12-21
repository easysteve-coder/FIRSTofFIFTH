import SwiftUI
import AppKit

/// Mixer wahlweise im eigenen Fenster (v1.20.365, Stephan: Mixer per Sidecar auf dem iPad).
///
/// `showMixer` bleibt der Schalter für „Mixer sichtbar“, `mixerDetached` wählt den Ort. Schließt man das Fenster,
/// dockt der Mixer wieder unten an. Größe, Lage und Bildschirm merkt AppKit unter dem Autosave-Namen; fehlt der
/// Bildschirm beim nächsten Öffnen (Sidecar getrennt), legt AppKit das Fenster auf den Hauptbildschirm.
/// Pegelanzeigen laufen über den Takt des eigenen Fensters (`MeterTicker.ticker(for:)`).
@MainActor
final class MixerWindowController: NSObject, NSWindowDelegate {
    static let shared = MixerWindowController()
    static let detachedKey = "mixerDetached"
    private static let autosaveName = "FoFMixerWindow"

    private var window: NSWindow?
    private var closingByCode = false

    var isOpen: Bool { window != nil }

    func show(title: String, content: () -> AnyView) {
        if let w = window { w.title = title; return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: MixerDock.maxHeight),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable],
                         backing: .buffered, defer: false)
        w.title = title
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: content())
        w.contentMinSize = NSSize(width: 400, height: MixerDock.minHeight)
        w.delegate = self
        w.appearance = NSAppearance(named: .darkAqua)
        if !w.setFrameUsingName(Self.autosaveName) { w.center() }
        w.setFrameAutosaveName(Self.autosaveName)
        w.makeKeyAndOrderFront(nil)
        window = w
    }

    func hide() {
        guard let w = window else { return }
        closingByCode = true
        w.close()
        closingByCode = false
    }

    func windowWillClose(_ notification: Notification) {
        window?.contentView = nil        // SwiftUI-Baum samt Beobachtungen abbauen
        window = nil
        // Schließen durch den Nutzer: zurück ins Hauptfenster.
        if !closingByCode { UserDefaults.standard.set(false, forKey: Self.detachedKey) }
    }
}

/// Hält Fenster und Schalter in Übereinstimmung; sitzt unsichtbar im Hauptfenster und reicht dessen Umgebung weiter.
struct MixerWindowBridge: View {
    @EnvironmentObject private var engine: SequencerEngine
    @EnvironmentObject private var notesStore: NotesStore
    @Environment(\.documentUndo) private var documentUndo
    @AppStorage("showMixer") private var showMixer = false
    @AppStorage(MixerWindowController.detachedKey) private var detached = false
    @AppStorage("appLanguage") private var lang: String = "en"

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onValueChange(of: showMixer && detached, initial: true) { _ in sync() }
    }

    private func sync() {
        guard showMixer && detached else { MixerWindowController.shared.hide(); return }
        let engine = engine, notes = notesStore, undo = documentUndo
        MixerWindowController.shared.show(title: Str(lang).mixerWindowTitle) {
            AnyView(MixerDock(fillsWindow: true)
                .environmentObject(notes)
                .environmentObject(engine)
                .environment(\.documentUndo, undo)
                // Unbeobachtete Engine für Kanalzüge und Zeilen (Codex 97-1: ohne sie stürzt der erste Kanalzug ab).
                .environment(\.sequencerEngine, engine)
                .environmentObject(engine.transportState)
                .environmentObject(engine.presetEditorState)
                .environmentObject(engine.midiLearnState)
                .environmentObject(engine.stepSelection)
                .environmentObject(engine.playbackDisplay)
                .environmentObject(engine.scrollState)
                .environmentObject(engine.stepWidthState)
                .environmentObject(engine.viewportController)
                .environmentObject(engine.interactionController)
                .environmentObject(engine.clockDiagnostics)
                .environmentObject(engine.midi)
                .preferredColorScheme(.dark))
        }
    }
}
