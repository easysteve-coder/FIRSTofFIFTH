import Testing
import Foundation
import CoreMIDI
@testable import VintageSequencer

// v1.20.388 — Zeitachse Z1a: rein lineare Projekte und linearer Inhalt hinter den Abschnitten spielen; im stillen
// Nachlauf klingt kein Pattern.

private final class NoteLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [(note: UInt8, ts: MIDITimeStamp)] = []
    func add(_ n: UInt8, _ ts: MIDITimeStamp) { lock.lock(); items.append((n, ts)); lock.unlock() }
    var all: [(note: UInt8, ts: MIDITimeStamp)] { lock.lock(); defer { lock.unlock() }; return items }
}

private let gap: UInt64 = 20_000_000

/// Pattern A: nur Spur 1 mit Note 60 auf Step 1 (einmal je Takt). Lineare Spur auf externem MIDI mit Note 72 am Anfang
/// einer Region ab `startBar` über `bars` Takte (4/4).
@MainActor private func rig(song: Song, regionBar: Int?, bars: Int = 1) -> (SequencerEngine, NoteLog) {
    let engine = SequencerEngine()
    for p in engine.patterns.indices {
        for t in engine.patterns[p].tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } }
    }
    let lane = engine.patterns[0].tracks[0].lane
    lane.stepCount = 16
    lane.steps[0].isActive = true
    lane.steps[0].notes = [60]
    lane.steps[0].probability = 1.0
    engine.replaceSong(song)
    if let bar = regionBar {
        let t = LinearMIDIState.makeTrack(name: "Lead")
        t.output = .midi; t.midiChannel = 3
        t.lane.regions = [MIDIRegion(name: "R", start: bar * 3840, length: bars * 3840,
                                     notes: [MIDINote(start: 0, length: 480, pitch: 72, velocity: 100)])]
        engine.replaceLinearMIDI([t])
    }
    let log = NoteLog()
    engine.midi._testSendObserver = { b0, b1, b2, _, ts in
        if b0 & 0xF0 == 0x90, b2 > 0 { log.add(b1, ts) }
    }
    return (engine, log)
}

@MainActor private func drive(_ engine: SequencerEngine, _ log: NoteLog, pulses: Int) -> [(note: Int, pulse: Int)] {
    engine.setClockMode(.external)
    engine.play()
    defer { engine.stop() }
    let t0 = mach_absolute_time() + 5_000_000_000
    for p in 0..<pulses {
        engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap)
        if p % 48 == 47 { engine.publishSnapshot() }           // Main zieht zwischendurch nach
    }
    return log.all.map { (Int($0.note), Int(($0.ts - t0) / gap)) }
}

@Suite(.serialized) struct TimelineTailTests {

    // MARK: Modell

    @Test func tailReachesTheBarAfterTheContent() {
        let s = Song(scenes: [SongScene(pattern: 0, bars: 1)], enabled: true)
        let t = s.withTail(contentEnd: 96 + 97, scenesEnd: 96, meter: .common)
        #expect(t.scenes.count == 2)
        #expect(t.scenes[1].isSilent && t.scenes[1].bars == 2 && t.scenes[1].meter == .common)
        #expect(t.loops, "mit Abschnitten bleibt deren Schleife")
        #expect(s.withTail(contentEnd: 96, scenesEnd: 96, meter: .common) == s, "Inhalt innerhalb: kein Nachlauf")
        #expect(t.withoutSilent == s)
        // Ohne Abschnitte: einmal durch, wie in Logic.
        let lin = Song(enabled: true).withTail(contentEnd: 10, scenesEnd: 0, meter: .common)
        #expect(lin.scenes.count == 1 && !lin.loops)
        // Song aus (Pattern-Schleife): keine Zeitachse.
        #expect(Song(enabled: false).withTail(contentEnd: 500, scenesEnd: 0, meter: .common).scenes.isEmpty)
    }

    // MARK: Wiedergabe

    /// Nur eine lineare Spur, kein Abschnitt: die Region spielt an ihrer Lage, kein Pattern klingt, das Stück endet.
    @MainActor @Test func pureLinearProjectPlaysItsRegionAndNoPattern() {
        let (engine, log) = rig(song: Song(enabled: true), regionBar: 1)
        let ps = engine.playSong
        #expect(ps.scenes.count == 1 && ps.scenes[0].isSilent && ps.scenes[0].bars == 2 && !ps.loops)
        let notes = drive(engine, log, pulses: 400)
        #expect(notes.map(\.note) == [72], "\(notes)")
        #expect(notes.map(\.pulse) == [96])
        #expect(engine.song.scenes.isEmpty, "das Modell bekommt keinen Abschnitt")
    }

    /// Linearer Inhalt hinter dem letzten Abschnitt: er spielt, A schweigt im Nachlauf (kein Rückfall auf das Pattern).
    @MainActor @Test func contentAfterTheSectionsPlaysInSilence() {
        let (engine, log) = rig(song: Song(scenes: [SongScene(pattern: 0, bars: 1)], enabled: true, loops: false), regionBar: 2)
        let notes = drive(engine, log, pulses: 400)
        #expect(notes.map(\.note) == [60, 72], "\(notes)")
        #expect(notes.map(\.pulse) == [0, 192])
    }

    /// Mit Schleife läuft das Stück durch den Nachlauf zurück an den Anfang: der stille Abschnitt verschmilzt nie mit
    /// dem ersten (gleiche Taktart, gleiches Tempo, keine Zeilen).
    @MainActor @Test func loopRunsThroughTheTailBackToTheFirstSection() {
        let (engine, log) = rig(song: Song(scenes: [SongScene(pattern: 0, bars: 1)], enabled: true, loops: true), regionBar: 1)
        let notes = drive(engine, log, pulses: 384)
        #expect(notes.map(\.pulse) == [0, 96, 192, 288], "\(notes)")
        #expect(notes.map(\.note) == [60, 72, 60, 72])
    }

    /// Leeres Arrangement ohne lineare Spur: Pattern-Schleife mit Hinweis wie bisher (Entscheid Stephan 14.12.2026).
    @MainActor @Test func emptyArrangementKeepsThePatternLoop() {
        let (engine, log) = rig(song: Song(enabled: true), regionBar: nil)
        #expect(engine.playSong.scenes.isEmpty)
        let notes = drive(engine, log, pulses: 200)
        #expect(notes.map(\.note) == [60, 60, 60], "\(notes)")
    }

    /// Pattern-Schleife (Editor-Fokus) bleibt unberührt: A spielt, die lineare Spur nicht.
    @MainActor @Test func patternLoopIgnoresTheTimeline() {
        let (engine, log) = rig(song: Song(enabled: false), regionBar: 0)
        let notes = drive(engine, log, pulses: 200)
        #expect(notes.map(\.note) == [60, 60, 60], "\(notes)")
    }

    /// Positionieren in den Nachlauf: Start dort spielt die Region, ohne Pattern.
    @MainActor @Test func startInsideTheTail() {
        let (engine, log) = rig(song: Song(scenes: [SongScene(pattern: 0, bars: 1)], enabled: true, loops: false),
                                regionBar: 2, bars: 2)
        engine.locateSong(bar: 2)
        defer { engine.songState.startBar = 0 }
        let notes = drive(engine, log, pulses: 100)
        #expect(notes.map(\.note) == [72], "\(notes)")
        #expect(notes.map(\.pulse) == [0])
    }

    // MARK: Nachbesserung Codex 109

    /// Ohne Abschnitte zählt auch sehr kurzes Audio (keine Rundungstoleranz am Ursprung).
    @Test func tinyContentWithoutSectionsIsATimeline() {
        let s = Song(enabled: true).withTail(contentEnd: 0.02, scenesEnd: 0, meter: .common)
        #expect(s.scenes.count == 1 && s.scenes[0].isSilent && s.scenes[0].bars == 1)
    }

    /// Cycle über den Abschnitten hinaus bleibt erhalten und gilt im Nachlauf.
    @MainActor @Test func cycleInsideTheTailSurvives() {
        var song = Song(scenes: [SongScene(pattern: 0, bars: 1)], enabled: true, loops: false)
        song.cycle = SongCycle(startBar: 1, endBar: 3, enabled: true)
        let (engine, _) = rig(song: song, regionBar: 1, bars: 2)
        #expect(engine.song.cycle == SongCycle(startBar: 1, endBar: 3, enabled: true))
        #expect(engine.playbackLayout().cyclePulses(engine.song.cycle) == 96..<288)
    }

    /// EXT vorbereitet mit stillem Schritt im Plan, dann verschwindet der Nachlauf: neu vorbereitet, kein Absturz, kein
    /// Pattern im Plan an seiner Stelle.
    @MainActor @Test func removingTheTailWhilePreparedForAMasterIsSafe() throws {
        let (engine, _) = rig(song: Song(scenes: [SongScene(pattern: 0, bars: 1)], enabled: true, loops: false), regionBar: 1)
        engine.setClockMode(.external)
        defer { engine.setClockMode(.internal) }
        #expect(engine.playSong.scenes.count == 2)
        let t = try #require(engine.linearMIDI.tracks.first)
        ModelWriter().apply(.setRegions(trackID: t.id, old: t.lane.regions, new: [], actionName: "x"), to: t, undoManager: nil)
        engine.publishSnapshot()
        #expect(engine.playSong.scenes.count == 1)
        let b = try #require(engine._rt1PublishedBundle())
        #expect(b.stopAtPulse == 96, "Ende am Abschnitt, \(b.stopAtPulse)")
        // Echter Master-Start ohne lokales Play: A einmal, dann Ende.
        let log = NoteLog()
        engine.midi._testSendObserver = { b0, b1, b2, _, ts in if b0 & 0xF0 == 0x90, b2 > 0 { log.add(b1, ts) } }
        engine._receive(.start)
        defer { engine.stop() }
        let t0 = mach_absolute_time() + 5_000_000_000
        for p in 0..<250 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        #expect(log.all.map { Int($0.note) } == [60], "\(log.all)")
    }

    /// Scharfschalten einer linearen Spur nach der EXT-Vorbereitung: die vorbereitete Sitzung spielt die Zeitachse (offener
    /// Lauf), nicht die Pattern-Schleife; Entschärfen nimmt das zurück.
    @MainActor @Test func armingAfterPreparationReachesTheMasterStart() throws {
        let (engine, _) = rig(song: Song(enabled: true), regionBar: nil)
        let t = LinearMIDIState.makeTrack(name: "Rec")
        t.output = .midi
        engine.replaceLinearMIDI([t])
        engine.setClockMode(.external)
        defer { engine.setClockMode(.internal) }
        #expect(engine._rt1PublishedBundle()?.songOn == false)
        engine.midiRecorder.toggle(t.id, actionName: "Rec", regionName: "Take")
        #expect(engine._rt1PublishedBundle()?.songOn == true)
        #expect(engine._rt1PublishedBundle()?.stopAtPulse ?? 0 >= SequencerEngine.openRunBars * 96 || engine._rt1PublishedBundle()?.stopAtPulse == -1)
        engine.midiRecorder.toggle(t.id, actionName: "Rec", regionName: "Take")
        #expect(engine._rt1PublishedBundle()?.songOn == false)
    }

    /// Audio in Pulsen hängt am Tempo: schneller = länger; im Stillstand frisch berechnet.
    @MainActor @Test func audioEndFollowsTheTempo() throws {
        let engine = SequencerEngine()
        engine.replaceSong(Song(enabled: true))
        engine.rack.linear._sourcesDetached = true
        let id = try #require(engine.rack.addLinearChannel(name: "A"))
        engine.rack.setLinearSettings(LinearAudioSettings(regions: [
            AudioRegionRef(file: "/nonexistent.caf", start: 0, length: 4 * 48_000, sampleRate: 48_000)]), for: id)
        engine.setBPM(120)
        #expect(abs(engine.linearContentEnd(engine.song) - 192) < 0.001)
        engine.timelineInputsChanged()
        #expect(engine.playSong.scenes.first?.bars == 2)
        engine.setBPM(180)
        #expect(abs(engine.linearContentEnd(engine.song) - 288) < 0.001)
        #expect(engine.playSong.scenes.first?.bars == 3, "Tempo verwirft das gemerkte Ende")
    }

    /// Rein lineares Arrangement: Pattern-Spuren sind kein Aufnahmeziel, lineare schon.
    @MainActor @Test func patternTracksAreNotRecordableInAPureTimeline() {
        let (engine, _) = rig(song: Song(enabled: true), regionBar: 1)
        let patternTrack = engine.patterns[0].tracks[0]
        #expect(engine.recordableTrack(patternTrack.id) == nil)
        #expect(engine.recordableTrack(engine.linearMIDI.tracks[0].id) != nil)
    }

    // MARK: Nachprüfung Codex 110

    @MainActor private func audioEngine(seconds: Int) throws -> SequencerEngine {
        let engine = SequencerEngine()
        engine.replaceSong(Song(enabled: true))
        engine.rack.linear._sourcesDetached = true
        let id = try #require(engine.rack.addLinearChannel(name: "A"))
        engine.rack.setLinearSettings(LinearAudioSettings(regions: [
            AudioRegionRef(file: "/nonexistent.caf", start: 0, length: seconds * 48_000, sampleRate: 48_000)]), for: id)
        engine.setBPM(120)
        return engine
    }

    /// Unter EXT ist das Tempo unbekannt: Audio endet nie vor seinem letzten Sample (höchstes Tempo). Zurück auf INT ohne
    /// Start gilt die vorbereitete Länge nicht mehr.
    @MainActor @Test func externalClockAssumesTheFastestTempoAndIntDropsThePin() throws {
        let engine = try audioEngine(seconds: 4)
        engine.setClockMode(.external)
        #expect(abs(engine.linearContentEnd(engine.song) - 480) < 0.001, "4 s bei 300 BPM")
        #expect(engine.playSong.scenes.first?.bars == 5)
        engine.setClockMode(.internal)
        engine.setBPM(180)
        #expect(engine.playSong.scenes.first?.bars == 3, "frisch bei 180 BPM, nicht die EXT-Vorbereitung")
    }

    /// Ein Tempowechsel im Lauf rechnet nur die Eingaben des Sitzungsbeginns um: eine danach scharfgeschaltete Spur öffnet
    /// den Lauf nicht.
    @MainActor @Test func tempoChangeInTheRunKeepsTheSessionInputs() throws {
        let engine = try audioEngine(seconds: 4)
        let t = LinearMIDIState.makeTrack(name: "Rec")
        t.output = .midi
        engine.replaceLinearMIDI([t])
        engine._holdClockSource = true
        engine.play()
        defer { engine.stop(); engine._holdClockSource = false }
        #expect(engine.isPlaying)
        #expect(engine.timelinePinned.map { abs($0 - 192) < 0.001 } == true)
        engine.midiRecorder.toggle(t.id, actionName: "Rec", regionName: "Take")
        engine.setBPM(180)
        #expect(engine.timelinePinned.map { abs($0 - 288) < 0.001 } == true, "\(String(describing: engine.timelinePinned))")
        engine.midiRecorder.toggle(t.id, actionName: "Rec", regionName: "Take")
    }

    // MARK: Nachprüfung Codex 111

    /// Wechsel INT → EXT im Lauf: das Ende gilt ab dann für ein unbekanntes Tempo (höchstes Tempo).
    @MainActor @Test func switchingToExternalInTheRunExtendsTheEnd() throws {
        let engine = try audioEngine(seconds: 4)
        engine._holdClockSource = true
        engine.play()
        defer { engine.stop(); engine._holdClockSource = false; engine.setClockMode(.internal) }
        #expect(engine.timelinePinned.map { abs($0 - 192) < 0.001 } == true)
        engine.setClockMode(.external)
        #expect(engine.timelinePinned.map { abs($0 - 480) < 0.001 } == true, "\(String(describing: engine.timelinePinned))")
    }

    /// Ein im Lauf gesetztes Abschnittstempo ändert das Wachsen nicht: es rechnet im Wiedergabetempo.
    @MainActor @Test func growthIgnoresSectionTempoSetInTheRun() throws {
        let engine = try audioEngine(seconds: 4)
        engine.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1)], enabled: true, loops: false))
        engine._holdClockSource = true
        engine.play()
        defer { engine.stop(); engine._holdClockSource = false }
        var s = engine.song; s.scenes[0].bpm = 60
        engine.replaceSong(s)
        engine.setBPM(180)
        #expect(engine.timelinePinned.map { abs($0 - 288) < 0.001 } == true, "\(String(describing: engine.timelinePinned))")
    }

    // MARK: Import

    /// Erstes Hineinziehen in ein frisches Projekt: ohne erzeugte Audio-Engine gilt die Nennrate des Ausgabegeräts.
    @MainActor @Test func coldImportFindsARate() {
        let engine = SequencerEngine()
        guard AudioDiagnostics.defaultOutputDeviceID() != nil else { return }
        #expect(engine.linearImportRate > 0)
    }
}
