import Testing
import Foundation
import AppKit
import SwiftUI
@testable import VintageSequencer

/// v1.20.11: Die gezeichnete Step-Taste (`StepFace`) zeigt dasselbe Bild wie die bisherige aus
/// SwiftUI-Ansichten (`StepFaceReference`).
@MainActor
struct StepFaceTests {
    static func cases() -> [(String, StepFaceModel)] {
        let amber = VintageTheme.amber, blue = Color(red: 0.3, green: 0.6, blue: 1.0)
        var off = StepFaceModel(); off.noteLabel = "C4"; off.led = VintageTheme.amberDim.opacity(0.4)
        off.background = VintageTheme.stepInactive; off.border = VintageTheme.stepBorder
        var on = off; on.isActive = true; on.accent = amber; on.led = amber; on.ledGlow = 0.5; on.velocity = 100
        var cur = on; cur.led = VintageTheme.amberBright; cur.ledGlow = 1; cur.ledGlowRadius = 8
        var chord = on; chord.noteLabel = "Cmaj7"; chord.noteFontSize = 8; chord.velocity = 40
        var hold = on; hold.isHold = true
        var drone = on; drone.isDrone = true
        var ratchet = on; ratchet.ratchet = "x3"; ratchet.probability = 50
        var sel = on; sel.showsSelection = true; sel.background = Color(red: 0.15, green: 0.35, blue: 0.65).opacity(0.45); sel.border = blue
        var pad = on; pad.isLongStep = true
        var padOff = off; padOff.isLongStep = true; padOff.accent = blue
        var drum = on; drum.noteLabel = "Kick"; drum.noteFontSize = 8
        var long = on; long.noteLabel = "Cmaj7#11"; long.noteFontSize = 7
        return [("aus", off), ("an", on), ("aktuell", cur), ("akkord", chord), ("hold", hold), ("drone", drone),
                ("ratchet", ratchet), ("auswahl", sel), ("pad", pad), ("padaus", padOff), ("drum", drum), ("lang", long)]
    }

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

    @Test func drawnFaceMatchesReference() throws {
        guard #available(macOS 13, *) else { return }
        var report: [String] = []
        for width in [54.0, 75.0, 33.0] {
            let size = CGSize(width: width, height: 54)
            // „ratchet“ (Ratchet + Wahrscheinlichkeit) ausgenommen: die alte Taste wuchs dort über
            // ihren Rahmen hinaus; die gezeichnete bleibt darin und verkleinert den Notennamen.
            for (name, m) in Self.cases() where name != "ratchet" {
                let a = try #require(pixels(StepFace(model: m), size: size))
                let b = try #require(pixels(StepFaceReference(model: m), size: size))
                #expect(a.count == b.count)
                var sum = 0, big = 0
                for i in 0..<min(a.count, b.count) {
                    let d = abs(Int(a[i]) - Int(b[i])); sum += d; if d > 48 { big += 1 }
                }
                let mean = Double(sum) / Double(a.count)
                report.append(String(format: "%@ w%.0f: mittel %.2f, große Abweichungen %d", name, width, mean, big))
                // Optisch gleich: Restabweichungen sind Kantenglättung und Lagen unter einem Punkt
                // (Pfeil aus Ersatzschrift), siehe Vergleichsbild fof-stepface.png.
                #expect(mean < 4, "\(name) w\(width): mittlere Abweichung \(mean)")
                #expect(big < a.count / 30, "\(name) w\(width): \(big) Werte stark abweichend")
            }
        }
        // Vergleichsbild: oben neu, unten Vorlage, je Zustand eine Spalte (8-fach).
        if #available(macOS 13, *) {
            let sheet = VStack(spacing: 4) {
                HStack(spacing: 4) { ForEach(Self.cases(), id: \.0) { StepFace(model: $0.1).frame(width: 54, height: 54) } }
                HStack(spacing: 4) { ForEach(Self.cases(), id: \.0) { StepFaceReference(model: $0.1).frame(width: 54, height: 54) } }
            }.padding(4).background(Color.black)
            let r = ImageRenderer(content: sheet); r.scale = 4
            if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("fof-stepface.png"))
            }
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fof-stepface.txt")
        try? report.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}
