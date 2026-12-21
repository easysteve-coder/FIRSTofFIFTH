import Foundation

// MARK: - Zeitachse Z2a-3b (v1.20.406, Bauplan Codex 118 §.401)
//
// Dateipaar am Projektrand: `arrangement` (v1, streng) und im Schlüssel `song` ein Wächter
// `{"enabled": …, "scenes": {"v": 3, "list": []}}`. Der bisherige Song-Leser scheitert an v3 (ältere Programmversionen
// öffnen die Datei nicht, statt das Stück still zu verlieren). Keine zweite Quelle für Schleife, Cycle oder Phase: die
// stehen nur im Arrangement. `enabled` ist der gespeicherte Modus (Fokus).

/// Gemeinsame Umschaltung (Codex 118 §.405): bis dahin erzeugen Laden, KI-Rezept und DAWproject-Import keine Arrangements.
/// Die Wege sind gebaut und werden in Tests mit ausdrücklichem `arrangementMode: true` geprüft.
enum ArrangementSwitch {
    static let isOn = true
}

/// Arrangement in der Datei: Version explizit neben den Modellfeldern, jedes Feld Pflicht außer `cycle`.
struct ArrangementFile: Codable, Equatable {
    static let current = 1
    var model: ArrangementModel

    init(_ model: ArrangementModel) { self.model = model }

    enum CodingKeys: String, CodingKey {
        case v, clips, markers, meters, tempi, cycle, loopsWholePiece, cycleContinuesAtSeam, phase
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let v = try c.decode(Int.self, forKey: .v)
        guard v == Self.current else {
            throw DecodingError.dataCorruptedError(forKey: .v, in: c, debugDescription: "arrangement format \(v) is not supported")
        }
        var m = ArrangementModel()
        m.clips = try c.decode([ArrangementClip].self, forKey: .clips)
        m.markers = try c.decode([ArrangementMarker].self, forKey: .markers)
        m.meters = try c.decode([MeterPoint].self, forKey: .meters)
        m.tempi = try c.decode([TempoPoint].self, forKey: .tempi)
        // Fehlt = kein Cycle; vorhanden muss er lesbar sein (kein stilles Verwerfen wie im Altsong).
        m.cycle = c.contains(.cycle) ? try c.decode(SongCycle.self, forKey: .cycle) : nil
        m.loopsWholePiece = try c.decode(Bool.self, forKey: .loopsWholePiece)
        m.cycleContinuesAtSeam = try c.decode(Bool.self, forKey: .cycleContinuesAtSeam)
        m.phase = try c.decode(ClipPhase.self, forKey: .phase)
        model = m
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.current, forKey: .v)
        try c.encode(model.clips, forKey: .clips)
        try c.encode(model.markers, forKey: .markers)
        try c.encode(model.meters, forKey: .meters)
        try c.encode(model.tempi, forKey: .tempi)
        try c.encodeIfPresent(model.cycle, forKey: .cycle)
        try c.encode(model.loopsWholePiece, forKey: .loopsWholePiece)
        try c.encode(model.cycleContinuesAtSeam, forKey: .cycleContinuesAtSeam)
        try c.encode(model.phase, forKey: .phase)
    }
}

/// Wächter im Schlüssel `song` neben einem Arrangement: nur der Modus; Szenen als leere Liste der Version 3.
struct SongSentinel: Codable, Equatable {
    static let version = 3
    var enabled: Bool

    init(enabled: Bool) { self.enabled = enabled }

    enum CodingKeys: String, CodingKey { case enabled, scenes }
    private enum ScenesKeys: String, CodingKey { case v, list }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        let s = try c.nestedContainer(keyedBy: ScenesKeys.self, forKey: .scenes)
        let v = try s.decode(Int.self, forKey: .v)
        guard v == Self.version else {
            throw DecodingError.dataCorruptedError(forKey: .v, in: s, debugDescription: "song guard \(v) is not \(Self.version)")
        }
        var list = try s.nestedUnkeyedContainer(forKey: .list)
        guard list.count == 0, list.isAtEnd else {
            throw DecodingError.dataCorruptedError(in: list, debugDescription: "song guard must not carry scenes")
        }
        // Weitere Song-Felder wären eine zweite Quelle (Schleife, Cycle, Phase): Fehler.
        let all = try decoder.container(keyedBy: AnyKey.self)
        if let extra = all.allKeys.first(where: { $0.stringValue != "enabled" && $0.stringValue != "scenes" }) {
            throw DecodingError.dataCorruptedError(forKey: extra, in: all, debugDescription: "song guard has extra key")
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        var s = c.nestedContainer(keyedBy: ScenesKeys.self, forKey: .scenes)
        try s.encode(Self.version, forKey: .v)
        _ = s.nestedUnkeyedContainer(forKey: .list)
    }

    private struct AnyKey: CodingKey {
        var stringValue: String; var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
}

// MARK: - Umwandlung beim Laden (Codex 118 §.401)

extension ArrangementModel {
    /// Altsong einer Datei als Arrangement: gespielte Länge wie heute (`Timeline` + `withTail` aus dem linearen Inhalt der
    /// Datei), dann `migrate` — auch mit Zeilenabweichungen (die gehen mit Bericht verloren). Marker heißen wie im Export:
    /// getrimmter Patternname, sonst der Platzbuchstabe. Wirft bei nicht darstellbarem Ergebnis (keine Kürzung).
    static func convertLegacy(song: Song, patterns: [Pattern], projectMeter: TimeSignature,
                              contentEnd: Double) throws -> (ArrangementModel, ArrangementMigrationReport) {
        // Erst die Datei prüfen (Codex 125-5): Anzahl, Quellen, Längen, Taktarten — keine Rechnung mit ungeprüften Werten,
        // keine Kürzung, kein Umbiegen.
        guard song.scenes.count <= Song.maxScenes else { throw Invalid.clipBounds(UUID()) }
        for sc in song.scenes {
            guard patterns.indices.contains(sc.pattern) else { throw Invalid.pattern(sc.id) }
            guard SongScene.barRange.contains(sc.bars) else { throw Invalid.clipBounds(sc.id) }
            if let m = sc.meter, m.clamped != m { throw Invalid.meters }
            if let b = sc.bpm, SongScene.validBPM(b) != b { throw Invalid.tempi }
            // Zeilenbereiche vor jeder Pulsrechnung (Codex 126): innerhalb des Abschnitts, Quelle vorhanden.
            for cell in sc.rows {
                for r in cell.regions {
                    guard patterns.indices.contains(r.pattern), r.from >= 0, r.from < sc.bars,
                          r.to.map({ $0 > r.from && $0 <= sc.bars }) ?? true else { throw Invalid.clipBounds(sc.id) }
                }
            }
        }
        // Gleiches Pattern, gleiche wirksame, aber eigene gegen geerbte Taktart: heute ein neuer Lauf mit weiterlaufenden
        // Spuren — im Modell nicht darstellbar (Codex 119-7, 125-7).
        let time = Timeline(song: song, patterns: patterns)
        for i in song.scenes.indices.dropFirst()
        where song.scenes[i].pattern == song.scenes[i - 1].pattern && song.scenes[i].meter != song.scenes[i - 1].meter
            && time.meters[i].meter == time.meters[i - 1].meter { throw Invalid.meters }
        // Gespielter Umfang wie im Arrangement, unabhängig vom gespeicherten Fokus (Codex 125-6).
        var s = song
        s.enabled = true
        let played = s.withTail(contentEnd: contentEnd, scenesEnd: time.totalPulses,
                                meter: time.meters.last?.meter ?? projectMeter)
        let playedBars = Timeline(song: played, patterns: patterns).totalBars
        let names = Pattern.slotNames
        let (model, report) = migrate(song: s, patterns: patterns, projectMeter: projectMeter, playedBars: playedBars) { _, scene in
            guard patterns.indices.contains(scene.pattern) else { return "" }
            let n = patterns[scene.pattern].name.trimmingCharacters(in: .whitespacesAndNewlines)
            return n.isEmpty ? (names.indices.contains(scene.pattern) ? names[scene.pattern] : "") : n
        }
        guard report.invalidScenes.isEmpty else { throw Invalid.pattern(UUID()) }
        try model.validate(patternCount: patterns.count)
        return (model, report)
    }
}

extension ArrangementModel {
    /// Altsong samt Nachlauf aus eingehenden Daten (Laden, Codex 118 §.401): erst mit dem MIDI-Ende, dann — falls Audio im
    /// Tempo des umgewandelten Modells länger reicht — noch einmal mit dessen Ende.
    static func convertLegacy(song: Song, patterns: [Pattern], projectMeter: TimeSignature, projectBPM: Double,
                              linearMIDI: [TrackData], channels: [InstrumentChannelData]) throws
        -> (ArrangementModel, ArrangementMigrationReport) {
        var end = SequencerEngine.preparedContentEnd(linearMIDI: linearMIDI, channels: [], arrangement: ArrangementModel(),
                                                     projectBPM: projectBPM)
        var result = try convertLegacy(song: song, patterns: patterns, projectMeter: projectMeter, contentEnd: end)
        let withAudio = SequencerEngine.preparedContentEnd(linearMIDI: linearMIDI, channels: channels,
                                                           arrangement: result.0, projectBPM: projectBPM)
        if withAudio > end {
            end = withAudio
            result = try convertLegacy(song: song, patterns: patterns, projectMeter: projectMeter, contentEnd: end)
        }
        return result
    }
}
