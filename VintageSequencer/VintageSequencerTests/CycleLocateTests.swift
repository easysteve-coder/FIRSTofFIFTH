import Testing
import Foundation
import CoreMIDI
@testable import VintageSequencer

// v1.20.164 — Arrangement, Etappe 2a: Startposition, Positionieren und Cycle. Spuren steigen
// mitten in einer Szene an der Lage ein, als liefen sie seit dem Szenenanfang.

private final class NoteLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [(note: UInt8, ts: MIDITimeStamp)] = []
    func add(_ n: UInt8, _ ts: MIDITimeStamp) { lock.lock(); items.append((n, ts)); lock.unlock() }
    var all: [(note: UInt8, ts: MIDITimeStamp)] { lock.lock(); defer { lock.unlock() }; return items }
}

private let gap: UInt64 = 20_000_000

@MainActor private func engineWithFiveStepTrack(bars: Int) -> (SequencerEngine, NoteLog) {
    let engine = SequencerEngine()
    let lane = engine.patterns[0].tracks[0].lane
    lane.stepCount = 5                    // 5 × 6 Pulse = 30 Pulse je Durchlauf
    lane.steps[0].isActive = true
    lane.steps[0].notes = [60]
    lane.steps[0].probability = 1.0
    engine.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: bars)], enabled: true, loops: true))
    let log = NoteLog()
    engine.midi._testSendObserver = { b0, b1, b2, _, ts in
        if b0 & 0xF0 == 0x90, b2 > 0 { log.add(b1, ts) }
    }
    return (engine, log)
}

@Suite(.serialized) struct CycleLocateTests {

    // MARK: Planung

    /// Cycle über Takt 2–3 (A 2 Takte, B 2 Takte): am Cycle-Ende Sprung in Szene A mit Versatz
    /// eines Takts, dann regulär weiter auf B.
    @Test func cyclePlanJumpsBackWithAnOffset() {
        var p = SongPlanner()
        p.beginRun(scene: 0, pulse: 0)
        let song = Song(scenes: [SongScene(pattern: 0, bars: 2), SongScene(pattern: 1, bars: 2)], enabled: true, loops: true)
        let ok = p.schedule(song: song, playing: 0, patternCount: 16, maxDistinct: 4,
                            cycle: 96..<288, sceneStarts: [0, 192])
        #expect(ok)
        #expect(Array(p.plan.prefix(4)) == [
            .init(pattern: 1, scene: 1, pulse: 192),
            .init(pattern: 0, scene: 0, pulse: 288, offset: 96),
            .init(pattern: 1, scene: 1, pulse: 384),
            .init(pattern: 0, scene: 0, pulse: 480, offset: 96),
        ])
        #expect(p.plan.count == SongPlanner.horizon)
        #expect(p.stopAtPulse == -1)
    }

    /// Cycle innerhalb eines Patterns: jeder Sprung ist ein Wechsel auf dasselbe Pattern.
    @Test func cycleInsideOnePatternStillSwitches() {
        var p = SongPlanner()
        p.beginRun(scene: 0, pulse: 0)
        let song = Song(scenes: [SongScene(pattern: 0, bars: 4)], enabled: true, loops: false)
        _ = p.schedule(song: song, playing: 0, patternCount: 16, maxDistinct: 4, cycle: 0..<192, sceneStarts: [0])
        #expect(Array(p.plan.prefix(2)) == [.init(pattern: 0, scene: 0, pulse: 192), .init(pattern: 0, scene: 0, pulse: 384)])
        // Beginn hinter dem Cycle: kein Sprung, Songende ohne Loop.
        var q = SongPlanner()
        q.beginRun(scene: 0, pulse: 0, offset: 288)
        _ = q.schedule(song: song, playing: 0, patternCount: 16, maxDistinct: 4, cycle: 0..<192, sceneStarts: [0])
        #expect(q.plan.isEmpty)
        #expect(q.stopAtPulse == 96)
    }

    /// Ohne Cycle: ein Einstieg mitten in der Szene verkürzt den ersten Lauf.
    @Test func startOffsetShortensTheFirstRun() {
        var p = SongPlanner()
        p.beginRun(scene: 0, pulse: 0, offset: 96)
        let song = Song(scenes: [SongScene(pattern: 0, bars: 2), SongScene(pattern: 1, bars: 1)], enabled: true, loops: true)
        _ = p.schedule(song: song, playing: 0, patternCount: 16, maxDistinct: 4)
        #expect(p.plan.first == .init(pattern: 1, scene: 1, pulse: 96))
    }

    /// Abspielpunkt: vor einem ausstehenden Sprung der alte Lauf; im Cycle bleibt die Lage im Bereich.
    @Test func playheadFollowsPendingJumpAndCycle() {
        let l = ArrangementLayout.build(song: Song(scenes: [SongScene(pattern: 0, bars: 4)], enabled: true),
                                        patterns: Pattern.defaultSlots(), fallbackPattern: 0)
        let anchor = SongRunAnchor(run: .init(scene: 0, startPulse: 400 - 96, offset: 96), entryPulse: 400,
                                   previous: .init(scene: 0, startPulse: 0, offset: 0))
        #expect(l.songPosition(anchor, pulse: 390, cycle: nil) == 6)    // alter Lauf, modulo Stück (390 − 384)
        #expect(l.songPosition(anchor, pulse: 410, cycle: nil) == 106)
        let run = SongRunAnchor(run: .init(scene: 0, startPulse: 0, offset: 0))
        #expect(l.songPosition(run, pulse: 200, cycle: 0..<192) == 8)
    }

    // MARK: Wiedergabe

    /// Start bei Takt 2: die 5er-Spur steigt an ihrer Lage ein (Song-Puls 96 = 6 Pulse nach einem
    /// Durchlaufbeginn) — erster Anschlag auf Song-Puls 120, also 24 Pulse nach dem Start.
    @MainActor @Test func startPositionJoinsTracksAtTheirPhase() throws {
        let (engine, log) = engineWithFiveStepTrack(bars: 4)
        engine.songState.startBar = 1
        engine.setClockMode(.external)
        engine.play()
        defer { engine.stop(); engine.songState.startBar = 0 }
        let b = try #require(engine._rt1PublishedBundle())
        #expect(b.startOffset == 96)
        #expect(b.startBar == 1)
        #expect(b.stopAtPulse == -1)
        #expect(b.queued == nil, "eine Szene mit Loop: kein Wechsel, der Zyklus läuft durch")
        let t0 = mach_absolute_time() + 5_000_000_000
        for p in 0..<100 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        #expect(log.all.map { Int(($0.ts - t0) / gap) } == [24, 54, 84])
    }

    /// Cycle über Takt 2 bei Start auf Takt 2: am Cycle-Ende (Song-Puls 192) Sprung zurück auf
    /// Song-Puls 96 — die Spur steigt dort wieder an ihrer Lage ein (24 Pulse bis zum Anschlag).
    @MainActor @Test func cycleJumpRejoinsAtThePhaseOfItsStart() throws {
        let (engine, log) = engineWithFiveStepTrack(bars: 4)
        var song = engine.song
        song.cycle = SongCycle(startBar: 1, endBar: 2, enabled: true)
        engine.replaceSong(song)
        engine.songState.startBar = 1
        engine.setClockMode(.external)
        engine.play()
        defer { engine.stop(); engine.songState.startBar = 0 }
        let b = try #require(engine._rt1PublishedBundle())
        #expect(b.switchAtPulse == 96)
        #expect(b.queuedEntryOffset == 96)
        let t0 = mach_absolute_time() + 5_000_000_000
        for p in 0..<200 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        #expect(log.all.map { Int(($0.ts - t0) / gap) } == [24, 54, 84, 120, 150, 180],
                "vor dem Sprung 24/54/84, danach wieder 24 Pulse nach dem Sprung (96 + 24)")
        // Main zieht nach (dasselbe Pattern) und plant weiter.
        engine.publishSnapshot()
        #expect(engine.currentPatternIndex == 0)
        #expect(engine.songState.playingScene == 0)
        let anchor = try #require(engine.songRunAnchor)
        #expect(anchor.run.offset == 96)
    }

    /// Positionieren während der Wiedergabe: Sprung am nächsten Taktstrich, Spuren an der Lage.
    @MainActor @Test func locateWhilePlayingJumpsAtTheNextBar() throws {
        let (engine, log) = engineWithFiveStepTrack(bars: 4)
        engine.setClockMode(.external)
        engine.play()
        defer { engine.stop(); engine.songState.startBar = 0 }
        let t0 = mach_absolute_time() + 5_000_000_000
        for p in 0..<10 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        #expect(log.all.count == 1)                         // Puls 0
        engine.songState.startBar = 0
        engine._locateSong(bar: 2, atPulse: 96)            // Takt 3 = Song-Puls 192, Sprung auf Puls 96
        #expect(engine.songState.startBar == 2)
        let b = try #require(engine._rt1PublishedBundle())
        #expect(b.switchAtPulse == 96)
        #expect(b.queuedEntryOffset == 192)
        for p in 10..<130 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        // Vor dem Sprung: 0, 30, 60, 90. Song-Puls 192 liegt 12 Pulse nach einem Durchlaufbeginn (180):
        // nächster Anschlag 18 Pulse nach dem Sprung → 114.
        #expect(log.all.map { Int(($0.ts - t0) / gap) } == [0, 30, 60, 90, 114])
    }

    /// Codex 73: Bis zum Sprungpuls spielt noch der bisherige Abschnitt — die Anzeige (Tempo, Ausschnitt) bleibt bei ihm
    /// und wechselt erst, wenn der Sprung vollzogen ist.
    @MainActor @Test func locateShowsTheTargetSectionOnlyAfterTheJump() throws {
        let (engine, _) = engineWithFiveStepTrack(bars: 2)
        engine.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 2), SongScene(pattern: 0, bars: 2)],
                                enabled: true, loops: true))
        engine.setClockMode(.external)
        engine.play()
        defer { engine.stop(); engine.songState.startBar = 0 }
        let t0 = mach_absolute_time() + 5_000_000_000
        for p in 0..<10 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        #expect(engine.songState.playingScene == 0)
        engine._locateSong(bar: 2, atPulse: 96)            // Takt 3 = Abschnitt B, Sprung auf Puls 96
        #expect(engine.songState.playingScene == 0, "Sprung steht noch aus")
        for p in 10..<110 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        engine.publishSnapshot()
        #expect(engine.songState.playingScene == 1, "nach dem Sprung")
    }

    /// Lage im Stück an den Taktankern (v1.20.167, für die lineare Audiospur): Start bei Takt 2,
    /// Cycle Takt 2–3 — die Anker zählen 96, 192, dann nach dem Sprung wieder 96.
    @MainActor @Test func barAnchorsCarryTheSongPosition() throws {
        let (engine, _) = engineWithFiveStepTrack(bars: 4)
        var song = engine.song
        song.cycle = SongCycle(startBar: 1, endBar: 3, enabled: true)
        engine.replaceSong(song)
        engine.songState.startBar = 1
        engine.setClockMode(.external)
        engine.play()
        defer { engine.stop(); engine.songState.startBar = 0 }
        let t0 = mach_absolute_time() + 5_000_000_000
        var seen: [Int] = []
        for p in 0..<(3 * 96 + 1) {
            engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap)
            if p % 96 == 0 {
                let w = engine.rack.barClock.window()
                let a = [w.a0, w.a1, w.a2, w.a3].filter(\.isValid).max { $0.bar < $1.bar }
                seen.append(a?.songPulse ?? -2)
            }
        }
        #expect(seen == [96, 192, 96, 192])
    }
}
