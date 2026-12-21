import Testing
@testable import VintageSequencer

/// Wellenform des laufenden Takes (v1.20.332).
struct LinearLiveTakeTests {

    private func block(_ v: Float, _ n: Int) -> [Float] { Array(repeating: v, count: n) }

    @Test func bucketsSummarizeAndArriveIncrementally() throws {
        let w = LiveTakeWave()
        #expect(w.read(seen: .max, from: 0) == nil)                       // vor dem ersten Take nichts
        w.begin(startPulse: 96.5, rate: 48_000)
        let b = LiveTakeWave.bucketFrames
        var l = block(0.25, b), r = block(-0.5, b)
        l.withUnsafeBufferPointer { lp in r.withUnsafeBufferPointer { rp in
            w.append(l: lp.baseAddress!, r: rp.baseAddress!, frames: b) } }
        let first = try #require(w.read(seen: .max, from: 0))
        #expect(first.startPulse == 96.5 && first.rate == 48_000 && first.from == 0)
        #expect(first.lo == [-0.5] && first.hi == [0.25])
        // Halber Abschnitt: noch nicht sichtbar; mit der zweiten Hälfte ein neuer Abschnitt.
        l = block(0.9, b / 2); r = block(0, b / 2)
        for _ in 0..<2 {
            l.withUnsafeBufferPointer { lp in r.withUnsafeBufferPointer { rp in
                w.append(l: lp.baseAddress!, r: rp.baseAddress!, frames: b / 2) } }
        }
        let next = try #require(w.read(seen: first.generation, from: 1))
        #expect(next.from == 1 && next.hi == [0.9] && next.lo == [0])
        w.end()
        #expect(w.read(seen: first.generation, from: 2) == nil)            // Take zu Ende
        // Neuer Take: von vorn, andere Zählung.
        w.begin(startPulse: 0, rate: 44_100)
        let fresh = try #require(w.read(seen: first.generation, from: 2))
        #expect(fresh.generation != first.generation && fresh.from == 0 && fresh.lo.isEmpty)
    }
}
