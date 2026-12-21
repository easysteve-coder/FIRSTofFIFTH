import Foundation

// MARK: - Gezählte Akkordketten (v1.20.329)
//
// Aus den Akkord-Annotationen des McGill Billboard Project (CC0) mit `Tools/harmony/billboard_stats.py` gezählt: welche
// Stufe ein Abschnitt beginnt und welche auf welche folgt, je Tonart und Songteil. Im Repository stehen nur diese
// Zählungen, keine Songs. Main bzw. Würfel, nie Tick-Pfad.

struct ChordChain: Equatable, Sendable {
    let chords: [ChordSymbol]
    /// Gewichte des ersten Akkords.
    let start: [Int]
    /// Gewichte des nächsten Akkords je Akkord (Zeile = aktueller Akkord).
    let next: [[Int]]

    /// Gewichtet ziehen; Zeilen ohne Gewicht fallen auf die Startgewichte zurück.
    func walk<R: RandomNumberGenerator>(count: Int, using rng: inout R) -> [ChordSymbol] {
        guard !chords.isEmpty else { return [] }
        func draw(_ weights: [Int]) -> Int? {
            let total = weights.reduce(0, +)
            guard total > 0 else { return nil }
            var x = Int.random(in: 0..<total, using: &rng)
            for (i, w) in weights.enumerated() { if x < w { return i }; x -= w }
            return nil
        }
        var i = draw(start) ?? 0
        var out = [chords[i]]
        while out.count < max(1, count) {
            i = draw(next[i]) ?? draw(start) ?? 0
            out.append(chords[i])
        }
        return out
    }

    /// Nur die Akkorde, die in die Skala passen (Intervalle zur Tonika); nil, wenn weniger als drei übrig bleiben.
    func restricted(to scale: Set<Int>) -> ChordChain? {
        let keep = chords.indices.filter { PadChords.fits(chords[$0], scale: scale) }
        guard keep.count >= 3 else { return nil }
        return ChordChain(chords: keep.map { chords[$0] }, start: keep.map { start[$0] },
                          next: keep.map { i in keep.map { next[i][$0] } })
    }

    private struct File: Decodable {
        struct Chain: Decodable { let chords: [[AnyCodableChord]]; let start: [Int]; let next: [[Int]] }
        let chains: [String: Chain]
    }
    /// [Grundton, Klangart] als gemischtes Feld.
    private enum AnyCodableChord: Decodable {
        case int(Int), text(String)
        init(from d: Decoder) throws {
            let c = try d.singleValueContainer()
            if let i = try? c.decode(Int.self) { self = .int(i) } else { self = .text(try c.decode(String.self)) }
        }
    }
    private static let qualities: [String: ChordQuality] = ["maj": .maj, "min": .min, "dim": .dim, "aug": .aug,
                                                            "dom7": .dom7, "min7": .min7, "maj7": .maj7]

    /// Ketten aus Chart-Hits (Billboard) bzw. je Stil (ChoCo, v1.20.330).
    static let chains: [String: ChordChain] = load("ChartHarmony")
    static let styleChains: [String: ChordChain] = load("StyleHarmony")

    /// Ketten aus dem Bundle; unlesbare oder widersprüchliche Ketten fallen weg.
    private static func load(_ resource: String) -> [String: ChordChain] {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [:] }
        var out: [String: ChordChain] = [:]
        for (key, c) in file.chains {
            let symbols: [ChordSymbol] = c.chords.compactMap { pair in
                guard pair.count == 2, case .int(let root) = pair[0], case .text(let q) = pair[1],
                      (0...11).contains(root), let quality = qualities[q] else { return nil }
                return ChordSymbol(root, quality)
            }
            let n = symbols.count
            guard n > 0, n == c.chords.count, c.start.count == n, c.next.count == n,
                  c.next.allSatisfy({ $0.count == n && $0.allSatisfy { $0 >= 0 } }), c.start.allSatisfy({ $0 >= 0 }) else { continue }
            out[key] = ChordChain(chords: symbols, start: c.start, next: c.next)
        }
        return out
    }

    static let chartSource = "McGill Billboard Project, 739 US chart hits 1958–1991 (CC0), counted in scale degrees"

    /// Familien für Würfel und Anleitung, in fester Reihenfolge.
    static var chartFamilies: [ChordProgressionFamily] {
        let names: [(key: String, id: String, en: String, de: String)] = [
            ("major-all", "chartsMajor", "Chart hits (major)", "Chart-Hits (Dur)"),
            ("major-verse", "chartsVerse", "Chart hits: verse", "Chart-Hits: Strophe"),
            ("major-chorus", "chartsChorus", "Chart hits: chorus", "Chart-Hits: Refrain"),
            ("major-bridge", "chartsBridge", "Chart hits: bridge", "Chart-Hits: Bridge"),
            ("minor-all", "chartsMinor", "Chart hits (minor)", "Chart-Hits (Moll)"),
        ]
        return names.compactMap { n in
            chains[n.key].map {
                var f = ChordProgressionFamily(id: n.id, nameEN: n.en, nameDE: n.de, source: chartSource, shape: .chain($0))
                f.charts = true
                return f
            }
        }
    }

    static let styleSource = "ChoCo v1.0.0, iReal Pro and Real Book charts (CC BY 4.0), counted in scale degrees per style"

    /// Stile in fester Reihenfolge mit Anzeigenamen (Schlüssel wie im Werkzeug `choco_stats.py`).
    private static let styleNames: [(key: String, id: String, en: String, de: String)] = [
        ("jazz", "jazz", "Jazz", "Jazz"), ("jazz ballad", "jazzBallad", "Jazz ballad", "Jazzballade"),
        ("bossa & latin", "bossaLatin", "Bossa & Latin", "Bossa & Latin"), ("pop", "pop", "Pop", "Pop"),
        ("rock", "rock", "Rock", "Rock"), ("funk, soul & r&b", "funkSoul", "Funk, Soul & R&B", "Funk, Soul & R&B"),
        ("blues", "blues", "Blues", "Blues"), ("country & folk", "countryFolk", "Country & Folk", "Country & Folk"),
        ("reggae", "reggae", "Reggae", "Reggae"),
    ]

    /// Je Stil und Tonart eine Familie, soweit gezählt.
    static var styleFamilies: [ChordProgressionFamily] {
        styleNames.flatMap { n in
            [("major", "Major", "major", "Dur"), ("minor", "Minor", "minor", "Moll")].compactMap { mode in
                styleChains["\(n.key)|\(mode.0)"].map {
                    var f = ChordProgressionFamily(id: "style-\(n.id)-\(mode.0)", nameEN: "\(n.en) (\(mode.2))",
                                                   nameDE: "\(n.de) (\(mode.3))", source: styleSource, shape: .chain($0))
                    f.styles = true
                    return f
                }
            }
        }
    }

    /// Text für den KI-Assistenten (gezählt mit denselben Werkzeugen): Chart-Hits und Stile.
    static let guideText: String = ["ChartHarmony", "StyleHarmony"].compactMap { name in
        Bundle.main.url(forResource: name, withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }.joined(separator: "\n")
}
