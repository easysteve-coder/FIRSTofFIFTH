import Testing
import Foundation
import AVFoundation
import Atomics
@testable import VintageSequencer

// v1.20.228 — Messung zu Abstimmung 13: Rechnen mehrere schwere Instrumente auf eigenen Strängen wirklich gleichzeitig,
// auch im Hilfsprozess der Plug-ins? Surge XT mit gehaltenem Akkord (16 Stimmen), 512 Frames @ 48 kHz (10,7 ms).
// Nacheinander: eine Offline-Engine mit n Instanzen (wie heute der Audio-Thread). Parallel: n `ParallelVoice`, je Block
// alle bestellen und warten, bis alle fertig sind. Nur auf Anforderung:
// `TEST_RUNNER_FOF_BENCH=1 xcodebuild … -only-testing:VintageSequencerTests/ParallelRenderBenchmark test`.
// Ergebnis in `fof-parallel-render.txt` im temporären Ordner.
@MainActor @Suite(.serialized) struct ParallelRenderBenchmark {
    nonisolated static var enabled: Bool { ProcessInfo.processInfo.environment["FOF_BENCH"] != nil }
    private static let surge = AudioComponentDescription(componentType: kAudioUnitType_MusicDevice, componentSubType: 0x53675854,
                                                         componentManufacturer: 0x566D6241, componentFlags: 0, componentFlagsMask: 0)
    private static let frames = 512
    private static let blocks = 400

    private func instantiate(_ inProcess: Bool) async -> AVAudioUnit? {
        await withCheckedContinuation { c in
            AVAudioUnit.instantiate(with: Self.surge, options: inProcess ? [] : .loadOutOfProcess) { u, _ in c.resume(returning: u) }
        }
    }

    private static func chord(_ u: AVAudioUnit) {
        for k in 0..<16 {
            var b: [UInt8] = [0x90, UInt8(36 + k * 3), 100]
            u.auAudioUnit.scheduleMIDIEventBlock?(AUEventSampleTimeImmediate, 0, 3, &b)
        }
    }

    private static func stats(_ t: [Double]) -> (mean: Double, p95: Double) {
        let s = t.sorted()
        return (s.reduce(0, +) / Double(s.count), s[Int(Double(s.count) * 0.95)])
    }

    /// Wandzeit je Block in µs, alle Instanzen nacheinander in einer Engine.
    private func serial(_ n: Int, inProcess: Bool) async throws -> (mean: Double, p95: Double) {
        let e = AVAudioEngine()
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        try e.enableManualRenderingMode(.offline, format: format, maximumFrameCount: AVAudioFrameCount(Self.frames))
        var units: [AVAudioUnit] = []
        for _ in 0..<n {
            let u = try #require(await instantiate(inProcess))
            e.attach(u); e.connect(u, to: e.mainMixerNode, format: format); units.append(u)
        }
        try e.start()
        defer { e.stop() }
        let buf = AVAudioPCMBuffer(pcmFormat: e.manualRenderingFormat, frameCapacity: AVAudioFrameCount(Self.frames))!
        var t: [Double] = []
        for i in 0..<(Self.blocks + 40) {
            if i == 0 { units.forEach(Self.chord) }
            let t0 = DispatchTime.now().uptimeNanoseconds
            _ = try e.renderOffline(AVAudioFrameCount(Self.frames), to: buf)
            if i >= 40 { t.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1000) }
        }
        return Self.stats(t)
    }

    /// Wandzeit je Block in µs, jede Instanz auf eigenem Strang (bestellen bis alle fertig).
    private func parallel(_ n: Int, inProcess: Bool) async throws -> (mean: Double, p95: Double) {
        var voices: [ParallelVoice] = []
        for _ in 0..<n {
            let u = try #require(await instantiate(inProcess))
            let v = try ParallelVoice(units: [u], sampleRate: 48_000, maxFrames: Self.frames, periodFrames: Self.frames)
            v.prepare = { job in if job.sampleTime == 0 { Self.chord(u) } }
            voices.append(v)
        }
        defer { voices.forEach { $0.stop() } }
        let l = UnsafeMutablePointer<Float>.allocate(capacity: Self.frames), r = UnsafeMutablePointer<Float>.allocate(capacity: Self.frames)
        defer { l.deallocate(); r.deallocate() }
        let t0Host = mach_absolute_time()
        func host(_ s: Int64) -> UInt64 { t0Host + UInt64(Double(s) * ParallelVoice.hostTicksPerSecond / 48_000) }
        voices.forEach { $0.prime(sampleTime: 0, hostTime: host(0)) }
        for v in voices { _ = v._waitIdle(timeout: 5) }
        var t: [Double] = []
        for i in 0..<(Self.blocks + 40) {
            let s = Int64(i * Self.frames)
            let t0 = DispatchTime.now().uptimeNanoseconds
            for v in voices { v.pull(sampleTime: s, hostTime: host(s), frames: Self.frames, left: l, right: r) }
            // Warten, bis alle den nächsten Block fertig haben (enges Abfragen, Messung).
            for v in voices { while v._openSlots > 0 && !Self.ready(v) { } }
            if i >= 40 { t.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1000) }
        }
        let missed = voices.map { $0.missed.load(ordering: .relaxed) }.reduce(0, +)
        #expect(missed == 0)
        return Self.stats(t)
    }

    private static func ready(_ v: ParallelVoice) -> Bool { v._allReady }

    @Test(.enabled(if: ParallelRenderBenchmark.enabled)) func serialVersusParallel() async throws {
        var lines = ["FoF paralleles Rendern, Surge XT mit 16-stimmigem Akkord, 512 Frames @ 48 kHz (Blockzeit 10667 µs)"]
        for inProcess in [false, true] {
            for n in [1, 2, 4] {
                let s = try await serial(n, inProcess: inProcess)
                let p = try await parallel(n, inProcess: inProcess)
                lines.append(String(format: "%@  %d Instanzen  nacheinander: Mittel %.0f µs, p95 %.0f  |  je eigener Strang: Mittel %.0f µs, p95 %.0f",
                                    inProcess ? "eigener Prozess" : "Hilfsprozess   ", n, s.mean, s.p95, p.mean, p.p95))
            }
        }
        let text = lines.joined(separator: "\n") + "\n"
        try text.write(to: URL(fileURLWithPath: NSTemporaryDirectory() + "fof-parallel-render.txt"), atomically: true, encoding: .utf8)
        print(text)
    }
}
