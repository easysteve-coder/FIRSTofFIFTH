import AppKit
import SwiftUI
import Testing
@testable import VintageSequencer

/// Bedienungshilfe der gezeichneten Reihen (v1.20.19, Codex R15-04): je sichtbarer Taste bzw.
/// je Knopf ein Element mit Name und Wert; Aktionen schreiben über die üblichen Wege.
@MainActor
struct LaneAccessibilityTests {

    private func host(_ engine: SequencerEngine, forced: Bool) -> (NSHostingView<AnyView>, NSWindow) {
        let tracks = engine.currentPattern.tracks
        let content = VStack(spacing: 8) {
            ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, td in
                LaneBodyView(track: engine.viewModel(for: td), grid: StepGridCoordinator(),
                             accentColor: VintageTheme.color(forTrack: td.colorIndex),
                             trackIndex: idx, ccLaneDrawMode: .constant(false))
            }
        }
        .frame(width: 700)
        .environment(\.laneAccessibilityForced, forced)
        .environmentObject(engine)
        .environment(\.sequencerEngine, engine)
        .environmentObject(engine.transportState)
        .environmentObject(engine.midiLearnState).environmentObject(engine.stepSelection)
        .environmentObject(engine.playbackDisplay)
        .environmentObject(engine.scrollState)
        .environmentObject(engine.stepWidthState)
        .environmentObject(engine.viewportController)
        .environmentObject(engine.interactionController)
        let host = NSHostingView(rootView: AnyView(content))
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600),
                           styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = host
        host.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
        return (host, win)
    }

    private func pump(_ host: NSView) async {
        for _ in 0..<3 {
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
    }

    private func rendered(forced: Bool) async -> Int {
        let engine = SequencerEngine()
        engine.addTrack(kind: .cc)
        let before = BodyRunCounter.shared.total("LaneA11y")
        let (host, win) = host(engine, forced: forced)
        defer { win.contentView = nil }
        await pump(host)
        return BodyRunCounter.shared.total("LaneA11y") - before
    }

    /// Ohne VoiceOver keine Element-Ansichten (sonst wieder Layout je Zelle beim Scrollen).
    @Test func elementsOnlyWithVoiceOver() async {
        #expect(await rendered(forced: true) > 0)
        #expect(await rendered(forced: false) == 0)
    }

    @Test func stepItemsCarryNumberValueAndSelection() {
        let s = Str("en")
        var on = StepFaceModel(); on.isActive = true; on.noteLabel = "E4"; on.velocity = 90
        var hold = StepFaceModel(); hold.isActive = true; hold.isHold = true
        let cells = [StepRowCell(model: StepFaceModel(), x: 0, width: 40),
                     StepRowCell(model: on, x: 44, width: 40),
                     StepRowCell(model: hold, x: 88, width: 40)]
        let items = LaneA11yItem.steps(cells, first: 8, selected: [9], s: s)
        #expect(items.map(\.id) == [8, 9, 10])
        #expect(items.map(\.label) == ["Step 9", "Step 10", "Step 11"])
        #expect(items.map(\.value) == ["Off", "On, E4, velocity 90", "On, hold"])
        #expect(items.map(\.selected) == [false, true, false])
        #expect(items[1].x == 44 && items[1].width == 40)
        #expect(Str("de").a11yStepValue(active: true, hold: false, note: "C4", velocity: 100) == "An, C4, Anschlag 100")
    }

    @Test func knobItemsCarryValue() {
        let items = LaneA11yItem.knobs([CCKnobCell(x: 0, width: 40, value: 100, label: "1"),
                                        CCKnobCell(x: 44, width: 40, value: 0, label: "2")],
                                       first: 0, s: Str("en"))
        #expect(items.map(\.label) == ["Step 1 value", "Step 2 value"])
        #expect(items.map(\.value) == ["100", "0"])
    }
}
