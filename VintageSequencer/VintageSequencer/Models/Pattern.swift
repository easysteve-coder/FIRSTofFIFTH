import Foundation
import Combine

final class Pattern: ObservableObject, Identifiable {
    let id = UUID()
    /// Pattern-Plätze A–P (v1.14.0; bis v1.13.19 A–D).
    static let slotNames: [String] = (0..<16).map { String(UnicodeScalar(UInt8(65 + $0))) }
    @Published var name:   String
    @Published var tracks: [TrackData]

    /// Monotoner Zähler für Track-Nummerierung (v1.9.1, Slice A).
    /// Wird bei jedem neu angelegten Track gelesen und anschließend um 1
    /// erhöht. Dadurch entstehen nach Löschungen keine doppelten
    /// „Track N"-Namen mehr. Nicht @Published — kein UI-Redraw nötig.
    var nextTrackOrdinal: Int

    /// Taktart dieses Patterns (v1.18.24, Konzept Taktart und Zeit, Entscheidung E1). Geschrieben
    /// wird sie über die Engine (`setTimeSignatureUndoable`), nie direkt aus einer View. Der Tick
    /// übernimmt sie beim Öffnen eines Abschnitts (Patternstart).
    var timeSignature: TimeSignature = .common { didSet { if oldValue != timeSignature { meterChanged.send() } } }
    /// Meldet jede Änderung der Taktart samt Gruppierung (Main), z. B. für die Vorschau der Step-Zeilen im Arrangement
    /// (Codex 159-3): die Gruppen-Steps hängen an der Gruppierung, ohne dass sich eine Lane ändert.
    let meterChanged = PassthroughSubject<Void, Never>()
    /// Beim Laden: stand ein eigener Schlüssel in der Datei? Fehlt er, löst der Ladepfad einmalig
    /// auf die Projekttaktart der Datei auf (nicht gespeichert).
    var timeSignatureFromFile = false

    init(name: String, trackCount: Int = 4) {
        self.name   = name
        self.tracks = (0..<trackCount).map { i in
            TrackData(name: "Track \(i + 1)",
                      stepCount: 16,
                      midiChannel: i + 1,
                      colorIndex: i)
        }
        self.nextTrackOrdinal = trackCount + 1
    }
}

// MARK: - Zeilen (v1.18.6, Codex A17-12)

extension Pattern {
    /// Die 16 leeren Plätze eines neuen Projekts; Zeile n ist in allen Patterns dieselbe.
    /// `trackCount`: Spuren je Pattern; neue Projekte beginnen leer (v1.20.473, Stephan), die Engine-Grundform für Tests
    /// behält vier.
    static func defaultSlots(trackCount: Int = 4) -> [Pattern] {
        let slots = slotNames.map { Pattern(name: $0, trackCount: trackCount) }
        assignMissingRows(slots, all: true)
        return slots
    }

    /// Vergibt Zeilen nach Zeilennummer: Spur n jedes Patterns bekommt dieselbe Zeile.
    /// `all: false` (Laden) betrifft nur Spuren ohne Zeile aus der Datei; trägt eine
    /// andere Spur an derselben Nummer schon eine, wird sie übernommen.
    /// Zeilen nach Name und Spurart (v1.20.85): „Kick“ in A und „Kick“ in B teilen eine Zeile,
    /// unabhängig von der Position. Zwei gleichnamige Spuren in einem Pattern bekommen je eine
    /// eigene Zeile (die zweite teilt sich mit der zweiten gleichnamigen der anderen Patterns).
    /// `known`: schon vorhandene Zeilen je Schlüssel, die zuerst vergeben werden.
    static func rowKey(_ t: TrackData) -> String { "\(t.lane.kind.rawValue)|\(t.name.lowercased())" }

    static func assignRowsByName(_ patterns: [Pattern], known: [String: [UUID]] = [:]) {
        var rows = known
        for p in patterns {
            var seen: [String: Int] = [:]
            for t in p.tracks {
                let key = rowKey(t)
                let k = seen[key, default: 0]
                seen[key] = k + 1
                var list = rows[key, default: []]
                if k < list.count { t.row = list[k] } else { t.row = UUID(); list.append(t.row); rows[key] = list }
            }
        }
    }

    /// Vorhandene Zeilen je Schlüssel (in Patternfolge, je Pattern in Spurfolge).
    static func rowsByName(_ patterns: [Pattern]) -> [String: [UUID]] {
        var rows: [String: [UUID]] = [:]
        for p in patterns {
            var seen: [String: Int] = [:]
            for t in p.tracks {
                let key = rowKey(t)
                let k = seen[key, default: 0]
                seen[key] = k + 1
                var list = rows[key, default: []]
                if k >= list.count, !list.contains(t.row) { list.append(t.row); rows[key] = list }
            }
        }
        return rows
    }

    static func assignMissingRows(_ patterns: [Pattern], all: Bool = false) {
        let depth = patterns.map(\.tracks.count).max() ?? 0
        for n in 0..<depth {
            let tracks = patterns.compactMap { n < $0.tracks.count ? $0.tracks[n] : nil }
            let missing = tracks.filter { all || !$0.rowFromFile }
            guard !missing.isEmpty else { continue }
            let known = all ? nil : tracks.first(where: { $0.rowFromFile })?.row
            let used = Set(tracks.filter { !all && $0.rowFromFile }.map(\.row))
            let r = known.flatMap { used.count == 1 ? $0 : nil } ?? UUID()
            for t in missing { t.row = r }
        }
    }
}

extension Pattern: Codable {
    enum CodingKeys: String, CodingKey { case name, tracks, nextTrackOrdinal, timeSignature, grouping }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name,             forKey: .name)
        try c.encode(tracks,           forKey: .tracks)
        try c.encode(nextTrackOrdinal, forKey: .nextTrackOrdinal)
        try c.encode(timeSignature,    forKey: .timeSignature)   // immer: Fehlen heißt „Projektvorgabe"
        // Gruppierung (v1.18.30) im eigenen Schlüssel: ältere Versionen lesen „7/8" weiter.
        try c.encodeIfPresent(timeSignature.grouping.map(TimeSignature.groupingText), forKey: .grouping)
    }

    convenience init(from decoder: Decoder) throws {
        let c      = try decoder.container(keyedBy: CodingKeys.self)
        let name   = try c.decode(String.self,       forKey: .name)
        let tracks = try c.decode([TrackData].self,  forKey: .tracks)
        self.init(name: name, trackCount: tracks.count)
        self.tracks = tracks
        // Taktart je Pattern (v1.18.24). Optional; fehlt → Projekttaktart der Datei (Ladepfad).
        if var m = try c.decodeIfPresent(TimeSignature.self, forKey: .timeSignature) {
            m.grouping = ((try? c.decodeIfPresent(String.self, forKey: .grouping)) ?? nil)
                .flatMap(TimeSignature.parseGrouping)
            timeSignature = m.clamped; timeSignatureFromFile = true
        }

        // Legacy-Patch (v1.9.1): Tracks ohne persistierten colorIndex (Sentinel -1)
        // bekommen ihren Array-Positionsindex zugewiesen, damit das bisherige
        // optische Erscheinungsbild alter Presets erhalten bleibt.
        for (i, td) in self.tracks.enumerated() where td.colorIndex < 0 {
            td.colorIndex = i
        }

        // nextTrackOrdinal: in Legacy-Presets nicht vorhanden. Sinnvoller Default
        // ist max(tracks.count, aus Namen extrahiertes Maximum) + 1, damit beim
        // nächsten Add keine Namenskollision mit existierenden „Track N"-Namen
        // entsteht.
        if let persisted = try c.decodeIfPresent(Int.self, forKey: .nextTrackOrdinal) {
            self.nextTrackOrdinal = min(Pattern.maxTrackOrdinal, max(persisted, tracks.count + 1))
        } else {
            self.nextTrackOrdinal = min(Pattern.maxTrackOrdinal, max(
                Pattern.extractMaxOrdinal(from: tracks),
                tracks.count
            ) + 1)
        }
    }

    /// Obergrenze des Spurzählers (Codex R28b-06): eine Datei mit riesigem Zähler oder einem
    /// Namen „Track 9223372036854775807“ darf beim Öffnen oder beim nächsten Einfügen nicht
    /// überlaufen. Namen jenseits der Grenze bleiben, zählen aber nicht mit.
    static let maxTrackOrdinal = 999_999

    /// Nummer der nächsten neuen Spur, ohne den Zähler zu verändern: der Zähler, bei
    /// ausgeschöpftem Zähler die kleinste freie Nummer (R28c-07/R28d-03). Spur und Mixer-Kanal
    /// einer Audio-Loop-Spur nehmen ihren Namen aus derselben Vergabe.
    var ordinalForNewTrack: Int {
        nextTrackOrdinal < Pattern.maxTrackOrdinal ? nextTrackOrdinal : Pattern.firstFreeOrdinal(in: tracks)
    }

    /// Kleinste Nummer ≥ 1, die keine Spur als letzte Zahl im Namen trägt.
    static func firstFreeOrdinal(in tracks: [TrackData]) -> Int {
        let used = Set(tracks.compactMap { $0.name.split(separator: " ").last.flatMap { Int($0) } })
        var n = 1
        while used.contains(n) { n += 1 }
        return n
    }

    /// Extrahiert die höchste Zahl N aus Namen der Form „Track N" oder „Spur N".
    /// Namen ohne diese Form werden ignoriert. Nur Legacy-Decode-Pfad.
    private static func extractMaxOrdinal(from tracks: [TrackData]) -> Int {
        var best = 0
        for t in tracks {
            let parts = t.name.split(separator: " ")
            guard parts.count >= 2, let n = Int(parts.last!), n < maxTrackOrdinal else { continue }
            if n > best { best = n }
        }
        return best
    }
}
