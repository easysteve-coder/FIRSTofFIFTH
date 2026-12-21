import Testing
import Foundation
import CoreMIDI
import Atomics
import Combine
import AppKit
@testable import VintageSequencer

// v1.20.93 — MIDI-Spuren mit Regionen, Piano Roll und Aufnahme.

private struct Sent: Equatable {
    let status: UInt8, d1: UInt8, d2: UInt8
    let ts: MIDITimeStamp
    var isNoteOn: Bool { status & 0xF0 == 0x90 && d2 > 0 }
}

private final class SendLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Sent] = []
    func add(_ s: Sent) { lock.lock(); items.append(s); lock.unlock() }
    var noteOns: [Sent] { lock.lock(); defer { lock.unlock() }; return items.filter(\.isNoteOn) }
    var items_: [Sent] { lock.lock(); defer { lock.unlock() }; return items }
}

private func midiLane(bars: Int = 1, regions: [MIDIRegion]) -> LaneData {
    let lane = LaneData(stepCount: 1, kind: .midi)
    lane.stepLengthNumerator = 16 * bars
    lane.stepLengthDenominator = 1
    lane.regions = regions
    return lane
}

@Suite struct MIDIRegionModelTests {

    @Test func laneRoundTripsWithRegionsAndNotes() throws {
        let n = MIDINote(start: 120, length: 480, pitch: 64, velocity: 99)
        let r = MIDIRegion(name: "Riff", start: 3840, length: 7680, notes: [n], isMuted: true)
        let lane = midiLane(bars: 4, regions: [r])
        let data = try JSONEncoder().encode(lane)
        let json = String(decoding: data, as: UTF8.self)
        #expect(json.contains("\"kind\":\"midi\""))
        #expect(json.contains("[120,480,64,99]"), "Noten kompakt als [Beginn, Länge, Ton, Anschlag]")
        let back = try JSONDecoder().decode(LaneData.self, from: data)
        #expect(back.kind == .midi)
        #expect(back.stepLengthNumerator == 64)
        #expect(back.regions.count == 1)
        #expect(back.regions[0].name == "Riff" && back.regions[0].isMuted)
        #expect(back.regions[0].notes.map { [$0.start, $0.length, $0.pitch, $0.velocity] } == [[120, 480, 64, 99]])
    }

    @Test func midiLaneWithoutRegionsKeyIsRejected() throws {
        let json = #"{"id":"\#(UUID().uuidString)","kind":"midi","stepCount":1,"direction":"forward","stepLengthNumerator":16,"stepLengthDenominator":1}"#
        #expect(throws: (any Error).self) { try JSONDecoder().decode(LaneData.self, from: Data(json.utf8)) }
    }

    @Test func clampKeepsOneWholeStepAndSortsNotes() {
        let lane = midiLane(regions: [MIDIRegion(name: "x", start: -5, length: 3, notes: [
            MIDINote(start: 500, length: 0, pitch: 200, velocity: 0),
            MIDINote(start: 10, length: 20, pitch: 60, velocity: 90)])])
        lane.stepCount = 5
        lane.direction = .reverse
        lane.stepLengthNumerator = 99_999
        lane.clampToValidRanges()
        #expect(lane.stepCount == 1 && lane.direction == .forward)
        #expect(lane.stepLengthNumerator == MIDITime.maxLoopSixteenths)
        let r = lane.regions[0]
        #expect(r.start == 0 && r.length == MIDITime.ticksPerSixteenth)
        #expect(r.notes.map(\.start) == [10, 500])
        #expect(r.notes[1].pitch == 127 && r.notes[1].velocity == 1 && r.notes[1].length == 1)
    }

    @Test func eventsAreSortedClippedAndSkipMutedRegions() {
        let a = MIDIRegion(name: "a", start: 1920, length: 960, notes: [
            MIDINote(start: 0, length: 2000, pitch: 60, velocity: 100),    // bis Regionsende gekürzt
            MIDINote(start: 1000, length: 10, pitch: 61, velocity: 100)])  // hinter dem Regionsende
        let b = MIDIRegion(name: "b", start: 0, length: 960, notes: [
            MIDINote(start: 60, length: 40, pitch: 62, velocity: 80)])
        let m = MIDIRegion(name: "m", start: 0, length: 960, notes: [
            MIDINote(start: 0, length: 40, pitch: 70, velocity: 80)], isMuted: true)
        let lane = midiLane(regions: [a, b, m])
        let (events, loop) = lane.midiEvents()
        #expect(loop == 96)
        #expect(events.map(\.pitch) == [62, 60])
        #expect(events[0].pulse == 1 && abs(events[0].fraction - 0.5) < 1e-9, "Tick 60 = Puls 1 + halber Puls")
        #expect(events[1].pulse == 48 && abs(events[1].durationPulses - 24) < 1e-9, "auf das Regionsende gekürzt")
    }

    @Test func regionBeyondLoopEndIsCut() {
        let r = MIDIRegion(name: "r", start: 3000, length: 3840, notes: [
            MIDINote(start: 0, length: 3840, pitch: 60, velocity: 100),
            MIDINote(start: 1000, length: 10, pitch: 61, velocity: 100)])
        let (events, _) = midiLane(bars: 1, regions: [r]).midiEvents()
        #expect(events.count == 1)
        #expect(abs(events[0].durationPulses - Double(3840 - 3000) / 40) < 1e-9)
    }

    @Test func binarySearchFindsFirstEventOfPulse() {
        let e = [0, 0, 3, 7, 7, 7, 9].map { MIDIEventSnapshot(pulse: $0, fraction: 0, durationPulses: 1, pitch: 60, velocity: 1) }
        #expect(MIDIEventSnapshot.firstIndex(e, atOrAfter: 0) == 0)
        #expect(MIDIEventSnapshot.firstIndex(e, atOrAfter: 1) == 2)
        #expect(MIDIEventSnapshot.firstIndex(e, atOrAfter: 7) == 3)
        #expect(MIDIEventSnapshot.firstIndex(e, atOrAfter: 10) == 7)
        #expect(MIDIEventSnapshot.firstIndex([], atOrAfter: 0) == 0)
    }

    @Test func freshCopyKeepsRegions() {
        let td = TrackData(name: "M", lane: midiLane(regions: [MIDIRegion(name: "r", start: 0, length: 960)]))
        let c = td.freshCopy()
        #expect(c.lane.kind == .midi && c.lane.regions == td.lane.regions)
        #expect(c.lane.id != td.lane.id)
    }

    @Test func midiLaneIsTimeTrueInTheGrid() {
        let lane = midiLane(bars: 4, regions: [])
        #expect(lane.displayNumerator == 64 && lane.displayDenominator == 1)
    }
}

@Suite struct MIDIRegionEditTests {

    @Test func setRegionsIsOneUndoStep() {
        let td = TrackData(name: "M", lane: midiLane(regions: []))
        let um = UndoManager()
        um.groupsByEvent = false
        let r = MIDIRegion(name: "r", start: 0, length: 960)
        um.beginUndoGrouping()
        ModelWriter().apply(.setRegions(trackID: td.id, old: [], new: [r], actionName: "Edit"), to: td, undoManager: um)
        um.endUndoGrouping()
        #expect(td.lane.regions == [r])
        um.undo()
        #expect(td.lane.regions.isEmpty)
        um.redo()
        #expect(td.lane.regions == [r])
    }

    @Test func newRegionSnapsToTheBarAndStaysInTheLoop() {
        let r = MIDIRegionEdit.newRegion(at: 5000, barTicks: 3840, loopTicks: 3840 * 2, name: "R")
        #expect(r?.start == 3840 && r?.length == 3840)
        #expect(MIDIRegionEdit.newRegion(at: 9000, barTicks: 3840, loopTicks: 7680, name: "R") == nil)
        let short = MIDIRegionEdit.newRegion(at: 100, barTicks: 3840, loopTicks: 1920, name: "R")
        #expect(short?.length == 1920)
    }

    @Test func moveResizeAndCopy() {
        let r = MIDIRegion(name: "r", start: 0, length: 3840, notes: [MIDINote(start: 0, length: 10, pitch: 60, velocity: 1)])
        let moved = MIDIRegionEdit.move([r], id: r.id, to: 99_999, loopTicks: 7680)
        #expect(moved[0].start == 7680 - MIDITime.ticksPerSixteenth)
        let resized = MIDIRegionEdit.resize([r], id: r.id, length: 99_999, loopTicks: 7680)
        #expect(resized[0].length == 7680)
        let c = MIDIRegionEdit.copy(r, to: 3840)
        #expect(c.id != r.id && c.notes[0].id != r.notes[0].id && c.start == 3840 && c.notes[0].pitch == 60)
        #expect(MIDIRegionEdit.snap(1000, to: 960) == 960 && MIDIRegionEdit.snap(1500, to: 960) == 1920)
    }

    @Test func pianoRollEditsStayInRange() {
        let a = MIDINote(start: 100, length: 100, pitch: 126, velocity: 90)
        let b = MIDINote(start: 300, length: 100, pitch: 60, velocity: 90)
        let ids: Set<UUID> = [a.id, b.id]
        let up = PianoRollEdit.transpose([a, b], ids: ids, by: 12)
        #expect(up.map(\.pitch) == [127, 61], "gemeinsam begrenzt: Abstand bleibt")
        let moved = PianoRollEdit.move([a, b], ids: [b.id], dt: -1000, dp: -100)
        #expect(moved.first { $0.id == b.id }?.start == 0 && moved.first { $0.id == b.id }?.pitch == 0)
        let q = PianoRollEdit.quantize([a, b], ids: [], grid: 240)
        #expect(q.map(\.start) == [0, 240])
        let r = PianoRollEdit.resize([a], ids: [a.id], by: -1000, minLength: 30)
        #expect(r[0].length == 30)
        #expect(PianoRollEdit.noteName(60) == "C4" && PianoRollEdit.noteName(61) == "C#4")
    }

    @Test func snapGridsMatchLogicValues() {
        #expect(PianoRollSnap.sixteenth.ticks(barTicks: 3840) == 240)
        #expect(PianoRollSnap.eighthTriplet.ticks(barTicks: 3840) == 320)
        #expect(PianoRollSnap.bar.ticks(barTicks: 2880) == 2880)
        #expect(PianoRollSnap.off.ticks(barTicks: 3840) == 0)
    }
}

@Suite struct MIDIRecordingTests {

    @Test func ringKeepsOrderAndDropsWhenFull() {
        let ring = MIDIRecordRing()
        ring.push(on: true, note: 60, velocity: 100, host: 10)
        ring.push(on: false, note: 60, velocity: 0, host: 20)
        var got: [MIDIRecordRing.Event] = []
        ring.drain { got.append($0) }
        #expect(got == [.init(on: true, note: 60, velocity: 100, host: 10), .init(on: false, note: 60, velocity: 0, host: 20)])
        for i in 0..<(MIDIRecordRing.capacity + 5) { ring.push(on: true, note: 1, velocity: 1, host: UInt64(i)) }
        #expect(ring.dropped.load(ordering: .relaxed) == 5)
        var n = 0
        ring.drain { _ in n += 1 }
        #expect(n == MIDIRecordRing.capacity)
    }

    @Test func positionWrapsInBothDirections() {
        // Ein Puls = 1000 Hostticks → 40 Ticks je 1000.
        #expect(MIDIRecorder.position(host: 10_000, loopStart: 10_000, pulseHostTicks: 1000, loopTicks: 3840) == 0)
        #expect(MIDIRecorder.position(host: 12_000, loopStart: 10_000, pulseHostTicks: 1000, loopTicks: 3840) == 80)
        #expect(MIDIRecorder.position(host: 9_000, loopStart: 10_000, pulseHostTicks: 1000, loopTicks: 3840) == 3800,
                "vor dem Schleifenbeginn = Ende des vorigen Durchlaufs")
        #expect(MIDIRecorder.position(host: 10_000 + 96_000, loopStart: 10_000, pulseHostTicks: 1000, loopTicks: 3840) == 0)
        #expect(MIDIRecorder.length(from: 0, to: 5000, pulseHostTicks: 1000, loopTicks: 3840) == 200)
        #expect(MIDIRecorder.length(from: 5, to: 5, pulseHostTicks: 1000, loopTicks: 3840) == 10)
    }

    @Test func insertPrefersExistingRegionThenGrowsTheTake() throws {
        let existing = MIDIRegion(name: "e", start: 0, length: 3840)
        var regions = [existing]
        var take = try MIDIRecorder.insert(MIDINote(start: 500, length: 10, pitch: 60, velocity: 90), into: &regions,
                                       take: nil, loopTicks: 4 * 3840, barTicks: 3840, name: "Rec")
        #expect(take == nil && regions[0].notes.map(\.start) == [500])
        take = try MIDIRecorder.insert(MIDINote(start: 3840 * 2 + 100, length: 10, pitch: 62, velocity: 90), into: &regions,
                                   take: take, loopTicks: 4 * 3840, barTicks: 3840, name: "Rec")
        #expect(regions.count == 2 && regions[1].start == 7680 && regions[1].length == 3840 && regions[1].id == take)
        // Note davor (Takt 2): die Region des Takes wächst nach vorn, ihre Noten bleiben an ihrer Stelle.
        _ = try MIDIRecorder.insert(MIDINote(start: 3840 + 10, length: 10, pitch: 64, velocity: 90), into: &regions,
                                take: take, loopTicks: 4 * 3840, barTicks: 3840, name: "Rec")
        #expect(regions[1].start == 3840 && regions[1].length == 7680)
        #expect(regions[1].notes.map { regions[1].start + $0.start } == [3850, 7780])
    }

    /// Noten zwischen den Pulsen klingen mit ihrem Bruchteil verschoben; die nächste Note
    /// kommt erst auf ihrem Puls.
    @MainActor @Test func tickPlaysMIDIRegionNotesOnTheirPulses() throws {
        let engine = SequencerEngine()
        let placed = engine.addTrack(kind: .midi)
        let td = try #require(placed.first { $0.pattern === engine.patterns[0] }?.track)
        td.lane.stepLengthNumerator = 16
        td.lane.regions = [MIDIRegion(name: "r", start: 0, length: 3840, notes: [
            MIDINote(start: 0, length: 40, pitch: 72, velocity: 100),
            MIDINote(start: 960 + 20, length: 40, pitch: 74, velocity: 100)])]
        let log = SendLog()
        engine.midi._testSendObserver = { b0, b1, b2, _, ts in log.add(Sent(status: b0, d1: b1, d2: b2, ts: ts)) }
        engine.setClockMode(.external)
        engine.play()
        defer { engine.stop() }
        let gap: UInt64 = 20_000_000
        let t0 = mach_absolute_time() + 5_000_000_000
        for p in 0..<24 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        #expect(log.noteOns.filter { $0.d1 == 72 }.count == 1)
        #expect(log.noteOns.filter { $0.d1 == 74 }.isEmpty, "Puls 24 noch nicht erreicht")
        engine._rt3aDriveOneExternalTick(at: t0 + 24 * gap)
        let on = try #require(log.noteOns.first { $0.d1 == 74 })
        #expect(on.ts > t0 + 24 * gap, "halber Puls später als der Puls")
        // Eine Schleife (96 Pulse) später wieder.
        for p in 25..<97 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        #expect(log.noteOns.filter { $0.d1 == 72 }.count == 2)
    }

    @MainActor @Test func snapshotCarriesSortedEventsAndLoopLength() throws {
        let engine = SequencerEngine()
        let placed = engine.addTrack(kind: .midi)
        let td = try #require(placed.first { $0.pattern === engine.patterns[0] }?.track)
        #expect(td.lane.stepLengthNumerator == 64, "neue MIDI-Spur: vier Takte 4/4")
        td.lane.regions = [MIDIRegion(name: "r", start: 0, length: 960, notes: [MIDINote(start: 40, length: 40, pitch: 60, velocity: 1)])]
        let snap = engine._buildPatternSnapshot(0)
        let t = try #require(snap.tracks.first { $0.lane.kind == .midi })
        guard case let .midi(events, loop) = t.lane.payload else { Issue.record("kein MIDI-Payload"); return }
        #expect(loop == 384 && t.lane.pulsesPerStep == 384 && t.lane.stepCount == 1)
        #expect(events.map(\.pulse) == [1])
    }
}

// v1.20.94 — Codex R28-01/02 und Nachprüfung 28b: Anzeigezeit beidseitig begrenzt, Eingangsvertrag
// für Dateien, Bedienung und KI.
private extension Sent {
    var isNoteOff: Bool { status & 0xF0 == 0x80 || (status & 0xF0 == 0x90 && d2 == 0) }
}
private extension SendLog {
    var all: [Sent] { items_ }
}

enum R28ClockMode: Sendable { case int, ext }

/// Spielt `ticks` Pulse ab `t0` im gewählten Modus und liefert alle gesendeten Nachrichten.
/// INT ohne Clock-Thread über `_rt1SetupRuntimesForTest` + `clockTick(at:)`, EXT über den Kern.
@MainActor private func drive(_ engine: SequencerEngine, _ mode: R28ClockMode, ticks: Int, t0: UInt64) -> [Sent] {
    let log = SendLog()
    engine.midi._testSendObserver = { b0, b1, b2, _, ts in log.add(Sent(status: b0, d1: b1, d2: b2, ts: ts)) }
    let gap = HostTime.nanosToMachTime(UInt64(60.0 / (engine.bpm * 24.0) * 1_000_000_000))
    switch mode {
    case .int:
        engine._rt1SetupRuntimesForTest()
        for p in 0..<ticks { engine.clockTick(at: t0 + UInt64(p) * gap) }
    case .ext:
        engine.setClockMode(.external)
        engine.play()
        for p in 0..<ticks { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        engine.stop()
    }
    engine.midi._testSendObserver = nil
    return log.all
}

private func ms(_ a: UInt64, _ b: UInt64) -> Double {
    a >= b ? Double(HostTime.machToNanos(a - b)) / 1e6 : -Double(HostTime.machToNanos(b - a)) / 1e6
}

@Suite struct R28SafetyTests {

    @Test func displayDelayIsBoundedOnBothSides() {
        #expect(HostTime.displayDelayMs(from: 1_000, to: 500) == 0, "Off vor der Basis → 0, kein Absturz")
        #expect(HostTime.displayDelayMs(from: 7, to: 7) == 0)
        let tenSeconds = HostTime.nanosToMachTime(10_000_000_000)
        #expect(HostTime.displayDelayMs(from: 0, to: tenSeconds) == 10_000)
        #expect(HostTime.displayDelayMs(from: 0, to: UInt64.max) == UInt16.max)
        #expect(HostTime.machToNanos(UInt64.max) > 0)
        #expect(HostTime.nanosToMachTime(UInt64.max) > 0)
        #expect(HostTime.shifted(42, bySeconds: .nan) == 42)
        #expect(HostTime.shifted(42, bySeconds: -.infinity) == 42)
        #expect(HostTime.shifted(42, bySeconds: -1e300) == 0)
        #expect(HostTime.shifted(UInt64.max - 5, bySeconds: 1e300) == UInt64.max)
    }

    /// MIDI-Note von 10 Ticks genau auf dem Puls, Spurversatz −50 ms gegen 0 ms, INT und EXT:
    /// früher brach die Umwandlung der negativen Anzeigezeit ab. Erwartet: On 50 ms früher,
    /// Off mit der musikalischen Länge (10 Ticks bei 120 BPM = 5,2 ms) hinter dem On.
    @MainActor @Test(arguments: [R28ClockMode.int, .ext]) func midiShortNoteWithNegativeOffset(_ mode: R28ClockMode) throws {
        let t0 = mach_absolute_time() + 2_000_000_000    // gleiche Taktbasis für beide Läufe
        func run(offset: Double) throws -> (on: Sent, off: Sent) {
            let engine = SequencerEngine()
            engine.setBPM(120)
            let placed = engine.addTrack(kind: .midi)
            let td = try #require(placed.first { $0.pattern === engine.patterns[0] }?.track)
            td.timingOffset = offset
            td.lane.stepLengthNumerator = 16
            td.lane.regions = [MIDIRegion(name: "r", start: 0, length: 3840, notes: [
                MIDINote(start: 0, length: 10, pitch: 72, velocity: 100)])]
            let sent = drive(engine, mode, ticks: 12, t0: t0)
            let on = try #require(sent.first { $0.isNoteOn && $0.d1 == 72 })
            let off = try #require(sent.first { $0.isNoteOff && $0.d1 == 72 && $0.ts >= on.ts })
            return (on, off)
        }
        let early = try run(offset: -TrackData.maxTimingOffset)
        let plain = try run(offset: 0)
        let shift = ms(plain.on.ts, early.on.ts)
        #expect(abs(shift - 50) < 2, "On 50 ms früher, gemessen \(shift) ms")
        #expect(abs(ms(early.off.ts, early.on.ts) - 5.21) < 0.5, "Länge 10 Ticks")
        #expect(abs(ms(plain.off.ts, plain.on.ts) - 5.21) < 0.5)
    }

    /// Step mit kleinstem Gate und −50 ms, INT und EXT: Off 10 ms (Mindestlänge) hinter dem On.
    @MainActor @Test(arguments: [R28ClockMode.int, .ext]) func stepShortGateWithNegativeOffset(_ mode: R28ClockMode) throws {
        let engine = SequencerEngine()
        engine.setBPM(120)
        let td = try #require(engine.patterns[0].tracks.first { $0.lane.kind == .step })
        td.timingOffset = -TrackData.maxTimingOffset
        td.lane.steps[0].isActive = true
        td.lane.steps[0].gate = 0.001
        let sent = drive(engine, mode, ticks: 6, t0: mach_absolute_time() + 2_000_000_000)
        let on = try #require(sent.first { $0.isNoteOn })
        let off = try #require(sent.first { $0.isNoteOff && $0.d1 == on.d1 && $0.ts >= on.ts })
        #expect(abs(ms(off.ts, on.ts) - 10) < 0.5)
    }

    /// Projekt mit Tempo 0 bzw. winzigem Tempo und Swing weit außerhalb: lädt in den Grenzen der
    /// Bedienung und spielt (INT) mit Swing auf dem ungeraden Step, ohne Abbruch (R28b-01).
    @MainActor @Test(arguments: [0.0, -5.0, 1e-300]) func fileTempoAndSwingAreBounded(_ bpm: Double) throws {
        let engine = SequencerEngine()
        let td = try #require(engine.patterns[0].tracks.first { $0.lane.kind == .step })
        td.lane.steps[0].isActive = true
        td.lane.steps[1].isActive = true
        let data = try #require(engine.saveData())
        var root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        root["bpm"] = bpm
        root["swing"] = 1e9
        #expect(engine.loadData(try JSONSerialization.data(withJSONObject: root)))
        #expect(engine.bpm == 20 && engine.swing == 75, "Swing in der gespeicherten Einheit 50…75")
        let sent = drive(engine, .int, ticks: 13, t0: mach_absolute_time() + 2_000_000_000)
        let ons = sent.filter(\.isNoteOn)
        #expect(ons.count == 2, "beide Steps gespielt, auch der geswingte")
        // Größter regulärer Swing: ungerader Step 0,25 · 0,66 = 16,5 % später (Step 750 ms bei 20 BPM).
        if ons.count == 2 { #expect(abs(ms(ons[1].ts, ons[0].ts) - 750 * 1.165) < 1) }
    }

    /// Swing unter dem Bereich: gerade (50), der ungerade Step kommt nicht früher (R28c-01).
    @MainActor @Test func fileSwingBelowRangeIsStraight() throws {
        let engine = SequencerEngine()
        let td = try #require(engine.patterns[0].tracks.first { $0.lane.kind == .step })
        td.lane.steps[0].isActive = true
        td.lane.steps[1].isActive = true
        let data = try #require(engine.saveData())
        var root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        root["bpm"] = 120.0
        root["swing"] = -1e9
        #expect(engine.loadData(try JSONSerialization.data(withJSONObject: root)))
        #expect(engine.swing == 50)
        let ons = drive(engine, .int, ticks: 8, t0: mach_absolute_time() + 2_000_000_000).filter(\.isNoteOn)
        #expect(ons.count == 2)
        if ons.count == 2 { #expect(abs(ms(ons[1].ts, ons[0].ts) - 125) < 1, "Sechzehntel bei 120 BPM") }
    }

    /// Exakte, erst am Ergebnis sättigende Skalierung (R28c-06).
    @Test func hostTimeScalingIsExactUntilTheResultSaturates() {
        #expect(HostTime.scaled(1000, by: 3, over: 125) == 24)
        #expect(HostTime.scaled(10, by: 125, over: 3) == 416)
        // Zwischenprodukt läuft über, Ergebnis nicht: exakt (R28d-04).
        #expect(HostTime.scaled(UInt64.max / 3 + 10, by: 3, over: 125) == 147_573_952_589_676_413)
        // Größtes x mit darstellbarem Ergebnis bei Divisor 3, und eins darüber.
        let edge: UInt64 = 442_721_857_769_029_238
        #expect(HostTime.scaled(edge, by: 125, over: 3) == UInt64(18_446_744_073_709_551_583))
        #expect(HostTime.scaled(edge + 1, by: 125, over: 3) == UInt64.max)
        #expect(HostTime.scaled(UInt64.max, by: 125, over: 3) == UInt64.max)
        #expect(HostTime.scaled(UInt64.max, by: 1, over: 1) == UInt64.max)
    }

    /// Gültige Brüche bleiben exakt: „7/97“ einer ganzen Note = 112/97 Sechzehntel übersteht
    /// Kodieren und Laden mit demselben Pulsabstand (R28b-02).
    @Test func validFractionRoundTripsExactly() throws {
        let r = try #require(TrackData.parseFraction("7/97"))
        #expect(r.num == 112 && r.den == 97)
        let lane = LaneData(stepCount: 4, kind: .step)
        lane.stepLengthNumerator = r.num
        lane.stepLengthDenominator = r.den
        let back = try JSONDecoder().decode(LaneData.self, from: try JSONEncoder().encode(lane))
        #expect(back.stepLengthNumerator == 112 && back.stepLengthDenominator == 97)
        #expect(back.stepSixteenths == lane.stepSixteenths)
        // Ältere Brüche mit fünfstelligen Teilen (bis v1.20.93 tippbar) bleiben exakt (R28c-05).
        #expect(TrackData.parseFraction("10001/10007") == nil, "heute nicht mehr tippbar")
        let r5 = (num: 16 * 10001, den: 10007)
        let lane5 = LaneData(stepCount: 4, kind: .step)
        lane5.stepLengthNumerator = r5.num
        lane5.stepLengthDenominator = r5.den
        let back5 = try JSONDecoder().decode(LaneData.self, from: try JSONEncoder().encode(lane5))
        #expect(back5.stepLengthNumerator == r5.num && back5.stepLengthDenominator == r5.den)
        // Unter einem Puls: in keinem Eingang gültig, beim Laden auf genau einen Puls (R28d-01).
        #expect(!TrackData.isValidLength(num: 1, den: 9999))
        #expect(TrackData.normalizedLength(num: 1, den: 9999) == (1, 6))
        #expect(TrackData.normalizedLength(num: 1, den: 8) == (1, 6))
        #expect(TrackData.normalizedLength(num: 1, den: 7) == (1, 6))
        #expect(TrackData.normalizedLength(num: 1, den: 6) == (1, 6), "genau ein Puls bleibt")
        #expect(TrackData.normalizedLength(num: 2, den: 12) == (2, 12), "gültig ungekürzt bleibt")
        for den in [8, 7, 6] {
            let l = LaneData(stepCount: 4, kind: .step)
            l.stepLengthNumerator = 1; l.stepLengthDenominator = den
            let b = try JSONDecoder().decode(LaneData.self, from: try JSONEncoder().encode(l))
            #expect(b.stepLengthNumerator == 1 && b.stepLengthDenominator == 6, "1/\(den) → 1/6")
        }
        // Ungekürzte gültige Werte bleiben ungekürzt.
        #expect(TrackData.normalizedLength(num: 32, den: 2) == (32, 2))
        // Außerhalb: gekürzt, dann gerundet.
        #expect(TrackData.normalizedLength(num: Int.max, den: Int.max) == (1, 1))
        let big = TrackData.normalizedLength(num: 3, den: Int.max)
        #expect(TrackData.isValidLength(num: big.num, den: big.den))
    }

    /// Das freie Notenwertfeld läuft nicht über und weist Unsinn ab (R28b-04).
    @Test func fractionParserRejectsOverflowingInput() {
        #expect(TrackData.parseFraction("9223372036854775807") == nil)
        #expect(TrackData.parseFraction("9223372036854775807/3") == nil)
        #expect(TrackData.parseFraction("99999/1") == nil)
        #expect(TrackData.parseFraction("1/") == nil)
        #expect(TrackData.parseFraction("-1/4") == nil)
        #expect(TrackData.parseFraction("1/9999") == nil, "kürzer als ein Puls")
        #expect(TrackData.parseFraction("8").map { $0.num * 1 == 128 && $0.den == 1 } == true)
        #expect(TrackData.parseFraction("9999/1") == nil, "länger als 8 Takte 16/16")
    }

    /// Mengengrenzen: genau an der Grenze lädt verlustfrei, darüber wird die Datei abgelehnt und das
    /// offene Projekt bleibt (R28b-03). Ebenso Schreibweg und Aufnahme.
    @MainActor @Test func regionAndNoteLimitsRejectInsteadOfTruncating() throws {
        func lane(regions: Int, notes: Int) -> [String: Any] {
            let l = midiLane(bars: 64, regions: (0..<regions).map { i in
                MIDIRegion(name: "r", start: (i % 1024) * 240, length: 240,
                           notes: i == 0 ? (0..<notes).map { _ in MIDINote(start: 0, length: 1, pitch: 60, velocity: 90) } : [])
            })
            return try! JSONSerialization.jsonObject(with: JSONEncoder().encode(l)) as! [String: Any]
        }
        func decodes(_ obj: [String: Any]) -> LaneData? {
            try? JSONDecoder().decode(LaneData.self, from: JSONSerialization.data(withJSONObject: obj))
        }
        #expect(decodes(lane(regions: MIDITime.maxRegionsPerLane, notes: 1))?.regions.count == MIDITime.maxRegionsPerLane)
        #expect(decodes(lane(regions: MIDITime.maxRegionsPerLane + 1, notes: 1)) == nil)
        #expect(decodes(lane(regions: 1, notes: MIDITime.maxNotesPerRegion))?.regions[0].notes.count == MIDITime.maxNotesPerRegion)
        #expect(decodes(lane(regions: 1, notes: MIDITime.maxNotesPerRegion + 1)) == nil)

        // Ganze Datei: abgelehnt, offenes Projekt unverändert.
        let engine = SequencerEngine()
        let placed = engine.addTrack(kind: .midi)
        let td = try #require(placed.first { $0.pattern === engine.patterns[0] }?.track)
        td.lane.regions = [MIDIRegion(name: "keep", start: 0, length: 960)]
        let data = try #require(engine.saveData())
        var root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        func overfill(_ any: Any) -> Any {
            if var d = any as? [String: Any] {
                if d["kind"] as? String == "midi" { d["regions"] = lane(regions: MIDITime.maxRegionsPerLane + 1, notes: 0)["regions"]; return d }
                for (k, v) in d { d[k] = overfill(v) }
                return d
            }
            if let a = any as? [Any] { return a.map(overfill) }
            return any
        }
        root = try #require(overfill(root) as? [String: Any])
        #expect(!engine.loadData(try JSONSerialization.data(withJSONObject: root)))
        #expect(engine.patterns[0].tracks.contains { $0 === td } && td.lane.regions.map(\.name) == ["keep"])

        // Schreibweg: Überfüllung wird nicht geschrieben.
        let tooMany = (0...MIDITime.maxRegionsPerLane).map { MIDIRegion(name: "x", start: ($0 % 1024) * 240, length: 240) }
        ModelWriter().apply(.setRegions(trackID: td.id, old: td.lane.regions, new: tooMany, actionName: "x"), to: td, undoManager: nil)
        #expect(td.lane.regions.map(\.name) == ["keep"])

        // Aufnahme: volle Region wirft, Liste bleibt.
        var full = [MIDIRegion(name: "f", start: 0, length: 3840,
                               notes: (0..<MIDITime.maxNotesPerRegion).map { _ in MIDINote(start: 0, length: 1, pitch: 60, velocity: 90) })]
        let before = full
        #expect(throws: MIDIRecordFull.self) {
            _ = try MIDIRecorder.insert(MIDINote(start: 10, length: 10, pitch: 61, velocity: 90), into: &full,
                                        take: nil, loopTicks: 3840, barTicks: 3840, name: "n")
        }
        #expect(full == before)
    }

    /// Grenzwerte in Lage und Länge: geklemmt, Snapshot baut ohne Überlauf.
    @MainActor @Test func oversizedCoordinatesLoadClamped() throws {
        let engine = SequencerEngine()
        _ = engine.addTrack(kind: .midi)
        let data = try #require(engine.saveData())
        var root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        func poison(_ any: Any) -> Any {
            if var d = any as? [String: Any] {
                if d["kind"] as? String == "midi" {
                    d["stepLengthNumerator"] = Int.max
                    d["stepLengthDenominator"] = 1
                    d["stepCount"] = Int.max
                    d["regions"] = (0..<3).map { i in
                        ["id": UUID().uuidString, "name": "x", "start": Int.max - i, "length": Int.max,
                         "notes": [[Int.max, Int.max, 60, 100], [Int.max / 2, Int.max / 2, 999, -5]]] as [String: Any]
                    }
                    return d
                }
                if d["kind"] as? String == "step" {
                    d["stepLengthNumerator"] = Int.max
                    d["stepLengthDenominator"] = Int.max
                    d["stepCount"] = Int.max
                    return d
                }
                for (k, v) in d { d[k] = poison(v) }
                return d
            }
            if let a = any as? [Any] { return a.map(poison) }
            return any
        }
        root = try #require(poison(root) as? [String: Any])
        #expect(engine.loadData(try JSONSerialization.data(withJSONObject: root)))
        let midi = try #require(engine.patterns[0].tracks.first { $0.lane.kind == .midi }?.lane)
        #expect(midi.stepLengthNumerator == MIDITime.maxLoopSixteenths && midi.stepCount == 1)
        #expect(midi.regions.count == 3)
        #expect(midi.regions.allSatisfy { $0.start <= MIDITime.maxLoopTicks && $0.length <= MIDITime.maxLoopTicks })
        #expect(midi.regions.allSatisfy { $0.notes.allSatisfy { $0.start <= MIDITime.maxLoopTicks && $0.length <= MIDITime.maxLoopTicks && (0...127).contains($0.pitch) } })
        let step = try #require(engine.patterns[0].tracks.first { $0.lane.kind == .step }?.lane)
        #expect(step.stepCount == 64 && TrackData.isValidLength(num: step.stepLengthNumerator, den: step.stepLengthDenominator))
        _ = engine._buildPatternSnapshot(0)
    }

    /// Spurzähler aus der Datei: riesiger Wert oder Name mit Int.max laufen nicht über (R28b-06).
    @MainActor @Test func trackOrdinalFromFileIsBounded() throws {
        for variant in 0..<2 {
            let engine = SequencerEngine()
            let data = try #require(engine.saveData())
            var root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            var pats = try #require(root["patterns"] as? [[String: Any]])
            var tracks = try #require(pats[0]["tracks"] as? [[String: Any]])
            if variant == 0 {
                pats[0]["nextTrackOrdinal"] = Int.max
            } else {
                pats[0].removeValue(forKey: "nextTrackOrdinal")
                tracks[0]["name"] = "Track \(Int.max)"
            }
            pats[0]["tracks"] = tracks
            root["patterns"] = pats
            #expect(engine.loadData(try JSONSerialization.data(withJSONObject: root)))
            #expect(engine.patterns[0].nextTrackOrdinal <= Pattern.maxTrackOrdinal)
            _ = engine.addTrack(kind: .step)
            #expect(engine.patterns[0].nextTrackOrdinal <= Pattern.maxTrackOrdinal)
        }
    }

    /// Ausgeschöpfter Zähler: zwei neue Spuren bekommen verschiedene Namen (R28c-07), auch
    /// Audio-Loop-Spuren samt Mixer-Kanal aus derselben Vergabe (R28d-03).
    @MainActor @Test func exhaustedTrackOrdinalStillGivesDistinctNames() throws {
        let engine = SequencerEngine()
        engine.patterns[0].nextTrackOrdinal = Pattern.maxTrackOrdinal
        _ = engine.addTrack(kind: .step)
        _ = engine.addTrack(kind: .step)
        let a = engine.addAudioLoopTrack(), b = engine.addAudioLoopTrack()
        let names = engine.patterns[0].tracks.map(\.name)
        #expect(Set(names).count == names.count, "keine doppelten Namen: \(names)")
        let loops = [a, b].compactMap { $0.first { $0.pattern === engine.patterns[0] }?.track }
        #expect(loops.count == 2)
        for t in loops {
            let ch = try #require(engine.rack.channels.first { $0.id == t.instrumentID })
            #expect(ch.name == t.name, "Kanal \(ch.name) gleich Spur \(t.name)")
        }
    }

    /// Nach Patternwechsel bleiben automatische Loop-Namen rackweit eindeutig (R28e-01): beide
    /// Zähler ausgeschöpft, Zeilen in A und B verschieden belegt, je ein Loop aus A und aus B.
    @MainActor @Test func audioLoopNamesStayUniqueAcrossPatterns() throws {
        let engine = SequencerEngine()
        for p in engine.patterns { p.nextTrackOrdinal = Pattern.maxTrackOrdinal }
        engine.patterns[1].tracks.first?.name = "Percussion"
        let a = engine.addAudioLoopTrack()
        engine.switchPattern(1)
        #expect(engine.currentPattern === engine.patterns[1])
        let b = engine.addAudioLoopTrack()
        let loopChannels = engine.rack.channels.filter { if case .audioLoop = $0.source { return true }; return false }
        #expect(loopChannels.count == 2)
        #expect(Set(loopChannels.map(\.name)).count == 2, "Kanalnamen: \(loopChannels.map(\.name))")
        for set in [a, b] {
            let ch = try #require(engine.rack.channels.first { $0.id == set.first?.track.instrumentID })
            #expect(set.allSatisfy { $0.track.name == ch.name }, "Zeile trägt in jedem Pattern den Kanalnamen")
        }
    }

    /// Fehlgeschlagenes Kopieren leert die Ablage, fehlgeschlagenes Einfügen nennt den eigenen
    /// Vorgang samt Ursache und lässt das Ziel unverändert (R28e-02).
    @MainActor @Test func failedCopyAndPasteReportAndChangeNothing() throws {
        let engine = SequencerEngine()
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        let overfull = (0...MIDITime.maxRegionsPerLane).map { _ in MIDIRegion(name: "r", start: 0, length: 240) }

        // Einfügen: Ablage gültig kopiert, danach überfüllt → Hinweis „Einfügen“, Ziel bleibt.
        engine.copyCurrentPattern()
        let held = try #require(engine.clipboard)
        let midi = LaneData(stepCount: 1, kind: .midi)
        midi.stepLengthNumerator = 64 * 16; midi.stepLengthDenominator = 1
        midi.regions = overfull
        held.tracks.append(TrackData(name: "voll", midiChannel: 1, row: UUID(), colorIndex: 0, lane: midi))
        let before = engine.currentPattern.tracks.map(\.id)
        engine.pasteToCurrentPattern()
        let pasteHint = engine.transportState.transportHint ?? ""
        #expect(pasteHint.hasPrefix(s.patternPasteFailed("")), "Einfügehinweis: \(pasteHint)")
        #expect(pasteHint.contains("\(MIDITime.maxRegionsPerLane)"), "Ursache genannt: \(pasteHint)")
        #expect(engine.currentPattern.tracks.map(\.id) == before, "Ziel unverändert")

        // Kopieren: aktives Pattern überfüllt → Ablage leer, Hinweis „Kopieren“, Einfügen wirkungslos.
        engine.copyCurrentPattern()
        #expect(engine.clipboard != nil)
        let td = try #require(engine.addTrack(kind: .midi).first { $0.pattern === engine.currentPattern }?.track)
        td.lane.regions = overfull
        engine.copyCurrentPattern()
        #expect(engine.clipboard == nil, "alte Ablage nicht behalten")
        let copyHint = engine.transportState.transportHint ?? ""
        #expect(copyHint.hasPrefix(s.patternCopyFailed("")), "Kopierhinweis: \(copyHint)")
        let after = engine.currentPattern.tracks.map(\.id)
        engine.pasteToCurrentPattern()
        #expect(engine.currentPattern.tracks.map(\.id) == after, "nichts eingefügt")
    }

    /// „Schleife füllen“ auf voller Spur: kein Schreibweg, keine Änderungsmeldung (R28d-02); mit
    /// einem freien Platz genau eine Ergänzung.
    @MainActor @Test func fillLoopOnFullLaneIsNoOp() throws {
        for existing in [MIDITime.maxRegionsPerLane, MIDITime.maxRegionsPerLane - 1] {
            let engine = SequencerEngine()
            let placed = engine.addTrack(kind: .midi)
            let td = try #require(placed.first { $0.pattern === engine.patterns[0] }?.track)
            td.lane.stepLengthNumerator = 16
            td.lane.regions = (0..<existing).map { _ in MIDIRegion(name: "r", start: 0, length: 240) }
            let c = MIDILaneController()
            c.track = td; c.engine = engine
            var changes = 0
            let sub = td.lane.changed.sink { changes += 1 }
            defer { sub.cancel() }
            let p = CGPoint(x: MIDIGeometry.x(tick: 100, slot: c.slot) - (engine.scrollState.hScrollOffset), y: 10)
            let menu = try #require(c.menu(p))
            let item = try #require(menu.items.first { $0.title == c.s.midiLoopRegion })
            _ = (item.target as AnyObject).perform(item.action)
            if existing == MIDITime.maxRegionsPerLane {
                #expect(changes == 0 && td.lane.regions.count == existing, "volle Spur: nichts geschrieben")
            } else {
                #expect(changes > 0 && td.lane.regions.count == MIDITime.maxRegionsPerLane, "eine Region ergänzt")
            }
        }
    }

    /// Ganze Datei mit MIDI-Spur und fünfstelligem Bruch: Projekt- und Clipboard-Roundtrip exakt;
    /// eine überfüllte Datei nennt beim Ablehnen den Grund (R28c-04/05).
    @MainActor @Test func projectAndClipboardKeepOldFractionAndRejectionNamesTheLimit() throws {
        let engine = SequencerEngine()
        let td = try #require(engine.patterns[0].tracks.first { $0.lane.kind == .step })
        td.lane.stepLengthNumerator = 16 * 10001
        td.lane.stepLengthDenominator = 10007
        let data = try #require(engine.saveData())
        #expect(engine.loadData(data))
        let loaded = try #require(engine.patterns[0].tracks.first { $0.lane.kind == .step })
        #expect(loaded.lane.stepLengthNumerator == 16 * 10001 && loaded.lane.stepLengthDenominator == 10007)
        engine.copyCurrentPattern()
        engine.pasteToCurrentPattern()
        #expect(Str("de").patternPasteFailed("x").contains("eingefügt"))
        let pasted = try #require(engine.patterns[0].tracks.first { $0.lane.kind == .step })
        #expect(pasted.lane.stepLengthNumerator == 16 * 10001 && pasted.lane.stepLengthDenominator == 10007)

        let lane = midiLane(bars: 64, regions: (0...MIDITime.maxRegionsPerLane).map { MIDIRegion(name: "r", start: ($0 % 1024) * 240, length: 240) })
        do {
            _ = try JSONDecoder().decode(LaneData.self, from: try JSONEncoder().encode(lane))
            Issue.record("überfüllte Lane dekodiert")
        } catch {
            #expect(PresetManager.describe(error).contains("\(MIDITime.maxRegionsPerLane)"), "Grund mit Grenze: \(PresetManager.describe(error))")
        }
    }
}

// v1.20.102 — Codex R28-03/04, R28b-05, R28f, R28g: Zuordnung allein über die Pulseinträge des
// Ticks (Sitzung, Aktivierung, Lage, Klangzeit, Pulsdauer); Grenzen von der Engine; Nachfrist;
// Schreibreihenfolge je Lane; Undo wartet auf Gesten.
@MainActor @Suite(.serialized) struct MIDITakeContractTests {

    /// EXT-Lauf mit einer MIDI-Spur (2 Takte 4/4), echter Transport, Projekt-Undo.
    final class Rig {
        let engine: SequencerEngine
        let td: TrackData
        let rec: MIDIRecorder
        let um: DocumentUndoManager
        let gap: UInt64
        var t0: UInt64
        var pulse = 0
        /// Schleifenbeginn der Sitzung: Lage 0 auf dem ersten Puls (ohne Spurversatz, EXT ohne Vorlauf).
        var anchor: UInt64 { t0 }
        /// Uhr des Recorders in Lage-Ticks; nil = aktueller Puls.
        var clock: Int?
        init(bars: Int = 2, start go: Bool = true) throws {
            let e = SequencerEngine()
            let placed = e.addTrack(kind: .midi)
            let t = try #require(placed.first { $0.pattern === e.patterns[0] }?.track)
            engine = e
            td = t
            for p in placed { p.track.lane.stepLengthNumerator = 16 * bars }
            engine.setBPM(120)
            um = e.documentUndo
            um.groupsByEvent = false
            engine.undoManager = um
            rec = e.midiRecorder
            gap = HostTime.nanosToMachTime(UInt64(60.0 / (120.0 * 24.0) * 1_000_000_000))
            t0 = mach_absolute_time() + 1_000_000_000
            rec._now = { [weak self] in self.map { $0.host($0.clock ?? $0.pulse * 40) } ?? mach_absolute_time() }
            engine.setClockMode(.external)
            if go { start() }
        }
        /// Schritte, die einen Take abschließen, brauchen eine offene Gruppe (sonst wirft der
        /// UndoManager eine ObjC-Ausnahme, die AppKit verschluckt).
        func grouped(_ body: () -> Void) { um.beginUndoGrouping(); body(); um.endUndoGrouping() }
        /// Stopp mit Befehlszeit an der Lage `at`; danach läuft die Uhr über die Nachfrist.
        func stop(at ticks: Int? = nil, settle: Bool = true) {
            let t = ticks ?? pulse * 40
            engine._stopClock = host(t)
            grouped { engine.stop() }
            engine._stopClock = nil
            if settle { pass(to: t + 200) }
        }
        /// Ein Undo-Schritt; leere Gruppen des Tests (Stopp ohne Eintrag) zählen nicht.
        func undoStep() {
            while um.canUndo, um.undoActionName.isEmpty { um.undo() }
            um.undo()
        }
        /// Uhr bis `ticks` vorstellen und abholen.
        func pass(to ticks: Int) { clock = ticks; grouped { rec.poll() } }
        func start() {
            engine.play()
            beginSession()
        }
        func beginSession() {
            pulse = 0; clock = nil
            if rec.armedTrackID != td.id { rec.toggle(td.id, actionName: "Rec", regionName: "Take") }
            tick(2)
        }
        /// Neue Sitzung nach der bisherigen Testzeit (die Uhr läuft nie zurück).
        func restart() {
            t0 = host((clock ?? pulse * 40) + 4000)
            start()
        }
        func tick(_ n: Int) {
            for _ in 0..<n { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(pulse) * gap); pulse += 1 }
        }
        /// So weit spielen, dass die bestätigte Zeit (Uhr − Nachfrist, ≈ 58 Ticks) über `ticks` liegt.
        func advance(to ticks: Int) { while pulse * 40 <= ticks + 80 { tick(1) } }
        /// Hostzeit einer Lage in Ticks (960 je Viertel) relativ zum Schleifenbeginn der Sitzung.
        func host(_ ticks: Int) -> UInt64 { anchor &+ UInt64(Double(ticks) / 40.0 * Double(gap)) }
        func key(_ on: Bool, _ note: UInt8, at ticks: Int) {
            engine.liveKeys.recordRing.push(on: on, note: note, velocity: 100, host: host(ticks))
        }
        func notes(_ t: TrackData? = nil) -> [(Int, Int, Int)] {    // (Lage absolut, Länge, Ton)
            (t ?? td).lane.regions.flatMap { r in r.notes.map { (r.start + $0.start, $0.length, $0.pitch) } }.sorted { $0.0 < $1.0 }
        }
        var hint: String? { engine.transportState.transportHint }
        var s: Str { Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en") }
    }

    @Test func notesLandAndTakeIsOneUndoStep() throws {
        let r = try Rig()
        r.key(true, 60, at: 960); r.key(false, 60, at: 1440)
        r.advance(to: 1440)
        r.rec.poll()
        #expect(r.engine._midiAnchorHost == r.t0, "Pulseinträge der aufnehmenden Spur liegen vor")
        #expect(r.notes().count == 1)
        if let n = r.notes().first { #expect(abs(n.0 - 960) <= 2 && abs(n.1 - 480) <= 2 && n.2 == 60) }
        #expect(r.td.lane.regionsRecording, "der Take besitzt die Lane")
        r.stop(at: 2000)
        #expect(r.rec.openTakes == 0 && !r.td.lane.regionsRecording)
        #expect(r.um.canUndo)
        r.um.undo()
        #expect(r.notes().isEmpty, "ein Undo-Schritt nimmt den Take zurück")
    }

    /// Echter Stopp ohne vorheriges Abholen: alles bis zur Befehlszeit zählt, eine gehaltene Taste
    /// endet dort, späteres gehört nicht dazu (R28f-01).
    @Test func stopKeepsUnpolledInputUpToTheCommandTime() throws {
        let r = try Rig()
        r.key(true, 60, at: 100); r.key(false, 60, at: 300)
        r.key(true, 62, at: 500)
        r.key(true, 64, at: 2200); r.key(false, 64, at: 2300)
        r.key(false, 62, at: 2500)
        r.advance(to: 2600)
        r.stop(at: 2000)
        let n = r.notes()
        #expect(n.map(\.2) == [60, 62], "nur bis zur Stoppzeit: \(n)")
        if n.count == 2 {
            #expect(abs(n[0].0 - 100) <= 2 && abs(n[0].1 - 200) <= 2)
            #expect(abs(n[1].0 - 500) <= 2 && abs(n[1].1 - 1500) <= 2, "gehaltene Taste endet an der Grenze")
        }
    }

    /// Ein Off mit Zeit vor der Grenze, aber erst danach veröffentlicht: innerhalb der Nachfrist
    /// zählt es; ein Eingang nach dem Abschluss wird als Verlust gemeldet (R28g-04).
    @Test func latePublishedInputWithinGraceStillCounts() throws {
        let r = try Rig()
        r.key(true, 60, at: 500)
        r.advance(to: 1400)                                           // Uhr 1520, bestätigt bis ≈ 1462
        r.rec.poll()
        r.stop(at: 1500, settle: false)
        r.clock = 1530
        r.key(false, 60, at: 1480)                                    // 26 ms nach seiner Zeit veröffentlicht
        r.grouped { r.rec.poll() }
        r.pass(to: 1800)                                              // Nachfrist vorbei
        #expect(r.notes().map { [$0.0, $0.1, $0.2] }.first.map { abs($0[0] - 500) <= 2 && abs($0[1] - 980) <= 2 } == true,
                "echte Länge statt Ende an der Grenze: \(r.notes())")
        r.engine.transportState.transportHint = nil
        r.key(true, 61, at: 1000); r.key(false, 61, at: 1100)        // nach dem Abschluss
        r.grouped { r.rec.poll() }
        #expect(r.hint == r.s.midiRecordIncomplete)
        #expect(r.notes().count == 1)
    }

    /// Stopp, während ein Tick noch läuft: der Abschluss wartet auf `completeStop` — auch der
    /// Timer nach der Nachfrist schließt vorher nichts ab; die Grenze bleibt die Befehlszeit (R28g-03).
    @Test func deferredStopKeepsTheTakeOpenUntilCompletion() async throws {
        let r = try Rig()
        r.key(true, 60, at: 500); r.key(false, 60, at: 700)
        r.key(true, 62, at: 900)                                     // gehalten über die Grenze
        r.advance(to: 1100)
        r.rec.poll()
        let inside = ManagedAtomic<Bool>(false), resume = DispatchSemaphore(value: 0)
        r.engine._rt3aPausePoint = { inside.store(true, ordering: .releasing); resume.wait() }
        let ts = r.t0 + UInt64(r.pulse) * r.gap
        let engine = r.engine
        DispatchQueue.global().async { engine._rt3aDriveOneExternalTick(at: ts) }
        while !inside.load(ordering: .acquiring) { try await Task.sleep(nanoseconds: 1_000_000) }
        r.engine._rt3aPausePoint = nil
        r.stop(at: 1000, settle: false)
        #expect(r.engine._rt3bCleanupPending, "Abschluss aufgeschoben")
        r.pass(to: 1600)                                              // Nachfrist längst vorbei
        #expect(r.rec.takes.allSatisfy { !$0.sealed }, "vor completeStop nichts abgeschlossen")
        r.um.groupsByEvent = true            // wie in der App: der aufgeschobene Abschluss läuft später auf Main
        defer { r.um.groupsByEvent = false }
        resume.signal()
        var waited = 0
        while r.engine._rt3bCleanupPending, waited < 2_000 { try await Task.sleep(nanoseconds: 5_000_000); waited += 5 }
        #expect(!r.engine._rt3bCleanupPending)
        r.clock = 1700; r.rec.poll(); r.rec.poll()
        let n = r.notes()
        #expect(n.map(\.2) == [60, 62], "\(n)")
        if n.count == 2 { #expect(abs(n[1].0 + n[1].1 - 1000) <= 2, "gehaltene Taste endet an der Befehlszeit") }
        #expect(r.rec.openTakes == 0 && r.um.canUndo)
    }

    /// Start vom MIDI-Eingang ohne Main-Nachlauf: die erste Note vor dem ersten Abholen zählt (R28g-02).
    @Test func externalStartKeepsTheFirstNoteBeforeAnyPoll() throws {
        let r = try Rig(start: false)
        r.rec.toggle(r.td.id, actionName: "Rec", regionName: "Take")        // scharf im Stillstand
        #expect(r.engine._receiveRT(.start))                                 // MIDI-Thread, Main zieht nicht nach
        r.pulse = 0
        r.tick(3)
        r.key(true, 60, at: 40); r.key(false, 60, at: 80)
        r.advance(to: 200)
        r.rec.poll()                                                          // erstes Abholen
        #expect(r.notes().map(\.2) == [60])
        r.engine._stopClock = r.host(400)
        r.grouped { r.engine._receive(.stop) }
        r.engine._stopClock = nil
        r.pass(to: 600)
        #expect(r.rec.openTakes == 0 && r.um.canUndo)
    }

    /// Zwei Sitzungen sind zwei Undo-Schritte; das Undo des zweiten lässt den ersten stehen.
    @Test func restartGivesSeparateTakes() throws {
        let r = try Rig()
        r.key(true, 60, at: 0); r.key(false, 60, at: 200)
        r.advance(to: 200)
        r.stop(at: 400)
        r.restart()
        r.key(true, 62, at: 960); r.key(false, 62, at: 1200)
        r.advance(to: 1200)
        r.stop(at: 1400)
        #expect(r.notes().map(\.2) == [60, 62])
        r.um.undo()
        #expect(r.notes().map(\.2) == [60])
    }

    /// Ein Take eines früheren Ein-/Ausschaltens nimmt keine Ereignisse der alten Generation an (R28f-05).
    @Test func eventsOfAnEarlierArmingAreIgnored() throws {
        let r = try Rig()
        let old = r.engine.liveKeys.recordRing.token()
        r.grouped { r.rec.disarm() }
        r.rec.toggle(r.td.id, actionName: "Rec", regionName: "Take")
        r.tick(1); r.rec.poll()
        let ring = r.engine.liveKeys.recordRing
        ring.push(on: true, note: 70, velocity: 90, host: r.host(r.pulse * 40 + 40), generation: old.generation)
        ring.push(on: false, note: 70, velocity: 0, host: r.host(r.pulse * 40 + 200), generation: old.generation)
        r.key(true, 72, at: r.pulse * 40 + 40); r.key(false, 72, at: r.pulse * 40 + 200)
        r.advance(to: r.pulse * 40 + 300)
        r.rec.poll()
        #expect(r.notes().map(\.2) == [72])
        r.stop()
    }

    /// Geste hält A, Take auf A wartet; Wechsel der Aufnahme auf B: B schreibt sofort, A bekommt
    /// nach dem Loslassen nur seine eigene Note (R28f-02).
    @Test func waitingTakeNeverTakesNotesOfAnotherTrack() throws {
        let r = try Rig()
        let b = try #require(r.engine.addTrack(kind: .midi).first { $0.pattern === r.engine.patterns[0] }?.track)
        b.lane.stepLengthNumerator = 32
        r.tick(1)
        let gesture = NSObject()
        #expect(r.td.lane.claimRegions(gesture))
        r.key(true, 65, at: 480); r.key(false, 65, at: 700)
        r.advance(to: 700)
        r.rec.poll()
        #expect(r.notes().isEmpty, "A wartet auf das Ende der Geste")
        r.grouped { r.rec.toggle(b.id, actionName: "Rec", regionName: "Take") }
        r.tick(2)
        r.key(true, 67, at: r.pulse * 40 + 100); r.key(false, 67, at: r.pulse * 40 + 300)
        r.advance(to: r.pulse * 40 + 400)
        r.grouped { r.rec.poll() }
        #expect(r.notes(b).map(\.2) == [67], "B schreibt in B")
        #expect(r.notes().isEmpty)
        r.grouped { r.rec.disarm() }
        r.tick(1)                                                     // der Takt läuft weiter
        r.td.lane.releaseRegions(gesture)
        r.pass(to: r.pulse * 40 + 400)
        r.grouped { r.rec.poll() }                                    // je Durchgang ein Abschluss
        #expect(r.notes().map(\.2) == [65], "A bekommt nur seine Note, auch nach dem Ausschalten")
        #expect(r.rec.openTakes == 0)
        r.stop()
    }

    /// Wiederholte Stopps bei gehaltener Lane: die Takes werden in zeitlicher Reihenfolge
    /// geschrieben und eingetragen, Undo nimmt den jüngsten zuerst (R28g-06).
    @Test func waitingTakesOfOneLaneKeepTheirOrder() throws {
        let r = try Rig()
        let gesture = NSObject()
        #expect(r.td.lane.claimRegions(gesture))
        r.key(true, 60, at: 0); r.key(false, 60, at: 200)
        r.advance(to: 300)
        r.stop(at: 400)
        r.restart()
        r.key(true, 62, at: 960); r.key(false, 62, at: 1200)
        r.advance(to: 1300)
        r.stop(at: 1400)
        #expect(r.rec.openTakes == 2 && r.notes().isEmpty)
        r.restart()                                                     // neuer Empfang wartet mit
        r.key(true, 64, at: 100); r.key(false, 64, at: 200)
        r.advance(to: 300)
        r.td.lane.releaseRegions(gesture)
        r.grouped { r.rec.poll() }
        r.stop(at: 400)
        #expect(r.notes().map(\.2) == [60, 64, 62])                  // nach Lage: 0, 100, 960
        r.undoStep()
        #expect(r.notes().map(\.2) == [60, 62], "der jüngste Take zuerst")
        r.undoStep()
        #expect(r.notes().map(\.2) == [60])
    }

    /// Projekt-Undo während einer Geste: nichts geschieht, beide Stapel bleiben (R28f-03).
    @Test func documentUndoWaitsForTheGesture() throws {
        let r = try Rig()
        r.stop()
        let region = MIDIRegion(name: "r", start: 0, length: 3840)
        r.grouped {
            ModelWriter().apply(.setRegions(trackID: r.td.id, old: [], new: [region], actionName: "Add"), to: r.td, undoManager: r.um)
        }
        let gesture = NSObject()
        #expect(r.td.lane.claimRegions(gesture))
        r.um.undo()
        #expect(r.td.lane.regions == [region] && r.um.canUndo && !r.um.canRedo, "abgewiesen, Stapel unberührt")
        #expect(r.hint == r.s.undoWhileEditing)
        r.td.lane.releaseRegions(gesture)
        r.um.undo()
        #expect(r.td.lane.regions.isEmpty && r.um.canRedo)
    }

    /// Ein einzelner Undo-Befehl mit laufendem Take: der Take wird abgeschlossen und genau er
    /// zurückgenommen; die Aufnahme bleibt scharf.
    @Test func undoDuringTakeSettlesFirst() throws {
        let r = try Rig()
        r.key(true, 67, at: 0); r.key(false, 67, at: 300)
        r.advance(to: 300)
        r.rec.poll()
        #expect(!r.notes().isEmpty)
        r.um.groupsByEvent = true          // wie in der App: der Abschluss öffnet seine Gruppe selbst
        r.um.undo()
        r.um.groupsByEvent = false
        #expect(r.notes().isEmpty)
        #expect(r.rec.armedTrackID == r.td.id, "Aufnahme bleibt scharf")
        r.stop()
    }

    /// Codex 106/D5: vor dem Ersetzen des Dokuments wird der laufende Take wie vor Undo eingeordnet — der gehaltene Ton
    /// steht danach im alten Projekt (und damit in seiner Rückwegsicherung), statt beim Laden verworfen zu werden.
    @Test func replacementSettlesTheRunningTakeFirst() throws {
        let r = try Rig()
        r.key(true, 67, at: 0)                       // gehalten, noch kein Off
        r.advance(to: 300)
        r.rec.poll()
        #expect(r.notes().isEmpty, "gehaltener Ton noch nicht geschrieben")
        r.grouped { #expect(r.engine.settleMIDIRecordingForReplacement()) }
        #expect(r.notes().contains { $0.2 == 67 }, "gehaltener Ton bis jetzt geschrieben")
        r.stop()
    }

    /// Live-Wechsel A (4/4) → B (3/4) am Taktstrich, Main zieht erst danach nach: A bekommt alles
    /// bis zur Grenze in seiner Taktart, nichts danach (R28f-04).
    @Test func livePatternSwitchClosesAtTheBoundaryOfA() throws {
        let r = try Rig()
        r.engine.patterns[1].timeSignature = TimeSignature(numerator: 3, denominator: 4)
        r.engine.switchPattern(1)
        #expect(r.engine.queuedPatternIndex == 1)
        r.key(true, 60, at: 3700); r.key(false, 60, at: 3800)
        r.key(true, 64, at: 3820)
        r.key(true, 67, at: 3900); r.key(false, 67, at: 4000)
        r.key(false, 64, at: 4100)
        r.advance(to: 4200)
        r.grouped { r.engine.publishSnapshot() }
        #expect(r.engine.currentPatternIndex == 1)
        r.pass(to: 4300)
        let n = r.notes()
        #expect(n.map(\.2) == [60, 64], "nur bis zur Grenze: \(n)")
        if n.count == 2 { #expect(n[1].0 + n[1].1 <= 3840 + 2, "gehaltene Note endet an der Grenze") }
        #expect(r.td.lane.regions.first.map { $0.length % 3840 == 0 } == true, "Region im Takt von A")
        #expect(r.rec.armedTrackID == nil && r.rec.openTakes == 0)
        r.stop()
    }

    /// A → B → A ohne Main, Tempowechsel innerhalb von A, Spurversatz: Zuordnung allein über die
    /// Pulseinträge (R28g-01/05). Zwei Läufe von A ergeben zwei Takes; nichts aus der Zeit von B.
    @Test func pulseRecordsDecideActivationTempoAndOffset() throws {
        let r = try Rig(start: false)
        r.rec._now = { 0 }                                            // synthetische Zeitbasis
        r.rec.toggle(r.td.id, actionName: "Rec", regionName: "Take")
        let link = r.engine._midiRecordLink
        let key = r.rec._keyID
        let p: UInt64 = 1_000_000, base: UInt64 = 10_000_000_000
        var seq: UInt64 = 0
        func rec(_ i: Int, act: UInt32, pos: Int32, pulse: UInt64 = p, offset: UInt64 = 0, host: UInt64? = nil) -> MIDIPulseRecord {
            let h = host ?? base + UInt64(i) * p
            seq += 1
            return MIDIPulseRecord(seq: seq, key: key, session: 9, activation: act, host: h, heard: h + offset,
                                   pulseMach: pulse, pos: pos, loopPulses: 192, kind: .pulse)
        }
        // A1: Pulse 0…9 (ab Puls 5 doppelte Pulsdauer), B: 10…14 (fehlt), A2: 15…19, Versatz 0,2 Puls.
        var host = base
        for i in 0..<10 {
            let d = i < 5 ? p : 2 * p
            link.records.push(rec(i, act: 1, pos: Int32(i), pulse: d, offset: p / 5, host: host)); host += d
        }
        for i in 10..<15 { seq += 1; link.records.push(MIDIPulseRecord(seq: seq, key: key, session: 9, activation: 2, host: host, heard: host, pulseMach: p, pos: -1, loopPulses: 0, kind: .pulse)); host += p; _ = i }
        let a2 = host
        for i in 15..<20 { link.records.push(rec(i, act: 3, pos: Int32(i - 15), offset: 0, host: host)); host += p }
        seq += 1
        link.records.push(MIDIPulseRecord(seq: seq, key: key, session: 9, activation: 3, host: host, heard: host, pulseMach: 0, pos: -1, loopPulses: 0, kind: .end))
        let ring = r.engine.liveKeys.recordRing
        // A1: Puls 2 heard (= host + 0,2 p) → Lage 80; Puls 7 (doppelte Dauer) + halbe Dauer → 7,5 Pulse = 300.
        let p2 = base + 2 * p + p / 5
        let p7 = base + 5 * p + 2 * 2 * p + p / 5 + p      // Puls 7 beginnt nach 5·p + 2·2p
        ring.push(on: true, note: 60, velocity: 90, host: p2); ring.push(on: false, note: 60, velocity: 0, host: p2 + p / 2)
        ring.push(on: true, note: 62, velocity: 90, host: p7); ring.push(on: false, note: 62, velocity: 0, host: p7 + p / 2)
        ring.push(on: true, note: 64, velocity: 90, host: base + 16 * p)   // Zeit von B (15 p … 20 p)
        ring.push(on: false, note: 64, velocity: 0, host: base + 17 * p)
        ring.push(on: true, note: 67, velocity: 90, host: a2 + p); ring.push(on: false, note: 67, velocity: 0, host: a2 + 2 * p)
        r.rec._now = { host + 1_000_000_000 }
        r.grouped { r.rec.transportDidStop(session: 9, natural: nil) }
        r.grouped { r.rec.poll() }                                    // je Durchgang ein Abschluss
        let n = r.notes()
        #expect(n.map(\.2) == [67, 60, 62], "nichts aus B: \(n)")
        #expect(!n.contains { $0.2 == 64 })
        if let a = n.first(where: { $0.2 == 60 }) { #expect(abs(a.0 - 80) <= 2 && abs(a.1 - 20) <= 2, "Puls 2 mit Versatz: \(a)") }
        if let b = n.first(where: { $0.2 == 62 }) { #expect(abs(b.0 - 300) <= 2 && abs(b.1 - 10) <= 2, "doppelte Pulsdauer: \(b)") }
        if let c = n.first(where: { $0.2 == 67 }) { #expect(abs(c.0 - 40) <= 2, "A2 beginnt neu: \(c)") }
        #expect(r.rec.registeredTakes == 2)
        r.um.undo()
        #expect(!r.notes().contains { $0.2 == 67 } && r.notes().contains { $0.2 == 60 }, "zwei Läufe, zwei Takes")
    }

    // MARK: Nachprüfung 28h

    /// Synthetische Pulsfolgen für eine Sitzung (Schlüssel der scharfen Spur, Basiszeit, Pulsdauer).
    final class Pulses {
        let r: Rig
        let key: UInt64
        var seq: UInt64 = 0
        init(r: Rig, key: UInt64) { self.r = r; self.key = key }
        func next() -> UInt64 { seq += 1; return seq }
        let p: UInt64 = 1_000_000
        let base: UInt64 = 10_000_000_000
        var link: MIDIRecordLink { r.engine._midiRecordLink }
        func push(session: UInt32 = 9, act: UInt32 = 1, host: UInt64, pos: Int32, pulse: UInt64? = nil, loop: Int32 = 192, offset: UInt64 = 0,
                  origin: Int = 0) {
            link.records.push(MIDIPulseRecord(seq: next(), key: key, session: session, activation: act, host: host, heard: host + offset,
                                              pulseMach: pulse ?? p, pos: pos, loopPulses: loop, kind: .pulse, origin: origin))
        }
        func absent(session: UInt32 = 9, act: UInt32 = 2, host: UInt64) {
            link.records.push(MIDIPulseRecord(seq: next(), key: key, session: session, activation: act, host: host, heard: host,
                                              pulseMach: p, pos: -1, loopPulses: 0, kind: .pulse))
        }
        func end(session: UInt32 = 9, host: UInt64) {
            link.records.push(MIDIPulseRecord(seq: next(), key: key, session: session, activation: 1, host: host, heard: host,
                                              pulseMach: 0, pos: -1, loopPulses: 0, kind: .end))
        }
        func key(_ on: Bool, _ note: UInt8, at host: UInt64) {
            r.engine.liveKeys.recordRing.push(on: on, note: note, velocity: 90, host: host)
        }
    }
    func pulses(_ r: Rig) -> Pulses {
        r.rec._now = { 0 }                                            // synthetische Zeitbasis
        r.rec.toggle(r.td.id, actionName: "Rec", regionName: "Take")
        return Pulses(r: r, key: r.rec._keyID)
    }

    /// Undo vor dem ersten Abholen (R28h-01): Lauf und Take entstehen im selben Schritt, der Take
    /// wird geschnitten, eingetragen und von genau diesem Undo zurückgenommen.
    @Test func undoBeforeTheFirstPollTakesTheUnpolledRun() throws {
        let r = try Rig(start: false)
        r.rec.toggle(r.td.id, actionName: "Rec", regionName: "Take")
        #expect(r.engine._receiveRT(.start))
        r.pulse = 0
        r.tick(12)
        r.key(true, 60, at: 40); r.key(false, 60, at: 200)
        r.clock = 400
        r.um.groupsByEvent = true
        r.um.undo()                                                   // kein Abholen vorher
        r.um.groupsByEvent = false
        #expect(r.notes().isEmpty, "\(r.notes())")
        #expect(r.rec.registeredTakes == 1 && r.rec.armedTrackID == r.td.id)
        r.stop(at: 500)
    }

    /// Undo während eines aufgeschobenen Stopps (R28h-01): Undo unterbleibt mit Hinweis, der Take
    /// bleibt offen bis `completeStop`.
    @Test func undoDuringADeferredStopIsRefused() async throws {
        let r = try Rig()
        r.key(true, 60, at: 500); r.key(false, 60, at: 700)
        r.advance(to: 900)
        r.rec.poll()
        let inside = ManagedAtomic<Bool>(false), resume = DispatchSemaphore(value: 0)
        r.engine._rt3aPausePoint = { inside.store(true, ordering: .releasing); resume.wait() }
        let ts = r.t0 + UInt64(r.pulse) * r.gap
        let engine = r.engine
        DispatchQueue.global().async { engine._rt3aDriveOneExternalTick(at: ts) }
        while !inside.load(ordering: .acquiring) { try await Task.sleep(nanoseconds: 1_000_000) }
        r.engine._rt3aPausePoint = nil
        r.stop(at: 1000, settle: false)
        r.clock = 1300
        r.engine.transportState.transportHint = nil
        r.um.groupsByEvent = true
        defer { r.um.groupsByEvent = false }
        r.um.undo()
        #expect(r.hint == r.s.undoWhileRecordingSettles)
        #expect(r.notes().map(\.2) == [60] && r.rec.registeredTakes == 0, "Undo unterblieb")
        resume.signal()
        var waited = 0
        while r.engine._rt3bCleanupPending, waited < 2_000 { try await Task.sleep(nanoseconds: 5_000_000); waited += 5 }
        r.clock = 1400; r.rec.poll()
        #expect(r.rec.registeredTakes == 1 && r.rec.openTakes == 0)
    }

    /// Ausschalten bei T mit schon geplanten Pulsen danach (R28h-02): kein neuer Lauf, ein später
    /// Eingang der alten Generation erzeugt nichts, der Lauf schließt ohne weiteren Puls.
    @Test func disarmIgnoresPrescheduledPulsesAfterTheCut() throws {
        let r = try Rig()
        r.key(true, 60, at: 100); r.key(false, 60, at: 200)
        r.advance(to: 600)                                            // Pulse bis ≈ 720 veröffentlicht
        let g = r.engine.liveKeys.recordRing.token().generation
        r.clock = 300
        r.grouped { r.rec.disarm() }
        r.engine.liveKeys.recordRing.push(on: true, note: 72, velocity: 90, host: r.host(350), generation: g)
        r.engine.liveKeys.recordRing.push(on: false, note: 72, velocity: 0, host: r.host(380), generation: g)
        r.pass(to: 800)
        r.grouped { r.rec.poll() }
        #expect(r.notes().map(\.2) == [60])
        #expect(r.rec.current == nil && r.rec.openTakes == 0)
        r.stop()
    }

    /// Externe Clock bleibt aus, Taste gehalten, dann Ausschalten (R28h-02): der Lauf schließt an
    /// der Empfangsgrenze, die Note endet am letzten Puls.
    @Test func interruptedClockStillClosesAtTheDisarm() throws {
        let r = try Rig()
        r.key(true, 60, at: 100)
        r.advance(to: 200)
        r.rec.poll()
        let last = (r.pulse - 1) * 40
        r.clock = 3000                                                // keine Pulse mehr
        r.grouped { r.rec.disarm() }
        r.pass(to: 3400)
        #expect(r.notes().isEmpty, "vor der Frist wartet die Aufnahme auf einen Tick")
        r.pass(to: 4200)                                              // > 500 ms ohne Tick
        let n = r.notes()
        #expect(n.count == 1 && r.rec.openTakes == 0, "\(n)")
        if let a = n.first { #expect(abs(a.0 + a.1 - (last + 40)) <= 2, "Ende am letzten Puls: \(a)") }
        r.stop()
    }

    /// Keine Zuordnung über eine noch unbekannte Grenze (R28h-03): ein Eingang nach dem letzten
    /// bekannten Puls wartet; der Wechselpuls davor nimmt ihn aus A.
    @Test func inputWaitsForTheBoundaryPulse() throws {
        let r = try Rig(start: false)
        let s = pulses(r)
        for i in 0..<5 { s.push(host: s.base + UInt64(i) * s.p, pos: Int32(i)) }
        s.key(true, 64, at: s.base + 4 * s.p + 85 * s.p / 100)
        s.key(false, 64, at: s.base + 5 * s.p + 50 * s.p / 100)
        r.rec._now = { s.base + 47 * s.p / 10 + MIDIRecorder.grace }  // bestätigt bis 4,7 Pulse
        r.grouped { r.rec.poll() }
        s.absent(host: s.base + 475 * s.p / 100)                      // vor dem Eingang, rechtzeitig
        s.end(host: s.base + 6 * s.p)
        r.rec._now = { s.base + 100 * s.p }
        r.grouped { r.rec.transportDidStop(session: 9, natural: nil) }
        r.grouped { r.rec.poll() }
        #expect(r.notes().isEmpty, "nicht in A: \(r.notes())")
    }

    /// Rückläufige Pulszeit und fehlender Puls (R28h-03, R28i-04) machen die Aufnahme ausdrücklich unvollständig.
    @Test func nonMonotonicOrLatePulsesAreReported() throws {
        for late in [false, true] {
            let r = try Rig(start: false)
            let s = pulses(r)
            r.engine.transportState.transportHint = nil
            for i in 0..<5 { s.push(host: s.base + UInt64(i) * s.p, pos: Int32(i)) }
            if !late { s.push(host: s.base + 3 * s.p + s.p / 2, pos: 5) }
            r.rec._now = { s.base + 10 * s.p }
            r.grouped { r.rec.poll() }
            if late { _ = s.next(); s.push(host: s.base + 5 * s.p, pos: 5) }   // Nummernlücke: ein Puls fehlt
            r.grouped { r.rec.poll() }
            #expect(r.hint == r.s.midiRecordIncomplete, "late=\(late)")
        }
    }

    /// Schneller Neustart innerhalb der Nachfrist (R28h-04): gleiche Taste oder ältere gehaltene
    /// Note mit jüngerer kurzer Note — jede bleibt in ihrem Lauf, Undo nimmt zuerst den jüngeren.
    @Test(arguments: [UInt8(60), UInt8(62)]) func quickRestartKeepsNotesAndOrder(second: UInt8) throws {
        let r = try Rig(start: false)
        let s = pulses(r)
        for i in 0..<5 { s.push(session: 9, host: s.base + UInt64(i) * s.p, pos: Int32(i)) }
        s.key(true, 60, at: s.base + 2 * s.p)                         // gehalten bis zum Ende von A
        s.end(session: 9, host: s.base + 5 * s.p)
        let b = s.base + 5 * s.p + s.p / 10                           // Neustart nach 0,1 Puls
        for i in 0..<5 { s.push(session: 10, host: b + UInt64(i) * s.p, pos: Int32(i)) }
        s.key(true, second, at: b + s.p); s.key(false, second, at: b + s.p + s.p / 4)
        s.end(session: 10, host: b + 5 * s.p)
        r.rec._now = { s.base + 100 * s.p }
        r.grouped { r.rec.transportDidStop(session: 9, natural: nil) }
        r.grouped { r.rec.transportDidStop(session: 10, natural: nil) }
        r.grouped { r.rec.poll() }
        #expect(r.rec.registeredTakes == 2)
        let n = r.notes()
        #expect(n.count == 2, "\(n)")
        if let a = n.first(where: { $0.0 == 80 }) { #expect(a.2 == 60 && abs(a.1 - 120) <= 2, "A endet an seiner Grenze: \(a)") }
        r.undoStep()
        #expect(r.notes().map { [$0.0, $0.2] } == [[80, 60]], "der jüngere zuerst: \(r.notes())")
    }

    /// Notenlänge über Tempowechsel und Schleifenumlauf (R28h-06): fortlaufende Pulskoordinate.
    @Test func noteLengthFollowsPulsesAcrossTempoAndLoop() throws {
        let r = try Rig(start: false)
        let s = pulses(r)
        var host = s.base
        var hosts: [UInt64] = []
        for i in 0..<12 {
            let d = i < 8 ? s.p : 2 * s.p
            hosts.append(host)
            s.push(host: host, pos: Int32(i % 8), pulse: d, loop: 8); host += d
        }
        s.key(true, 60, at: hosts[6]); s.key(false, 60, at: hosts[10])
        s.end(host: host)
        r.rec._now = { host + 100 * s.p }
        r.grouped { r.rec.transportDidStop(session: 9, natural: nil) }
        r.grouped { r.rec.poll() }
        let n = r.notes()
        #expect(n.count == 1, "\(n)")
        if let a = n.first { #expect(a.0 == 240 && a.1 == 160, "vier Pulse statt Hostzeit/Pulsdauer: \(a)") }
    }

    /// Lange leere Aufnahme und viele Ein-/Aus-Zyklen (R28h-07): feste Grenzen der Verwaltung.
    @Test func bookkeepingStaysBounded() throws {
        let r = try Rig()
        for _ in 0..<40 { r.tick(50); r.rec.poll() }                 // 2000 Pulse ohne Note
        #expect(r.rec._bookkeeping.pending < 8 && r.rec._bookkeeping.held == 0)
        r.stop()
        for _ in 0..<12 {
            r.restart()
            r.advance(to: 200)
            r.stop(at: 300)
            r.grouped { r.rec.disarm() }
            r.pass(to: 600)
        }
        let b = r.rec._bookkeeping
        #expect(b.keys <= 2 && b.sessions <= 4 && b.pending < 8, "\(b)")
        #expect(r.rec.openTakes == 0)
    }

    /// Volle Kennung (R28h-08): zwei UUIDs, die sich in beiden Hälften im selben Bit unterscheiden.
    @Test func recordIdentUsesTheFullUUID() {
        let a = UUID(uuid: (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16))
        let b = UUID(uuid: (1 ^ 0x80, 2, 3, 4, 5, 6, 7, 8, 9 ^ 0x80, 10, 11, 12, 13, 14, 15, 16))
        let x = MIDIRecordLink.ident(of: a), y = MIDIRecordLink.ident(of: b)
        #expect(x.hi != y.hi || x.lo != y.lo)
    }

    /// Anschlag vor dem hörbaren Beginn (R28h-05, Stephan: ab hörbarem Beginn, mit Hinweis).
    @Test func notesBeforeTheAudibleStartAreReported() throws {
        let r = try Rig(start: false)
        r.rec.toggle(r.td.id, actionName: "Rec", regionName: "Take")
        #expect(r.engine._receiveRT(.start))
        r.engine.transportState.transportHint = nil
        let ring = r.engine.liveKeys.recordRing
        ring.push(on: true, note: 60, velocity: 90, host: r.t0 - r.gap / 2)   // vor dem ersten Puls
        ring.push(on: false, note: 60, velocity: 0, host: r.t0 - r.gap / 4)
        r.pulse = 0
        r.key(true, 62, at: 40); r.key(false, 62, at: 120)          // auf dem ersten Puls
        r.advance(to: 200)
        r.rec.poll()
        #expect(r.hint == r.s.midiRecordBeforeStart)
        #expect(r.notes().map(\.2) == [62])
        r.engine._stopClock = r.host(400)
        r.grouped { r.engine._receive(.stop) }
        r.engine._stopClock = nil
        r.pass(to: 600)
    }

    // MARK: Nachprüfung 28i

    /// Tick angehalten, bevor er seinen Puls veröffentlicht (R28i-01): ein Eingang danach wartet
    /// auf diesen Puls, statt nach der Uhr eingeordnet zu werden.
    @Test func inputWaitsForAPausedTicksPulse() async throws {
        let r = try Rig()
        r.advance(to: 300)
        r.rec.poll()
        let inside = ManagedAtomic<Bool>(false), resume = DispatchSemaphore(value: 0)
        r.engine._rt3aPausePoint = { inside.store(true, ordering: .releasing); resume.wait() }
        let ts = r.t0 + UInt64(r.pulse) * r.gap
        let engine = r.engine
        let p = r.pulse
        DispatchQueue.global().async { engine._rt3aDriveOneExternalTick(at: ts) }
        while !inside.load(ordering: .acquiring) { try await Task.sleep(nanoseconds: 1_000_000) }
        r.engine._rt3aPausePoint = nil
        r.key(true, 60, at: p * 40 - 20); r.key(false, 60, at: p * 40 + 10)
        r.clock = p * 40 + 400                                        // Uhr weit voraus
        r.rec.poll()
        #expect(r.notes().isEmpty, "ohne den Puls nichts entschieden")
        resume.signal()
        while engine._rt3aActiveTick { try await Task.sleep(nanoseconds: 1_000_000) }
        r.pulse = p + 1
        r.tick(2)
        r.rec.poll()
        let n = r.notes()
        #expect(n.count == 1, "\(n)")
        if let a = n.first { #expect(abs(a.0 - (p * 40 - 20)) <= 2 && abs(a.1 - 30) <= 2, "\(a)") }
        r.stop(at: p * 40 + 500)
    }

    /// Kurzer Take ganz in der Nachfrist vor dem Ausschalten (R28i-02): der Timer selbst schreibt ihn.
    @Test func shortTakeBeforeDisarmIsFinishedByTheTimer() async throws {
        let r = try Rig()
        r.advance(to: 300)                                            // Pulse bis 360
        r.um.groupsByEvent = true                                     // Abschluss im Timer wie in der App
        defer { r.um.groupsByEvent = false }
        r.key(true, 60, at: 380); r.key(false, 60, at: 390)
        r.clock = 400
        r.rec.disarm()
        r.tick(1)                                                     // der Takt läuft weiter
        r.clock = 700
        var waited = 0
        while r.rec._timerRunning, waited < 2_000 { try await Task.sleep(nanoseconds: 10_000_000); waited += 10 }
        #expect(!r.rec._timerRunning)
        #expect(r.notes().map(\.2) == [60] && r.rec.openTakes == 0 && r.rec.registeredTakes == 1, "\(r.notes())")
        r.stop()
    }

    // MARK: Nachprüfung 28j

    /// Wechsel A→B im Lauf, erster B-Puls noch in der Nachfrist (R28j-01): der Abschluss von A
    /// nimmt nur A-Eingänge (auch ein gleichzeitig wartendes A-Off), B behält seine erste Note.
    @Test func switchingTracksKeepsTheFirstNoteOfB() throws {
        let r = try Rig()
        let b = try #require(r.engine.addTrack(kind: .midi).first { $0.pattern === r.engine.patterns[0] }?.track)
        b.lane.stepLengthNumerator = 32
        r.tick(1)
        r.key(true, 65, at: 480)
        r.advance(to: 600)
        r.rec.poll()
        let p = r.pulse                                               // nächster Puls gehört B
        r.key(false, 65, at: p * 40 - 20)                             // A-Off noch nicht abgeholt
        r.grouped { r.rec.toggle(b.id, actionName: "Rec", regionName: "Take") }
        r.tick(1)                                                     // erster B-Puls, A ist danach abgeschlossen
        r.key(true, 67, at: p * 40 + 5); r.key(false, 67, at: p * 40 + 20)
        r.pass(to: p * 40 + 30)                                       // B-Puls noch in der Nachfrist
        r.advance(to: p * 40 + 300)
        r.pass(to: r.pulse * 40)
        r.grouped { r.rec.poll() }
        #expect(r.notes(b).map(\.2) == [67], "B behält seine erste Note: \(r.notes(b))")
        #expect(r.notes().map(\.2) == [65], "A nur sein Material: \(r.notes())")
        r.stop()
    }

    /// Kurzer Start/Stopp vor dem ersten angewandten Puls bei laufendem Timer (R28j-02): die
    /// Stoppgrenze bleibt, der kurze Take schließt ab, der Puls nach dem Stopp öffnet nichts.
    @Test func quickStartStopBeforeTheFirstPulseKeepsItsBoundary() async throws {
        let r = try Rig(start: false)
        r.rec.toggle(r.td.id, actionName: "Rec", regionName: "Take")   // scharf im Stillstand, Timer läuft
        r.engine.play()
        r.pulse = 0
        r.tick(2)                                                     // Pulse bei 0 und 40
        r.key(true, 60, at: 5); r.key(false, 60, at: 15)
        r.clock = 30                                                  // beide Pulse noch in der Nachfrist
        r.um.groupsByEvent = true                                     // Abschluss im Timer wie in der App
        defer { r.um.groupsByEvent = false }
        r.stop(at: 20, settle: false)
        r.grouped { r.rec.poll() }                                    // einmal im Stillstand, Pulse noch in der Nachfrist
        #expect(r.rec.current == nil && r.rec.openTakes == 0, "noch kein Puls angewandt")
        r.key(true, 62, at: 60); r.key(false, 62, at: 80)            // nach dem Stopp
        r.clock = 400
        var waited = 0
        while r.rec._timerRunning || r.rec.registeredTakes == 0, waited < 2_000 {
            try await Task.sleep(nanoseconds: 10_000_000); waited += 10
        }
        #expect(r.rec.current == nil && r.rec.openTakes == 0, "nichts bleibt offen")
        #expect(r.notes().map(\.2) == [60] && r.rec.registeredTakes == 1, "\(r.notes())")
        #expect(r.rec._bookkeeping.sessions == 0, "Grenze nach dem Abschluss aufgeräumt")
        r.grouped { r.rec.disarm() }
    }

    /// Externer Stopp, den Main noch nicht übernommen hat (R28i-03): Undo unterbleibt; danach
    /// genau ein Abschluss.
    @Test func undoBeforeAnExternalStopIsTakenOverIsRefused() throws {
        let r = try Rig()
        r.key(true, 60, at: 100); r.key(false, 60, at: 300)
        r.advance(to: 500)
        r.rec.poll()
        let before = r.td.lane.regions
        #expect(r.engine._receiveRT(.stop))                           // nur der Transportwert
        r.engine.transportState.transportHint = nil
        r.um.groupsByEvent = true
        r.um.undo()
        r.um.groupsByEvent = false
        #expect(r.hint == r.s.undoWhileRecordingSettles)
        #expect(r.td.lane.regions == before && r.rec.registeredTakes == 0 && !r.um.canRedo)
        r.engine._stopClock = r.host(600)
        r.grouped { r.engine.reconcileTransport() }
        r.engine._stopClock = nil
        r.pass(to: 900)
        r.grouped { r.rec.poll() }
        #expect(r.rec.registeredTakes == 1 && r.rec.openTakes == 0)
        #expect(r.notes().map(\.2) == [60])
    }

    /// Verlorene Pulse mitten im Lauf bei gleicher Aktivierung (R28i-04): die gehaltene Note
    /// endet an der Lücke, danach beginnt ein neuer Lauf, Hinweis „unvollständig“.
    @Test func pulseGapEndsTheRunAtTheGap() throws {
        let r = try Rig(start: false)
        let s = pulses(r)
        r.engine.transportState.transportHint = nil
        for i in 0..<5 { s.push(host: s.base + UInt64(i) * s.p, pos: Int32(i)) }
        s.seq += 3                                                    // drei Pulse verworfen
        for i in 8..<12 { s.push(host: s.base + UInt64(i) * s.p, pos: Int32(i)) }
        s.key(true, 60, at: s.base + 2 * s.p)
        s.key(false, 60, at: s.base + 10 * s.p)
        s.end(host: s.base + 12 * s.p)
        r.rec._now = { s.base + 100 * s.p }
        r.grouped { r.rec.transportDidStop(session: 9, natural: nil) }
        r.grouped { r.rec.poll() }
        let n = r.notes()
        #expect(n.count == 1, "\(n)")
        if let a = n.first { #expect(a.0 == 80 && a.1 == 120, "Ende am letzten Puls vor der Lücke: \(a)") }
        #expect(r.hint == r.s.midiRecordIncomplete)
    }

    /// Schnitt ohne Lücke (R1c, Codex 91-6): dieselbe Spur startet bei gleicher Aktivierung und lückenlosen Pulsen neu — der
    /// Lauf endet an der hörbaren Kante des Schnitts, eine gehaltene Taste endet dort, danach zählt die Lage ab dem neuen Clip.
    @Test func cutWithoutGapStartsANewRun() throws {
        let r = try Rig(start: false)
        let s = pulses(r)
        for i in 0..<5 { s.push(host: s.base + UInt64(i) * s.p, pos: Int32(i)) }
        for i in 5..<9 { s.push(host: s.base + UInt64(i) * s.p, pos: Int32(i - 5), origin: 5) }
        s.key(true, 60, at: s.base + 2 * s.p)
        s.key(false, 60, at: s.base + 7 * s.p)
        s.key(true, 62, at: s.base + 6 * s.p)
        s.key(false, 62, at: s.base + 7 * s.p)
        s.end(host: s.base + 9 * s.p)
        r.rec._now = { s.base + 100 * s.p }
        r.grouped { r.rec.transportDidStop(session: 9, natural: nil) }
        r.grouped { r.rec.poll() }
        let n = r.notes().map { [$0.0, $0.1, $0.2] }.sorted { $0[2] < $1[2] }
        #expect(n == [[80, 120, 60], [40, 40, 62]], "\(n)")
        #expect(r.rec.registeredTakes == 2)
    }

    /// Codex 94-1: Schnitt mit „Fortsetzen“ bei gleichem Ursprung, mit echtem Tick bis zum Recorder — der Bereichswechsel
    /// beendet den Lauf: eine über den Schnitt gehaltene Taste endet an der Kante, ein Anschlag danach ist ein zweiter Take.
    @Test func cutWithResumeEndsTheRunWithTheRealTick() throws {
        let r = try Rig(bars: 4, start: false)
        let row = r.td.row
        r.engine.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 2, rows: [SongRowCell(row: row, regions: [
            RowRegion(pattern: 0, from: 0, to: 1, phase: .clip),
            RowRegion(pattern: 0, from: 1, to: 2, phase: .resume, cut: true)])])], enabled: true, loops: false))
        r.start()
        r.key(true, 60, at: 94 * 40)
        r.key(false, 60, at: 98 * 40)
        r.key(true, 62, at: 100 * 40)
        r.key(false, 62, at: 102 * 40)
        r.advance(to: 110 * 40)
        r.stop()
        let n = r.notes()
        #expect(n.first { $0.2 == 60 }?.1 == 80, "endet am Schnitt: \(n)")
        #expect(n.contains { $0.2 == 62 })
        #expect(r.rec.registeredTakes == 2, "\(r.rec.registeredTakes)")
    }

    /// Gegenprobe: ohne Schnitt und mit gleicher Phase sind die Stücke ein Clip — ein Lauf, die Taste klingt über die Grenze.
    @Test func touchingPiecesWithoutCutKeepOneRun() throws {
        let r = try Rig(bars: 4, start: false)
        let row = r.td.row
        r.engine.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 2, rows: [SongRowCell(row: row, regions: [
            RowRegion(pattern: 0, from: 0, to: 1, phase: .clip),
            RowRegion(pattern: 0, from: 1, to: 2, phase: .clip)])])], enabled: true, loops: false))
        r.start()
        r.key(true, 60, at: 94 * 40)
        r.key(false, 60, at: 98 * 40)
        r.advance(to: 110 * 40)
        r.stop()
        #expect(r.notes().first { $0.2 == 60 }?.1 == 160, "\(r.notes())")
        #expect(r.rec.registeredTakes == 1)
    }

    /// Lage zwischen zwei Pulsen über ihren tatsächlichen Abstand (R28i-05), größer und kleiner
    /// als die Nenndauer.
    @Test func positionUsesTheActualPulseSpacing() throws {
        let r = try Rig(start: false)
        let s = pulses(r)
        let hosts: [UInt64] = [0, 15, 30, 35, 40].map { s.base + $0 * s.p / 10 }   // 1,5 / 1,5 / 0,5 / 0,5 Pulse
        for (i, h) in hosts.enumerated() { s.push(host: h, pos: Int32(i)) }
        s.key(true, 60, at: s.base + 75 * s.p / 100)                  // halb im ersten Puls
        s.key(false, 60, at: s.base + 225 * s.p / 100)                // halb im zweiten
        s.key(true, 62, at: s.base + 325 * s.p / 100)                 // halb im kurzen dritten
        s.key(false, 62, at: s.base + 375 * s.p / 100)
        s.end(host: s.base + 5 * s.p)
        r.rec._now = { s.base + 100 * s.p }
        r.grouped { r.rec.transportDidStop(session: 9, natural: nil) }
        r.grouped { r.rec.poll() }
        let n = r.notes()
        #expect(n.map { [$0.0, $0.1, $0.2] } == [[20, 40, 60], [100, 40, 62]], "\(n)")
    }

    /// Schleifenlänge ändert sich mitten in der Aufnahme (R28i-06): zwei Läufe, die Lage folgt
    /// der neuen Länge.
    @Test func loopLengthChangeStartsANewRun() throws {
        let r = try Rig(start: false)
        let s = pulses(r)
        for i in 0..<5 { s.push(host: s.base + UInt64(i) * s.p, pos: Int32(i), loop: 96) }
        for i in 5..<10 { s.push(host: s.base + UInt64(i) * s.p, pos: Int32(95 + i), loop: 192) }
        s.key(true, 60, at: s.base + 1 * s.p); s.key(false, 60, at: s.base + 2 * s.p)
        s.key(true, 62, at: s.base + 6 * s.p); s.key(false, 62, at: s.base + 7 * s.p)
        s.end(host: s.base + 10 * s.p)
        r.rec._now = { s.base + 100 * s.p }
        r.grouped { r.rec.transportDidStop(session: 9, natural: nil) }
        r.grouped { r.rec.poll() }
        r.grouped { r.rec.poll() }
        #expect(r.notes().map { [$0.0, $0.2] } == [[40, 60], [4040, 62]], "\(r.notes())")
        #expect(r.rec.registeredTakes == 2)
    }

    /// Aufnahme beginnt am Klang der Spur (Spurversatz, R28i-07): ein Anschlag nach dem
    /// Transportpuls, aber vor dem Klang, zählt nicht und wird gemeldet.
    @Test func recordingStartsAtTheTracksSoundTime() throws {
        let r = try Rig(start: false)
        let s = pulses(r)
        r.engine.transportState.transportHint = nil
        for i in 0..<5 { s.push(host: s.base + UInt64(i) * s.p, pos: Int32(i), offset: s.p / 2) }
        s.key(true, 60, at: s.base + s.p / 5)                         // vor dem Klang von Puls 0
        s.key(false, 60, at: s.base + s.p / 4)
        s.key(true, 62, at: s.base + s.p / 2 + s.p / 4)               // ¼ Puls nach dem Klang
        s.key(false, 62, at: s.base + s.p / 2 + s.p)
        s.end(host: s.base + 5 * s.p)
        r.rec._now = { s.base + 100 * s.p }
        r.grouped { r.rec.transportDidStop(session: 9, natural: nil) }
        r.grouped { r.rec.poll() }
        #expect(r.notes().map { [$0.0, $0.2] } == [[10, 62]], "\(r.notes())")
        #expect(r.hint == r.s.midiRecordBeforeStart)
    }

    /// Voller Ring vor dem ersten Loslassen meldet „unvollständig“, auch ohne fertige Note (R28f-07).
    @Test func ringOverflowIsReportedWithoutAFinishedNote() throws {
        let r = try Rig()
        r.engine.transportState.transportHint = nil
        for i in 0..<(MIDIRecordRing.capacity + 10) { r.key(true, UInt8(i % 100), at: 100) }
        r.advance(to: 200)
        r.rec.poll()
        #expect(r.hint == r.s.midiRecordIncomplete)
        r.stop(at: 300)
    }

    /// Wartender Take beim Projektwechsel: verworfen, nichts im neuen Dokument, keine Gruppe.
    @Test func documentChangeDiscardsAWaitingTake() throws {
        let r = try Rig()
        let gesture = NSObject()
        #expect(r.td.lane.claimRegions(gesture))
        r.key(true, 60, at: 0); r.key(false, 60, at: 200)
        r.advance(to: 200)
        r.stop(at: 400)
        #expect(r.rec.openTakes == 1, "wartet auf die Geste")
        #expect(r.engine.resetToNewProject())
        r.td.lane.releaseRegions(gesture)
        r.rec.poll()
        #expect(r.rec.openTakes == 0 && r.rec.armedTrackID == nil)
        #expect(r.engine.patterns.allSatisfy { $0.tracks.allSatisfy { $0.lane.regions.isEmpty } })
        #expect(r.notes().isEmpty, "auch die alte Spur bleibt unberührt")
    }

    /// Während ein Take schreibt, weist die Regionsspur eigene Bearbeitungen ab (R28-04).
    @Test func takeOwnsTheLaneAgainstTheEditor() throws {
        let r = try Rig()
        r.td.lane.regions = [MIDIRegion(name: "g", start: 0, length: 3840)]
        r.key(true, 65, at: 480); r.key(false, 65, at: 700)
        r.advance(to: 700)
        r.rec.poll()
        #expect(r.notes().map(\.2) == [65])
        let c = MIDILaneController(); c.track = r.td; c.engine = r.engine
        let before = r.td.lane.regions
        let menu = try #require(c.menu(CGPoint(x: MIDIGeometry.x(tick: 100, slot: c.slot) - r.engine.scrollState.hScrollOffset, y: 10)))
        let item = try #require(menu.items.first { $0.title == c.s.midiDeleteRegion })
        _ = (item.target as AnyObject).perform(item.action)
        #expect(r.td.lane.regions == before, "während der Aufnahme abgewiesen")
        r.stop(at: 800)
    }

    /// Gehaltene Note am Stopp bei voller Region: Hinweis, Material unverändert (R28c-03).
    @Test func heldNoteAtStopIntoFullRegionReports() throws {
        let r = try Rig()
        r.td.lane.regions = [MIDIRegion(name: "f", start: 0, length: 7680,
                                        notes: (0..<MIDITime.maxNotesPerRegion).map { _ in MIDINote(start: 0, length: 1, pitch: 60, velocity: 90) })]
        let before = r.td.lane.regions
        r.engine.transportState.transportHint = nil
        r.key(true, 61, at: 100)
        r.advance(to: 300)
        r.rec.poll()
        r.stop(at: 400)
        #expect(r.td.lane.regions == before)
        #expect(r.hint == r.s.midiLimitReached)
    }
}

// v1.20.98+ (Stephan 25.11.): Taste R für MIDI-Spuren, Keyboard folgt Ausgangswahl und Laden.
@MainActor @Suite(.serialized) struct MIDIHeaderAndKeysTests {

    @Test func recordKeyArmsFocusedMIDITrack() throws {
        let engine = SequencerEngine()
        let midi = try #require(engine.addTrack(kind: .midi).first { $0.pattern === engine.currentPattern }?.track)
        let step = try #require(engine.currentPattern.tracks.first { $0.lane.kind == .step })
        engine.stepSelection.laneFocus.set(midi.id)
        engine.toggleRecordingForFocus()
        #expect(engine.midiRecorder.armedTrackID == midi.id)
        engine.toggleRecordingForFocus()
        #expect(engine.midiRecorder.armedTrackID == nil)
        engine.stepSelection.laneFocus.set(step.id)
        engine.toggleRecordingForFocus()
        #expect(engine.midiRecorder.armedTrackID == nil, "Step-Spur im Fokus: keine MIDI-Aufnahme")
    }

    @Test func choosingAnOutputFocusesTheTrackForTheKeyboard() throws {
        let engine = SequencerEngine()
        let td = try #require(engine.addTrack(kind: .midi).first { $0.pattern === engine.currentPattern }?.track)
        let other = try #require(engine.currentPattern.tracks.first { $0 !== td })
        engine.stepSelection.laneFocus.set(other.id)
        let ch = try #require(engine.setOutputToNewChannel(of: td, name: "Synth"))
        #expect(engine.stepSelection.laneFocus.trackID == td.id)
        let route = engine.rack.route(for: ch)
        #expect(route >= 0)
        #expect(engine.liveKeys.currentTarget == route, "Keyboard spielt sofort den neuen Kanal")
    }

    @Test func routingChangeWhileStoppedRefreshesKeyboardTarget() throws {
        let engine = SequencerEngine()
        let td = try #require(engine.addTrack(kind: .midi).first { $0.pattern === engine.currentPattern }?.track)
        let ch = try #require(engine.setOutputToNewChannel(of: td, name: "Synth"))
        engine.liveKeys.setTarget(-1)                 // Stand vor dem Laden des Instruments
        #expect(!engine.isPlaying)
        engine.rack.onRoutingChange?()
        #expect(engine.liveKeys.currentTarget == engine.rack.route(for: ch))
    }
}
