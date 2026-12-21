import SwiftUI
import AppKit

/// Fenstergröße des Hauptfensters (v1.20.3): Ohne gespeicherte Größe füllt das Fenster
/// 92 % von Breite und Höhe der sichtbaren Bildschirmfläche, mittig – wie DAWs beim ersten Start. Danach gilt,
/// was der Nutzer eingestellt hat; gespeichert unter eigenem Namen, damit die frühere,
/// kleine SwiftUI-Größe einmalig abgelöst wird. Vollbild bleibt unberührt.
struct MainWindowFrame: NSViewRepresentable {
    static let autosaveName = "FoFMainWindow"
    /// Das Hauptfenster (Zuordnung von Klicks und Scrollen, Plan A2); SwiftUIs eigene Kennung bleibt unberührt.
    @MainActor static weak var mainWindow: NSWindow?
    static let screenFraction: CGFloat = 0.92

    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    /// Rechteck für den ersten Start: Anteil der sichtbaren Fläche, mittig; mindestens `minSize`, außer der Bildschirm ist kleiner.
    static func initialFrame(visible v: NSRect, minSize: NSSize) -> NSRect {
        let w = min(v.width,  max(minSize.width,  (v.width  * screenFraction).rounded()))
        let h = min(v.height, max(minSize.height, (v.height * screenFraction).rounded()))
        return NSRect(x: (v.midX - w / 2).rounded(), y: (v.midY - h / 2).rounded(), width: w, height: h)
    }

    final class Probe: NSView {
        private var applied = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard !applied, let window else { return }
            applied = true
            MainWindowFrame.mainWindow = window
            // Nach SwiftUIs eigener Anfangsgröße setzen, sonst überschreibt sie unseren Rahmen.
            DispatchQueue.main.async {
                defer { window.setFrameAutosaveName(MainWindowFrame.autosaveName) }
                guard !window.styleMask.contains(.fullScreen),
                      !window.setFrameUsingName(MainWindowFrame.autosaveName),
                      let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
                window.setFrame(MainWindowFrame.initialFrame(visible: visible, minSize: window.minSize),
                                display: true)
            }
        }
    }
}
