import Testing
import Foundation
@testable import VintageSequencer

/// v1.20.476 (Stephan): Liegt lineares Material auf der Zeitachse, spielt Play immer das Stück, auch mit Fokus im Editor.
@MainActor @Suite(.serialized) struct LinearPlayModeTests {
    @Test func linearContentForcesSongInEditorFocus() async throws {
        let e = SequencerEngine()
        e.undoManager = nil
        e._installArrangement(ArrangementModel())
        e.workspaceState.focus(.editor)
        try await waitUntil(2) { !e.song.enabled }
        #expect(!e.hasLinearContent)

        guard let tr = e.addLinearMIDITrackUndoable(actionName: "x"),
              let id = e.addLinearMIDIRegion(tr.id, atTick: 0, lengthTicks: 7680, actionName: "r") else {
            Issue.record("Spur oder Region fehlt"); return
        }
        #expect(e.hasLinearContent)
        e.timelineInputsChanged()
        try await waitUntil(2) { e.song.enabled }
        #expect(e.workspaceState.focus == .editor)            // Fokus bleibt, nur die Wiedergabe spielt das Stück
        // Ohne Pattern-Clip läuft das aktuelle Pattern über das ganze Stück mit (v1.20.480).
        // Ohne Loop-Spur kein gedachter Clip (lineares Stück ohne ungefragte Steps).
        #expect(e.arrangementModel?.clips.isEmpty == true)
        #expect(!e.playSong.scenes.contains { $0.pattern == e.currentPatternIndex })
        _ = e.addAudioLoopTrack()
        e.timelineInputsChanged()
        #expect(e.playSong.scenes.contains { $0.pattern == e.currentPatternIndex })

        // Ein erneuter Klick in den Editor schaltet nicht zurück auf die Pattern-Schleife.
        e.focusDidChange(to: .editor)
        #expect(e.song.enabled)

        // Ohne lineares Material wieder wie bisher: Editorfokus spielt die Schleife.
        _ = e.removeLinearMIDIRegions(tr.id, regions: [id], actionName: "d")
        e.timelineInputsChanged()
        try await waitUntil(2) { !e.song.enabled }
    }
}
