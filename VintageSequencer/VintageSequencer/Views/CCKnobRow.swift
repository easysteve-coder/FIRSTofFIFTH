import SwiftUI
import AppKit

// MARK: - Knopfreihe einer CC-Lane (v1.20.15)
//
// Bis v1.20.14 war jeder Knopf eine eigene Ansicht (LED, zwei Bögen, Kappe, zwei Beschriftungen,
// eigene Geste). Beim Scrollen und Zoomen platzierte SwiftUI all das je Bild neu (Messung 16 CC-
// Spuren × 64: Scrollbild 65 ms, Zoombild 150 ms). Jetzt zeichnet ein Canvas je Lane die
// sichtbaren Knöpfe; Drehen und Doppelklick wertet `CCLaneBodyView` zentral aus. Das Bild
// entspricht der bisherigen Zelle (`CCKnobRowTests`).

/// Ein Knopf in der Reihe (x relativ zur Reihe).
struct CCKnobCell: Equatable {
    var x: CGFloat
    var width: CGFloat
    var value: Int
    var label: String
}

/// Lage der Teile einer Knopfzelle (senkrecht), wie der bisherige Stapel
/// `VStack(spacing: 3) { LED 7; Knopf (size + 10); Nummer; Wert }`, mittig in der Höhe.
struct CCKnobLayout: Equatable {
    let knobSize: CGFloat
    let height: CGFloat

    static let font = NSFont.monospacedSystemFont(ofSize: 9, weight: .regular)   // VintageTheme.monoSmall
    /// Zeilenhöhe wie SwiftUI-Text: Ober- und Unterlänge je auf ganze Punkte gerundet.
    static var textHeight: CGFloat { ceil(font.ascender) + ceil(-font.descender) }

    var ring: CGFloat { knobSize + 10 }
    var contentHeight: CGFloat { 7 + 3 + ring + 3 + Self.textHeight + 3 + Self.textHeight }
    var top: CGFloat { ((height - contentHeight) / 2).rounded(.down) }
    var ledCenterY: CGFloat { top + 3.5 }
    var knobCenterY: CGFloat { top + 7 + 3 + ring / 2 }
    var labelTop: CGFloat { top + 7 + 3 + ring + 3 }
    var valueTop: CGFloat { labelTop + Self.textHeight + 3 }

    /// Liegt der Punkt auf dem Knopf (Bogenkreis) der Zelle mit Mitte `centerX`?
    func hitsKnob(_ p: CGPoint, centerX: CGFloat) -> Bool {
        hypot(p.x - centerX, p.y - knobCenterY) <= ring / 2
    }
}

struct CCKnobRowCanvas: View, Equatable {
    let cells: [CCKnobCell]
    let layout: CCKnobLayout
    let accent: Color
    /// Knopf, der gerade gedreht wird (Zeiger leuchtet).
    let dragging: Int?
    /// Index der ersten Zelle (für `dragging`).
    let firstIndex: Int

    var body: some View {
        let cells = self.cells, layout = self.layout, accent = self.accent
        let dragging = self.dragging.map { $0 - firstIndex }
        Canvas { ctx, _ in
            for (k, c) in cells.enumerated() {
                Self.draw(c, layout: layout, accent: accent, dragging: k == dragging, in: &ctx)
            }
        }
    }

    static func draw(_ c: CCKnobCell, layout: CCKnobLayout, accent: Color, dragging: Bool,
                     in ctx: inout GraphicsContext) {
        let cx = c.x + c.width / 2
        // LED (Ruhe; der laufende Step liegt als eigene Ebene darüber).
        drawLED(in: &ctx, center: CGPoint(x: cx, y: layout.ledCenterY), current: false)
        // Bögen: Bereich und Wert (0° = 12 Uhr, im Uhrzeigersinn).
        let kc = CGPoint(x: cx, y: layout.knobCenterY)
        let r = layout.ring / 2 - 1
        func arc(_ to: Double) -> Path {
            var p = Path()
            p.addArc(center: kc, radius: r, startAngle: .degrees(-135 - 90), endAngle: .degrees(to - 90), clockwise: false)
            return p
        }
        let style = StrokeStyle(lineWidth: 2.5, lineCap: .round)
        ctx.stroke(arc(135), with: .color(VintageTheme.amberDim), style: style)
        let norm = Double(c.value) / 127
        ctx.stroke(arc(-135 + norm * 270), with: .color(accent), style: style)
        // Kappe.
        var face = ctx
        face.translateBy(x: kc.x - layout.knobSize / 2, y: kc.y - layout.knobSize / 2)
        KnobFace.draw(in: &face, size: layout.knobSize, indicatorDeg: -135 + norm * 270,
                      pointer: dragging ? VintageTheme.amberGlow : accent)
        // Nummer und Wert.
        let label = StepFaceText.line(c.label, size: 9, weight: .regular, color: VintageTheme.textSecondary)
        StepFaceText.draw(label, in: &ctx, centerX: cx, top: layout.labelTop)
        let value = StepFaceText.line("\(c.value)", size: 9, weight: .regular, color: VintageTheme.textAmber)
        StepFaceText.draw(value, in: &ctx, centerX: cx, top: layout.valueTop)
    }

    static func drawLED(in ctx: inout GraphicsContext, center: CGPoint, current: Bool) {
        let color = current ? VintageTheme.amberBright : VintageTheme.amberDim.opacity(0.4)
        let disc = Path(ellipseIn: CGRect(x: center.x - 3.5, y: center.y - 3.5, width: 7, height: 7))
        if current {
            ctx.drawLayer { l in
                l.addFilter(.shadow(color: color, radius: 8))
                l.fill(disc, with: .color(color))
            }
        } else {
            ctx.fill(disc, with: .color(color))
        }
    }
}
