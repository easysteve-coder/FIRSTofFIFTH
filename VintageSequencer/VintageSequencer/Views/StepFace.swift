import SwiftUI
import AppKit
import CoreText

// MARK: - Gesicht einer Step-Taste (v1.20.11)
//
// Bisher setzte sich jede Taste aus rund 15 SwiftUI-Ansichten zusammen (Kunststoffkörper mit
// Verläufen und Kante, LED mit Fassung und Leuchten, Beschriftungen, Velocity-Streifen). Beim
// Scrollen und Zoomen platziert SwiftUI jede davon je Bild neu; das war gut die Hälfte der Kosten
// (Messung 32 Spuren × 64 Steps: Scrollbild 27 → 16 ms mit einer gezeichneten Taste).
// Jetzt zeichnet ein `Canvas` dasselbe Bild in einem Durchgang. Das alte Bild bleibt in DEBUG als
// `StepFaceReference` und wird in `StepFaceTests` Pixel für Pixel verglichen.

/// Was eine Step-Taste zeigt — reine Werte, kein Modellzugriff.
struct StepFaceModel: Equatable {
    var isActive = false
    var isHold = false
    var isDrone = false
    /// Ratchet-Beschriftung, wenn ≠ x1.
    var ratchet: String?
    /// Wahrscheinlichkeit in Prozent, wenn < 100.
    var probability: Int?
    var noteLabel = "·"
    var noteFontSize: CGFloat = 10
    var isLongStep = false
    var showsSelection = false
    var accent: Color = VintageTheme.amber
    var background: Color = .clear
    var border: Color = .clear
    var led: Color = .clear
    var ledGlow: Double = 0
    var ledGlowRadius: CGFloat = 4
    var velocity: Int = 100
    var size: CGFloat = VintageTheme.stepSize

    // Kunststoff, Profil `.step` (`PlasticKeyBackground`): fast ebener, matter Körper.
    static let bodyTop = Color(red: 0.222, green: 0.222, blue: 0.241)
    static let bodyBottom = Color(red: 0.192, green: 0.192, blue: 0.209)
    static let tintStrength = 0.24
    static let tintFalloff = 0.80
    /// Mitte der LED von oben.
    static let ledCenterY: CGFloat = 5 + 3.5

    var labelText: String { isActive ? (isHold ? "→" : noteLabel) : "·" }
    var labelColor: Color { isActive ? VintageTheme.textPrimary : VintageTheme.textDim }
    /// Zweite Zeile (HOLD / DRONE / Ratchet) mit Farbe und Schnitt.
    var badge: (text: String, color: Color, bold: Bool)? {
        guard isActive else { return nil }
        if isHold { return ("HOLD", accent.opacity(0.8), true) }
        if isDrone { return ("DRONE", accent, true) }
        if let ratchet { return (ratchet, accent.opacity(0.8), false) }
        return nil
    }
    var velocityBarHeight: CGFloat { isActive ? max(2, CGFloat(velocity) / 127.0 * (size * 0.22)) : 2 }
    var velocityColor: Color { isActive ? accent.opacity(0.75) : VintageTheme.stepInactive }
}

/// Zeichnet `StepFaceModel` in einem Durchgang.
struct StepFace: View {
    let model: StepFaceModel

    var body: some View {
        Canvas { ctx, size in Self.draw(model, in: &ctx, size: size) }
    }

    static func draw(_ m: StepFaceModel, in ctx: inout GraphicsContext, size: CGSize) {
        let rect = CGRect(origin: .zero, size: size)
        let key = Path(roundedRect: rect, cornerRadius: 5, style: .continuous)

        // Körper und Tönung (oben → unten).
        ctx.fill(key, with: .linearGradient(Gradient(colors: [StepFaceModel.bodyTop, StepFaceModel.bodyBottom]),
                                            startPoint: CGPoint(x: size.width / 2, y: 0),
                                            endPoint: CGPoint(x: size.width / 2, y: size.height)))
        if m.isActive {
            ctx.fill(key, with: .linearGradient(
                Gradient(colors: [m.accent.opacity(StepFaceModel.tintStrength),
                                  m.accent.opacity(StepFaceModel.tintStrength * StepFaceModel.tintFalloff)]),
                startPoint: CGPoint(x: size.width / 2, y: 0),
                endPoint: CGPoint(x: size.width / 2, y: size.height)))
        }
        // Kante innen (strokeBorder): Licht leicht links oben.
        let inner = Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 4.5, style: .continuous)
        ctx.stroke(inner, with: .linearGradient(
            Gradient(stops: [.init(color: .white.opacity(0.17), location: 0),
                             .init(color: .white.opacity(0.03), location: 0.45),
                             .init(color: .black.opacity(0.24), location: 1)]),
            startPoint: CGPoint(x: size.width * 0.35, y: 0),
            endPoint: CGPoint(x: size.width * 0.65, y: size.height)), lineWidth: 1)

        // Pad-Steps: Verlauf nach rechts und Kontur in Spurfarbe.
        if m.isLongStep {
            let pad = Path(roundedRect: rect, cornerRadius: 9, style: .continuous)
            ctx.fill(pad, with: .linearGradient(
                Gradient(colors: [m.accent.opacity(m.isActive ? 0.42 : 0.10), m.accent.opacity(m.isActive ? 0.10 : 0.02)]),
                startPoint: CGPoint(x: 0, y: size.height / 2), endPoint: CGPoint(x: size.width, y: size.height / 2)))
            ctx.stroke(pad, with: .color(m.accent.opacity(m.isActive ? 0.7 : 0.3)), lineWidth: 1)
        }
        if m.showsSelection {
            ctx.fill(key, with: .color(m.background))
            ctx.stroke(key, with: .color(m.border), lineWidth: 1.25)
        }

        // LED mit Fassung und Leuchten (Schatten über beide, wie `.shadow` nach `.background`).
        let ledCenter = CGPoint(x: size.width / 2, y: StepFaceModel.ledCenterY)
        func disc(_ d: CGFloat) -> Path {
            Path(ellipseIn: CGRect(x: ledCenter.x - d / 2, y: ledCenter.y - d / 2, width: d, height: d))
        }
        ctx.drawLayer { l in
            if m.ledGlow > 0 { l.addFilter(.shadow(color: m.led.opacity(m.ledGlow), radius: m.ledGlowRadius)) }
            l.fill(disc(10), with: .color(.black.opacity(0.6)))
            l.fill(disc(7), with: .color(m.led))
        }

        // Velocity-Streifen unten — vor den Texten, damit eine übervolle Taste lesbar bleibt.
        // Auf Bildschirmpixel gerastet wie SwiftUI-Rahmen.
        let px = max(1, ctx.environment.displayScale)
        let h = (m.velocityBarHeight * px).rounded() / px
        ctx.fill(Path(CGRect(x: 4, y: size.height - 4 - h, width: max(0, size.width - 8), height: h)),
                 with: .color(m.velocityColor))

        // Beschriftung: eine Zeile, notfalls bis 70 % verkleinert (`minimumScaleFactor(0.7)`) —
        // zu breit, oder die Taste ist so voll, dass der Stapel sonst nicht passt (wie VStack).
        // Gesetzte Zeilen kommen aus `StepFaceText` (Zoom ändert nur die Breite, nie den Text).
        let top: CGFloat = 5 + 7 + 2
        let label = StepFaceText.line(m.labelText, size: m.noteFontSize, weight: .medium, color: m.labelColor)
        let badge = m.badge.map { StepFaceText.line($0.text, size: 7, weight: $0.bold ? .bold : .regular, color: $0.color) }
        let prob = (m.isActive ? m.probability : nil).map {
            StepFaceText.line("\($0)%", size: 7, weight: .regular, color: VintageTheme.textSecondary)
        }
        let bottom = 2 + m.velocityBarHeight + 4          // Abstand + Streifen + Rand
        let room = size.height - top - (badge.map { $0.height + 2 } ?? 0) - (prob.map { $0.height + 2 } ?? 0) - bottom
        var scale: CGFloat = 1
        if label.width > size.width { scale = min(scale, size.width / label.width) }
        if label.height > room { scale = min(scale, room / label.height) }
        scale = max(0.7, scale)
        var y = top
        StepFaceText.draw(label, in: &ctx, centerX: size.width / 2, top: y, scale: scale,
                          clip: CGRect(x: 0, y: y, width: size.width, height: label.height * scale))
        y += floor(label.height * scale) + 2   // SwiftUI stapelt auf ganzen Punkten (Vergleichsbild)
        if let badge {
            StepFaceText.draw(badge, in: &ctx, centerX: size.width / 2, top: y)
            y += badge.height + 2
        }
        if let prob {
            StepFaceText.draw(prob, in: &ctx, centerX: size.width / 2, top: y)
        }
    }
}

/// Gesetzte Textzeilen der Step-Tasten, zwischengespeichert (nur Main). Schrift wie SwiftUI
/// `.system(size:weight:design: .monospaced)` = SF Mono.
enum StepFaceText {
    final class Line {
        let line: CTLine
        let width: CGFloat
        let ascent: CGFloat
        /// Zeilenhöhe wie SwiftUI-Text (Oberlänge − Unterlänge; gemessen am Vergleichsbild).
        let height: CGFloat
        init(_ line: CTLine, font: NSFont) {
            self.line = line
            width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            ascent = font.ascender
            height = font.ascender - font.descender
        }
    }
    // Schlüssel mit der SwiftUI-Farbe selbst: die Umrechnung nach NSColor kostet und fällt nur
    // beim ersten Setzen an.
    private struct Key: Hashable { let text: String; let size: CGFloat; let weight: CGFloat; let color: Color }
    private static var cache: [Key: Line] = [:]

    static func line(_ text: String, size: CGFloat, weight: NSFont.Weight, color: Color) -> Line {
        let key = Key(text: text, size: size, weight: weight.rawValue, color: color)
        if let l = cache[key] { return l }
        if cache.count > 2048 { cache.removeAll() }
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(color)
        let font = NSFont.monospacedSystemFont(ofSize: size, weight: weight)
        let str = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: ns])
        let l = Line(CTLineCreateWithAttributedString(str), font: font)
        cache[key] = l
        return l
    }

    /// Zeichnet die Zeile waagerecht mittig, Oberkante bei `top`.
    static func draw(_ l: Line, in ctx: inout GraphicsContext, centerX: CGFloat, top: CGFloat,
                     scale: CGFloat = 1, clip: CGRect? = nil) {
        ctx.withCGContext { cg in
            cg.saveGState()
            if let clip { cg.clip(to: clip) }
            cg.translateBy(x: centerX - l.width * scale / 2, y: top + l.ascent * scale)
            cg.scaleBy(x: scale, y: -scale)
            cg.textPosition = .zero
            CTLineDraw(l.line, cg)
            cg.restoreGState()
        }
    }
}

// MARK: - Tastenreihe einer Spur (v1.20.14)
//
// Bis v1.20.13 war jede sichtbare Taste eine eigene Ansicht mit Gesten, Popover und Tooltip.
// Zoomen ändert alle Breiten; SwiftUI verwaltete dann je Bild Hunderte Ansichten neu (Messung
// 32 × 64: 54 ms je Zoombild, davon ~85 % Verwaltung, ~10 % Zeichnen). Jetzt zeichnet ein Canvas
// je Spur alle sichtbaren Tasten; Klicks und Ziehen löst `StepGridView` über
// `LaneGeometry.stepIndex` auf, der laufende Step liegt als eigene Taste darüber.

/// Eine Taste in der Reihe: Bild und Lage (x relativ zur Reihe).
struct StepRowCell: Equatable {
    var model: StepFaceModel
    var x: CGFloat
    var width: CGFloat
    /// Quelle eines laufenden Tausch-Ziehens (blass).
    var dimmed = false
    /// Ziel eines laufenden Tausch-Ziehens (weißer Rahmen).
    var targetRing = false
    var learnRing = false
    /// Länge des Pad-Steps oben rechts (lange Steps).
    var lengthLabel: String?
}

/// LED des laufenden Steps über der Tastenreihe (wie `StepFace` mit `isCurrent`).
struct StepPlayheadLED: View {
    let center: CGPoint
    let dimmed: Bool

    var body: some View {
        #if DEBUG
        let _ = BodyRunCounter.shared.count("StepPlayhead")
        #endif
        let c = center
        Canvas { ctx, _ in
            ctx.drawLayer { l in
                l.addFilter(.shadow(color: VintageTheme.amberBright, radius: 8))
                l.fill(Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)), with: .color(.black.opacity(0.6)))
                l.fill(Path(ellipseIn: CGRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 7)),
                       with: .color(VintageTheme.amberBright))
            }
        }
        .opacity(dimmed ? 0.35 : 1)
    }
}

struct StepRowCanvas: View, Equatable {
    let cells: [StepRowCell]
    let height: CGFloat

    var body: some View {
        #if DEBUG
        let _ = BodyRunCounter.shared.count("StepRow")
        #endif
        let cells = self.cells, height = self.height
        Canvas { ctx, _ in
            for c in cells { Self.draw(c, height: height, in: &ctx) }
        }
    }

    static func draw(_ c: StepRowCell, height: CGFloat, in ctx: inout GraphicsContext) {
        ctx.drawLayer { l in
            l.translateBy(x: c.x, y: 0)
            if c.dimmed { l.opacity = 0.35 }
            let size = CGSize(width: c.width, height: height)
            StepFace.draw(c.model, in: &l, size: size)
            if let text = c.lengthLabel {
                let line = StepFaceText.line(text, size: 8, weight: .semibold, color: c.model.accent.opacity(0.85))
                StepFaceText.draw(line, in: &l, centerX: size.width - 5 - line.width / 2, top: 4)
            }
            let rect = CGRect(origin: .zero, size: size)
            if c.learnRing {
                l.stroke(Path(roundedRect: rect, cornerRadius: 5), with: .color(.white.opacity(0.9)), lineWidth: 2)
            }
            if c.targetRing {
                l.stroke(Path(roundedRect: rect, cornerRadius: 6), with: .color(.white.opacity(0.85)), lineWidth: 2)
            }
        }
    }
}

#if DEBUG
/// Das bisherige Bild aus SwiftUI-Ansichten (bis v1.20.10) — nur als Vergleich in Tests.
struct StepFaceReference: View {
    let model: StepFaceModel

    var body: some View {
        let m = model
        ZStack(alignment: .bottom) {
            PlasticKeyBackground(tint: m.isActive ? m.accent : nil, tintStrength: 0.24, cornerRadius: 5,
                                 profile: .step)
            if m.isLongStep {
                RoundedRectangle(cornerRadius: 9)
                    .fill(LinearGradient(colors: [m.accent.opacity(m.isActive ? 0.42 : 0.10),
                                                  m.accent.opacity(m.isActive ? 0.10 : 0.02)],
                                         startPoint: .leading, endPoint: .trailing))
                RoundedRectangle(cornerRadius: 9)
                    .stroke(m.accent.opacity(m.isActive ? 0.7 : 0.3), lineWidth: 1)
            }
            if m.showsSelection {
                RoundedRectangle(cornerRadius: 5).fill(m.background)
                RoundedRectangle(cornerRadius: 5).stroke(m.border, lineWidth: 1.25)
            }
            VStack(spacing: 2) {
                Circle()
                    .fill(m.led)
                    .frame(width: 7, height: 7)
                    .background(Circle().fill(Color.black.opacity(0.6)).frame(width: 10, height: 10))
                    .shadow(color: m.led.opacity(m.ledGlow), radius: m.ledGlowRadius)
                    .padding(.top, 5)
                Text(m.labelText)
                    .font(.system(size: m.noteFontSize, weight: .medium, design: .monospaced))
                    .foregroundColor(m.labelColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let b = m.badge {
                    Text(b.text)
                        .font(.system(size: 7, weight: b.bold ? .bold : .regular, design: .monospaced))
                        .foregroundColor(b.color)
                }
                if m.isActive, let p = m.probability {
                    Text("\(p)%")
                        .font(.system(size: 7, design: .monospaced))
                        .foregroundColor(VintageTheme.textSecondary)
                }
                Spacer(minLength: 0)
                Rectangle()
                    .fill(m.velocityColor)
                    .frame(height: m.velocityBarHeight)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 4)
            }
        }
    }
}
#endif
