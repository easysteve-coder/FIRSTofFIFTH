import Testing
@testable import VintageSequencer

/// Ausschnitt der linearen Spuren in der Pattern-Ansicht (v1.20.318).
@MainActor struct LinearPatternRowsTests {
    private func layout() -> ArrangementLayout {
        let e = SequencerEngine()
        let song = Song(scenes: [SongScene(pattern: 0, bars: 2), SongScene(pattern: 0, bars: 4), SongScene(pattern: 0, bars: 1)],
                        enabled: true)
        return ArrangementLayout.build(song: song, patterns: e.patterns, fallbackPattern: 0)
    }

    @Test func windowFollowsThePlayingSection() throws {
        let l = layout()
        let w = try #require(PatternSectionWindow.current(l, playingScene: 1, startBar: 0))
        #expect(w.start == l.sections[1].startPulse && w.pulses == l.sections[1].pulses)
    }

    @Test func stoppedWindowIsTheSectionAtTheStartPosition() throws {
        let l = layout()
        // Takt 3 (0-basiert 3) liegt im zweiten Abschnitt (Takte 2…5).
        let w = try #require(PatternSectionWindow.current(l, playingScene: nil, startBar: 3))
        #expect(w.start == l.sections[1].startPulse)
        // Startposition hinter dem Stück: erster Abschnitt.
        let far = try #require(PatternSectionWindow.current(l, playingScene: nil, startBar: 99))
        #expect(far.start == l.sections[0].startPulse)
    }

    @Test func noSongNoWindowAndFractions() {
        let e = SequencerEngine()
        let empty = ArrangementLayout.build(song: Song(), patterns: e.patterns, fallbackPattern: 0)
        #expect(PatternSectionWindow.current(empty, playingScene: nil, startBar: 0) == nil)
        let w = PatternSectionWindow(start: 100, pulses: 200)
        #expect(w.fraction(100) == 0 && w.fraction(200) == 0.5 && w.fraction(300) == 1)
    }
}
