import Testing
import Foundation
import AVFoundation
import Atomics
@testable import VintageSequencer

// v1.20.119 — Nachprüfung 29c: Take und Belegung als gemeinsamer Vertrag, Spurgrenze vor jedem Snapshot,
// Nachräumen ohne Kanal, sichtbare Noten im Rohbudget (Suite von FreezeTests, seriell).
extension FreezeTests {

    private static let review3Sampler = PluginRef(description: AudioComponentDescription(
        componentType: kAudioUnitType_MusicDevice, componentSubType: kAudioUnitSubType_Sampler, componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0, componentFlagsMask: 0), name: "AUSampler")

    private func flat(_ v: Float, _ n: Int = 4000) -> FreezeTake {
        let a = [Float](repeating: v, count: n)
        return FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, n)])
    }

    private func renderReview3(_ core: FreezeCore, host: UInt64, frames: Int = 256) -> [Float] {
        var l = [Float](repeating: 0, count: frames), r = l
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            core.render(host: host, ticksPerFrame: 1000, sampleRate: 48_000, frames: frames, l: lp.baseAddress!, r: rp.baseAddress!)
        } }
        return l
    }

    // R29c-01: ein Block hält Take A, während B eingesetzt und gestartet wird — der Start klingt
    // aus B (nicht aus A) und geht nicht verloren.
    @Test func heldBlockDoesNotPlayOrLoseTheNewTakesStart() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        core.bind(flat(1))
        var once = true
        core.queue._afterCountersLoaded = {
            guard once else { return }
            once = false
            let e = core.bind(self.flat(7))
            core.pushStart(pattern: 0, value: -1, at: 1_000_000, epoch: e)
        }
        let first = renderReview3(core, host: 1_000_000)
        core.queue._afterCountersLoaded = nil
        #expect(first.allSatisfy { $0 == 0 }, "nichts aus A")
        let second = renderReview3(core, host: 1_256_000)
        #expect(second.allSatisfy { $0 == 7 }, "Start klingt aus B: \(second[0])")
        #expect(core.started.load(ordering: .relaxed) == 1)
    }

    // R29c-03: ein zurückgezogener Take eines Slots ohne Kanal wird nachgeräumt.
    @Test func retiredTakeOfARemovedSlotIsReclaimed() {
        let engine = SequencerEngine()
        let slot = InstrumentRack.maxChannels - 1
        let core = engine.rack.freezeCore(slot)
        let clock = BarClock(); clock.beginSession()
        core.bind(flat(1))
        core.queue._afterCountersLoaded = { core.bind(nil) }       // während der Leser A hält
        _ = renderReview3(core, host: 1_000_000)
        core.queue._afterCountersLoaded = nil
        #expect(core.hasRetired, "noch gehalten beim Zurückziehen")
        #expect(engine.rack.freezeHeldBytes == 0, "ohne Kanal nachgeräumt")
    }

    // R29c-02: wächst ein Pattern auf anderem Weg (Undo, Verschieben) über die Grenze, taut ein Kanal auf.
    @Test func slotLimitThawsBeforeTheSnapshot() async throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        rack._instantiateOverride = { _, done in done(AVAudioUnitSampler()) }
        defer { rack._instantiateOverride = nil }
        let ch = try #require(rack.addChannel(name: "Frz"))
        rack.setMuted(ch, true)
        rack.setInstrument(Self.review3Sampler, for: ch)
        for x in engine.patterns[0].tracks { for i in x.lane.steps.indices { x.lane.steps[i].isActive = false } }
        let a = engine.patterns[0].tracks[0]
        a.instrumentID = ch
        a.lane.stepCount = 4
        a.lane.steps[0].isActive = true; a.lane.steps[0].notes = [60]; a.lane.steps[0].probability = 1
        engine.publishSnapshot()
        guard rack.outputSampleRate != nil else { return }
        engine.freezeChannel(ch)
        let deadline = Date().addingTimeInterval(60)
        while engine.freezeRecords[ch] == nil, engine.freezeJobs[ch] != nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try #require(rack.isFrozen(ch))
        // Am Wachstumsweg vorbei (wie Undo eines Löschens): Pattern A auf 128 Modellspuren.
        let p = engine.patterns[0]
        while p.tracks.count < SequencerEngine.maxTracksPerPattern { p.tracks.append(p.tracks[1].freshCopy()) }
        #expect(engine.runtimeIDs(of: 0).count > SequencerEngine.maxTracksPerPattern)
        engine.publishSnapshot()
        #expect(!rack.isFrozen(ch) && engine.freezeRecords[ch] == nil, "aufgetaut")
        #expect(engine.runtimeIDs(of: 0).count <= SequencerEngine.maxTracksPerPattern)
    }

    // R29c-04: verdeckte Noten zählen nicht als verworfen.
    @Test func hiddenNotesAreNotReportedAsDropped() {
        let l = LaneData(stepCount: 1, kind: .midi)
        l.stepLengthNumerator = 16; l.stepLengthDenominator = 1                 // ein Takt = 3840 Ticks
        l.regions = [MIDIRegion(name: "r", start: 0, length: 7680,
                                notes: (0..<50).map { MIDINote(start: 4000 + $0 * 10, length: 5, pitch: 60, velocity: 100) })]
        let r = l.midiEventsBudgeted()
        #expect(r.events.isEmpty && r.dropped == 0)
    }
}
