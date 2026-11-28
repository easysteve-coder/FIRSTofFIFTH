import Testing
import Foundation
import Combine
import AppKit
@testable import VintageSequencer

/// v1.20.10: nur sichtbare Inhalte existieren als Views; was vorher aus den gezeichneten Zeilen
/// kam, kommt aus Modell und Reihenfolge.
@MainActor
struct VisibleContentTests {

    // MARK: Step-Ausschnitt

    @Test func stepWindowCoversViewportWithMarginOnChunkBounds() {
        let slot = StepWindow.slot(num: 1, den: 1, stepWidthSize: 46)      // 50 pt je Step
        // Viewport 0…500 → Steps 0…10 sichtbar → Block 0..<24 (zwei Blöcke Rand hinten).
        let a = StepWindow.range(offset: 0, viewport: 500, count: 64, slot: slot)
        #expect(a.lowerBound == 0)
        #expect(a.contains(10))
        #expect(a.lowerBound % StepWindow.chunk == 0 && a.upperBound % StepWindow.chunk == 0)
        // Weit gescrollt: vorne fällt weg, sichtbare Steps bleiben drin.
        let b = StepWindow.range(offset: 2050, viewport: 500, count: 64, slot: slot)
        let firstVisible = Int((2050 - VintageTheme.stepGridLeadingPad) / slot)
        let lastVisible = Int((2550 - VintageTheme.stepGridLeadingPad) / slot)
        #expect(b.lowerBound > 0 && b.lowerBound <= firstVisible - 1)
        #expect(b.upperBound > lastVisible)
        // Kleine Scrollbewegung innerhalb eines Blocks ändert den Ausschnitt nicht.
        #expect(StepWindow.range(offset: 2060, viewport: 500, count: 64, slot: slot) == b)
    }

    @Test func stepWindowEdgeCases() {
        let slot = StepWindow.slot(num: 1, den: 1, stepWidthSize: 46)
        #expect(StepWindow.range(offset: 0, viewport: 500, count: 0, slot: slot) == 0..<0)
        #expect(StepWindow.range(offset: 0, viewport: 0, count: 16, slot: slot) == 0..<16)   // ungemessen: alle
        #expect(StepWindow.range(offset: .nan, viewport: 500, count: 16, slot: slot) == 0..<16)
        #expect(StepWindow.range(offset: -300, viewport: 500, count: 16, slot: slot).lowerBound == 0)
        let past = StepWindow.range(offset: 100_000, viewport: 500, count: 16, slot: slot)
        #expect(past.isEmpty && past.lowerBound <= 16)
    }

    /// Platzhalter + Ausschnitt ergeben genau die Lage wie alle Steps (gleiche Rundung).
    @Test func stepPositionsMatchDistributedWidths() {
        for (num, den, w) in [(1, 1, 46.0), (3, 4, 61.5), (5, 3, 33.3)] {
            let slot = StepWindow.slot(num: num, den: den, stepWidthSize: w)
            var x: CGFloat = 0
            for i in 0..<40 {
                #expect(abs(StepWindow.x(i, slot: slot) - x) < 0.001, "num \(num) den \(den) i \(i)")
                x += VintageTheme.distributedStepWidth(index: i, num: num, den: den, stepWidthSize: w)
                    + VintageTheme.stepSpacing
            }
        }
    }

    /// Codex LH-02: offene Edit-Card bzw. laufender Drag bleibt gebaut.
    @Test func activeCellsStayInTheWindow() {
        #expect(StepWindow.including(16..<40, [3, nil], count: 64) == 3..<40)
        #expect(StepWindow.including(16..<40, [nil, 50], count: 64) == 16..<51)
        #expect(StepWindow.including(10..<10, [12], count: 64) == 12..<13)
        #expect(StepWindow.including(0..<8, [99, -1], count: 64) == 0..<8, "ungültige Indizes ignoriert")
    }

    // MARK: Lane-Topologie aus dem Modell

    @Test func laneShapesComeFromAllTracksNotRenderedRows() {
        let engine = SequencerEngine()
        let tracks = engine.currentPattern.tracks
        tracks[0].lane.stepCount = 48
        tracks.last!.lane.stepCount = 64
        let shapes = LaneShapes.of(engine.currentPattern.tracks)
        #expect(shapes.contains { $0.stepCount == 64 })
        #expect(shapes.contains { $0.stepCount == 48 })
        #expect(Set(shapes.map(\.stepCount)).count == shapes.count, "ohne Duplikate")
        tracks.last!.isCollapsed = true
        #expect(!LaneShapes.of(engine.currentPattern.tracks).contains { $0.stepCount == 64 },
                "eingeklappte Spur zählt wie bisher nicht")
    }

    /// Inhaltsänderung einer (womöglich unsichtbaren) Spur meldet die Engine selbst.
    @Test func engineReportsShapesAfterContentChange() async throws {
        let engine = SequencerEngine()
        engine.viewportController.reportLaneViewport(LaneViewport(minX: 0, width: 800))
        let lane = engine.currentPattern.tracks.last!.lane
        lane.stepCount = 77
        lane.changed.send()          // wie der Schreibweg (ModelWriter)
        var waited = 0
        while !engine.viewportController.laneMetrics.shapes.contains(where: { $0.stepCount == 77 }), waited < 40 {
            try await Task.sleep(nanoseconds: 10_000_000); waited += 1
        }
        #expect(engine.viewportController.laneMetrics.shapes.contains { $0.stepCount == 77 })
    }

    // MARK: Ziehen ohne Rahmen unsichtbarer Zeilen

    @Test func dragTargetsRowsAboveAndBelowTheVisibleOnes() {
        let ids = (0..<6).map { _ in UUID() }
        let d = TrackDragState()
        // Sichtbar sind nur Zeile 2…4 (100 pt hoch, Abstand 8).
        for i in 2...4 { d.frames[ids[i]] = CGRect(x: 0, y: CGFloat(i - 2) * 108, width: 500, height: 100) }
        // Zeile 3 nach ganz oben in den sichtbaren Bereich ziehen: Zeilen 0, 1 liegen darüber.
        d.update(id: ids[3], order: ids, y: -20, translation: -120)
        let move = d.finish()
        #expect(move?.from == 3)
        #expect(move?.to == 2, "unsichtbare Zeilen 0, 1 zählen als oberhalb")
    }

    /// Codex LH-03: einmal gemessene Zeilenhöhen bleiben bekannt, auch wenn die Zeile nicht mehr
    /// gebaut ist; nie gebaute Zeilen werden geschätzt.
    @Test func dragUsesRememberedHeightsOfRowsScrolledAway() {
        let ids = (0..<4).map { _ in UUID() }
        let d = TrackDragState()
        d.estimatedHeight = { _ in 999 }
        d.frames = [ids[0]: CGRect(x: 0, y: 0, width: 10, height: 30),     // eingeklappt
                    ids[1]: CGRect(x: 0, y: 38, width: 10, height: 100)]
        // Zeile 0 scrollt weg; nur 1…3 sind gebaut.
        d.frames = [ids[1]: CGRect(x: 0, y: 0, width: 10, height: 100),
                    ids[2]: CGRect(x: 0, y: 108, width: 10, height: 100),
                    ids[3]: CGRect(x: 0, y: 216, width: 10, height: 100)]
        #expect(d.height(of: ids[0]) == 30, "weggescrollt: zuletzt gemessene Höhe")
        #expect(d.height(of: ids[2]) == 100)
        d.frames = [:]
        #expect(d.height(of: ids[3]) == 100, "bleibt bekannt")
        #expect(d.height(of: UUID()) == 999, "nie gebaut: Schätzung")
    }
}

/// Positionsanzeige als Text (Ebenen-Anzeige liest denselben Wert).
struct PositionTextTests {
    @Test func barsAndTimeFieldsAndPatternLine() {
        var st = HostSync.State(tempo: 120, beat: 4.5, moving: true)
        st.seconds = 61.25
        st.pattern = 0
        st.nextPattern = -1
        let s = Str("en")
        let bars = PositionText.make(st, showsTime: false, s: s, currentPattern: 0, queuedPattern: nil)
        #expect(bars.fields.count == 4 && bars.legends.count == 4 && bars.separators == [".", ".", "."])
        #expect(bars.pattern == Pattern.slotNames[0])
        #expect(bars.patternNextIsLegend)
        let time = PositionText.make(st, showsTime: true, s: s, currentPattern: 0, queuedPattern: nil)
        #expect(time.fields == ["0", "01", "01", "250"])
        #expect(time.separators == [":", ":", "."])
        // Im Stillstand: vorgemerktes Pattern als zweite Zeile.
        st.moving = false
        let queued = PositionText.make(st, showsTime: false, s: s, currentPattern: 0, queuedPattern: 2)
        #expect(!queued.patternNextIsLegend)
        #expect(queued.patternNext.contains(Pattern.slotNames[2]))
    }

    /// Codex LH-04: Takt ab 1000 passt ins Feld (4 Stellen).
    @Test func largeBarNumbers() {
        var st = HostSync.State(tempo: 120, beat: 4000, moving: true)
        st.bar = 999
        st.barStart = 3996
        let t = PositionText.make(st, showsTime: false, s: Str("en"), currentPattern: 0, queuedPattern: nil)
        #expect(t.fields[0].trimmingCharacters(in: .whitespaces) == "1000")
        #expect(t.fields[0].count <= 4)
    }
}
