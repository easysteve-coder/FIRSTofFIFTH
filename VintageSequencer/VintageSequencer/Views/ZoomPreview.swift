import SwiftUI

/// AppKit führt den Knopf während des Ziehens lokal. Ein SwiftUI-State je Mauswert
/// würde auch die Transportleiste bzw. den Inspector erneut auslegen. Tastatur und
/// VoiceOver senden normale Aktionen ohne Mausfolge und schreiben sofort.
struct ZoomSlider: NSViewRepresentable {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let label: String
    let preview: ZoomPreview
    var viewport: ViewportController? = nil  // Nur bei Step-Breite, sonst logarithmischer Zoom.

    final class Control: NSSlider {
        private var input: ZoomSlider?
        private let id = UUID()
        private var base: Double?

        override func mouseDown(with event: NSEvent) {
            begin()
            defer { finish() }
            super.mouseDown(with: event)
        }

        func begin() {
            guard let input else { return }
            base = input.value
            input.preview.begin(id)
        }

        @objc func changed() {
            guard let input else { return }
            let next = doubleValue
            guard let base else { input.value = next; return }
            if let viewport = input.viewport {
                let pad = VintageTheme.stepSpacing
                input.preview.update(id, value: next, factor: (next + pad) / (base + pad),
                                     limit: viewport.effectiveMaxOffset(forStepWidth: next))
            } else {
                input.preview.update(id, value: next, factor: exp2(next - base))
            }
        }

        func finish() {
            guard let input, base != nil else { return }
            base = nil
            if let final = input.preview.end(id), final != input.value { input.value = final }
            else { doubleValue = input.value }
        }

        func configure(_ next: ZoomSlider?) {
            if input?.preview !== next?.preview {
                _ = input?.preview.end(id)
                base = nil
            }
            input = next
            guard let next else { return }
            setAccessibilityLabel(next.label)
            minValue = next.range.lowerBound
            maxValue = next.range.upperBound
            if base == nil { doubleValue = next.value }
        }
    }

    func makeNSView(context: Context) -> Control {
        let slider = Control(frame: .zero)
        slider.controlSize = .mini
        slider.isVertical = false
        slider.trackFillColor = NSColor(VintageTheme.textDim)
        slider.isContinuous = true
        slider.target = slider
        slider.action = #selector(Control.changed)
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        slider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return slider
    }

    func updateNSView(_ slider: Control, context: Context) { slider.configure(self) }

    static func dismantleNSView(_ slider: Control, coordinator: ()) { slider.configure(nil) }
}

struct ZoomTransform: ViewModifier {
    @ObservedObject var preview: ZoomPreview
    let box: ArrangementView.FrameBox
    var vertical = false
    @State private var bounds = Bounds()
    private final class Bounds { var frame = CGRect.zero }

    // Beim Verkleinern am rechten/unteren Rand schon in der Vorschau so weit
    // zurückrücken, wie es die ScrollView mit dem fertigen Inhalt tun wird.
    static func correction(origin: CGFloat, extent: CGFloat, start: CGFloat,
                           visible: CGFloat, scale: CGFloat) -> CGFloat {
        guard scale < 1, extent > 0, visible > 0 else { return 0 }
        return max(0, min(start - origin, start + visible - origin - extent * scale))
    }

    func body(content: Content) -> some View {
        let f = bounds.frame
        let v = vertical ? box.vertical : box.horizontal
        let shift = Self.correction(origin: vertical ? f.minY : f.minX, extent: vertical ? f.height : f.width,
                                    start: vertical ? v.minY : v.minX, visible: vertical ? v.height : v.width,
                                    scale: preview.scale)
        let transform = CGAffineTransform(translationX: vertical ? 0 : shift, y: vertical ? shift : 0)
            .scaledBy(x: vertical ? 1 : preview.scale, y: vertical ? preview.scale : 1)
        content.transformEffect(transform)
            .background(FrameReporter { [bounds] in bounds.frame = $0 })
    }
}
