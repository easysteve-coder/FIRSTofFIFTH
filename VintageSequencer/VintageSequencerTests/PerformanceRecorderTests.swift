import Testing
import Foundation
import Atomics
@testable import VintageSequencer

/// Performance aufnehmen (v1.20.258, Etappe 7; nach Codex 33 v1.20.259).
@MainActor
struct PerformanceRecorderTests {
    private func shape(_ s: [SongScene]) -> [String] {
        s.map { "\($0.pattern):\($0.bars)" + ($0.rows.isEmpty ? "" : "-" + String($0.rows.count)) }
    }
    private func run(_ t: PerformanceTake, song: Song = Song(), muted: [Int: Set<UUID>] = [:],
                     ppb: @escaping (Int) -> Int = { _ in 96 }) -> PerformanceTake.Result {
        t.apply(to: song, currentMuted: muted, pulsesPerBar: ppb)
    }

    @Test func patternSwitchesBecomeSections() {
        var t = PerformanceTake(startPattern: 0, startMuted: [:])
        t.events = [(192, .pattern(1)), (384, .pattern(0))]
        t.endPulse = 480
        let r = run(t)
        #expect(shape(r.song.scenes) == ["0:2", "1:2", "0:1"])
        #expect(r.song.enabled && r.unmute.isEmpty && r.dropped == 0)
    }

    @Test func aSwitchAtTheVeryStartReplacesTheStartPattern() {
        var t = PerformanceTake(startPattern: 0, startMuted: [:])
        t.events = [(0, .pattern(1))]
        t.endPulse = 192
        #expect(shape(run(t).song.scenes) == ["1:2"])
    }

    @Test func barsFollowThePatternMeter() {
        var t = PerformanceTake(startPattern: 0, startMuted: [:])
        t.events = [(168, .pattern(1))]
        t.endPulse = 168 + 96
        #expect(shape(run(t, ppb: { $0 == 0 ? 84 : 96 }).song.scenes) == ["0:2", "1:1"])
    }

    @Test func mutesBecomeSilentRowsWithoutTouchingThePattern() {
        let row = UUID()
        var t = PerformanceTake(startPattern: 0, startMuted: [:])
        t.events = [(100, .mute(pattern: 0, row: row, muted: true)), (200, .mute(pattern: 0, row: row, muted: false))]
        t.endPulse = 288
        let r = run(t)
        #expect(shape(r.song.scenes) == ["0:1", "0:1-1", "0:1"])
        #expect(r.song.scenes[1].rows == [SongRowCell(row: row, pattern: -1, phase: nil)])
        #expect(r.unmute.isEmpty, "jetzt hörbar: nichts zu entstummen")
    }

    @Test func endingMutedUnmutesButKeepsEarlierSectionsSilent() {
        // Spur endet stumm, klang aber in der Aufnahme; ein bisheriger Abschnitt mit Pattern 0 schwieg über ihr Mute.
        let row = UUID()
        var t = PerformanceTake(startPattern: 0, startMuted: [:])
        t.events = [(192, .mute(pattern: 0, row: row, muted: true))]
        t.endPulse = 288
        let before = Song(scenes: [SongScene(pattern: 0, bars: 4), SongScene(pattern: 1, bars: 2)], enabled: false)
        let r = run(t, song: before, muted: [0: [row]])
        #expect(r.unmute == [0: [row]])
        #expect(r.song.scenes[0].cell(for: row) == SongRowCell(row: row, pattern: -1, phase: nil), "bisher stumm, bleibt stumm")
        #expect(r.song.scenes[1].cell(for: row) == nil, "anderes Pattern: unberührt")
        #expect(shape(Array(r.song.scenes.dropFirst(2))) == ["0:2", "0:1-1"])
    }

    /// Codex R1d-1: In einer Zelle mit zwei Quellen schweigt beim Entstummen nur die Region des entstummten Patterns; die
    /// andere Quelle bleibt mit Ende und Schnitt — gleich, in welcher Reihenfolge.
    @Test func unmutingKeepsTheOtherSourceOfACell() {
        let row = UUID()
        for regions in [[RowRegion(pattern: 0, from: 0, to: 1, phase: nil), RowRegion(pattern: 1, from: 1, to: 2, phase: .clip, cut: true)],
                        [RowRegion(pattern: 1, from: 0, to: 1, phase: nil), RowRegion(pattern: 0, from: 1, to: 2, phase: nil)]] {
            var t = PerformanceTake(startPattern: 0, startMuted: [:])
            t.events = [(192, .mute(pattern: 0, row: row, muted: true))]
            t.endPulse = 288
            let before = Song(scenes: [SongScene(pattern: 0, bars: 2, rows: [SongRowCell(row: row, regions: regions)])], enabled: false)
            let r = run(t, song: before, muted: [0: [row]])
            #expect(r.unmute == [0: [row]])
            #expect(r.song.scenes[0].cell(for: row)?.regions == regions.filter { $0.pattern == 1 }, "\(regions)")
        }
    }

    @Test func neverMutesARowAnew() {
        // Zu Beginn stumm, nie gehört: bleibt über das Pattern stumm, keine Zellen, kein Entstummen.
        let row = UUID()
        var t = PerformanceTake(startPattern: 0, startMuted: [0: [row]])
        t.events = [(100, .mute(pattern: 0, row: row, muted: false)), (110, .mute(pattern: 0, row: row, muted: true))]
        t.endPulse = 192
        let r = run(t, muted: [0: [row]])
        #expect(r.unmute.isEmpty)
        #expect(r.song.scenes.allSatisfy { $0.rows.isEmpty })
    }

    @Test func droppedSectionsDoNotUnmute() {
        let row = UUID()
        var t = PerformanceTake(startPattern: 0, startMuted: [:])
        t.events = [(96, .pattern(1)), (100, .mute(pattern: 1, row: row, muted: true))]
        t.endPulse = 288
        let full = Song(scenes: Array(repeating: SongScene(pattern: 2, bars: 1), count: Song.maxScenes - 1), enabled: true)
        let r = run(t, song: full, muted: [1: [row]])
        #expect(r.appended == 1 && r.dropped == 1)
        #expect(r.unmute.isEmpty, "Lauf von Pattern 1 fiel weg")
    }

    @Test func aChangeAtTheEndIsNotHeardAndNotToggled() {
        // Eine Meldung ab der Endlage wurde nicht mehr gespielt (v1.20.264).
        let row = UUID()
        var t = PerformanceTake(startPattern: 0, startMuted: [:])
        t.events = [(192, .mute(pattern: 0, row: row, muted: true))]
        t.endPulse = 192
        let r = run(t, muted: [0: [row]])
        #expect(r.unmute.isEmpty)
        #expect(shape(r.song.scenes) == ["0:2"])
    }

    // MARK: Aufnahme aus den Meldungen des Takt-Threads

    private func rep(_ pulse: Int, _ pattern: Int, _ stamp: UInt32, start: Bool = false) -> PerformanceReport {
        PerformanceReport(key: 1, pulse: pulse, pattern: pattern, stamp: stamp, start: start)
    }

    private static let fixed = PatternStructure(tracks: [], rows: [], meter: .common)
    private func ps(_ muted: [Int: Set<UUID>], _ solo: Set<Int>) -> PerformanceState {
        .init(muted: muted, solo: solo, structure: [0: Self.fixed, 1: Self.fixed, 2: Self.fixed])
    }

    private func built(_ r: SequencerEngine.BuildResult) -> SequencerEngine.BuiltTake? {
        if case .take(let b) = r { return b } else { return nil }
    }

    @Test func reportsBuildTheTakeFromWhatWasPlayed() {
        let x = UUID(), y = UUID()
        let states: [UInt32: PerformanceState] = [
            1: ps([:], []),
            2: ps([0: [x], 1: [y]], []),        // y in Pattern 1, während 0 klingt: nicht gehört
        ]
        let reports = [rep(0, 0, 1, start: true), rep(96, 0, 2), rep(192, 1, 2)]
        let b = built(SequencerEngine.buildTake(reports, endPulse: 288, states: states))
        #expect(b?.take.startPattern == 0 && b?.take.startPulse == 0)
        #expect(b?.take.events.count == 3, "x stumm bei 96, Wechsel bei 192, y stumm bei 192")
        #expect(b?.heard[0] == [x] && b?.heard[1] == [y])
    }

    @Test func noTakeBeforeTheStartReportOrWithAnUnknownState() {
        if case .none = SequencerEngine.buildTake([rep(0, 0, 1)], endPulse: 96, states: [1: ps([:], [])]) {} else {
            Issue.record("ohne Beginn keine Aufnahme")
        }
        if case .unknown = SequencerEngine.buildTake([rep(0, 0, 9, start: true)], endPulse: 96, states: [:]) {} else {
            Issue.record("unbekannte Kennung: sichtbar verworfen")
        }
    }

    @Test func soloPlayedFromTheStartIsSeen() {
        let b = built(SequencerEngine.buildTake([rep(0, 0, 1, start: true)], endPulse: 96,
                                                states: [1: ps([:], [0])]))
        #expect(b?.solo == [0])
    }

    @Test func reportsAfterTheEndAreIgnored() {
        let x = UUID()
        let states: [UInt32: PerformanceState] = [1: ps([:], []), 2: ps([0: [x]], [0])]
        let b = built(SequencerEngine.buildTake([rep(0, 0, 1, start: true), rep(96, 0, 2)], endPulse: 96, states: states))
        #expect(b?.take.events.isEmpty == true && b?.solo.isEmpty == true && b?.heard[0] == nil)
    }

    @Test func theTickReportsStartAndHeardMutesOnly() {
        // Durchlauf über den Takt-Thread: Beginn am Taktstrich, Stumm-Änderung ab dem nächsten gespielten Puls,
        // nach dem letzten Tick keine Meldung mehr (Eingaben nach dem Stopp, R36-03).
        let e = SequencerEngine()
        let x = e.patterns[0].tracks[0], y = e.patterns[0].tracks[1]
        e._rt1SetupRuntimesForTest()
        _ = e.perfReports.drain()
        let key = UInt64(e._testSession) << 32 | 1
        e.perfListen.store(key, ordering: .releasing)
        e.performance.begin(session: e._testSession, document: e.documentEpoch, key: key)
        let gap = HostTime.nanosToMachTime(UInt64(60.0 / (e.bpm * 24.0) * 1_000_000_000))
        let t0 = mach_absolute_time() + 2_000_000_000
        for p in 0..<100 { e.clockTick(at: t0 + UInt64(p) * gap) }
        x.isMuted = true
        e.publishSnapshot()
        for p in 100..<192 { e.clockTick(at: t0 + UInt64(p) * gap) }
        y.isMuted = true                                     // nach dem letzten Tick: nicht gespielt
        e.publishSnapshot()
        let reports = e.perfReports.drain()
        #expect(reports.count == 2 && reports.first?.start == true && reports.first?.pulse == 0)
        #expect(reports.last?.pulse == 100)
        let b = built(SequencerEngine.buildTake(reports, endPulse: 192, states: e.performanceStates))
        #expect(b?.take.events.count == 1)
        #expect(b?.heard[0] == [x.row], "y wurde nie gehört")
    }

    @Test func aNewTakeInTheSameSessionStartsAgainAtTheNextBar() {
        // R37-01: Taste aus und wieder an im selben Lauf: neue Aufnahmekennung, neuer Beginn am Taktstrich.
        let e = SequencerEngine()
        e._rt1SetupRuntimesForTest()
        _ = e.perfReports.drain()
        let gap = HostTime.nanosToMachTime(UInt64(60.0 / (e.bpm * 24.0) * 1_000_000_000))
        let t0 = mach_absolute_time() + 2_000_000_000
        let k1 = UInt64(e._testSession) << 32 | 1, k2 = UInt64(e._testSession) << 32 | 2
        e.perfListen.store(k1, ordering: .releasing)
        for p in 0..<120 { e.clockTick(at: t0 + UInt64(p) * gap) }
        e.perfListen.store(k2, ordering: .releasing)
        for p in 120..<200 { e.clockTick(at: t0 + UInt64(p) * gap) }
        let r = e.perfReports.drain()
        #expect(r.filter(\.start).map(\.key) == [k1, k2])
        #expect(r.first { $0.key == k2 && $0.start }?.pulse == 192, "nächster Taktstrich")
    }

    @Test func anUnchangedHeardRowChangedAfterStopRefuses() {
        // R37-02: x klang durchgehend (kein Ereignis), wurde nach dem Stopp stumm geschaltet.
        let e = SequencerEngine()
        let x = e.patterns[0].tracks[0]
        x.isMuted = true
        var t = PerformanceTake(startPattern: 0, startMuted: [:])
        t.endPulse = 192
        e.commitPerformance(t, document: e.documentEpoch, heard: [:])
        #expect(e.song.scenes.isEmpty && x.isMuted, "Eingabe bleibt, nichts übernommen")
    }

    @Test func undoKeepsThePerformanceApartOnBothSides() {
        // R37-04: ein Ereignis (Gruppe von Hand): Schritt davor, Performance, Song-Bearbeitung danach.
        let e = SequencerEngine()
        let um = DocumentUndoManager()
        um.groupsByEvent = false
        um.engine = e
        e.undoManager = um
        let td = e.patterns[0].tracks[0], other = e.patterns[0].tracks[1]
        td.isMuted = true
        var t = PerformanceTake(startPattern: 0, startMuted: [:])
        t.events = [(96, .mute(pattern: 0, row: td.row, muted: true))]
        t.endPulse = 192
        um.beginUndoGrouping()
        ModelWriter().apply(.setName(trackID: other.id, old: other.name, new: "Take"), to: other, undoManager: um)
        e.commitPerformance(t, document: e.documentEpoch)
        var s = e.song; s.scenes[0].bars = 3
        e.setSongUndoable(s, actionName: "Edit")
        um.endUndoGrouping()
        um.undo()
        #expect(e.song.scenes.first?.bars == 1 && !td.isMuted, "nur die Song-Bearbeitung")
        um.undo()
        #expect(e.song.scenes.isEmpty && td.isMuted && other.name == "Take", "dann die Performance")
        um.undo()
        #expect(other.name != "Take")
    }

    @Test func aPatternWhoseBuildChangedWhilePlayingAgainIsRefused() {
        // R38-01: A spielt mit Spur X, danach eine Fassung von A ohne X (gehört) → nicht darstellbar.
        let x = UUID(), y = UUID()
        let withX = PatternStructure(tracks: [x, y], rows: [x, y], meter: .common)
        let withoutX = PatternStructure(tracks: [y], rows: [y], meter: .common)
        let states: [UInt32: PerformanceState] = [
            1: .init(muted: [:], solo: [], structure: [0: withX, 1: withoutX]),
            2: .init(muted: [:], solo: [], structure: [0: withoutX, 1: withoutX]),
        ]
        let r1 = SequencerEngine.buildTake([rep(0, 0, 1, start: true), rep(96, 1, 2)], endPulse: 192, states: states)
        if case .take(let b) = r1 { #expect(b.structure[0] == withX, "A wie gehört, nicht wie das Modell danach") }
        else { Issue.record("A nur einmal gespielt: übernehmbar, Vergleich beim Abschluss") }
        let r2 = SequencerEngine.buildTake([rep(0, 0, 1, start: true), rep(96, 1, 2), rep(192, 0, 2)], endPulse: 288, states: states)
        if case .changed = r2 {} else { Issue.record("A in zwei Fassungen: verweigert") }
    }

    @Test func aBuildDifferentFromTheModelRefusesTheCommit() {
        // R38-01: gehörter Aufbau von A hatte eine Spur, die das Modell jetzt nicht mehr hat.
        let e = SequencerEngine()
        let now = e.currentPerformanceState().structure[0]!
        var heardA = now; heardA.tracks.append(UUID()); heardA.rows.append(UUID())
        var t = PerformanceTake(startPattern: 0, startMuted: [:])
        t.endPulse = 192
        e.commitPerformance(t, document: e.documentEpoch, heard: e.mutedRows(), structure: [0: heardA])
        #expect(e.song.scenes.isEmpty)
        e.commitPerformance(t, document: e.documentEpoch, heard: e.mutedRows(), structure: [0: now])
        #expect(e.song.scenes.count == 1, "gleicher Aufbau: übernommen")
    }

    @Test func aVersionAfterTheStopCommandIsRefused() {
        // R36-03: im aufgeschobenen Abschluss gespielte Fassung mit späterer Kennung als beim Stopp-Befehl.
        let states: [UInt32: PerformanceState] = [1: ps([:], []), 2: ps([:], [])]
        let r = SequencerEngine.buildTake([rep(0, 0, 1, start: true), rep(96, 0, 2)], endPulse: 192, states: states, stampAtStop: 1)
        if case .changed = r {} else { Issue.record("nach dem Stopp-Befehl: verweigert") }
    }

    @Test func aStartVersionAfterTheStopCommandOrFrozenIsRefused() {
        // R39-01: auch die erste Meldung unterliegt der Stoppschranke; R39-03: eine gefrorene Fassung ist nicht darstellbar.
        var frozen = ps([:], []); frozen.frozen = true
        let states: [UInt32: PerformanceState] = [1: ps([:], []), 2: ps([:], []), 3: frozen]
        if case .changed = SequencerEngine.buildTake([rep(96, 0, 2, start: true)], endPulse: 96.5, states: states, stampAtStop: 1) {} else {
            Issue.record("Beginn nach dem Stopp-Befehl: verweigert")
        }
        if case .frozen = SequencerEngine.buildTake([rep(0, 0, 1, start: true), rep(96, 0, 3)], endPulse: 192, states: states) {} else {
            Issue.record("gefroren gehört: verweigert")
        }
    }

    @Test func theFirstRegistrationOfAnAutomaticGroupCounts() {
        // R39-02: die erste Registrierung öffnet die Ereignisgruppe selbst; sie zählt trotzdem als belegt.
        let e = SequencerEngine()
        let um = DocumentUndoManager()
        um.engine = e
        e.undoManager = um
        let td = e.patterns[0].tracks[0], other = e.patterns[0].tracks[1]
        td.isMuted = true
        ModelWriter().apply(.setName(trackID: other.id, old: other.name, new: "Take"), to: other, undoManager: um)
        #expect(um.groupingLevel == 1, "automatisch geöffnet")
        var t = PerformanceTake(startPattern: 0, startMuted: [:])
        t.events = [(96, .mute(pattern: 0, row: td.row, muted: true))]
        t.endPulse = 192
        e.commitPerformance(t, document: e.documentEpoch)
        um.endUndoGrouping()                                    // Ende des Ereignisses
        um.undo()
        #expect(td.isMuted && e.song.scenes.isEmpty && other.name == "Take", "nur die Performance")
        um.undo()
        #expect(other.name != "Take")
    }

    @Test func aSwitchDueAfterTheStopCommandIsNotInTheTake() {
        // R40-01: Puls 95 bei t0, Stopp bei t0+25 ms, der verspätete Puls 96 (Wechsel zu B) erst bei t0+181 ms.
        let e = SequencerEngine()
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
        func ms(_ v: Double) -> UInt64 { UInt64(v * 1_000_000 * Double(tb.denom) / Double(tb.numer)) }
        let t0 = mach_absolute_time() + ms(1000)
        let sync = e.rack.hostSync
        sync.beginSession(4)
        sync.publish(pulse: 94, host: t0 - ms(20.833), bpm: 120)
        sync.publish(pulse: 95, host: t0, bpm: 120)
        sync.publish(pulse: 96, host: t0 + ms(181), bpm: 120)
        e.performance.begin(session: 4, document: e.documentEpoch, key: 1)
        e.performance.hostAtStop = t0 + ms(25)
        let end = e.performanceEndPulse(session: 4, at: t0 + ms(200))
        #expect(end == 96, "höchstens bis zum Ende des beim Stopp-Befehl bestätigten Pulses")
        let reports = [PerformanceReport(key: 1, pulse: 0, host: t0 - ms(2000), pattern: 0, stamp: 1, start: true),
                       PerformanceReport(key: 1, pulse: 96, host: t0 + ms(181), pattern: 1, stamp: 1, start: false)]
        let heard = reports.filter { $0.host < t0 + ms(25) }
        if case .take(let b) = SequencerEngine.buildTake(heard, endPulse: end ?? 0, states: [1: ps([:], [])]) {
            #expect(b.take.events.isEmpty, "kein Wechsel zu B")
        } else { Issue.record("A bis 96 ist eine gültige Aufnahme") }
        e.performance.cancel()
    }

    @Test func theStopCommandTimeBindsTheTake() {
        // R41-01: die Zeit des Stopp-Befehls (wie Sitzungsende/MIDI-Aufnahme) gilt; ein späterer Abschluss ändert sie nicht.
        let e = SequencerEngine()
        e.setClockMode(.external)
        e.play()
        guard let s = e.currentUISession else { Issue.record("keine Sitzung"); e.stop(); return }
        e.performance.begin(session: s, document: e.documentEpoch, key: 7)
        let cmd = mach_absolute_time() + 1_000_000
        e.markPerformanceStop(session: s, at: cmd)
        e.markPerformanceStop(session: s, at: cmd + 5_000_000)       // späteres Lesen (Abschluss) zählt nicht
        #expect(e.performance.hostAtStop == cmd)
        e.performance.cancel()
        e.performance.begin(session: s, document: e.documentEpoch, key: 8)
        e._stopClock = cmd
        e.stop()
        e._stopClock = nil
        #expect(e.performance.hostAtStop == cmd, "aus stop() übernommen")
        e.performance.cancel()
    }

    @Test func aRefusedRestoreKeepsTheKeyArmed() {
        // R42-03: ohne angenommenen Freeze-Auftrag (hier: kein Plug-in) bleibt die Taste an.
        let e = SequencerEngine()
        e.performance.armed = true
        e.freezeChannel(UUID(), restoring: true)
        #expect(e.performance.armed)
    }

    @Test func aLossBelongsToItsTakeOnly() {
        // R38-03: Überlauf wird dem Auftrag der verlorenen Meldung zugerechnet; ein später alter Verlust überschreibt nicht.
        let ring = PerformanceReportRing()
        for i in 0..<PerformanceReportRing.capacity { ring.push(.init(key: 5, pulse: i, pattern: 0, stamp: 1, start: false)) }
        ring.push(.init(key: 7, pulse: 0, pattern: 0, stamp: 1, start: true))
        #expect(ring.lostKey.load(ordering: .relaxed) == 7)
        ring.push(.init(key: 5, pulse: 0, pattern: 0, stamp: 1, start: false))
        #expect(ring.lostKey.load(ordering: .relaxed) == 7)
        #expect(ring.drain().count == PerformanceReportRing.capacity)
    }

    @Test func aNestedGroupAfterThePerformanceIsItsOwnStep() {
        // R38-02: nach der Übernahme öffnet eine Aktion eine Untergruppe (wie Transponieren).
        let e = SequencerEngine()
        let um = DocumentUndoManager()
        um.groupsByEvent = false
        um.engine = e
        e.undoManager = um
        let td = e.patterns[0].tracks[0], other = e.patterns[0].tracks[1]
        td.isMuted = true
        var t = PerformanceTake(startPattern: 0, startMuted: [:])
        t.events = [(96, .mute(pattern: 0, row: td.row, muted: true))]
        t.endPulse = 192
        um.beginUndoGrouping()
        e.commitPerformance(t, document: e.documentEpoch)
        um.beginUndoGrouping()
        ModelWriter().apply(.setName(trackID: other.id, old: other.name, new: "Neu"), to: other, undoManager: um)
        um.endUndoGrouping()
        um.endUndoGrouping()
        um.undo()
        #expect(other.name != "Neu" && !td.isMuted && e.song.scenes.count == 2, "nur die Untergruppe")
        um.undo()
        #expect(td.isMuted && e.song.scenes.isEmpty, "dann die Performance")
        um.redo()
        #expect(!td.isMuted && e.song.scenes.count == 2 && other.name != "Neu", "Wiederholen: genau ein Schritt")
    }

    @Test func aMuteChangedAfterStopOnAToggledRowRefuses() {
        // R36-03: x wurde in der Aufnahme entstummt (gehört: klingt), danach von Hand wieder stumm.
        let e = SequencerEngine()
        let x = e.patterns[0].tracks[0]
        x.isMuted = true
        var t = PerformanceTake(startPattern: 0, startMuted: [0: [x.row]])
        t.events = [(96, .mute(pattern: 0, row: x.row, muted: false))]
        t.endPulse = 192
        e.commitPerformance(t, document: e.documentEpoch, heard: [:])
        #expect(e.song.scenes.isEmpty && x.isMuted, "Eingabe bleibt, nichts übernommen")
    }

    @Test func soloInATouchedPatternRefusesTheTake() {
        let e = SequencerEngine()
        let tracks = e.patterns[0].tracks
        #expect(tracks.count >= 2)
        tracks[0].isMuted = true
        tracks[1].isSolo = true
        var t = PerformanceTake(startPattern: 0, startMuted: [:])
        t.events = [(96, .mute(pattern: 0, row: tracks[0].row, muted: true))]
        t.endPulse = 192
        e.commitPerformance(t, document: e.documentEpoch)
        #expect(e.song.scenes.isEmpty && tracks[0].isMuted, "nichts verändert")
    }

    @Test func soloUsedDuringTheTakeRefusesItEvenWhenSwitchedOffAgain() {
        let e = SequencerEngine()
        let tracks = e.patterns[0].tracks
        tracks[0].isMuted = true
        var t = PerformanceTake(startPattern: 0, startMuted: [:])
        t.events = [(96, .mute(pattern: 0, row: tracks[0].row, muted: true))]
        t.endPulse = 192
        e.commitPerformance(t, document: e.documentEpoch, soloSeen: [0])
        #expect(e.song.scenes.isEmpty && tracks[0].isMuted, "nichts verändert")
    }

    @Test func aTakeThatWouldShiftAResumedClipInAnEarlierSectionIsRefused() {
        // Codex 35 (R35-02): Zeile r spielt in Szene 0 aus A (stumm) und in Szene 1 aus B, Phase „Fortsetzen“.
        let e = SequencerEngine()
        let a = e.patterns[0].tracks[0], b = e.patterns[1].tracks.first { $0.row == a.row }
        #expect(b != nil)
        a.isMuted = true
        e.setSongUndoable(Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 1, bars: 1)], enabled: false,
                               phase: .resume), actionName: "x")
        let before = e.song
        var t = PerformanceTake(startPattern: 0, startMuted: [:])
        t.events = [(96, .mute(pattern: 0, row: a.row, muted: true))]
        t.endPulse = 192
        e.commitPerformance(t, document: e.documentEpoch)
        #expect(e.song == before && a.isMuted, "nichts verändert")
    }

    @Test func longRunsSplit() {
        var t = PerformanceTake(startPattern: 2, startMuted: [:])
        t.endPulse = Double(70 * 96)
        #expect(shape(run(t).song.scenes) == ["2:64", "2:6"])
    }

    @Test func commitIsItsOwnQuietStepSeparateFromAnOpenGroup() {
        let e = SequencerEngine()
        let um = DocumentUndoManager()
        um.groupsByEvent = false
        um.engine = e
        e.undoManager = um
        let td = e.patterns[0].tracks[0]
        td.isMuted = true
        let other = e.patterns[0].tracks[1]
        // Offene Gruppe wie im Stoppabschluss: zuerst ein anderer Schritt (etwa ein MIDI-Take).
        um.beginUndoGrouping()
        ModelWriter().apply(.setName(trackID: other.id, old: other.name, new: "Take"), to: other, undoManager: um)
        var t = PerformanceTake(startPattern: 0, startMuted: [:])
        t.events = [(96, .mute(pattern: 0, row: td.row, muted: true))]
        t.endPulse = 192
        e.commitPerformance(t, document: e.documentEpoch)
        um.endUndoGrouping()
        #expect(e.song.enabled && e.song.scenes.count == 2 && !td.isMuted)
        #expect(e.performanceRegistrations == 1)
        // Rückgängig nacheinander: zuerst die Performance (eigene Gruppe), dann der andere Schritt.
        um.undo()
        #expect(td.isMuted && e.song.scenes.isEmpty && other.name == "Take", "nur die Performance zurück")
        um.undo()
        #expect(other.name != "Take")
    }

    @Test func aTakeFromAnotherDocumentIsDiscarded() {
        let e = SequencerEngine()
        var t = PerformanceTake(startPattern: 0, startMuted: [:])
        t.endPulse = 192
        e.commitPerformance(t, document: e.documentEpoch &+ 1)
        #expect(e.song.scenes.isEmpty)
    }

    @Test func songOnWhileTheStopStillFinishesKeepsTheTake() {
        // R39-02: ohne laufende Wiedergabe steht nur noch der Stoppabschluss aus; die Aufnahme wird dort entschieden.
        // (Im Lauf bricht „Song an“ ab: `applySong` mit `isPlaying`.)
        let e = SequencerEngine()
        e.performance.begin(session: 1, document: e.documentEpoch)
        e.setSongUndoable(Song(scenes: [SongScene(pattern: 0, bars: 1)], enabled: true), actionName: "x")
        #expect(e.performance.recording)
    }

    @Test func switchingTheKeyOffDiscards() {
        let e = SequencerEngine()
        e.performance.begin(session: 1, document: e.documentEpoch)
        e.setPerformanceArmed(false)
        #expect(!e.performance.recording && !e.performance.armed)
    }

    /// Codex 44: trägt der Song schon Abschnittstempi, bekommt der Anhang das Projekttempo ausdrücklich.
    @Test func anAppendedTakeKeepsTheProjectTempoBehindSceneTempi() {
        for withTempo in [true, false] {
            let e = SequencerEngine()
            e.setBPM(120)
            var a = SongScene(pattern: 1, bars: 1); if withTempo { a.bpm = 60 }
            e.replaceSong(Song(scenes: [a], enabled: false))
            var t = PerformanceTake(startPattern: 0, startMuted: [:])
            t.endPulse = 192
            t.tempo = 133
            e.commitPerformance(t, document: e.documentEpoch)
            #expect(e.song.scenes.count == 2)
            #expect(e.song.scenes.last?.bpm == (withTempo ? 133 : nil), "gehörtes Tempo, nicht das Projekttempo (\(withTempo))")
        }
    }

    /// Codex 45: Tempo im Take geändert oder EXT — bei einem Song mit Abschnittstempi keine Übernahme; der Take
    /// kennt sein Tempo nur, wenn es durchgehend gleich war.
    @Test func aTakeWithoutAFixedTempoIsRefusedBehindSceneTempi() {
        let e = SequencerEngine()
        var a = SongScene(pattern: 1, bars: 1); a.bpm = 60
        e.replaceSong(Song(scenes: [a], enabled: false))
        var t = PerformanceTake(startPattern: 0, startMuted: [:])
        t.endPulse = 192
        e.commitPerformance(t, document: e.documentEpoch)
        #expect(e.song.scenes.count == 1, "verweigert")
        let st = e.currentPerformanceState()
        func rep(_ p: Int, _ bpm: Double, start: Bool) -> PerformanceReport {
            PerformanceReport(key: 1, pulse: p, pattern: 0, stamp: 1, start: start, bpm: bpm)
        }
        if case .take(let b) = SequencerEngine.buildTake([rep(0, 120, start: true), rep(48, 120, start: false)], endPulse: 96, states: [1: st]) {
            #expect(b.take.tempo == 120)
        } else { Issue.record("Take erwartet") }
        if case .take(let b) = SequencerEngine.buildTake([rep(0, 120, start: true), rep(48, 90, start: false)], endPulse: 96, states: [1: st]) {
            #expect(b.take.tempo == nil, "geändert")
        } else { Issue.record("Take erwartet") }
        if case .take(let b) = SequencerEngine.buildTake([rep(0, 0, start: true)], endPulse: 96, states: [1: st]) {
            #expect(b.take.tempo == nil, "EXT")
        } else { Issue.record("Take erwartet") }
    }
}
