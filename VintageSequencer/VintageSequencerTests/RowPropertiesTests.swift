import Testing
import Foundation
@testable import VintageSequencer

// MARK: - Ausgang, Name und Farbe gehören zur Zeile (v1.20.85)

@MainActor @Suite(.serialized) struct RowPropertiesTests {
    func engineWithUndo() -> (SequencerEngine, UndoManager) {
        let engine = SequencerEngine()
        let um = engine.documentUndo; um.groupsByEvent = false
        engine.undoManager = um
        return (engine, um)
    }

    @Test func outputChangesTheWholeRowAndUndoRestoresEachPattern() throws {
        let (engine, um) = engineWithUndo()
        let a = try #require(engine.rack.addChannel(name: "A"))
        let b = try #require(engine.rack.addChannel(name: "B"))
        let row = engine.patterns[0].tracks[0].row
        let mates = engine.tracks(inRow: row)
        #expect(mates.count == engine.patterns.count)
        mates[1].instrumentID = a                       // Pattern B hatte schon etwas anderes
        um.beginUndoGrouping()
        engine.setOutput(of: engine.patterns[0].tracks[0], to: b)
        um.endUndoGrouping()
        #expect(engine.tracks(inRow: row).allSatisfy { $0.instrumentID == b })
        #expect(!engine.patterns[0].tracks.dropFirst().contains { $0.instrumentID == b })   // nur diese Zeile
        um.undo()
        let back = engine.tracks(inRow: row)
        #expect(back[0].instrumentID == nil && back[1].instrumentID == a)
        um.redo()
        #expect(engine.tracks(inRow: row).allSatisfy { $0.instrumentID == b })
    }

    @Test func midiChannelNameAndColorFollowTheRow() {
        let (engine, um) = engineWithUndo()
        let td = engine.patterns[2].tracks[1]
        engine.setMIDIOutput(of: td, channel: 10)
        #expect(engine.tracks(inRow: td.row).allSatisfy { $0.midiChannel == 10 && $0.instrumentID == nil })
        um.beginUndoGrouping(); engine.renameRow(of: td, to: "Drums"); um.endUndoGrouping()
        #expect(engine.tracks(inRow: td.row).allSatisfy { $0.name == "Drums" })
        um.beginUndoGrouping(); engine.setRowColor(of: td, index: 5, custom: "#112233"); um.endUndoGrouping()
        #expect(engine.tracks(inRow: td.row).allSatisfy { $0.colorIndex == 5 && $0.customColor == "#112233" })
        um.undo()
        #expect(engine.tracks(inRow: td.row).allSatisfy { $0.customColor == nil })
        um.undo()
        #expect(!engine.tracks(inRow: td.row).contains { $0.name == "Drums" })
    }

    @Test func aiProjectRowsFollowNamesNotPositions() throws {
        let json = #"{"version":1,"tempo":120,"patterns":[{"tracks":[{"name":"Kick","type":"drums","output":"midi","steps":4,"hits":"x..."},{"name":"Bass","type":"notes","output":"midi","steps":4,"hits":"x..."}]},{"tracks":[{"name":"Bass","type":"notes","output":"midi","steps":4,"hits":"x..."},{"name":"kick","type":"drums","output":"midi","steps":4,"hits":"x.x."},{"name":"Hat","type":"drums","output":"midi","steps":4,"hits":"xxxx"}]}]}"#
        guard case .success(let c) = RecipeCompiler.compile(Data(json.utf8), context: AssistantContext(), target: .newProject) else {
            Issue.record("abgelehnt"); return
        }
        let (a, b) = (c.patterns[0].tracks, c.patterns[1].tracks)
        #expect(a[0].row == b[1].row)                   // Kick/kick
        #expect(a[1].row == b[0].row)                   // Bass
        #expect(!a.contains { $0.row == b[2].row })     // Hat nur in B
    }

    @Test func duplicateNamesInOnePatternGetTheirOwnRows() {
        let p1 = Pattern(name: "A", trackCount: 2), p2 = Pattern(name: "B", trackCount: 2)
        for p in [p1, p2] { p.tracks.forEach { $0.name = "Perc" } }
        Pattern.assignRowsByName([p1, p2])
        #expect(p1.tracks[0].row != p1.tracks[1].row)
        #expect(p1.tracks[0].row == p2.tracks[0].row && p1.tracks[1].row == p2.tracks[1].row)
    }

    @Test func adoptedPatternJoinsRowsByName() throws {
        let engine = SequencerEngine()
        let json = #"{"version":1,"patterns":[{"tracks":[{"name":"Hat","type":"drums","output":"midi","steps":4,"hits":"xxxx"},{"name":"Kick","type":"drums","output":"midi","steps":4,"hits":"x..."}]}]}"#
        for slot in [1, 2] {
            guard case .proposal(let p) = ProjectAssistant.check(answer: json, context: engine.assistantContext(), target: .pattern(slot)) else {
                Issue.record("kein Vorschlag"); return
            }
            #expect(engine.adoptAssistantPattern(p.data, at: slot, fingerprint: p.fingerprint) == .adopted)
        }
        #expect(engine.patterns[1].tracks[1].row == engine.patterns[2].tracks[1].row)   // Kick ↔ Kick
        #expect(engine.patterns[1].tracks[0].row == engine.patterns[2].tracks[0].row)   // Hat ↔ Hat
        engine.setOutput(of: engine.patterns[1].tracks[1], to: try #require(engine.rack.addChannel(name: "Drums")))
        #expect(engine.patterns[2].tracks[1].instrumentID == engine.patterns[1].tracks[1].instrumentID)
        #expect(engine.patterns[2].tracks[0].instrumentID == nil)
    }
}

@MainActor struct RowMatesByNameTests {
    @Test func olderPositionRowsWithDifferentNamesStaySeparate() throws {
        let engine = SequencerEngine()
        let row = engine.patterns[0].tracks[0].row
        let mates = engine.tracks(inRow: row)
        mates[0].name = "Kick"; mates[1].name = "Bass"; mates[2].name = "kick"
        let ch = try #require(engine.rack.addChannel(name: "Drums"))
        engine.setOutput(of: mates[0], to: ch)
        #expect(mates[0].instrumentID == ch && mates[2].instrumentID == ch)
        #expect(mates[1].instrumentID == nil)
    }
}
