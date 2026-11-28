import Foundation

// MARK: - Abspielarten der Loop-Spur (v1.20.30)
//
// Stephan: „Könnte man die Loop auch vorwärts/Rückwärts oder Glitchy oder Granular oder
// Random … ablaufen lassen?" Alle Arten außer Granular sind eine reine Abbildung der
// Zeitposition im Loop auf eine Leseposition im Material — zustandslos aus (Position,
// Durchlauf), also RT-sicher und taktfest: jeder Durchlauf beginnt auf der Taktgrenze, Zufall
// ist je (Durchlauf, Stück, Kanal) fest gewürfelt (Hash, kein Zufallsgenerator im Render).
// Versetzte Stücke werden an ihren Rändern kurz ein-/ausgeblendet (kein Klick).

enum LoopPlayMode: String, Codable, CaseIterable, Sendable {
    case forward, reverse, pingpong, slices, glitch
    /// Klangwolke aus Körnern (v1.20.31); keine Positionsabbildung, eigener Weg im Kern.
    case granular
    /// Slice-Spur (v1.20.32): Step-Spuren mit diesem Loop-Kanal als Ausgang spielen Stücke —
    /// Ton C1 (36) = Stück 1, chromatisch aufwärts, Anschlag = Lautstärke, Note-Off blendet aus.
    case steps
}

/// Optionaler Presetschlüssel `play` je Loop-Kanal.
struct LoopPlaySettings: Codable, Equatable, Sendable {
    var mode: LoopPlayMode = .forward
    /// Stücklänge in Sechzehnteln (Zufall/Glitch).
    var slice: Int = 2
    /// Stärke 0…1: Anteil gewürfelter Stücke (Zufall) bzw. gestörter Stücke (Glitch).
    var amount: Float = 0.5

    static let sliceOptions = [1, 2, 4, 8]
    /// Granular: Stücklängen-Stufe → Korngröße in ms.
    static func grainMs(_ slice: Int) -> Double {
        switch slice { case 1: return 30; case 2: return 60; case 4: return 120; default: return 250 }
    }
    static let amountOptions: [Float] = [0.25, 0.5, 0.75, 1]

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode   = (try? c.decodeIfPresent(LoopPlayMode.self, forKey: .mode)) ?? .forward
        slice  = try c.decodeIfPresent(Int.self, forKey: .slice) ?? 2
        amount = try c.decodeIfPresent(Float.self, forKey: .amount) ?? 0.5
        clamp()
    }
    mutating func clamp() {
        if !Self.sliceOptions.contains(slice) { slice = 2 }
        amount = min(1, max(0, amount))
    }
}

enum LoopPlayMap {
    /// Ein-/Ausblendung an versetzten Stückrändern in Frames (≈ 1 ms).
    static let edgeFrames = 48

    /// Leseposition und Hüllkurve für die Zeitposition `pos` (0 ..< total) im Durchlauf `cycle`.
    /// `sliceFrames` > 0; `seed` unterscheidet Kanäle.
    @inline(__always)
    static func map(pos: Int, total: Int, cycle: Int, mode: LoopPlayMode, sliceFrames: Int,
                    amount: Float, seed: UInt64) -> (pos: Int, gain: Float) {
        guard total > 0 else { return (0, 0) }
        switch mode {
        case .forward, .granular, .steps:
            return (pos, 1)
        case .reverse:
            return (total - 1 - pos, 1)
        case .pingpong:
            return (cycle & 1 == 0 ? pos : total - 1 - pos, 1)
        case .slices, .glitch:
            let sf = max(edgeFrames * 4, min(sliceFrames, total))
            let count = max(1, total / sf)
            let idx = min(pos / sf, count - 1)
            let off = pos - idx * sf
            let len = idx == count - 1 ? total - idx * sf : sf          // letztes Stück nimmt den Rest
            let h = hash(UInt64(bitPattern: Int64(cycle)), UInt64(idx), seed)
            guard isHit(h, amount) else {
                // Unverändertes Stück: nur an Rändern zu einem versetzten Nachbarn blenden (dort
                // springt das Signal); zwischen zwei unveränderten Stücken läuft es durch.
                let prevHit = idx > 0 && isHit(hash(UInt64(bitPattern: Int64(cycle)), UInt64(idx - 1), seed), amount)
                let nextHit = idx < count - 1 && isHit(hash(UInt64(bitPattern: Int64(cycle)), UInt64(idx + 1), seed), amount)
                var g: Float = 1
                if prevHit, off < edgeFrames { g = Float(off) / Float(edgeFrames) }
                if nextHit, len - off <= edgeFrames { g = min(g, Float(max(0, len - off - 1)) / Float(edgeFrames)) }
                return (pos, g)
            }
            if mode == .slices {
                let src = Int((h >> 16) % UInt64(count))
                let p = min(src * sf + min(off, sf - 1), total - 1)
                return (p, envelope(off, len: min(len, sf)))
            }
            // Glitch: Stottern (Viertel/Halbe des Stücks wiederholen), rückwärts, fremdes Stück.
            switch (h >> 16) % 4 {
            case 0, 1:
                let part = max(edgeFrames * 4, sf / ((h >> 20) & 1 == 0 ? 4 : 2))
                let o = off % part
                return (idx * sf + o, envelope(o, len: part))
            case 2:
                return (idx * sf + (len - 1 - off), envelope(off, len: len))
            default:
                let src = Int((h >> 24) % UInt64(count))
                return (min(src * sf + min(off, sf - 1), total - 1), envelope(off, len: min(len, sf)))
            }
        }
    }

    @inline(__always)
    static func isHit(_ h: UInt64, _ amount: Float) -> Bool { Float(h & 0xFFFF) / 65_536 < amount }

    @inline(__always)
    static func envelope(_ off: Int, len: Int) -> Float {
        let e = edgeFrames
        if off < e { return Float(off) / Float(e) }
        if len - off <= e { return Float(max(0, len - off - 1)) / Float(e) }
        return 1
    }

    /// SplitMix-artige Mischung, ohne Zustand.
    @inline(__always)
    static func hash(_ a: UInt64, _ b: UInt64, _ c: UInt64) -> UInt64 {
        var x = a &* 0x9E37_79B9_7F4A_7C15 ^ b &* 0xBF58_476D_1CE4_E5B9 ^ c &* 0x94D0_49BB_1331_11EB
        x ^= x >> 30; x = x &* 0xBF58_476D_1CE4_E5B9
        x ^= x >> 27; x = x &* 0x94D0_49BB_1331_11EB
        return x ^ (x >> 31)
    }
}

extension LoopPlayMap {
    /// Erster Ton der Slice-Spur (C1).
    static let sliceBaseNote = 36
    /// Stück für einen Ton (umlaufend über die Stückzahl).
    @inline(__always)
    static func slice(forNote note: Int, count: Int) -> Int {
        let c = max(1, count)
        return ((note - sliceBaseNote) % c + c) % c
    }
}
