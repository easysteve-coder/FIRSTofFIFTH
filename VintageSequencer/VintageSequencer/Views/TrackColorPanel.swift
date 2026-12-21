import AppKit
import SwiftUI

// MARK: - Farbrad für die Spurfarbe (v1.18.25)
//
// Stephan: „da wollte ich auch mehr farben + Farbrad haben." Öffnet das System-Farbfenster
// (NSColorPanel) für eine Spur. Jede abgeschlossene Wahl ist ein Undo-Schritt über
// `ModelCommand.setTrackColor` (nicht kontinuierlich: beim Ziehen im Rad keine Flut von
// Schritten). Main.

@MainActor
final class TrackColorPanel: NSObject {
    static let shared = TrackColorPanel()
    private weak var track: TrackData?
    private weak var undoManager: UndoManager?
    private weak var engine: SequencerEngine?
    /// Ist die Spur noch im Projekt? Eine gelöschte Spur lebt für Undo weiter; eine Wahl darauf schriebe einen
    /// unsichtbaren Undo-Schritt (Codex 156).
    private var isLive: () -> Bool = { true }
    private let writer = ModelWriter()

    func open(for td: TrackData, undoManager: UndoManager?, title: String, engine: SequencerEngine? = nil,
              isLive: @escaping () -> Bool = { true }) {
        track = td
        self.undoManager = undoManager
        self.engine = engine
        self.isLive = isLive
        let panel = NSColorPanel.shared
        panel.title = "\(title) — \(td.name)"
        panel.showsAlpha = false
        panel.isContinuous = false
        panel.setTarget(nil); panel.setAction(nil)          // erst setzen, dann Ziel (kein Fehlauslösen)
        panel.color = NSColor(VintageTheme.color(for: td))
        panel.setTarget(self)
        panel.setAction(#selector(colorChanged(_:)))
        panel.mode = .wheel
        #if DEBUG
        if _quiet { return }                                 // Tests: Ziel gebunden, Fenster bleibt zu
        #endif
        panel.makeKeyAndOrderFront(nil)
    }

    @objc private func colorChanged(_ sender: NSColorPanel) { choose(sender.color) }

    #if DEBUG
    /// Tests: Farbfenster nicht zeigen; eine Wahl über `_choose`.
    var _quiet = false
    func _choose(_ c: NSColor) { choose(c) }
    #endif

    private func choose(_ color: NSColor) {
        guard let td = track, isLive(), let hex = Self.hex(color), hex != td.customColor else { return }
        if let engine { engine.setRowColor(of: td, index: td.colorIndex, custom: hex); return }   // ganze Zeile (v1.20.85)
        writer.apply(.setTrackColor(trackID: td.id, oldIndex: td.colorIndex, oldCustom: td.customColor,
                                    newIndex: td.colorIndex, newCustom: hex),
                     to: td, undoManager: undoManager)
    }

    /// "#RRGGBB" in sRGB.
    static func hex(_ c: NSColor) -> String? {
        guard let s = c.usingColorSpace(.sRGB) else { return nil }
        func b(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", b(s.redComponent), b(s.greenComponent), b(s.blueComponent))
    }

    /// Farbiger Kreis fürs Menü — kein Vorlagenbild, damit macOS ihn nicht einfärbt.
    static func swatch(_ color: NSColor, selected: Bool) -> NSImage {
        let size = NSSize(width: 14, height: 14)
        let img = NSImage(size: size, flipped: false) { r in
            color.setFill()
            NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)).fill()
            if selected {
                NSColor.white.setStroke()
                let p = NSBezierPath(ovalIn: r.insetBy(dx: 1.5, dy: 1.5)); p.lineWidth = 2; p.stroke()
            }
            return true
        }
        img.isTemplate = false
        return img
    }
}

// MARK: - Farbfeld-Fenster (v1.20.28)
//
// Stephan (iMac, macOS 12): „Die Farben sollten beim Dropdownmenü zu sehen sein und nicht nur
// Color 1,2,3,4." Ältere macOS zeigen in SwiftUI-Menüs keine Symbole, also nur die Namen. Ein
// kleines Fenster an der Maus zeigt die 16 Farben als Felder (aktuelle umrandet) und das Farbrad;
// ein Klick setzt die Farbe (Undo-Schritt) und schließt es. Klick daneben oder Esc schließt.

@MainActor
final class TrackColorPalette: NSObject, NSWindowDelegate {
    static let shared = TrackColorPalette()
    private var panel: NSPanel?
    private let writer = ModelWriter()

    func open(for td: TrackData, undoManager: UndoManager?, s: Str, engine: SequencerEngine? = nil,
              isLive: @escaping () -> Bool = { true }) {
        close()
        let view = TrackColorPaletteView(
            current: td.customColor == nil ? td.colorIndex : nil,
            names: (1...VintageTheme.trackColors.count).map { s.colorName($0) },
            wheelTitle: s.trackColorWheel,
            pick: { [weak self, weak td] idx in
                guard let self, let td, idx >= 0, isLive() else { self?.close(); return }
                if let engine, idx != td.colorIndex || td.customColor != nil {
                    engine.setRowColor(of: td, index: idx, custom: nil)                // ganze Zeile (v1.20.85)
                } else if idx != td.colorIndex || td.customColor != nil {
                    self.writer.apply(.setTrackColor(trackID: td.id, oldIndex: td.colorIndex, oldCustom: td.customColor,
                                                     newIndex: idx, newCustom: nil),
                                      to: td, undoManager: undoManager)
                }
                self.close()
            },
            wheel: { [weak self, weak td] in
                self?.close()
                guard let td else { return }
                TrackColorPanel.shared.open(for: td, undoManager: undoManager, title: s.trackColorWheel, engine: engine,
                                            isLive: isLive)
            })
        #if DEBUG
        _pick = view.pick
        _wheel = view.wheel
        #endif
        show(view, title: "\(s.trackColorMenu) — \(td.name)")
    }

    private func show(_ view: TrackColorPaletteView, title: String) {
        let host = NSHostingView(rootView: view)
        host.frame.size = host.fittingSize
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                        styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel], backing: .buffered, defer: false)
        p.title = title
        p.contentView = host
        p.isFloatingPanel = true
        p.hidesOnDeactivate = true
        p.isReleasedWhenClosed = false
        p.delegate = self
        let m = NSEvent.mouseLocation
        p.setFrameTopLeftPoint(NSPoint(x: m.x - 20, y: m.y + 10))
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(m) }) {
            var f = p.frame
            f.origin.x = min(max(f.minX, screen.visibleFrame.minX), screen.visibleFrame.maxX - f.width)
            f.origin.y = min(max(f.minY, screen.visibleFrame.minY), screen.visibleFrame.maxY - f.height)
            p.setFrame(f, display: false)
        }
        panel = p
        p.makeKeyAndOrderFront(nil)
    }

    /// Allgemeine Form (15.12.2026, Audiospuren): nur die 16 Farbfelder, `pick` bekommt den Index.
    func open(title: String, current: Int?, s: Str, pick: @escaping (Int) -> Void) {
        close()
        let view = TrackColorPaletteView(
            current: current,
            names: (1...VintageTheme.trackColors.count).map { s.colorName($0) },
            wheelTitle: nil,
            pick: { [weak self] idx in
                if idx >= 0 { pick(idx) }
                self?.close()
            },
            wheel: {})
        show(view, title: "\(s.trackColorMenu) — \(title)")
    }

    func close() { panel?.orderOut(nil); panel = nil }

    func windowDidResignKey(_ notification: Notification) { close() }

    #if DEBUG
    var _isOpen: Bool { panel != nil }
    /// Klick auf ein Farbfeld (Tests).
    private(set) var _pick: ((Int) -> Void)?
    /// Klick auf „Farbrad“ (Tests).
    private(set) var _wheel: (() -> Void)?
    #endif
}

struct TrackColorPaletteView: View {
    let current: Int?
    let names: [String]
    let wheelTitle: String?
    let pick: (Int) -> Void
    let wheel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 8), count: 8), spacing: 8) {
                ForEach(Array(VintageTheme.trackColors.enumerated()), id: \.offset) { idx, c in
                    Button { pick(idx) } label: {
                        Circle().fill(c)
                            .frame(width: 26, height: 26)
                            .overlay(Circle().stroke(Color.white, lineWidth: current == idx ? 2.5 : 0))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(names[idx])
                }
            }
            if let wheelTitle { Button(wheelTitle, action: wheel) }
        }
        .padding(12)
        .background(VintageTheme.panelDark)
        .preferredColorScheme(.dark)
        .onExitCommand { pick(-1) }
    }
}
