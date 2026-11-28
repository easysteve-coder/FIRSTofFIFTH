import Testing
import Foundation
@testable import VintageSequencer

// R28-09 (Stephan-Entscheidung, umgesetzt v1.20.114): Die MIDI-Schleife behält beim Taktartwechsel die
// Zahl der Takte; was dahinter liegt, bleibt erhalten und klingt nicht. Die Lage der Schleife ist immer
// Abschnittszeit modulo Länge — Start, Einstieg und Längenänderung im Lauf folgen derselben Regel.
@MainActor @Suite(.serialized) struct MeterLoopTests {

    private final class Ons: @unchecked Sendable {
        let lock = NSLock(); var n: [UInt8] = []
        func add(_ k: UInt8) { lock.lock(); n.append(k); lock.unlock() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return n.count }
    }

    @Test func positionIsSectionTimeModuloLoop() {
        #expect(TickKernel.loopPosition(pulse: 0, origin: 0, loopPulses: 96) == 0)
        #expect(TickKernel.loopPosition(pulse: 150, origin: 0, loopPulses: 96) == 54)
        #expect(TickKernel.loopPosition(pulse: 150, origin: 100, loopPulses: 96) == 50)
        #expect(TickKernel.loopPosition(pulse: 50, origin: 100, loopPulses: 96) == 0)
        #expect(TickKernel.loopPosition(pulse: 7, origin: 0, loopPulses: 0) == 0)
    }

    @Test func meterChangeKeepsBarsAndKeepsWhatLiesBeyond() throws {
        let engine = SequencerEngine()
        let td = try #require(engine.addTrack(kind: .midi).first { $0.pattern === engine.patterns[0] }?.track)
        #expect(td.lane.stepLengthNumerator == 64)
        td.lane.regions = [MIDIRegion(name: "r", start: 14_000, length: 960,
                                      notes: [MIDINote(start: 0, length: 40, pitch: 60, velocity: 100)])]
        #expect(td.lane.midiEvents().events.count == 1)
        #expect(engine.setTimeSignatureUndoable(TimeSignature(numerator: 3, denominator: 4), actionName: "m"))
        #expect(td.lane.stepLengthNumerator == 48, "vier Takte 3/4")
        #expect(td.lane.midiLoopTicks == 11_520)
        #expect(td.lane.regions.count == 1 && td.lane.regions[0].start == 14_000, "Region bleibt")
        #expect(td.lane.midiEvents().events.isEmpty, "hinter dem Ende: klingt nicht")
        #expect(engine.setTimeSignatureUndoable(.common, actionName: "m"))
        #expect(td.lane.stepLengthNumerator == 64 && td.lane.midiEvents().events.count == 1, "zurück: klingt wieder")
    }

    @Test func lengtheningWhilePlayingFollowsSectionTime() throws {
        let engine = SequencerEngine()
        let td = try #require(engine.addTrack(kind: .midi).first { $0.pattern === engine.patterns[0] }?.track)
        for t in engine.patterns[0].tracks where t !== td { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } }
        td.lane.stepLengthNumerator = 16                                       // ein Takt = 96 Pulse
        td.lane.regions = [MIDIRegion(name: "r", start: 0, length: 3840,
                                      notes: [MIDINote(start: 0, length: 40, pitch: 72, velocity: 100)])]
        let ons = Ons()
        engine.midi._testSendObserver = { b0, b1, b2, _, _ in if b0 & 0xF0 == 0x90, b2 > 0, b1 == 72 { ons.add(b1) } }
        defer { engine.midi._testSendObserver = nil }
        engine.setClockMode(.external)
        engine.publishSnapshot()
        engine.play()
        defer { engine.stop() }
        let gap: UInt64 = 20_000_000
        let t0 = mach_absolute_time() + 5_000_000_000
        for p in 0..<150 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        #expect(ons.count == 2, "Puls 0 und 96")
        td.lane.stepLengthNumerator = 32                                       // zwei Takte = 192 Pulse
        engine.publishSnapshot()
        for p in 150..<200 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        #expect(ons.count == 3, "Abschnittszeit 192 ist Schleifenbeginn: \(ons.count)")
    }

    // R29-09: eine MIDI-Schleife kürzer als ein langer Step (ein Takt 1/8) folgt der Taktart.
    @Test func shortMIDILoopFollowsTheMeter() throws {
        let engine = SequencerEngine()
        #expect(engine.setTimeSignatureUndoable(TimeSignature(numerator: 1, denominator: 8), actionName: "m"))
        let td = try #require(engine.addTrack(kind: .midi).first { $0.pattern === engine.patterns[0] }?.track)
        td.lane.stepLengthNumerator = 2                                         // ein Takt 1/8
        #expect(engine.setTimeSignatureUndoable(.common, actionName: "m"))
        #expect(td.lane.stepLengthNumerator == 16, "ein Takt 4/4: \(td.lane.stepLengthNumerator)")
    }

    // R29-09: führt eine MIDI-Spur und wird sie im Lauf verkürzt, wechselt das Pattern dort, wo ihre
    // Schleife in der Abschnittszeit von vorn beginnt (nicht sofort nach dem alten Zähler).
    @Test func leadingMIDILoopSwitchesOnItsSectionPosition() throws {
        let engine = SequencerEngine()
        engine.replaceSwitchOnBar(false)
        let td = try #require(engine.addTrack(kind: .midi).first { $0.pattern === engine.patterns[0] }?.track)
        engine.patterns[0].tracks = [td] + engine.patterns[0].tracks.filter { $0 !== td }
        for t in engine.patterns[0].tracks where t !== td { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } }
        td.lane.stepLengthNumerator = 32                                       // zwei Takte = 192 Pulse
        td.lane.regions = [MIDIRegion(name: "r", start: 0, length: 7680,
                                      notes: [MIDINote(start: 0, length: 40, pitch: 60, velocity: 100)])]
        let b = engine.patterns[1].tracks[0]
        for t in engine.patterns[1].tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } }
        b.lane.steps[0].isActive = true; b.lane.steps[0].notes = [80]; b.lane.steps[0].probability = 1
        final class Log: @unchecked Sendable { let l = NSLock(); var on: [(UInt8, UInt64)] = [] }
        let log = Log()
        engine.midi._testSendObserver = { b0, b1, b2, _, ts in
            if b0 & 0xF0 == 0x90, b2 > 0 { log.l.lock(); log.on.append((b1, ts)); log.l.unlock() }
        }
        defer { engine.midi._testSendObserver = nil }
        engine.setClockMode(.external)
        engine.publishSnapshot()
        engine.play()
        defer { engine.stop() }
        let gap: UInt64 = 20_000_000
        let t0 = mach_absolute_time() + 5_000_000_000
        for p in 0..<150 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        td.lane.stepLengthNumerator = 16                                       // ein Takt = 96 Pulse
        engine.publishSnapshot()
        engine.switchPattern(1)
        for p in 150..<230 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        log.l.lock(); let first80 = log.on.first { $0.0 == 80 }?.1; let t = log.on.first?.1; log.l.unlock()
        let f = try #require(first80, "Pattern B gestartet"), start = try #require(t)
        let pulses = (Int64(f) - Int64(start) + Int64(gap / 2)) / Int64(gap)
        #expect(pulses == 192, "Wechsel bei Puls \(pulses)")
    }
}
