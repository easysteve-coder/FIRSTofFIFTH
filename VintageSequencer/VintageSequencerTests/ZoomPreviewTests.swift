import SwiftUI
import Foundation
import Testing
@testable import VintageSequencer

@MainActor
struct ZoomPreviewTests {
    @Test func onlyCurrentGestureCanFinish() {
        let p = ZoomPreview()
        let slider = UUID(), pinch = UUID()
        p.begin(slider)
        p.update(slider, value: 42, factor: 0.6, limit: 90)
        #expect(p.limit == 90)
        p.begin(pinch)
        #expect(p.scale == 1 && p.limit == .greatestFiniteMagnitude)
        p.update(pinch, value: 90, factor: 1.5)
        p.update(slider, value: 16, factor: 0.3)
        #expect(p.end(slider) == nil)
        #expect(p.scale == 1.5)
        #expect(p.end(pinch) == 90)
        #expect(p.end(pinch) == nil)
        #expect(p.scale == 1)
    }

    @Test func finalValueWinsEvenWhenReturningToStart() {
        let p = ZoomPreview(), id = UUID()
        p.begin(id)
        #expect(p.end(id) == nil)
        p.begin(id)
        p.update(id, value: 120, factor: 2)
        p.update(id, value: 60, factor: 1)
        p.update(id, value: .nan, factor: .infinity)
        #expect(p.end(id) == 60)
    }

    @Test func shrinkingAtEndKeepsContentInViewport() {
        for (scale, shift): (CGFloat, CGFloat) in [(2.0, 0.0), (0.75, 250.0), (0.1, 600.0)] {
            let actual = ZoomTransform.correction(origin: -500, extent: 1000, start: 100,
                                                  visible: 400, scale: scale)
            #expect(actual == shift)
        }
    }

    @Test func plateauShortcutMatchesSampleEnvelope() {
        for fi in [0, 1, 7, 12] {
            for fo in [0, 1, 9, 12] where fi + fo <= 12 {
                for a in 0..<12 {
                    for b in (a + 1)...12 {
                        let peak = (a..<b).map { RegionWaveform.envelope($0, length: 12, fadeIn: fi, fadeOut: fo) }.max()!
                        #expect(RegionWaveform.maxEnvelope(a, b, length: 12, fadeIn: fi, fadeOut: fo) == peak)
                    }
                }
            }
        }
    }
}

extension ZoomPreviewTests {
    @Test func sliderCommitsOnceAndNeverReplaysAfterPinch() {
        var writes: [Double] = []
        let p = ZoomPreview()
        let input = ZoomSlider(value: Binding(get: { writes.last ?? 5 }, set: { writes.append($0) }),
                               range: 1...8, label: "Zoom", preview: p)
        let slider = ZoomSlider.Control(frame: .zero)
        slider.configure(input)
        slider.begin()
        for v in [5.1, 5.2, 6] {
            slider.doubleValue = v
            slider.changed()
        }
        #expect(writes.isEmpty && p.scale == 2)
        slider.finish()
        slider.finish()
        #expect(writes == [6] && p.scale == 1)
        slider.doubleValue = 7
        slider.changed()
        #expect(writes == [6, 7])
        slider.begin()
        slider.doubleValue = 4
        slider.changed()
        let pinch = UUID()
        p.begin(pinch)
        p.update(pinch, value: 8, factor: 2)
        slider.finish()
        #expect(writes == [6, 7] && p.end(pinch) == 8)
        slider.begin()
        slider.doubleValue = 3
        slider.changed()
        slider.configure(nil)
        slider.finish()
        #expect(writes == [6, 7] && p.scale == 1)
    }
}
