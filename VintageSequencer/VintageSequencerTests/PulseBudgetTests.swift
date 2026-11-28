import Testing
import Foundation
@testable import VintageSequencer

// R28-05 (v1.20.115): Budget je Puls und MIDI-Spur, flacher Ereignissatz, Messung im ungünstigsten Fall.
@MainActor @Suite(.serialized) struct PulseBudgetTests {

    private func lane(_ notes: [MIDINote]) -> LaneData {
        let l = LaneData(stepCount: 1, kind: .midi)
        l.stepLengthNumerator = 16; l.stepLengthDenominator = 1
        l.regions = [MIDIRegion(name: "r", start: 0, length: 3840, notes: notes)]
        return l
    }

    @Test func duplicatesMergeAndAPulseKeepsAtMostTheBudget() {
        var notes = (0..<100).map { MIDINote(start: 0, length: 40, pitch: $0, velocity: 100) }
        notes.append(MIDINote(start: 0, length: 400, pitch: 5, velocity: 100))      // doppelt, länger
        notes.append(MIDINote(start: 960, length: 40, pitch: 60, velocity: 100))
        let r = lane(notes).midiEventsBudgeted()
        #expect(r.events.filter { $0.pulse == 0 }.count == MIDITime.maxNotesPerPulse)
        #expect(r.dropped == 101 - MIDITime.maxNotesPerPulse)
        #expect(r.events.first { $0.pitch == 5 }?.durationPulses == 10, "der längere bleibt")
        #expect(r.events.last?.pitch == 60, "andere Pulse unberührt")
        let few = lane([MIDINote(start: 0, length: 40, pitch: 1, velocity: 1)]).midiEventsBudgeted()
        #expect(few.dropped == 0 && few.events.count == 1)
    }

    /// 16 MIDI-Spuren, jede mit vollem Budget auf demselben Puls: alle Ons hinaus, alle Offs folgen,
    /// Dauer des Ticks gemessen (Datei `fof-pulse-budget.txt`).
    @Test func worstCaseBurstFitsInATick() throws {
        let e = SequencerEngine()
        e.bpm = 120
        for t in e.patterns[0].tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } }
        for k in 0..<16 {
            let td = try #require(e.addTrack(kind: .midi).first { $0.pattern === e.patterns[0] }?.track)
            td.midiChannel = k + 1
            td.lane.stepLengthNumerator = 16
            td.lane.regions = [MIDIRegion(name: "r", start: 0, length: 3840, notes:
                (0..<MIDITime.maxNotesPerPulse).map { MIDINote(start: 0, length: 200, pitch: 30 + $0, velocity: 100) })]
        }
        final class Count: @unchecked Sendable { let l = NSLock(); var on = 0, off = 0 }
        let c = Count()
        e.midi._testSendObserver = { b0, _, b2, _, _ in
            c.l.lock(); defer { c.l.unlock() }
            if b0 & 0xF0 == 0x90, b2 > 0 { c.on += 1 } else if b0 & 0xF0 == 0x80 || b0 & 0xF0 == 0x90 { c.off += 1 }
        }
        defer { e.midi._testSendObserver = nil }
        e.publishSnapshot()
        e._rt1SetupRuntimesForTest()
        let gap = HostTime.nanosToMachTime(UInt64(60.0 / (e.bpm * 24.0) * 1_000_000_000))
        let t0 = mach_absolute_time() + 1_000_000_000
        let a = DispatchTime.now().uptimeNanoseconds
        e.clockTick(at: t0)
        let burst = Double(DispatchTime.now().uptimeNanoseconds - a) / 1e6
        for p in 1..<20 { e.clockTick(at: t0 + UInt64(p) * gap) }
        e.stop()
        c.l.lock(); let on = c.on, off = c.off; c.l.unlock()
        #expect(on == 16 * MIDITime.maxNotesPerPulse)
        #expect(off >= on, "jedes On bekommt sein Off: \(off)/\(on)")
        try String(format: "Burst 16×%d Noten auf einem Puls: Tick %.3f ms (Puls bei 120 BPM 20,8 ms)\n", MIDITime.maxNotesPerPulse, burst)
            .write(toFile: NSTemporaryDirectory() + "fof-pulse-budget.txt", atomically: true, encoding: .utf8)
        #expect(burst < 10, "Tick \(burst) ms")
    }
}
