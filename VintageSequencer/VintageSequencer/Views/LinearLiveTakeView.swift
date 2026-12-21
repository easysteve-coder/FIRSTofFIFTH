import SwiftUI
import AppKit

// MARK: - Wellenform während der Aufnahme (v1.20.332)
//
// Stephan: „während der Aufnahme wird keine Wellenform gezeichnet“. Die Aufnahme schreibt auf die Platte; die
// Aufnahmeseite sammelt dazu Spitzen je 512 Frames (`LiveTakeWave`). Diese Ebene holt am Anzeigetakt des Fensters nur
// neue Abschnitte und zeichnet den wachsenden Take an seiner Lage im Stück. Endet der Take, verschwindet sie; die
// Region aus der Datei übernimmt. Lage in Pulsen: Arrangement mit festem Maßstab, Pattern-Ansicht im Abschnitt.

final class LinearLiveTakeView: NSView, MeterTickable {
    var wave: LiveTakeWave?
    var time = RegionTime(bpm: 120, map: nil)
    /// Puls am linken Rand.
    var origin = 0.0
    /// Fester Maßstab (Arrangement); sonst `windowPulses` auf die Breite verteilt (Pattern-Ansicht).
    var pointsPerPulse: CGFloat?
    var windowPulses: Double?
    var color = NSColor.systemTeal

    private weak var ticker: MeterTicker?
    private var generation: UInt64 = .max
    private var startPulse = 0.0
    private var rate = 48_000.0
    private var lo: [Float] = []
    private var hi: [Float] = []

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        ticker?.remove(self)
        ticker = nil
        if let window {
            let t = MeterTicker.ticker(for: window)
            ticker = t
            t.add(self)
        }
    }

    func meterResume() { meterTick(at: 0) }

    func meterTick(at now: CFTimeInterval) {
        guard let r = wave?.read(seen: generation, from: lo.count) else {
            if !lo.isEmpty { lo = []; hi = []; generation = .max; needsDisplay = true }
            return
        }
        if r.generation != generation || r.from == 0 {
            generation = r.generation; startPulse = r.startPulse; rate = r.rate
            lo = r.lo; hi = r.hi
            needsDisplay = true
        } else if !r.lo.isEmpty {
            lo += r.lo; hi += r.hi
            needsDisplay = true
        }
    }

    private var scale: CGFloat {
        if let pointsPerPulse { return pointsPerPulse }
        if let windowPulses, windowPulses > 0 { return bounds.width / CGFloat(windowPulses) }
        return 0
    }

    override func draw(_ dirtyRect: NSRect) {
        let n = lo.count
        guard n > 0, scale > 0, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let frames = Double(n * LiveTakeWave.bucketFrames)
        let endPulse = startPulse + time.pulses(frames, at: startPulse, rate: rate)
        let x0 = CGFloat(startPulse - origin) * scale, x1 = CGFloat(endPulse - origin) * scale
        guard x1 > 0, x0 < bounds.width else { return }
        let box = CGRect(x: x0, y: 4, width: max(2, x1 - x0), height: max(1, bounds.height - 8))
        ctx.setFillColor(color.withAlphaComponent(0.3).cgColor)
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: 3, cornerHeight: 3, transform: nil)); ctx.fillPath()
        ctx.setStrokeColor(NSColor.systemRed.withAlphaComponent(0.8).cgColor)
        ctx.setLineWidth(1)
        ctx.addPath(CGPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 3, cornerHeight: 3, transform: nil))
        ctx.strokePath()
        // Wie die Wellenform der Regionen: auf die lauteste Stelle normiert, Quadratwurzel.
        let peak = zip(lo, hi).reduce(Float(0)) { max($0, abs($1.0), abs($1.1)) }
        let gain: Float = peak > 0.000_03 ? min(WaveformScale.maxGain, 1 / peak) : 1
        let mid = box.midY, half = box.height / 2 * 0.92
        let lx = max(x0, 0), rx = min(x1, bounds.width)
        let cols = max(1, Int((rx - lx).rounded(.up)))
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.85).cgColor)
        for c in 0..<cols {
            let xa = lx + CGFloat(c), xb = xa + 1
            // Spaltengrenzen über die Tempokarte in Frames ab Take-Beginn (Codex R75-13): bei Tempowechseln im Take liegt
            // jeder Abschnitt an seiner musikalischen Stelle.
            let pa = origin + Double(xa) / Double(scale), pb = origin + Double(xb) / Double(scale)
            let fb = Double(LiveTakeWave.bucketFrames)
            let i0 = Int((time.frames(pa - startPulse, at: startPulse, rate: rate) / fb).rounded(.down))
            let i1 = Int((time.frames(pb - startPulse, at: startPulse, rate: rate) / fb).rounded(.up))
            let a = max(0, min(n - 1, i0)), b = max(a + 1, min(n, i1))
            var l: Float = 0, h: Float = 0
            for i in a..<b { l = min(l, lo[i]); h = max(h, hi[i]) }
            let top = mid - WaveformScale.height(h, gain: gain) * half
            let bottom = mid - WaveformScale.height(l, gain: gain) * half
            ctx.fill(CGRect(x: xa, y: top, width: 1, height: max(0.5, bottom - top)))
        }
    }
}

struct LinearLiveTakeHost: NSViewRepresentable {
    let wave: LiveTakeWave?
    let time: RegionTime
    var origin = 0.0
    var pointsPerPulse: CGFloat? = nil
    var windowPulses: Double? = nil
    var color: Color = LinearLanes.color

    func makeNSView(context: Context) -> LinearLiveTakeView {
        let v = LinearLiveTakeView(frame: .zero)
        update(v)
        return v
    }
    func updateNSView(_ v: LinearLiveTakeView, context: Context) { update(v) }

    private func update(_ v: LinearLiveTakeView) {
        if v.wave !== wave { v.wave = wave }
        v.time = time
        v.origin = origin
        v.pointsPerPulse = pointsPerPulse
        v.windowPulses = windowPulses
        v.color = NSColor(color)
        v.needsDisplay = true
    }
}
