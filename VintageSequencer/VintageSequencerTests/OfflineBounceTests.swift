import Testing
import Foundation
import AVFoundation
@testable import VintageSequencer

/// Offline-Bounce Stufe 1 (v1.20.485): Summe aus Regionen, Pegel, Blenden und Fader stimmt mit der Rechnung überein.
@Suite(.serialized) struct OfflineBounceTests {
    private func tone(_ url: URL, rate: Double, frames: Int) throws -> [Float] {
        let fmt = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        let f = try AVAudioFile(forWriting: url, settings: fmt.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(frames))!
        b.frameLength = AVAudioFrameCount(frames)
        var v = [Float]()
        for i in 0..<frames {
            let x = Float(sin(Double(i) * 2 * .pi * 441 / rate)) * 0.5
            b.floatChannelData![0][i] = x; b.floatChannelData![1][i] = x
            v.append(x)
        }
        try f.write(from: b)
        return v
    }

    private func read(_ url: URL) throws -> [Float] {
        let f = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
        try f.read(into: b)
        return Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
    }

    @Test func mixMatchesRegionsGainFadeAndFader() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("offline-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let rate = 48_000.0, frames = 24_000
        let src = try tone(dir.appendingPathComponent("a.caf"), rate: rate, frames: frames)
        var eq = ChannelEQ()
        eq.isOn = false
        let region = AudioRegionMap.Region(songStart: 1000, length: 20_000, file: 0, fileOffset: 2000, gain: 0.5,
                                           fadeIn: 400, fadeOut: 0)
        let job = OfflineBounceJob(channels: [.init(name: "A", regions: [region], files: [dir.appendingPathComponent("a.caf")],
                                                    eq: eq, volume: 1, pan: 0, effects: [])],
                                   rate: rate, bpm: 120, meter: .common, startFrame: 0, endFrame: 22_000, masterVolume: 1)
        let target = dir.appendingPathComponent("out")
        var format = BounceFormat(); format.bits = 32
        try OfflineBounce.run(job, units: [[]], format: format, destination: target, name: "Master",
                              progress: { _ in }, cancelled: { false })
        let out = try read(target.appendingPathComponent("Master.wav"))
        #expect(out.count >= 22_000)
        // Vor der Region still, dann Quelle ab Versatz 2000 × Pegel 0,5 mit linearer Einblendung.
        #expect(out[0..<1000].allSatisfy { abs($0) < 1e-6 })
        var maxErr: Float = 0
        for k in 0..<20_000 {
            var g: Float = 0.5
            if k < 400 { g *= (Float(k) + 0.5) / 400 }
            maxErr = max(maxErr, abs(out[1000 + k] - src[2000 + k] * g))
        }
        #expect(maxErr < 1e-3)
    }
}
