import Testing
import Foundation
@testable import VintageSequencer

// Eigene Taktart je Abschnitt (L2b, v1.20.337/338): nur im Stillstand, auch über Undo/Redo (Codex R77-02); ein Umbau, der
// die Taktart des laufenden Abschnitts ändert, hält an (R77-03).

@MainActor @Suite(.serialized) struct SectionMeterTests {
    static let seven = TimeSignature(numerator: 7, denominator: 8)

    private func song(_ meters: [TimeSignature?]) -> Song {
        Song(scenes: meters.map { SongScene(pattern: 0, bars: 1, meter: $0) }, enabled: true, loops: true)
    }
    private func grouped(_ um: UndoManager, _ body: () -> Void) { um.beginUndoGrouping(); body(); um.endUndoGrouping() }

    @Test func meterChoiceWhilePlayingChangesNothing() {
        let engine = SequencerEngine()
        engine.replaceSong(song([nil, nil]))
        engine.play()
        defer { engine.stop() }
        var s = engine.song
        s.scenes[0].meter = Self.seven
        engine.setSongUndoable(s, actionName: "M")
        #expect(engine.song.scenes[0].meter == nil)
        #expect(engine.transportState.transportHint == engine.strings.songMeterStopped)
    }

    @Test func undoOfAMeterChoiceStopsFirst() {
        let engine = SequencerEngine()
        let um = engine.documentUndo; um.groupsByEvent = false
        engine.undoManager = um
        engine.replaceSong(song([nil, nil]))
        var s = engine.song
        s.scenes[0].meter = Self.seven
        grouped(um) { engine.setSongUndoable(s, actionName: "M") }
        #expect(engine.song.scenes[0].meter == Self.seven)
        engine.play()
        um.undo()
        #expect(!engine.isPlaying, "Undo der Taktart hält zuerst an")
        #expect(engine.song.scenes[0].meter == nil)
        engine.stop()
    }

    @Test func removingTheRunningSectionWithAnotherMeterStops() {
        let engine = SequencerEngine()
        engine.replaceSong(song([Self.seven, nil]))
        engine.play()
        #expect(engine.isPlaying)
        var s = engine.song
        s.scenes.removeFirst()
        engine.setSongUndoable(s, actionName: "D")
        #expect(engine.isPlaying && engine.song.scenes.count == 2, "Zeitänderung im Lauf abgelehnt (Codex 79)")
        #expect(engine.transportState.transportHint == engine.strings.songTimeStopped)
        engine.stop()
        engine.setSongUndoable(s, actionName: "D")
        #expect(engine.song.scenes.count == 1, "im Stillstand geht es")
    }

    /// R77-04: dieselbe Spur, einmal im Abschnittsraster (geerbt 4/4), einmal mit eigener Abschnittstaktart im Raster
    /// ihres 3/4-Patterns: zwei Clips, kein Weiterlauf über die Grenze.
    @Test func rasterChangeSplitsTheClip() {
        let patterns = Pattern.defaultSlots()
        patterns[1].timeSignature = TimeSignature(numerator: 3, denominator: 4)
        let row0 = patterns[0].tracks[0].row
        let cell = SongRowCell(row: row0, pattern: 1, phase: nil)
        let s = Song(scenes: [SongScene(pattern: 0, bars: 1, rows: [cell]),
                              SongScene(pattern: 0, bars: 1, rows: [cell], meter: .common)], enabled: true)
        let layout = ArrangementLayout.build(song: s, patterns: patterns, fallbackPattern: 0)
        #expect(layout.clips.filter { $0.row == row0 }.count == 2)
        let plan = TimelinePlan(Timeline(song: s, patterns: patterns), patterns: patterns)
        #expect(plan.cells(1, after: 0).first { $0.row == row0 }?.continues == false)
        #expect(plan.segments[1].cells.first { $0.row == row0 }?.raster == patterns[1].timeSignature)
    }

    /// Undo einer Zeitänderung in einem solchen Song hält zuerst an (Transportvertrag, Codex R79-03).
    @Test func undoOfADuplicatedSceneStopsFirst() {
        let engine = SequencerEngine()
        let um = engine.documentUndo; um.groupsByEvent = false
        engine.undoManager = um
        engine.replaceSong(song([Self.seven]))
        var s = engine.song
        s.scenes.append(SongScene(pattern: 0, bars: 1))
        grouped(um) { engine.setSongUndoable(s, actionName: "Dup") }
        #expect(engine.song.scenes.count == 2)
        engine.play()
        um.undo()
        #expect(!engine.isPlaying && engine.song.scenes.count == 1)
        engine.stop()
    }

    /// Loop-Aufnahme nur, wenn alle Abschnitte in der Taktart des Patterns zählen (Codex R79-04).
    @Test func loopRecordingNeedsOneMeter() {
        let engine = SequencerEngine()
        engine.patterns[1].timeSignature = TimeSignature(numerator: 3, denominator: 4)
        #expect(engine.loopRecordingFits(Song(scenes: [SongScene(pattern: 0, bars: 2)], enabled: true)))
        #expect(!engine.loopRecordingFits(Song(scenes: [SongScene(pattern: 0, bars: 2), SongScene(pattern: 1, bars: 2)],
                                               enabled: true)))
        #expect(engine.loopRecordingFits(Song(scenes: [SongScene(pattern: 1, bars: 2)], enabled: false)), "Song aus")
    }

    /// R80-03: der Abschnitts-Editor sperrt die Zeit im Lauf eines Songs mit eigener Abschnittstaktart.
    @Test func editorLocksTimeWhileRunning() {
        let engine = SequencerEngine()
        engine.replaceSong(song([Self.seven]))
        #expect(!( !engine.canChangeMeter && engine.hasOwnSectionMeter(engine.song)))
        engine.play()
        #expect(!engine.canChangeMeter && engine.hasOwnSectionMeter(engine.song))
        engine.stop()
    }

    @Test func ownMeterIsRecognised() {
        let engine = SequencerEngine()
        #expect(!engine.hasOwnSectionMeter(song([nil, nil])))
        #expect(engine.hasOwnSectionMeter(song([nil, .common])), "auch gleiche Taktart: Raster der Quellpatterns (R78-07)")
        #expect(engine.hasOwnSectionMeter(song([nil, Self.seven])))
    }

    /// Codex 78/79: in einem Song mit eigener Abschnittstaktart ändert sich die Zeit nur im Stillstand.
    @Test func timeChangesInAnOwnMeterSongStop() {
        for change in 0..<3 {
            let engine = SequencerEngine()
            engine.replaceSong(song([Self.seven, nil, nil]))
            engine.play()
            #expect(engine.isPlaying)
            var s = engine.song
            switch change {
            case 0: s.scenes = []                             // alle Abschnitte gelöscht (Plan A3: statt „Song aus“)
            case 1: s.scenes.removeLast()                      // Löschen hinter dem laufenden Abschnitt
            default: s.scenes[2].bars = 2                      // Länge
            }
            let before = engine.song
            engine.setSongUndoable(s, actionName: "X")
            #expect(engine.isPlaying && engine.song == before, "Änderung \(change)")
            #expect(engine.transportState.transportHint == engine.strings.songTimeStopped)
            engine.stop()
        }
        // Ohne eigene Taktart läuft ein Umbau hinter dem laufenden Abschnitt weiter (wie bisher).
        let engine = SequencerEngine()
        engine.replaceSong(song([nil, nil, nil]))
        engine.play()
        var s = engine.song
        s.scenes[2].bars = 2
        engine.setSongUndoable(s, actionName: "X")
        #expect(engine.isPlaying)
        engine.stop()
    }
}
