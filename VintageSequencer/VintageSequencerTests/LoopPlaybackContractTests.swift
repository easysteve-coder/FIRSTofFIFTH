import Foundation
import Testing
@testable import VintageSequencer

/// Abspielvertrag der Loop-Spur (v1.20.35, Codex-Prüfung LR-01…LR-08).
@Suite(.serialized) struct LoopPlaybackContractTests {
    private let sr = 1000.0
    private var tps: Double { AudioLoopCore.hostTicksPerSecond }

    /// Kern mit 2 Takten Rampe (Wert = Frame) im Slice-Modus, Stücke ¼ = 500 Frames.
    private func sliceCore() throws -> (AudioLoopCore, AudioLoopStorage) {
        let core = AudioLoopCore(barClock: BarClock())
        let st = try #require(AudioLoopStorage(bars: 2, sampleRate: sr, bpm: 120))
        for i in 0..<st.frames { st.left[i] = Float(i) + 1; st.right[i] = Float(i) + 1 }
        core.bind(st)
        var s = AudioLoopSettings(); s.play.mode = .steps; s.play.slice = 4
        core.configure(s, latencyFrames: 0, sampleRate: sr)
        return (core, st)
    }

    private func render(_ core: AudioLoopCore, _ n: Int = 400) -> [Float] {
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n); defer { l.deallocate() }
        let r = UnsafeMutablePointer<Float>.allocate(capacity: n); defer { r.deallocate() }
        core.renderOutput(host: 9_000_000_000, frames: n, sampleRate: sr, l: l, r: r)
        return Array(UnsafeBufferPointer(start: l, count: n))
    }

    @Test func triggersAreOrderedByOffset() throws {
        let (core, _) = try sliceCore()
        core.pushTrigger(offset: 300, packed: AUEvent.pack(0x90, 37, 127))   // Stück 2 ab 500
        core.pushTrigger(offset: 100, packed: AUEvent.pack(0x90, 36, 127))   // Stück 1 ab 0
        let out = render(core)
        // Einblendung 48 Frames: bei Frame 100 + 48 voller Pegel, Wert = Materialframe + 1.
        #expect(out[100] == 0 && out[101] > 0 && abs(out[148] - 49) < 0.01, "erst Stück 1 ab Frame 100")
        #expect(abs(out[399] - 501 - 99) < 2, "Stück 2 ab Frame 300 (\(out[399]))")
    }

    @Test func offsetsAreNotShiftedByOutputAdvance() throws {
        let (core, _) = try sliceCore()
        core.setOutputAdvance(UInt64(0.25 * tps))           // 250 Frames Kettenlatenz
        core.pushTrigger(offset: 200, packed: AUEvent.pack(0x90, 36, 127))
        let out = render(core)
        #expect(out[200] == 0 && out[201] > 0 && abs(out[248] - 49) < 0.01, "Stück beginnt genau am Offset")
    }

    @Test func overflowEndsTheVoice() throws {
        let (core, _) = try sliceCore()
        for _ in 0..<LoopPlaybackDSP.maxTriggers { core.pushTrigger(offset: 0, packed: AUEvent.pack(0x90, 36, 127)) }
        core.pushTrigger(offset: 10, packed: AUEvent.pack(0x80, 36, 0))     // fällt weg
        _ = render(core, 100)
        #expect(core.triggerOverflows == 1)
        let next = render(core, 100)
        #expect(next[99] == 0, "Stimme endet statt zu hängen")
    }

    @Test func noteOffMatchesChannelAndNote() throws {
        let (core, _) = try sliceCore()
        core.pushTrigger(offset: 0, packed: AUEvent.pack(0x90, 36, 127))    // Kanal 1
        core.pushTrigger(offset: 10, packed: AUEvent.pack(0x91, 36, 127))   // Kanal 2 übernimmt
        core.pushTrigger(offset: 20, packed: AUEvent.pack(0x80, 36, 0))     // Off Kanal 1: fremd
        let out = render(core, 200)
        #expect(out[199] > 0, "fremdes Off beendet die Stimme nicht")
        core.pushTrigger(offset: 0, packed: AUEvent.pack(0x81, 36, 0))
        let next = render(core, 200)
        #expect(next[199] == 0)
    }

    @Test func newOccupancyAndMaterialStartSilent() throws {
        let (core, st) = try sliceCore()
        core.pushTrigger(offset: 0, packed: AUEvent.pack(0x90, 36, 127))
        #expect(render(core, 100)[99] > 0)
        core.beginOccupancy(core.occupancyEpoch &+ 1)
        core.bind(st)
        #expect(render(core, 100)[99] == 0, "neue Belegung: still bis zum nächsten Auslöser")
        core.pushTrigger(offset: 0, packed: AUEvent.pack(0x90, 36, 127))
        #expect(render(core, 100)[99] > 0)
        let other = try #require(AudioLoopStorage(bars: 2, sampleRate: sr, bpm: 120))
        core.bind(other)
        #expect(render(core, 100)[99] == 0, "neues Material: still")
    }

    @Test func sliceLengthFollowsMaterialMeter() throws {
        // 6/8 bei 120 BPM: 3 Viertel = 1,5 s = 1500 Frames, 12 Sechzehntel.
        let bf = AudioLoopStorage.barFrames(bpm: 120, sampleRate: sr, quarters: 3)
        let st = try #require(AudioLoopStorage(bars: 1, sampleRate: sr, bpm: 120, barFrames: bf))
        #expect(st.sixteenthsPerBar == 12 && st.sixteenthFrames == 125)
        let p = try #require(AudioLoopCore.makePrerender(st, barFrames: 1800))
        #expect(p.sixteenthsPerBar == 12, "Vorberechnung behält die Metrik")
    }

    /// Feste Länge über einen Taktartwechsel: 5/8 aus einem 6/8-Loop, danach ein 4/4-Takt.
    @Test func trimKeepsFixedMusicalLengthAcrossMeterChange() throws {
        let clock = BarClock(); clock.beginSession()
        let core = AudioLoopCore(barClock: clock)
        let bf = AudioLoopStorage.barFrames(bpm: 120, sampleRate: sr, quarters: 3)      // 1500
        let st = try #require(AudioLoopStorage(bars: 1, sampleRate: sr, bpm: 120, barFrames: bf))
        for i in 0..<st.frames { st.left[i] = Float(i); st.right[i] = Float(i) }
        core.bind(st)
        let h0: UInt64 = 5_000_000_000
        let bar = UInt64(1.5 * tps)
        clock.publish(bar: 0, host: h0, pulse: 0, barPulses: 72)
        clock.publish(bar: 1, host: h0 + bar, pulse: 72, barPulses: 72)
        clock.publish(bar: 2, host: h0 + 2 * bar, pulse: 144, barPulses: 96)        // 4/4-Takt
        core.markActive(tickTime: h0, spanTicks: 10 * bar, epoch: core.occupancyEpoch)
        var s = AudioLoopSettings(); s.bars = 1; s.trim = LoopTrim(units: 10, perBar: 12)   // 5/8
        core.configure(s, latencyFrames: 0, sampleRate: sr)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 8); defer { l.deallocate() }
        let r = UnsafeMutablePointer<Float>.allocate(capacity: 8); defer { r.deallocate() }
        // Puls 144: 144 − 2·60 = 24 von 60 Pulsen → 24/60 × 1250 = 500.
        core.renderOutput(host: h0 + 2 * bar, frames: 8, sampleRate: sr, l: l, r: r)
        #expect(abs(l[0] - 500) <= 1, "\(l[0])")
        // Mitten im 4/4-Takt mit echter Pulsdauer (120 BPM: 1/48 s je Puls, Codex R2-03):
        // 0,5 s = 24 Pulse → Puls 168 → 48 von 60 → 1000 (mit Materialframes gerechnet wären es 32).
        let pt = Int(tps * 2.5 / 120)
        clock.publish(bar: 2, host: h0 + 2 * bar, pulse: 144, barPulses: 96, pulseTicks: pt)
        core.renderOutput(host: h0 + 2 * bar + UInt64(0.5 * tps), frames: 8, sampleRate: sr, l: l, r: r)
        #expect(abs(l[0] - 1000) <= 2, "\(l[0])")
        // Hinter dem Materialtakt (1500 Frames), aber im echten 4/4-Takt (2000): klingt weiter.
        core.renderOutput(host: h0 + 2 * bar + UInt64(1.7 * tps), frames: 8, sampleRate: sr, l: l, r: r)
        #expect(l[0] > 0, "kein Abriss hinter der Materialtaktlänge")
    }

    @Test func stretchRangeIsHalfToDouble() throws {
        let st = try #require(AudioLoopStorage(bars: 1, sampleRate: 48_000, bpm: 120))
        #expect(AudioLoopCore.prerenderBarFrames(st, bpm: 70, quartersPerBar: 4) != nil)
        #expect(AudioLoopCore.prerenderBarFrames(st, bpm: 50, quartersPerBar: 4) == nil, "unter halber Geschwindigkeit nicht")
        #expect(AudioLoopCore.prerenderBarFrames(st, bpm: 250, quartersPerBar: 4) == nil)
    }

    /// Undo des Ausgangs nimmt auch die automatische Umschaltung auf die Slice-Spur zurück.
    @MainActor @Test func undoOfOutputRestoresPlayMode() throws {
        let engine = SequencerEngine()
        let um = DocumentUndoManager(); um.groupsByEvent = false; engine.undoManager = um
        let loopID = try #require(engine.rack.addAudioLoopChannel(name: "Loop"))
        var s = try #require(engine.rack.channel(loopID)?.audioLoop); s.play.mode = .reverse
        engine.rack.setAudioLoopSettings(s, for: loopID)
        let td = engine.currentPattern.tracks[0]
        um.beginUndoGrouping(); engine.setOutput(of: td, to: loopID); um.endUndoGrouping()
        #expect(engine.rack.channel(loopID)?.audioLoop?.play.mode == .steps)
        um.undo()
        #expect(engine.rack.channel(loopID)?.audioLoop?.play.mode == .reverse)
        #expect(td.output == .midi)
        um.redo()
        #expect(engine.rack.channel(loopID)?.audioLoop?.play.mode == .steps)
    }
}
