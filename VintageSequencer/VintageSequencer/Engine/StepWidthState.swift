import Combine
import Foundation

/// Isolierter ObservableObject-Container für die Step-Breite.
///
/// Ausgelagert aus `SequencerEngine`, damit Width-/Pinch-Änderungen keine
/// Engine-weite SwiftUI-Re-Render-Kaskade auslösen: `@Published var stepWidthSize`
/// auf dem globalen `SequencerEngine`-Objekt feuerte bei jeder Slider-/Pinch-Änderung
/// `objectWillChange` auf der Engine — alle beobachtenden Views (TransportView,
/// TrackRowView ×8, StepButtonView ×128, SettingsView, …) wurden neu evaluiert,
/// obwohl ausschließlich StepGridView und zugehörige Views die Step-Breite lesen.
///
/// Injektion: `engine.stepWidthState` wird in `VintageSequencerApp` als eigenes
/// `.environmentObject(engine.stepWidthState)` weitergegeben — analog zu
/// `playbackDisplay` und `scrollState`.
///
/// **Schreiber:** GlobalPinchZoomModifier (MainView), Width-Slider (TransportView).
/// **Leser:** StepGridView, MainView, CCLaneBodyView.
final class StepWidthState: ObservableObject {
    let preview = ZoomPreview()

    /// Breite der Step-Buttons in Pixeln (16–120; v1.20.150 von 30 auf 16, damit 64 Steps auch in
    /// einem Fenster von gut 2000 Punkt Spurbreite ganz zu sehen sind — Beschriftung schrumpft mit).
    /// Der Bereich wird hier durchgesetzt — unabhängig davon, welcher Schreiber (Fader,
    /// Pinch, gespeicherter Wert) einen Wert liefert.
    static let range: ClosedRange<Double> = 16...120

    /// Startwert: Mitte des Bereichs (50 % des Schiebers). Seit v1.16.2 wird der zuletzt
    /// benutzte Wert nicht mehr übernommen — jeder Start beginnt hier.
    static let startSize: Double = (range.lowerBound + range.upperBound) / 2

    @Published var size: Double = StepWidthState.startSize {
        didSet {
            let clamped = min(max(size, Self.range.lowerBound), Self.range.upperBound)
            if clamped != size { size = clamped }   // didSet läuft für den geklemmten Wert erneut
        }
    }
}

/// Main, je Achse ein Besitzer. Nur die Transformations- und Fensterblätter beobachten
/// die Vorschau. Ein neuer Eingabeweg entwertet den Abschluss der vorigen Geste.
final class ZoomPreview: ObservableObject {
    @Published private(set) var scale: CGFloat = 1
    private(set) var limit = CGFloat.greatestFiniteMagnitude
    private var owner: UUID?
    private var target: Double?

    func owns(_ id: UUID) -> Bool { owner == id }

    func begin(_ id: UUID) {
        owner = id
        target = nil
        limit = .greatestFiniteMagnitude
        if scale != 1 { scale = 1 }
    }

    func update(_ id: UUID, value: Double, factor: Double, limit: CGFloat = .greatestFiniteMagnitude) {
        guard owner == id, value.isFinite, factor.isFinite, factor > 0 else { return }
        target = value
        self.limit = limit
        if scale != factor { scale = factor }
    }

    func end(_ id: UUID) -> Double? {
        guard owner == id else { return nil }
        let result = target
        owner = nil
        target = nil
        limit = .greatestFiniteMagnitude
        if scale != 1 { scale = 1 }
        return result
    }
}
