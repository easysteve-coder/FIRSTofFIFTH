import Foundation
import Testing
@testable import VintageSequencer

/// Abspielarten der Loop-Spur (v1.20.30): Abbildung Zeitposition → Leseposition.
struct LoopPlayModeTests {
    let total = 48_000 * 2, slice = 6_000

    private func map(_ p: Int, cycle: Int = 0, _ mode: LoopPlayMode, amount: Float = 1, seed: UInt64 = 7) -> (pos: Int, gain: Float) {
        LoopPlayMap.map(pos: p, total: total, cycle: cycle, mode: mode, sliceFrames: slice, amount: amount, seed: seed)
    }

    @Test func forwardReversePingpong() {
        #expect(map(0, .forward) == (0, 1) && map(123, .forward).pos == 123)
        #expect(map(0, .reverse).pos == total - 1 && map(total - 1, .reverse).pos == 0)
        #expect(map(10, cycle: 0, .pingpong).pos == 10)
        #expect(map(10, cycle: 1, .pingpong).pos == total - 11)
        #expect(map(10, cycle: 2, .pingpong).pos == 10)
    }

    @Test func slicesStayInMaterialAndAreFixedPerCycle() {
        var moved = 0
        for p in stride(from: 0, to: total, by: 97) {
            let a = map(p, cycle: 3, .slices), b = map(p, cycle: 3, .slices)
            #expect(a == b, "gleich gewürfelt im selben Durchlauf")
            #expect((0..<total).contains(a.pos) && (0...1).contains(a.gain))
            #expect(a.pos % slice == p % slice || a.gain < 1, "Lage im Stück bleibt")
            if a.pos != p { moved += 1 }
        }
        #expect(moved > 0)
        let differs = stride(from: 0, to: total, by: slice).contains { map($0 + 100, cycle: 3, .slices).pos != map($0 + 100, cycle: 4, .slices).pos }
        #expect(differs, "nächster Durchlauf anders gewürfelt")
        #expect(map(5_000, cycle: 3, .slices, seed: 1) != map(5_000, cycle: 3, .slices, seed: 2) ||
                map(17_000, cycle: 3, .slices, seed: 1) != map(17_000, cycle: 3, .slices, seed: 2))
    }

    @Test func amountZeroIsForward() {
        for p in stride(from: 0, to: total, by: 211) {
            #expect(map(p, .slices, amount: 0) == (p, 1))
            #expect(map(p, .glitch, amount: 0) == (p, 1))
        }
    }

    @Test func glitchStaysInMaterialAndFadesAtJumps() {
        for c in 0..<8 {
            for p in stride(from: 0, to: total, by: 53) {
                let m = map(p, cycle: c, .glitch)
                #expect((0..<total).contains(m.pos) && (0...1).contains(m.gain))
            }
            // Versetzte Stücke beginnen bei Verstärkung 0 (kein Klick).
            for k in 0..<(total / slice) where map(k * slice + 1_000, cycle: c, .glitch).pos != k * slice + 1_000 {
                #expect(map(k * slice, cycle: c, .glitch).gain == 0)
            }
        }
    }

    @Test func settingsRoundTripAndDefaults() throws {
        var s = AudioLoopSettings()
        #expect(s.play.mode == .forward)
        s.play.mode = .glitch; s.play.slice = 4; s.play.amount = 0.75
        let back = try JSONDecoder().decode(AudioLoopSettings.self, from: JSONEncoder().encode(s))
        #expect(back.play == s.play)
        let old = try JSONDecoder().decode(AudioLoopSettings.self, from: Data(#"{"bars":2}"#.utf8))
        #expect(old.play == LoopPlaySettings())
        let odd = try JSONDecoder().decode(LoopPlaySettings.self, from: Data(#"{"mode":"warp","slice":3,"amount":7}"#.utf8))
        #expect(odd.mode == .forward && odd.slice == 2 && odd.amount == 1)
    }
}
