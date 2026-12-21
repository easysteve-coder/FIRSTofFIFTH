import Foundation

/// Raster für Regionen auf linearen Spuren (v1.20.450, wie „Snap“ in Logic): aus, Sechzehntel, Schlag oder Takt. Gilt
/// beim Ziehen und Kürzen von Audio- und MIDI-Regionen; ⌥ während der Geste schaltet es ab. Schlag und Takt folgen der
/// Taktartkarte des Arrangements (ein Schlag ist ein Notenwert des Nenners, 6/8 also Achtel).
enum RegionSnap: Int, CaseIterable {
    case off = 0, sixteenth = 1, beat = 2, bar = 3

    static let key = "regionSnap"
    /// Gewählter Wert (Vorgabe Sechzehntel wie bisher).
    static var current: RegionSnap {
        RegionSnap(rawValue: UserDefaults.standard.object(forKey: key) as? Int ?? 1) ?? .sixteenth
    }

    /// `p` (Stückpulse) auf das Raster; `model` liefert Taktart und Taktgrenzen (ohne Modell 4/4 ab 0).
    func snap(_ p: Double, model: ArrangementModel?) -> Double {
        guard p.isFinite else { return p }
        switch self {
        case .off: return p
        case .sixteenth: return (p / 6).rounded() * 6
        case .beat, .bar:
            let m = model ?? ArrangementModel()
            let bar = m.barContaining(max(0, p))
            guard let a = m.pulse(ofBar: bar) else { return p }
            let start = Double(a)
            if self == .bar {
                guard let z = m.pulse(ofBar: bar + 1) else { return start }
                return p - start <= Double(z) - p ? start : Double(z)
            }
            let den = max(1, m.meter(atBar: bar).denominator)
            let step = Double(Song.pulsesPerBar) / Double(den)
            return start + ((p - start) / step).rounded() * step
        }
    }
}
