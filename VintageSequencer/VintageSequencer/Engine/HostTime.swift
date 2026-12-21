import Foundation

// MARK: - HostTime (v1.16.1, Codex V16-6)
//
// Umrechnung Host-Zeit (mach_absolute_time) ↔ Nanosekunden und Verschiebung um Sekunden.
// Vorher statische Helfer von `SequencerEngine`; der Tick-Kern braucht sie ohne die Engine.
// RT-sicher: nur Arithmetik auf einer einmal gelesenen Zeitbasis.

enum HostTime {
    static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    /// Zugelassener Zahlenraum (Codex R28b-08): Verschiebungen bis ±`maxShiftSeconds`
    /// (rund 11,5 Tage); darüber wird begrenzt. Alle Ergebnisse sättigen statt überzulaufen.
    /// Host-Ticks je Sekunde (aus der Zeitbasis).
    static let ticksPerSecond: Double = 1_000_000_000.0 * Double(timebase.denom) / Double(timebase.numer)
    static let maxShiftSeconds = 1_000_000.0

    /// `t` um `seconds` verschoben (auch negativ), ohne Unter- oder Überlauf.
    @inline(__always)
    static func shifted(_ t: UInt64, bySeconds seconds: Double) -> UInt64 {
        guard seconds.isFinite else { return t }
        let s = min(maxShiftSeconds, max(-maxShiftSeconds, seconds))
        if s >= 0 {
            let (sum, overflow) = t.addingReportingOverflow(nanosToMachTime(UInt64(s * 1_000_000_000)))
            return overflow ? UInt64.max : sum
        }
        let back = nanosToMachTime(UInt64(-s * 1_000_000_000))
        return t > back ? t - back : 0
    }

    static func machToNanos(_ t: UInt64) -> UInt64 {
        scaled(t, by: UInt64(timebase.numer), over: UInt64(timebase.denom))
    }

    /// mach_time = ns × denom / numer.
    static func nanosToMachTime(_ ns: UInt64) -> UInt64 {
        scaled(ns, by: UInt64(timebase.denom), over: UInt64(timebase.numer))
    }

    /// `x · mul / div` exakt mit 128-Bit-Zwischenprodukt (abgerundet), erst das Ergebnis sättigt
    /// bei `UInt64.max` (Codex R28c-06). Reine Ganzzahlarithmetik, RT-sicher.
    @inline(__always)
    static func scaled(_ x: UInt64, by mul: UInt64, over div: UInt64) -> UInt64 {
        let d = max(1, div)
        let (hi, lo) = x.multipliedFullWidth(by: mul)
        guard hi < d else { return UInt64.max }
        return d.dividingFullWidth((hi, lo)).quotient
    }

    /// Abstand `base` → `event` in Millisekunden für die Anzeige, beidseitig begrenzt auf
    /// 0…UInt16.max (Codex R28-01). Aus den tatsächlichen Ereigniszeitpunkten abgeleitet, nicht
    /// aus vorzeichenbehafteten Sekundenwerten — ein negativer Spurversatz kann so nie eine
    /// fallende Integer-Umwandlung auslösen. Reine Ganzzahlarithmetik (sättigendes
    /// `machToNanos`), RT-sicher.
    @inline(__always)
    static func displayDelayMs(from base: UInt64, to event: UInt64) -> UInt16 {
        guard event > base else { return 0 }
        let ms = machToNanos(event - base) / 1_000_000
        return ms >= UInt64(UInt16.max) ? UInt16.max : UInt16(ms)
    }
}
