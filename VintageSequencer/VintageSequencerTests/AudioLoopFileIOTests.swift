import Foundation
import AVFoundation
import Testing
@testable import VintageSequencer

/// Audiodatei laden/speichern (v1.20.33).
@Suite(.serialized) struct AudioLoopFileIOTests {
    private func writeFile(seconds: Double, sr: Double, channels: AVAudioChannelCount, value: Float = 0.5) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fof-io-\(UUID().uuidString).wav")
        let fmt = try #require(AVAudioFormat(standardFormatWithSampleRate: sr, channels: channels))
        let n = AVAudioFrameCount(seconds * sr)
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: n))
        buf.frameLength = n
        for c in 0..<Int(channels) { for i in 0..<Int(n) { buf.floatChannelData![c][i] = value * (c == 0 ? 1 : -1) } }
        let f = try AVAudioFile(forWriting: url, settings: fmt.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try f.write(from: buf)
        return url
    }

    @Test func barsFollowFileLength() {
        #expect(AudioLoopFileIO.bars(seconds: 4.1, barSeconds: 2) == 2)
        #expect(AudioLoopFileIO.bars(seconds: 0.3, barSeconds: 2) == 1)
        #expect(AudioLoopFileIO.bars(seconds: 100, barSeconds: 2) == 16)
    }

    /// 2,4 s bei 120 BPM (Takt 2 s) → 1 Takt, Aufnahmetempo 100 BPM; Rate auf die Anlage umgerechnet.
    @Test func loadFitsBarsAndConvertsRate() throws {
        let url = try writeFile(seconds: 2.4, sr: 44_100, channels: 2); defer { try? FileManager.default.removeItem(at: url) }
        let st = try AudioLoopFileIO.load(url, sampleRate: 48_000, bpm: 120, quartersPerBar: 4).get()
        #expect(st.bars == 1 && st.sampleRate == 48_000)
        #expect(abs(st.recordedBPM - 100) < 0.5)
        #expect(abs(st.frames - 115_200) <= 2)
        let mid = UnsafeMutablePointer<Float>.allocate(capacity: 1); defer { mid.deallocate() }
        st.left.read(into: mid, from: 50_000, count: 1); #expect(abs(mid[0] - 0.5) < 0.01)
        st.right.read(into: mid, from: 50_000, count: 1); #expect(abs(mid[0] + 0.5) < 0.01)
    }

    @Test func monoGoesToBothSidesAndTooLongIsCut() throws {
        let mono = try writeFile(seconds: 1, sr: 48_000, channels: 1); defer { try? FileManager.default.removeItem(at: mono) }
        let st = try AudioLoopFileIO.load(mono, sampleRate: 48_000, bpm: 120, quartersPerBar: 4).get()
        let v = UnsafeMutablePointer<Float>.allocate(capacity: 1); defer { v.deallocate() }
        st.right.read(into: v, from: 1_000, count: 1)
        #expect(abs(v[0] - 0.5) < 0.01, "Mono auf beiden Seiten")
        let long = try writeFile(seconds: 40, sr: 8_000, channels: 1); defer { try? FileManager.default.removeItem(at: long) }
        let lst = try AudioLoopFileIO.load(long, sampleRate: 8_000, bpm: 120, quartersPerBar: 4).get()
        #expect(lst.bars == 16 && lst.recordedBPM == 120, "zu lang: 16 Takte im Projekttempo")
        let junk = FileManager.default.temporaryDirectory.appendingPathComponent("fof-io-junk.wav")
        try Data("kein audio".utf8).write(to: junk); defer { try? FileManager.default.removeItem(at: junk) }
        if case .success = AudioLoopFileIO.load(junk, sampleRate: 48_000, bpm: 120, quartersPerBar: 4) { Issue.record("Müll geladen") }
    }

    @Test func exportRoundTrips() throws {
        let src = try writeFile(seconds: 2, sr: 48_000, channels: 2, value: 0.25); defer { try? FileManager.default.removeItem(at: src) }
        let st = try AudioLoopFileIO.load(src, sampleRate: 48_000, bpm: 120, quartersPerBar: 4).get()
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("fof-io-out-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: out) }
        #expect(AudioLoopFileIO.exportWAV(st, to: out))
        let f = try AVAudioFile(forReading: out)
        #expect(f.length == Int64(st.frames) && f.fileFormat.channelCount == 2)
        let back = try AudioLoopFileIO.load(out, sampleRate: 48_000, bpm: 120, quartersPerBar: 4).get()
        let v = UnsafeMutablePointer<Float>.allocate(capacity: 1); defer { v.deallocate() }
        back.left.read(into: v, from: 10_000, count: 1)
        #expect(abs(v[0] - 0.25) < 0.001)
    }

    /// Laden ersetzt das Material, setzt die Taktzahl und ist rückgängig zu machen.
    /// v1.20.35: Laden im Hintergrund; Undo stellt auch die Taktzahl wieder her (Codex LR-08).
    @MainActor @Test func importIsUndoableAndSetsBars() async throws {
        let engine = SequencerEngine()
        let um = DocumentUndoManager(); um.groupsByEvent = false; engine.undoManager = um
        let id = try #require(engine.rack.addAudioLoopChannel(name: "L"))
        let barsBefore = try #require(engine.rack.channel(id)?.audioLoop?.bars)
        let url = try writeFile(seconds: 6, sr: 48_000, channels: 2); defer { try? FileManager.default.removeItem(at: url) }
        um.beginUndoGrouping()
        let err: AudioLoopFileIO.ImportError? = await withCheckedContinuation { c in
            engine.importAudioLoopUndoable(id, url: url, actionName: "x") { c.resume(returning: $0) }
        }
        um.endUndoGrouping()
        #expect(err == nil)
        let bars = Int((6 * engine.bpm / 60 / engine.timeSignature.quartersPerBar).rounded())
        #expect(engine.rack.loopMaterial(id)?.bars == bars)
        #expect(engine.rack.channel(id)?.audioLoop?.bars == bars)
        um.undo()
        #expect(engine.rack.loopMaterial(id) == nil)
        #expect(engine.rack.channel(id)?.audioLoop?.bars == barsBefore, "Taktzahl zurück")
        um.redo()
        #expect(engine.rack.loopMaterial(id) != nil && engine.rack.channel(id)?.audioLoop?.bars == bars)
    }
}

extension AudioLoopFileIOTests {
    @MainActor @Test func newLoopAndPatternMuteKeepOriginal() async throws {
        let e = SequencerEngine()
        let um = DocumentUndoManager()
        um.groupsByEvent = false
        e.undoManager = um
        let file = try writeFile(seconds: 2, sr: 48_000, channels: 2)
        defer { try? FileManager.default.removeItem(at: file) }
        let original = try #require(e.addAudioLoopTrack().first?.track.instrumentID)
        let st = try AudioLoopFileIO.load(file, sampleRate: e.rack.loopSampleRate ?? 48_000, bpm: 120, quartersPerBar: 4).get()
        #expect(e.rack.exchangeLoop(original, expected: nil, with: st, keepUndo: false))
        um.beginUndoGrouping()
        let error: AudioLoopFileIO.ImportError? = await withCheckedContinuation { c in
            e.importAsNewLoop(file, action: "New") { c.resume(returning: $0) }
        }
        um.endUndoGrouping()
        #expect(error == nil)
        let b = try #require(e.patterns[1].tracks.last)
        let id = try #require(b.instrumentID)
        #expect(id != original && e.loopPatterns(id).count == e.patterns.count)
        um.beginUndoGrouping()
        e.setPatternLoopMute(row: b.row, pattern: 1, channel: id, muted: true, action: "B")
        um.endUndoGrouping()
        #expect(b.isMuted && e.patterns[0].tracks.last?.isMuted == false)
        #expect(StepRowsModel.content(of: b, meter: .common).loopMuted)
        um.undo()
        #expect(!b.isMuted)
        um.undo()
        #expect(e.rack.channel(id) == nil && e.rack.loopMaterial(original) === st)
        um.redo()
        #expect(e.rack.loopMaterial(id) != nil && e.rack.loopMaterial(original) === st)
    }
}
