import Foundation
import Combine

// MARK: - StepSelectionState

/// Markierte Steps fensterweit (v1.20.17): höchstens eine Spur trägt eine Markierung.
///
/// Die Markierung selbst lebt weiter im `StepGridCoordinator` der Zeile (die Lane zeichnet
/// daraus). Dieses Objekt kennt nur, welche Spur markiert ist und wie viele Steps —
/// Leser sind die Statusleiste und die Tastenbefehle (`StepSelectionCommands`). Die Zeilen
/// beobachten es nicht; sie melden nur (`report`, `touch`).
///
/// Wechsel der Spur: markiert eine andere Spur, verliert die vorige ihre Markierung.
final class StepSelectionState: ObservableObject {

    /// Zuletzt berührte Step-Spur als Anzeige (Rahmen um die Zeile). Eigenes Objekt, damit die
    /// Rahmen nicht bei jeder Änderung der Markierungszahl neu laufen.
    let laneFocus = LaneFocus()

    /// Spur mit Markierung; nil ohne Markierung.
    @Published private(set) var trackID: UUID?
    /// Zahl der markierten Steps (0 ohne Markierung).
    @Published private(set) var count: Int = 0

    /// Zeile mit Markierung.
    private(set) weak var active: StepGridCoordinator?
    /// Zuletzt berührte Step-Spur — Ziel von ⌘A, solange nichts markiert ist. Nicht veröffentlicht.
    private(set) weak var focus: StepGridCoordinator?

    /// Ziel der Befehle: markierte Zeile, sonst die zuletzt berührte.
    var target: StepGridCoordinator? { active ?? focus }

    /// Die Zeile `grid` (Spur `id`) hat jetzt `n` markierte Steps.
    func report(_ grid: StepGridCoordinator, trackID id: UUID, count n: Int) {
        if n > 0 {
            let previous = active
            focus  = grid
            laneFocus.set(id)
            active = grid
            if trackID != id { trackID = id }
            if count != n { count = n }
            if let previous, previous !== grid, !previous.selectedSteps.isEmpty {
                previous.selectedSteps = []
            }
        } else if trackID == id {
            active  = nil
            trackID = nil
            count   = 0
        }
    }

    /// Klick in die Spur ohne Markierungsänderung: Ziel für ⌘A.
    func touch(_ grid: StepGridCoordinator, trackID id: UUID) {
        focus = grid
        laneFocus.set(id)
    }

    /// Zeile verschwindet (faule Liste, Patternwechsel).
    func release(trackID id: UUID) {
        guard trackID == id else { return }
        active  = nil
        trackID = nil
        count   = 0
    }
}

// MARK: - LaneFocus

/// Spur, in die zuletzt geklickt wurde (v1.20.17): Ziel von ⌘A, sichtbar als Rahmen um die Zeile.
/// Leser: `LaneFocusRing` je Zeile. Ändert sich nur beim Wechsel der Spur.
final class LaneFocus: ObservableObject {
    @Published private(set) var trackID: UUID?
    func set(_ id: UUID?) { if trackID != id { trackID = id } }
}
