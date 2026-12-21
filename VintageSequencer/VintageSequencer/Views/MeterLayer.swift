import AppKit
import SwiftUI

// Pegelanzeige auf Core-Animation-Ebenen (v1.20.6, Vorbild XAir R2-322 K4).
//
// Bisher zeichnete jede Anzeige in einem SwiftUI-Canvas unter einer eigenen `TimelineView`
// 30-mal pro Sekunde; jedes Bild lief durch die Render-Transaktion des ganzen Fensters
// (Messung iMac 5K: Hauptthread weitgehend mit Zeichnen belegt). Jetzt:
// - Ebenen werden einmal aufgebaut; je Bild ändern sich höchstens die Masken der beiden Balken
//   und die Farbe des Übersteuerungsfelds, und nur wenn sich der Pixelstand ändert.
// - Ein Takt je Fenster (`MeterTicker`, 30 Hz, Main-RunLoop im Common-Modus, läuft auch unter
//   macOS 12 ohne `NSView.displayLink`). Er ruht ohne Anzeigen, bei minimiertem oder verdecktem
//   Fenster. Kein Bezug zur MIDI-/Audio-Clock.
// - `LevelMeter.take()` verbraucht: genau eine Anzeige je Quelle holt ab. Nach einer Pause wird
//   die aufgelaufene Spitze verworfen, statt sie als aktuellen Pegel zu zeigen.

/// Anzeigezustand zwischen den Bildern: Abfall 20 dB/s, Übersteuerung 2 s.
final class MeterBallistics {
    var left: Float = 0, right: Float = 0
    var clipRemaining = 0.0
    private var last: CFTimeInterval?
    func step(_ sample: (left: Float, right: Float), now: CFTimeInterval) {
        let elapsed = max(0, min(0.5, last.map { now - $0 } ?? 0)); last = now
        let factor = Float(pow(10, -MeterLaw.decayDecibelsPerSecond * elapsed / 20))
        left  = max(sample.left,  left  * factor)
        right = max(sample.right, right * factor)
        clipRemaining = max(sample.left, sample.right) > 1 ? MeterLaw.clipHoldSeconds : max(0, clipRemaining - elapsed)
    }
    func clear() { left = 0; right = 0; clipRemaining = 0; last = nil }
    /// Balkenanteil 0 … 1, auf halbe dB gerundet, höchstens 0 dBFS.
    static func level(_ gain: Float) -> Double {
        guard gain.isFinite, gain > 0 else { return 0 }
        let db = min(0, (20 * log10(Double(gain)) * 2).rounded() / 2)
        return db > -60 ? MeterLaw.position(forDecibels: db) : 0
    }
}

protocol MeterTickable: AnyObject {
    func meterTick(at now: CFTimeInterval)
    /// Der Takt lief nicht (Fenster verdeckt/minimiert): aufgelaufene Spitzen verwerfen.
    func meterResume()
}

/// Ein Anzeigetakt je Fenster für alle Pegelanzeigen darin.
final class MeterTicker {
    static let interval: TimeInterval = 1.0 / 30.0

    private weak var window: NSWindow?
    private let hosts = NSHashTable<AnyObject>.weakObjects()
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    init(window: NSWindow) {
        self.window = window
        let nc = NotificationCenter.default
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                     NSWindow.didDeminiaturizeNotification] {
            observers.append(nc.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                self?.updateRunState()
            })
        }
    }
    deinit {
        timer?.invalidate()
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    var hostCount: Int { hosts.allObjects.count }
    var isRunning: Bool { timer != nil }

    /// Läuft nur mit Anzeigen und sichtbarem, nicht minimiertem Fenster. Eine inaktive App
    /// (Logic vorne) zählt als sichtbar: die Anzeigen sollen dann weiterlaufen.
    static func shouldRun(hostCount: Int, isMiniaturized: Bool, isVisible: Bool) -> Bool {
        hostCount > 0 && !isMiniaturized && isVisible
    }
    private var shouldRun: Bool {
        guard let window else { return false }
        return Self.shouldRun(hostCount: hostCount, isMiniaturized: window.isMiniaturized,
                              isVisible: window.occlusionState.contains(.visible))
    }

    /// `resume: false` — die Anzeige war nur kurz aus dem Fenster genommen (SwiftUI hängt
    /// Ansichten bei Mausbewegungen um, Diagnose iMac 2026-11-22: bis 20× je Viertelsekunde):
    /// ihr Stand bleibt stehen statt auf null zu fallen.
    func add(_ host: MeterTickable, resume: Bool = true) {
        hosts.add(host)
        if resume { host.meterResume() }
        updateRunState()
    }
    func remove(_ host: MeterTickable) {
        hosts.remove(host)
        updateRunState()
    }

    func tick(at now: CFTimeInterval) {
        if MeterStats.lastTick > 0 { MeterStats.maxTickGapMs = max(MeterStats.maxTickGapMs, (now - MeterStats.lastTick) * 1000) }
        MeterStats.lastTick = now
        for case let host as MeterTickable in hosts.allObjects { host.meterTick(at: now) }
    }

    private var stoppedAt: CFTimeInterval = 0
    private func updateRunState() {
        if shouldRun {
            guard timer == nil else { return }
            // Nur nach echter Pause zurücksetzen; war die Hostliste bloß kurz leer (alle Anzeigen
            // gleichzeitig umgehängt), bleibt der Stand (v1.20.50, Codex R9-04).
            if CACurrentMediaTime() - stoppedAt >= 0.5 {
                for case let host as MeterTickable in hosts.allObjects { host.meterResume() }
            }
            let t = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
                self?.tick(at: CACurrentMediaTime())
            }
            t.tolerance = Self.interval / 4
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else {
            if timer != nil { stoppedAt = CACurrentMediaTime() }
            timer?.invalidate()
            timer = nil
        }
    }

    // MARK: Ein Takt je Fenster

    private static var tickers: [ObjectIdentifier: MeterTicker] = [:]

    static func ticker(for window: NSWindow) -> MeterTicker {
        tickers = tickers.filter { $0.value.window != nil }
        let key = ObjectIdentifier(window)
        if let t = tickers[key] { return t }
        let t = MeterTicker(window: window)
        tickers[key] = t
        return t
    }
}

/// Die Ebenen einer Stereo-Pegelanzeige: Übersteuerungsfeld oben, Ziffernspalte links (frei,
/// die Ziffern zeichnet SwiftUI ruhend darunter), zwei Balken. Jeder Balken ist ein
/// beschneidender Rahmen, dessen Höhe sich ändert; darin liegt ein fester Farbverlauf über
/// die volle Höhe, unten verankert.
final class MeterLayerView: NSView, MeterTickable {
    static let clipHeight: CGFloat = 5
    static let labelWidth: CGFloat = 10

    var meter: LevelMeter? { didSet { if meter !== oldValue { meterResume() } } }
    var running = false { didSet { if running != oldValue { meterResume() } } }

    private let ballistics = MeterBallistics()
    private let clipLayer = CALayer()
    private let tracks = [CALayer(), CALayer()]
    private let fills = [CALayer(), CALayer()]
    private let gradients = [CAGradientLayer(), CAGradientLayer()]
    private var shownHeights: [CGFloat] = [-1, -1]
    private var shownClip: Bool?
    private weak var ticker: MeterTicker?
    /// Zahl der Ebenenänderungen (Tests, Diagnose).
    private(set) var layerWrites = 0

    private static let trackColor = NSColor.black.withAlphaComponent(0.38).cgColor
    private static let gradientColors = MeterLaw.colorStops.map { NSColor($0.color).cgColor }
    private static let gradientLocations = MeterLaw.colorStops.map {
        NSNumber(value: MeterLaw.position(forDecibels: $0.decibels))
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        MeterStats.created += 1
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        let root = CALayer()
        root.actions = Self.noActions
        layer = root
        clipLayer.actions = Self.noActions
        root.addSublayer(clipLayer)
        for i in 0..<2 {
            tracks[i].actions = Self.noActions
            tracks[i].backgroundColor = Self.trackColor
            tracks[i].cornerRadius = 1
            fills[i].actions = Self.noActions
            fills[i].masksToBounds = true
            gradients[i].actions = Self.noActions
            gradients[i].colors = Self.gradientColors
            gradients[i].locations = Self.gradientLocations
            gradients[i].startPoint = CGPoint(x: 0.5, y: 0)   // unten (Ebenen nicht gespiegelt)
            gradients[i].endPoint = CGPoint(x: 0.5, y: 1)
            fills[i].addSublayer(gradients[i])
            root.addSublayer(tracks[i])
            root.addSublayer(fills[i])
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    private static let noActions: [String: CAAction] = [
        "bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "backgroundColor": NSNull(),
        "contents": NSNull(), "hidden": NSNull(), "sublayers": NSNull(),
    ]

    /// Balkenrahmen im nicht gespiegelten Ebenensystem (y = 0 unten).
    static func barFrames(in size: CGSize) -> [CGRect] {
        let x0 = labelWidth + 1
        let width = max(0, size.width - x0)
        let height = max(1, size.height - clipHeight - 2)
        let w = max(0, (width - 1) / 2)
        return (0..<2).map { CGRect(x: x0 + CGFloat($0) * (w + 1), y: 0, width: w, height: height) }
    }

    override func layout() {
        super.layout()
        MeterStats.layouts += 1
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let size = bounds.size
        clipLayer.frame = CGRect(x: 0, y: size.height - Self.clipHeight, width: size.width, height: Self.clipHeight)
        for (i, bar) in Self.barFrames(in: size).enumerated() {
            tracks[i].frame = bar
            let inner = bar.insetBy(dx: 1, dy: 1)
            fills[i].frame = CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: 0)
            gradients[i].frame = CGRect(x: 0, y: 0, width: inner.width, height: inner.height)
        }
        CATransaction.commit()
        shownHeights = [-1, -1]
        shownClip = nil
        apply()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        for l in [layer, clipLayer] + tracks + fills + gradients { l?.contentsScale = scale }
        shownHeights = [-1, -1]
        apply()
    }

    /// Aus dem Fenster genommen um … (kurzes Umhängen erkennen, v1.20.48).
    private var detachedAt: CFTimeInterval = 0
    private weak var lastWindow: NSWindow?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        MeterStats.windowMoves += 1
        ticker?.remove(self)
        ticker = nil
        guard let window else { detachedAt = CACurrentMediaTime(); return }
        let t = MeterTicker.ticker(for: window)
        ticker = t
        // Zurück ins selbe Fenster binnen einer halben Sekunde: kein Zurücksetzen.
        let brief = window === lastWindow && CACurrentMediaTime() - detachedAt < 0.5
        lastWindow = window
        t.add(self, resume: !brief)
    }

    // Klick löscht die Übersteuerungsanzeige.
    override func mouseDown(with event: NSEvent) {
        ballistics.clipRemaining = 0
        apply()
    }

    func meterResume() {
        MeterStats.resumed += 1
        _ = meter?.take()
        ballistics.clear()
        apply()
    }

    func meterTick(at now: CFTimeInterval) {
        if running, let meter { ballistics.step(meter.take(), now: now) } else { MeterStats.cleared += 1; ballistics.clear() }
        apply()
    }

    /// Schreibt nur Ebenen, deren Pixelstand sich ändert.
    private func apply() {
        let scale = window?.backingScaleFactor ?? 2
        let full = max(0, Self.barFrames(in: bounds.size)[0].height - 2)
        let heights = [ballistics.left, ballistics.right].map {
            (full * CGFloat(MeterBallistics.level($0)) * scale).rounded() / scale
        }
        let clip = ballistics.clipRemaining > 0
        guard heights != shownHeights || clip != shownClip else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let bars = Self.barFrames(in: bounds.size)
        for i in 0..<2 where heights[i] != shownHeights[i] {
            let inner = bars[i].insetBy(dx: 1, dy: 1)
            fills[i].frame = CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: heights[i])
            layerWrites += 1
        }
        if clip != shownClip {
            clipLayer.backgroundColor = clip ? NSColor.systemRed.cgColor : Self.trackColor
            layerWrites += 1
        }
        CATransaction.commit()
        shownHeights = heights
        shownClip = clip
    }

    #if DEBUG
    var _shownHeights: [CGFloat] { shownHeights }
    /// Bild der Ebenen (Sichtprüfung im Test).
    func _renderImage(scale: CGFloat = 2) -> CGImage? {
        guard let root = layer else { return nil }
        let w = Int(bounds.width * scale), h = Int(bounds.height * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(NSColor(white: 0.12, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        root.render(in: ctx)
        return ctx.makeImage()
    }
    #endif
}

struct MeterLayerHost: NSViewRepresentable {
    let meter: LevelMeter
    let running: Bool
    /// Hilfetext über AppKit: `.help` legte eine SwiftUI-Verfolgung über die Anzeige (v1.20.74).
    var tip: String? = nil
    func makeNSView(context: Context) -> MeterLayerView {
        let v = MeterLayerView(frame: .zero)
        v.meter = meter
        v.running = running
        v.toolTip = tip
        return v
    }
    func updateNSView(_ v: MeterLayerView, context: Context) {
        v.meter = meter
        v.running = running
        if v.toolTip != tip { v.toolTip = tip }
    }
}

// MARK: - Weitere Laufanzeigen auf Ebenen (v1.20.10)

/// Quelle eines Eingangspegels (v1.20.317): Loop-Kern oder Aufnahmeseite der linearen Spur. `takeInputPeak` liefert
/// die Spitze seit dem letzten Abholen und setzt sie zurück.
protocol InputPeakSource: AnyObject {
    func takeInputPeak() -> Float
}
extension AudioLoopCore: InputPeakSource {}

/// Eingangspegel der Loop-Spur (senkrecht, grün/gelb/rot mit Spitzenhalter) am Anzeigetakt
/// des Fensters statt in einer 30-Hz-`TimelineView`.
final class InputMeterLayerView: NSView, MeterTickable {
    /// Neue Quelle: Anzeige beginnt leer, ohne Ausschlag der vorigen (Codex LH-06).
    var core: InputPeakSource? {
        didSet { if core !== oldValue { ballistics = InputMeterBallistics(); meterResume() } }
    }
    private var ballistics = InputMeterBallistics()
    private var last: (level: Float, hold: Float) = (InputMeterBallistics.floor, InputMeterBallistics.floor)
    private let back = CALayer()
    private let bars = [CALayer(), CALayer(), CALayer()]   // grün, gelb, rot (von unten)
    private let hold = CALayer()
    private var shown: (Int, Int) = (-1, -1)
    private weak var ticker: MeterTicker?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        back.backgroundColor = NSColor.black.withAlphaComponent(0.45).cgColor
        back.cornerRadius = 2
        layer?.addSublayer(back)
        for (l, c) in zip(bars, [NSColor.systemGreen, .systemYellow, .systemRed]) {
            l.backgroundColor = c.cgColor
            layer?.addSublayer(l)
        }
        layer?.addSublayer(hold)
        for l in [back, hold] + bars { l.actions = ["bounds": NSNull(), "position": NSNull(), "backgroundColor": NSNull(), "hidden": NSNull()] }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var detachedAt: CFTimeInterval = 0
    private weak var lastWindow: NSWindow?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        ticker?.remove(self); ticker = nil
        guard let window else { detachedAt = CACurrentMediaTime(); return }
        let t = MeterTicker.ticker(for: window); ticker = t
        let brief = window === lastWindow && CACurrentMediaTime() - detachedAt < 0.5   // v1.20.48
        lastWindow = window
        t.add(self, resume: !brief)
    }
    /// Layout zeichnet nur den letzten Stand neu; Messwerte holt allein der Takt.
    override func layout() { super.layout(); shown = (-1, -1); draw(last) }

    func meterResume() {
        _ = core?.takeInputPeak()
        last = (InputMeterBallistics.floor, InputMeterBallistics.floor)
        shown = (-1, -1)
        draw(last)
    }

    func meterTick(at now: CFTimeInterval) {
        guard let core else { return }
        let r = ballistics.step(peak: core.takeInputPeak(), at: now)
        last = (r.level, r.hold)
        draw(last)
    }

    private func draw(_ r: (level: Float, hold: Float)) {
        let scale = window?.backingScaleFactor ?? 2
        let h = bounds.height, w = bounds.width
        func px(_ db: Float) -> Int { Int((h * CGFloat(InputMeterBallistics.position(db)) * scale).rounded()) }
        let levelPx = px(r.level)
        let holdPx = r.hold > InputMeterBallistics.floor ? px(r.hold) : -1
        guard (levelPx, holdPx) != shown else { return }
        shown = (levelPx, holdPx)
        let top = CGFloat(levelPx) / scale
        let yellow = h * CGFloat(InputMeterBallistics.position(-12)), red = h * CGFloat(InputMeterBallistics.position(-1))
        CATransaction.begin(); CATransaction.setDisableActions(true)
        back.frame = bounds
        // Nicht geflippt: y = 0 unten.
        let spans: [(CGFloat, CGFloat)] = [(0, min(top, yellow)), (yellow, min(top, red)), (red, top)]
        for (l, sp) in zip(bars, spans) {
            l.isHidden = sp.1 <= sp.0
            l.frame = CGRect(x: 1, y: sp.0, width: max(0, w - 2), height: max(0, sp.1 - sp.0))
        }
        hold.isHidden = holdPx < 0
        if holdPx >= 0 {
            let y = CGFloat(holdPx) / scale
            hold.frame = CGRect(x: 0, y: max(0, min(h - 2, y - 1)), width: w, height: 2)
            hold.backgroundColor = (r.hold > -1 ? NSColor.systemRed : NSColor.white.withAlphaComponent(0.85)).cgColor
        }
        CATransaction.commit()
    }
}

struct InputMeterLayerHost: NSViewRepresentable {
    let core: InputPeakSource
    func makeNSView(context: Context) -> InputMeterLayerView { let v = InputMeterLayerView(); v.core = core; return v }
    func updateNSView(_ v: InputMeterLayerView, context: Context) { v.core = core }
}

/// Wiedergabeort der Loop-Spur: eine Linie, am Anzeigetakt verschoben.
final class LoopPlayheadLayerView: NSView, MeterTickable {
    var core: AudioLoopCore?
    var frames = 1
    private let line = CALayer()
    private var shownPx = Int.min
    private weak var ticker: MeterTicker?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        line.backgroundColor = NSColor(VintageTheme.amberBright).cgColor
        line.actions = ["bounds": NSNull(), "position": NSNull(), "hidden": NSNull()]
        layer?.addSublayer(line)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        ticker?.remove(self); ticker = nil
        if let window { let t = MeterTicker.ticker(for: window); ticker = t; t.add(self) }
    }
    override func layout() { super.layout(); shownPx = .min; meterTick(at: 0) }
    func meterResume() { meterTick(at: 0) }

    func meterTick(at now: CFTimeInterval) {
        let play = core?.playFrame ?? -1
        let scale = window?.backingScaleFactor ?? 2
        let px = play >= 0 && frames > 0 ? Int((bounds.width * CGFloat(play) / CGFloat(frames) * scale).rounded()) : -1
        guard px != shownPx else { return }
        shownPx = px
        CATransaction.begin(); CATransaction.setDisableActions(true)
        line.isHidden = px < 0
        if px >= 0 { line.frame = CGRect(x: CGFloat(px) / scale - 1, y: 0, width: 2, height: bounds.height) }
        CATransaction.commit()
    }
}

struct LoopPlayheadLayerHost: NSViewRepresentable {
    let core: AudioLoopCore
    let frames: Int
    func makeNSView(context: Context) -> LoopPlayheadLayerView {
        let v = LoopPlayheadLayerView(); v.core = core; v.frames = frames; return v
    }
    func updateNSView(_ v: LoopPlayheadLayerView, context: Context) { v.core = core; v.frames = frames }
}

/// Blinken (Aufnahmetaste scharf/endet): beleuchtete und unbeleuchtete Taste liegen in je
/// einer Ebene; der Render-Server schaltet sie im Gegentakt (alle 0,25 s) — gleiches Bild wie
/// vorher, ohne Hauptthread und ohne Bildtakt im Fenstergraphen. Die Inhalte sind statisch.
final class BlinkLayerView<Content: View>: NSView {
    private let on: NSHostingView<Content>
    private let off: NSHostingView<Content>
    init(on onContent: Content, off offContent: Content) {
        on = NSHostingView(rootView: onContent)
        off = NSHostingView(rootView: offContent)
        super.init(frame: .zero)
        wantsLayer = true
        for (v, values) in [(on, [1.0, 0.0]), (off, [0.0, 1.0])] {
            v.wantsLayer = true
            addSubview(v)
            let a = CAKeyframeAnimation(keyPath: "opacity")
            a.values = values
            a.keyTimes = [0, 0.5]
            a.calculationMode = .discrete
            a.duration = 0.5
            a.repeatCount = .infinity
            a.isRemovedOnCompletion = false
            v.layer?.add(a, forKey: "blink")
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() { super.layout(); on.frame = bounds; off.frame = bounds }
    func update(on onContent: Content, off offContent: Content) { on.rootView = onContent; off.rootView = offContent }
}

struct BlinkLayerHost<Content: View>: NSViewRepresentable {
    let on: Content
    let off: Content
    func makeNSView(context: Context) -> BlinkLayerView<Content> { BlinkLayerView(on: on, off: off) }
    func updateNSView(_ v: BlinkLayerView<Content>, context: Context) { v.update(on: on, off: off) }
}
