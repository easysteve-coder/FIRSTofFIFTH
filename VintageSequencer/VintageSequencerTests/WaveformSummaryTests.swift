import Testing
import Foundation
import AVFoundation
@testable import VintageSequencer

// v1.20.233 — Wellenformen der linearen Audiospur: Stufen, Spalten, Lesen aus der Datei, Cache.

@MainActor @Suite(.serialized) struct WaveformSummaryTests {

    private func summary(_ left: [Float], _ right: [Float]? = nil, chunk: Int = 1000) -> WaveformSummary {
        var b = WaveformSummary.Builder()
        var i = 0
        while i < left.count {
            let n = min(chunk, left.count - i)
            left.withUnsafeBufferPointer { l in
                if let right {
                    right.withUnsafeBufferPointer { r in b.append([l.baseAddress! + i, r.baseAddress! + i], frames: n) }
                } else {
                    b.append([l.baseAddress! + i], frames: n)
                }
            }
            i += n
        }
        return b.finish()
    }

    /// Spitzen bleiben in jeder Stufe erhalten, unabhängig von der Paketgröße beim Anliefern.
    @Test func peaksSurviveEveryLevel() {
        var x = [Float](repeating: 0.01, count: 200_000)
        x[123_457] = 0.9
        x[70_000] = -0.7
        for chunk in [1000, 4096, 65536] {
            let s = summary(x, chunk: chunk)
            #expect(s.frames == 200_000)
            #expect(s.levels.map(\.block) == [256, 4096, 65536, 1_048_576])
            #expect(s.levels[0].mins.count == (200_000 + 255) / 256)
            for l in s.levels {
                #expect(l.maxs.max() == 0.9)
                #expect(l.mins.min() == -0.7)
            }
        }
    }

    /// Kanäle werden zusammengefasst; Spalten außerhalb der Datei bleiben leer.
    @Test func columnsMergeChannelsAndStayInFile() {
        let l = [Float](repeating: 0.2, count: 10_000)
        var r = [Float](repeating: -0.1, count: 10_000)
        r[9_000] = -0.8
        let s = summary(l, r)
        let cols = s.columns(from: 0, length: 20_000, count: 4)
        #expect(cols[0].max == 0.2 && cols[0].min == -0.1)
        #expect(cols[1].min == -0.8)
        #expect(cols[2].min == 0 && cols[2].max == 0 && cols[3].max == 0)
        // Ausschnitt (Region mit Dateianfang) und viele schmale Spalten.
        let part = s.columns(from: 8_960, length: 512, count: 2)
        #expect(part[0].min == -0.8)
        #expect(s.columns(from: 0, length: 10_000, count: 2000).count == 2000)
    }

    /// Gröbere Stufe bei weitem Zoom liefert dieselben Spitzen wie die feinste.
    @Test func coarseLevelMatchesFine() {
        var x = (0..<1_000_000).map { Float(sin(Double($0) * 0.001)) * 0.5 }
        x[777_777] = 1
        let s = summary(x, chunk: 65536)
        let coarse = s.columns(from: 0, length: 1_000_000, count: 10)       // 100k je Spalte → Stufe 65536
        let fine = s.columns(from: 0, length: 1_000_000, count: 3000)       // ~333 je Spalte → Stufe 256
        #expect(coarse[7].max == 1)
        #expect(fine.map(\.max).max() == 1)
        #expect(abs((coarse.map(\.min).min() ?? 0) - (fine.map(\.min).min() ?? 0)) < 1e-6)
    }

    /// Blendenverlauf wie der Audioleser; größter Faktor im Bereich an der lautesten Stelle (R16-08).
    @Test func envelopeFollowsFades() {
        #expect(RegionWaveform.envelope(0, length: 1000, fadeIn: 500, fadeOut: 0) < 0.01)
        #expect(RegionWaveform.envelope(500, length: 1000, fadeIn: 100, fadeOut: 100) == 1)
        #expect(RegionWaveform.envelope(999, length: 1000, fadeIn: 0, fadeOut: 500) < 0.01)
        // Spalte über der ganzen Einblendung: der letzte Frame hat fast vollen Pegel.
        #expect(RegionWaveform.maxEnvelope(0, 1024, length: 4096, fadeIn: 1024, fadeOut: 0) > 0.99)
        #expect(RegionWaveform.maxEnvelope(3072, 4096, length: 4096, fadeIn: 0, fadeOut: 1024) > 0.99)
        #expect(RegionWaveform.maxEnvelope(0, 10, length: 4096, fadeIn: 1024, fadeOut: 0) < 0.01)
    }

    /// Ausschnittgrenze (R16-08): eine Spitze knapp vor dem Regionsanfang erscheint nicht; Gewichte je Eintrag.
    @Test func trimmedPeakStaysHiddenAndWeightsApply() {
        var x = [Float](repeating: 0.05, count: 8192)
        x[1150] = 0.9                                     // Eintrag 1024…1279 (Stufe 256 = Einträge 4)
        let s = summary(x)
        let cols = s.columns(from: 1200, length: 4000, count: 4)
        #expect(cols[0].max < 0.1, "\(cols[0])")
        #expect(s.columns(from: 1000, length: 4000, count: 4)[0].max == 0.9)
        // Impuls am Ende einer Einblendung: Spalte zeigt (fast) vollen Pegel.
        var y = [Float](repeating: 0, count: 4096)
        y[1023] = 1
        let t = summary(y)
        let w = t.columns(from: 0, length: 4096, count: 4) { a, b in
            RegionWaveform.maxEnvelope(a, b, length: 4096, fadeIn: 1024, fadeOut: 0)
        }
        #expect(w[0].max > 0.99)
        let neg = t.columns(from: 0, length: 4096, count: 4) { _, _ in -0.5 }   // Polarität
        #expect(neg[0].min == -0.5 && neg[0].max <= 0)
    }

    /// Lesen aus einer echten Datei im Hintergrund; der Cache meldet sich über `revision`.
    @Test func storeReadsFileInBackground() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fof-wave-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        do {
            let f = try AVAudioFile(forWriting: url, settings: fmt.settings)
            let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 48_000)!
            buf.frameLength = 48_000
            for i in 0..<48_000 { buf.floatChannelData![0][i] = 0.1; buf.floatChannelData![1][i] = i == 30_000 ? -0.6 : 0 }
            try f.write(from: buf)
        }
        let store = WaveformStore()
        let state = store.state(for: url.path)
        let rev = state.revision
        #expect(store.summary(for: url.path) == nil)
        await store._waitIdle()
        #expect(state.revision != rev)
        let s = try #require(store.summary(for: url.path))
        #expect(s.frames == 48_000)
        #expect(s.levels[0].mins.min() == -0.6)
        #expect(s.levels[0].maxs.max() == 0.1)
        // Ersetzte Datei (R16-09): andere Länge → neu gelesen; gelöschte → ausgetragen.
        do {
            try FileManager.default.removeItem(at: url)
            let f = try AVAudioFile(forWriting: url, settings: fmt.settings)
            let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 24_000)!
            buf.frameLength = 24_000
            for i in 0..<24_000 { buf.floatChannelData![0][i] = 0.3; buf.floatChannelData![1][i] = 0 }
            try f.write(from: buf)
        }
        store._checkFiles()
        for _ in 0..<200 where store.summary(for: url.path)?.frames != 24_000 { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(store.summary(for: url.path)?.frames == 24_000)
        try FileManager.default.removeItem(at: url)
        store._checkFiles()
        for _ in 0..<200 where store.summary(for: url.path) != nil { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(store.summary(for: url.path) == nil)
        #expect(store.summary(for: url.path + ".fehlt") == nil)
    }
}
