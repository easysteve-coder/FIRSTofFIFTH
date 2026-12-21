import Foundation

// MARK: - Pattern-Kacheln (Plan A4, v1.20.369)
//
// Die zeilenbezogenen Regions- und Clipbefehle (L5a/R1d) sind mit der Umschaltung auf das Arrangement entfallen
// (Codex 118 §.405, v1.20.428): Clips ändern sich nur noch über `applyArrangementEdit`.

extension SequencerEngine {
    /// Pattern hat Inhalt (aktive Steps, CC abseits der Mitte, MIDI-Noten); für die Kachelanzeige und den Assistenten.
    func patternIsUsed(_ i: Int) -> Bool {
        guard patterns.indices.contains(i) else { return false }
        return patterns[i].tracks.contains { t in
            switch t.lane.kind {
            case .step: return t.lane.steps.prefix(t.lane.stepCount).contains { $0.isActive }
            case .cc:   return t.lane.ccValues.prefix(t.lane.stepCount).contains { $0 != 64 }
            case .midi: return t.lane.hasMIDINotes
            }
        }
    }
}
