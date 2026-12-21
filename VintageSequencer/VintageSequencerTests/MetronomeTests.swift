import Testing
import Foundation
import Atomics
@testable import VintageSequencer

/// Metronom und Einzähler (v1.20.333): der Klick-Erzeuger wie im Renderweg, Einsätze aus dem gerenderten Signal.
struct MetronomeTests {
    private let rate = 48_000.0

    /// Rendert `seconds` ab `startSeconds` (relativ zu `t0`) in Blöcken und liefert die Einsätze (Sekunden relativ
    /// zu `t0`, Spitze des Klicks).
    private func onsets(_ core: MetronomeCore, sync: HostSync, t0: UInt64, from startSeconds: Double, seconds: Double,
                        block: Int = 512) -> [(t: Double, peak: Float)] {
        let tps = sync.ticksPerSecond
        let tpf = tps / rate
        let total = Int(seconds * rate)
        var signal = [Float](repeating: 0, count: total + block)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { l.deallocate(); r.deallocate() }
        var i = 0
        while i < total {
            l.update(repeating: 0, count: block); r.update(repeating: 0, count: block)
            let host = UInt64(Double(t0) + (startSeconds * rate + Double(i)) * tpf)
            core.render(host: host, frames: block, tpf: tpf, sampleRate: rate, hostSync: sync, l: l, r: r)
            for k in 0..<block { signal[i + k] = l[k] }
            i += block
        }
        var out: [(Double, Float)] = []
        var quiet = Int.max / 2
        for (k, v) in signal.enumerated() {
            if v != 0 {
                if quiet > Int(0.1 * rate) {
                    let peak = signal[k..<min(signal.count, k + 200)].map(abs).max() ?? 0
                    out.append((startSeconds + Double(k) / rate, peak))
                }
                quiet = 0
            } else { quiet += 1 }
        }
        return out
    }

    private func near(_ a: [Double], _ b: [Double], tolerance: Double = 0.0015) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < tolerance }
    }

    @Test func countInClicksBeforeTheOneWithAccent() {
        let core = MetronomeCore(), sync = HostSync()
        let tps = sync.ticksPerSecond
        let t0 = UInt64(500 * tps)
        core.setCountIn(first: t0, beatTicks: 0.5 * tps, beats: 4, perBar: 4)
        let o = onsets(core, sync: sync, t0: t0, from: -2.5, seconds: 2.5)
        #expect(near(o.map(\.t), [-2.0, -1.5, -1.0, -0.5]))
        #expect(o.count == 4 && o[0].peak > o[1].peak * 1.3, "erste Zählzeit betont")
        core.clearCountIn()
        #expect(onsets(core, sync: sync, t0: t0, from: -2.5, seconds: 2.5).isEmpty)
    }

    @Test func clicksOnEveryBeatFromTheStartMidBlock() {
        let core = MetronomeCore(), sync = HostSync()
        let tps = sync.ticksPerSecond
        let t0 = UInt64(700 * tps) + 12_345
        sync.beginSession(1, meter: .common)
        sync.publish(pulse: 0, host: t0, bpm: 120)
        core.mode.store(MetronomeCore.Mode.always.rawValue, ordering: .relaxed)
        let o = onsets(core, sync: sync, t0: t0, from: -0.0213, seconds: 2.2)
        #expect(near(o.map(\.t), [0, 0.5, 1.0, 1.5, 2.0]), "\(o.map(\.t))")
        #expect(o.count == 5 && o[0].peak > o[1].peak * 1.3 && o[4].peak > o[3].peak * 1.3, "Eins betont")
    }

    @Test func sevenEighthsCountsEighthsAndAccentsTheBar() {
        let core = MetronomeCore(), sync = HostSync()
        let tps = sync.ticksPerSecond
        let t0 = UInt64(900 * tps)
        sync.beginSession(1, meter: TimeSignature(numerator: 7, denominator: 8))
        sync.publish(pulse: 0, host: t0, bpm: 120)
        core.mode.store(MetronomeCore.Mode.always.rawValue, ordering: .relaxed)
        let o = onsets(core, sync: sync, t0: t0, from: -0.01, seconds: 2.0, block: 1024)
        #expect(near(o.map(\.t), (0..<8).map { Double($0) * 0.25 }), "\(o.map(\.t))")
        let accented = o.enumerated().filter { $0.element.peak > o[1].peak * 1.3 }.map(\.offset)
        #expect(accented == [0, 7], "Eins von Takt 1 und 2 (nach 7 Achteln)")
    }

    /// Zählzeiten genau auf Blockgrenzen (64er-Blöcke, 375 je Viertel bei 120 BPM): keine fällt aus (Codex R75-04).
    @Test func beatsExactlyOnBlockBoundaries() {
        let core = MetronomeCore(), sync = HostSync()
        let tps = sync.ticksPerSecond
        let t0 = UInt64(1_300 * tps)
        sync.beginSession(1, meter: .common)
        sync.publish(pulse: 0, host: t0, bpm: 120)
        core.mode.store(MetronomeCore.Mode.always.rawValue, ordering: .relaxed)
        let o = onsets(core, sync: sync, t0: t0, from: -0.5, seconds: 2.7, block: 64)
        #expect(near(o.map(\.t), [0, 0.5, 1.0, 1.5, 2.0]), "\(o.map(\.t))")
    }

    /// Tempowechsel 120 → 60 auf der Eins von Takt 2 (Codex R75-05): die Eins klickt dort, danach jede Sekunde.
    @Test func tempoChangeOnTheOneKeepsTheOne() {
        let core = MetronomeCore(), sync = HostSync()
        let tps = sync.ticksPerSecond
        let t0 = UInt64(1_500 * tps)
        sync.beginSession(1, meter: .common)
        sync.publish(pulse: 0, host: t0, bpm: 120)
        sync.publish(pulse: 96, host: t0 + UInt64(2 * tps), bpm: 60)
        core.mode.store(MetronomeCore.Mode.always.rawValue, ordering: .relaxed)
        let o = onsets(core, sync: sync, t0: t0, from: -0.01, seconds: 6.3)
        #expect(near(o.map(\.t), [0, 0.5, 1.0, 1.5, 2.0, 3.0, 4.0, 5.0, 6.0]), "\(o.map(\.t))")
        let accented = o.enumerated().filter { $0.element.peak > o[1].peak * 1.3 }.map(\.offset)
        #expect(accented == [0, 4, 8])
    }

    /// Neuer Abschnitt nach drei Vierteln (verkürzter Takt, Codex R75-06): seine Eins klickt betont.
    @Test func shortenedBarAccentsTheNewSection() {
        let core = MetronomeCore(), sync = HostSync()
        let tps = sync.ticksPerSecond
        let t0 = UInt64(1_700 * tps)
        sync.beginSession(1, meter: .common)
        sync.publish(pulse: 0, host: t0, bpm: 120)
        sync.publish(pulse: 72, host: t0 + UInt64(1.5 * tps), bpm: 120,
                     section: HostSync.Section(meter: .common, originPulse: 72, originBar: 1))
        core.mode.store(MetronomeCore.Mode.always.rawValue, ordering: .relaxed)
        let o = onsets(core, sync: sync, t0: t0, from: -0.01, seconds: 3.7)
        #expect(near(o.map(\.t), (0..<8).map { Double($0) * 0.5 }), "\(o.map(\.t))")
        let accented = o.enumerated().filter { $0.element.peak > o[1].peak * 1.3 }.map(\.offset)
        #expect(accented == [0, 3, 7])
    }

    @Test func onlyWhileRecording() {
        let core = MetronomeCore(), sync = HostSync()
        let tps = sync.ticksPerSecond
        let t0 = UInt64(1_100 * tps)
        sync.beginSession(1, meter: .common)
        sync.publish(pulse: 0, host: t0, bpm: 120)
        core.mode.store(MetronomeCore.Mode.recording.rawValue, ordering: .relaxed)
        #expect(onsets(core, sync: sync, t0: t0, from: -0.01, seconds: 1.2).isEmpty)
        core.recording.store(true, ordering: .relaxed)
        #expect(onsets(core, sync: MetronomeTests.fresh(t0), t0: t0, from: -0.01, seconds: 1.2).count == 3)
    }

    private static func fresh(_ t0: UInt64) -> HostSync {
        let s = HostSync(); s.beginSession(2, meter: .common); s.publish(pulse: 0, host: t0, bpm: 120); return s
    }

    /// Einzähler: der erste Tick liegt genau auf der vorgegebenen Zeit.
    @Test func clockStartsAtTheGivenFirstTick() async throws {
        let clock = ClockSource()
        let first = ManagedAtomic<UInt64>(0)
        clock.onTick = { _, ts in
            _ = first.compareExchange(expected: 0, desired: ts, ordering: .relaxed)
            return ClockReply(bpm: 120, shift: 0)
        }
        let tps = HostSync().ticksPerSecond
        let target = mach_absolute_time() + UInt64(0.3 * tps)
        clock.start(token: 1, firstTickAt: target)
        try await Task.sleep(nanoseconds: 450_000_000)
        clock.stop()
        let got = first.load(ordering: .relaxed)
        #expect(got != 0 && (got == target || got == target + 1 || got + 1 == target), "\(got) vs \(target)")
    }

    @Test func settingsPersistWithDefaults() {
        let d = UserDefaults(suiteName: "fof-metronome-\(UUID().uuidString)")!
        let st = MetronomeState(defaults: d)
        #expect(!st.on && st.onlyRecording && !st.countIn && st.countInBars == 1 && st.volume == 0.5)
    }
}
