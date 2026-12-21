import Testing
import Foundation
@testable import VintageSequencer

// Lineare Basis L3a/L3b (v1.20.342, v1.20.344): Regionen belegen Bereiche eines Abschnitts. Außerhalb schweigt die
// Zeile; der Tick steigt beim ersten Puls in einem Bereich an der Lage des Zyklus ein. Fensterabschnitte verschmelzen nie;
// lückenloses Spielen derselben Spur läuft weiter, auch über Abschnittsgrenzen und (wie ganze Spuren) über die Naht.

@MainActor @Suite(.serialized) struct SectionWindowTests {
    private final class Log: @unchecked Sendable {
        let lock = NSLock(); var v: [(note: UInt8, ts: UInt64)] = []
        func add(_ n: UInt8, _ t: UInt64) { lock.lock(); v.append((n, t)); lock.unlock() }
    }

    /// Pattern 0: Spur 0 spielt Note 60 alle 30 Pulse (5 × 1/16, Step 1), Spur 1 Note 72 alle 24 Pulse; sonst still.
    private func engine() -> SequencerEngine {
        let e = SequencerEngine()
        for p in e.patterns.prefix(2) { for t in p.tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } } }
        let a = e.patterns[0].tracks[0], b = e.patterns[0].tracks[1]
        a.lane.stepCount = 5; a.lane.steps[0].isActive = true; a.lane.steps[0].notes = [60]; a.lane.steps[0].probability = 1
        b.lane.stepCount = 4; b.lane.steps[0].isActive = true; b.lane.steps[0].notes = [72]; b.lane.steps[0].probability = 1
        for t in [a, b] { t.humanize = Humanize(); for i in t.lane.steps.indices { t.lane.steps[i].nudge = 0 } }
        return e
    }

    /// Fährt den Song über externe Clock; Pulse der Note-Ons je Note.
    private func play(_ e: SequencerEngine, pulses: Int) -> [UInt8: [Int]] {
        let log = Log()
        e.midi._testSendObserver = { b0, b1, b2, _, ts in if b0 & 0xF0 == 0x90, b2 > 0 { log.add(b1, ts) } }
        e.setClockMode(.external)
        e.play()
        let gap: UInt64 = 20_000_000
        let t0 = mach_absolute_time() + 5_000_000_000
        for p in 0..<pulses { e._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        e.stop()
        e.midi._testSendObserver = nil
        // Bezug: der erste Anschlag von Note 72 liegt auf Puls 0 (Spur 1 ohne Fenster).
        guard let ref = log.v.filter({ $0.note == 72 }).map(\.ts).min() else { return [:] }
        var out: [UInt8: [Int]] = [:]
        for x in log.v { out[x.note, default: []].append(Int((Double(Int64(x.ts) - Int64(ref)) / Double(gap)).rounded())) }
        return out.mapValues { $0.sorted() }
    }

    private func cell(_ row: UUID, _ spans: (Int, Int)..., pattern: Int = 0, phase: ClipPhase? = nil) -> SongRowCell {
        SongRowCell(row: row, pattern: pattern, phase: phase, spans: spans.map { BarSpan(from: $0.0, to: $0.1) })
    }

    private func song(_ e: SequencerEngine, phase: ClipPhase?, bars: Int = 4, from: Int = 1, to: Int = 2) -> Song {
        let row = e.patterns[0].tracks[0].row
        return Song(scenes: [SongScene(pattern: 0, bars: bars, rows: [cell(row, (from, to), phase: phase)])],
                    enabled: true, loops: true)
    }

    @Test func clampKeepsWindowsInsideTheSection() {
        let row = UUID()
        var s = Song(scenes: [SongScene(pattern: 0, bars: 4, rows: [cell(row, (3, 9))]),
                              SongScene(pattern: 0, bars: 2, rows: [cell(row, (0, 2))]),
                              SongScene(pattern: 0, bars: 2, rows: [cell(row, (0, 1), pattern: -1)]),
                              SongScene(pattern: 0, bars: 6, rows: [cell(row, (3, 4), (0, 1), (1, 2), (2, 2))]),
                              SongScene(pattern: 0, bars: 4, rows: [cell(row, (5, 6))])],
                     enabled: true)
        s.clamp(patternCount: 16)
        #expect(s.scenes[0].rows[0].windows == [3..<4])
        #expect(s.scenes[1].rows[0].windows == nil && s.scenes[1].rows[0].spans == nil, "ganzer Abschnitt")
        #expect(s.scenes[2].rows[0].spans == nil, "schweigende Zelle ohne Bereiche")
        #expect(s.scenes[3].rows[0].windows == [0..<2, 3..<4], "sortiert, angrenzende verschmolzen, leere entfernt")
        #expect(s.scenes[4].rows[0].pattern == -1 && s.scenes[4].rows[0].spans == nil, "alles hinter dem Ende: still")
        #expect(s.hasWindows)
    }

    /// Codex 84-3: fehlender Schlüssel = ganzer Abschnitt; leere oder ganz ungültige Liste = still, auch nach Dekodieren.
    @Test func emptySpanListSilencesTheCell() throws {
        let row = UUID()
        func decoded(_ json: String) throws -> SongRowCell {
            try JSONDecoder().decode(SongRowCell.self, from: Data("{\"row\":\"\(row.uuidString)\",\"pattern\":0\(json)}".utf8))
        }
        var s = Song(scenes: [SongScene(pattern: 0, bars: 4, rows: [try decoded("")]),
                              SongScene(pattern: 0, bars: 4, rows: [try decoded(",\"spans\":[]")]),
                              SongScene(pattern: 0, bars: 4, rows: [try decoded(",\"spans\":[{\"from\":0,\"to\":0}]")])],
                     enabled: true)
        s.clamp(patternCount: 16)
        #expect(s.scenes[0].rows[0].pattern == 0 && s.scenes[0].rows[0].spans == nil, "ohne Schlüssel: ganzer Abschnitt")
        #expect(s.scenes[1].rows[0].pattern == -1, "leere Liste: still")
        #expect(s.scenes[2].rows[0].pattern == -1, "ungültige Liste: still")
    }

    /// Codex 84-2: das Umschalten der Würfelart baut nur Step- und Würfelzustand neu; Ursprung, Bereichszustand und
    /// Weiterlaufbeleg bleiben.
    @Test func diceModeSwitchKeepsRangeStateAndEvidence() throws {
        let e = engine()
        let t = e.patterns[0].tracks[0]
        t.lane.direction = .random
        t.diceSeed = 7
        let snap = try #require(e.buildPatternSnapshot(for: e.patterns[0], index: 0, bindRuntime: false).tracks.first)
        var rt = TrackRuntime(epoch: snap.epoch)
        rt.armed = false; rt.origin = 288; rt.diceFixed = false
        rt.windowActive = true; rt.windowSeq = 5; rt.windowSpan = 1; rt.lastPulse = 383; rt.lastSession = 9
        TickKernel.followDiceMode(&rt, snap, pulse: 383)
        #expect(rt.diceFixed && rt.origin == 288)
        #expect(rt.windowActive && rt.windowSeq == 5 && rt.windowSpan == 1 && rt.lastPulse == 383 && rt.lastSession == 9)
    }

    /// L3b (Codex 83-2): Fensterabschnitte verschmelzen nie, auch eine einzelne geloopte Szene wechselt auf sich selbst.
    @Test func windowedScenesNeverMerge() {
        let row = UUID()
        let w = [cell(row, (1, 2))]
        let same = Song(scenes: [SongScene(pattern: 0, bars: 2, rows: w), SongScene(pattern: 0, bars: 2, rows: w)], enabled: true)
        #expect(same.run(from: 0, playing: 0).then == .scene(1))
        #expect(same.windowSplit(1) && same.windowSplit(0), "Übergänge gelten als Weiterlauf, auch über die Naht")
        let single = Song(scenes: [SongScene(pattern: 0, bars: 2, rows: w)], enabled: true)
        #expect(single.run(from: 0, playing: 0).then == .scene(0))
        #expect(single.windowSplit(0))
        let plain = Song(scenes: [SongScene(pattern: 0, bars: 2), SongScene(pattern: 0, bars: 3)], enabled: true)
        #expect(plain.run(from: 0, playing: 0).then == .never, "ohne Fenster wie bisher")
        #expect(!plain.windowSplit(1))
    }

    @Test func layoutPlacesTheWindowedClip() {
        let e = engine()
        let row = e.patterns[0].tracks[0].row
        for (phase, lead) in [(ClipPhase.clip, 0), (.continuous, 96), (.resume, 0)] {
            let l = ArrangementLayout.build(song: song(e, phase: phase), patterns: e.patterns, fallbackPattern: 0)
            let clip = l.clips.first { $0.row == row }
            #expect(clip?.startPulse == 96 && clip?.pulses == 96, "\(phase)")
            let cell = l.cells[0].first { $0.row == row }
            #expect(cell?.spans == [ArrangementLayout.Span(range: 96..<192, lead: lead)] && cell?.lead == lead, "\(phase)")
        }
    }

    /// L3b: zwei über die Abschnittsgrenze aneinanderstoßende Bereiche derselben Spur sind ein Clip und laufen weiter.
    @Test func adjacentRangesAcrossSectionsContinue() {
        let e = engine()
        let row = e.patterns[0].tracks[0].row
        let s = Song(scenes: [SongScene(pattern: 0, bars: 2, rows: [cell(row, (1, 2), phase: .clip)]),
                              SongScene(pattern: 0, bars: 2, rows: [cell(row, (0, 1), phase: .clip)])],
                     enabled: true)
        let l = ArrangementLayout.build(song: s, patterns: e.patterns, fallbackPattern: 0)
        let clips = l.clips.filter { $0.row == row }
        #expect(clips.count == 1 && clips.first?.startPulse == 96 && clips.first?.pulses == 192)
        #expect(l.cells[1].first { $0.row == row }?.spans == [ArrangementLayout.Span(range: 0..<96, lead: 96)])
        let plan = TimelinePlan(Timeline(song: s, patterns: e.patterns), patterns: e.patterns)
        #expect(plan.runs.filter { $0.row == row }.count == 1)
        #expect(plan.cells(2, after: 1).first { $0.row == row }?.continues == true, "Bereichskante [96,192) → [192,288)")
        #expect(plan.cells(2, after: nil).first { $0.row == row }?.continues == false, "Einstieg")
        #expect(plan.cells(1, after: 0).first { $0.row == row }?.continues == false, "aus der Lücke")
    }

    /// Ab Clip: die Spur steigt am Fensteranfang mit Step 1 ein und schweigt außerhalb; in der zweiten Runde der
    /// geloopten Szene (kein Wechsel) wiederholt sich das. Die Spur ohne Fenster läuft unverändert durch.
    @Test func clipWindowPlaysOnlyInsideAndRepeats() {
        let e = engine()
        e.replaceSong(song(e, phase: .clip))
        let got = play(e, pulses: 768)
        #expect(got[60] == [96, 126, 156, 186, 480, 510, 540, 570], "\(got[60] ?? [])")
        #expect(got[72] == Array(stride(from: 0, to: 768, by: 24)), "Spur ohne Fenster unverändert")
    }

    /// Durchlaufend: Lage des Zyklus im Stück (Codex 83-2: in jeder Runde die Lage am Bereichsanfang, wie Locate und
    /// Layout — Puls 96 im Stück, Zyklus 30 → nächster Step 24 Pulse später).
    @Test func continuousWindowKeepsTheSongPhase() {
        let e = engine()
        e.replaceSong(song(e, phase: .continuous))
        let got = play(e, pulses: 768)
        #expect(got[60] == [120, 150, 180, 504, 534, 564], "\(got[60] ?? [])")
    }

    /// Zwei Bereiche in einem Abschnitt: jeder beginnt nach seiner Lücke neu (Ab Clip).
    @Test func twoRangesInOneSection() {
        let e = engine()
        let row = e.patterns[0].tracks[0].row
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 4, rows: [cell(row, (0, 1), (2, 3), phase: .clip)])],
                           enabled: true, loops: true))
        let got = play(e, pulses: 768)
        #expect(got[60] == [0, 30, 60, 90, 192, 222, 252, 282, 384, 414, 444, 474, 576, 606, 636, 666], "\(got[60] ?? [])")
        #expect(got[72] == Array(stride(from: 0, to: 768, by: 24)), "Spur ohne Bereich unverändert")
    }

    /// Letzter Bereich bis zum Ende, erster ab 0: an der Naht der geloopten Szene läuft der Clip weiter (wie eine ganze
    /// Spur über die Naht), nach der Lücke beginnt er neu.
    @Test func rangesTouchingTheSeamContinue() {
        let e = engine()
        let row = e.patterns[0].tracks[0].row
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 4, rows: [cell(row, (0, 1), (3, 4), phase: .clip)])],
                           enabled: true, loops: true))
        let got = play(e, pulses: 768)
        #expect(got[60] == [0, 30, 60, 90, 288, 318, 348, 378, 408, 438, 468, 672, 702, 732, 762], "\(got[60] ?? [])")
    }

    /// Bereich bis zum Abschnittsende, dann die ganze Folgeszene: kein Neustart auf der Grenze.
    @Test func rangeIntoAFullSectionContinues() {
        let e = engine()
        let row = e.patterns[0].tracks[0].row
        let s = Song(scenes: [SongScene(pattern: 0, bars: 2, rows: [cell(row, (1, 2), phase: .clip)]),
                              SongScene(pattern: 0, bars: 2)], enabled: true, loops: true)
        e.replaceSong(s)
        let l = ArrangementLayout.build(song: s, patterns: e.patterns, fallbackPattern: 0)
        #expect(l.clips.filter { $0.row == row }.map { [$0.startPulse, $0.pulses] } == [[96, 288]])
        let got = play(e, pulses: 384)
        #expect(got[60] == [96, 126, 156, 186, 216, 246, 276, 306, 336, 366], "\(got[60] ?? [])")
    }

    /// Start mitten im Fenster (Startposition Takt 2, Puls 96 + 0): Einstieg an der Lage, nichts nachgeholt.
    @Test func startInsideTheWindowJoinsAtItsPhase() {
        let e = engine()
        e.replaceSong(song(e, phase: .clip, from: 0, to: 2))
        e.songState.startBar = 1
        defer { e.songState.startBar = 0 }
        let got = play(e, pulses: 96)
        // Fenster [0, 192): Ab Clip bei 0; Start bei 96 → Lage 96 im Zyklus von 30 → nächster Step bei 120 (relativ 24).
        #expect(got[60] == [24, 54, 84], "\(got[60] ?? [])")
    }

    /// Codex 82-1: verschieden lange Fensterabschnitte trennen nur wegen der Fensterperiode; die Spur ohne Fenster läuft
    /// über beide Wechsel und die Songnaht weiter wie ohne Fenster.
    @Test func unequalWindowedScenesKeepTheFullTrackRunning() {
        let e = engine()
        e.patterns[0].tracks[1].lane.stepCount = 7                       // 42 Pulse, nicht teilbar in die Nahtlage 576
        let row = e.patterns[0].tracks[0].row
        let w = [cell(row, (1, 2), phase: .clip)]
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 2, rows: w), SongScene(pattern: 0, bars: 4, rows: w)],
                           enabled: true, loops: true))
        let got = play(e, pulses: 1152)
        #expect(got[72] == Array(stride(from: 0, to: 1152, by: 42)), "\(got[72] ?? [])")
        #expect(got[60] == [96, 126, 156, 186, 288, 318, 348, 378, 672, 702, 732, 762, 864, 894, 924, 954], "\(got[60] ?? [])")
    }

    /// Codex 82-6: ein fremder Schnitt innerhalb desselben Fensters startet die Spur nicht neu.
    @Test func cutInsideTheSameWindowContinues() {
        let e = engine()
        let a = e.patterns[0].tracks[0].row, b = e.patterns[0].tracks[1].row
        let s = Song(scenes: [SongScene(pattern: 0, bars: 4, rows: [cell(a, (0, 3)), cell(b, (1, 2))])],
                     enabled: true)
        let plan = TimelinePlan(Timeline(song: s, patterns: e.patterns), patterns: e.patterns)
        #expect(plan.segments[1].cells.first { $0.row == a }?.continues == true)
        #expect(plan.cells(1, after: 0).first { $0.row == a }?.continues == true)
        #expect(plan.cells(1, after: nil).first { $0.row == a }?.continues == false, "Einstieg")
    }

    /// Aufnahme-Ablauf über externe Clock bei 120 BPM: `keys` = (Puls als Kommazahl, an/aus); danach Stopp und Abholen.
    /// Rückgabe: aufgenommene Tonhöhen mit Lage (Ticks) und der Hinweis am Ende.
    private func record(_ e: SequencerEngine, track m: TrackData, pulses total: Int,
                        keys: [(Double, Bool)]) -> (notes: [(Int, Int)], hint: String?) {
        e.setBPM(120)
        let um = e.documentUndo
        um.groupsByEvent = false
        e.undoManager = um
        let g = HostTime.nanosToMachTime(UInt64(60.0 / (120.0 * 24.0) * 1_000_000_000))
        let t0 = mach_absolute_time() + 1_000_000_000
        var pulse = 0
        var clock: Int?
        func host(_ p: Double) -> UInt64 { t0 &+ UInt64(p * Double(g)) }
        e.midiRecorder._now = { host(Double(clock ?? pulse)) }
        defer { e.midiRecorder._now = nil }
        e.setClockMode(.external)
        e.play()
        e.midiRecorder.toggle(m.id, actionName: "Rec", regionName: "Take")
        for (p, on) in keys { e.liveKeys.recordRing.push(on: on, note: 64, velocity: on ? 100 : 0, host: host(p)) }
        while pulse < total {
            for _ in 0..<min(50, total - pulse) { e._rt3aDriveOneExternalTick(at: t0 + UInt64(pulse) * g); pulse += 1 }
            um.beginUndoGrouping(); e.midiRecorder.poll(); um.endUndoGrouping()
        }
        e._stopClock = host(Double(pulse))
        um.beginUndoGrouping(); e.stop(); um.endUndoGrouping()
        e._stopClock = nil
        clock = pulse + 5
        um.beginUndoGrouping(); e.midiRecorder.poll(); um.endUndoGrouping()
        return (m.lane.regions.flatMap(\.notes).map { (Int($0.pitch), $0.start) }, e.transportState.transportHint)
    }

    /// L3b Teil 3 (Codex 83-6): Aufnahme auf eine MIDI-Spur mit Bereich und Versatz größer als ein Pulsabstand (beide
    /// Vorzeichen). Beim Verlassen und Wiederbetreten des Bereichs fällt die Klangzeit nicht zurück: kein „unvollständig“,
    /// der Anschlag im Bereich landet in der Spur.
    @Test(arguments: [0.03, -0.03]) func recordingOnARangeTrackKeepsTimeOrder(offset: Double) {
        let e = engine()
        let m = TrackData(name: "M", lane: LaneData(stepCount: 1, kind: .midi))
        m.timingOffset = offset
        e.patterns[0].tracks.append(m)
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 2, rows: [cell(m.row, (1, 2))])], enabled: true, loops: true))
        let r = record(e, track: m, pulses: 410, keys: [(120, true), (140, false)])
        #expect(r.hint != e.strings.midiRecordIncomplete)
        #expect(r.notes.map(\.0) == [64], "\(r.notes)")
    }

    /// Codex 85-4: am natürlichen Songende gilt die Transportgrenze ab dem Endpuls, auch wenn die Klangzeit der Spur
    /// (Versatz nach hinten) später liegt — ein Anschlag kurz nach dem Ende wird nicht aufgenommen, einer davor schon.
    @Test func recordingStopsAtTheNaturalSongEnd() {
        let e = engine()
        let m = TrackData(name: "M", lane: LaneData(stepCount: 1, kind: .midi))
        m.timingOffset = 0.03
        e.patterns[0].tracks.append(m)
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1)], enabled: true, loops: false))
        let r = record(e, track: m, pulses: 150, keys: [(40, true), (50, false), (96.2, true), (96.8, false)])
        #expect(r.notes.count == 1, "\(r.notes)")
    }

    /// Codex 85-3: die aufnehmende Spur fehlt im ersten Abschnitt und hat einen Versatz nach vorn größer als ein
    /// Pulsabstand; ein Anschlag kurz vor ihrem ersten hörbaren Puls (Klangzeit Puls 96 − 50 ms) landet am Anfang.
    @Test func recordingKeepsTheFirstAudiblePulseAfterAMissingSection() {
        let e = engine()
        let m = TrackData(name: "M", lane: LaneData(stepCount: 1, kind: .midi))
        m.timingOffset = -0.05
        e.patterns[0].tracks.append(m)
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1, rows: [SongRowCell(row: m.row, pattern: -1)]),
                                    SongScene(pattern: 0, bars: 1)], enabled: true, loops: true))
        // Puls 96 erklingt bei 96 − 2,4 Pulsen (50 ms bei 20,83 ms je Puls); Anschlag 0,2 Pulse danach.
        let r = record(e, track: m, pulses: 300, keys: [(93.8, true), (100, false)])
        #expect(r.hint != e.strings.midiRecordIncomplete)
        #expect(r.notes.map(\.0) == [64], "\(r.notes)")
    }

    @Test func songsWithWindowsChangeWhileStopped() {
        let e = engine()
        e.replaceSong(song(e, phase: .clip))
        e.play()
        var s = e.song
        s.scenes[0].bars = 8
        e.setSongUndoable(s, actionName: "X")
        #expect(e.song.scenes[0].bars == 4)
        #expect(e.transportState.transportHint == e.strings.songWindowsStopped)
        e.stop()
        e.setSongUndoable(s, actionName: "X")
        #expect(e.song.scenes[0].bars == 8)
    }

    /// L3b Teil 2: der Export schreibt Noten nur in den Bereichen, an derselben Lage wie der Tick; ein Bereich, der über die
    /// Abschnittsgrenze lückenlos weiterläuft, setzt seinen Zustand fort.
    @Test func exportRendersOnlyInsideRanges() {
        let e = engine()
        let row = e.patterns[0].tracks[0].row
        let tpp = Int(LogicExport.tpp)
        func pulses(_ x: LogicExport) -> [Int] {
            x.lanes.filter { $0.row == row }.flatMap(\.notes).map { $0.tick / tpp }.sorted()
        }
        e.replaceSong(song(e, phase: .clip))
        #expect(pulses(e.renderForLogic()) == [96, 126, 156, 186])
        let s = Song(scenes: [SongScene(pattern: 0, bars: 2, rows: [cell(row, (1, 2), phase: .clip)]),
                              SongScene(pattern: 0, bars: 2, rows: [cell(row, (0, 1), phase: .clip)])], enabled: true)
        e.replaceSong(s)
        #expect(pulses(e.renderForLogic()) == [96, 126, 156, 186, 216, 246, 276], "Fortsetzung über die Grenze")
        #expect(e.trackHasWindow(e.patterns[0].tracks[0].id))
        #expect(!e.trackHasWindow(e.patterns[0].tracks[1].id))
    }

    /// Ausrollen einer Zelle mit Bereichen: im Stillstand die Noten der Bereiche als Region, die Zelle schweigt danach;
    /// im Lauf vor jeder Änderung abgelehnt (Codex 83-7).
    @Test func rollOutWithRanges() {
        let e = engine()
        let row = e.patterns[0].tracks[0].row
        e.replaceSong(song(e, phase: .clip))
        let t = e.rollOutClip(row: row, scene: 0, actionName: "R")
        let notes = t?.lane.regions.first?.notes.map { $0.start / MIDITime.ticksPerPulse } ?? []
        #expect(notes == [96, 126, 156, 186], "\(notes)")
        #expect(e.song.scenes[0].cell(for: row)?.pattern == -1)
    }
}
