import Testing
import Foundation
@testable import VintageSequencer

// v1.15.2 — Codex T5: Gerätetakt ≠ Hostuhr. Aufnahme und Wiedergabe folgen der Host-Zeit
// mit einem fortlaufenden Index (Hysterese ±1 Frame): Drift wird als einzelner Schritt
// ausgeglichen, nie als doppelt addierter oder leerer Frame. Mithören regelt den Füllstand.

private let sr = 1000.0
private let tps = AudioLoopCore.hostTicksPerSecond
private let tpf = tps / sr
private let barTicks = UInt64(2.0 * tps)          // 120 BPM, 1 Takt = 2 s = 2000 Frames

@Suite(.serialized) struct AudioLoopDriftTests {

    // MARK: LockedIndex

    @Test func chaseIndexFollowsDriftWithoutJumps() {
        var c = ChaseIndex()
        var prev = -1.0, worst = 0.0
        for i in 0..<20_000 {
            let s = c.next(ideal: 10.3 + Double(i) * 1.001, total: 100_000)
            let p = Double(s.pos) + Double(s.frac)
            if prev >= 0 { worst = max(worst, abs(p - prev - 1)) }
            prev = p
        }
        #expect(worst <= 0.00101, "Lesegeschwindigkeit höchstens 0,1 % daneben")
        #expect(abs(prev - (10.3 + 19_999 * 1.001)) < 2, "folgt der Drift")
        #expect(c.slips == 0)
    }

    @Test func chaseIndexIsSampleExactBelowOneFrame() {
        var c = ChaseIndex()
        var prev = -1
        for i in 0..<10_000 {
            let jitter = 0.45 * sin(Double(i) * 0.7)
            let s = c.next(ideal: 100.5 + Double(i) + jitter, total: 50_000)
            if prev >= 0 { #expect(s.pos == prev + 1 && s.frac == 0) }
            prev = s.pos
        }
        #expect(c.slips == 0)
    }

    @Test func chaseIndexWrapsAndResyncsOnRealJumps() {
        var c = ChaseIndex()
        _ = c.next(ideal: 98.2, total: 100)
        #expect(c.next(ideal: 99.2, total: 100).pos == 99)
        #expect(c.next(ideal: 0.2, total: 100).pos == 0, "Loopende → Anfang ohne Sprung")
        let j = c.next(ideal: 40.7, total: 100)
        #expect(j.pos == 40 && c.slips == 1)
    }

    /// Zeitstempel zittern je Block um ±3 Frames (USB, iMac-Diagnose 2026-11-22), das Gerät
    /// läuft 80 ppm schneller: die geglättete Uhr hält den Blockbeginn unter einem Frame genau
    /// und schätzt die Geschwindigkeit, ohne neu aufzusetzen.
    @Test func deviceClockSmoothsTimestampJitter() {
        let tps = AudioLoopCore.hostTicksPerSecond, sr = 48_000.0, n = 512
        let nominal = tps / sr, real = nominal / 1.00008
        var clock = DeviceClock()
        var worst = 0.0
        var rng = SeededRNG(seed: 0x5EED)                      // fester Zufall: reproduzierbar (v1.20.171)
        for k in 0..<4_000 {                                   // ≈ 43 s
            let trueHost = 1e12 + Double(k * n) * real
            let jitter = Double.random(in: -3...3, using: &rng) * nominal
            let sm = clock.smooth(sampleTime: Double(k * n), sampleValid: true, host: UInt64(trueHost + jitter),
                                  frames: n, nominal: nominal, ticksPerSecond: tps)
            if k > 1_200 { worst = max(worst, abs(Double(sm.host) - trueHost) / nominal) }
        }
        #expect(worst < 1.0, "Blockbeginn \(worst) Frames daneben")
        #expect(clock.resets == 0)
    }

    /// Lücke im Sample-Zähler (Aussetzer): neu aufsetzen statt einer falschen Geschwindigkeit.
    @Test func deviceClockResetsOnSampleGap() {
        let tps = AudioLoopCore.hostTicksPerSecond, nominal = tps / 48_000.0
        var clock = DeviceClock()
        for k in 0..<10 {
            _ = clock.smooth(sampleTime: Double(k * 512), sampleValid: true, host: UInt64(1e12 + Double(k * 512) * nominal),
                             frames: 512, nominal: nominal, ticksPerSecond: tps)
        }
        let sm = clock.smooth(sampleTime: 20 * 512, sampleValid: true, host: UInt64(1e12 + 20 * 512 * nominal),
                              frames: 512, nominal: nominal, ticksPerSecond: tps)
        #expect(clock.resets == 1 && sm.host == UInt64(1e12 + 20 * 512 * nominal))
    }

    // MARK: Aufnahme

    /// Eingangsgerät langsamer/schneller als die Hostuhr: ein voller Durchlauf ergibt überall
    /// genau einen Pegel — keine doppelt addierten, keine leeren Frames.
    @Test(arguments: [1.002, 0.998])
    func recordingUnderDriftHasNoDoublesOrHoles(rate: Double) throws {
        let clock = BarClock(); clock.beginSession()
        let core = AudioLoopCore(barClock: clock)
        let st = try #require(AudioLoopStorage(bars: 1, sampleRate: sr, bpm: 120))
        core.bind(st)
        core.configure(AudioLoopSettings(), latencyFrames: 0, sampleRate: sr)
        let h0: UInt64 = 1_000_000_000
        for b in 0..<4 { clock.publish(bar: b, host: h0 + UInt64(b) * barTicks) }
        let buf = UnsafeMutablePointer<Float>.allocate(capacity: 100); defer { buf.deallocate() }
        buf.update(repeating: 0.5, count: 100)
        let ptrs = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: 1)
        defer { ptrs.deallocate() }
        ptrs[0] = buf
        var host = h0
        func feed(untilSeconds s: Double) {
            while host < h0 + UInt64(s * tps) {
                core.consumeInput(host: host, frames: 100, sampleRate: sr, rateScalar: rate,
                                  channels: ptrs, channelCount: 1)
                host += UInt64(100 * tpf * rate)
            }
        }
        core.setRecording(true)
        feed(untilSeconds: 3.0)                 // Takt 0 scharf, Takt 1 halb aufgenommen
        #expect(core.state == .recording)
        core.setRecording(false)                // endet am Loopanfang (Takt 2)
        feed(untilSeconds: 4.5)
        #expect(core.state == .idle)
        // Seit v1.20.41 wird nach Loop-Positionen geschrieben: Drift ist Umrechnung, kein Sprung.
        #expect(core.recordResyncs == 0, "kein Neuansatz")
        // Ein-/Ausblenden (+1: der erste Frame liegt je nach Phase auf Index 0 oder 1).
        let f = AudioLoopCore.fadeFrames + 1
        var bad: [Int] = []
        for i in f..<(st.frames - f) where abs(st.left[i] - 0.5) > 1e-6 { bad.append(i) }
        #expect(bad.isEmpty, "Frames ≠ 0,5: \(bad.prefix(8))")
    }

    // MARK: Wiedergabe

    /// Ausgabegerät mit Drift, Blöcke à 100 Frames: das Material läuft fortlaufend (Schritte
    /// 0/1/2 nur als seltener Ausgleich), ohne Hin-und-her an Blockgrenzen.
    @Test(arguments: [1.0, 1.0005, 0.9995])              // 500 ppm: weit über echten Geräten
    func playbackUnderDriftIsContinuous(rate: Double) throws {
        let clock = BarClock(); clock.beginSession()
        let core = AudioLoopCore(barClock: clock)
        let st = try #require(AudioLoopStorage(bars: 2, sampleRate: sr, bpm: 120))
        for i in 0..<st.frames { st.left[i] = Float(i); st.right[i] = 0 }
        core.bind(st)
        let h0: UInt64 = 5_000_000_000
        for b in 0..<4 { clock.publish(bar: b, host: h0 + UInt64(b) * barTicks) }
        core.markActive(tickTime: h0, spanTicks: 10 * barTicks, epoch: core.occupancyEpoch)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 100); defer { l.deallocate() }
        let r = UnsafeMutablePointer<Float>.allocate(capacity: 100); defer { r.deallocate() }
        // Blockstart absichtlich nicht auf dem Sample-Raster (Drittel-Tick-Versatz).
        var host = h0 + UInt64(tpf / 3)
        var out: [Float] = []
        while out.count < 3_600 {
            core.renderOutput(host: host, frames: 100, sampleRate: sr, rateScalar: rate, l: l, r: r)
            out.append(contentsOf: UnsafeBufferPointer(start: l, count: 100))
            host += UInt64(100 * tpf * rate)
        }
        // Seit v1.20.41 (ChaseIndex): kein Sprung, keine Wiederholung — die Lesegeschwindigkeit
        // weicht höchstens 0,1 % ab und folgt der Drift; ohne Drift samplegenau +1.
        var worst: Float = 0
        for i in 1..<out.count {
            let step = out[i] - out[i - 1]
            guard step > -100 else { continue }               // Loopende → Anfang
            worst = max(worst, abs(step - 1))
            if rate == 1.0 { #expect(step == 1) }
        }
        #expect(worst <= 0.00101, "größte Abweichung der Lesegeschwindigkeit \(worst)")
        #expect(core.driftSlips == 0, "kein Neuansatz")
        // Folgt der Drift: am Ende höchstens ein paar Frames hinter/vor der Idealposition.
        let ideal = Float((Double(out.count - 1) * rate).truncatingRemainder(dividingBy: Double(st.frames)))
        #expect(abs(out[out.count - 1] - ideal) < 3, "Ende \(out[out.count - 1]) gegen ideal \(ideal)")
    }

    // MARK: Mithören

    /// Eingang liefert dauerhaft etwas mehr als der Ausgang abholt: die Leserate folgt
    /// (v1.20.27), der Füllstand bleibt begrenzt, kein hörbarer Bruch, das Signal bleibt glatt.
    @Test func monitorFillLevelIsRegulated() throws {
        let clock = BarClock()
        let core = AudioLoopCore(barClock: clock)
        var s = AudioLoopSettings(); s.monitor = true
        core.configure(s, latencyFrames: 0, sampleRate: sr)
        let inBuf = UnsafeMutablePointer<Float>.allocate(capacity: 101); defer { inBuf.deallocate() }
        inBuf.update(repeating: 0.25, count: 101)
        let ptrs = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: 1)
        defer { ptrs.deallocate() }
        ptrs[0] = inBuf
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 100); defer { l.deallocate() }
        let r = UnsafeMutablePointer<Float>.allocate(capacity: 100); defer { r.deallocate() }
        // Vorlauf: 300 Frames im Ring.
        for _ in 0..<3 { core.consumeInput(host: 1, frames: 100, sampleRate: sr, channels: ptrs, channelCount: 1) }
        var maxFill = 0
        for k in 0..<20_000 {
            // Eingang 0,3 % schneller (bis v1.20.26 Korrektur in jedem Block, iMac-Befund).
            core.consumeInput(host: 1, frames: k % 10 < 3 ? 101 : 100, sampleRate: sr,
                              channels: ptrs, channelCount: 1)
            core.renderOutput(host: 0, frames: 100, sampleRate: sr, l: l, r: r)
            if k > 2_000 {
                #expect(abs(l[50] - 0.25) < 1e-6)
                maxFill = max(maxFill, core.ring.fill / 2)
            }
        }
        #expect(core.monitorSlips == 0, "kein Bruch")
        #expect(core.monitorCorrectionPPM > 1_000, "Leserate folgt dem schnelleren Eingang (\(core.monitorCorrectionPPM) ppm)")
        #expect(maxFill < 1_200, "Füllstand bleibt begrenzt (\(maxFill))")
    }

    /// Mithören ohne angestaute Verzögerung (v1.20.39, Stephan: „Latenz zu groß“): lief der Ring
    /// vor dem ersten Abholen voll, springt der Ausgang einmal auf die kleinste Reserve
    /// (Eingangs- + Ausgangsblock + Rand) statt die Verzögerung für immer zu halten.
    @Test func monitorStartsWithMinimalDelay() throws {
        let core = AudioLoopCore(barClock: BarClock())
        var s = AudioLoopSettings(); s.monitor = true
        core.configure(s, latencyFrames: 0, sampleRate: sr)
        let inBuf = UnsafeMutablePointer<Float>.allocate(capacity: 100); defer { inBuf.deallocate() }
        inBuf.update(repeating: 0.25, count: 100)
        let ptrs = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: 1)
        defer { ptrs.deallocate() }
        ptrs[0] = inBuf
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 100); defer { l.deallocate() }
        let r = UnsafeMutablePointer<Float>.allocate(capacity: 100); defer { r.deallocate() }
        for _ in 0..<60 { core.consumeInput(host: 1, frames: 100, sampleRate: sr, channels: ptrs, channelCount: 1) }
        #expect(core.ring.fill / 2 >= 6_000, "Vorlauf: 6000 Frames angestaut")
        var maxFill = 0
        for k in 0..<3_000 {
            core.consumeInput(host: 1, frames: 100, sampleRate: sr, channels: ptrs, channelCount: 1)
            core.renderOutput(host: 0, frames: 100, sampleRate: sr, l: l, r: r)
            if k > 2 { maxFill = max(maxFill, core.ring.fill / 2) }
        }
        #expect(maxFill <= 300, "Verzögerung ≈ Reserve (100 + 64), nicht \(maxFill)")
        #expect(abs(l[50] - 0.25) < 1e-6, "Signal läuft durch")
        #expect(core.monitorSlips == 0)
    }

    /// Große Eingangspakete (4096) gegen kleine Ausgangsaufrufe (256): kein Springen je Paket,
    /// kein Leerlaufen nach dem Lernen, Signal ohne Bruch (Stephan: „Knackser“, v1.20.39).
    @Test func monitorWithLargeInputPacketsDoesNotClick() throws {
        let core = AudioLoopCore(barClock: BarClock())
        var s = AudioLoopSettings(); s.monitor = true
        core.configure(s, latencyFrames: 0, sampleRate: sr)
        let inBuf = UnsafeMutablePointer<Float>.allocate(capacity: 4096); defer { inBuf.deallocate() }
        let ptrs = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: 1)
        defer { ptrs.deallocate() }
        ptrs[0] = inBuf
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 256); defer { l.deallocate() }
        let r = UnsafeMutablePointer<Float>.allocate(capacity: 256); defer { r.deallocate() }
        var x: Float = 0, last: Float = .nan, maxStep: Float = 0
        var slipsAfterLearning = 0
        for k in 0..<4_000 {
            if k % 16 == 0 {                               // 16 × 256 = 4096
                for f in 0..<4096 { inBuf[f] = x; x += 1e-6 }
                core.consumeInput(host: 1, frames: 4096, sampleRate: sr, channels: ptrs, channelCount: 1)
            }
            core.renderOutput(host: 0, frames: 256, sampleRate: sr, l: l, r: r)
            if k == 1_000 { slipsAfterLearning = core.monitorSlips }
            guard k > 1_000 else { last = l[255]; continue }
            for f in 0..<256 { maxStep = max(maxStep, abs(l[f] - last)); last = l[f] }
        }
        #expect(core.monitorSlips == slipsAfterLearning, "nach dem Lernen kein Leerlaufen")
        #expect(maxStep < 1.6e-6, "größter Schritt \(maxStep)")
    }

    /// Glatter Verlauf: eine Rampe am Eingang kommt am Ausgang ohne Sprung an, auch bei
    /// abweichender Leserate (früher: verworfener/wiederholter Frame je Block).
    @Test func monitorKeepsRampSmooth() {
        let core = AudioLoopCore(barClock: BarClock())
        var s = AudioLoopSettings(); s.monitor = true
        core.configure(s, latencyFrames: 0, sampleRate: sr)
        let inBuf = UnsafeMutablePointer<Float>.allocate(capacity: 600); defer { inBuf.deallocate() }
        let ptrs = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: 1)
        defer { ptrs.deallocate() }
        ptrs[0] = inBuf
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 512); defer { l.deallocate() }
        let r = UnsafeMutablePointer<Float>.allocate(capacity: 512); defer { r.deallocate() }
        var x: Float = 0, last: Float = .nan, maxStep: Float = 0
        for k in 0..<3_000 {
            let n = k % 3 == 0 ? 514 : 512          // Eingang schneller
            for f in 0..<n { inBuf[f] = x; x += 1e-6 }        // stetige Rampe bis ≈ 1,5
            core.consumeInput(host: 1, frames: n, sampleRate: sr, channels: ptrs, channelCount: 1)
            core.renderOutput(host: 0, frames: 512, sampleRate: sr, l: l, r: r)
            guard k > 400 else { last = l[511]; continue }
            for f in 0..<512 {
                let d = abs(l[f] - last); last = l[f]
                maxStep = max(maxStep, d)
            }
        }
        #expect(maxStep < 1.6e-6, "größter Schritt \(maxStep): kein verworfener oder doppelter Frame")
        #expect(core.monitorSlips == 0)
    }

    // MARK: Latenzmessung (T4/M1)

    /// Der Klick geht in den nächsten Ausgangsblock; gemessen wird vom Ausgangs- zum
    /// Eingangszeitstempel des ersten Frames über der Schwelle — Eingang vor dem Senden zählt nicht.
    @Test func loopbackProbeMeasuresBetweenDeviceTimestamps() {
        let core = AudioLoopCore(barClock: BarClock())
        var s = AudioLoopSettings(); s.inputChannel = 0
        core.configure(s, latencyFrames: 0, sampleRate: sr)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 64); defer { l.deallocate() }
        let r = UnsafeMutablePointer<Float>.allocate(capacity: 64); defer { r.deallocate() }
        let inBuf = UnsafeMutablePointer<Float>.allocate(capacity: 64); defer { inBuf.deallocate() }
        let ptrs = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: 1)
        defer { ptrs.deallocate() }
        ptrs[0] = inBuf

        core.startLatencyProbe()
        #expect(core.isProbing)
        let out: UInt64 = 7_000_000_000
        // Eingang vor dem Senden mit Pegel: kein Treffer.
        inBuf.update(repeating: 0.9, count: 64)
        core.consumeInput(host: out - 1_000, frames: 64, sampleRate: sr, channels: ptrs, channelCount: 1)
        #expect(core.latencyProbeTicks == nil)
        core.renderOutput(host: out, frames: 64, sampleRate: sr, l: l, r: r)
        #expect(l[0] > 0.5 && l[4] == 0, "Klick auf den ersten Frames")
        inBuf.update(repeating: 0, count: 64); inBuf[10] = 0.5
        let back = out + UInt64(0.0123 * tps)
        core.consumeInput(host: back, frames: 64, sampleRate: sr, channels: ptrs, channelCount: 1)
        let ticks = try? #require(core.latencyProbeTicks)
        #expect(ticks == back + UInt64(10 * tpf) - out)
        #expect(!core.isProbing)
    }
}

/// Einfacher Zufallsgenerator mit festem Startwert (SplitMix64).
private struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
