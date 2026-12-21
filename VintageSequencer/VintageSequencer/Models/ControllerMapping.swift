import Foundation

// MARK: - Controller-Zuweisung (v1.20.453, Auftrag CC-Zuweisung 19.12.2026)
//
// Ein eingehender Regler (Quelle oder alle, Kanal oder alle, CC-Nummer) steuert live einen Parameter eines Plug-ins im
// Kanal (Instrument oder Effekt). Gehört dem Kanal (`InstrumentChannelData.controls`), gespeichert unter dem
// optionalen Schlüssel `controls`. Ein Regler darf mehrere Zuweisungen haben (je Ziel eine Zeile). Fehlt das Plug-in
// oder der Parameter, bleibt die Zuweisung erhalten und gilt als „ohne Ziel“ (sie sendet nichts).

/// Verhalten einer Zuweisung.
enum ControllerMode: String, Codable, CaseIterable {
    /// Taster: Regler ≥ 64 setzt das Ziel auf sein Maximum, darunter auf sein Minimum (Kick: ein Tritt, ein Kick).
    case button
    /// Umschalter: jeder Tritt (Flanke unter 64 → ab 64) wechselt zwischen A und B.
    case toggle
    /// Halten: A, solange der Regler ≥ 64 ist, sonst B.
    case hold
    /// Stetig: 0 … 127 linear auf A … B (Fußschweller, Expression).
    case continuous
}

struct ControllerMapping: Codable, Equatable, Identifiable {
    var id = UUID()
    /// Reglernummer 0 … 127.
    var cc: Int
    /// MIDI-Kanal 1 … 16; nil = alle.
    var midiChannel: Int? = nil
    /// Quelle als CoreMIDI-`uniqueID` (bleibt über Neustarts gleich); nil = alle Quellen. `sourceName` nur Anzeige.
    var source: Int32? = nil
    var sourceName: String? = nil
    var target: ParameterRef
    var mode: ControllerMode
    /// Werte im Bereich des Parameters: A (gedrückt / erster Wert / bei 0) und B (losgelassen / zweiter / bei 127).
    /// Beim Taster ohne Bedeutung (Maximum/Minimum des Parameters).
    var a: Float
    var b: Float
    /// Zusätzlich wie bisher an das gespielte Instrument weiterreichen. Standard: nur steuern (ein zugewiesenes Pedal
    /// soll am Instrument keine Haltenoten erzeugen).
    var passThrough = false

    static let maxPerChannel = 32

    private enum CodingKeys: String, CodingKey { case id, cc, channel, source, sourceName, target, mode, a, b, pass }

    init(cc: Int, midiChannel: Int? = nil, source: Int32? = nil, sourceName: String? = nil, target: ParameterRef,
         mode: ControllerMode, a: Float, b: Float, passThrough: Bool = false) {
        self.cc = cc; self.midiChannel = midiChannel; self.source = source; self.sourceName = sourceName
        self.target = target; self.mode = mode; self.a = a; self.b = b; self.passThrough = passThrough
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(cc, forKey: .cc)
        try c.encodeIfPresent(midiChannel, forKey: .channel)
        try c.encodeIfPresent(source, forKey: .source); try c.encodeIfPresent(sourceName, forKey: .sourceName)
        try c.encode(target, forKey: .target); try c.encode(mode, forKey: .mode)
        try c.encode(a, forKey: .a); try c.encode(b, forKey: .b)
        if passThrough { try c.encode(true, forKey: .pass) }
    }

    /// Streng: Pflichtfelder, gültige Nummern und endliche Werte, sonst wird die Datei abgelehnt (kein stilles Verwerfen).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        cc = try c.decode(Int.self, forKey: .cc)
        midiChannel = try c.decodeIfPresent(Int.self, forKey: .channel)
        source = try c.decodeIfPresent(Int32.self, forKey: .source)
        sourceName = try c.decodeIfPresent(String.self, forKey: .sourceName)
        target = try c.decode(ParameterRef.self, forKey: .target)
        mode = try c.decode(ControllerMode.self, forKey: .mode)
        a = try c.decode(Float.self, forKey: .a)
        b = try c.decode(Float.self, forKey: .b)
        passThrough = try c.decodeIfPresent(Bool.self, forKey: .pass) ?? false
        guard isValid else {
            throw DecodingError.dataCorruptedError(forKey: .cc, in: c, debugDescription: "controller mapping out of range")
        }
    }

    var isValid: Bool {
        (0...127).contains(cc) && (midiChannel.map { (1...16).contains($0) } ?? true) && a.isFinite && b.isFinite
    }

    /// Steht der Regler auf „gedrückt“ (Pedal unten)?
    @inline(__always) static func isDown(_ value: UInt8) -> Bool { value >= 64 }
}

/// Projektpedal für die gewählte Loop-Spur: ein Regler (meist ein Schaltpedal) bedient die Spur wie ein Loop-Pedal –
/// Tippen nimmt auf / spielt / Overdub, Doppeltippen stoppt, Halten löscht. Optionaler Projektschlüssel `looperPedal`.
struct LooperPedal: Codable, Equatable {
    var cc: Int
    var midiChannel: Int? = nil
    var source: Int32? = nil
    var sourceName: String? = nil

    private enum CodingKeys: String, CodingKey { case cc, channel, source, sourceName }

    init(cc: Int, midiChannel: Int? = nil, source: Int32? = nil, sourceName: String? = nil) {
        self.cc = cc; self.midiChannel = midiChannel; self.source = source; self.sourceName = sourceName
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(cc, forKey: .cc)
        try c.encodeIfPresent(midiChannel, forKey: .channel)
        try c.encodeIfPresent(source, forKey: .source); try c.encodeIfPresent(sourceName, forKey: .sourceName)
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cc = try c.decode(Int.self, forKey: .cc)
        midiChannel = try c.decodeIfPresent(Int.self, forKey: .channel)
        source = try c.decodeIfPresent(Int32.self, forKey: .source)
        sourceName = try c.decodeIfPresent(String.self, forKey: .sourceName)
        guard isValid else { throw DecodingError.dataCorruptedError(forKey: .cc, in: c, debugDescription: "looper pedal out of range") }
    }
    var isValid: Bool { (0...119).contains(cc) && (midiChannel.map { (1...16).contains($0) } ?? true) }
}
