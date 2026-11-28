import Testing
import Foundation
import AVFoundation
import Atomics
@testable import VintageSequencer

// v1.20.117 — Codex-Prüfung 29, übrige Befunde: R29-06 (Loop-Dateinamen), R29-07 (Notenbuch in Export
// und Freeze), R29-10 (Gesamtbudget je Tick, Anzeige mehrerer Achterpakete), R29-12 (Learn).
@MainActor @Suite(.serialized) struct Review29Tests {

    typealias P = LogicExport.Played

    // R29-07: Neuanschlag über einer klingenden Note — die vorige endet am neuen On, die neue
    // klingt bis zum späteren Ende (wie `NoteOutput.sendNote`).
    @Test func noteBookRetriggersAndKeepsTheLaterEnd() {
        let out = LogicExport.noteBook([P(at: 0, dur: 8, pitch: 60, value: 100), P(at: 4, dur: 1, pitch: 60, value: 90)])
        #expect(out.count == 2)
        #expect(out[0].at == 0 && out[0].dur == 4)
        #expect(out[1].at == 4 && out[1].dur == 4, "zweite endet bei 8, nicht bei 5")
        // Drone über sich selbst: nur verlängert.
        let d = LogicExport.noteBook([P(at: 0, dur: 10, pitch: 48, value: 1, tie: true), P(at: 6, dur: 10, pitch: 48, value: 1, tie: true)])
        #expect(d.count == 1 && d[0].dur == 16)
        // Zwei Ons zugleich: eine Note.
        let z = LogicExport.noteBook([P(at: 2, dur: 3, pitch: 40, value: 1), P(at: 2, dur: 5, pitch: 40, value: 1)])
        #expect(z.count == 1 && z[0].dur == 5)
    }

    // R29-07: Export — ein Drone wird nicht neu angeschlagen, Noten enden am Songende.
    @Test func exportTiesDronesAndEndsAtTheSongEnd() {
        let engine = SequencerEngine()
        for t in engine.patterns[0].tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } }
        let t = engine.patterns[0].tracks[0]
        t.lane.stepCount = 4
        t.lane.steps[0].isActive = true; t.lane.steps[0].notes = [50]; t.lane.steps[0].isDrone = true
        t.lane.steps[0].probability = 1
        let x = engine.renderForLogic()
        let n = x.lanes[0].notes.filter { $0.pitch == 50 }
        #expect(n.count == 1, "Drone einmal angeschlagen: \(n.count)")
        #expect(n.allSatisfy { $0.tick + $0.length <= x.endTick }, "endet spätestens am Songende")
    }

    // R29-06: gleiche oder gleich bereinigte Namen bekommen eigene Dateien.
    @Test func loopFileNamesAreUnique() {
        var used = Set<String>()
        let a = LogicExport.uniqueName(LogicExport.safe("Drums"), ext: "caf", used: &used)
        let b = LogicExport.uniqueName(LogicExport.safe("Drums"), ext: "caf", used: &used)
        let c = LogicExport.uniqueName(LogicExport.safe("a/b"), ext: "caf", used: &used)
        let d = LogicExport.uniqueName(LogicExport.safe("a:b"), ext: "caf", used: &used)
        let e = LogicExport.uniqueName(LogicExport.safe("drums"), ext: "caf", used: &used)
        #expect(Set([a, b, c, d, e]).count == 5)
        #expect(a == "Drums.caf" && b == "Drums 2.caf" && e == "drums 3.caf")
    }

    // R29-10: mehr als acht Töne eines Pulses — Main behält alle (Offs bei Stopp).
    @Test func firedNotesOfOnePulseAccumulate() {
        let vm = TrackViewModel(data: TrackData(name: "T"))
        _ = vm.setFiredNotes([1, 2, 3, 4, 5, 6, 7, 8])
        _ = vm.addFiredNotes([9, 10])
        #expect(vm.lastFiredNotes == Array(1...10))
        _ = vm.setFiredNotes([20])
        #expect(vm.lastFiredNotes == [20], "nächster Puls ersetzt")
    }

    // R29-10: Gesamtbudget je Tick über alle MIDI-Spuren; gemessen mit 20 Spuren × 64 Noten.
    @Test func tickBudgetCapsAllTracksTogether() throws {
        let e = SequencerEngine()
        for t in e.patterns[0].tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } }
        let tracks = 20
        for k in 0..<tracks {
            let td = try #require(e.addTrack(kind: .midi).first { $0.pattern === e.patterns[0] }?.track)
            td.midiChannel = k % 16 + 1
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
        let before = e._tickBudgetDropped
        e.publishSnapshot()
        e._rt1SetupRuntimesForTest()
        let gap = HostTime.nanosToMachTime(UInt64(60.0 / (e.bpm * 24.0) * 1_000_000_000))
        let t0 = mach_absolute_time() + 1_000_000_000
        let a = DispatchTime.now().uptimeNanoseconds
        e.clockTick(at: t0)
        let ms = Double(DispatchTime.now().uptimeNanoseconds - a) / 1e6
        for p in 1..<20 { e.clockTick(at: t0 + UInt64(p) * gap) }
        e.stop()
        c.l.lock(); let on = c.on, off = c.off; c.l.unlock()
        #expect(on == TickKernel.maxMIDINotesPerTick, "\(on)")
        #expect(e._tickBudgetDropped - before == tracks * MIDITime.maxNotesPerPulse - TickKernel.maxMIDINotesPerTick)
        #expect(off >= on)
        try String(format: "Gesamtbudget: %d Spuren × %d Noten, gespielt %d, Tick %.3f ms\n", tracks, MIDITime.maxNotesPerPulse, on, ms)
            .write(toFile: NSTemporaryDirectory() + "fof-tick-budget.txt", atomically: true, encoding: .utf8)
        #expect(ms < 10)
    }

    // R29-12: Ring ohne Allokation, Reihenfolge, voll = verworfen.
    @Test func learnRingKeepsOrderAndDropsWhenFull() {
        let r = LearnRing()
        for i in 0..<3 { r.push(source: i, address: UInt64(100 + i)) }
        var got: [(Int, UInt64)] = []
        r.drain { got.append(($0, $1)) }
        #expect(got.map(\.0) == [0, 1, 2] && got.map(\.1) == [100, 101, 102])
        for i in 0..<(LearnRing.capacity + 10) { r.push(source: 0, address: UInt64(i)) }
        var n = 0
        r.drain { _, _ in n += 1 }
        #expect(n == LearnRing.capacity && r.dropped.load(ordering: .relaxed) == 10)
    }

    // R29-12: andere Plug-in-Instanz am Kanal bricht die Sitzung ab.
    @Test func learnCancelsWhenThePluginChanges() {
        let learn = ParameterLearn()
        let track = UUID(), channel = UUID()
        let unit = AVAudioUnitSampler()
        let src = ParameterCatalog.Source(effectIndex: nil, ordinal: nil, name: "S", component: "c", ready: true)
        var ended: Bool?
        learn.start(track: track, channel: channel,
                    sources: [ParameterLearn.Source(source: src, tree: nil, parameters: [], unit: ObjectIdentifier(unit))],
                    exclude: [], learned: { _, _ in }, ended: { ended = $0 })
        learn.structureDidChange(trackAlive: { _ in true }, channelOf: { _ in channel }, units: { _ in [ObjectIdentifier(unit)] })
        #expect(learn.trackID == track, "gleiche Instanz: läuft weiter")
        let other = AVAudioUnitSampler()
        learn.structureDidChange(trackAlive: { _ in true }, channelOf: { _ in channel }, units: { _ in [ObjectIdentifier(other)] })
        #expect(learn.trackID == nil && ended == false)
    }
}

// v1.20.118 — Nachprüfung 29b: Learn-Ring nach Überlauf, zwei Produzenten.
@MainActor @Suite(.serialized) struct Review29bTests {
    @Test func learnRingRecoversAfterOverflow() {
        let r = LearnRing()
        for i in 0..<(LearnRing.capacity + 1) { r.push(source: 0, address: UInt64(i)) }
        var n = 0
        r.drain { _, _ in n += 1 }
        #expect(n == LearnRing.capacity && r.dropped.load(ordering: .relaxed) == 1)
        r.push(source: 1, address: 4711)
        var got: [(Int, UInt64)] = []
        r.drain { got.append(($0, $1)) }
        #expect(got.count == 1 && got.first?.1 == 4711, "nach dem Überlauf geht es weiter")
    }

    @Test func learnRingWithTwoProducersLosesNothingSilently() async {
        let r = LearnRing()
        let per = 300
        await withTaskGroup(of: Void.self) { g in
            for p in 0..<2 { g.addTask { for i in 0..<per { r.push(source: p, address: UInt64(i)) } } }
            var got = 0
            for _ in 0..<200 { r.drain { _, _ in got += 1 }; await Task.yield() }
            await g.waitForAll()
            r.drain { _, _ in got += 1 }
            #expect(got + r.dropped.load(ordering: .relaxed) == 2 * per)
        }
    }
}
