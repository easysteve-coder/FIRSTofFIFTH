import Foundation
import Combine

// MARK: - Lineare MIDI-Spuren (Etappe 5, v1.20.220)
//
// Konzept `Docs/KONZEPT_LOOP_UND_LINEAR_2026-12-04.md`, Etappe 5: MIDI-Spuren über die ganze Länge des Stücks.
// Eine lineare Spur ist eine MIDI-Spur (`TrackData`, `LaneKind.midi`, `LaneData.isLinear`), die in keinem Pattern
// steckt: ihre Regionen liegen an fester Lage im Stück (Ticks ab Takt 1, 960 je Viertel). So bleiben Piano Roll,
// Schreibweg `ModelCommand.setRegions` mit Undo, Ausgang, Stumm/Solo und Vorhören dieselben wie bei MIDI-Spuren.
// Wiedergabe: der Tick spielt ihre Ereignisse am Song-Puls (`PlaybackStateBundle.linear`), nur im Song-Lauf.
// Projektdatei: optionaler Schlüssel `linearMIDI` (Liste von Spuren); ältere Versionen ignorieren ihn.

/// Isolierter UI-Zustand (@Published-Disziplin): die Arrangement-Ansicht beobachtet die Liste.
final class LinearMIDIState: ObservableObject {
    @Published var tracks: [TrackData] = []

    static let maxTracks = 64
    /// Farbe neuer linearer MIDI-Spuren (Indigo, wie das frühere feste Blau); wählbar seit v1.20.439.
    static let defaultColorIndex = 9

    /// Neue lineare MIDI-Spur (leer, externes MIDI Kanal 1).
    static func makeTrack(name: String) -> TrackData {
        let lane = LaneData(stepCount: 1, kind: .midi)
        lane.isLinear = true
        lane.stepCount = 1
        lane.stepLengthNumerator = MIDITime.maxLinearSixteenths
        lane.stepLengthDenominator = 1
        let t = TrackData(name: name, stepCount: 1, lane: lane)
        t.colorIndex = defaultColorIndex
        return t
    }
}
