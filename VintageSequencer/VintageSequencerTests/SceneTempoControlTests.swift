import Testing
@testable import VintageSequencer

/// Bedienung des Abschnittstempos (v1.20.315): Freischaltung, Tempo „wie vorher“, Anzeige-Karte.
@MainActor struct SceneTempoControlTests {
    private func song() -> Song {
        var b = SongScene(pattern: 0, bars: 1); b.bpm = 90
        return Song(scenes: [SongScene(pattern: 0, bars: 1), b, SongScene(pattern: 0, bars: 1)], enabled: true)
    }

    @Test func sectionTemposAreEnabledUnderTheInternalClock() {
        let e = SequencerEngine()
        #expect(e.sceneTemposEnabled)
        #expect(e.sceneTemposActive == (e.clockMode == .internal))
    }

    @Test func asBeforeIsThePreviousSectionOrTheProjectTempo() {
        let e = SequencerEngine()
        e.setBPM(130)
        let s = song()
        #expect(e.inheritedSceneTempo(0, in: s) == 130)
        #expect(e.inheritedSceneTempo(1, in: s) == 130)
        #expect(e.inheritedSceneTempo(2, in: s) == 90)
    }

    @Test func theDisplayMapFollowsTheSongAndTheSwitch() {
        let e = SequencerEngine()
        e.setBPM(120)
        let s = song()
        let layout = ArrangementLayout.build(song: s, patterns: e.patterns, fallbackPattern: 0)
        let m = e.displayTempoMap(layout, song: s)
        #expect(m?.segments.count == 2)
        #expect(m.map { abs($0.bpm(atPulse: Double(layout.sections[2].startPulse)) - 90) < 1e-9 } == true)
        e.sceneTemposEnabled = false
        #expect(e.displayTempoMap(layout, song: s) == nil)
        e.sceneTemposEnabled = true
        #expect(e.displayTempoMap(layout, song: song().withoutTempi) == nil)
    }
}
