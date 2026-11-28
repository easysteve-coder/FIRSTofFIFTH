import Testing
import Foundation
import AppKit
import SwiftUI
@testable import VintageSequencer

/// v1.20.15: Das gezeichnete Knopfgesicht (`KnobFace`) zeigt dasselbe Bild wie das bisherige aus
/// SwiftUI-Formen (`KnobFaceReference`).
@MainActor
struct KnobFaceTests {
    private func pixels<V: View>(_ v: V, size: CGFloat) -> [UInt8]? {
        guard #available(macOS 13, *) else { return nil }
        let frame = size + 20
        let r = ImageRenderer(content: v.frame(width: frame, height: frame).background(Color.black))
        r.scale = 2
        guard let cg = r.cgImage else { return nil }
        let w = cg.width, h = cg.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buf
    }

    static let cases: [(CGFloat, Double, Bool)] = [(36, -135, false), (36, 0, false), (36, 100, true),
                                                   (22, 45, false), (44, -60, false), (12, 135, false)]

    @Test func drawnFaceMatchesReference() throws {
        guard #available(macOS 13, *) else { return }
        var report: [String] = []
        for (size, deg, drag) in Self.cases {
            let a = try #require(pixels(KnobFace(size: size, indicatorDeg: deg, accent: VintageTheme.amber, dragging: drag), size: size))
            let b = try #require(pixels(KnobFaceReference(size: size, indicatorDeg: deg, accent: VintageTheme.amber, dragging: drag), size: size))
            #expect(a.count == b.count)
            var sum = 0, big = 0
            for i in 0..<min(a.count, b.count) { let d = abs(Int(a[i]) - Int(b[i])); sum += d; if d > 48 { big += 1 } }
            let mean = Double(sum) / Double(a.count)
            report.append(String(format: "Knopf %.0f/%.0f°: mittel %.2f, große Abweichungen %d von %d", size, deg, mean, big, a.count))
            #expect(mean < 2, "Knopf \(size)/\(deg): mittlere Abweichung \(mean)")
            #expect(big < a.count / 100, "Knopf \(size)/\(deg): \(big) Werte stark abweichend")
        }
        let sheet = VStack(spacing: 6) {
            HStack(spacing: 6) { ForEach(0..<Self.cases.count, id: \.self) { i in let c = Self.cases[i]
                KnobFace(size: c.0, indicatorDeg: c.1, accent: VintageTheme.amber, dragging: c.2).frame(width: 56, height: 56) } }
            HStack(spacing: 6) { ForEach(0..<Self.cases.count, id: \.self) { i in let c = Self.cases[i]
                KnobFaceReference(size: c.0, indicatorDeg: c.1, accent: VintageTheme.amber, dragging: c.2).frame(width: 56, height: 56) } }
        }.padding(6).background(Color.black)
        let r = ImageRenderer(content: sheet); r.scale = 4
        if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("fof-knobface.png"))
        }
        try? report.joined(separator: "\n").write(to: FileManager.default.temporaryDirectory.appendingPathComponent("fof-knobface.txt"),
                                                  atomically: true, encoding: .utf8)
    }
}
