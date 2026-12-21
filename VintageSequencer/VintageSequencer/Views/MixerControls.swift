import SwiftUI
import AppKit
import Combine

// Bedienelemente des Kanalzugs (v1.13.5). Kennlinien, Gesten und Zustände sind aus
// Planariums Kanalzug übernommen (`Sick/Sources/SickPLSMonitor/HelmutChannelSurface.swift`,
// `SickPLSMonitorKit/FaderLaw.swift` u. a.), damit sich beide Programme gleich bedienen:
// gleiche Faderskala bis +6 dB, Ziehen relativ zum Greifpunkt, ⌥ = fein, Doppelklick =
// Grundstellung, Scrollrad, Esc bricht ab; Plätze mit Ein/Aus · Editor · Auswahl.

// MARK: - Kennlinien

/// Faderstellung 0 … 1 ↔ dB. Stützpunkte wie aufgedruckt; 0 dB bei 0,75, oben +6 dB.
enum FaderLaw {
    struct ScaleMark: Equatable {
        let position: Double
        let dB: Double
        var label: String { dB <= -60 ? "−∞" : String(format: dB > 0 ? "+%.0f" : "%.0f", dB) }
    }
    static let unityPosition = 0.75
    static let maximumDecibels = 6.0
    static let scaleMarks: [ScaleMark] = [
        .init(position: 0, dB: -60), .init(position: 0.08, dB: -40), .init(position: 0.16, dB: -30),
        .init(position: 0.28, dB: -20), .init(position: 0.36, dB: -15), .init(position: 0.46, dB: -10),
        .init(position: 0.56, dB: -6), .init(position: 0.65, dB: -3), .init(position: unityPosition, dB: 0),
        .init(position: 0.875, dB: 3), .init(position: 1, dB: maximumDecibels),
    ]

    static func decibels(forPosition position: Double) -> Double {
        guard position.isFinite else { return -60 }
        let p = min(max(position, 0), 1)
        for (lower, upper) in zip(scaleMarks, scaleMarks.dropFirst()) where p <= upper.position {
            let fraction = (p - lower.position) / (upper.position - lower.position)
            return lower.dB + fraction * (upper.dB - lower.dB)
        }
        return maximumDecibels
    }
    static func position(forDecibels decibels: Double) -> Double {
        guard decibels.isFinite, decibels > -60 else { return 0 }
        if decibels >= maximumDecibels { return 1 }
        for (lower, upper) in zip(scaleMarks, scaleMarks.dropFirst()) where decibels <= upper.dB {
            let fraction = (decibels - lower.dB) / (upper.dB - lower.dB)
            return lower.position + fraction * (upper.position - lower.position)
        }
        return 0
    }
    static func gain(forPosition position: Double) -> Double {
        let dB = decibels(forPosition: position)
        return dB <= -60 ? 0 : pow(10, dB / 20)
    }
    static func position(forGain gain: Double) -> Double {
        guard gain > 0, gain.isFinite else { return 0 }
        return position(forDecibels: 20 * log10(gain))
    }
    static func decibelLabel(forPosition position: Double) -> String {
        let dB = decibels(forPosition: position)
        guard dB > -60 else { return "−∞" }
        let rounded = (dB * 10).rounded() / 10
        // Typ ausdrücklich: als `CVarArg` würde das Literal 0 sonst als Int übergeben.
        let value: Double = rounded == 0 ? 0 : rounded
        return String(format: rounded > 0 ? "+%.1f" : "%.1f", value)
            .replacingOccurrences(of: "-", with: "−")
    }
}

/// Ziehen ist relativ zum Greifpunkt (der Fader springt beim Anfassen nicht); Tastatur und
/// Bedienhilfen verstellen in festen Schritten.
enum FaderMath {
    static let step = 0.05
    static func dragged(startValue: Double, translationY: Double, travel: Double) -> Double {
        guard travel > 0, travel.isFinite, translationY.isFinite else { return clamp(startValue) }
        return clamp(startValue - translationY / travel)
    }
    static func stepped(_ value: Double, up: Bool) -> Double { clamp(value + (up ? step : -step)) }
    private static func clamp(_ value: Double) -> Double { max(0, min(1, value)) }
}

/// Pegelanzeige in dBFS über 60 dB; Farbe hängt an der Höhe im Balken, nicht am Pegel.
enum MeterLaw {
    static let decayDecibelsPerSecond = 20.0
    static let clipHoldSeconds = 2.0
    static func position(forDecibels decibels: Double) -> Double {
        guard decibels.isFinite else { return 0 }
        return min(1, max(0, (decibels + 60) / 60))
    }
    static func position(forGain gain: Double) -> Double {
        guard gain.isFinite, gain > 0 else { return 0 }
        return position(forDecibels: 20 * log10(gain))
    }
    /// Grün bis −12 dBFS, orange ab −6, rot ab −3 — dazwischen stufenlos.
    static let colorStops: [(decibels: Double, color: Color)] = [
        (-60, MixerChrome.meter), (-12, MixerChrome.meter), (-6, .orange), (-3, .orange), (0, .red),
    ]
}

enum PanDisplay {
    /// Zugweg in Punkten für den ganzen Bereich von links nach rechts.
    static let dragTravel = 120.0
    /// „C" in der Mitte, sonst „L37" bzw. „R37" in Prozent.
    static func label(_ pan: Double) -> String {
        let percent = Int((min(max(pan, -1), 1) * 100).rounded())
        if percent == 0 { return "C" }
        return percent < 0 ? "L\(-percent)" : "R\(percent)"
    }
    /// Nach oben ziehen dreht nach rechts.
    static func dragged(startPan: Double, translationY: Double) -> Double {
        let start = min(max(startPan, -1), 1)
        guard translationY.isFinite else { return start }
        return min(max(start - translationY * 2 / dragTravel, -1), 1)
    }
    /// Zeigerwinkel: −135° ganz links, 0° Mitte, +135° ganz rechts.
    static func indicatorAngle(_ pan: Double) -> Double { min(max(pan, -1), 1) * 135 }
}

enum MixerChrome {
    static let controlRaised = Color(red: 0.22, green: 0.225, blue: 0.24)
    static let meter  = Color(red: 0.41, green: 0.82, blue: 0.48)
    static let purple = Color(red: 0.57, green: 0.31, blue: 0.75)   // Instrument
    static let blue   = Color(red: 0.25, green: 0.43, blue: 0.72)   // Insert
    static let teal   = Color(red: 0.20, green: 0.62, blue: 0.62)   // Aux-Eingang (v1.19.0)
    static let orange = Color(red: 0.88, green: 0.48, blue: 0.14)   // Aux-Eingang ab v1.20.158
    static let red    = Color(red: 0.74, green: 0.20, blue: 0.18)   // Bus-Eingang und Sends (v1.20.158)
    static let yellow = Color(red: 0.95, green: 0.78, blue: 0.22)   // Pre-Fader-Send (v1.20.159)
    /// Eingefroren (v1.20.150): Instrument und Effekte des Kanals in Eisblau, weiße Schrift lesbar.
    static let ice    = Color(red: 0.33, green: 0.66, blue: 0.90)
    static let labelSize: CGFloat = 10
}

// MARK: - ControlDragSession

/// Zugsitzung eines Reglers: zeichnet aus eigenem Zustand (der Griff hängt nie hinter der
/// Maus), schreibt gebündelt höchstens alle 40 ms ins Modell, ⌥ verfeinert auf ein Zehntel,
/// Esc stellt den Anfangswert wieder her.
@MainActor final class ControlDragSession: ObservableObject {
    @Published private(set) var displayed: Double?
    private(set) var initial: Double?
    private var cancelledUntilRelease = false
    private var lastTranslation = 0.0
    private var translation = 0.0
    private var pending: Task<Void, Never>?
    private var escapeMonitor: Any?
    private var write: ((Double) -> Void)?
    /// Abbruch (Esc, Doppelklick, Verschwinden): im selben Ereignis gemeldet, z. B. Ende eines Automationsgriffs (R21-08).
    /// true: der Abbruch gehörte einem Automationsgriff, der Anfangswert wird nicht zurückgeschrieben (R22-03).
    var onCancel: (() -> Bool)?
    private var lastWritten: Double?
    var isActive: Bool { initial != nil }

    func begin(_ value: Double, write: @escaping (Double) -> Void) {
        guard !isActive, !cancelledUntilRelease else { return }
        initial = value; displayed = value; lastWritten = value
        lastTranslation = 0; translation = 0
        self.write = write
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53, self?.isActive == true else { return event }
            self?.cancel(); return nil
        }
    }
    func translated(_ total: Double, fine: Bool) -> Double {
        translation += (total - lastTranslation) * (fine ? 0.1 : 1)
        lastTranslation = total
        return translation
    }
    func change(_ value: Double) {
        guard isActive else { return }
        displayed = value
        guard pending == nil else { return }
        pending = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 40_000_000)
            guard !Task.isCancelled, let self else { return }
            self.pending = nil; self.flush()
        }
    }
    private func flush() {
        guard let displayed, displayed != lastWritten else { return }
        write?(displayed); lastWritten = displayed
    }
    func finish() {
        cancelledUntilRelease = false
        guard isActive else { return }
        pending?.cancel(); pending = nil; flush(); clear()
    }
    func cancel() {
        let automated = onCancel?() ?? false
        guard let initial else { return }
        pending?.cancel(); pending = nil
        if lastWritten != initial, !automated { write?(initial) }
        clear(); cancelledUntilRelease = true
    }
    private func clear() {
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil; write = nil
        initial = nil; displayed = nil; lastWritten = nil
    }
}

/// Scrollrad über einem Regler verstellt ihn (⌥ = fein). Der Monitor lebt nur, solange
/// der Zeiger über dem Regler steht.
struct ControlScrollAction: ViewModifier {
    let action: (Double, Bool) -> Void
    @MainActor final class Handler { var action: ((Double, Bool) -> Void)? }
    @State private var handler = Handler()
    @State private var monitor: Any?
    func body(content: Content) -> some View {
        let _ = { handler.action = action }()
        return content.onHover { [handler] inside in
            remove()
            if inside {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak handler] event in
                    guard event.scrollingDeltaY != 0 else { return event }
                    handler?.action?(event.scrollingDeltaY, event.modifierFlags.contains(.option)); return nil
                }
            }
        }.onDisappear { remove() }
    }
    private func remove() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
}

// MARK: - Platz (Instrument / Insert)

struct MixerSlotChoice: Identifiable {
    let id: String
    let title: String
    let selected: Bool
    var effectCategory: EffectCategory? = nil
    var manufacturer = ""
    /// Plug-in-Kennung für die eigene Kategorie (v1.20.475); nur bei Effekten.
    var componentKey: String? = nil
    let action: () -> Void

    // Erst beim Öffnen gruppieren. Platzbefehle und Instrumente bleiben auf der ersten Ebene.
    static func menu(_ choices: [Self], _ s: Str) -> NSMenu {
        func item(_ c: Self) -> NSMenuItem {
            ClosureMenuItem(title: c.title, checked: c.selected, handler: c.action)
        }
        func branch(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
            let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            entry.submenu = .of(items)
            entry.state = items.contains { $0.state == .on } ? .on : .off
            return entry
        }
        let groups = Dictionary(grouping: choices, by: \.effectCategory)
        var items = (groups[nil] ?? []).map(item)
        for category in EffectCategory.allCases {
            guard let effects = groups[category] else { continue }
            let makers = Dictionary(grouping: effects, by: \.manufacturer)
            items.append(branch(s.effectCategory(category), makers.keys.sorted().map { maker in
                branch(maker, (makers[maker] ?? []).map(item))
            }))
        }
        // Eigene Zuordnung (v1.20.475): Hersteller ▸ Plug-in ▸ Kategorie, wie die Plug-in-Verwaltung in Logic.
        let assignable = choices.filter { $0.componentKey != nil && $0.effectCategory != nil }
        if !assignable.isEmpty {
            let makers = Dictionary(grouping: assignable, by: \.manufacturer)
            items.append(.separator())
            items.append(branch(s.effectCategoryAssign, makers.keys.sorted().map { maker in
                branch(maker, (makers[maker] ?? []).map { c in
                    let key = c.componentKey!
                    let own = EffectCategory.override(for: key)
                    var entries: [NSMenuItem] = EffectCategory.allCases.map { cat in
                        ClosureMenuItem(title: s.effectCategory(cat), checked: c.effectCategory == cat) {
                            EffectCategory.setOverride(cat, for: key)
                        }
                    }
                    entries.append(.separator())
                    entries.append(ClosureMenuItem(title: s.effectCategoryAutomatic, checked: own == nil) {
                        EffectCategory.setOverride(nil, for: key)
                    })
                    let entry = NSMenuItem(title: c.title, action: nil, keyEquivalent: "")
                    entry.submenu = .of(entries)
                    return entry
                })
            }))
        }
        return .of(items.isEmpty ? [.note(s.mixerNoAudioUnits)] : items)
    }
}

/// Ein Platz im Kanalzug. In Ruhe steht der Name; unter dem Mauszeiger teilt er sich in
/// drei Felder: Ein/Aus (links) · Editor öffnen (Mitte) · Auswahl (rechts).
struct MixerSlotRow: View {
    static let height: CGFloat = 24
    private enum Part { case power, editor, choice }

    let title: String
    let tint: Color
    let isOn: Bool
    let canToggle: Bool
    let canOpen: Bool
    let toggle: () -> Void
    let open: () -> Void
    let choices: [MixerSlotChoice]
    let s: Str
    /// Höhe (Kanalzug 24; Loop-Kopf flacher, passend zu den kleinen Tasten, v1.20.39).
    var height: CGFloat = MixerSlotRow.height
    /// Ziehbarer Platz (Effekte, v1.20.107): Nutzlast beim Ziehen; nil = nicht ziehbar.
    var dragPayload: (() -> String?)? = nil
    /// Ablageziel (v1.20.159): Nutzlast und ⌥ (Kopieren); nil = kein Ziel.
    var drop: ((String, Bool) -> Void)? = nil

    @State private var hoveredPart: Part?
    @State private var isHovered = false
    @State private var dropTargeted = false

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                Button(action: toggle) { part("power", .power, width: 20) }
                    .buttonStyle(.fullArea)
                    .disabled(!canToggle)
                    .accessibilityLabel(s.mixerSlotPower(title))
                Button(action: open) { part("slider.horizontal.3", .editor, width: nil) }
                    .buttonStyle(.fullArea)
                    .disabled(!canOpen)
                    .accessibilityLabel(s.mixerOpenEditorHelp(title))
                MenuKey(menu: {
                    MixerSlotChoice.menu(choices, s)
                }) {
                    part("chevron.up.chevron.down", .choice, width: 20)
                }
                .frame(width: 20, height: height)
                .accessibilityLabel(s.mixerChooseHelp)
            }
            if !isHovered {
                Text(title)
                    .font(.system(size: MixerChrome.labelSize, weight: .semibold))
                    .lineLimit(1).truncationMode(.tail)
                    .padding(.horizontal, 2)
                    .frame(maxWidth: .infinity)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background(PlasticKeyBackground(tint: isOn ? tint : nil, tintStrength: 0.85, cornerRadius: 3, pressed: !isOn))
        .foregroundColor(.white)
        .overlay {
            if isHovered {
                HStack(spacing: 0) {
                    Color.clear.frame(width: 20)
                    Color.white.opacity(0.34).frame(width: 0.5)
                    Spacer(minLength: 0)
                    Color.white.opacity(0.34).frame(width: 0.5)
                    Color.clear.frame(width: 20)
                }
                .allowsHitTesting(false)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.white.opacity(dropTargeted ? 0.8 : 0), lineWidth: 1.5)
                    .allowsHitTesting(false))
        // Eine AppKit-Verfolgung für den ganzen Platz (v1.20.74): verschachtelte `onHover`/`.help`
        // bauten ihre Verfolgungsbereiche beim Umschalten neu auf und ließen den Platz flackern.
        .overlay(HoverTracker(edge: 20, tips: [
            isOn ? s.mixerSlotOffHelp : s.mixerSlotOnHelp, s.mixerOpenEditorHelp(title), s.mixerChooseHelp,
        ], dragPayload: dragPayload, dragTitle: title, click: dragPayload == nil ? nil : { zone in
            if zone == 0, canToggle { toggle() } else if zone == 1, canOpen { open() }
        }, drop: drop, dropTargeted: drop == nil ? nil : { on in if dropTargeted != on { dropTargeted = on } }) { zone in
            let part: Part? = zone.map { [.power, .editor, .choice][$0] }
            if part != hoveredPart { hoveredPart = part }
            if (part != nil) != isHovered { isHovered = part != nil }
        })
        .accessibilityElement(children: .contain)
        .accessibilityValue(isOn ? "on" : "off")
    }

    private func part(_ symbol: String, _ part: Part, width: CGFloat?) -> some View {
        Group {
            if isHovered { Image(systemName: symbol).font(.system(size: 9)) } else { Color.clear }
        }
        .frame(width: width, height: height)
        .frame(maxWidth: width == nil ? .infinity : nil)
        .background(hoveredPart == part ? Color.white.opacity(0.16) : .clear)
        .contentShape(Rectangle())
    }
}

/// Mausverfolgung über AppKit für eine Reihe aus linkem Feld, Mitte und rechtem Feld
/// (je `edge` breit). Meldet die Zone nur bei Wechsel (0, 1, 2; nil = draußen) und zeigt
/// den Hilfetext der Zone. Klicks gehen durch (`hitTest` = nil).
struct HoverTracker: NSViewRepresentable {
    let edge: CGFloat
    let tips: [String]
    /// Ziehquelle (v1.20.107, Stephan: Effekt tauschen geht auf dem iMac nicht): unter macOS 12
    /// begann `.onDrag` über den Tasten des Platzes nie. Mit Nutzlast übernimmt die Ansicht
    /// Klick (linkes Feld, Mitte → `click`) und Ziehen selbst; das rechte Feld bleibt dem Menü.
    var dragPayload: (() -> String?)? = nil
    var dragTitle: String = ""
    var click: ((Int) -> Void)? = nil
    /// Ablageziel in AppKit (v1.20.159, Stephan: Plug-ins ziehen geht auf dem iMac nicht, auch nicht
    /// im selben Kanal). Unter macOS 12 kam das Ablegen beim SwiftUI-`onDrop` unter dieser Ansicht nie
    /// an: Quelle und Ziel sind jetzt beide AppKit. Nutzlast nur mit Präfix `fofx|`.
    var drop: ((String, Bool) -> Void)? = nil
    var dropTargeted: ((Bool) -> Void)? = nil
    let changed: (Int?) -> Void

    final class View: NSView, NSDraggingSource {
        /// Läuft ein Ziehen aus einem Platz: dann nehmen alle Plätze Treffer an (auch leere, deren
        /// `hitTest` sonst durchlässt), damit AppKit sie als Ablageziel findet.
        static var effectDragActive = false
        var edge: CGFloat = 20
        var tips: [String] = []
        var changed: ((Int?) -> Void)?
        var dragPayload: (() -> String?)?
        var dragTitle = ""
        var click: ((Int) -> Void)?
        var drop: ((String, Bool) -> Void)? {
            didSet {
                guard (drop == nil) != (oldValue == nil) else { return }
                if drop != nil { registerForDraggedTypes([.string]) } else { unregisterDraggedTypes() }
            }
        }
        var dropTargeted: ((Bool) -> Void)?
        private var zone: Int?
        private var area: NSTrackingArea?
        private var downAt: NSPoint?
        private var dragging = false

        private func zone(at x: CGFloat) -> Int { x < edge ? 0 : (x > bounds.width - edge ? 2 : 1) }

        override func hitTest(_ point: NSPoint) -> NSView? {
            if Self.effectDragActive, drop != nil, let sv = superview {
                return bounds.contains(convert(point, from: sv)) ? self : nil
            }
            guard dragPayload != nil, click != nil, let sv = superview else { return nil }
            let p = convert(point, from: sv)
            guard bounds.contains(p), zone(at: p.x) != 2 else { return nil }
            return self
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            downAt = convert(event.locationInWindow, from: nil); dragging = false
        }
        override func mouseDragged(with event: NSEvent) {
            guard let d = downAt, !dragging else { return }
            let p = convert(event.locationInWindow, from: nil)
            guard hypot(p.x - d.x, p.y - d.y) > 3, let payload = dragPayload?() else { return }
            dragging = true
            let item = NSDraggingItem(pasteboardWriter: payload as NSString)
            item.setDraggingFrame(bounds, contents: dragImage())
            Self.effectDragActive = true
            beginDraggingSession(with: [item], event: event, source: self)
        }
        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            Self.effectDragActive = false
        }

        // MARK: Ablegen (v1.20.159)

        private func payload(_ info: NSDraggingInfo) -> String? {
            guard let s = info.draggingPasteboard.string(forType: .string), s.hasPrefix("fofx|") else { return nil }
            return s
        }
        private func operation(_ info: NSDraggingInfo) -> NSDragOperation {
            guard drop != nil, payload(info) != nil else { return [] }
            let mask = info.draggingSourceOperationMask
            // ⌥ = Kopieren (AppKit schränkt die Maske dann auf Kopieren ein).
            if NSEvent.modifierFlags.contains(.option), mask.contains(.copy) { return .copy }
            return mask.contains(.move) ? .move : (mask.contains(.copy) ? .copy : [])
        }
        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            let op = operation(sender); dropTargeted?(op != []); return op
        }
        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { operation(sender) }
        override func draggingExited(_ sender: NSDraggingInfo?) { dropTargeted?(false) }
        override func draggingEnded(_ sender: NSDraggingInfo) { dropTargeted?(false) }
        override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { operation(sender) != [] }
        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            dropTargeted?(false)
            guard let drop, let s = payload(sender) else { return false }
            let op = operation(sender)
            guard op != [] else { return false }
            let copy = op == .copy
            DispatchQueue.main.async { drop(s, copy) }      // nach dem Ende der Ziehsitzung umbauen
            return true
        }
        override func mouseUp(with event: NSEvent) {
            defer { downAt = nil; dragging = false }
            guard !dragging, let d = downAt, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
            click?(zone(at: d.x))
        }
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .withinApplication ? [.move, .copy] : []
        }
        private func dragImage() -> NSImage {
            let size = bounds.size, title = dragTitle
            return NSImage(size: size, flipped: false) { r in
                NSColor.systemBlue.withAlphaComponent(0.75).setFill()
                NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3).fill()
                let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10, weight: .semibold),
                                                        .foregroundColor: NSColor.white]
                let t = title as NSString, ts = t.size(withAttributes: a)
                t.draw(at: NSPoint(x: max(2, (r.width - ts.width) / 2), y: (r.height - ts.height) / 2), withAttributes: a)
                return true
            }
        }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let area { removeTrackingArea(area) }
            let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect],
                                   owner: self, userInfo: nil)
            addTrackingArea(a); area = a
        }
        override func mouseEntered(with event: NSEvent) { track(event) }
        override func mouseMoved(with event: NSEvent) { track(event) }
        override func mouseExited(with event: NSEvent) { set(nil) }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { set(nil) } }

        private func track(_ event: NSEvent) {
            let x = convert(event.locationInWindow, from: nil).x
            guard bounds.width > 0 else { return }
            set(zone(at: x))
        }
        func set(_ z: Int?) {
            if let z, z < tips.count { toolTip = tips[z] } else if z == nil { toolTip = nil }
            guard z != zone else { return }
            zone = z
            changed?(z)
        }
    }

    func makeNSView(context: Context) -> View { let v = View(); updateNSView(v, context: context); return v }
    func updateNSView(_ v: View, context: Context) {
        v.edge = edge; v.tips = tips; v.changed = changed
        v.dragPayload = dragPayload; v.dragTitle = dragTitle; v.click = click
        v.drop = drop; v.dropTargeted = dropTargeted
    }
}

// MARK: - Panorama

/// Pan-Regler: senkrecht ziehen (⌥ = fein), Doppelklick stellt auf Mitte, Scrollrad.
struct MixerPanKnob: View {
    let pan: Double
    let setPan: (Double) -> Void
    var diameter: CGFloat = 32
    let s: Str
    /// Angefasst/losgelassen (v1.20.243, Automation des Panoramas); je Griff genau ein Anfang und ein Ende (R20-08).
    var onTouch: ((Bool) -> Bool)? = nil
    /// Angezeigter Wert während der Automation (nil: `pan`); Ziehen beginnt hier, relative Eingaben am eigenen Wert.
    var automated: Double? = nil
    @StateObject private var drag = ControlDragSession()
    @State private var touchActive = false

    /// Der Griff gehört der Automation (die Engine hat ihn angenommen): Esc schreibt dann keinen Anfangswert zurück.
    @State private var touchAccepted = false
    private func endTouch() { if touchActive { touchActive = false; _ = onTouch?(false) } }

    var body: some View {
        let shown = drag.displayed ?? automated ?? pan
        ZStack {
            Circle().fill(Color.black.opacity(0.34))
            Circle().stroke(Color.black.opacity(0.8), style: StrokeStyle(lineWidth: 3, dash: [1, 2]))
            Circle().trim(from: 0.12, to: 0.88).stroke(Mat.inkOnLightSecondary, lineWidth: 1)
                .rotationEffect(.degrees(90)).padding(-2)
            Circle()
                .fill(LinearGradient(colors: [Color(white: 0.36), Color(white: 0.06)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .padding(diameter * 0.12)
                .shadow(color: .black.opacity(0.75), radius: 2, y: 1)
            Capsule()
                .fill(Color.white.opacity(0.70))
                .frame(width: 1.5, height: diameter * 0.18)
                .offset(y: -diameter * 0.26)
                .rotationEffect(.degrees(PanDisplay.indicatorAngle(shown)))
            Text(PanDisplay.label(shown))
                .font(.system(size: max(9, diameter * 0.23), weight: .medium).monospacedDigit())
                .foregroundColor(.white)
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { event in
                    drag.onCancel = { let was = touchActive && touchAccepted; endTouch(); return was }
                    drag.begin(automated ?? pan, write: setPan)
                    if drag.isActive, !touchActive { touchActive = true; touchAccepted = onTouch?(true) ?? false }
                    if !drag.isActive { endTouch(); return }
                    let t = drag.translated(Double(event.translation.height), fine: NSEvent.modifierFlags.contains(.option))
                    drag.change(PanDisplay.dragged(startPan: drag.initial ?? pan, translationY: t))
                }
                .onEnded { _ in drag.finish(); endTouch() }
        )
        .onDisappear { drag.cancel(); drag.finish(); endTouch() }
        .simultaneousGesture(TapGesture(count: 2).onEnded { endTouch(); drag.cancel(); drag.finish(); setPan(0) })
        .modifier(ControlScrollAction { delta, fine in
            setPan(min(1, max(-1, pan + (delta > 0 ? 0.05 : -0.05) * (fine ? 0.1 : 1))))
        })
        .help(s.mixerPanHelp)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(s.automationPan)
        .accessibilityValue(PanDisplay.label(shown))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: setPan(min(pan + 0.05, 1))
            case .decrement: setPan(max(pan - 0.05, -1))
            @unknown default: break
            }
        }
    }
}

// MARK: - Sendpegel (v1.20.158)

/// Kleiner Regler für den Pegel eines Sends: senkrecht ziehen (⌥ = fein), Doppelklick 0 dB,
/// Scrollrad. Skala wie der Fader, höchstens 0 dB.
struct MixerSendKnob: View {
    let level: Double
    let enabled: Bool
    /// Pre-Fader (v1.20.159): Ring in Gelb statt Rot.
    var pre: Bool = false
    var diameter: CGFloat = 20
    let set: (Double) -> Void
    let help: String
    /// Automation (v1.20.247): Griffe melden (je Griff genau ein Anfang und ein Ende), angezeigter Pegel der Stufe.
    var onTouch: ((Bool) -> Bool)? = nil
    var automated: Double? = nil
    /// Name für VoiceOver, z. B. „Send Bus 1“ (R23-07).
    var name: String = "Send"
    @StateObject private var drag = ControlDragSession()
    @State private var touchActive = false
    @State private var touchAccepted = false
    private func endTouch() { if touchActive { touchActive = false; _ = onTouch?(false) } }
    /// Tasten/VoiceOver verstellen den Handwert in kleinen Schritten (wie das Scrollrad).
    private func nudge(_ up: Bool, fine: Bool = false) {
        guard enabled else { return }
        set(Self.gain(min(Self.top, max(0, Self.position(level) + (up ? 0.03 : -0.03) * (fine ? 0.1 : 1)))))
    }

    private static let top = FaderLaw.position(forGain: Double(InstrumentRack.maxSendLevel))
    private static func position(_ gain: Double) -> Double { min(top, FaderLaw.position(forGain: gain)) }
    private static func gain(_ position: Double) -> Double {
        position <= 0 ? 0 : min(Double(InstrumentRack.maxSendLevel), FaderLaw.gain(forPosition: position))
    }

    var body: some View {
        let shown = drag.displayed ?? Self.position(automated ?? level)
        let angle = -135 + 270 * (Self.top > 0 ? shown / Self.top : 0)
        ZStack {
            Circle().fill(LinearGradient(colors: [Color(white: 0.36), Color(white: 0.06)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: .black.opacity(0.6), radius: 1, y: 1)
            Circle().trim(from: 0, to: 0.75 * (Self.top > 0 ? shown / Self.top : 0))
                .stroke(enabled ? (pre ? MixerChrome.yellow : MixerChrome.red).opacity(0.95) : Color.clear, lineWidth: 2)
                .rotationEffect(.degrees(135)).padding(1)
            Capsule().fill(Color.white.opacity(enabled ? 0.8 : 0.3))
                .frame(width: 1.5, height: diameter * 0.3)
                .offset(y: -diameter * 0.2)
                .rotationEffect(.degrees(angle))
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
        .opacity(enabled ? 1 : 0.45)
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { event in
                    guard enabled else { return }
                    drag.onCancel = { let was = touchActive && touchAccepted; endTouch(); return was }
                    drag.begin(Self.position(automated ?? level)) { set(Self.gain($0)) }
                    if drag.isActive, !touchActive { touchActive = true; touchAccepted = onTouch?(true) ?? false }
                    if !drag.isActive { endTouch(); return }
                    let t = drag.translated(Double(event.translation.height), fine: NSEvent.modifierFlags.contains(.option))
                    drag.change(min(Self.top, max(0, (drag.initial ?? 0) - t / 140)))
                }
                .onEnded { _ in drag.finish(); endTouch() }
        )
        .onDisappear { drag.cancel(); drag.finish(); endTouch() }
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            guard enabled else { return }
            endTouch(); drag.cancel(); drag.finish(); set(Double(InstrumentRack.maxSendLevel))
        })
        .modifier(ControlScrollAction { delta, fine in nudge(delta > 0, fine: fine) })
        .help(help + " · " + FaderLaw.decibelLabel(forPosition: shown) + " dB" + (pre ? " · Pre" : " · Post"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name + (pre ? " · Pre" : " · Post"))
        // VoiceOver verstellt den eigenen Pegel (R24-06): der wird vorgelesen; läuft eine Kurve, ihr Wert dazu.
        .accessibilityValue(FaderLaw.decibelLabel(forPosition: Self.position(level)) + " dB"
            + (automated.map { " · Automation " + FaderLaw.decibelLabel(forPosition: Self.position($0)) + " dB" } ?? ""))
        .accessibilityAdjustableAction { dir in
            switch dir { case .increment: nudge(true); case .decrement: nudge(false); @unknown default: break }
        }
    }
}

// MARK: - Fader

/// Aufgedruckte Faderskala; jede Marke sitzt auf der Griffmitte der Stellung, die ihren
/// dB-Wert setzt.
struct MixerFaderScale: View {
    var body: some View {
        GeometryReader { geometry in
            let travel = max(1, geometry.size.height - MixerFader.capHeight)
            ForEach(FaderLaw.scaleMarks, id: \.dB) { mark in
                HStack(spacing: 1) {
                    Text(mark.label)
                        .font(.system(size: 7).monospacedDigit())
                        .foregroundColor(Mat.inkOnLight)
                        .lineLimit(1)
                        .fixedSize()
                    Rectangle().fill(Mat.inkOnLightSecondary).frame(width: 3, height: 1)
                }
                .frame(width: geometry.size.width, alignment: .trailing)
                .position(x: geometry.size.width / 2,
                          y: MixerFader.capHeight / 2 + travel * CGFloat(1 - mark.position))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Senkrechter Fader, Stellung 0 … 1 nach `FaderLaw`. Ziehen relativ zum Greifpunkt
/// (⌥ = fein, Esc bricht ab), Doppelklick = 0 dB, Scrollrad, Pfeiltasten.
struct MixerFader: View {
    static let capHeight: CGFloat = 35
    @Binding var value: Double
    let label: String
    let help: String
    /// Angefasst/losgelassen (v1.20.241, Automation Touch/Latch). Genau ein Anfang und ein Ende je Griff, auch bei
    /// Esc und Verschwinden (R20-08).
    var onTouch: ((Bool) -> Bool)? = nil
    /// Angezeigter Wert während der Automation (nil: `value`). Ziehen beginnt hier; Scrollrad, Tasten und VoiceOver
    /// verstellen den eigenen Wert `value` (R20-08).
    var shown: Double? = nil
    @StateObject private var drag = ControlDragSession()
    @State private var touchActive = false

    /// Der Griff gehört der Automation (die Engine hat ihn angenommen): Esc schreibt dann keinen Anfangswert zurück.
    @State private var touchAccepted = false
    private func endTouch() { if touchActive { touchActive = false; _ = onTouch?(false) } }

    var body: some View {
        GeometryReader { geometry in
            let travel = max(1, geometry.size.height - Self.capHeight)
            let clamped = max(0, min(1, drag.displayed ?? shown ?? value))
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.black.opacity(0.58))
                    .frame(width: 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                MixerFaderCap().offset(y: travel * (1 - clamped))
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { event in
                        drag.onCancel = { let was = touchActive && touchAccepted; endTouch(); return was }
                        drag.begin(shown ?? value, write: { value = $0 })
                        if drag.isActive, !touchActive { touchActive = true; touchAccepted = onTouch?(true) ?? false }
                        if !drag.isActive { endTouch(); return }          // Esc: Griff zu Ende
                        let t = drag.translated(Double(event.translation.height), fine: NSEvent.modifierFlags.contains(.option))
                        drag.change(FaderMath.dragged(startValue: drag.initial ?? value, translationY: t, travel: Double(travel)))
                    }
                    .onEnded { _ in drag.finish(); endTouch() }
            )
        }
        .simultaneousGesture(TapGesture(count: 2).onEnded { endTouch(); drag.cancel(); drag.finish(); value = FaderLaw.unityPosition })
        .modifier(ControlScrollAction { delta, fine in
            value = min(1, max(0, value + (delta > 0 ? 0.01 : -0.01) * (fine ? 0.1 : 1)))
        })
        .onDisappear { drag.cancel(); drag.finish(); endTouch() }     // Griff endet auch beim Schließen (R19-01)
        .focusable()
        .onMoveCommand { direction in
            switch direction {
            case .up:   value = FaderMath.stepped(value, up: true)
            case .down: value = FaderMath.stepped(value, up: false)
            default: break
            }
        }
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(FaderLaw.decibelLabel(forPosition: drag.displayed ?? shown ?? value)) dB")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = FaderMath.stepped(value, up: true)
            case .decrement: value = FaderMath.stepped(value, up: false)
            @unknown default: break
            }
        }
    }
}

/// Fadergriff 17 × 35 pt: hochkant, zwei Riffelzonen, durchgehender dunkler Mittelindex.
private struct MixerFaderCap: View {
    private struct Band { let y: CGFloat; let height: CGFloat; let tone: Double }
    private static let bands: [Band] = {
        var result: [Band] = []
        for i in 0..<10 { result.append(Band(y: CGFloat(i) * 0.5, height: 0.5, tone: 0.82 + Double(i) * 0.008)) }
        let tones = [0.624, 0.655, 0.694, 0.745, 0.796, 0.820, 0.839, 0.859, 0.875, 0.890]
        var y: CGFloat = 5
        for i in 0..<5 {
            result.append(Band(y: y, height: 2, tone: tones[i])); y += 2
            if i < 4 { result.append(Band(y: y, height: 0.5, tone: tones[i] - 0.09)); y += 0.5 }
        }
        result.append(Band(y: 17, height: 1, tone: 0.325))
        y = 18
        for i in 5..<10 {
            result.append(Band(y: y, height: 2, tone: tones[i])); y += 2
            if i < 9 { result.append(Band(y: y, height: 0.5, tone: tones[i] - 0.09)); y += 0.5 }
        }
        for i in 0..<10 { result.append(Band(y: 30 + CGFloat(i) * 0.5, height: 0.5, tone: 0.72 - Double(i) * 0.01)) }
        return result
    }()

    var body: some View {
        Canvas { context, size in
            for band in Self.bands {
                context.fill(Path(CGRect(x: 0, y: band.y, width: size.width, height: band.height)),
                             with: .color(Color(white: band.tone)))
            }
        }
        .frame(width: 17, height: MixerFader.capHeight)
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Color.black.opacity(0.65), lineWidth: 0.5))
        .overlay(alignment: .topLeading) {
            Color.white.opacity(0.55).frame(width: 7, height: 1).padding(.leading, 2).allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.7), radius: 2, y: 3)
        .frame(maxWidth: .infinity)
        .allowsHitTesting(false)
    }
}

// MARK: - Pegelanzeige

/// Stereo-Pegelanzeige nach dem Fader, in dBFS: Übersteuerungsfeld oben (hält 2 s, Klick
/// löscht sofort), dB-Ziffern, zwei Balken. Abfall 20 dB/s, Anzeige in halben dB.
///
/// Balken und Übersteuerungsfeld liegen auf Core-Animation-Ebenen mit einem Takt je Fenster
/// (`MeterLayerView`, v1.20.6); die dB-Ziffern zeichnet SwiftUI einmal als ruhende Ebene.
struct MixerStereoMeter: View {
    let meter: LevelMeter
    let running: Bool
    let s: Str

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                let bar = MeterLayerView.barFrames(in: size)[0]
                let top = MeterLayerView.clipHeight + 2
                for db in stride(from: 0, through: -60, by: -6) {
                    let y = top + 3 + (bar.height - 6) * (1 - MeterLaw.position(forDecibels: Double(db)))
                    ctx.draw(Text(String(-db)).font(.system(size: 6).monospacedDigit())
                                .foregroundColor(Color.white.opacity(0.58)),
                             at: CGPoint(x: MeterLayerView.labelWidth / 2, y: y))
                }
            }
            MeterLayerHost(meter: meter, running: running, tip: s.mixerMeterHelp)
        }
        .background(GlassDisplayBackground(cornerRadius: 2))
        .accessibilityHidden(true)
    }
}

// MARK: - Taster und Name

/// Mute/Solo-Taster mit Symbol; aktiv in der Signalfarbe.
struct MixerChannelButton: View {
    let symbol: String
    let isOn: Bool
    let activeColor: Color
    let label: String
    let help: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: MixerChrome.labelSize, weight: .semibold))
                .foregroundColor(isOn ? .black : .white)
                .frame(maxWidth: .infinity)
                .frame(height: 22)
                .background(PlasticKeyBackground(tint: isOn ? activeColor : nil, tintStrength: 0.9,
                                                 cornerRadius: 3, pressed: isOn))
                .contentShape(Rectangle())
        }
        .buttonStyle(.fullArea)
        .help(help)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "on" : "off")
    }
}

/// Textfeld zum Umbenennen: übernimmt mit Eingabetaste oder beim Verlassen, Esc verwirft.
/// Der vorhandene Name ist beim Öffnen ganz markiert (Verhalten des Systemfelds).
struct RenameEntryField: View {
    let initial: String
    let commit: (String) -> Void
    let end: () -> Void
    @State private var draft = ""
    @State private var done = false
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $draft)
            .focused($focused)
            .onSubmit { finish(save: true) }
            .onExitCommand { finish(save: false) }
            .onValueChange(of: focused) { isFocused in if !isFocused { finish(save: true) } }
            .onAppear {
                draft = initial
                DispatchQueue.main.async { focused = true }
            }
    }
    private func finish(save: Bool) {
        guard !done else { return }
        done = true
        let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if save, !value.isEmpty, value != initial { commit(value) }
        end()
    }
}


/// Kanalfader mit Automation (v1.20.241): zeigt während der Wiedergabe den Wert der Automationsstufe und meldet
/// Anfassen/Loslassen. Eigenes Blatt: nur dieser Fader beobachtet seine Anzeige.
struct AutomatedMixerFader: View {
    @ObservedObject var display: InstrumentRack.FaderDisplay
    let level: Binding<Double>
    let label: String
    let help: String
    let onTouch: (Bool) -> Bool

    var body: some View {
        MixerFader(value: level, label: label, help: help, onTouch: onTouch,
                   shown: display.gain.map { FaderLaw.position(forGain: Double($0)) })
    }
}

/// Send-Regler mit Automation (v1.20.247): zeigt während der Wiedergabe den Pegel der Send-Stufe, meldet Griffe.
struct AutomatedSendKnob: View {
    @ObservedObject var display: InstrumentRack.FaderDisplay
    let bus: UUID?
    let level: Double
    let enabled: Bool
    var pre: Bool = false
    var diameter: CGFloat = 20
    let set: (Double) -> Void
    let help: String
    var name: String = "Send"
    let onTouch: (Bool) -> Bool

    var body: some View {
        MixerSendKnob(level: level, enabled: enabled, pre: pre, diameter: diameter, set: set, help: help,
                      onTouch: onTouch, automated: bus.flatMap { display.sends[$0] }.map(Double.init), name: name)
    }
}

/// Panoramaknopf mit Automation (v1.20.243): zeigt während der Wiedergabe den Wert der Stufe, meldet Griffe.
struct AutomatedPanKnob: View {
    @ObservedObject var display: InstrumentRack.FaderDisplay
    let pan: Double
    let setPan: (Double) -> Void
    var diameter: CGFloat = 32
    let s: Str
    let onTouch: (Bool) -> Bool

    var body: some View {
        MixerPanKnob(pan: pan, setPan: setPan, diameter: diameter, s: s, onTouch: onTouch, automated: display.pan.map(Double.init))
    }
}
