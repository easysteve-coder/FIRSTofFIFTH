import Foundation

// Lineare Audiospur (v1.20.167, Etappe 3b): ein Rack-Kanal mit Regionen auf dem Zeitstrahl.
// Das Material liegt in Dateien (CAF) auf der Platte, die Regionen verweisen darauf.
//
// Presetformat: Quelle `{"audioLinear":{…}}`. Solche Kanäle stehen im eigenen optionalen
// Schlüssel `linearChannels` der Projektdatei, nicht in `instruments` — ältere Versionen
// ignorieren ihn und öffnen das Projekt ohne die Audiospuren.

/// Eine Region: Ausschnitt einer Datei an fester Lage im Stück.
struct AudioRegionRef: Codable, Equatable, Identifiable, Sendable {
    var takes: RegionTakes<AudioRegionRef>?
    var id = UUID()
    /// Pfad der Datei (absolut). Fehlt sie dort, sucht FoF im Aufnahmeordner nach dem Namen.
    var file: String
    /// Lage im Stück in Pulsen (96 je Ganze); Bruchteile erlaubt (Aufnahme beginnt samplegenau).
    var start: Double {
        didSet {
            // The first pass may start partway through the cycle. Move the alternatives
            // by the same delta, retaining that offset when switching passes.
            guard start != oldValue, var stack = takes else { return }
            for i in stack.others.indices {
                let p = stack.others[i].start + (start - oldValue)
                stack.others[i].start = max(0, min(Self.maxStartPulses, p))
            }
            takes = stack
        }
    }
    /// Anfang und Länge in Frames der Datei.
    var offset: Int = 0
    var length: Int
    /// Abtastrate der Datei (Frames → Zeit).
    var sampleRate: Double
    var gain: Float = 1
    /// Ein- und Ausblendung in Frames der Region (v1.20.195; linear in der Amplitude, Summe ≤ Länge).
    var fadeIn: Int = 0
    var fadeOut: Int = 0

    private enum CodingKeys: String, CodingKey { case id, file, start, offset, length, sampleRate = "rate", gain, fadeIn, fadeOut, takes }

    init(id: UUID = UUID(), file: String, start: Double, offset: Int = 0, length: Int, sampleRate: Double, gain: Float = 1,
         fadeIn: Int = 0, fadeOut: Int = 0) {
        self.id = id; self.file = file; self.start = start; self.offset = offset
        self.length = length; self.sampleRate = sampleRate; self.gain = gain
        self.fadeIn = fadeIn; self.fadeOut = fadeOut
    }

    /// Pegelbereich des Menüs (−60 … +12 dB). Geladene Werte außerhalb bleiben, wie sie sind; das Menü schiebt nie
    /// in die Gegenrichtung (R9u-04).
    static let gainRange: ClosedRange<Float> = 0.001...3.981

    /// Blenden für eine neue Länge, wie `fitFades` sie setzt (Vorschau und Schreiben gleich, R9u-03).
    func fades(forLength n: Int) -> (fadeIn: Int, fadeOut: Int) {
        var c = self; c.length = n; c.fitFades(); return (c.fadeIn, c.fadeOut)
    }

    /// Blenden in die Länge einpassen (nach Kürzen): beide anteilig verkleinern, nie negativ.
    mutating func fitFades() {
        fadeIn = max(0, fadeIn); fadeOut = max(0, fadeOut)
        let sum = fadeIn + fadeOut
        guard sum > length, sum > 0 else { return }
        fadeIn = Int(Double(fadeIn) * Double(length) / Double(sum))
        fadeOut = min(fadeOut, length - fadeIn)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        file = try c.decode(String.self, forKey: .file)
        start = try c.decode(Double.self, forKey: .start)
        offset = try c.decodeIfPresent(Int.self, forKey: .offset) ?? 0
        length = try c.decode(Int.self, forKey: .length)
        sampleRate = try c.decode(Double.self, forKey: .sampleRate)
        gain = try c.decodeIfPresent(Float.self, forKey: .gain) ?? 1
        fadeIn = try c.decodeIfPresent(Int.self, forKey: .fadeIn) ?? 0
        fadeOut = try c.decodeIfPresent(Int.self, forKey: .fadeOut) ?? 0
        try readTakes(.takes, from: c, decoder: decoder)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(takes, forKey: .takes)
        try c.encode(id, forKey: .id); try c.encode(file, forKey: .file); try c.encode(start, forKey: .start)
        if offset != 0 { try c.encode(offset, forKey: .offset) }
        try c.encode(length, forKey: .length); try c.encode(sampleRate, forKey: .sampleRate)
        if gain != 1 { try c.encode(gain, forKey: .gain) }
        if fadeIn != 0 { try c.encode(fadeIn, forKey: .fadeIn) }
        if fadeOut != 0 { try c.encode(fadeOut, forKey: .fadeOut) }
    }

    /// Fachliche Grenzen (Codex R2-08): Umrechnung in Frames und Endframe ohne Überlauf, Blocknummer
    /// passt in die 40 Bit der Vorratskennung.
    static let maxStartPulses: Double = 2_147_483_648
    static let maxFileFrames = 1 << 40
    static let rateRange: ClosedRange<Double> = 8_000...384_000

    var isValid: Bool {
        guard start.isFinite, start >= 0, start <= Self.maxStartPulses, sampleRate.isFinite,
              Self.rateRange.contains(sampleRate), gain.isFinite, !file.isEmpty,
              offset >= 0, length > 0, offset < Self.maxFileFrames, length < Self.maxFileFrames,
              fadeIn >= 0, fadeOut >= 0, fadeIn <= length, fadeOut <= length - fadeIn else { return false }
        return offset + length <= Self.maxFileFrames
    }
}

/// Einstellungen eines linearen Audiokanals.
struct LinearAudioSettings: Codable, Equatable {
    /// Erster Eingangskanal (0-basiert); `stereo`: dazu der folgende.
    var input: Int = 0
    var stereo: Bool = false
    var regions: [AudioRegionRef] = []
    /// Eingang mithören (v1.20.321): über den Kanal, vor den Effekten; optionaler Schlüssel `monitor`.
    var monitor: Bool = false
    /// Gate (v1.20.321): am Eingang vor Mithören und Aufnahme, vor oder nach dem Fader; optionaler Schlüssel `gate`.
    var gate = GateSettings()
    /// Farbe der Spur (15.12.2026): Index in `VintageTheme.trackColors`; nil = nach der Lage unter den Audiospuren.
    /// Optionaler Schlüssel `color` (ältere Versionen überspringen ihn).
    var colorIndex: Int? = nil

    static let maxRegions = 4096

    private enum CodingKeys: String, CodingKey { case input, stereo, regions, monitor, gate, color }

    init(input: Int = 0, stereo: Bool = false, regions: [AudioRegionRef] = []) {
        self.input = input; self.stereo = stereo; self.regions = regions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        input = try c.decodeIfPresent(Int.self, forKey: .input) ?? 0
        stereo = try c.decodeIfPresent(Bool.self, forKey: .stereo) ?? false
        // Einzelne kaputte Regionen fallen weg, der Kanal bleibt.
        regions = try c.decodeIfPresent([Lossy].self, forKey: .regions)?.compactMap(\.value) ?? []
        monitor = (try? c.decodeIfPresent(Bool.self, forKey: .monitor)) ?? false
        gate = (try? c.decodeIfPresent(GateSettings.self, forKey: .gate)) ?? GateSettings()
        colorIndex = (try? c.decodeIfPresent(Int.self, forKey: .color)).flatMap { $0 }
        // Kennungen eindeutig (R9e-09): eine doppelte bekommt eine neue, Lage und Inhalt bleiben.
        var seen = Set<UUID>()
        for i in regions.indices where !seen.insert(regions[i].id).inserted {
            regions[i].id = UUID(); seen.insert(regions[i].id)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if input != 0 { try c.encode(input, forKey: .input) }
        if stereo { try c.encode(true, forKey: .stereo) }
        if !regions.isEmpty { try c.encode(regions, forKey: .regions) }
        if monitor { try c.encode(true, forKey: .monitor) }
        if gate != GateSettings() { try c.encode(gate, forKey: .gate) }
        if let colorIndex { try c.encode(colorIndex, forKey: .color) }
    }

    mutating func clamp() {
        input = max(0, min(63, input))
        if let i = colorIndex { colorIndex = ((i % 16) + 16) % 16 }
        gate.clamp()
        regions = Array(regions.filter(\.isValid).prefix(Self.maxRegions))
    }

    private struct Lossy: Decodable {
        let value: AudioRegionRef?
        init(from decoder: Decoder) throws {
            if let c = try? decoder.container(keyedBy: TakeKey.self), c.contains(.takes) {
                value = try AudioRegionRef(from: decoder)
            } else { value = try? AudioRegionRef(from: decoder) }
        }
        private enum TakeKey: CodingKey { case takes }
    }
}

extension InstrumentChannelData {
    /// Einstellungen eines linearen Audiokanals (nil bei anderen Kanälen). Setzen wirkt nur dort.
    var audioLinear: LinearAudioSettings? {
        get { if case .audioLinear(let s) = source { return s } else { return nil } }
        set { if case .audioLinear = source, let s = newValue { source = .audioLinear(s) } }
    }
}

extension AudioRegionRef {
    /// Lage in Frames des Stücks bei `framesPerPulse` (Abtastrate des Ausgangs, Tempo).
    func songFrames(framesPerPulse: Double) -> Int { Int((start * framesPerPulse).rounded()) }

    /// Länge in Pulsen beim Tempo `bpm` (Anzeige).
    func pulses(bpm: Double) -> Double {
        Double(length) / sampleRate * bpm / 60 * 24
    }
}
