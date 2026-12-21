import Foundation
import AppKit
import Combine
import UniformTypeIdentifiers

// MARK: - PresetManager

/// Handles preset serialization, file-panel I/O, and recent-files bookmark management.
/// Owns no published state — all @Published properties remain on SequencerEngine.
/// SequencerEngine holds one instance: `private let presetManager = PresetManager()`.
final class PresetManager {

    // MARK: - Constants

    static let recentFilesKey = "recentPresetBookmarks"
    static let maxRecent      = 10

    // MARK: - Preset File Format

    /// Tempo und Swing aus einer Datei in den Bereichen der Bedienung (Codex R28b-01, R28c-01):
    /// 20…300 BPM wie `setBPM`; Swing in der gespeicherten Einheit 50…75 (der Regler zeigt
    /// 0…100 % = 50 + Anzeige/4, ebenso der KI-Eingang); nicht endlich → 120 BPM bzw. 50.
    /// Ohne diese Grenze ließ BPM 0 die Pulsdauer unendlich werden und den Tick abbrechen.
    static let swingRange = 50.0...75.0
    static func validTempo(bpm: Double, swing: Double) -> (bpm: Double, swing: Double) {
        (bpm.isFinite ? min(300, max(20, bpm)) : 120,
         swing.isFinite ? min(swingRange.upperBound, max(swingRange.lowerBound, swing)) : 50)
    }

    struct PresetFile: Codable {
        var bpm:      Double
        var swing:    Double
        var patterns: [Pattern]
        /// Instrumentenkanäle (v1.13.0). Optional: fehlt in Presets bis v1.12.23 und
        /// in Projekten ohne gehostete Instrumente.
        var instruments: [InstrumentChannelData]?
        /// Summenpegel des Racks (v1.13.1), 0 … 1. Optional; fehlt → 1.
        var masterVolume: Float?
        /// Song (v1.14.0). Optional; fehlt → leerer Song, Song-Modus aus.
        var song: Song?
        /// Material der Audio-Loop-Kanäle (v1.15.0). Optional.
        var audioLoops: [AudioLoopFile]?
        var looperPedal: LooperPedal?
        /// Lineare Audiokanäle (v1.20.167), getrennt von `instruments`: ältere Versionen ignorieren sie.
        var linearChannels: [InstrumentChannelData]?
        /// Taktart (v1.18.12), z. B. "7/8". Optional; fehlt → 4/4 (nur geschrieben, wenn ≠ 4/4).
        /// Seit v1.18.24 Vorgabe für Patterns ohne eigenen Schlüssel (ältere Dateien); geschrieben
        /// wird die Taktart des aktuellen Patterns (für ältere FoF-Versionen).
        var timeSignature: TimeSignature?
        /// Patternwechsel ohne Song (v1.18.24, Entscheidung E3): "bar" = nächster Taktstrich,
        /// "track1" = Ende von Spur 1. Optional; fehlt → "track1" (bisheriges Verhalten).
        var patternSwitch: String?
        /// Ansicht (v1.20.163): "arrangement" oder "pattern". Optional; fehlt → Pattern-Ansicht.
        var view: String?
        /// Aufteilung (v1.20.366, Plan A2): "split", "arrangement", "pattern". Optional; fehlt → aus `view`
        /// („arrangement“ → geteilt, sonst Pattern). `view` wird weiter geschrieben, damit ältere Versionen passend öffnen.
        var layout: String?
        /// Lineare MIDI-Spuren (v1.20.220, Etappe 5). Optional; ältere Versionen ignorieren den Schlüssel.
        var linearMIDI: [TrackData]?
        /// Spuren mit aufgeklappter Automation im Arrangement (Plan B2, v1.20.381): Zeilen-, Kanal- bzw. Spur-IDs.
        /// Optional; ältere Versionen ignorieren den Schlüssel, fehlt er, ist alles zugeklappt.
        var automationOpen: [UUID]?
        /// Arrangement als Zeitachse (Z2a-3b, v1.20.406): mit ihm steht in `song` nur der Wächter (`SongSentinel`),
        /// `song` trägt dann nur den Modus. Ältere Versionen scheitern am Wächter (Szenenformat 3).
        var arrangement: ArrangementModel?

        init(bpm: Double, swing: Double, patterns: [Pattern], instruments: [InstrumentChannelData]? = nil,
             masterVolume: Float? = nil, song: Song? = nil, audioLoops: [AudioLoopFile]? = nil,
             linearChannels: [InstrumentChannelData]? = nil, timeSignature: TimeSignature? = nil,
             patternSwitch: String? = nil, view: String? = nil, layout: String? = nil, linearMIDI: [TrackData]? = nil,
             automationOpen: [UUID]? = nil, arrangement: ArrangementModel? = nil, looperPedal: LooperPedal? = nil) {
            self.looperPedal = looperPedal
            self.bpm = bpm; self.swing = swing; self.patterns = patterns; self.instruments = instruments
            self.masterVolume = masterVolume; self.song = song; self.audioLoops = audioLoops
            self.linearChannels = linearChannels; self.timeSignature = timeSignature; self.patternSwitch = patternSwitch
            self.view = view; self.layout = layout; self.linearMIDI = linearMIDI; self.automationOpen = automationOpen
            self.arrangement = arrangement
        }

        enum CodingKeys: String, CodingKey {
            case bpm, swing, patterns, instruments, masterVolume, song, audioLoops, looperPedal, linearChannels, timeSignature,
                 patternSwitch, view, layout, linearMIDI, automationOpen, arrangement
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            bpm = try c.decode(Double.self, forKey: .bpm)
            swing = try c.decode(Double.self, forKey: .swing)
            patterns = try c.decode([Pattern].self, forKey: .patterns)
            instruments = try c.decodeIfPresent([InstrumentChannelData].self, forKey: .instruments)
            masterVolume = try c.decodeIfPresent(Float.self, forKey: .masterVolume)
            looperPedal = try c.decodeIfPresent(LooperPedal.self, forKey: .looperPedal)
            audioLoops = try c.decodeIfPresent([AudioLoopFile].self, forKey: .audioLoops)
            linearChannels = try c.decodeIfPresent([InstrumentChannelData].self, forKey: .linearChannels)
            timeSignature = try c.decodeIfPresent(TimeSignature.self, forKey: .timeSignature)
            patternSwitch = try c.decodeIfPresent(String.self, forKey: .patternSwitch)
            view = try c.decodeIfPresent(String.self, forKey: .view)
            layout = try c.decodeIfPresent(String.self, forKey: .layout)
            linearMIDI = try c.decodeIfPresent([TrackData].self, forKey: .linearMIDI)
            automationOpen = try c.decodeIfPresent([UUID].self, forKey: .automationOpen)
            // Dateipaar (Codex 118 §.401): Arrangement nur mit Wächter, beide streng; ohne Arrangement der Altsong (an
            // einem Wächter ohne Arrangement scheitert dessen Leser an Version 3). Kein Rückfall bei Fehlern.
            if c.contains(.arrangement) {
                arrangement = try c.decode(ArrangementFile.self, forKey: .arrangement).model
                guard c.contains(.song) else {
                    throw DecodingError.keyNotFound(CodingKeys.song, .init(codingPath: c.codingPath,
                                                                           debugDescription: "arrangement without song guard"))
                }
                song = Song(enabled: try c.decode(SongSentinel.self, forKey: .song).enabled)
            } else {
                arrangement = nil
                // Vorhanden muss der Song lesbar sein, auch `null` ist ein Fehler (Codex 125-8); fehlt er, kein Song.
                song = c.contains(.song) ? try c.decode(Song.self, forKey: .song) : nil
            }
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(bpm, forKey: .bpm)
            try c.encode(swing, forKey: .swing)
            try c.encode(patterns, forKey: .patterns)
            try c.encodeIfPresent(instruments, forKey: .instruments)
            try c.encodeIfPresent(masterVolume, forKey: .masterVolume)
            try c.encodeIfPresent(looperPedal, forKey: .looperPedal)
            try c.encodeIfPresent(audioLoops, forKey: .audioLoops)
            try c.encodeIfPresent(linearChannels, forKey: .linearChannels)
            try c.encodeIfPresent(timeSignature, forKey: .timeSignature)
            try c.encodeIfPresent(patternSwitch, forKey: .patternSwitch)
            try c.encodeIfPresent(view, forKey: .view)
            try c.encodeIfPresent(layout, forKey: .layout)
            try c.encodeIfPresent(linearMIDI, forKey: .linearMIDI)
            try c.encodeIfPresent(automationOpen, forKey: .automationOpen)
            if let arrangement {
                // Wächter auch bei leerem Modell; keine Wiedergabefassung (Nachlauf, Neustarts) in der Datei.
                try c.encode(ArrangementFile(arrangement), forKey: .arrangement)
                try c.encode(SongSentinel(enabled: song?.enabled ?? false), forKey: .song)
            } else {
                try c.encodeIfPresent(song, forKey: .song)
            }
        }
    }

    // MARK: - Decode Result

    enum DecodeResult {
        /// Full wrapper format — bpm, swing, and patterns are all present.
        case modern(PresetFile)
        /// Legacy format (pre-wrapper) — only patterns were serialized.
        /// Callers should preserve the current bpm and swing values.
        case legacy(patterns: [Pattern])
    }

    // MARK: - Encode

    /// Encodes engine state into JSON data.
    /// Returns nil on encoding failure; caller is responsible for setting an error message.
    func encode(bpm: Double, swing: Double, patterns: [Pattern],
                instruments: [InstrumentChannelData] = [], masterVolume: Float = 1,
                song: Song = Song(), audioLoops: [AudioLoopFile] = [],
                timeSignature: TimeSignature = .common, switchOnBar: Bool = false,
                showsArrangement: Bool = false, layout: String? = nil, linearMIDI: [TrackData] = [],
                automationOpen: [UUID] = [], arrangement: ArrangementModel? = nil, looperPedal: LooperPedal? = nil) -> Data? {
        try? JSONEncoder().encode(PresetFile(bpm: bpm, swing: swing, patterns: patterns,
                                             instruments: instruments.filter { !$0.source.isAudioLinear }.nilIfEmpty,
                                             masterVolume: instruments.isEmpty ? nil : masterVolume,
                                             song: song == Song() && arrangement == nil ? nil : song,
                                             audioLoops: audioLoops.isEmpty ? nil : audioLoops,
                                             linearChannels: instruments.filter { $0.source.isAudioLinear }.nilIfEmpty,
                                             timeSignature: timeSignature == .common ? nil : timeSignature,
                                             patternSwitch: switchOnBar ? "bar" : "track1",
                                             view: showsArrangement ? WorkspaceState.arrangementKey
                                                                    : WorkspaceState.patternKey,
                                             layout: layout,
                                             linearMIDI: linearMIDI.isEmpty ? nil : linearMIDI,
                                             automationOpen: automationOpen.isEmpty ? nil : automationOpen,
                                             arrangement: arrangement, looperPedal: looperPedal))
    }

    // MARK: - Decode

    /// Decodes preset JSON; supports the modern wrapper format and the legacy [Pattern] array.
    /// Returns nil if the data cannot be parsed in either format.
    /// Im Fehlerfall wird der Decode-Fehler des zum Dokument passenden Formats geliefert
    /// (Top-Level-Array → Legacy, sonst Wrapper), damit der Nutzer den Grund sieht.
    func decode(_ data: Data) -> Result<DecodeResult, Error> {
        let decoder = JSONDecoder()
        let looksLegacy = data.first(where: { ![0x20, 0x09, 0x0A, 0x0D].contains($0) }) == UInt8(ascii: "[")
        do {
            if looksLegacy {
                return .success(.legacy(patterns: try decoder.decode([Pattern].self, from: data)))
            }
            return .success(.modern(try decoder.decode(PresetFile.self, from: data)))
        } catch {
            return .failure(error)
        }
    }

    /// Kurze, lesbare Beschreibung eines Decode-Fehlers (fehlender Key samt Pfad usw.).
    static func describe(_ error: Error) -> String {
        func path(_ ctx: DecodingError.Context) -> String {
            let p = ctx.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }
                .joined(separator: ".")
            return p.isEmpty ? "root" : p
        }
        guard let e = error as? DecodingError else { return error.localizedDescription }
        switch e {
        case .keyNotFound(let key, let ctx):  return "missing key '\(key.stringValue)' at \(path(ctx))"
        case .typeMismatch(_, let ctx):       return "wrong type at \(path(ctx))"
        case .valueNotFound(_, let ctx):      return "missing value at \(path(ctx))"
        case .dataCorrupted(let ctx):         return "invalid data at \(path(ctx)): \(ctx.debugDescription)"
        @unknown default:                     return error.localizedDescription
        }
    }

    // MARK: - Recent Files (security-scoped bookmarks)

    /// Loads the recent-files list from UserDefaults. Silently drops stale or missing entries.
    func loadBookmarks() -> [URL] {
        guard let list = UserDefaults.standard.array(forKey: Self.recentFilesKey) as? [Data] else {
            return []
        }
        return list.compactMap { data in
            var stale = false
            guard let url = Bookmarks.resolve(data, stale: &stale) else { return nil }
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
    }

    /// Persists a URL to the front of the recent-files list, deduplicating by path.
    func addToBookmarks(_ url: URL) {
        guard let bookmark = Bookmarks.make(url) else { return }

        var list = UserDefaults.standard.array(forKey: Self.recentFilesKey) as? [Data] ?? []
        // Remove existing entry for the same path (move-to-front on re-open).
        list = list.filter { data in
            var stale = false
            guard let existing = Bookmarks.resolve(data, stale: &stale) else { return false }
            return existing.path != url.path
        }
        list.insert(bookmark, at: 0)
        if list.count > Self.maxRecent { list = Array(list.prefix(Self.maxRecent)) }
        UserDefaults.standard.set(list, forKey: Self.recentFilesKey)
    }

    /// Removes all recent-files bookmarks from UserDefaults.
    func clearBookmarks() {
        UserDefaults.standard.removeObject(forKey: Self.recentFilesKey)
    }

    // MARK: - File Panels

    /// Shows NSSavePanel and writes data to the chosen location on confirmation.
    /// Returns the saved URL, or nil if the user cancelled. Throws on write failure.
    func chooseSaveURL(title: String, suggestedName: String, current: URL? = nil) -> URL? {
        let panel = NSSavePanel()
        panel.title                = title
        panel.directoryURL         = FoFFolders.start(.projects, near: current, german: FoFFolders.german)   // v1.20.157
        panel.allowedContentTypes  = [.fofProject]
        panel.nameFieldStringValue = suggestedName
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url
    }

    /// Setzt kodierte Loops in ein ohne Loops kodiertes Preset ein (Hintergrund, v1.16.1).
    /// Gleicher Schlüssel und gleiche Kodierung wie `encode`; nil bei Fehler.
    static func merge(_ base: Data, audioLoops: [AudioLoopFile]) -> Data? {
        guard !audioLoops.isEmpty else { return base }
        guard var obj = (try? JSONSerialization.jsonObject(with: base)) as? [String: Any],
              let loops = try? JSONEncoder().encode(audioLoops),
              let loopsObj = try? JSONSerialization.jsonObject(with: loops) else { return nil }
        obj["audioLoops"] = loopsObj   // Schlüssel von `PresetFile.audioLoops`
        return try? JSONSerialization.data(withJSONObject: obj)
    }

    /// Shows NSOpenPanel and reads the selected file.
    /// Returns (data, url), or nil if the user cancelled. Throws on read failure.
    func runOpenPanel(title: String, current: URL? = nil) throws -> (data: Data, url: URL)? {
        let panel = NSOpenPanel()
        panel.title                   = title
        panel.directoryURL            = FoFFolders.start(.projects, near: current, german: FoFFolders.german)
        // Projekte heißen seit v1.20.20 `.fof`; ältere `.json`-Dateien öffnen weiter.
        panel.allowedContentTypes     = [.fofProject, .json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        let data = try Data(contentsOf: url)
        return (data, url)
    }
}

// MARK: - Dateityp

extension UTType {
    /// Projektdatei von FIRSTofFIFTH (v1.20.20): Endung `.fof`, Inhalt JSON wie bisher. In
    /// `Support/Info.plist` als eigener Typ angemeldet, damit der Finder sie mit FoF öffnet.
    static let fofProject = UTType(exportedAs: "com.firstoffifth.project", conformingTo: .data)
}

extension Array {
    /// nil statt eines leeren Felds (optionale Schlüssel nur bei Inhalt schreiben).
    var nilIfEmpty: [Element]? { isEmpty ? nil : self }
}
