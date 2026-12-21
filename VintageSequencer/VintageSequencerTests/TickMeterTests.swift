import Testing
import Foundation
@testable import VintageSequencer

// v1.20.232 — Taktraster der Piano Roll bei wechselnden Taktarten.

@MainActor @Suite struct TickMeterTests {

    private func song(_ scenes: [(Int, Int)]) -> Song {
        Song(scenes: scenes.map { SongScene(pattern: $0.0, bars: $0.1) }, enabled: true, loops: true)
    }

    /// Abschnitte in 4/4 (2 Takte), 7/8 (3 Takte), 4/4 (1 Takt): Taktstriche wie im Arrangement,
    /// dahinter weiter in der Taktart des letzten Abschnitts.
    @Test func barLinesFollowSongSections() {
        let patterns = Pattern.defaultSlots()
        patterns[1].timeSignature = TimeSignature(numerator: 7, denominator: 8)
        let m = TickMeter(song: song([(0, 2), (1, 3), (0, 1)]), patterns: patterns, fallback: .common)
        let layout = ArrangementLayout.build(song: song([(0, 2), (1, 3), (0, 1)]), patterns: patterns, fallbackPattern: 0)
        var expected: [Int] = []
        for sec in layout.sections {
            for b in 0..<sec.bars { expected.append((sec.startPulse + b * sec.pulsesPerBar) * MIDITime.ticksPerPulse) }
        }
        expected.append(layout.totalPulses * MIDITime.ticksPerPulse)
        expected.append((layout.totalPulses + 96) * MIDITime.ticksPerPulse)
        let lines = m.barLines(from: 0, to: expected.last!)
        #expect(lines.map(\.tick) == expected)
        #expect(lines.map(\.bar) == Array(0..<expected.count))
        #expect(m.segment(at: 7680).beatTicks == 480)          // 7/8: Schlag ein Achtel
        #expect(m.bar(at: 7680 + 3360) == 3)
        #expect(m.tick(ofBar: 5) == 7680 + 3 * 3360)
    }

    /// Raster unterhalb eines Takts beginnt an jedem Taktstrich neu; „1/1“ fängt auf Taktstriche.
    @Test func snapRestartsAtEachBar() {
        let m = TickMeter(uniform: TimeSignature(numerator: 7, denominator: 8))   // Takt 3360
        #expect(m.snap(2900, grid: 960) == 2880)
        #expect(m.snap(3300, grid: 960) == 3360)          // nicht 3840: nächster Taktstrich
        #expect(m.snap(3360 + 1000, grid: 960) == 3360 + 960)
        #expect(m.snap(3360 + 1000, grid: 960, nearest: false) == 3360 + 960)
        #expect(m.snap(1700, grid: 3360) == 3360)
        #expect(m.snap(1600, grid: 3360) == 0)
        #expect(m.snap(1234, grid: 0) == 1234)
    }

    /// Ohne Song-Abschnitte gilt die Ersatz-Taktart; gleiche Taktarten werden ein Segment.
    @Test func fallbackAndMerging() {
        let patterns = Pattern.defaultSlots()
        let empty = TickMeter(song: Song(scenes: [], enabled: true, loops: true), patterns: patterns,
                              fallback: TimeSignature(numerator: 3, denominator: 4))
        #expect(empty.segments.count == 1)
        #expect(empty.segments[0].barTicks == 2880)
        let same = TickMeter(song: song([(0, 2), (2, 3)]), patterns: patterns, fallback: .common)
        #expect(same.segments.count == 1)
        #expect(same.tick(ofBar: 4) == 4 * 3840)
    }
}
