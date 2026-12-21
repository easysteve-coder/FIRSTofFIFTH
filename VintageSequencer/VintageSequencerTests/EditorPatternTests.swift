import Testing
import Foundation
@testable import VintageSequencer

/// Plan A1 (v1.20.363): gezeigtes Pattern im Editor getrennt vom spielenden.
@MainActor @Suite(.serialized) struct EditorPatternTests {

    private func engine() -> SequencerEngine {
        let e = SequencerEngine()
        // Pattern B mit eigenen Zeilen, damit Spurbefehle nach Index unterscheidbar sind.
        e.patterns[1].tracks = (0..<3).map { TrackData(name: "B\($0)") }
        return e
    }

    @Test func showingAPatternLeavesPlaybackAlone() {
        let e = engine()
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1)], enabled: true))
        #expect(e.editorFollowsPlayback)
        e.showPattern(1)
        #expect(e.currentPatternIndex == 0)
        #expect(e.editedPatternIndex == 1 && !e.editorFollowsPlayback)
        #expect(e.editedPattern === e.patterns[1])
    }

    @Test func editorFollowsWhileItShowsThePlayingPattern() {
        let e = engine()
        e.switchPattern(2)
        #expect(e.currentPatternIndex == 2 && e.editedPatternIndex == 2)
        e.showPattern(1)
        e.switchPattern(3)          // Patternwahl ohne Song: Editor zeigt wieder, was spielt, und folgt
        #expect(e.currentPatternIndex == 3 && e.editedPatternIndex == 3)
    }

    @Test func trackCommandsByIndexUseTheShownPattern() {
        let e = engine()
        e.showPattern(1)
        let rowB0 = e.patterns[1].tracks[0].row
        #expect(e.row(at: 0) == rowB0)
        let before = e.patterns[1].tracks.count
        e.insertTrack(after: 0)
        #expect(e.patterns[1].tracks.count == before + 1)
        #expect(e.patterns[1].tracks[0].row == rowB0, "Einfügen hinter der gezeigten Zeile")
    }

    @Test func recordingOnlyInThePlayingPattern() throws {
        let e = engine()
        let b = try #require(e.addTrack(kind: .midi).first { $0.pattern === e.patterns[1] }?.track)
        e.showPattern(1)
        e.stepSelection.laneFocus.set(b.id)
        defer { e.stepSelection.laneFocus.set(nil) }
        e.toggleRecordingForFocus()
        #expect(e.midiRecorder.armedTrackID == nil)
        #expect(e.transportState.transportHint == e.strings.recordOnlyPlayingPattern)
    }

    @Test func newProjectShowsThePlayingPattern() {
        let e = engine()
        e.showPattern(1)
        e.newProject()
        #expect(e.editedPatternIndex == e.currentPatternIndex)
    }

    /// Codex 96-1: eine abgelehnte Spur beendet die laufende Aufnahme nicht.
    @Test func refusedTrackKeepsTheArmedOne() throws {
        let e = engine()
        let set = e.addTrack(kind: .midi)
        let a = try #require(set.first { $0.pattern === e.patterns[0] }?.track)
        let b = try #require(set.first { $0.pattern === e.patterns[1] }?.track)
        e.midiRecorder.toggle(a.id, actionName: "R", regionName: "R")
        defer { e.midiRecorder.disarm() }
        #expect(e.midiRecorder.armedTrackID == a.id)
        e.showPattern(1)
        e.midiRecorder.toggle(b.id, actionName: "R", regionName: "R")
        #expect(e.midiRecorder.armedTrackID == a.id)
    }

    /// Codex 96-3: im Song nimmt die Spur auf, die der Abschnitt tatsächlich spielt — auch aus einem anderen Pattern.
    @Test func songRecordsTheTrackThatPlays() throws {
        let e = engine()
        let set = e.addTrack(kind: .midi)
        let a = try #require(set.first { $0.pattern === e.patterns[0] }?.track)
        let b = try #require(set.first { $0.pattern === e.patterns[1] }?.track)
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1, rows: [SongRowCell(row: a.row, pattern: 1)])], enabled: true))
        #expect(e.recordableTrack(b.id) != nil)
        #expect(e.recordableTrack(a.id) == nil)
    }

    /// Codex 96-6: eine ausdrückliche Wahl beim Einsetzen zeigt das Ziel.
    @Test func installWithSelectShowsTheSlot() {
        let e = engine()
        e.showPattern(1)
        #expect(e.installPattern(Pattern(name: "X", trackCount: 1), at: 2, select: true))
        #expect(e.currentPatternIndex == 2 && e.editedPatternIndex == 2)
    }

    // MARK: Plan A3 — Play folgt dem Fokus

    private func songEngine() -> SequencerEngine {
        let e = engine()
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 2, bars: 1)], enabled: true))
        return e
    }

    @Test func focusChoosesSongOrShownPatternWithoutUndo() {
        let e = songEngine()
        let um = UndoManager()
        e.undoManager = um
        e.showPattern(1)
        e.workspaceState.focus(.editor)
        #expect(!e.song.enabled, "Editor-Fokus: Pattern-Schleife")
        #expect(e.currentPatternIndex == 1, "spielt das gezeigte Pattern")
        e.workspaceState.focus(.arrangement)
        #expect(e.song.enabled && e.song.isActive)
        #expect(!um.canUndo, "Fokus ist kein Bearbeitungsschritt")
    }

    @Test func contentChangesAndUndoKeepTheMode() {
        let e = songEngine()
        let um = UndoManager()
        e.undoManager = um
        var s = e.song
        s.scenes[0].bars = 2
        e.setSongUndoable(s, actionName: "T")
        e.workspaceState.focus(.editor)
        #expect(!e.song.enabled)
        um.undo()
        #expect(e.song.scenes[0].bars == 1)
        #expect(!e.song.enabled, "Undo schaltet den Modus nicht zurück")
        var t = e.song
        t.enabled = true
        e.setSongUndoable(t, actionName: "T")
        #expect(!e.song.enabled, "Inhaltsänderungen schalten den Modus nicht")
    }

    @Test func focusDuringPlaybackWaitsForTheStop() async throws {
        let e = songEngine()
        e.setClockMode(.external)
        e.play()
        let gap: UInt64 = 20_000_000
        let t0 = mach_absolute_time() + 5_000_000_000
        for p in 0..<10 { e._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        e.workspaceState.focus(.editor)
        #expect(e.song.enabled, "im Lauf kein Umschalten")
        e.stop()
        try await waitUntil(5) { !e.song.enabled }
        #expect(!e.song.enabled, "ab dem Stoppabschluss")
        e.setClockMode(.internal)
    }

    @Test func loadingTakesFocusFromTheSavedMode() throws {
        let e = songEngine()
        e.workspaceState.focus(.editor)
        let data = try #require(e.saveData())
        let other = SequencerEngine()
        #expect(other.loadData(data))
        #expect(other.workspaceState.focus == .editor && !other.song.enabled)
        e.workspaceState.focus(.arrangement)
        #expect(other.loadData(try #require(e.saveData())))
        #expect(other.workspaceState.focus == .arrangement && other.song.enabled)
    }

    // MARK: Plan A5 — Mitlauf

    /// Song A→C läuft; der Editor zeigt F. Mit Fokus im Arrangement holt der Wechsel nach C den Editor zurück, mit Fokus
    /// im Editor bleibt F.
    @Test(arguments: [true, false])
    func catchFollowsTheSongOnlyWithArrangementFocus(arrangementFocus: Bool) async throws {
        let e = songEngine()
        let oldCatch = e.catchEnabled
        e.catchEnabled = true
        defer { e.catchEnabled = oldCatch }
        e.workspaceState.setFocusQuietly(arrangementFocus ? .arrangement : .editor)
        e.setClockMode(.external)
        e.play()
        defer { e.stop(); e.setClockMode(.internal) }
        e.showPattern(5)
        let gap: UInt64 = 20_000_000
        let t0 = mach_absolute_time() + 5_000_000_000
        for p in 0..<(96 + 20) {
            e._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap)
            if p % 24 == 23 { e.publishSnapshot() }
        }
        try await waitUntil(5) { e.currentPatternIndex == 2 }
        #expect(e.currentPatternIndex == 2, "Song ist in Abschnitt 2")
        #expect(e.editedPatternIndex == (arrangementFocus ? 2 : 5))
    }

    // MARK: Nachbesserung Codex 98

    /// 98-4: Song A→C, Editor zeigt A (gleich dem spielenden) und hat den Fokus: der Wechsel nach C nimmt ihn nicht mit.
    @Test func editorFocusKeepsTheEditedPatternAcrossSections() async throws {
        let e = songEngine()
        let oldCatch = e.catchEnabled
        e.catchEnabled = true
        defer { e.catchEnabled = oldCatch }
        e.setClockMode(.external)
        e.play()
        defer { e.stop(); e.setClockMode(.internal) }
        e.workspaceState.focus(.editor)          // im Lauf: Modus erst ab Stopp, Bearbeitung bleibt bei A
        #expect(e.editedPatternIndex == 0 && e.currentPatternIndex == 0)
        let gap: UInt64 = 20_000_000
        let t0 = mach_absolute_time() + 5_000_000_000
        for p in 0..<(96 + 20) {
            e._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap)
            if p % 24 == 23 { e.publishSnapshot() }
        }
        try await waitUntil(5) { e.currentPatternIndex == 2 }
        #expect(e.currentPatternIndex == 2)
        #expect(e.editedPatternIndex == 0, "Editor bleibt beim bearbeiteten Pattern")
    }

    /// 98-7: im Lauf gewählter Fokus gilt beim Speichern als letzter Modus.
    @Test func savingDuringPlaybackKeepsThePendingFocus() throws {
        let e = songEngine()
        e.setClockMode(.external)
        e.play()
        defer { e.stop(); e.setClockMode(.internal) }
        e.workspaceState.focus(.editor)
        #expect(e.song.enabled, "läuft noch im Song")
        let other = SequencerEngine()
        #expect(other.loadData(try #require(e.saveData())))
        #expect(!other.song.enabled && other.workspaceState.focus == .editor)
    }

    /// 98-8: Kaltstart wie „Neu“.
    @Test func coldStartIsSongMode() {
        let e = SequencerEngine()
        #expect(e.workspaceState.focus == .arrangement && e.song.enabled)
    }

    /// Codex 99: zwischengespeicherte Spurmenge des Songs folgt Songänderungen.
    @Test func songTrackCacheFollowsSongChanges() {
        let e = songEngine()
        let t = e.patterns[0].tracks[0]
        #expect(e.recordableTrack(t.id) === t)
        var s = e.song
        s.scenes = [SongScene(pattern: 2, bars: 1)]
        e.setSongUndoable(s, actionName: "T")
        #expect(e.recordableTrack(t.id) == nil, "A spielt nicht mehr")
        #expect(e.recordableTrack(e.patterns[2].tracks[0].id) != nil)
    }

    /// Codex 100: gleiche Spur-IDs, vertauschte Zeilen (wie nach dem Laden einer anderen Datei) bauen die Spurmenge neu.
    @Test func songTrackCacheFollowsRowSwap() throws {
        let e = engine()
        let x = e.patterns[0].tracks[0], y = e.patterns[0].tracks[1]
        let silent = SongRowCell(row: x.row, pattern: -1)
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1, rows: [silent])], enabled: true))
        #expect(e.recordableTrack(x.id) == nil && e.recordableTrack(y.id) === y)
        let rx = x.row
        x.row = y.row; y.row = rx
        #expect(e.recordableTrack(x.id) === x && e.recordableTrack(y.id) == nil)
    }
}
