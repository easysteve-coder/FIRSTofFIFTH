import Foundation

// MARK: - TrackOutput (v1.16.0, Codex M4)
//
// Was eine Spur spielt und wohin — als ein Fall statt als Kombination aus optionaler
// Kanal-ID und Bool. Ungültige Kombinationen (Loop-Spur ohne Kanal, Loop-Spur auf MIDI,
// Notenspur auf einem Loop-Kanal) sind damit nicht darstellbar bzw. werden beim Auflösen
// der Route (`InstrumentRack.route(for:)`) nach Quelle des Kanals geprüft.
//
// Presetformat: Pflichtschlüssel `output` — `{"midi":{}}`, `{"instrument":"<uuid>"}`,
// `{"audioLoop":"<uuid>"}`. Presets vor v1.16.0 laden nicht.
enum TrackOutput: Equatable, Sendable {
    /// Externe MIDI-Ausgabe (CoreMIDI).
    case midi
    /// Noten-/CC-Spur auf einem Instrumentenkanal des Racks. Zeigt die ID auf keinen
    /// Instrumentenkanal (mehr), bleibt die Spur stumm (ab v1.20.71, Codex R26-01; vorher externes MIDI).
    case instrument(UUID)
    /// Audio-Loop-Spur: spielt den Loop dieses Kanals statt Steps. Fest an den Kanal gebunden.
    case audioLoop(UUID)

    /// Kanal, auf den die Spur zeigt (nil = MIDI).
    var channelID: UUID? {
        switch self {
        case .midi:                                 return nil
        case .instrument(let id), .audioLoop(let id): return id
        }
    }
    var isAudioLoop: Bool { if case .audioLoop = self { return true } else { return false } }
}

extension TrackOutput: Codable {
    private enum CodingKeys: String, CodingKey { case midi, instrument, audioLoop }
    private struct Empty: Codable {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard c.allKeys.count == 1, let key = c.allKeys.first else {
            throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath,
                                                    debugDescription: "output: genau ein Fall erwartet"))
        }
        switch key {
        case .midi:       self = .midi
        case .instrument: self = .instrument(try c.decode(UUID.self, forKey: .instrument))
        case .audioLoop:  self = .audioLoop(try c.decode(UUID.self, forKey: .audioLoop))
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .midi:                try c.encode(Empty(), forKey: .midi)
        case .instrument(let id):  try c.encode(id, forKey: .instrument)
        case .audioLoop(let id):   try c.encode(id, forKey: .audioLoop)
        }
    }
}

// MARK: - ChannelSource (v1.16.0, Codex M4)

/// Quelle eines Rack-Kanals — genau eine: ein AU-Instrument (noch keins gewählt = nil) oder
/// der Loop-Spieler. Presetformat: Pflichtschlüssel `source` —
/// `{"instrument":{…}}` / `{"instrument":{}}` (leer) bzw. `{"audioLoop":{…}}`.
enum ChannelSource: Equatable {
    case instrument(PluginRef?)
    case audioLoop(AudioLoopSettings)
    /// Aux-Kanal (v1.19.0, Multi-Out wie in Logic): gespeist von einem weiteren Ausgangsbus des
    /// Instruments eines anderen Kanals. Keine Spur spielt auf einen Aux.
    case aux(AuxInput)
    /// Bus-Kanal (v1.20.158, Send/Return wie in Logic): gespeist von den Sends anderer Kanäle,
    /// eigene Effekte, Fader, Panorama, EQ. Keine Spur spielt auf einen Bus. Format `{"bus":{}}`.
    case bus
    /// Lineare Audiospur (v1.20.167): Regionen auf dem Zeitstrahl, Material von der Platte.
    /// Format `{"audioLinear":{…}}`; steht in der Projektdatei unter `linearChannels`.
    case audioLinear(LinearAudioSettings)

    var isAudioLinear: Bool { if case .audioLinear = self { return true } else { return false } }
    var isBus: Bool { if case .bus = self { return true } else { return false } }
    var isAudioLoop: Bool { if case .audioLoop = self { return true } else { return false } }
    var isAux: Bool { if case .aux = self { return true } else { return false } }
    /// Instrumentenkanal (Ziel von Noten-/CC-Spuren). Positiv geprüft: Aux ist keiner.
    var isInstrument: Bool { if case .instrument = self { return true } else { return false } }
}

/// Eingang eines Aux-Kanals: Ausgangsbus `bus` (≥ 1; Bus 0 ist der Hauptausgang des Kanals)
/// des Instruments auf Kanal `channel`. Presetformat `{"aux":{"channel":"<uuid>","bus":3}}`,
/// beide Pflicht. Zeigt er ins Leere (Kanal fehlt, kein Instrument, Bus fehlt), bleibt der Aux
/// stumm und lässt sich neu zuordnen.
struct AuxInput: Codable, Equatable {
    var channel: UUID
    var bus: Int

    init(channel: UUID, bus: Int) { self.channel = channel; self.bus = bus }

    private enum CodingKeys: String, CodingKey { case channel, bus }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        channel = try c.decode(UUID.self, forKey: .channel)
        bus = try c.decode(Int.self, forKey: .bus)
        guard bus >= 1 else {
            throw DecodingError.dataCorruptedError(forKey: .bus, in: c, debugDescription: "aux.bus: ≥ 1 erwartet")
        }
    }
}

extension ChannelSource: Codable {
    private enum CodingKeys: String, CodingKey { case instrument, audioLoop, aux, bus, audioLinear }
    private struct Empty: Codable {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard c.allKeys.count == 1, let key = c.allKeys.first else {
            throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath,
                                                    debugDescription: "source: genau ein Fall erwartet"))
        }
        switch key {
        case .instrument:
            // Leeres Objekt = noch kein Instrument gewählt.
            if (try? c.decode(Empty.self, forKey: .instrument)) != nil,
               (try? c.decode(PluginRef.self, forKey: .instrument)) == nil {
                self = .instrument(nil)
            } else {
                self = .instrument(try c.decode(PluginRef.self, forKey: .instrument))
            }
        case .audioLoop:
            self = .audioLoop(try c.decode(AudioLoopSettings.self, forKey: .audioLoop))
        case .aux:
            self = .aux(try c.decode(AuxInput.self, forKey: .aux))
        case .bus:
            _ = try c.decode(Empty.self, forKey: .bus)
            self = .bus
        case .audioLinear:
            self = .audioLinear(try c.decode(LinearAudioSettings.self, forKey: .audioLinear))
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .instrument(let ref?): try c.encode(ref, forKey: .instrument)
        case .instrument(nil):      try c.encode(Empty(), forKey: .instrument)
        case .audioLoop(let s):     try c.encode(s, forKey: .audioLoop)
        case .aux(let a):           try c.encode(a, forKey: .aux)
        case .bus:                  try c.encode(Empty(), forKey: .bus)
        case .audioLinear(let s):   try c.encode(s, forKey: .audioLinear)
        }
    }
}
