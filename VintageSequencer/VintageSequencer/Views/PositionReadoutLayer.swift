import AppKit
import SwiftUI

// MARK: - Positionsziffern auf Ebenen (v1.20.10)
//
// Bisher eine `TimelineView` mit 30 Hz im Hauptfenster. Jedes Bild stieß den Layout-/Render-
// Durchlauf des ganzen Fensters an (Messung 32 Spuren × 64 Steps, Wiedergabe: Hauptthread 99 %,
// ohne die Anzeige 33 %); ein eigenes `NSHostingView` darin half nicht, weil dessen Layout das
// Fenster mitzog. Jetzt wie die Pegelanzeigen: Textebenen, am Anzeigetakt des Fensters
// (`MeterTicker`), geschrieben nur bei geändertem Text. Feste Feldbreiten — die Anzeige springt
// nicht, und Takt/Zeit-Umschalten ändert ihre Größe nicht.

/// Inhalt der Positionsanzeige als Text (rein rechnerisch, testbar).
struct PositionText: Equatable {
    var fields: [String]
    var legends: [String]
    /// Trennzeichen vor Feld 1…3.
    var separators: [String]
    var pattern: String
    /// Zweite Zeile unter dem Pattern: nächster Wechsel oder Legende.
    var patternNext: String
    var patternNextIsLegend: Bool

    static func make(_ st: HostSync.State, showsTime: Bool, s: Str,
                     currentPattern: Int, queuedPattern: Int?) -> PositionText {
        let fields: [String]
        if showsTime {
            let c = TimingInfo.clock(seconds: st.seconds)
            fields = ["\(c.h)", String(format: "%02d", c.m), String(format: "%02d", c.s), String(format: "%03d", c.ms)]
        } else {
            let m = TimeSignature(numerator: st.numerator, denominator: st.denominator)
            let p = TimingInfo.position(bar: st.bar, quartersIntoBar: st.beat - st.barStart, meter: m)
            fields = [String(format: "%3d", p.bar), "\(p.beat)", "\(p.division)", String(format: "%3d", p.tick)]
        }
        let legends = (showsTime ? s.positionTimeLegend : s.positionBarsLegend)
            .split(separator: " ").map(String.init)
        // Im stillen Abschnitt (Z1a, Codex 109-6) läuft die Zeit ohne Pattern: „–“, nicht das zuletzt gewählte.
        let running = st.moving
        let current = running ? st.pattern : currentPattern
        let next = running ? st.nextPattern : (queuedPattern ?? -1)
        let bars = running ? TimingInfo.barsUntil(pulse: st.nextSwitchPulse, from: st.pulse,
                                                  pulsesPerBar: st.pulsesPerBar) : nil
        func name(_ i: Int) -> String { Pattern.slotNames.indices.contains(i) ? Pattern.slotNames[i] : "–" }
        let showsNext = next >= 0 && (next != current || bars != nil)
        return PositionText(
            fields: fields,
            legends: (0..<4).map { $0 < legends.count ? legends[$0] : "" },
            separators: showsTime ? [":", ":", "."] : [".", ".", "."],
            pattern: name(current),
            patternNext: showsNext ? "▸ " + name(next) + (bars.map { " · \($0)" } ?? "") : s.positionPatternLegend,
            patternNextIsLegend: !showsNext)
    }
}

/// Ebenen der Positionsanzeige; Inhalt aus `HostSync` (Atomics) und `TransportState`.
final class PositionReadoutView: NSView, MeterTickable {
    var hostSync: HostSync?
    weak var transport: TransportState?
    var showsTime = false { didSet { if showsTime != oldValue { refresh() } } }
    var lang = "en" { didSet { if lang != oldValue { refresh() } } }

    private static let digitFont  = NSFont.monospacedSystemFont(ofSize: 19, weight: .semibold)
    private static let legendFont = NSFont.monospacedSystemFont(ofSize: 7, weight: .regular)
    private static let nextFont   = NSFont.monospacedSystemFont(ofSize: 9, weight: .semibold)
    /// Zeichenbreite je Feld (Takt.Schlag.Teil.Tick bzw. h:mm:ss.ms, jeweils das Maximum).
    /// Takt bis 9999, Stunden bis 9999 (Codex LH-04); größere Werte werden gekürzt angezeigt.
    private static let fieldChars = [4, 2, 2, 3]
    private static let fieldSpacing: CGFloat = 1
    private static let sectionGap: CGFloat = 10
    /// „▸ P · 999“ — längere Folgezeilen werden am Ende gekürzt.
    private static let sectionChars = 10

    private let digits = (0..<4).map { _ in CATextLayer() }
    private let legends = (0..<4).map { _ in CATextLayer() }
    private let seps = (0..<3).map { _ in CATextLayer() }
    private let pattern = CATextLayer()
    private let patternNext = CATextLayer()
    private var shown: PositionText?
    private weak var ticker: MeterTicker?

    private static func width(_ font: NSFont, chars: Int) -> CGFloat {
        ceil(("0" as NSString).size(withAttributes: [.font: font]).width * CGFloat(chars))
    }
    private static func lineHeight(_ font: NSFont) -> CGFloat { ceil(font.ascender - font.descender + font.leading) }

    private static var fieldWidths: [CGFloat] { fieldChars.map { width(digitFont, chars: $0) } }
    private static var sepWidth: CGFloat { width(digitFont, chars: 1) }
    private static var sectionWidth: CGFloat { max(width(digitFont, chars: 1), width(nextFont, chars: sectionChars)) }
    private static var digitLine: CGFloat { lineHeight(digitFont) }

    static var contentSize: NSSize {
        let fields = fieldWidths.reduce(0, +) + 3 * sepWidth + 6 * fieldSpacing
        let h = max(digitLine + lineHeight(legendFont), digitLine + lineHeight(nextFont))
        return NSSize(width: fields + sectionGap + sectionWidth, height: h)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let amber = NSColor(VintageTheme.textAmber).cgColor
        let secondary = NSColor(VintageTheme.textSecondary).cgColor
        func setup(_ l: CATextLayer, _ font: NSFont, _ color: CGColor, _ align: CATextLayerAlignmentMode) {
            l.font = font; l.fontSize = font.pointSize
            l.foregroundColor = color; l.alignmentMode = align
            l.actions = ["contents": NSNull(), "string": NSNull(), "foregroundColor": NSNull(),
                         "bounds": NSNull(), "position": NSNull()]
            layer?.addSublayer(l)
        }
        digits.forEach { setup($0, Self.digitFont, amber, .center) }
        seps.forEach { setup($0, Self.digitFont, amber, .center) }
        legends.forEach { setup($0, Self.legendFont, secondary, .center) }
        setup(pattern, Self.digitFont, amber, .left)
        setup(patternNext, Self.nextFont, amber, .left)
        for l in digits + [pattern, patternNext] { l.truncationMode = .end }
        layoutLayers()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { Self.contentSize }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // Klick gehört der Taste außen

    // Bedienungshilfe (Codex LH-05): der aktuelle Text auf Anfrage, keine laufende Ansage.
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? {
        guard let t = shown else { return nil }
        let pos = zip(t.fields, [""] + t.separators).map { $1 + $0.trimmingCharacters(in: .whitespaces) }.joined()
        return pos + ", " + t.pattern + (t.patternNextIsLegend ? "" : " " + t.patternNext)
    }

    private func layoutLayers() {
        let dl = Self.digitLine, ll = Self.lineHeight(Self.legendFont)
        var x: CGFloat = 0
        for i in 0..<4 {
            if i > 0 {
                x += Self.fieldSpacing
                seps[i - 1].frame = CGRect(x: x, y: 0, width: Self.sepWidth, height: dl)
                x += Self.sepWidth + Self.fieldSpacing
            }
            let w = Self.fieldWidths[i]
            digits[i].frame = CGRect(x: x, y: 0, width: w, height: dl)
            legends[i].frame = CGRect(x: x - 4, y: dl, width: w + 8, height: ll)
            x += w
        }
        x += Self.sectionGap
        pattern.frame = CGRect(x: x, y: 0, width: Self.sectionWidth, height: dl)
        patternNext.frame = CGRect(x: x, y: dl, width: Self.sectionWidth, height: Self.lineHeight(Self.nextFont))
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        for l in digits + legends + seps + [pattern, patternNext] { l.contentsScale = scale }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        ticker?.remove(self)
        ticker = nil
        if let window {
            let scale = window.backingScaleFactor
            for l in digits + legends + seps + [pattern, patternNext] { l.contentsScale = scale }
            let t = MeterTicker.ticker(for: window)
            ticker = t
            t.add(self)
        }
    }

    func meterResume() { refresh() }
    func meterTick(at now: CFTimeInterval) { refresh() }

    /// Liest die Position und schreibt nur geänderte Ebenen.
    func refresh() {
        guard let hostSync, let transport else { return }
        let text = PositionText.make(hostSync.state(at: mach_absolute_time()), showsTime: showsTime,
                                     s: Str(lang), currentPattern: transport.currentPatternIndex,
                                     queuedPattern: transport.queuedPatternIndex)
        guard text != shown else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for i in 0..<4 where shown?.fields[i] != text.fields[i] { digits[i].string = text.fields[i] }
        for i in 0..<4 where shown?.legends[i] != text.legends[i] { legends[i].string = text.legends[i] }
        for i in 0..<3 where shown?.separators[i] != text.separators[i] { seps[i].string = text.separators[i] }
        if shown?.pattern != text.pattern { pattern.string = text.pattern }
        if shown?.patternNext != text.patternNext || shown?.patternNextIsLegend != text.patternNextIsLegend {
            patternNext.string = text.patternNext
            let font = text.patternNextIsLegend ? Self.legendFont : Self.nextFont
            patternNext.font = font; patternNext.fontSize = font.pointSize
            patternNext.foregroundColor = NSColor(text.patternNextIsLegend ? VintageTheme.textSecondary
                                                                           : VintageTheme.textAmber).cgColor
        }
        CATransaction.commit()
        shown = text
        #if DEBUG
        writes &+= 1
        #endif
    }

    #if DEBUG
    /// Zahl der Schreibvorgänge (Tests: ruht, solange sich nichts ändert).
    private(set) var writes = 0
    var _shown: PositionText? { shown }
    #endif
}

struct PositionReadoutHost: NSViewRepresentable {
    let hostSync: HostSync
    let transport: TransportState
    let showsTime: Bool
    let lang: String

    func makeNSView(context: Context) -> PositionReadoutView {
        let v = PositionReadoutView(frame: NSRect(origin: .zero, size: PositionReadoutView.contentSize))
        v.setContentHuggingPriority(.required, for: .horizontal)
        v.setContentHuggingPriority(.required, for: .vertical)
        update(v)
        return v
    }

    func updateNSView(_ v: PositionReadoutView, context: Context) { update(v) }

    private func update(_ v: PositionReadoutView) {
        v.hostSync = hostSync
        v.transport = transport
        v.showsTime = showsTime
        v.lang = lang
        v.refresh()
    }
}
