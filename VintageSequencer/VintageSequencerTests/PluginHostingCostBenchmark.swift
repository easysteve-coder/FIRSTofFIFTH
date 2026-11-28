import Testing
import Foundation
import AVFoundation
@testable import VintageSequencer

// v1.20.111 — Messung (Stephan: „alles durchziehen“, Leistung iMac): Was kostet der Hilfsprozess
// je Audioblock gegenüber dem Laden im eigenen Prozess? Offline-Rendern derselben Zahl Surge-XT-
// Instanzen (ohne Noten) in beiden Arten, Wandzeit je 256er-Block. Nur auf Anforderung:
// `TEST_RUNNER_FOF_BENCH=1 xcodebuild … -only-testing:VintageSequencerTests/PluginHostingCostBenchmark test`.
// Ergebnis in `fof-plugin-hosting-cost.txt` im temporären Ordner.
@MainActor @Suite(.serialized) struct PluginHostingCostBenchmark {
    nonisolated static var enabled: Bool { ProcessInfo.processInfo.environment["FOF_BENCH"] != nil }
    private static let surge = AudioComponentDescription(componentType: kAudioUnitType_MusicDevice, componentSubType: 0x53675854,
                                                         componentManufacturer: 0x566D6241, componentFlags: 0, componentFlagsMask: 0)

    private func instantiate(_ inProcess: Bool) async -> AVAudioUnit? {
        await withCheckedContinuation { c in
            AVAudioUnit.instantiate(with: Self.surge, options: inProcess ? [] : .loadOutOfProcess) { u, _ in c.resume(returning: u) }
        }
    }

    /// Mittel, p95 und Maximum der Wandzeit je Block in µs.
    private func measure(inProcess: Bool, count: Int, blocks: Int) async throws -> (mean: Double, p95: Double, max: Double) {
        let e = AVAudioEngine()
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        try e.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 256)
        for _ in 0..<count {
            let u = try #require(await instantiate(inProcess))
            e.attach(u); e.connect(u, to: e.mainMixerNode, format: format)
        }
        try e.start()
        let buf = AVAudioPCMBuffer(pcmFormat: e.manualRenderingFormat, frameCapacity: 256)!
        var times: [Double] = []
        for i in 0..<(blocks + 50) {
            let t0 = DispatchTime.now().uptimeNanoseconds
            _ = try e.renderOffline(256, to: buf)
            let dt = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1000
            if i >= 50 { times.append(dt) }                       // Anlauf verwerfen
        }
        e.stop()
        times.sort()
        return (times.reduce(0, +) / Double(times.count), times[Int(Double(times.count) * 0.95)], times.last ?? 0)
    }

    @Test(.enabled(if: PluginHostingCostBenchmark.enabled)) func outOfProcessVersusInProcess() async throws {
        var lines = ["FoF Plug-in-Hosting, Surge XT ohne Noten, 256 Frames @ 48 kHz (Blockzeit 5333 µs)"]
        for n in [1, 4, 8] {
            let out = try await measure(inProcess: false, count: n, blocks: 1000)
            let inp = try await measure(inProcess: true, count: n, blocks: 1000)
            lines.append(String(format: "%d Instanzen  Hilfsprozess: Mittel %.0f µs, p95 %.0f, max %.0f  |  eigener Prozess: Mittel %.0f µs, p95 %.0f, max %.0f",
                                n, out.mean, out.p95, out.max, inp.mean, inp.p95, inp.max))
        }
        let text = lines.joined(separator: "\n") + "\n"
        try text.write(to: URL(fileURLWithPath: NSTemporaryDirectory() + "fof-plugin-hosting-cost.txt"), atomically: true, encoding: .utf8)
        print(text)
    }
}
