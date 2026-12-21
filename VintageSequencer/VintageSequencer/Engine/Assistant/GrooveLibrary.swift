import Foundation

// MARK: - Groove-Bibliothek (v1.20.327, KI als Drummer Schritt 3)
//
// Echte Drummer aus dem Groove MIDI Dataset (Google, CC BY 4.0), umgewandelt mit `Tools/grooves/convert.py`:
// zweitaktige Beats und eintaktige Fills auf einem 1/16- oder Triolenraster, Timing als Nudge je Schlag, echte
// Anschläge. Die KI wählt nach Stil, Tempo und Variante; FoF setzt daraus Spuren zusammen. Nur Main oder
// Hintergrund (Rezeptprüfung), nie Tick- oder Audiopfad.

struct GrooveHit: Decodable, Equatable, Sendable {
    let step: Int
    let notes: [Int]
    let velocity: Int
    /// Prozent eines Steps, −50 … 50.
    let nudge: Int
    let ratchet: Int

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        step = try c.decode(Int.self)
        notes = try c.decode([Int].self)
        velocity = try c.decode(Int.self)
        nudge = try c.decode(Int.self)
        ratchet = try c.decode(Int.self)
    }
}

struct Groove: Decodable, Equatable, Sendable {
    let style: String
    let name: String
    let bpm: Int
    /// Taktart der Aufnahme, z. B. "4/4", "6/8".
    let meter: String
    /// Steplänge 1/unit: 16 (Sechzehntel) oder 12 (Achteltriolen).
    let unit: Int
    /// Steps je Takt (4/4: 16 bzw. 12; 3/4: 12; 5/8: 10 …).
    let grid: Int
    let cymbal: String
    let drummer: String
    let kind: String
    let bars: Int
    let tracks: [String: [GrooveHit]]

    var isShuffle: Bool { unit == 12 }
}

enum GrooveLibrary {
    /// Spuren in fester Reihenfolge; die Namen gelten in allen Patterns.
    static let trackOrder = ["Kick", "Snare", "Hat", "Toms", "Ride", "Crash"]

    private struct File: Decodable { let grooves: [Groove] }

    /// Einmal gelesen (rund 1 MB), beim ersten Gebrauch.
    static let all: [Groove] = {
        guard let url = Bundle.main.url(forResource: "Grooves", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        return file.grooves.filter { g in
            [12, 16].contains(g.unit) && (1...64).contains(g.grid) && g.grid * g.bars <= 64 && (1...2).contains(g.bars)
                && g.tracks.allSatisfy { name, hits in
                    trackOrder.contains(name) && hits.allSatisfy { h in
                        (0..<g.grid * g.bars).contains(h.step) && (1...127).contains(h.velocity) && abs(h.nudge) <= 50
                            && [1, 2, 4].contains(h.ratchet) && !h.notes.isEmpty && h.notes.allSatisfy { (0...127).contains($0) }
                    }
                }
        }
    }()

    static var styles: [String] { Array(Set(all.map(\.style))).sorted() }

    enum PickError: Error, Equatable {
        case unknownStyle
        case noMatch(String)
        case variantTooHigh(Int)
    }

    /// Kandidaten nach Nähe zum Tempo, bei Gleichstand fest (Name, Drummer, Lage in der Datei): Variante 1 ist der
    /// nächste Groove, Variante 2 der nächstfolgende usw.
    static func candidates(style: String, kind: String, meter: String = "4/4", tempo: Double, cymbal: String?,
                           shuffle: Bool?) -> [Groove] {
        let indexed = all.enumerated().filter { _, g in
            g.style == style && g.kind == kind && g.meter == meter && (cymbal == nil || g.cymbal == cymbal) && (shuffle == nil || g.isShuffle == shuffle)
        }
        return indexed.sorted { a, b in
            let da = abs(Double(a.element.bpm) - tempo), db = abs(Double(b.element.bpm) - tempo)
            return da != db ? da < db : a.offset < b.offset
        }.map(\.element)
    }

    static func pick(style: String, kind: String, meter: String = "4/4", tempo: Double, cymbal: String?, shuffle: Bool?,
                     variant: Int) -> Result<Groove, PickError> {
        guard styles.contains(style) else { return .failure(.unknownStyle) }
        let list = candidates(style: style, kind: kind, meter: meter, tempo: tempo, cymbal: cymbal, shuffle: shuffle)
        if list.isEmpty {
            let inMeter = all.filter { $0.meter == meter && $0.kind == kind }
            if !all.contains(where: { $0.style == style && $0.kind == kind && $0.meter == meter }) {
                let others = Set(inMeter.map(\.style)).sorted().joined(separator: ", ")
                return .failure(.noMatch(others.isEmpty ? "no \(kind)s in \(meter)" : "\(meter) \(kind)s exist in: \(others)"))
            }
            let any = all.filter { $0.style == style && $0.kind == kind && $0.meter == meter }
            let cymbals = Set(any.map(\.cymbal)).sorted().joined(separator: ", ")
            let feels = Set(any.map { $0.isShuffle ? "shuffle" : "straight" }).sorted().joined(separator: ", ")
            return .failure(.noMatch(any.isEmpty ? "no \(kind)s in \(style)" : "\(style) \(kind)s have cymbal \(cymbals), feel \(feels)"))
        }
        guard variant <= list.count else { return .failure(.variantTooHigh(list.count)) }
        return .success(list[variant - 1])
    }

    // MARK: Baukasten für krumme Takte (v1.20.328)

    /// Ein gesetzter Schlag: Noten, Anschlag, Nudge in Prozent eines Steps, Ratchet.
    struct Placed: Equatable, Sendable { var notes: [Int]; var velocity: Int; var nudge: Int; var ratchet: Int }

    /// Übliche Gruppierung in Sechzehnteln, wenn das Pattern keine eigene hat: Achtel- und Sechzehnteltakte in Zweier-
    /// und einer Dreiergruppe am Ende (7/8 = 2+2+3, 5/8 = 3+2), durch drei teilbar in Dreiern (6/8 = 3+3, 9/8 = 3+3+3), Vierteltakte
    /// in Zweiern mit einer Dreiergruppe vorn (5/4 = 3+2, 7/4 = 3+2+2).
    static func groupSixteenths(_ m: TimeSignature) -> [Int] {
        if m.grouping != nil { return m.groupSixteenths }
        let n = m.numerator
        var groups: [Int]
        if n <= 3 { groups = [n] }
        else if m.denominator >= 8 {
            if n % 3 == 0 { groups = Array(repeating: 3, count: n / 3) }
            else if n % 2 == 0 { groups = Array(repeating: 2, count: n / 2) }
            else { groups = Array(repeating: 2, count: (n - 3) / 2) + [3]; if n == 5 { groups = [3, 2] } }
        } else {
            if n % 2 == 0 { groups = Array(repeating: 2, count: n / 2) }
            else { groups = [3] + Array(repeating: 2, count: (n - 3) / 2) }
        }
        return groups.map { $0 * m.sixteenthsPerBeat }
    }

    /// Ein Takt der Taktart `m` aus einem Takt eines geraden 4/4-Grooves (16 Steps): jede Gruppe beginnt mit einer
    /// Rolle des Originals — die erste mit der Eins (Kick), die letzte mit dem Backbeat auf 4, mittlere abwechselnd mit
    /// dem Backbeat auf 2 und der Drei — und spielt den Schlag so weiter, wie der Drummer ihn gespielt hat. Weitere
    /// Schläge in derselben Gruppe kommen abwechselnd von der Drei und der Eins des Originals: kein Backbeat mitten in
    /// einer Gruppe. Anschläge und Timing bleiben die des Spielers. Becken nur auf der Eins.
    static func assembleBar(_ source: [String: [Int: Placed]], meter m: TimeSignature) -> [String: [Int: Placed]] {
        let groups = groupSixteenths(m)
        var out: [String: [Int: Placed]] = [:]
        var p = 0
        for (j, size) in groups.enumerated() {
            let role = j == 0 ? 0 : (j == groups.count - 1 ? 12 : (j % 2 == 1 ? 4 : 8))
            for k in 0..<size {
                let beat = k / 4
                let from = (beat == 0 ? role : (beat % 2 == 1 ? 8 : 0)) + k % 4
                for (name, hits) in source {
                    if name == "Crash", !(j == 0 && k == 0) { continue }
                    if let h = hits[from] { out[name, default: [:]][p + k] = h }
                }
            }
            p += size
        }
        return out
    }

    /// Schläge eines Grooves als Takte: Takt b = Steps b·grid ..< (b+1)·grid.
    static func bars(of g: Groove) -> [[String: [Int: Placed]]] {
        (0..<g.bars).map { b in
            g.tracks.mapValues { list in
                var m: [Int: Placed] = [:]
                for h in list where h.step / g.grid == b {
                    m[h.step % g.grid] = Placed(notes: h.notes, velocity: h.velocity, nudge: h.nudge, ratchet: h.ratchet)
                }
                return m
            }
        }
    }

    /// Ende eines Fills (Sechzehntelraster) auf `length` Sechzehntel: kürzere Takte nehmen die letzten Steps des Fills,
    /// längere beginnen mit `lead` (z. B. dem gebauten Groove-Takt) und enden mit dem ganzen Fill.
    static func tail(of fill: Groove, length: Int, lead: [String: [Int: Placed]]) -> [String: [Int: Placed]] {
        let f = bars(of: fill).last ?? [:]
        let fl = fill.grid
        var out: [String: [Int: Placed]] = [:]
        if length > fl {
            for (name, hits) in lead { for (i, h) in hits where i < length - fl { out[name, default: [:]][i] = h } }
        }
        let shift = length - fl
        for (name, hits) in f {
            for (i, h) in hits where i + shift >= 0 { out[name, default: [:]][i + shift] = h }
        }
        return out
    }

    /// Übersicht für die Anleitung: je Stil Anzahl der Beats und Fills, Tempobereich, Becken und Feel.
    static var guideText: String {
        guard !all.isEmpty else { return "" }
        var lines = ["## Groove library: real drummers (Groove MIDI Dataset, Google, CC BY 4.0)",
                     "4/4 styles with beats (2 bars) and fills (1 bar), tempo range of the recordings, cymbals, feels:"]
        func line(_ style: String, _ meter: String) -> String? {
            let beats = all.filter { $0.style == style && $0.kind == "beat" && $0.meter == meter }
            let fills = all.filter { $0.style == style && $0.kind == "fill" && $0.meter == meter }
            guard !(beats + fills).isEmpty else { return nil }
            let bpm = (beats + fills).map(\.bpm)
            let cym = Set(beats.map(\.cymbal)).sorted().joined(separator: "/")
            let shuffle = beats.contains(where: \.isShuffle) ? (beats.allSatisfy(\.isShuffle) ? "shuffle" : "straight/shuffle") : "straight"
            return "- \(style): \(beats.count) beats" + (fills.isEmpty ? "" : ", \(fills.count) fills")
                + ", \(bpm.min() ?? 0)–\(bpm.max() ?? 0) BPM" + (beats.isEmpty ? "" : ", \(cym), \(shuffle)")
        }
        lines += styles.compactMap { line($0, "4/4") }
        let meters = Set(all.map(\.meter)).subtracting(["4/4"]).sorted()
        if !meters.isEmpty {
            lines.append("Other meters (beats only, no fills; the pattern must have the same meter):")
            for m in meters { lines += styles.compactMap { line($0, m).map { "  \(m) " + $0.dropFirst(2) } } }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
