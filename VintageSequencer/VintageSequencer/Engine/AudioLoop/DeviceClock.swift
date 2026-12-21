import Foundation
import Atomics

// MARK: - DeviceClock (v1.20.41, „wie Logic“)
//
// Zeitstempel der Audio-Callbacks (`mHostTime`) zittern je Block um einige Frames (iMac,
// PreSonus AudioBox iTwo, Diagnose 2026-11-22: Aufnahme setzte etwa einmal je Takt neu an und
// glich vier Frames je Sekunde aus — hörbare Knackser). Profi-Hosts richten Audio nicht nach
// einzelnen Zeitstempeln aus, sondern zählen Samples und glätten die Zuordnung Sample → Hostzeit
// mit einer Regelschleife (DLL 2. Ordnung, F. Adriaensen, „Using a DLL to filter time“, 2005).
//
// Ergebnis je Block: geglättete Hostzeit des ersten Frames und Hostticks je Frame (echte
// Gerätegeschwindigkeit). Lücken im Sample-Zähler (Aussetzer) oder grobe Abweichungen setzen die
// Schleife neu auf. Reiner Wertetyp, RT-sicher, ein Exemplar je Callback-Ort.

struct DeviceClock {
    /// Bandbreite der Schleife (Hz): klein = ruhig, groß = folgt schneller. 0,25 Hz hält ±3
    /// Frames Zittern je Block unter einem Frame Rest (Simulation 512er Blöcke, 48 kHz).
    static let bandwidth = 0.25
    /// Abweichung, ab der neu aufgesetzt wird (Sekunden).
    static let resetSeconds = 0.002
    /// Erlaubte Abweichung der Gerätegeschwindigkeit vom Nennwert.
    static let maxRateDeviation = 0.01

    private var predicted: Double = 0      // erwartete Hostzeit des nächsten Blockbeginns
    private var ticksPerFrame: Double = 0
    private var nextSample: Double = -1
    private(set) var resets = 0

    mutating func reset() { ticksPerFrame = 0; nextSample = -1 }

    /// Ergebnis je Block: Hostzeit des ersten Frames, Hostticks je Frame dieses Blocks und ob
    /// die Abbildung hier neu beginnt (Diskontinuität — Verbraucher setzen neu an).
    struct Mapping { var host: UInt64; var ticksPerFrame: Double; var discontinuity: Bool }

    /// Stetige Abbildung (v1.20.44, Codex R5-02): Blockbeginn = vorhergesagtes Ende des vorigen
    /// Blocks; die Phasenkorrektur geht in die Steigung dieses Blocks (Adriaensen Gl. 3–7, mit
    /// veränderlicher Blocklänge je Frame normiert). Aufeinanderfolgende Blöcke grenzen lückenlos
    /// aneinander. Reset bei Lücke im Sample-Zähler, ungültigen Werten oder grober Abweichung.
    @inline(__always)
    mutating func smooth(sampleTime: Double, sampleValid: Bool, host: UInt64, frames n: Int,
                         nominal: Double, ticksPerSecond: Double) -> Mapping {
        guard n > 0, nominal.isFinite, nominal > 0, ticksPerSecond > 0 else {
            reset(); return Mapping(host: host, ticksPerFrame: nominal, discontinuity: true)
        }
        let h = Double(host)
        let sValid = sampleValid && sampleTime.isFinite
        let gap = sValid && nextSample >= 0 && abs(sampleTime - nextSample) > 0.5
        if ticksPerFrame <= 0 || gap || !h.isFinite || abs(h - predicted) > Self.resetSeconds * ticksPerSecond {
            if ticksPerFrame > 0 { resets &+= 1 }
            ticksPerFrame = nominal
            predicted = h + nominal * Double(n)
            nextSample = sValid ? sampleTime + Double(n) : -1
            return Mapping(host: host, ticksPerFrame: nominal, discontinuity: true)
        }
        let start = predicted
        let e = h - start
        let omega = 2 * Double.pi * Self.bandwidth * Double(n) * ticksPerFrame / ticksPerSecond
        ticksPerFrame += omega * omega * e / Double(n)
        let lim = nominal * Self.maxRateDeviation
        ticksPerFrame = min(nominal + lim, max(nominal - lim, ticksPerFrame))
        // Ende dieses Blocks: Nennlänge plus Phasenkorrektur; die Steigung dieses Blocks folgt.
        let end = start + 2.0.squareRoot() * omega * e + ticksPerFrame * Double(n)
        predicted = end
        nextSample = sValid ? sampleTime + Double(n) : -1
        return Mapping(host: UInt64(max(0, start)), ticksPerFrame: (end - start) / Double(n), discontinuity: false)
    }
}

/// Behälter für eine `DeviceClock`, die eine Callback-Closure verändert (vor dem Start angelegt).
final class DeviceClockBox {
    var clock = DeviceClock()
    /// Übergabe Main → Audio-Thread (v1.20.187/188): Main gibt nach dem Anlegen frei, der Render erwirbt vor dem ersten
    /// Feldzugriff. Die Audio-Engine übergibt den Knoten über ihre eigenen Sperren, die das nicht ausdrücklich ordnen.
    /// Ein Knoten wird nie gleichzeitig zweimal gerendert (keine Eintrittssperre, R9m-04).
    private static let handoff = ManagedAtomic<UInt64>(0)
    @inline(__always) func acquire() { _ = Self.handoff.load(ordering: .acquiring) }
    func publish() { Self.handoff.wrappingIncrement(ordering: .releasing) }
}
