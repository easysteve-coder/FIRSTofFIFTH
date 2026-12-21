import Testing
import Foundation
import CoreMIDI
@testable import VintageSequencer

// v1.20.165 — Arrangement, Etappe 2b: je Zeile und Abschnitt eine eigene Quelle (Pattern oder leer)
// und die Phase des Clips (Ab Clip, Durchlaufend, Fortsetzen).

private final class NoteLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [(note: UInt8, ts: MIDITimeStamp)] = []
    func add(_ n: UInt8, _ ts: MIDITimeStamp) { lock.lock(); items.append((n, ts)); lock.unlock() }
    var all: [(note: UInt8, ts: MIDITimeStamp)] { lock.lock(); defer { lock.unlock() }; return items }
}

private let gap: UInt64 = 20_000_000

/// Spur 1 eines Patterns: Step 1 an mit `note`, `steps` Sechzehntel lang.
@MainActor private func arm(_ engine: SequencerEngine, _ pattern: Int, note: Int, steps: Int) {
    let lane = engine.patterns[pattern].tracks[0].lane
    lane.stepCount = steps
    lane.steps[0].isActive = true
    lane.steps[0].notes = [note]
    lane.steps[0].probability = 1.0
}

@MainActor private func run(_ engine: SequencerEngine, song: Song, pulses: Int) -> [(note: Int, pulse: Int)] {
    let log = NoteLog()
    engine.midi._testSendObserver = { b0, b1, b2, _, ts in
        if b0 & 0xF0 == 0x90, b2 > 0 { log.add(b1, ts) }
    }
    engine.replaceSong(song)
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

@Suite(.serialized) struct ArrangementClipTests {

    private func scene(_ p: Int, _ bars: Int, _ rows: [SongRowCell] = []) -> SongScene {
        SongScene(pattern: p, bars: bars, rows: rows)
    }

    // MARK: Zeitstrahl

    /// Abweichende Quelle und leere Zeile: Clips folgen der Spur, nicht dem Abschnitts-Pattern.
    @Test func overridesShapeTheClips() {
        let patterns = Pattern.defaultSlots()
        let row0 = patterns[0].tracks[0].row, row1 = patterns[0].tracks[1].row
        let song = Song(scenes: [scene(0, 1), scene(1, 1, [SongRowCell(row: row0, pattern: 0, phase: nil),
                                                             SongRowCell(row: row1, pattern: -1, phase: nil)])],
                        enabled: true)
        let l = ArrangementLayout.build(song: song, patterns: patterns, fallbackPattern: 0)
        let c0 = l.clips.filter { $0.row == row0 }
        #expect(c0.count == 1 && c0[0].pulses == 192 && c0[0].pattern == 0, "Spur 1 spielt A durch beide Abschnitte")
        #expect(l.clips.filter { $0.row == row1 }.map(\.pulses) == [96], "Spur 2 schweigt im zweiten Abschnitt")
        #expect(l.cells[1].first { $0.row == row0 }?.lead == 96)
        #expect(l.cells[1].contains { $0.row == row1 } == false)
        // Gleiche Szenen mit unterschiedlichen Zeilen verschmelzen nicht.
        let run = song.run(from: 0, playing: 0)
        #expect(run.then == .scene(1))
    }

    /// Vorlauf je Phase: Ab Clip ab Clipanfang, Durchlaufend ab Takt 1, Fortsetzen ab der Kette.
    @Test func phaseLeads() {
        let patterns = Pattern.defaultSlots()
        let row0 = patterns[0].tracks[0].row
        func lead(_ phase: ClipPhase, first: Int) -> Int? {
            let song = Song(scenes: [scene(0, 1, [SongRowCell(row: row0, pattern: first, phase: nil)]),
                                     scene(0, 1, [SongRowCell(row: row0, pattern: 2, phase: phase)])], enabled: true)
            return ArrangementLayout.build(song: song, patterns: patterns, fallbackPattern: 0)
                .cells[1].first { $0.row == row0 }?.lead
        }
        #expect(lead(.clip, first: 0) == 0)
        #expect(lead(.continuous, first: -1) == 96)
        #expect(lead(.resume, first: 0) == 96, "Kette ab Abschnitt 1")
        #expect(lead(.resume, first: -1) == 0, "nach einer Lücke beginnt die Kette neu")
        // Projektvorgabe gilt ohne eigene Phase.
        var song = Song(scenes: [scene(0, 1), scene(1, 1)], enabled: true)
        song.phase = .continuous
        let l = ArrangementLayout.build(song: song, patterns: patterns, fallbackPattern: 0)
        #expect(l.cells[1].first { $0.row == row0 }?.lead == 96)
    }

    /// `rows` und `phase` überstehen Speichern und Laden; ohne Abweichung werden sie nicht geschrieben.
    @Test func rowsAndPhaseRoundTrip() throws {
        let row = UUID()
        var song = Song(scenes: [scene(0, 2, [SongRowCell(row: row, pattern: 3, phase: .resume)])], enabled: true)
        song.phase = .continuous
        let back = try JSONDecoder().decode(Song.self, from: JSONEncoder().encode(song))
        #expect(back == song && back.phase == .continuous)
        let plain = String(data: try JSONEncoder().encode(Song(scenes: [scene(0, 2)])), encoding: .utf8) ?? ""
        #expect(!plain.contains("rows") && !plain.contains("phase"))
    }

    // MARK: Wiedergabe

    /// Spur 1 spielt A (5er) auch im B-Abschnitt weiter (Ab Clip über beide Abschnitte): kein
    /// Neubeginn am Wechsel, B's Spur 1 (Note 72) schweigt.
    @MainActor @Test func clipRunsThroughASectionChange() throws {
        let engine = SequencerEngine()
        arm(engine, 0, note: 60, steps: 5)
        arm(engine, 1, note: 72, steps: 16)
        let row0 = engine.patterns[0].tracks[0].row
        let notes = run(engine, song: Song(scenes: [scene(0, 1), scene(1, 1, [SongRowCell(row: row0, pattern: 0, phase: nil)])],
                                           enabled: true, loops: false), pulses: 192)
        #expect(notes.map(\.pulse) == [0, 30, 60, 90, 120, 150, 180])
        #expect(notes.allSatisfy { $0.note == 60 })
    }

    /// Eigene Taktart je Abschnitt (L2b, v1.20.337): zwei Takte 7/8 über einem 4/4-Pattern dauern 168 Pulse; die
    /// 5er-Spur behält ihr Raster (alle 30 Pulse), am Wechsel auf den 4/4-Abschnitt beginnt sie neu.
    @MainActor @Test func sceneMeterChangesTheSectionLengthNotTheGrid() throws {
        let engine = SequencerEngine()
        arm(engine, 0, note: 60, steps: 5)
        let song = Song(scenes: [SongScene(pattern: 0, bars: 2, meter: TimeSignature(numerator: 7, denominator: 8)),
                                 SongScene(pattern: 0, bars: 1)], enabled: true, loops: false)
        let notes = run(engine, song: song, pulses: 264)
        #expect(notes.map(\.pulse) == [0, 30, 60, 90, 120, 150, 168, 198, 228, 258], "\(notes.map(\.pulse))")
        // Ohne eigene Taktart: ein Lauf über drei 4/4-Takte.
        let engine2 = SequencerEngine()
        arm(engine2, 0, note: 60, steps: 5)
        let plain = run(engine2, song: Song(scenes: [SongScene(pattern: 0, bars: 2), SongScene(pattern: 0, bars: 1)],
                                            enabled: true, loops: false), pulses: 288)
        #expect(plain.map(\.pulse) == stride(from: 0, to: 288, by: 30).map { $0 })
    }

    /// Ohne Abweichung beginnt B am Wechsel (Vergleich zum vorigen Test).
    @MainActor @Test func withoutOverrideTheSectionPatternPlays() throws {
        let engine = SequencerEngine()
        arm(engine, 0, note: 60, steps: 5)
        arm(engine, 1, note: 72, steps: 16)
        let notes = run(engine, song: Song(scenes: [scene(0, 1), scene(1, 1)], enabled: true, loops: false), pulses: 192)
        #expect(notes.map(\.pulse) == [0, 30, 60, 90, 96])
        #expect(notes.last?.note == 72)
    }

    /// Durchlaufend: Spur 1 schweigt in Abschnitt 1 und setzt in Abschnitt 2 an ihrer Lage seit
    /// Takt 1 ein (96 mod 30 = 6 → erster Anschlag auf 120). Ab Clip: auf 96.
    @MainActor @Test func continuousPhaseEntersAtTheSongPosition() throws {
        for (phase, expected) in [(ClipPhase.continuous, [120, 150, 180]), (.clip, [96, 126, 156, 186])] {
            let engine = SequencerEngine()
            arm(engine, 0, note: 60, steps: 5)
            let row0 = engine.patterns[0].tracks[0].row
            let song = Song(scenes: [scene(0, 1, [SongRowCell(row: row0, pattern: -1, phase: nil)]),
                                     scene(0, 1, [SongRowCell(row: row0, pattern: 0, phase: phase)])],
                            enabled: true, loops: false)
            let notes = run(engine, song: song, pulses: 192)
            #expect(notes.map(\.pulse) == expected, "\(phase)")
        }
    }

    /// Fortsetzen: Spur 1 wechselt von A (Note 60) auf C (Note 64, ebenfalls 5er); C setzt die Lage
    /// fort (Kette ab Takt 1) statt neu zu beginnen: 120, nicht 96.
    @MainActor @Test func resumePhaseContinuesAcrossASourceChange() throws {
        let engine = SequencerEngine()
        arm(engine, 0, note: 60, steps: 5)
        arm(engine, 2, note: 64, steps: 5)
        let row0 = engine.patterns[0].tracks[0].row
        let song = Song(scenes: [scene(0, 1), scene(0, 1, [SongRowCell(row: row0, pattern: 2, phase: .resume)])],
                        enabled: true, loops: false)
        let notes = run(engine, song: song, pulses: 192)
        #expect(notes.map(\.pulse) == [0, 30, 60, 90, 120, 150, 180])
        #expect(notes.filter { $0.pulse >= 96 }.allSatisfy { $0.note == 64 })
    }
}

// Nachprüfung (Codex-Review Stream/Arrangement, v1.20.167).
@Suite struct ArrangementReviewTests {

    /// ARR-01: zwei Sprünge vor derselben Grenze — der bestätigte Ausgang bleibt der laufende Lauf.
    @Test func secondJumpKeepsTheConfirmedRun() {
        var p = SongPlanner()
        p.beginRun(scene: 0, pulse: 0)
        p.jump(scene: 1, offset: 0, at: 96)
        p.jump(scene: 2, offset: 0, at: 96)
        #expect(p.previousRun?.scene == 0)
        #expect(p.runStart == 2)
    }

    /// Architektur 12/2026 A7: eine lang fortgeschriebene Linie bleibt nach dem Nachziehen begrenzt; der bestätigte
    /// Schritt selbst und die Zukunft bleiben lesbar.
    @Test func ledgerPrunesConfirmedSteps() throws {
        var l = PlanLedger()
        l.beginSession()
        for serial in 0..<10_000 {
            var steps: [Int: PlanLedger.Entry] = [:]
            for k in 1...16 { steps[serial + k] = (0, 0, (serial + k) * 96, 0, true, 0) }
            _ = l.record(steps, serial: serial, bindings: [serial + 16: [UUID()]])
            l.prune(before: serial)
        }
        #expect(l.lines.count == 1)
        let line = try #require(l.lines.first)
        #expect(line.steps.count <= 17 && line.bindings.count <= 17, "\(line.steps.count) \(line.bindings.count)")
        #expect(line.steps[9_999] != nil && line.steps[10_015] != nil)
    }

    /// ARR-05: anderer Einstieg oder anderer Übergang auf demselben Puls ist eine neue Plan-Linie.
    @Test func ledgerSeparatesOffsetAndSequential() {
        var l = PlanLedger()
        l.beginSession()
        let first = l.record([1: (0, 0, 96, 96, false, 0)], serial: 0)
        let same = l.record([1: (0, 0, 96, 96, false, 0)], serial: 0)
        let offset = l.record([1: (0, 0, 96, 192, false, 0)], serial: 0)
        let sequential = l.record([1: (0, 0, 96, 192, true, 0)], serial: 0)
        let content = l.record([1: (0, 0, 96, 192, true, 7)], serial: 0)
        #expect(first && !same && offset && sequential && content)
    }

    /// ARR-02: Zulassung nach Identitäten — drei Abschnitte mit je 100 eigenen Spuren passen nicht
    /// zu dritt in 256 Slots; der nächste Abschnitt wird immer zugelassen.
    @Test func admissionCountsSectionIdentities() {
        let ids = (0..<4).map { _ in Set((0..<100).map { _ in UUID() }) }
        var p = SongPlanner()
        p.beginRun(scene: 0, pulse: 0)
        let song = Song(scenes: (0..<4).map { _ in SongScene(pattern: 0, bars: 1,
                                                           rows: [SongRowCell(row: UUID(), pattern: -1, phase: nil)]) },
                        enabled: true, loops: false)
        // Gleiche Basis: der alte Zähler sähe ein Pattern und plante alles.
        _ = p.schedule(song: song, playing: 0, patternCount: 16, maxDistinct: 4,
                       identities: { ids[$0] }, occupied: ids[0], slotBudget: 256)
        #expect(p.plan.count == 1, "100 + 100 + 100 > 256: nur der nächste Abschnitt")
        #expect(p.planEndPulse >= 0)
    }

    /// ARR-04: ein Clip endet am Taktartwechsel; die Striche rechnen in der Taktart des Abschnitts.
    @Test func clipsSplitAtMeterChanges() {
        let patterns = Pattern.defaultSlots()
        patterns[1].timeSignature = TimeSignature(numerator: 7, denominator: 8)
        let row0 = patterns[0].tracks[0].row
        let song = Song(scenes: [SongScene(pattern: 0, bars: 1),
                                 SongScene(pattern: 1, bars: 1, rows: [SongRowCell(row: row0, pattern: 0, phase: nil)])],
                        enabled: true)
        let l = ArrangementLayout.build(song: song, patterns: patterns, fallbackPattern: 0)
        #expect(l.clips.filter { $0.row == row0 }.count == 2)
    }

    /// R2-04: Bindungen einer abgelösten Linie bleiben, bis der Tick die Schritte hinter sich hat.
    @Test func ledgerKeepsBindingsOfSupersededLines() {
        var l = PlanLedger()
        l.beginSession()
        let u = UUID(), v = UUID()
        _ = l.record([1: (1, 1, 96, 0, true, 1)], serial: 0, bindings: [1: [u]])
        _ = l.record([1: (1, 1, 96, 0, true, 2)], serial: 0, bindings: [1: [v]])   // Quelle U → V
        #expect(l.plannedBindings(after: 0) == [u, v])
        #expect(l.plannedBindings(after: 1).isEmpty)
    }

    /// R2-03: ein Abschnitt hat höchstens `maxTracksPerPattern` Bindungen, auch mit vielen Zusatzzeilen.
    @MainActor @Test func sectionBindingsStayWithinOnePatternBudget() {
        let engine = SequencerEngine()
        let limit = SequencerEngine.maxTracksPerPattern
        let a = engine.patterns[0], b = engine.patterns[1]
        a.tracks = (0..<100).map { TrackData(name: "A\($0)") }
        b.tracks = (0..<100).map { TrackData(name: "B\($0)") }
        let rows = b.tracks.map { SongRowCell(row: $0.row, pattern: 1, phase: nil) }
        engine.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1, rows: rows)], enabled: true))
        let ids = engine.sectionRuntimeIDs(0, layout: engine.arrangementLayout())
        #expect(ids.count == limit)
    }

    /// R2-05: Song im Lauf ein — erst am Taktstrich gilt die Lage im Stück (0); Song aus — −1.
    @MainActor @Test func songOnAndOffMoveTheSongPositionAtTheAnchors() throws {
        let engine = SequencerEngine()
        // Seit Plan A3 schaltet nur der Fokus den Modus (im Stillstand). Im Lauf steigt der Song ein, sobald der erste
        // Abschnitt entsteht.
        engine.replaceSong(Song(scenes: [], enabled: true))
        engine.setClockMode(.external)
        engine.play()
        defer { engine.stop() }
        let gap: UInt64 = 20_000_000
        let t0 = mach_absolute_time() + 5_000_000_000
        func anchor() -> Int {
            let w = engine.rack.barClock.window()
            return [w.a0, w.a1, w.a2, w.a3].filter(\.isValid).max { $0.bar < $1.bar }?.songPulse ?? -2
        }
        var seen: [Int] = []
        for p in 0..<(3 * 96 + 1) {
            if p == 10 { engine.setSongUndoable(Song(scenes: [SongScene(pattern: 0, bars: 4)], enabled: true), actionName: "") }

            engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap)
            if p % 96 == 0 { seen.append(anchor()) }
            if p % 48 == 47 { engine.publishSnapshot() }
        }
        // Verlassen im Lauf gibt es seit Plan A3 nicht mehr (Löschen des laufenden Abschnitts hält an).
        #expect(seen == [-1, 0, 96, 192])
    }

    /// R3-01/03: eine abgelöste Linie ist erreichbar, bis ein nach der Ablösung begonnener Tick fertig
    /// ist oder Main ihren Stempel nachgezogen hat; nur ihr nächster Schritt hält Slots.
    @Test func supersededLinesStayReachableUntilTheTickMovedOn() {
        var l = PlanLedger()
        l.beginSession()
        let b1 = UUID(), b2 = UUID(), c1 = UUID()
        _ = l.record([1: (1, 1, 96, 0, true, 1), 2: (2, 2, 192, 0, true, 1)], serial: 0, bindings: [1: [b1], 2: [b2]])
        l.markPublished(tickStarted: 10)
        _ = l.record([1: (3, 3, 96, 0, false, 3)], serial: 0, bindings: [1: [c1]], tickDone: 99)
        #expect(l.plannedBindings(after: 0, tickDone: 99) == [b1, c1], "vor der Veröffentlichung erreichbar (R4-02)")
        l.markPublished(tickStarted: 20)
        #expect(l.plannedBindings(after: 0, tickDone: 20) == [b1, c1], "nur der nächste Schritt der alten Linie")
        #expect(l.plannedBindings(after: 0, tickDone: 22) == [c1], "nach einem vollständigen späteren Tick frei")
        #expect(l.reachableSuperseded(tickDone: 22, stampPlan: nil).isEmpty)
        let oldID = l.lines.first!.id
        #expect(l.reachableSuperseded(tickDone: 22, stampPlan: oldID & 0xFFF) == [oldID], "Stempel zeigt auf sie")
    }

    /// R4-02: erreichbare abgelöste Linien fallen nie aus dem Ledger, auch über die Aufbewahrungsgrenze.
    @Test func reachableLinesAreNeverPruned() {
        var l = PlanLedger()
        l.beginSession()
        for k in 0..<(PlanLedger.keptLines + 3) {
            _ = l.record([1: (k, k, 96, 0, false, k)], serial: 0, tickDone: 0)
            l.markPublished(tickStarted: 5)                 // Tick steht: tickDone 0 < 5 + 2
        }
        #expect(l.lines.count == PlanLedger.keptLines + 3)
        _ = l.record([1: (99, 99, 96, 0, false, 99)], serial: 0, tickDone: 100)
        #expect(l.lines.count == PlanLedger.keptLines, "unerreichbare fallen weg")
    }

    /// Codex 95-4: eine Zeile mit zwei Quellen füllt den Abschnitt bis zur Grenze — eine weitere Spur wird abgelehnt,
    /// obwohl jedes Pattern für sich noch Platz hätte. Gegenprobe ohne zweite Quelle.
    @MainActor @Test func newTrackRespectsSectionCapacity() {
        let n = SequencerEngine.maxTracksPerPattern
        func setUp(twoSources: Bool) -> SequencerEngine {
            let e = SequencerEngine()
            e.patterns[0].tracks = (0..<(n - 1)).map { TrackData(name: "A\($0)") }
            let r0 = e.patterns[0].tracks[0].row
            let b = TrackData(name: "B"); b.row = r0
            e.patterns[1].tracks = [b]
            let cell = twoSources
                ? SongRowCell(row: r0, regions: [RowRegion(pattern: 0, from: 0, to: 1, phase: nil),
                                                 RowRegion(pattern: 1, from: 1, to: 2, phase: nil)])
                : SongRowCell(row: r0, pattern: 0)
            e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 2, rows: [cell])], enabled: true))
            return e
        }
        let full = setUp(twoSources: true)
        #expect(full.addTrack().isEmpty, "Abschnitt voll")
        #expect(full.patterns[0].tracks.count == n - 1)
        #expect(!setUp(twoSources: false).addTrack().isEmpty, "Gegenprobe")
    }

    /// R4-01: A und B belegen alle Slots, positioniert wird auf C. C wird nicht ausführbar veröffentlicht,
    /// solange die alte Linie (B) erreichbar ist; ohne rechtzeitiges Nachveröffentlichen spielt A am
    /// Grenzpuls weiter, danach wechselt der Tick am nächsten Taktstrich mit voller Belegung auf C.
    @MainActor @Test func starvedTargetIsNeverExecutable() throws {
        let engine = SequencerEngine()
        let n = SequencerEngine.maxTracksPerPattern
        while engine.patterns.count < 3 { engine.patterns.append(Pattern(name: "X", trackCount: 1)) }
        for (k, p) in engine.patterns.prefix(3).enumerated() { p.tracks = (0..<n).map { TrackData(name: "P\(k)-\($0)") } }
        engine.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 1, bars: 1),
                                         SongScene(pattern: 2, bars: 1)], enabled: true))
        engine.setClockMode(.external)
        engine.play()
        defer { engine.stop(); engine.songState.startBar = 0 }
        let gap: UInt64 = 20_000_000
        let t0 = mach_absolute_time() + 5_000_000_000
        for p in 0..<10 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        #expect(engine._rt1PublishedBundle()?.queued != nil, "B geplant")
        engine._locateSong(bar: 2, atPulse: 96)            // Sprung auf C (Takt 3)
        #expect(engine._lastPlanCut == 0, "C noch ohne alle Slots: nicht ausführbar")
        #expect(engine._rt1PublishedBundle()?.queued == nil)
        // Kein Main-Rückruf bis über den Grenzpuls: A spielt weiter, nichts Halbes.
        for p in 10..<100 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        engine.publishSnapshot()
        #expect(engine.currentPatternIndex == 0)
        #expect(engine._lastPlanCut == nil, "alte Linie unerreichbar, Slots frei")
        let b = try #require(engine._rt1PublishedBundle())
        let q = try #require(b.queued)
        #expect(q.tracks.count == n && q.tracks.allSatisfy { $0.slot >= 0 })
        for p in 100..<200 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        engine.publishSnapshot()
        #expect(engine.currentPatternIndex == 2, "am nächsten Taktstrich auf C")
    }

    /// R5-02: endlicher Song, C ist die letzte Szene. Der Sprung auf C wird erst einen Takt später
    /// ausführbar; C spielt dann einen vollen Takt, das Songende folgt genau einmal danach.
    @MainActor @Test func delayedEntrySpendsItsFullRunBeforeTheSongEnds() throws {
        let engine = SequencerEngine()
        let n = SequencerEngine.maxTracksPerPattern
        while engine.patterns.count < 3 { engine.patterns.append(Pattern(name: "X", trackCount: 1)) }
        for (k, p) in engine.patterns.prefix(3).enumerated() { p.tracks = (0..<n).map { TrackData(name: "P\(k)-\($0)") } }
        engine.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 1, bars: 1),
                                         SongScene(pattern: 2, bars: 1)], enabled: true, loops: false))
        engine.setClockMode(.external)
        engine.play()
        defer { engine.stop(); engine.songState.startBar = 0 }
        let gap: UInt64 = 20_000_000
        let t0 = mach_absolute_time() + 5_000_000_000
        func drive(_ r: Range<Int>) { for p in r { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) } }
        drive(0..<10)
        engine._locateSong(bar: 2, atPulse: 96)
        #expect(engine._lastPlanCut == 0)
        #expect(engine._rt1PublishedBundle()?.stopAtPulse == -1, "gekürzter Plan ohne Songende")
        drive(10..<100)
        #expect(engine._songEndStopCount == 0)
        engine.publishSnapshot()                            // nachgeholt: C auf 96, Ende 192 (Plan)
        #expect(engine._lastPlanCut == nil)
        drive(100..<193)
        #expect(engine._songEndStopCount == 0, "C beginnt auf 192 statt dem Ende")
        engine.publishSnapshot()
        #expect(engine.currentPatternIndex == 2)
        drive(193..<288)
        #expect(engine._songEndStopCount == 0, "C spielt einen vollen Takt")
        drive(288..<300)
        #expect(engine._songEndStopCount == 1)
    }

    /// R5-05: ohne Tick-Fortschritt wartet der Auftrag (erst 5 ms, nach 1 s 100 ms), solange der
    /// Transport in derselben Sitzung läuft; Stopp beendet ihn.
    @MainActor @Test func rebindWaitsWhileTheTickStandsAndEndsOnStop() throws {
        #expect(SequencerEngine.rebindDelayMs(attempt: 0) == 5)
        #expect(SequencerEngine.rebindDelayMs(attempt: 199) == 5)
        #expect(SequencerEngine.rebindDelayMs(attempt: 200) == 100)
        let engine = SequencerEngine()
        let n = SequencerEngine.maxTracksPerPattern
        while engine.patterns.count < 3 { engine.patterns.append(Pattern(name: "X", trackCount: 1)) }
        for (k, p) in engine.patterns.prefix(3).enumerated() { p.tracks = (0..<n).map { TrackData(name: "P\(k)-\($0)") } }
        engine.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 1, bars: 1),
                                         SongScene(pattern: 2, bars: 1)], enabled: true))
        engine.setClockMode(.external)
        engine.play()
        defer { engine.songState.startBar = 0 }
        let t0 = mach_absolute_time() + 5_000_000_000
        for p in 0..<10 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * 20_000_000) }
        engine._locateSong(bar: 2, atPulse: 96)
        #expect(engine._lastPlanCut == 0)
        #expect(engine._rebindPending)
        for _ in 0..<300 { #expect(engine._runRebind() == false) }   // Tick steht: weiter warten
        engine.stop()
        #expect(engine._runRebind() == true, "Stopp beendet den Auftrag")
    }

    /// R6a-03: ein Auftrag der vorigen Sitzung blockiert den der neuen nicht und publiziert nichts für sie;
    /// der Auftrag der neuen Sitzung übernimmt C ohne manuelles Veröffentlichen.
    @MainActor @Test func rebindOfANewSessionSurvivesTheOldCallback() async throws {
        let engine = SequencerEngine()
        let n = SequencerEngine.maxTracksPerPattern
        while engine.patterns.count < 3 { engine.patterns.append(Pattern(name: "X", trackCount: 1)) }
        for (k, p) in engine.patterns.prefix(3).enumerated() { p.tracks = (0..<n).map { TrackData(name: "P\(k)-\($0)") } }
        engine.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 1, bars: 1),
                                         SongScene(pattern: 2, bars: 1)], enabled: true))
        var callbacks: [() -> Void] = []
        engine._rebindScheduler = { callbacks.append($0) }
        engine.setClockMode(.external)
        defer { engine.stop(); engine.songState.startBar = 0 }
        let gap: UInt64 = 20_000_000
        // Sitzung S: gekürzt, Auftrag eingeplant, nicht zugestellt.
        engine.play()
        var t0 = mach_absolute_time() + 5_000_000_000
        for p in 0..<10 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        engine._locateSong(bar: 2, atPulse: 96)
        #expect(engine._lastPlanCut == 0)
        #expect(callbacks.count == 1)
        engine.stop()
        engine.songState.startBar = 0
        for _ in 0..<300 where engine.isPlaying { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(!engine.isPlaying)
        // Sitzung S′: dieselbe Lage, eigener Auftrag trotz ausstehendem alten.
        engine.play()
        for _ in 0..<300 where !engine.isPlaying { try await Task.sleep(nanoseconds: 10_000_000) }
        t0 = mach_absolute_time() + 5_000_000_000
        for p in 0..<10 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        engine._locateSong(bar: 2, atPulse: 96)
        #expect(engine._lastPlanCut == 0)
        #expect(callbacks.count == 2, "neue Sitzung plant ihren eigenen Auftrag")
        let published = engine._s01PublishCount
        callbacks[0]()                                      // alter Rückruf: nichts
        #expect(engine._s01PublishCount == published)
        #expect(engine._rebindPending)
        for p in 10..<20 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        callbacks[1]()                                      // Slots frei: C wird übernommen
        #expect(engine._lastPlanCut == nil)
        #expect(engine._rt1PublishedBundle()?.queued?.tracks.allSatisfy { $0.slot >= 0 } == true)
        for p in 20..<150 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }   // C ab 96 (danach wieder A ab 192)
        engine.publishSnapshot()
        #expect(engine.currentPatternIndex == 2)
        // Stopp beendet den Auftrag derselben Sitzung.
        engine._locateSong(bar: 1, atPulse: 192)
        engine.stop()
        for c in callbacks.dropFirst(2) { c() }
        #expect(!engine._rebindPending)
    }
}
