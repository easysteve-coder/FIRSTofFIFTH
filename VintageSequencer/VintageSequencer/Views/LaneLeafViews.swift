import SwiftUI

// MARK: - Blatt-Views für hochfrequente Lane-Zustände (v1.12.20)
//
// Playhead (`PlaybackDisplayState`) und horizontaler Scroll (`ScrollState`) ändern sich
// im Playback bzw. beim Scrollen viele Male pro Sekunde. Die Lane-Views (StepGridView,
// CCLaneBodyView) beobachten diese Objekte bewusst NICHT selbst — sonst liefe bei jedem
// Tick und jedem Scroll-Event der komplette Lane-Body samt aller Gesten-Closures neu.
// Stattdessen beobachten nur die kleinen Views/Modifier in dieser Datei.
//
// Regel: Wer in einer Lane Playhead oder Scroll-Offset für die DARSTELLUNG braucht, nutzt
// einen dieser Bausteine. Wer den Scroll-Offset nur in einer Geste (zum Ereigniszeitpunkt)
// braucht, liest ihn über `engine.scrollState.hScrollOffset` — ohne Beobachtung.

/// Verschiebt den Inhalt um den globalen horizontalen Scroll-Offset.
struct LaneScrollShift: ViewModifier {
    @EnvironmentObject private var scrollState: ScrollState
    func body(content: Content) -> some View {
        content.offset(x: -scrollState.hScrollOffset)
    }
}

extension View {
    /// Scrollt diese View mit dem globalen Lane-Offset (siehe `LaneScrollShift`).
    func laneScrollShift() -> some View { modifier(LaneScrollShift()) }
}

/// Liefert seinem Inhalt, ob `stepIndex` der aktuell gespielte Step der Spur ist.
/// Ab v1.20.7 beobachtet das Gate nur den Playhead **dieser** Spur (`TrackPlayhead`); ein
/// Step-Wechsel einer anderen Spur weckt es nicht. Der Inhalt entscheidet per `.equatable()`
/// bzw. Wertvergleich, ob er tatsächlich neu rendert.
struct PlayheadGate<Content: View>: View {
    @EnvironmentObject private var playbackDisplay: PlaybackDisplayState
    let trackID:   UUID
    let stepIndex: Int
    @ViewBuilder let content: (Bool) -> Content

    var body: some View {
        PlayheadGateBody(head: playbackDisplay.playhead(for: trackID), stepIndex: stepIndex, content: content)
    }
}

private struct PlayheadGateBody<Content: View>: View {
    @ObservedObject var head: TrackPlayhead
    let stepIndex: Int
    let content: (Bool) -> Content
    var body: some View { content(head.step == stepIndex) }
}

/// Liefert seinem Inhalt den laufenden Step der Spur (nil = keiner); beobachtet nur den
/// Playhead dieser Spur (v1.20.14, Tastenreihe als Canvas: der laufende Step liegt darüber).
/// Ab v1.20.19 der ganze Anschlag (Step, Beginn, Nummer) für den Fortschritt langer Steps.
struct PlayheadReader<Content: View>: View {
    @EnvironmentObject private var playbackDisplay: PlaybackDisplayState
    let trackID: UUID
    @ViewBuilder let content: (TrackPlayhead.Hit?) -> Content

    var body: some View {
        PlayheadReaderBody(head: playbackDisplay.playhead(for: trackID), content: content)
    }
}

private struct PlayheadReaderBody<Content: View>: View {
    @ObservedObject var head: TrackPlayhead
    let content: (TrackPlayhead.Hit?) -> Content
    var body: some View { content(head.step >= 0 ? head.hit : nil) }
}

/// Sichtbares Rubber-Band-Rechteck einer Lane (Screen-Space = Content-Space − Scroll).
struct RubberBandLayer: View {
    @ObservedObject var grid: StepGridCoordinator
    @EnvironmentObject private var scrollState: ScrollState
    let height: CGFloat

    var body: some View {
        if let anchorContent  = grid.rubberAnchorContentX,
           let currentContent = grid.rubberCurrentContentX {
            let anchorScreen  = anchorContent  - scrollState.hScrollOffset
            let currentScreen = currentContent - scrollState.hScrollOffset
            RubberBandOverlayView(
                left:   min(anchorScreen, currentScreen),
                width:  max(4, abs(currentScreen - anchorScreen)),
                height: height
            )
        }
    }
}

/// Fortschritt des laufenden Pad-Steps (v1.13.16). Erscheint, sobald der Step aktuell
/// wird, und läuft linear über die Steplänge; kein Timer, nur eine Animation.
/// Ab v1.20.19 (Codex R15-06) rechnet er ab dem Beginn des Anschlags (`start`, Hostzeit):
/// erscheint er mitten im Step (Scrollen), beginnt er beim schon verstrichenen Anteil.
/// Neu gestartet wird über `.id(hit.generation)` beim Aufrufer.
struct PadProgressBar: View {
    let seconds: Double
    var start: UInt64 = 0
    let color: Color
    var now: () -> UInt64 = { mach_absolute_time() }

    /// Balken erst ab einem Takt Steplänge (v1.20.22, Stephan: „Ab einem Takt bitte erst“);
    /// kürzere Steps zeigen nur die LED. Je Step, weil Gruppen-Spuren verschiedene Längen haben.
    static func shows(sixteenths: Double, meter: TimeSignature) -> Bool {
        sixteenths >= Double(meter.sixteenthsPerBar)
    }

    /// Anteil, der beim Erscheinen schon verstrichen ist (0…1).
    static func elapsedFraction(start: UInt64, now: UInt64, seconds: Double) -> Double {
        guard start > 0, now > start, seconds > 0 else { return 0 }
        return min(1, Double(HostTime.machToNanos(now - start)) / 1e9 / seconds)
    }

    var body: some View {
        // Animation als Core-Animation-Ebene (v1.20.23): SwiftUI animiert nichts mehr, also kann
        // auch keine Lage mitlaufen. v1.20.21 streckte per `withAnimation` im `onAppear`; unter
        // macOS 12 lief die Transaktion trotzdem in die Lage, der Balken der Akkordspur stand im
        // ersten Takt mitten unter dem zweiten Step (Stephan, iMac). Neu je Anschlag über die
        // `.id` des Aufrufers: jede Ebene startet einmal.
        PadProgressLayer(seconds: seconds, start: start, color: NSColor(color.opacity(0.9)), now: now)
            .frame(height: 3)
            .padding(.horizontal, 4)
            .padding(.bottom, 2)
            .allowsHitTesting(false)
    }
}

/// Träger der Fortschrittsebene: Streckung von links über `transform.scale.x`, vom schon
/// verstrichenen Anteil bis 1, linear über die Restzeit.
private struct PadProgressLayer: NSViewRepresentable {
    let seconds: Double
    let start: UInt64
    let color: NSColor
    let now: () -> UInt64

    func makeNSView(context: Context) -> PadProgressNSView {
        let v = PadProgressNSView()
        v.run(seconds: seconds, start: start, now: now(), color: color)
        return v
    }
    func updateNSView(_ v: PadProgressNSView, context: Context) { v.setColor(color) }
}

final class PadProgressNSView: NSView {
    let bar = CALayer()
    static let animationKey = "progress"

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        bar.anchorPoint = CGPoint(x: 0, y: 0.5)
        layer?.addSublayer(bar)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setColor(_ c: NSColor) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        bar.backgroundColor = c.cgColor
        CATransaction.commit()
    }

    /// Startet die Streckung (einmal je Ansicht).
    func run(seconds: Double, start: UInt64, now: UInt64, color: NSColor) {
        setColor(color)
        let done = PadProgressBar.elapsedFraction(start: start, now: now, seconds: seconds)
        let rest = seconds * (1 - done)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        bar.setValue(1.0, forKeyPath: "transform.scale.x")     // Endwert; die Animation läuft darauf zu
        CATransaction.commit()
        guard rest > 0 else { return }
        let a = CABasicAnimation(keyPath: "transform.scale.x")
        a.fromValue = done
        a.toValue = 1.0
        a.duration = max(0.05, rest)
        a.timingFunction = CAMediaTimingFunction(name: .linear)
        bar.add(a, forKey: Self.animationKey)
    }

    override func layout() {
        super.layout()
        // Größe ohne implizite Animation; die Streckung bleibt davon unberührt.
        CATransaction.begin(); CATransaction.setDisableActions(true)
        bar.bounds = CGRect(origin: .zero, size: bounds.size)
        bar.position = CGPoint(x: 0, y: bounds.midY)
        CATransaction.commit()
    }
}

// MARK: - Sichtbarer Step-Ausschnitt (v1.20.10)

/// Nur Steps im sichtbaren Ausschnitt (plus Rand) existieren als Views; Platzhalter davor und
/// dahinter halten die exakte Breite. Grund: jede Taste mit Geste hängt an ihrer Lage im
/// Fenster; ein Scroll- oder Zoombild rechnete sonst alle Steps jeder Zeile durch.
/// Der Ausschnitt springt in Blöcken (`chunk`), damit Scrollen ihn selten ändert.
enum StepWindow {
    static let chunk = 8

    /// Abstand von Step zu Step (Breite + Zwischenraum), wie `VintageTheme.distributedStepWidth`.
    static func slot(num: Int, den: Int, stepWidthSize: Double) -> CGFloat {
        (CGFloat(stepWidthSize) + VintageTheme.stepSpacing) * CGFloat(num) / CGFloat(max(1, den))
    }

    /// Beginn von Step `i` relativ zum ersten Step (gleiche Rundung wie die Stepbreiten).
    static func x(_ i: Int, slot: CGFloat) -> CGFloat { (slot * CGFloat(i)).rounded(.toNearestOrEven) }

    /// Steps, die im Viewport `[offset, offset + viewport]` (Lane-Inhaltskoordinaten, mit
    /// führendem Rand) liegen, auf Blockgrenzen erweitert plus ein Block Rand je Seite.
    static func range(offset: CGFloat, viewport: CGFloat, count: Int, slot: CGFloat) -> Range<Int> {
        guard count > 0 else { return 0..<0 }
        guard slot > 0, slot.isFinite, offset.isFinite, viewport.isFinite, viewport > 0 else { return 0..<count }
        let pad = VintageTheme.stepGridLeadingPad
        let lo = Int(floor((offset - pad) / slot))
        let hi = Int(ceil((offset + viewport - pad) / slot))
        func floorDiv(_ a: Int, _ b: Int) -> Int { Int(floor(Double(a) / Double(b))) }
        let first = min(count, max(0, (floorDiv(lo, chunk) - 1) * chunk))
        let last = min(count, max(first, (floorDiv(hi, chunk) + 2) * chunk))
        return first..<last
    }
}

extension StepWindow {
    /// Erweitert den Ausschnitt um Steps, deren Bedienung gerade läuft (Edit-Card, Drag).
    static func including(_ window: Range<Int>, _ pinned: [Int?], count: Int) -> Range<Int> {
        var lo = window.lowerBound, hi = window.upperBound
        for case let i? in pinned where i >= 0 && i < count {
            if lo == hi { lo = i; hi = i + 1 } else { lo = min(lo, i); hi = max(hi, i + 1) }
        }
        return lo..<hi
    }
}

/// Liest den Scroll-Offset (Blatt) und meldet den Ausschnitt nur, wenn er sich ändert.
struct StepWindowReader: View {
    @EnvironmentObject private var scrollState: ScrollState
    let viewport: CGFloat
    let count: Int
    let slot: CGFloat
    @Binding var window: Range<Int>?

    var body: some View {
        let r = StepWindow.range(offset: scrollState.hScrollOffset, viewport: viewport, count: count, slot: slot)
        Color.clear.onValueChange(of: r, initial: true) { window = $0 }
    }
}
