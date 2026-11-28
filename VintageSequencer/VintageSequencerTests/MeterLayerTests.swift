import AppKit
import Testing
@testable import VintageSequencer

/// Pegelanzeige auf Ebenen (v1.20.6): schreibt nur bei geändertem Pixelstand, verwirft nach
/// einer Pause aufgelaufene Spitzen, Takt nur mit Anzeigen und sichtbarem Fenster.
@MainActor
struct MeterLayerTests {
    private func makeView() -> (MeterLayerView, LevelMeter) {
        let v = MeterLayerView(frame: NSRect(x: 0, y: 0, width: 26, height: 200))
        let m = LevelMeter()
        v.meter = m
        v.running = true
        v.layout()
        return (v, m)
    }

    @Test func writesOnlyWhenThePixelLevelChanges() {
        let (v, m) = makeView()
        let t0: CFTimeInterval = 100
        m.store(left: 0.5, right: 0.5)
        v.meterTick(at: t0)
        let afterSignal = v.layerWrites
        #expect(afterSignal >= 2, "beide Balken gesetzt")
        #expect(v._shownHeights[0] > 0)
        // Stille: Balken fallen ab, bis sie unten sind …
        var t = t0
        for _ in 0..<200 { t += MeterTicker.interval; v.meterTick(at: t) }
        #expect(v._shownHeights == [0, 0])
        // … danach keine einzige Ebenenänderung mehr.
        let settled = v.layerWrites
        for _ in 0..<60 { t += MeterTicker.interval; v.meterTick(at: t) }
        #expect(v.layerWrites == settled)
    }

    @Test func clipFieldLightsAndClears() {
        let (v, m) = makeView()
        m.store(left: 1.5, right: 0.2)
        v.meterTick(at: 10)
        let lit = v.layerWrites
        v.mouseDown(with: NSEvent())
        #expect(v.layerWrites > lit, "Klick löscht die Übersteuerung")
    }

    @Test func resumeDiscardsThePeakCollectedDuringThePause() {
        let (v, m) = makeView()
        m.store(left: 0.9, right: 0.9)      // Spitze, während der Takt ruhte
        v.meterResume()
        v.meterTick(at: 5)
        #expect(v._shownHeights == [0, 0])
    }

    @Test func stoppedAudioShowsNothing() {
        let (v, m) = makeView()
        v.running = false
        m.store(left: 0.9, right: 0.9)
        v.meterTick(at: 5)
        #expect(v._shownHeights == [0, 0])
    }

    @Test func tickerRunsOnlyWithHostsAndAVisibleWindow() {
        #expect(!MeterTicker.shouldRun(hostCount: 0, isMiniaturized: false, isVisible: true))
        #expect(MeterTicker.shouldRun(hostCount: 3, isMiniaturized: false, isVisible: true))
        #expect(!MeterTicker.shouldRun(hostCount: 3, isMiniaturized: true, isVisible: true))
        #expect(!MeterTicker.shouldRun(hostCount: 3, isMiniaturized: false, isVisible: false))
    }

    @Test func oneTickerPerWindowDrivesAllItsMeters() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
                         styleMask: [.titled], backing: .buffered, defer: true)
        let a = MeterLayerView(frame: NSRect(x: 0, y: 0, width: 26, height: 100))
        let b = MeterLayerView(frame: NSRect(x: 30, y: 0, width: 26, height: 100))
        w.contentView?.addSubview(a); w.contentView?.addSubview(b)
        let t = MeterTicker.ticker(for: w)
        #expect(t === MeterTicker.ticker(for: w))
        #expect(t.hostCount == 2)
        b.removeFromSuperview()
        #expect(t.hostCount == 1)
        a.removeFromSuperview()
        #expect(t.hostCount == 0 && !t.isRunning)
    }

    /// Kurzes Umhängen durch SwiftUI (Diagnose iMac 2026-11-22: bei Mausbewegungen bis 20×
    /// je Viertelsekunde): die Anzeige fällt nicht auf null (v1.20.48).
    @Test func briefRehostingKeepsTheLevel() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 300),
                         styleMask: [.titled], backing: .buffered, defer: true)
        let (v, m) = makeView()
        w.contentView?.addSubview(v)
        m.store(left: 0.5, right: 0.5)
        v.meterTick(at: 1)
        let shown = v._shownHeights
        #expect(shown[0] > 0)
        v.removeFromSuperview()
        w.contentView?.addSubview(v)
        #expect(v._shownHeights == shown, "Stand bleibt")
    }

    /// Sichtprüfung: links −3 dBFS mit Übersteuerung, rechts −24 dBFS. Bild unter
    /// $TMPDIR/fof-meter-layer.png; geprüft wird, dass die Balken unten beginnen.
    @Test func rendersBarsFromTheBottom() throws {
        let (v, m) = makeView()
        m.store(left: 1.2, right: Float(pow(10, -24.0 / 20)))
        v.meterTick(at: 1)
        let img = try #require(v._renderImage())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fof-meter-layer.png")
        let rep = NSBitmapImageRep(cgImage: img)
        try rep.representation(using: .png, properties: [:])?.write(to: url)
        // Bildzeilen: CGImage-Zeile 0 ist oben. Rechter Balken unten gefüllt, oben leer.
        func color(x: Int, yFromTop: Int) -> NSColor { rep.colorAt(x: x, y: yFromTop)! }
        let xRight = Int((MeterLayerView.barFrames(in: v.bounds.size)[1].midX) * 2)
        let bottom = color(x: xRight, yFromTop: img.height - 6)
        let top = color(x: xRight, yFromTop: 20)
        #expect(bottom.greenComponent > 0.5, "unten grün")
        #expect(top.greenComponent < 0.3, "oben leer")
        let clip = color(x: img.width / 2, yFromTop: 4)
        #expect(clip.redComponent > 0.6 && clip.greenComponent < 0.4, "Übersteuerungsfeld rot")
    }
}
