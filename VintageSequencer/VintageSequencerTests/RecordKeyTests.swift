import Testing
import Foundation
@testable import VintageSequencer

/// Aufnahmetaste, Lampe und Eingangspegel der linearen Spur (v1.20.317).
@MainActor struct RecordKeyTests {
    @Test func loopStatusMapsToThePhase() {
        var st = AudioLoopDisplay.Status()
        #expect(st.recordPhase == .idle)
        st.requested = true
        #expect(st.recordPhase == .armed)
        st.state = .recording
        #expect(st.recordPhase == .recording)
        st.state = .finishing
        #expect(st.recordPhase == .finishing)
        #expect(RecordPhase.armed.blinks && RecordPhase.finishing.blinks)
        #expect(!RecordPhase.idle.blinks && !RecordPhase.recording.blinks)
    }

    /// Scharf misst die Aufnahmeseite den gewählten Eingang, auch ohne laufenden Song; Abholen setzt zurück.
    @Test func armedLinearTrackMetersItsInput() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fof-meter-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let c = LinearAudioController(barClock: BarClock())
        c.recordFolder = { folder }
        _ = c.source(slot: 1, rate: 48_000)
        let id = UUID()
        c.timeline = { LinearTimeline(bpm: 120, startPulse: 0, cycle: nil, songLoops: false, totalPulses: 960) }
        c.channelName = { _ in "Gitarre" }
        c.occupy(id, slot: 1, settings: LinearAudioSettings(input: 1, stereo: false, regions: []))
        #expect(c.inputMeter(id) == nil || c.inputMeter(id)?.takeInputPeak() == 0)
        c.setArmed(id, true)
        let meter = try #require(c.inputMeter(id))
        let rec = try #require(c._recorder(slot: 1))
        // Eingang 2 (Index 1) trägt 0,5, Eingang 1 lauter: gemessen wird nur der gewählte.
        var a = [Float](repeating: 0.9, count: 256), b = [Float](repeating: -0.5, count: 256)
        a.withUnsafeMutableBufferPointer { ap in b.withUnsafeMutableBufferPointer { bp in
            var chans: [UnsafeMutablePointer<Float>?] = [ap.baseAddress, bp.baseAddress]
            chans.withUnsafeMutableBufferPointer { cp in
                rec.consume(host: 0, frames: 256, tpf: 0, sampleRate: 48_000, channels: cp.baseAddress!, channelCount: 2)
            }
        } }
        #expect(abs(meter.takeInputPeak() - 0.5) < 1e-6)
        #expect(meter.takeInputPeak() == 0)
        c.setArmed(id, false)
    }
}
