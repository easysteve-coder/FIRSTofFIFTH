import SwiftUI

// Engine als Ziel von Aktionen, ohne sie zu beobachten (v1.20.8, Codex GUI-P04).
//
// `@EnvironmentObject engine` macht eine View von **jedem** `engine.objectWillChange` abhängig
// (Struktur, Play/Stop, Patternwechsel, Taktart, Clipboard …), gleich ob sie etwas davon liest.
// In Views, die es pro Spur oder pro Step vielfach gibt, kostete das beim Einfügen einer Spur
// einen Neudurchlauf aller Step-Tasten. Solche Views holen die Engine für Aktionen hier aus der
// Umgebung; was sie anzeigen, kommt als Wert vom Eltern-View oder aus einem eigenen,
// schmalen Zustandsobjekt.
private struct SequencerEngineKey: EnvironmentKey {
    static let defaultValue: SequencerEngine? = nil
}

extension EnvironmentValues {
    /// Engine ohne Beobachtung. Gesetzt von `MainView`.
    var sequencerEngine: SequencerEngine? {
        get { self[SequencerEngineKey.self] }
        set { self[SequencerEngineKey.self] = newValue }
    }
}

private struct ProjectMeterKey: EnvironmentKey {
    static let defaultValue = TimeSignature.common
}

extension EnvironmentValues {
    /// Taktart des Projekts als Wert (v1.20.8). Gesetzt von `MainView`; Leser laufen nur neu,
    /// wenn sie sich ändert — nicht bei jedem Engine-Signal.
    var projectMeter: TimeSignature {
        get { self[ProjectMeterKey.self] }
        set { self[ProjectMeterKey.self] = newValue }
    }
}
