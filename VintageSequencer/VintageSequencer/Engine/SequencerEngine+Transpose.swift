import Foundation
import AppKit
import SwiftUI

// MARK: - Transponieren mit zwei Klicks (v1.20.225, Stephan)
//
// Rechtsklick auf eine Step-Spur ▸ Transponieren ▸ Wert: gilt für die markierten Steps, ohne Markierung für alle Steps
// der Spur (dann auch für einen festen Ton der Spur). Ein Undo-Schritt über `ModelCommand.setSteps`/`setFixedNotes`.

extension SequencerEngine {

    /// Angebotene Werte in Halbtönen (Menü).
    static let transposeSteps = [12, 7, 5, 2, 1, -1, -2, -5, -7, -12]

    /// Töne um `semis` verschieben (0…127); `indices` nil = alle Steps samt festem Ton.
    func transposeSteps(_ track: TrackData, indices: [Int]?, by semis: Int, actionName: String) {
        guard semis != 0, track.lane.kind == .step else { return }
        let old = track.lane.steps
        var steps = old
        let all = indices == nil || Set(indices ?? []).isSuperset(of: Set(steps.indices))
        var changed = false
        for i in indices ?? Array(steps.indices) where steps.indices.contains(i) {
            let moved = steps[i].notes.map { max(0, min(127, $0 + semis)) }
            if moved != steps[i].notes { steps[i].notes = moved; changed = true }
        }
        let fixedMoved = all ? track.lane.fixedNotes.map { f in f.map { max(0, min(127, $0 + semis)) } } : nil
        // Ohne wirksame Änderung keine Gruppe (leere Gruppen blieben als wirkungsloser Undo-Schritt, R39-02).
        guard changed || (fixedMoved != nil && fixedMoved != track.lane.fixedNotes) else { return }
        let um = undoManager
        um?.beginUndoGrouping()
        defer { um?.setActionName(actionName); um?.endUndoGrouping() }
        let w = ModelWriter()
        if changed {
            w.apply(.setSteps(trackID: track.id, oldSteps: old, newSteps: steps, actionName: actionName), to: track, undoManager: um)
        }
        if all, let fixed = track.lane.fixedNotes {
            let moved = fixed.map { max(0, min(127, $0 + semis)) }
            if moved != fixed { w.apply(.setFixedNotes(trackID: track.id, old: fixed, new: moved), to: track, undoManager: um) }
        }
    }
}

/// Untermenü „Transponieren“ für Spurmenü und Rechtsklick auf Steps.
struct TransposeMenu: View {
    let track: TrackData
    let indices: [Int]?
    let engine: SequencerEngine
    let s: Str

    var body: some View {
        Button((indices == nil ? s.transposeAllMenu : s.transposeSelectedMenu) + " …") {
            NSMenu.popUpAtMouse {
                .of(SequencerEngine.transposeSteps.map { v in
                    ClosureMenuItem(title: s.transposeValue(v), checked: false) {
                        engine.transposeSteps(track, indices: indices, by: v, actionName: s.undoTranspose)
                    }
                })
            }
        }
    }
}
