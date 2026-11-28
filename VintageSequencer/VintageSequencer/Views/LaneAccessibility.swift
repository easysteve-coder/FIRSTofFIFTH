import SwiftUI

// MARK: - Bedienungshilfe der gezeichneten Reihen (v1.20.19, Codex R15-04)
//
// Step-Tasten und CC-Knöpfe sind seit v1.20.14/15 eine Zeichnung je Lane; VoiceOver sah darin
// keine einzelnen Elemente. `LaneA11yElements` legt über den sichtbaren Ausschnitt je Zelle ein
// unsichtbares Element mit Name, Wert und Aktionen. Nur bei eingeschaltetem VoiceOver (oder im
// Test erzwungen), denn jede Zelle als Ansicht kostet wieder Layout bei Scroll und Zoom —
// genau das, was die Zeichnung abgeschafft hat.

/// Eine Zelle der Reihe für die Bedienungshilfe.
struct LaneA11yItem: Identifiable, Equatable {
    let id: Int            // Stepindex
    let x: CGFloat
    let width: CGFloat
    let label: String
    let value: String
    var selected = false
}

extension LaneA11yItem {
    /// Elemente der sichtbaren Step-Tasten (`first` = Index der ersten Zelle).
    static func steps(_ cells: [StepRowCell], first: Int, selected: Set<Int>, s: Str) -> [LaneA11yItem] {
        cells.enumerated().map { k, c in
            let i = first + k
            return LaneA11yItem(id: i, x: c.x, width: c.width, label: s.a11yStep(i + 1),
                                value: s.a11yStepValue(active: c.model.isActive, hold: c.model.isHold,
                                                       note: c.model.noteLabel, velocity: c.model.velocity),
                                selected: selected.contains(i))
        }
    }

    /// Elemente der sichtbaren CC-Knöpfe.
    static func knobs(_ cells: [CCKnobCell], first: Int, s: Str) -> [LaneA11yItem] {
        cells.enumerated().map { k, c in
            LaneA11yItem(id: first + k, x: c.x, width: c.width, label: s.a11yKnob(first + k + 1), value: "\(c.value)")
        }
    }
}

/// Unsichtbare Elemente über der Zeichnung. Nimmt keine Mausereignisse an.
struct LaneA11yElements: View {
    let items: [LaneA11yItem]
    let height: CGFloat
    /// Standardaktion (Steps: an/aus; Knöpfe: Mitte).
    let activate: (Int) -> Void
    /// Erhöhen/Verringern (Steps: Tonhöhe; Knöpfe: Wert).
    let adjust: (Int, Int) -> Void
    var editName: String?
    var edit: ((Int) -> Void)?
    var selectName: String?
    var select: ((Int) -> Void)?

    var body: some View {
        #if DEBUG
        let _ = BodyRunCounter.shared.count("LaneA11y")
        #endif
        ZStack(alignment: .topLeading) {
            ForEach(items) { it in
                Rectangle().fill(Color.clear)
                    .frame(width: it.width, height: height)
                    .accessibilityElement()
                    .accessibilityLabel(it.label)
                    .accessibilityValue(it.value)
                    .accessibilityAddTraits(it.selected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { activate(it.id) }
                    .accessibilityAdjustableAction { dir in
                        switch dir {
                        case .increment: adjust(it.id, 1)
                        case .decrement: adjust(it.id, -1)
                        @unknown default: break
                        }
                    }
                    .modifier(OptionalNamedAction(name: editName) { edit?(it.id) })
                    .modifier(OptionalNamedAction(name: selectName) { select?(it.id) })
                    .padding(.leading, it.x)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Benannte Aktion nur, wenn es sie gibt (CC-Knöpfe haben weder Edit noch Auswahl).
private struct OptionalNamedAction: ViewModifier {
    let name: String?
    let run: () -> Void
    @ViewBuilder func body(content: Content) -> some View {
        if let name { content.accessibilityAction(named: Text(name), run) } else { content }
    }
}

// MARK: - Schalter

private struct LaneAccessibilityForcedKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Erzwingt die Elemente ohne VoiceOver (Tests).
    var laneAccessibilityForced: Bool {
        get { self[LaneAccessibilityForcedKey.self] }
        set { self[LaneAccessibilityForcedKey.self] = newValue }
    }
}
