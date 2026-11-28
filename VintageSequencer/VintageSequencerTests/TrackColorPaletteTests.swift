import AppKit
import Testing
@testable import VintageSequencer

/// Farbfeld-Fenster für die Spurfarbe (v1.20.28): Klick setzt die Farbe mit Undo und schließt.
@MainActor
struct TrackColorPaletteTests {
    @Test func pickSetsColorWithUndoAndCloses() throws {
        let td = TrackData(name: "Loop", lane: LaneData(stepCount: 4))
        td.colorIndex = 0; td.customColor = "#112233"
        let um = DocumentUndoManager()
        let palette = TrackColorPalette.shared
        palette.open(for: td, undoManager: um, s: Str("de"))
        #expect(palette._isOpen)
        let pick = try #require(palette._pick)
        pick(5)
        #expect(td.colorIndex == 5 && td.customColor == nil)
        #expect(!palette._isOpen)
        um.undo()
        #expect(td.colorIndex == 0 && td.customColor == "#112233")
        palette.open(for: td, undoManager: um, s: Str("de"))
        palette._pick?(-1)                                     // Esc: nur schließen
        #expect(!palette._isOpen && td.colorIndex == 0)
    }
}
