import Testing
import Foundation
@testable import VintageSequencer

// v1.20.114 — Human Feel: Nudge je Step, Humanize je Spur (Zeit und Anschlag).
@MainActor @Suite(.serialized) struct HumanFeelTests {

    private final class Log: @unchecked Sendable {
        let lock = NSLock(); var ons: [(note: UInt8, vel: UInt8, ts: UInt64)] = []
        func add(_ n: UInt8, _ v: UInt8, _ t: UInt64) { lock.lock(); ons.append((n, v, t)); lock.unlock() }
    }

    /// Spur 0: vier Sechzehntel, Steps 0 und 1 aktiv (Töne 60, 61); alle anderen Spuren leer.
    private func engine(nudge: Double = 0, humanize: Humanize = Humanize()) -> SequencerEngine {
        let e = SequencerEngine()
        e.bpm = 120
        for t in e.patterns[0].tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } }
        let t = e.patterns[0].tracks[0]
        t.lane.stepCount = 4
        for i in 0..<2 {
            t.lane.steps[i].isActive = true; t.lane.steps[i].notes = [60 + i]
            t.lane.steps[i].probability = 1; t.lane.steps[i].velocity = 100
        }
        t.lane.steps[1].nudge = nudge
        t.humanize = humanize
        return e
    }

    private func run(_ e: SequencerEngine, pulses: Int = 96) -> [(note: UInt8, vel: UInt8, ts: UInt64)] {
        let log = Log()
        e.midi._testSendObserver = { b0, b1, b2, _, ts in if b0 & 0xF0 == 0x90, b2 > 0 { log.add(b1, b2, ts) } }
        defer { e.midi._testSendObserver = nil }
        e.publishSnapshot()
        e._rt1SetupRuntimesForTest()
        let gap = HostTime.nanosToMachTime(UInt64(60.0 / (e.bpm * 24.0) * 1_000_000_000))
        let t0 = mach_absolute_time() + 2_000_000_000
        for p in 0..<pulses { e.clockTick(at: t0 + UInt64(p) * gap) }
        // Zeitstempel relativ zum ersten Tick: Läufe sind vergleichbar.
        return log.ons.map { ($0.note, $0.vel, $0.ts &- t0 &+ 1_000_000_000_000) }
    }

    private func ms(_ a: UInt64, _ b: UInt64) -> Double {
        a >= b ? Double(HostTime.machToNanos(a - b)) / 1e6 : -Double(HostTime.machToNanos(b - a)) / 1e6
    }

    @Test func nudgeMovesTheStepByAShareOfItsLength() throws {
        let plain = run(engine())
        let late = run(engine(nudge: 0.25))
        let early = run(engine(nudge: -0.25))
        func gap(_ o: [(note: UInt8, vel: UInt8, ts: UInt64)]) throws -> Double {
            let a = try #require(o.first { $0.note == 60 }), b = try #require(o.first { $0.note == 61 })
            return ms(b.ts, a.ts)
        }
        let step = 125.0                                                 // Sechzehntel bei 120 BPM
        let g0 = try gap(plain), g1 = try gap(late), g2 = try gap(early)
        #expect(abs(g0 - step) < 0.5)
        #expect(abs(g1 - step * 1.25) < 0.5, "\(g1)")
        #expect(abs(g2 - step * 0.75) < 0.5, "\(g2)")
    }

    @Test func earlyNudgeStopsAtTheLookahead() throws {
        let e = engine(nudge: -0.5)                                     // −62,5 ms, Grenze 50 ms
        #expect(abs(e.earliestFeel() + 0.0625) < 1e-9)
        let o = run(e)
        let a = try #require(o.first { $0.note == 60 }), b = try #require(o.first { $0.note == 61 })
        #expect(abs(ms(b.ts, a.ts) - 75) < 0.5, "\(ms(b.ts, a.ts))")
    }

    @Test func humanizeVariesWithinItsBounds() {
        let base = run(engine())
        let h = run(engine(humanize: Humanize(time: 0.010, velocity: 20)))
        #expect(base.count == h.count && base.count >= 8)
        let vels = Set(h.map(\.vel))
        #expect(vels.count > 1, "Anschlag schwankt")
        #expect(h.allSatisfy { (80...120).contains(Int($0.vel)) })
        var moved = false
        for (x, y) in zip(base, h) {
            let d = ms(y.ts, x.ts)
            #expect(abs(d) <= 10.01, "\(d)")
            if abs(d) > 0.1 { moved = true }
        }
        #expect(moved, "Zeit schwankt")
        #expect(base.allSatisfy { $0.vel == 100 }, "ohne Humanize unverändert")
    }

    @Test func fileKeysAreOptional() throws {
        var s = Step()
        #expect(!String(decoding: try JSONEncoder().encode(s), as: UTF8.self).contains("nudge"))
        s.nudge = 0.9
        let back = try JSONDecoder().decode(Step.self, from: try JSONEncoder().encode(s))
        #expect(back.nudge == 0.5, "begrenzt")
        let t = TrackData(name: "a", midiChannel: 1)
        #expect(!String(decoding: try JSONEncoder().encode(t), as: UTF8.self).contains("humanize"))
        t.humanize = Humanize(time: 0.5, velocity: 99)
        let tb = try JSONDecoder().decode(TrackData.self, from: try JSONEncoder().encode(t))
        #expect(tb.humanize == Humanize(time: Humanize.maxTime, velocity: Humanize.maxVelocity))
        #expect(t.freshCopy().humanize == t.humanize)
    }
}
