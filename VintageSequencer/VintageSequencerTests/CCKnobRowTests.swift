import Testing
import Foundation
import AppKit
import SwiftUI
@testable import VintageSequencer

/// v1.20.15: Die gezeichnete Knopfreihe der CC-Lane zeigt dasselbe Bild wie die bisherige Zelle
/// aus LED und `KnobView`; Trefferfläche = Bogenkreis wie `.contentShape(Circle())`.
@MainActor
struct CCKnobRowTests {
    private func pixels<V: View>(_ v: V, size: CGSize) -> [UInt8]? {
        guard #available(macOS 13, *) else { return nil }
        let r = ImageRenderer(content: v.frame(width: size.width, height: size.height).background(Color.black))
        r.scale = 2
        guard let cg = r.cgImage else { return nil }
        let w = cg.width, h = cg.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buf
    }

    /// Bisherige Zelle (bis v1.20.14, `CCLaneBodyView.knobCell`).
    private func reference(value: Int, label: String, knob: CGFloat, width: CGFloat) -> some View {
        let dim = VintageTheme.amberDim.opacity(0.4)
        return VStack(spacing: 3) {
            Circle().fill(dim).frame(width: 7, height: 7).shadow(color: dim.opacity(0), radius: 4)
            KnobView(label: label, value: .constant(Double(value)), range: 0...127, size: knob,
                     accentColor: VintageTheme.amber)
        }
        .frame(width: width)
    }

    static let cases: [(Int, CGFloat, CGFloat, CGFloat)] = [   // Wert, Knopf, Breite, Höhe
        (0, 38, 54, 120), (64, 38, 54, 120), (127, 38, 54, 120), (90, 26, 36, 120), (20, 50, 75, 130)]

    @Test func drawnRowMatchesReference() throws {
        guard #available(macOS 13, *) else { return }
        var report: [String] = []
        for (v, knob, w, h) in Self.cases {
            let layout = CCKnobLayout(knobSize: knob, height: h)
            let cell = CCKnobCell(x: 0, width: w, value: v, label: "12")
            let a = try #require(pixels(CCKnobRowCanvas(cells: [cell], layout: layout, accent: VintageTheme.amber,
                                                        dragging: nil, firstIndex: 0), size: CGSize(width: w, height: h)))
            let b = try #require(pixels(reference(value: v, label: "12", knob: knob, width: w), size: CGSize(width: w, height: h)))
            var sum = 0, big = 0
            for i in 0..<min(a.count, b.count) { let d = abs(Int(a[i]) - Int(b[i])); sum += d; if d > 48 { big += 1 } }
            let mean = Double(sum) / Double(a.count)
            report.append(String(format: "Wert %d Knopf %.0f Breite %.0f: mittel %.2f, große Abweichungen %d von %d",
                                 v, knob, w, mean, big, a.count))
            #expect(mean < 2, "Wert \(v)/\(knob): mittlere Abweichung \(mean)")
            #expect(big < a.count / 100, "Wert \(v)/\(knob): \(big) Werte stark abweichend")
        }
        let sheet = HStack(spacing: 6) {
            ForEach(0..<Self.cases.count, id: \.self) { i in
                let c = Self.cases[i]
                VStack(spacing: 4) {
                    CCKnobRowCanvas(cells: [CCKnobCell(x: 0, width: c.2, value: c.0, label: "12")],
                                    layout: CCKnobLayout(knobSize: c.1, height: c.3), accent: VintageTheme.amber,
                                    dragging: nil, firstIndex: 0).frame(width: c.2, height: c.3)
                    reference(value: c.0, label: "12", knob: c.1, width: c.2).frame(width: c.2, height: c.3)
                }
            }
        }.padding(6).background(Color.black)
        let r = ImageRenderer(content: sheet); r.scale = 4
        if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("fof-ccknob.png"))
        }
        try? report.joined(separator: "\n").write(to: FileManager.default.temporaryDirectory.appendingPathComponent("fof-ccknob.txt"),
                                                  atomically: true, encoding: .utf8)
    }

    @Test func hitAreaIsTheKnobRing() {
        let l = CCKnobLayout(knobSize: 38, height: 120)
        #expect(l.hitsKnob(CGPoint(x: 27, y: l.knobCenterY), centerX: 27))
        #expect(l.hitsKnob(CGPoint(x: 27 + 23, y: l.knobCenterY), centerX: 27))
        #expect(!l.hitsKnob(CGPoint(x: 27 + 25, y: l.knobCenterY), centerX: 27))
        #expect(!l.hitsKnob(CGPoint(x: 27, y: l.ledCenterY), centerX: 27), "LED gehört nicht zum Knopf")
    }
}
