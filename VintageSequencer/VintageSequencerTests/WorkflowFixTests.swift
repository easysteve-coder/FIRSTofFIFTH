import Testing
import Foundation
@testable import VintageSequencer

/// Bedienungs-Nachbesserungen nach dem Durchspielen der Workflows (v1.20.480).
@MainActor @Suite(.serialized) struct WorkflowFixTests {
    @Test func patternRenameIsUndoable() {
        let e = SequencerEngine()
        let um = DocumentUndoManager(); um.groupsByEvent = false; e.undoManager = um
        let old = e.patterns[1].name
        um.beginUndoGrouping(); e.renamePatternUndoable(1, to: "  Refrain  ", actionName: "r"); um.endUndoGrouping()
        #expect(e.patterns[1].name == "Refrain")
        um.undo()
        #expect(e.patterns[1].name == old)
        um.redo()
        #expect(e.patterns[1].name == "Refrain")
        um.beginUndoGrouping(); e.renamePatternUndoable(1, to: "", actionName: "r"); um.endUndoGrouping()
        #expect(e.patterns[1].name == Pattern.slotNames[1], "leerer Name: Buchstabe")
    }

    @Test func bounceNamesTheReason() {
        let e = SequencerEngine()
        e._installArrangement(ArrangementModel())
        #expect(e.bounceBlocker(e.strings) != nil)
    }
}
