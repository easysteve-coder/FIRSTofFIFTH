import Testing
import Foundation
import CoreMIDI
@testable import VintageSequencer

// v1.20.220 — Etappe 5: lineare MIDI-Spuren. Regionen an fester Lage im Stück; der Tick spielt sie am Song-Puls.

private final class NoteLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [(note: UInt8, ch: UInt8, ts: MIDITimeStamp)] = []
    func add(_ n: UInt8, _ ch: UInt8, _ ts: MIDITimeStamp) { lock.lock(); items.append((n, ch, ts)); lock.unlock() }
    var all: [(note: UInt8, ch: UInt8, ts: MIDITimeStamp)] { lock.lock(); defer { lock.unlock() }; return items }
}

private let gap: UInt64 = 20_000_000

/// Song mit einem 4-Takt-Abschnitt (Pattern A ohne Noten) und einer linearen Spur auf externem MIDI Kanal 3:
/// Region ab Takt 2 mit einem Ton 72 am Regionsanfang.
@MainActor private func engineWithLinearNote() -> (SequencerEngine, NoteLog, TrackData) {
    let engine = SequencerEngine()
    for t in engine.patterns[0].tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } }
    engine.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 4)], enabled: true, loops: true))
    let t = LinearMIDIState.makeTrack(name: "Lead")
    t.output = .midi; t.midiChannel = 3
    t.lane.regions = [MIDIRegion(name: "R", start: 3840, length: 3840,
                                 notes: [MIDINote(start: 0, length: 480, pitch: 72, velocity: 100)])]
    engine.replaceLinearMIDI([t])
    let log = NoteLog()
    engine.midi._testSendObserver = { b0, b1, b2, _, ts in
        if b0 & 0xF0 == 0x90, b2 > 0 { log.add(b1, b0 & 0x0F, ts) }
    }
    return (engine, log, t)
}

/// Aufnahme-Rig: Song 4 Takte, lineare Spur, EXT-Ticks direkt, Keyboard über den Ring (Host = Lage ab Sitzungsbeginn).
@MainActor private final class LinearRec {
    let e = SequencerEngine()
    let t = LinearMIDIState.makeTrack(name: "Rec")
    let um: DocumentUndoManager
    let g = HostTime.nanosToMachTime(UInt64(60.0 / (120.0 * 24.0) * 1_000_000_000))
    let t0 = mach_absolute_time() + 1_000_000_000
    var pulse = 0
    var clock: Int?
    init(cycle: SongCycle? = nil, punch: Bool = false) {
        for tr in e.patterns[0].tracks { for i in tr.lane.steps.indices { tr.lane.steps[i].isActive = false } }
        var song = Song(scenes: [SongScene(pattern: 0, bars: 4)], enabled: true, loops: true)
        song.cycle = cycle
        e.replaceSong(song)
        e.songState.punch = punch
        t.output = .midi
        e.replaceLinearMIDI([t])
        e.setBPM(120)
        um = e.documentUndo
        um.groupsByEvent = false
        e.undoManager = um
        e.midiRecorder._now = { [weak self] in self.map { $0.host($0.clock ?? $0.pulse * 40) } ?? mach_absolute_time() }
        e.setClockMode(.external)
        e.play()
        e.midiRecorder.toggle(t.id, actionName: "Rec", regionName: "Take")
        tick(2)
    }
    func host(_ ticks: Int) -> UInt64 { t0 &+ UInt64(Double(ticks) / 40.0 * Double(g)) }
    func tick(_ n: Int) { for _ in 0..<n { e._rt3aDriveOneExternalTick(at: t0 + UInt64(pulse) * g); pulse += 1 } }
    func key(_ on: Bool, _ note: UInt8, at ticks: Int) {
        e.liveKeys.recordRing.push(on: on, note: note, velocity: on ? 100 : 0, host: host(ticks))
    }
    func advance(to ticks: Int) {
        while pulse * 40 <= ticks + 80 { tick(1) }
        um.beginUndoGrouping(); e.midiRecorder.poll(); um.endUndoGrouping()
    }
    func stop() {
        e._stopClock = host(pulse * 40)
        um.beginUndoGrouping(); e.stop(); um.endUndoGrouping()
        e._stopClock = nil
        clock = pulse * 40 + 200
        um.beginUndoGrouping(); e.midiRecorder.poll(); um.endUndoGrouping()
    }
    var notes: [(Int, Int, Int)] {
        t.lane.regions.flatMap { r in r.notes.map { (r.start + $0.start, $0.length, $0.pitch) } }.sorted { $0.0 < $1.0 }
    }
}


@Suite(.serialized) struct LinearMIDITests {

    @MainActor @Test func linearRegionPlaysAtItsSongPosition() {
        let (engine, log, _) = engineWithLinearNote()
        engine.setClockMode(.external)
        engine.play()
        defer { engine.stop() }
        let t0 = mach_absolute_time() + 5_000_000_000
        for p in 0..<(4 * 96 + 100) { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        let hits = log.all.filter { $0.note == 72 }
        // Takt 2 = Puls 96; Song läuft rundum (4 Takte) → wieder bei 96 + 384.
        #expect(hits.map { Int(($0.ts - t0) / gap) } == [96, 480], "\(hits)")
        #expect(hits.allSatisfy { $0.ch == 2 })
    }

    @MainActor @Test func startPositionInsideTheSongStartsAtTheRightPlace() {
        let (engine, log, _) = engineWithLinearNote()
        engine.songState.startBar = 1
        engine.setClockMode(.external)
        engine.play()
        defer { engine.stop(); engine.songState.startBar = 0 }
        let t0 = mach_absolute_time() + 5_000_000_000
        for p in 0..<20 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        #expect(log.all.filter { $0.note == 72 }.map { Int(($0.ts - t0) / gap) } == [0])
    }

    @MainActor @Test func mutedOrSongOffStaysSilent() {
        let (engine, log, t) = engineWithLinearNote()
        t.isMuted = true
        engine.setClockMode(.external)
        engine.play()
        let t0 = mach_absolute_time() + 5_000_000_000
        for p in 0..<120 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        engine.stop()
        #expect(log.all.filter { $0.note == 72 }.isEmpty)
    }

    @MainActor @Test func fileKeepsPositionsBeyondSixtyFourBars() throws {
        let t = LinearMIDIState.makeTrack(name: "Lang")
        let far = 200 * 3840
        t.lane.regions = [MIDIRegion(name: "R", start: far, length: 100 * 3840,
                                     notes: [MIDINote(start: 90 * 3840, length: 240, pitch: 60, velocity: 90)])]
        let data = try JSONEncoder().encode([t])
        let back = try JSONDecoder().decode([TrackData].self, from: data)
        #expect(back[0].lane.isLinear)
        #expect(back[0].lane.regions[0].start == far)
        #expect(back[0].lane.regions[0].notes[0].start == 90 * 3840)
        // Eine Schleifenspur klemmt weiter auf 64 Takte.
        let loopLane = TrackData(name: "L", lane: LaneData(kind: .midi))
        loopLane.lane.regions = t.lane.regions
        let l2 = try JSONDecoder().decode(TrackData.self, from: try JSONEncoder().encode(loopLane))
        #expect(l2.lane.regions[0].start == MIDITime.maxLoopTicks)
    }

    @MainActor @Test func projectFileCarriesLinearTracks() throws {
        let (engine, _, _) = engineWithLinearNote()
        let data = try #require(engine.saveData())
        let e2 = SequencerEngine()
        #expect(e2.loadData(data))
        #expect(e2.linearMIDI.tracks.count == 1)
        #expect(e2.linearMIDI.tracks[0].lane.regions.first?.start == 3840)
        #expect(e2.linearMIDI.tracks[0].midiChannel == 3)
    }

    @MainActor @Test func addAndRemoveAreUndoable() {
        let engine = SequencerEngine()
        let um = UndoManager()
        um.groupsByEvent = false
        engine.undoManager = um
        um.beginUndoGrouping()
        let t = engine.addLinearMIDITrackUndoable(actionName: "add")
        um.endUndoGrouping()
        #expect(engine.linearMIDI.tracks.count == 1)
        um.undo()
        #expect(engine.linearMIDI.tracks.isEmpty)
        um.redo()
        #expect(engine.linearMIDI.tracks.first === t)
    }

    @MainActor @Test func exportsCarryTheLinearNotes() {
        let (engine, _, _) = engineWithLinearNote()
        let x = engine.dawProject(title: "T")
        let notes = x.tracks.flatMap(\.notes).filter { $0.pitch == 72 }
        #expect(notes.map(\.tick) == [3840], "\(notes)")
        #expect(notes.first?.channel == 3)
    }

    /// R11a-02: Änderung im Stillstand gilt schon für Puls 0 eines Master-Starts.
    @MainActor @Test func changeWhileArmedReachesTheMasterStart() {
        let (engine, log, t) = engineWithLinearNote()
        engine.setClockMode(.external)
        let moved = [MIDIRegion(name: "R", start: 0, length: 3840,
                                notes: [MIDINote(start: 0, length: 480, pitch: 74, velocity: 100)])]
        ModelWriter().apply(.setRegions(trackID: t.id, old: t.lane.regions, new: moved, actionName: "x"), to: t, undoManager: nil)
        engine._receive(.start)
        defer { engine.stop() }
        let t0 = mach_absolute_time() + 5_000_000_000
        for p in 0..<10 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        #expect(log.all.map(\.note).contains(74), "\(log.all)")
        #expect(!log.all.map(\.note).contains(72))
    }

    /// R11a-03: Solo einer linearen Spur ohne Song-Lauf lässt das Pattern hörbar.
    @MainActor @Test func linearSoloWithoutSongKeepsThePatternAudible() {
        let (engine, log, t) = engineWithLinearNote()
        var song = engine.song; song.enabled = false; engine.replaceSong(song)
        let lane = engine.patterns[0].tracks[0].lane
        lane.steps[0].isActive = true; lane.steps[0].notes = [60]; lane.steps[0].probability = 1
        t.isSolo = true
        engine.setClockMode(.external)
        engine.play()
        defer { engine.stop() }
        let t0 = mach_absolute_time() + 5_000_000_000
        for p in 0..<10 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        #expect(log.all.map(\.note).contains(60))
    }

    /// R11a-06/07: Solo nur in einem Abschnitt, lineare Note vor dem Pattern-Anschlag desselben Pulses.
    @MainActor @Test func exportFollowsSectionSoloAndLinearFirst() {
        let (engine, _, t) = engineWithLinearNote()
        engine.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 1, bars: 1)], enabled: true, loops: true))
        engine.patterns[0].tracks[0].isSolo = true          // Abschnitt 1 hat Solo, Abschnitt 2 nicht
        t.lane.regions = [MIDIRegion(name: "R", start: 0, length: 7680,
                                     notes: [MIDINote(start: 0, length: 240, pitch: 72, velocity: 100),
                                             MIDINote(start: 3840, length: 240, pitch: 73, velocity: 100)])]
        let notes = engine.dawProject(title: "T").tracks.flatMap(\.notes)
        #expect(!notes.contains { $0.pitch == 72 })
        #expect(notes.contains { $0.pitch == 73 && $0.tick == 3840 })
    }

    /// Etappe 5b: Aufnahme vom Keyboard auf die lineare Spur landet an der Lage im Stück (Start bei Takt 2).
    @MainActor @Test func recordingLandsAtTheSongPosition() throws {
        let e = SequencerEngine()
        for t in e.patterns[0].tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } }
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 4)], enabled: true, loops: true))
        let t = LinearMIDIState.makeTrack(name: "Rec")
        t.output = .midi
        e.replaceLinearMIDI([t])
        e.setBPM(120)
        let um = e.documentUndo
        um.groupsByEvent = false
        e.undoManager = um
        let rec = e.midiRecorder
        let g = HostTime.nanosToMachTime(UInt64(60.0 / (120.0 * 24.0) * 1_000_000_000))
        let t0 = mach_absolute_time() + 1_000_000_000
        var pulse = 0
        var clock: Int?
        func host(_ ticks: Int) -> UInt64 { t0 &+ UInt64(Double(ticks) / 40.0 * Double(g)) }
        rec._now = { host(clock ?? pulse * 40) }
        e.songState.startBar = 1
        defer { e.songState.startBar = 0 }
        e.setClockMode(.external)
        e.play()
        rec.toggle(t.id, actionName: "Rec", regionName: "Take")
        func tick(_ n: Int) { for _ in 0..<n { e._rt3aDriveOneExternalTick(at: t0 + UInt64(pulse) * g); pulse += 1 } }
        tick(2)
        e.liveKeys.recordRing.push(on: true, note: 64, velocity: 100, host: host(960))
        e.liveKeys.recordRing.push(on: false, note: 64, velocity: 0, host: host(1440))
        while pulse * 40 <= 1440 + 80 { tick(1) }
        um.beginUndoGrouping(); rec.poll(); um.endUndoGrouping()
        e._stopClock = host(pulse * 40)
        um.beginUndoGrouping(); e.stop(); um.endUndoGrouping()
        e._stopClock = nil
        clock = pulse * 40 + 200
        um.beginUndoGrouping(); rec.poll(); um.endUndoGrouping()
        let notes = t.lane.regions.flatMap { r in r.notes.map { (r.start + $0.start, $0.length, $0.pitch) } }
        #expect(notes.count == 1, "\(notes)")
        #expect(notes.first?.0 == 3840 + 960, "\(notes)")
        #expect(notes.first?.2 == 64)
        #expect((notes.first?.1 ?? 0) >= 470 && (notes.first?.1 ?? 0) <= 490, "\(notes)")
    }

    /// R11c-03: über den Taktstrich gehaltene Note — die Region reicht bis zu ihrem Ende, die Note klingt voll.
    @MainActor @Test func heldNoteAcrossTheBarLineKeepsItsLength() {
        let r = LinearRec()
        r.key(true, 60, at: 6720); r.key(false, 60, at: 8640)
        r.advance(to: 8640)
        r.stop()
        #expect(r.notes.count == 1, "\(r.notes)")
        #expect(r.notes.first?.0 == 6720)
        #expect(abs((r.notes.first?.1 ?? 0) - 1920) <= 10, "\(r.notes)")
        let region = r.t.lane.regions.first
        #expect((region?.end ?? 0) >= 8640, "\(String(describing: region))")
        let snap = r.e.linearMIDISnapshots(freezeAware: false).first
        let ev = snap?.events.first { $0.pitch == 60 }
        #expect((ev?.durationPulses ?? 0) * Double(MIDITime.ticksPerPulse) >= 1900, "\(String(describing: ev))")
    }

    /// R11c-05: Sprung auf den ohnehin nächsten Takt beginnt einen eigenen Take (eigene Region, eigener Undo-Schritt).
    @MainActor @Test func jumpToTheNextBarStartsANewTake() {
        let r = LinearRec()
        r.e._locateSong(bar: 1, atPulse: 96)
        r.key(true, 60, at: 480); r.key(false, 60, at: 720)
        r.key(true, 62, at: 3840 + 480); r.key(false, 62, at: 3840 + 720)
        r.advance(to: 3840 + 720)
        r.stop()
        #expect(r.notes.map(\.0) == [480, 4320], "\(r.notes)")
        #expect(r.t.lane.regions.count == 2, "\(r.t.lane.regions)")
        // Zwei Takes, je ein Undo-Schritt; Wiederholen bringt zuerst nur den ersten zurück (R11d-01).
        func undoStep() { while r.um.canUndo, r.um.undoActionName.isEmpty { r.um.undo() }; r.um.undo() }
        undoStep(); undoStep()
        #expect(r.notes.isEmpty, "\(r.notes)")
        r.um.redo()
        while r.notes.isEmpty, r.um.canRedo { r.um.redo() }
        #expect(r.notes.map(\.0) == [480], "\(r.notes)")
    }

    /// R11c-06: Solo einer stummen linearen Spur filtert im Export wie live die übrigen Quellen.
    @MainActor @Test func mutedSoloFiltersTheExportLikeLive() {
        let (engine, _, t) = engineWithLinearNote()
        let lane = engine.patterns[0].tracks[0].lane
        lane.steps[0].isActive = true; lane.steps[0].notes = [60]; lane.steps[0].probability = 1
        t.isSolo = true; t.isMuted = true
        let notes = engine.dawProject(title: "T").tracks.flatMap(\.notes)
        #expect(!notes.contains { $0.pitch == 60 }, "\(notes)")
        #expect(!notes.contains { $0.pitch == 72 })
    }

    /// Clip ausrollen: die Noten des Clips im Abschnitt landen als Region einer linearen Spur an derselben Lage, die Zeile
    /// wird dort leer; ein Undo-Schritt nimmt alles zurück.
    @MainActor @Test func rollOutWritesTheClipAsALinearRegion() {
        let e = SequencerEngine()
        let um = e.documentUndo
        um.groupsByEvent = false
        e.undoManager = um
        let src = e.patterns[0].tracks[0]
        for i in src.lane.steps.indices { src.lane.steps[i].isActive = false }
        for t in e.patterns[0].tracks.dropFirst() { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } }
        src.lane.steps[0].isActive = true; src.lane.steps[0].notes = [60]; src.lane.steps[0].probability = 1
        src.isMuted = true                                   // Ausrollen hört auf Stumm nicht
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 0, bars: 2)], enabled: true, loops: true))
        let ppb = e.patterns[0].timeSignature.pulsesPerBar * MIDITime.ticksPerPulse
        let t = e.rollOutClip(row: src.row, scene: 1, actionName: "Roll")
        #expect(t != nil)
        #expect(e.linearMIDI.tracks.count == 1)
        let r = e.linearMIDI.tracks.first?.lane.regions.first
        #expect(r?.start == ppb)
        #expect(r?.length == 2 * ppb)
        let starts = (r?.notes ?? []).filter { $0.pitch == 60 }.map(\.start)
        #expect(starts.count == 2 && starts.first == 0, "\(starts)")
        #expect(e.song.scenes[1].cell(for: src.row)?.pattern == -1)
        #expect(e.song.scenes[0].cell(for: src.row) == nil)
        um.undo()
        #expect(e.linearMIDI.tracks.isEmpty)
        #expect(e.song.scenes[1].cell(for: src.row) == nil)
    }

    /// Region als Zyklus (v1.20.231): die Region wird zur Pattern-MIDI-Spur, spielt nur in ihrem Abschnitt als Schleife,
    /// verlässt die lineare Spur; ein Undo-Schritt. Rundlauf über Ausrollen: dieselben Töne an derselben Stelle.
    @MainActor @Test func regionBecomesACycleInItsSection() {
        let e = SequencerEngine()
        let um = e.documentUndo
        um.groupsByEvent = false
        e.undoManager = um
        let src = e.patterns[0].tracks[0]
        for t in e.patterns[0].tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } }
        src.lane.steps[0].isActive = true; src.lane.steps[0].notes = [60]; src.lane.steps[0].probability = 1
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 0, bars: 2)], enabled: true, loops: true))
        let ppb = e.patterns[0].timeSignature.pulsesPerBar * MIDITime.ticksPerPulse
        let lin = e.rollOutClip(row: src.row, scene: 1, actionName: "Roll")!
        let region = lin.lane.regions[0]
        let rows = e.patterns[0].tracks.count
        // Region nicht am Abschnittsanfang: abgewiesen, nichts geändert.
        var moved = region; moved.start += 4 * MIDITime.ticksPerSixteenth
        lin.lane.regions = [moved]
        #expect(e.regionToCycle(track: lin.id, region: moved.id, actionName: "C") == nil)
        #expect(e.patterns[0].tracks.count == rows)
        lin.lane.regions = [region]
        let row = e.regionToCycle(track: lin.id, region: region.id, actionName: "C")
        #expect(row != nil)
        #expect(lin.lane.regions.isEmpty)
        let cyc = e.patterns[0].tracks.first { $0.row == row }
        #expect(cyc?.lane.kind == .midi)
        #expect(cyc?.lane.regions.first?.start == 0)
        #expect(cyc?.lane.midiLoopTicks == 2 * ppb)
        #expect(cyc?.name == lin.name && cyc?.output == lin.output)
        #expect(e.song.scenes[1].cell(for: row!)?.pattern == 0)
        #expect(e.song.scenes[0].cell(for: row!)?.pattern == -1)
        // Gerendert wie vorher: der Ton im zweiten Abschnitt am Taktanfang beider Takte.
        let x = e.logicRenderJob()()
        let ticks = x.lanes.filter { $0.row == row }.flatMap(\.notes).filter { $0.pitch == 60 }.map(\.tick).sorted()
        #expect(ticks == [ppb, 2 * ppb], "\(ticks)")
        um.undo()
        #expect(e.patterns[0].tracks.count == rows)
        #expect(lin.lane.regions.count == 1)
        #expect(e.song.scenes[1].cell(for: row!) == nil)
    }

    /// Nach Codex 15: Region über den Abschnitt hinaus abgewiesen; Stumm übernommen; Zelle „Ab Clip“; Redo.
    @MainActor @Test func regionToCycleAfterReview15() {
        let e = SequencerEngine()
        let um = e.documentUndo
        um.groupsByEvent = false
        e.undoManager = um
        let src = e.patterns[0].tracks[0]
        for t in e.patterns[0].tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } }
        src.lane.steps[0].isActive = true; src.lane.steps[0].notes = [60]; src.lane.steps[0].probability = 1
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 0, bars: 2)], enabled: true, loops: true))
        let ppb = e.patterns[0].timeSignature.pulsesPerBar * MIDITime.ticksPerPulse
        let lin = e.rollOutClip(row: src.row, scene: 1, actionName: "Roll")!
        let region = lin.lane.regions[0]
        let rows = e.patterns[0].tracks.count
        // Über den Abschnitt hinaus: abgewiesen, nichts geändert.
        var long = region; long.length += ppb
        lin.lane.regions = [long]
        #expect(e.regionToCycle(track: lin.id, region: long.id, actionName: "C") == nil)
        #expect(e.patterns[0].tracks.count == rows && lin.lane.regions.count == 1)
        lin.lane.regions = [region]
        lin.isMuted = true
        let row = e.regionToCycle(track: lin.id, region: region.id, actionName: "C")
        let cyc = e.patterns[0].tracks.first { $0.row == row }
        #expect(cyc?.isMuted == true)
        #expect(e.song.scenes[1].cell(for: row!)?.phase == .clip)
        um.undo()
        #expect(e.patterns[0].tracks.count == rows && lin.lane.regions.count == 1)
        um.redo()
        #expect(e.patterns[0].tracks.contains { $0.row == row } && lin.lane.regions.isEmpty)
        um.undo()
    }

    /// Nach Codex 15: Quantisieren schiebt keine Note hinter das Regionsende; Taktraster bei leerem Song 4/4.
    @MainActor @Test func pianoRollAfterReview15() {
        let e = SequencerEngine()
        let src = e.patterns[0].tracks[0]
        for t in e.patterns[0].tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } }
        src.lane.steps[0].isActive = true; src.lane.steps[0].notes = [60]; src.lane.steps[0].probability = 1
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 0, bars: 2)], enabled: true, loops: true))
        let lin = e.rollOutClip(row: src.row, scene: 1, actionName: "Roll")!
        // Quantisieren am Regionsende (R15-08): Region 3600 Ticks, Note bei 3500, Raster 1/4 → 2880 statt 3840.
        var short = lin.lane.regions[0]
        short.length = 3600
        short.notes = [MIDINote(start: 3500, length: 50, pitch: 64, velocity: 100)]
        lin.lane.regions = [short]
        let model = PianoRollModel(track: lin, regionID: short.id, engine: e)
        model.snap = .quarter
        model.quantize()
        #expect(lin.lane.regions[0].notes.map(\.start) == [2880])
        // Leerer Song: 4/4 wie das Arrangement (R15-10), auch wenn das gewählte Pattern 3/4 hat.
        e.replaceSong(Song(scenes: [], enabled: true, loops: true))
        e.patterns[e.currentPatternIndex].timeSignature = TimeSignature(numerator: 3, denominator: 4)
        #expect(model.meter.segments == [TickMeter(uniform: .common).segments[0]])
    }

    /// Transponieren mit zwei Klicks: ohne Markierung alle Steps samt festem Ton, ein Undo-Schritt.
    @MainActor @Test func transposeAllStepsIsOneUndoStep() {
        let e = SequencerEngine()
        let um = e.documentUndo
        um.groupsByEvent = false
        e.undoManager = um
        let t = e.patterns[0].tracks.first { $0.lane.kind == .step }!
        t.lane.steps[0].notes = [60, 64]; t.lane.steps[1].notes = [120]
        t.lane.fixedNotes = [48]
        e.transposeSteps(t, indices: nil, by: 12, actionName: "T")
        #expect(t.lane.steps[0].notes == [72, 76])
        #expect(t.lane.steps[1].notes == [127])
        #expect(t.lane.fixedNotes == [60])
        e.transposeSteps(t, indices: [0], by: -1, actionName: "T")
        #expect(t.lane.steps[0].notes == [71, 75])
        #expect(t.lane.fixedNotes == [60])
        um.undo()
        #expect(t.lane.steps[0].notes == [72, 76])
        um.undo()
        #expect(t.lane.steps[0].notes == [60, 64])
        #expect(t.lane.fixedNotes == [48])
    }
}

extension LinearMIDITests {
    @MainActor @Test func punchClipsHeldNotesAndRejectsBothSides() throws {
        let r = LinearRec(cycle: SongCycle(startBar: 1, endBar: 2, enabled: false), punch: true)
        r.key(true, 59, at: 3800)
        r.key(true, 60, at: 3840)
        r.key(false, 59, at: 4000)
        r.key(true, 61, at: 7680)
        r.key(false, 60, at: 7800)
        r.key(false, 61, at: 8000)
        r.advance(to: 8100)
        r.stop()
        #expect(r.notes.map(\.2) == [60])
        #expect(r.notes.first?.0 == 3840)
        #expect(r.notes.first?.1 == 3840)
    }

    @MainActor @Test func cycleReplacesNotesAndUndoRestoresAlternatives() throws {
        let r = LinearRec(cycle: SongCycle(startBar: 0, endBar: 1, enabled: true))
        for i in 0..<3 {
            let at = i * 3840 + 480
            r.key(true, UInt8(60 + i), at: at)
            r.key(false, UInt8(60 + i), at: at + 240)
            r.advance(to: at + 400)
        }
        r.stop()
        #expect(r.t.lane.regions.count == 1)
        let region = try #require(r.t.lane.regions.first)
        #expect(region.takes?.selected == 2)
        #expect(r.notes.map(\.2) == [62])
        let target = RegionTarget(track: r.t.id, id: region.id, kind: .midi)
        func change(_ i: Int?) {
            r.um.beginUndoGrouping()
            r.e.changeTake(target, index: i, actionName: "Take")
            r.um.endUndoGrouping()
        }
        change(1)
        #expect(r.notes.map(\.2) == [61])
        let manager = PresetManager()
        let data = try #require(manager.encode(bpm: 120, swing: 50, patterns: [], linearMIDI: [r.t]))
        guard case .modern(let saved) = try manager.decode(data).get() else {
            Issue.record("Expected a project with linear MIDI")
            return
        }
        let loaded = try #require(saved.linearMIDI?.first?.lane)
        #expect(loaded.regions.first?.takes?.selected == 1)
        #expect(loaded.midiEvents().events.map(\.pitch) == [61])
        loaded.regions[0].choosePass(0)
        #expect(loaded.midiEvents().events.map(\.pitch) == [60])
        change(nil)
        #expect(r.t.lane.regions.first?.takes == nil)
        r.um.undo()
        #expect(r.t.lane.regions.first?.takes?.count == 3)
        r.um.undo()
        #expect(r.notes.map(\.2) == [62])
        r.um.redo()
        #expect(r.notes.map(\.2) == [61])
    }
}

extension LinearMIDITests {
    @Test func invalidAlternativesAreRejectedAndSingleTakesStayCompatible() throws {
        let r = MIDIRegion(name: "M", start: 0, length: 3840)
        let data = try JSONEncoder().encode(r)
        let plain = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(plain["takes"] == nil)
        var nested = plain
        nested["takes"] = ["selected": 0, "others": [plain]]
        var bad = plain
        bad["notes"] = [[0, 40, 128, 100]]
        let failures: [Any] = [NSNull(), ["selected": 2, "others": [plain]],
                               ["selected": 0, "others": [nested]], ["selected": 1, "others": [bad]],
                               ["selected": 0, "others": []]]
        for value in failures {
            var object = plain
            object["takes"] = value
            let bytes = try JSONSerialization.data(withJSONObject: object)
            #expect(throws: DecodingError.self) { try JSONDecoder().decode(MIDIRegion.self, from: bytes) }
        }
        let audio = AudioRegionRef(file: "x", start: 0, length: 10, sampleRate: 48_000)
        let raw = try JSONEncoder().encode(audio)
        var a = try #require(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        var broken = a
        broken["length"] = -1
        a["takes"] = ["selected": 0, "others": [broken]]
        let bytes = try JSONSerialization.data(withJSONObject: ["regions": [a]])
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(LinearAudioSettings.self, from: bytes) }
    }
}

extension LinearMIDITests {
    @MainActor @Test func completeSilentPassReplacesButPartialSilenceDoesNot() throws {
        let r = LinearRec(cycle: SongCycle(startBar: 0, endBar: 1, enabled: true), punch: true)
        r.key(true, 64, at: 240)
        r.key(false, 64, at: 480)
        r.advance(to: 4200)
        r.advance(to: 8100)
        r.stop()
        let region = try #require(r.t.lane.regions.first)
        #expect(region.notes.isEmpty)
        #expect(region.takes?.count == 2)
        #expect(region.takes?.others.first?.notes.first?.pitch == 64)
        #expect(r.e.splitLinearMIDIRegions(r.t.id, regions: [region.id], atPulse: 48).isEmpty)
        #expect(r.t.lane.regions == [region])
    }
}
