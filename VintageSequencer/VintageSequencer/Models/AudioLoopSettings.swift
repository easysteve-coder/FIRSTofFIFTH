import Foundation

// MARK: - Audio-Loop (v1.15.0)
//
// Einstellungen eines Audio-Loop-Kanals. Das Material selbst (`AudioLoopStorage`) gehört dem
// Rack und wird separat gespeichert (Preset-Schlüssel `audioLoops`); hier stehen nur kleine,
// vergleichbare Werte — `InstrumentChannelData` wird bei jeder Mixer-Änderung verglichen.

/// Wo das Gate im Kanal sitzt.
enum GatePosition: String, Codable, CaseIterable, Sendable {
    /// Aus.
    case off
    /// Am Eingang: vor Mithören und Aufnahme — Störgeräusche landen gar nicht erst im Loop.
    case input
    /// Nach den Effekten, vor dem Fader.
    case preFader
    /// Nach dem Fader, vor Panorama/Summe.
    case postFader
}

struct GateSettings: Codable, Equatable, Sendable {
    var position:    GatePosition = .off
    /// Schwelle in dBFS.
    var thresholdDB: Float = -50
    /// Ausklingzeit in ms.
    var releaseMs:   Float = 150
    /// Haltezeit nach dem Unterschreiten der Schwelle in ms.
    var holdMs:      Float = 40
    /// Ort beim Wiedereinschalten (v1.20.37, Ein/Aus-Feld im Loop-Kopf); optionaler Schlüssel `resume`.
    var resume:      GatePosition? = nil

    var isOn: Bool { position != .off }
    /// Ein/Aus wie bei den Effektplätzen: aus merkt sich den Ort, an kehrt dorthin zurück.
    mutating func toggle() {
        if isOn { resume = position; position = .off } else { position = resume ?? .input }
    }

    static let thresholdRange: ClosedRange<Float> = -80...0
    static let releaseRange:   ClosedRange<Float> = 10...2000
    static let holdRange:      ClosedRange<Float> = 0...500

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        position    = try c.decodeIfPresent(GatePosition.self, forKey: .position) ?? .off
        thresholdDB = try c.decodeIfPresent(Float.self, forKey: .thresholdDB) ?? -50
        releaseMs   = try c.decodeIfPresent(Float.self, forKey: .releaseMs) ?? 150
        holdMs      = try c.decodeIfPresent(Float.self, forKey: .holdMs) ?? 40
        resume      = try? c.decodeIfPresent(GatePosition.self, forKey: .resume)
        if resume == .off { resume = nil }
    }

    mutating func clamp() {
        thresholdDB = min(max(thresholdDB, Self.thresholdRange.lowerBound), Self.thresholdRange.upperBound)
        releaseMs   = min(max(releaseMs, Self.releaseRange.lowerBound), Self.releaseRange.upperBound)
        holdMs      = min(max(holdMs, Self.holdRange.lowerBound), Self.holdRange.upperBound)
    }
}

/// Ein Materialzyklus. Der Anker ist nur modulo Zyklus relevant.
struct LoopMeter: Codable, Equatable, Sendable {
    var beats: Int
    var unit: Int
    var repeats = 1
    var origin = 0
    /// Im Längenmenü vorgegeben (true) statt aus einer spontanen Aufnahme übernommen (v1.20.479): nur eine Vorgabe
    /// bleibt stehen, wenn die Spur wieder leer wird. Ältere Fassungen ignorieren das Feld.
    var preset: Bool? = nil

    var valid: Bool {
        (1...2400).contains(beats) && TimeSignature.denominators.contains(unit)
            && (1...16).contains(repeats) && beats * repeats <= 2400
            && origin >= 0 && origin < pulses
    }
    var pulses: Int { beats * repeats * (96 / unit) }
    var quarters: Double { Double(pulses) / 24 }
    var label: String { "\(beats)/\(unit)" + (repeats > 1 ? " ×\(repeats)" : "") }
}

struct AudioLoopSettings: Codable, Equatable, Sendable {
    /// Ohne Vorgabe gilt die Taktzahl. Mit Vorgabe umfasst ein Speicherzyklus die ganze Phrase.
    var meter: LoopMeter?
    var resetAtBar: Bool?
    var bars:            Int = 4
    /// Erster Eingangskanal des Audiogeräts (0-basiert).
    var inputChannel:    Int = 0
    /// Stereo: Eingangskanäle `inputChannel` und `inputChannel + 1`; sonst Mono auf beide Seiten.
    var stereo:          Bool = false
    /// Eingang mithören (über den Kanalzug).
    var monitor:         Bool = false
    /// Zusätzlicher Latenzausgleich der Aufnahme in ms (+ = Aufnahme früher einordnen).
    var latencyOffsetMs: Float = 0
    var gate = GateSettings()
    /// Abspielart (v1.20.30), optionaler Presetschlüssel `play`.
    var play = LoopPlaySettings()
    /// Verkürzung (v1.20.34), optionaler Presetschlüssel `trim`; nil = ganze Länge.
    var trim: LoopTrim?

    static let barOptions = [1, 2, 4, 8, 16]
    static let latencyRange: ClosedRange<Float> = -100...200
    /// Obergrenze der Loop-Dauer. Speicher: Stereo-Float + Undo-Kopie = 4 Kanäle × 4 Byte je
    /// Frame, bei 48 kHz und 120 s ≈ 92 MB je Loop.
    static let maxSeconds: Double = 120
    /// Obergrenze des gesamten Loop-PCM eines Projekts (inkl. Undo-Kopien). Darüber wird
    /// kein neuer Loop-Speicher angelegt bzw. geladen, sondern ein Fehler gemeldet.
    static let maxProjectBytes = 1 << 30

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        meter = try c.decodeIfPresent(LoopMeter.self, forKey: .meter)
        if meter?.valid == false { meter = nil }
        resetAtBar = try c.decodeIfPresent(Bool.self, forKey: .resetAtBar)
        bars            = try c.decodeIfPresent(Int.self, forKey: .bars) ?? 4
        inputChannel    = try c.decodeIfPresent(Int.self, forKey: .inputChannel) ?? 0
        stereo          = try c.decodeIfPresent(Bool.self, forKey: .stereo) ?? false
        monitor         = try c.decodeIfPresent(Bool.self, forKey: .monitor) ?? false
        latencyOffsetMs = try c.decodeIfPresent(Float.self, forKey: .latencyOffsetMs) ?? 0
        gate            = try c.decodeIfPresent(GateSettings.self, forKey: .gate) ?? GateSettings()
        play            = (try? c.decodeIfPresent(LoopPlaySettings.self, forKey: .play)) ?? LoopPlaySettings()
        trim            = try? c.decodeIfPresent(LoopTrim.self, forKey: .trim)
    }

    mutating func clamp() {
        // Geladene Dateien bringen jede Taktzahl 1…16 mit (v1.20.33/34); das Menü bietet barOptions.
        if !AudioLoopStorage.barRange.contains(bars) { bars = 4 }
        if meter?.valid == false { meter = nil }
        if meter != nil { bars = 1; trim = nil }
        inputChannel    = max(0, min(63, inputChannel))
        latencyOffsetMs = min(max(latencyOffsetMs, Self.latencyRange.lowerBound), Self.latencyRange.upperBound)
        gate.clamp()
        play.clamp()
        if let t = trim, !t.isValid(bars: bars) { trim = nil }
    }

    /// Anteil des Materials, der spielt (0 < f ≤ 1).
    var playedFraction: Double { trim.map { $0.fraction(bars: bars) } ?? 1 }
}

/// Verkürzte Loop-Länge (v1.20.34): `units` Sechzehntel bei `perBar` Sechzehnteln je Takt (Taktart
/// beim Einstellen). Als Anteil gespeichert, damit ein späterer Taktartwechsel die Länge nicht
/// verschiebt. Der Loop läuft dann in seiner eigenen Länge gegen den Takt (5/8 in 6/8).
struct LoopTrim: Codable, Equatable, Sendable {
    var units: Int
    var perBar: Int
    func isValid(bars: Int) -> Bool { perBar > 0 && perBar <= 64 && units > 0 && units < bars * perBar }
    func fraction(bars: Int) -> Double { Double(units) / Double(max(1, bars * perBar)) }
}
