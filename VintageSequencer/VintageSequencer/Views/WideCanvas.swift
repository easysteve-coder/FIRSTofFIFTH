import SwiftUI

/// Zeichenfläche für die volle Breite der Zeitachse (v1.20.482): ein `Canvas` wird als eine Metal-Textur gerastert;
/// über der Höchstgröße der Grafikkarte (16384 px, am Retina-iMac schon ab 8192 pt) bricht das Programm ab
/// (Absturz am iMac nach einer Aufnahme bei breiter Zeitachse). Darum in Kacheln zu höchstens `tile` Punkten; jede
/// Kachel zeichnet mit verschobenem Ursprung dasselbe Bild in voller Größe, sichtbar wird nur ihr Ausschnitt.
struct WideCanvas: View {
    static let tile: CGFloat = 2048
    let renderer: (inout GraphicsContext, CGSize) -> Void

    init(renderer: @escaping (inout GraphicsContext, CGSize) -> Void) { self.renderer = renderer }

    var body: some View {
        GeometryReader { g in
            let full = g.size
            if full.width <= Self.tile {
                Canvas(renderer: renderer)
            } else {
                let n = Int((full.width / Self.tile).rounded(.up))
                HStack(spacing: 0) {
                    ForEach(0..<n, id: \.self) { i in
                        let x0 = CGFloat(i) * Self.tile
                        Canvas { ctx, _ in
                            ctx.translateBy(x: -x0, y: 0)
                            renderer(&ctx, full)
                        }
                        .frame(width: max(0, min(Self.tile, full.width - x0)), height: full.height)
                    }
                }
            }
        }
    }
}
