import Testing
import Foundation
import AVFoundation
@testable import VintageSequencer

// Import komprimierter Dateien (15.12.2026, FTFR.m4a): AVAudioFile meldet ein Lesen am Ende einer m4a als Fehler.

@Suite struct LinearAudioImportTests {
    @Test func m4aImportsCompletely() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fof-m4a-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let src = dir.appendingPathComponent("ton.m4a")
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100.0,
                                       AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000]
        do {
            let f = try AVAudioFile(forWriting: src, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let fmt = f.processingFormat
            let buf = try #require(AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 44_100))
            buf.frameLength = 44_100
            for ch in 0..<Int(fmt.channelCount) {
                for i in 0..<Int(buf.frameLength) { buf.floatChannelData![ch][i] = sin(Float(i) * 0.05) * 0.5 }
            }
            try f.write(from: buf)
        }
        let out = try LinearAudioImport.convert(src, rate: 48_000, into: dir)
        // Etwa eine Sekunde in 48 kHz (AAC hat Vor- und Nachlauf von einigen Paketen).
        #expect(out.frames > 44_000 && out.frames < 52_000)
    }
}

// Farbe der Audiospuren (15.12.2026, Stephan: „Audiospuren brauchen Farbe“).
@MainActor @Suite(.serialized) struct LinearAudioColorTests {
    @Test func newTracksGetDistinctColorsThatRoundTrip() throws {
        let e = SequencerEngine()
        let a = try #require(e.rack.addLinearChannel(name: "A"))
        let b = try #require(e.rack.addLinearChannel(name: "B"))
        let ca = try #require(e.rack.channel(a)?.audioLinear?.colorIndex)
        let cb = try #require(e.rack.channel(b)?.audioLinear?.colorIndex)
        #expect(ca != cb)
        e.setLinearColor(a, 9)
        #expect(e.rack.channel(a)?.audioLinear?.colorIndex == 9)
        let data = try JSONEncoder().encode(try #require(e.rack.channel(a)?.audioLinear))
        #expect(try JSONDecoder().decode(LinearAudioSettings.self, from: data).colorIndex == 9)
        // Ohne Schlüssel (ältere Dateien): Farbe nach der Lage.
        #expect(try JSONDecoder().decode(LinearAudioSettings.self, from: Data("{}".utf8)).colorIndex == nil)
    }

}
