import Testing
import Foundation
@testable import VintageSequencer

// R1b (v1.20.355): Wiedergabe von Zellen in neuer Form — mehrere Quellen je Zeile und Abschnitt, Schnitte, eigene Phase je
// Region. Codex 91-3/4/5: Berührung ohne Schnitt ist ein Clip und ein Bereich; ein Schnitt startet die Spur neu, auch am
// Abschnittsanfang und über die Naht einer geloopten Szene; je Spur eine Zelle, alle Quellen im Abschnitt.

@MainActor @Suite(.serialized) struct RegionPlaybackTests {
    private final class Log: @unchecked Sendable {
        let lock = NSLock(); var v: [(note: UInt8, ts: UInt64)] = []
        func add(_ n: UInt8, _ t: UInt64) { lock.lock(); v.append((n, t)); lock.unlock() }
    }

    /// Pattern 0: Spur 0 Note 60 alle 30 Pulse, Spur 1 Note 72 alle 24 Pulse (Bezug). Pattern 1: Spur 0 in derselben Zeile
    /// wie Pattern 0 Spur 0, Note 64 alle 30 Pulse.
    private func engine() -> SequencerEngine {
        let e = SequencerEngine()
        for p in e.patterns.prefix(2) { for t in p.tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } } }
        let a = e.patterns[0].tracks[0], b = e.patterns[0].tracks[1], c = e.patterns[1].tracks[0]
        c.row = a.row
        for (t, n, count) in [(a, 60, 5), (b, 72, 4), (c, 64, 5)] {
            t.lane.stepCount = count; t.lane.steps[0].isActive = true; t.lane.steps[0].notes = [n]
            t.lane.steps[0].probability = 1
            t.humanize = Humanize(); for i in t.lane.steps.indices { t.lane.steps[i].nudge = 0 }
        }
        return e
    }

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
        guard let ref = log.v.filter({ $0.note == 72 }).map(\.ts).min() else { return [:] }
        var out: [UInt8: [Int]] = [:]
        for x in log.v { out[x.note, default: []].append(Int((Double(Int64(x.ts) - Int64(ref)) / Double(gap)).rounded())) }
        return out.mapValues { $0.sorted() }
    }

    private func region(_ p: Int, _ from: Int, _ to: Int?, _ phase: ClipPhase? = .clip, cut: Bool = false) -> RowRegion {
        RowRegion(pattern: p, from: from, to: to, phase: phase, cut: cut)
    }

    private func song(_ scenes: [SongScene], loops: Bool = true) -> Song { Song(scenes: scenes, enabled: true, loops: loops) }

    /// Codex 91-3: zwei berührende Regionen derselben Spur ohne Schnitt sind ein Clip und ein Bereich — kein Neustart.
    @Test func touchingRegionsWithoutCutPlayAsOneClip() {
        let e = engine()
        let row = e.patterns[0].tracks[0].row
        let s = song([SongScene(pattern: 0, bars: 4, rows: [SongRowCell(row: row, regions: [region(0, 0, 1), region(0, 1, 2)])])])
        let l = ArrangementLayout.build(song: s, patterns: e.patterns, fallbackPattern: 0)
        #expect(l.clips.filter { $0.row == row }.map { [$0.startPulse, $0.pulses] } == [[0, 192]])
        #expect(l.cells[0].filter { $0.row == row }.map { $0.spans.map(\.range) } == [[0..<192]])
        e.replaceSong(s)
        let got = play(e, pulses: 384)
        #expect(got[60] == [0, 30, 60, 90, 120, 150, 180], "\(got[60] ?? [])")
    }

    /// Mit Schnitt beginnt die zweite Region einen eigenen Clip und steigt neu ein.
    @Test func cutRestartsTheTrackInsideTheSection() {
        let e = engine()
        let row = e.patterns[0].tracks[0].row
        let s = song([SongScene(pattern: 0, bars: 4,
                                rows: [SongRowCell(row: row, regions: [region(0, 0, 1), region(0, 1, 2, cut: true)])])])
        let l = ArrangementLayout.build(song: s, patterns: e.patterns, fallbackPattern: 0)
        #expect(l.clips.filter { $0.row == row }.map { [$0.startPulse, $0.pulses] } == [[0, 96], [96, 96]])
        e.replaceSong(s)
        let got = play(e, pulses: 384)
        #expect(got[60] == [0, 30, 60, 90, 96, 126, 156, 186], "\(got[60] ?? [])")
    }

    /// „Fortsetzen“ nach einem Schnitt ohne Lücke (Codex 91-3): nur eine Lücke setzt den Kettenanfang zurück — die Spur
    /// startet neu, steigt aber an der Lage seit Kettenbeginn ein.
    @Test func resumeAfterACutKeepsTheChainStart() {
        let e = engine()
        let row = e.patterns[0].tracks[0].row
        let s = song([SongScene(pattern: 0, bars: 4,
                                rows: [SongRowCell(row: row, regions: [region(0, 0, 1), region(0, 1, 2, .resume, cut: true)])])])
        let l = ArrangementLayout.build(song: s, patterns: e.patterns, fallbackPattern: 0)
        #expect(l.cells[0].first { $0.row == row }?.spans.map(\.lead) == [0, 96])
        e.replaceSong(s)
        let got = play(e, pulses: 384)
        #expect(got[60] == [0, 30, 60, 90, 120, 150, 180], "\(got[60] ?? [])")
    }

    /// Im selben Abschnitt beginnt eine Region mit anderer eigener Phase einen eigenen Clip (Codex 91-3).
    @Test func differentPhaseInsideTheSectionIsItsOwnClip() {
        let e = engine()
        let row = e.patterns[0].tracks[0].row
        let s = song([SongScene(pattern: 0, bars: 4,
                                rows: [SongRowCell(row: row, regions: [region(0, 0, 1), region(0, 1, 2, .continuous)])])])
        let l = ArrangementLayout.build(song: s, patterns: e.patterns, fallbackPattern: 0)
        #expect(l.clips.filter { $0.row == row }.map(\.phase) == [.clip, .continuous])
        #expect(l.cells[0].first { $0.row == row }?.spans.count == 2)
    }

    /// A–B–A in einer Zeile: zwei Spuren, je eine Zelle; A spielt zwei Bereiche, B einen; alle im Abschnittsbau.
    @Test func twoSourcesInOneRow() {
        let e = engine()
        let row = e.patterns[0].tracks[0].row
        let s = song([SongScene(pattern: 0, bars: 4,
                                rows: [SongRowCell(row: row, regions: [region(0, 0, 1), region(1, 1, 2), region(0, 2, 3)])])])
        let l = ArrangementLayout.build(song: s, patterns: e.patterns, fallbackPattern: 0)
        let mine = l.cells[0].filter { $0.row == row }
        #expect(mine.map(\.trackID) == [e.patterns[0].tracks[0].id, e.patterns[1].tracks[0].id])
        #expect(mine.map { $0.spans.map(\.range) } == [[0..<96, 192..<288], [96..<192]])
        #expect(l.clips.filter { $0.row == row }.map(\.pattern) == [0, 1, 0])
        e.replaceSong(s)
        let comp = e.compositePattern(0, layout: l)
        #expect(comp?.pattern.tracks.map(\.id).contains(e.patterns[1].tracks[0].id) == true)
        #expect(e.sectionRuntimeIDs(0, layout: l).contains(e.patterns[1].tracks[0].id))
        let got = play(e, pulses: 384)
        #expect(got[60] == [0, 30, 60, 90, 192, 222, 252, 282], "\(got[60] ?? [])")
        #expect(got[64] == [96, 126, 156, 186], "\(got[64] ?? [])")
        #expect(got[72] == Array(stride(from: 0, to: 384, by: 24)), "Spur ohne Zelle unverändert")
    }

    /// Codex 91-4: ein ganzer Abschnitt mit Schnitt am Anfang hat eine eigene Wechselkante und startet die Spur neu, obwohl
    /// dieselbe Spur im vorigen Abschnitt bis zum Ende spielte.
    @Test func fullCutStartsANewClipAtTheSection() {
        let e = engine()
        let row = e.patterns[0].tracks[0].row
        let s = song([SongScene(pattern: 0, bars: 1),
                      SongScene(pattern: 0, bars: 1, rows: [SongRowCell(row: row, regions: [region(0, 0, nil, cut: true)])])])
        #expect(s.hasWindows && s.runJoins == [false, false])
        let l = ArrangementLayout.build(song: s, patterns: e.patterns, fallbackPattern: 0)
        #expect(l.clips.filter { $0.row == row }.map { [$0.startPulse, $0.pulses] } == [[0, 96], [96, 96]])
        #expect(l.cells[1].first { $0.row == row }.map { $0.cut && !$0.windowed } == true)
        e.replaceSong(s)
        let got = play(e, pulses: 192)
        #expect(got[60] == [0, 30, 60, 90, 96, 126, 156, 186], "\(got[60] ?? [])")
        #expect(got[72] == Array(stride(from: 0, to: 192, by: 24)), "unbeteiligte Spur läuft über die Kante weiter")
    }

    /// Codex 91-4: eine einzige geloopte Szene mit Vollschnitt läuft nicht endlos durch, sondern startet an jeder Naht neu.
    @Test func fullCutInASingleSceneLoopRestartsAtTheSeam() {
        let e = engine()
        let row = e.patterns[0].tracks[0].row
        let s = song([SongScene(pattern: 0, bars: 1, rows: [SongRowCell(row: row, regions: [region(0, 0, nil, cut: true)])])])
        #expect(s.run(from: 0, playing: 0).then == .scene(0))
        e.replaceSong(s)
        let got = play(e, pulses: 192)
        #expect(got[60] == [0, 30, 60, 90, 96, 126, 156, 186], "\(got[60] ?? [])")
    }

    /// Codex 93-1: nach einem über die Naht verschmolzenen Lauf (Szenen 2 und 0) ist der Eintritt in Szene 1 ein direkter
    /// Übergang aus Szene 0 — die unbeteiligte Spur läuft weiter, die geschnittene startet neu.
    @Test func entryAfterAMergedSeamRunIsSequential() {
        let row = UUID()
        let s = song([SongScene(pattern: 0, bars: 1),
                      SongScene(pattern: 0, bars: 1, rows: [SongRowCell(row: row, regions: [region(0, 0, nil, cut: true)])]),
                      SongScene(pattern: 0, bars: 1)])
        var p = SongPlanner()
        p.beginRun(scene: 2, pulse: 0)
        _ = p.schedule(song: s, playing: 0, patternCount: 16, maxDistinct: 16,
                       identities: { _ in [] }, occupied: [], slotBudget: 256)
        #expect(p.plan.first.map { [$0.scene, $0.pulse] } == [1, 192])
        #expect(p.plan.first?.sequential == true)
    }

    @Test func untouchedTrackRunsThroughTheMergedSeam() {
        let e = engine()
        e.patterns[0].tracks[1].lane.stepCount = 5                       // 30 Pulse: Versatz um ganze Takte erkennbar
        let row = e.patterns[0].tracks[0].row
        e.replaceSong(song([SongScene(pattern: 0, bars: 1),
                            SongScene(pattern: 0, bars: 1, rows: [SongRowCell(row: row, regions: [region(0, 0, nil, cut: true)])]),
                            SongScene(pattern: 0, bars: 1)]))
        let got = play(e, pulses: 480)
        #expect(got[72] == Array(stride(from: 0, to: 480, by: 30)), "\(got[72] ?? [])")
        #expect(got[60] == [0, 30, 60, 90, 96, 126, 156, 186, 216, 246, 276, 306, 336, 366, 384, 414, 444, 474],
                "\(got[60] ?? [])")
    }

    /// Ohne Schnitt läuft dieselbe ganze Region aus dem vorigen Abschnitt weiter (Gegenprobe zum Vollschnitt).
    @Test func wholeRegionWithoutCutContinues() {
        let e = engine()
        let row = e.patterns[0].tracks[0].row
        let s = song([SongScene(pattern: 0, bars: 1),
                      SongScene(pattern: 0, bars: 1, rows: [SongRowCell(row: row, regions: [region(0, 0, nil, nil)])])])
        e.replaceSong(s)
        let got = play(e, pulses: 192)
        #expect(got[60] == [0, 30, 60, 90, 120, 150, 180], "\(got[60] ?? [])")
    }

    /// Ein Schnitt am Bereichsanfang ab 0 nach einem bis zum Ende spielenden Vorgänger: kein Weiterlauf.
    @Test func cutWindowAfterAFullSectionRestarts() {
        let e = engine()
        let row = e.patterns[0].tracks[0].row
        let s = song([SongScene(pattern: 0, bars: 1),
                      SongScene(pattern: 0, bars: 2, rows: [SongRowCell(row: row, regions: [region(0, 0, 1, cut: true)])])])
        e.replaceSong(s)
        let got = play(e, pulses: 288)
        #expect(got[60] == [0, 30, 60, 90, 96, 126, 156, 186], "\(got[60] ?? [])")
    }

    // MARK: R1c

    private func exported(_ e: SequencerEngine, pitch: Int) -> [Int] {
        e.renderForLogic().lanes.flatMap(\.notes).filter { $0.pitch == pitch }.map { $0.tick / MIDITime.ticksPerPulse }.sorted()
    }

    /// Codex 91-7: Der Export spielt Schnitte wie der Tick — ein Vollschnitt mit durchlaufender Phase und ein Schnitt im
    /// Abschnitt sind eigene Einstiege, auch wenn die Lage lückenlos passt.
    @Test func exportFollowsCutsLikeTheTick() {
        let e = engine()
        let row = e.patterns[0].tracks[0].row
        let s = song([SongScene(pattern: 0, bars: 1),
                      SongScene(pattern: 0, bars: 2, rows: [SongRowCell(row: row, regions: [
                        region(0, 0, 1, .continuous, cut: true), region(0, 1, 2, .clip, cut: true)])])], loops: false)
        e.replaceSong(s)
        let live = play(e, pulses: 288)[60] ?? []
        #expect(live.contains(192) && !live.contains(210), "Schnitt bei 192 startet neu: \(live)")
        #expect(exported(e, pitch: 60) == live)
    }

    /// Codex 91-7: Ausrollen leert die ganze Zelle — bei mehreren Quellen in der Zeile abgelehnt, nichts geändert.
    @Test func rollOutRefusesARowWithTwoSources() {
        let e = engine()
        let row = e.patterns[0].tracks[0].row
        let s = song([SongScene(pattern: 0, bars: 1),
                      SongScene(pattern: 0, bars: 2, rows: [SongRowCell(row: row, regions: [region(0, 0, 1, cut: true),
                                                                                            region(1, 1, 2)])])])
        e.replaceSong(s)
        #expect(e.rollOutClip(row: row, scene: 1, actionName: "Roll") == nil)
        #expect(e.song == s && e.linearMIDI.tracks.isEmpty)
        #expect(e.rollOutClip(row: row, scene: 0, actionName: "Roll") != nil, "eine Quelle geht weiter")
    }

    /// Codex 94-2: Läuft der Clip in den nächsten Abschnitt weiter, verschöbe das Ausrollen dort die Noten — abgelehnt. Der
    /// letzte Abschnitt des Clips geht.
    @Test func rollOutRefusesWhenTheClipContinues() {
        let e = engine()
        let row = e.patterns[0].tracks[0].row
        let s = song([SongScene(pattern: 0, bars: 1), SongScene(pattern: 0, bars: 1)], loops: false)
        e.replaceSong(s)
        #expect(e.rollOutClip(row: row, scene: 0, actionName: "Roll") == nil)
        #expect(e.song == s && e.linearMIDI.tracks.isEmpty)
        #expect(e.rollOutClip(row: row, scene: 1, actionName: "Roll") != nil)
    }

    /// Codex 94-3: Eine vorgezogene erste Note (negativer Spurversatz) gehört zu ihrem Abschnitt; die Region reicht bis zu ihr.
    @Test func rollOutKeepsAnEarlyFirstNote() throws {
        let e = engine()
        let a = e.patterns[0].tracks[0]
        a.timingOffset = -0.010
        let s = song([SongScene(pattern: 0, bars: 1, rows: [SongRowCell(row: a.row, pattern: -1)]),
                      SongScene(pattern: 0, bars: 1)], loops: false)
        e.replaceSong(s)
        let lin = try #require(e.rollOutClip(row: a.row, scene: 1, actionName: "Roll"))
        let r = try #require(lin.lane.regions.first)
        let abs = r.notes.map { r.start + $0.start }.sorted()
        let bar = 96 * MIDITime.ticksPerPulse
        #expect(abs.count == 4, "\(abs)")
        #expect((abs.first ?? 0) < bar && (abs.first ?? 0) > bar - 60, "vor dem Abschnitt: \(abs)")
    }

    /// Codex 95-2: ein Anschlag mit Ausgabepuls im Abschnitt, der erst nach dessen Ende klingt, geht beim Ausrollen nicht
    /// verloren — die Region reicht bis an ihn.
    @Test func rollOutKeepsALateLastNote() throws {
        let e = engine()
        e.bpm = 280
        let a = e.patterns[0].tracks[0]
        a.lane.stepCount = 16
        for i in a.lane.steps.indices { a.lane.steps[i].isActive = false }
        a.lane.steps[15].isActive = true; a.lane.steps[15].notes = [60]; a.lane.steps[15].probability = 1
        a.lane.steps[15].nudge = 0.5
        a.timingOffset = 0.050
        let s = song([SongScene(pattern: 0, bars: 1),
                      SongScene(pattern: 0, bars: 1, rows: [SongRowCell(row: a.row, pattern: -1)])], loops: false)
        e.replaceSong(s)
        let lin = try #require(e.rollOutClip(row: a.row, scene: 0, actionName: "Roll"))
        let r = try #require(lin.lane.regions.first)
        let abs = r.notes.map { r.start + $0.start }
        #expect(abs.count == 1, "\(abs)")
        #expect((abs.first ?? 0) >= 96 * MIDITime.ticksPerPulse, "hinter dem Abschnitt: \(abs)")
        #expect(r.start + r.length > (abs.first ?? 0))
    }

    /// Codex 94-4: Im selben Ausgabepuls entscheidet die Spurfolge des Abschnitts, nicht die erste Verwendung im Export.
    /// X (Drone, vorn) setzt erst im zweiten Abschnitt ein, Y (kurz, +10 ms) spielt durch — live schlägt X bei 96 an.
    @Test func exportOrdersSimultaneousNotesBySnapshot() {
        let e = engine()
        let x = e.patterns[0].tracks[0], y = e.patterns[0].tracks[1]
        y.lane.steps[0].notes = [60]
        y.timingOffset = 0.010
        x.lane.stepCount = 1; x.lane.steps[0].isDrone = true
        for t in [x, y] { t.output = .midi; t.midiChannel = 1 }
        let s = song([SongScene(pattern: 0, bars: 1, rows: [SongRowCell(row: x.row, pattern: -1)]),
                      SongScene(pattern: 0, bars: 1)], loops: false)
        e.replaceSong(s)
        let ticks = e.renderForLogic().lanes.flatMap(\.notes).filter { $0.pitch == 60 }.map(\.tick)
        #expect(ticks.contains(96 * MIDITime.ticksPerPulse), "\(ticks.sorted())")
    }

    /// Alle Quellen der Zeile zählen für die Sperre eingefrorener Kanäle (Codex 91-8): `sources` in Einsatzreihenfolge.
    @Test func sourcesListEveryPatternOnce() {
        let c = SongRowCell(row: UUID(), regions: [RowRegion(pattern: 2, from: 0, to: 1, phase: nil),
                                                   RowRegion(pattern: 1, from: 1, to: 2, phase: nil),
                                                   RowRegion(pattern: 2, from: 2, to: 3, phase: nil)])
        #expect(c.sources == [2, 1] && c.splitsSection)
        #expect(!SongRowCell(row: UUID(), pattern: 1).splitsSection && !SongRowCell(row: UUID(), pattern: -1).splitsSection)
    }
}
