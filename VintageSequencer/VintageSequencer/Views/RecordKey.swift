import SwiftUI

// MARK: - Aufnahmetaste und Aufnahmelampe (v1.20.317)
//
// Stephan: „die Aufnahmetaste sollte optisch eine Taste sein und die LED woanders hin, da man sie für eine Taste
// halten könnte“. Die Taste ist eine Kunststofftaste wie M/S mit der Aufschrift REC (ENDE beim Abschließen); der
// Zustand leuchtet in ihr: orange blinkend scharf, rot bei Aufnahme, rot blinkend beim Abschließen. Die Lampe sitzt
// getrennt neben dem Spurnamen und nimmt keine Klicks an. Gemeinsam für Loop- und lineare Spuren.

/// Zustand der Aufnahme einer Spur, wie ihn Taste und Lampe zeigen.
enum RecordPhase: Equatable {
    case idle, armed, recording, finishing

    var color: Color? {
        switch self {
        case .idle: return nil
        case .armed: return .orange
        case .recording, .finishing: return Color(red: 0.95, green: 0.15, blue: 0.12)
        }
    }
    /// Blinkt nur scharf und beim Abschließen — sonst ohne Zeitplan.
    var blinks: Bool { self == .armed || self == .finishing }
}

struct RecordKey: View {
    let phase: RecordPhase
    let s: Str
    let action: () -> Void
    static let size = CGSize(width: 40, height: 20)

    var body: some View {
        if phase.blinks {
            // Blinken als Ebenen-Animation (v1.20.10): bedienbar bleibt die unsichtbare Taste darunter.
            key(lit: true)
                .opacity(0.001)
                .overlay(BlinkLayerHost(on: face(lit: true), off: face(lit: false))
                    .frame(width: Self.size.width, height: Self.size.height).allowsHitTesting(false))
        } else {
            key(lit: phase == .recording)
        }
    }

    private func key(lit: Bool) -> some View {
        Button(action: action) { face(lit: lit) }
            .buttonStyle(.plain)
            .accessibilityLabel(s.recordKeyAccessibility(phase))
    }

    private func face(lit: Bool) -> some View {
        let tint = phase.color
        return Text(phase == .finishing ? s.loopEndLabel : s.loopRecLabel)
            .font(.system(size: 9, weight: .heavy, design: .monospaced))
            .foregroundColor(lit ? .black : (tint ?? VintageTheme.textPrimary))
            .frame(width: Self.size.width, height: Self.size.height)
            .background(
                ZStack {
                    PlasticKeyBackground(tint: tint, tintStrength: lit ? 0 : 0.18, cornerRadius: 3, pressed: lit)
                    if lit, let tint {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(LinearGradient(colors: [tint, tint.opacity(0.78)], startPoint: .top, endPoint: .bottom))
                            .padding(1)
                    }
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .shadow(color: lit ? (tint ?? .clear).opacity(0.6) : .clear, radius: 4)
            .contentShape(Rectangle())
    }
}

/// Aufnahmelampe neben dem Spurnamen: nur Anzeige, keine Klickfläche.
struct RecordLamp: View {
    let phase: RecordPhase
    let s: Str

    var body: some View {
        Group {
            if phase.blinks {
                BlinkLayerHost(on: dot(lit: true), off: dot(lit: false)).frame(width: 7, height: 7)
            } else {
                dot(lit: phase == .recording)
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel(s.recordKeyAccessibility(phase))
    }

    private func dot(lit: Bool) -> some View {
        let tint = phase.color
        return Circle()
            .fill(lit ? (tint ?? .clear) : (tint ?? VintageTheme.textSecondary).opacity(0.25))
            .overlay(Circle().stroke(Color.black.opacity(0.5), lineWidth: 0.5))
            .shadow(color: lit ? (tint ?? .clear).opacity(0.8) : .clear, radius: 3)
            .frame(width: 7, height: 7)
    }
}
