import Testing
import Foundation
@testable import VintageSequencer

// v1.19.0 — Rasterlinien folgen langen Steps (Stephan: „wenn ich 5/4 als Takt wähle, sollten
// auch 4 5er Takte markiert sein und nicht 5 4er Takte").
struct BeatLinesTests {

    private func lane(num: Int, den: Int = 1, steps: Int = 20) -> LaneData {
        var l = LaneData(stepCount: steps)
        l.stepLengthNumerator = num; l.stepLengthDenominator = den
        return l
    }

    /// 5/4 mit Vierteln als Steps: Linie an jedem Step, Taktstrich alle 5 Steps.
    @Test func quarterStepsIn5_4MarkBarsOfFive() {
        let meter = TimeSignature(numerator: 5, denominator: 4)
        let lines = StepBeatLinesView.longStepLines(lane(num: 4), meter: meter, slots: 20)
        #expect(lines.map(\.slot) == (0...20).map(Double.init))
        #expect(lines.filter(\.bar).map(\.slot) == [0, 5, 10, 15, 20])
    }

    /// 4/4 mit Halben: Taktstrich alle 2 Steps.
    @Test func halfStepsIn4_4() {
        let lines = StepBeatLinesView.longStepLines(lane(num: 8), meter: .common, slots: 8)
        #expect(lines.filter(\.bar).map(\.slot) == [0, 2, 4, 6, 8])
    }

    /// 7/8 als 3+4 mit Achtel-Gruppen-Steps: Linien nur an Gruppengrenzen.
    @Test func groupedMeterUsesGroupEdges() {
        let meter = TimeSignature(numerator: 7, denominator: 8, grouping: [3, 4])
        // Punktierte Viertel (3 Achtel = 6 Sechzehntel): Grenzen bei 0, 6, 12, 18 …
        let lines = StepBeatLinesView.longStepLines(lane(num: 6), meter: meter, slots: 7)
        // Takt = 14 Sechzehntel, Gruppen bei 0 und 6: nur t = 0 (Takt) und t = 6 liegen darauf.
        #expect(lines.map(\.slot).prefix(2) == [0, 1])
        #expect(lines.first?.bar == true)
    }

    /// Steplänge „Gruppe": jeder Step eine Gruppe, Taktstrich nach jeder vollen Gruppenfolge.
    @Test func groupStepsMarkEachGroupAndBar() {
        let meter = TimeSignature(numerator: 7, denominator: 8, grouping: [3, 4])
        var l = lane(num: 6); l.stepGroup = true
        let lines = StepBeatLinesView.longStepLines(l, meter: meter, slots: 6)
        let w = l.displayNumerator
        #expect(lines.map(\.slot) == stride(from: 0, through: 6, by: w).map(Double.init))
        #expect(lines.filter(\.bar).map(\.slot) == stride(from: 0, through: 6, by: 2 * w).map(Double.init))
    }

    /// Breite 1:1 und halb (v1.20.23): Takt-Steps liegen zeitgetreu bzw. halb so breit.
    @Test func timeTrueAndHalfWidthLines() {
        var l = lane(num: 16, steps: 4)
        l.stepWidth = LaneData.timeTrueWidth
        #expect(StepBeatLinesView.longStepLines(l, meter: .common, slots: 48).map(\.slot) == [0, 16, 32, 48])
        l.stepWidth = LaneData.halfWidth
        #expect(StepBeatLinesView.longStepLines(l, meter: .common, slots: 24).map(\.slot) == [0, 8, 16, 24])
    }
}
