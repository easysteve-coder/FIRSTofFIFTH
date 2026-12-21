import Testing
import Foundation
import CoreMIDI
@testable import VintageSequencer

// Prüfstand Timing (Codex 39 B4): kontrollierte Host-Zeiten durch Clock-Zutritt, Snapshot, Grenzentscheidung und
// Ausgabewege. Referenz für die Tempo-Spur (Etappe 8a): bei fristgerechten Pulsen höchstens ein Host-Tick Abweichung
// von der aufsummierten Sollzeit.

@MainActor @Suite(.serialized) struct TimingReferenceTests {

    final class Capture: @unchecked Sendable {
        let lock = NSLock()
        var events: [(status: UInt8, data: UInt8, at: UInt64)] = []
        func add(_ s: UInt8, _ d: UInt8, _ t: UInt64) { lock.lock(); events.append((s, d, t)); lock.unlock() }
        func all() -> [(status: UInt8, data: UInt8, at: UInt64)] { lock.lock(); defer { lock.unlock() }; return events }
    }

    private static func machPerSecond() -> Double {
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
        return 1_000_000_000.0 * Double(tb.denom) / Double(tb.numer)
    }

    /// Ein Takt Sechzehntel auf Spur 1 (Note 60), INT, Tempo `bpm`; treibt `pulses` Pulse ab `t0` mit Sollzeiten.
    private func run(bpm: Double, pulses: Int, song: Song? = nil, late: Int? = nil, startBar: Int = 0,
                     at mid: Int = -1, _ action: ((SequencerEngine) -> Void)? = nil)
        -> (grid: [UInt64], out: [(status: UInt8, data: UInt8, at: UInt64)], engine: SequencerEngine) {
        let e = SequencerEngine()
        for (p, note) in [(0, UInt8(60)), (1, UInt8(62))] {
            let lane = e.patterns[p].tracks[0].lane
            lane.stepCount = 16
            for i in 0..<16 { lane.steps[i].isActive = true; lane.steps[i].notes = [Int(note)]; lane.steps[i].probability = 1 }
        }
        e.sceneTemposEnabled = true                                       // Prüfstand: Szenentempi freigeschaltet
        if let song { e.replaceSong(song) }
        e.setBPM(bpm)
        e.setClockMode(.internal)
        e._detachClockSource()
        if startBar > 0 { e.songState.startBar = startBar }
        let cap = Capture()
        e.midi._testSendObserver = { b0, b1, _, _, ts in
            if b0 >= 0xF8 || b0 & 0xF0 == 0x90 { cap.add(b0, b1, ts) }
        }
        e.play()
        // Wie die Clock: ungerundetes Raster, Abstand zum nächsten Puls aus der Antwort des Ticks (Tempo des Pulses).
        var iv = Self.machPerSecond() * 60.0 / (bpm * 24.0)
        var t = Double(mach_absolute_time()) + Self.machPerSecond() * 5     // weit voraus: keine verfehlte Frist
        var grid: [UInt64] = []
        for k in 0..<pulses {
            if k == mid { action?(e) }
            grid.append(UInt64(t.rounded()))
            let r = e.clockTick(at: k == late ? mach_absolute_time() &- UInt64(Self.machPerSecond() * 0.05) : UInt64(t.rounded()))
            if r.bpm > 0 { iv = Self.machPerSecond() * 60.0 / (r.bpm * 24.0) }
            t += iv
        }
        e.midi._testSendObserver = nil
        return (grid, cap.all(), e)
    }

    @Test(arguments: [20.0, 60.0, 120.0, 300.0])
    func constantTempoLandsOnTheSummedGrid(bpm: Double) {
        let (grid, out, e) = run(bpm: bpm, pulses: 96 + 1)
        defer { e.stop() }
        let clock = out.filter { $0.status == 0xF8 }.map(\.at)
        #expect(clock.count == grid.count, "ein F8 je Puls")
        for (a, b) in zip(clock, grid) { #expect(a == b, "F8 auf der Sollzeit") }
        let ons = out.filter { $0.status & 0xF0 == 0x90 && $0.data == 60 }.map(\.at)
        #expect(ons.count == 17, "16 Sechzehntel und der erste des nächsten Takts")
        for (i, t) in ons.enumerated() { #expect(t == grid[i * 6], "Sechzehntel \(i) auf Puls \(i * 6)") }
        // Plug-in-Takt: am Ankerzeitpunkt genau die Pulsnummer.
        let sync = e.rack.hostSync
        for k in stride(from: 0, to: grid.count, by: 12) {
            let st = sync.state(at: grid[k])
            #expect(abs(st.pulse - Double(k)) < 1e-6, "HostSync bei Puls \(k)")
            #expect(st.tempo == bpm)
        }
    }

    @Test func theTickReturnsTheTempoOfTheAdmittedPulse() {
        let (_, _, e) = run(bpm: 97, pulses: 4)
        defer { e.stop() }
        let r = e.clockTick(at: mach_absolute_time() + UInt64(Self.machPerSecond() * 6))
        #expect(r.bpm == 97 && r.shift == 0)
    }

    /// Abschnittswechsel und Songende: B beginnt genau auf Puls 96, das Ende (Offs, FC) auf Puls 192.
    @Test func sectionSwitchAndSongEndLandOnTheGrid() {
        let song = Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 1, bars: 1)], enabled: true, loops: false)
        let (grid, out, e) = run(bpm: 120, pulses: 200, song: song)
        defer { e.stop() }
        let a = out.filter { $0.status & 0xF0 == 0x90 && $0.data == 60 }.map(\.at)
        let b = out.filter { $0.status & 0xF0 == 0x90 && $0.data == 62 }.map(\.at)
        #expect(a.count == 16 && b.count == 16)
        for (i, t) in a.enumerated() { #expect(t == grid[i * 6]) }
        for (i, t) in b.enumerated() { #expect(t == grid[96 + i * 6], "B Sechzehntel \(i)") }
        let fc = out.filter { $0.status == 0xFC }.map(\.at)
        #expect(fc == [grid[192] + 1], "genau ein FC, 1 Host-Tick nach dem Endpuls")
        let f8 = out.filter { $0.status == 0xF8 }.map(\.at)
        #expect(f8.last == grid[192] && f8.count == 193, "letztes F8 auf dem Endpuls, danach keines (R43-06)")
        #expect(out.allSatisfy { $0.status & 0xF0 != 0x90 || $0.at < grid[192] }, "kein Anschlag ab dem Ende")
    }

    /// Verspäteter Puls: er und alle seine Wege liegen um dieselbe Verschiebung später; der Kernel meldet sie.
    @Test func aLatePulseShiftsAllItsOutputsTogether() {
        let (grid, out, e) = run(bpm: 120, pulses: 13, late: 6)
        defer { e.stop() }
        let f8 = out.filter { $0.status == 0xF8 }.map(\.at)
        let on = out.filter { $0.status & 0xF0 == 0x90 }.map(\.at)
        #expect(f8.count == 13 && on.count == 3)
        guard f8.count == 13, on.count == 3 else { return }
        #expect(f8[6] == on[1], "Note und F8 des verspäteten Pulses gemeinsam")
        #expect(f8[6] > mach_absolute_time() - UInt64(Self.machPerSecond()), "auf jetzt + Sicherheitsabstand, nicht zurückdatiert")
        #expect(f8[7] == grid[7] && on[2] == grid[12], "Folgepulse wieder auf ihrer Sollzeit")
    }

    /// Etappe 8a: Abschnitt B mit 60 BPM nach A mit 120. Puls 95→96 dauert 20,833 ms, 96→97 41,667 ms; B, F8 und
    /// Plug-in-Takt folgen dem neuen Tempo ab Puls 96.
    @Test(arguments: [(120.0, 60.0), (60.0, 120.0), (20.0, 300.0), (300.0, 20.0)])
    func aTempoEdgeSitsOnTheBarLine(tempi: (Double, Double)) {
        let (a, b) = tempi
        var s1 = SongScene(pattern: 1, bars: 1); s1.bpm = b
        let song = Song(scenes: [SongScene(pattern: 0, bars: 1), s1], enabled: true, loops: false)
        let (grid, out, e) = run(bpm: a, pulses: 193, song: song)
        defer { e.stop() }
        let mps = Self.machPerSecond()
        let ivA = mps * 60.0 / (a * 24.0), ivB = mps * 60.0 / (b * 24.0)
        let f8 = out.filter { $0.status == 0xF8 }.map(\.at)
        #expect(f8.count >= 193)
        guard f8.count >= 193 else { return }
        #expect(abs(Double(f8[96]) - Double(f8[95]) - ivA) <= 1, "letzter Abstand im alten Tempo")
        #expect(abs(Double(f8[97]) - Double(f8[96]) - ivB) <= 1, "erster Abstand im neuen Tempo")
        // Summierte Sollzeit: 96 Intervalle alt, danach neu — höchstens ein Host-Tick Rundung.
        #expect(abs(Double(f8[192]) - (Double(f8[0]) + 96 * ivA + 96 * ivB)) <= 1)
        let bOn = out.filter { $0.status & 0xF0 == 0x90 && $0.data == 62 }.map(\.at)
        #expect(bOn.count == 16)
        for (i, t) in bOn.enumerated() { #expect(t == grid[96 + i * 6], "B Sechzehntel \(i)") }
        let st = e.rack.hostSync.state(at: grid[120])
        #expect(st.tempo == b && abs(st.pulse - 120) < 1e-6)
    }

    @Test func sceneTempoRoundTripsAndInherits() throws {
        var s0 = SongScene(pattern: 0, bars: 1), s2 = SongScene(pattern: 0, bars: 1)
        s0.bpm = 90; s2.bpm = .infinity
        var song = Song(scenes: [s0, SongScene(pattern: 1, bars: 1), s2], enabled: true)
        song.clamp(patternCount: 16)
        #expect(song.scenes[2].bpm == nil, "nicht endlich: kein Tempo")
        #expect(song.tempo(at: 1) == 90 && song.tempo(at: 2) == 90, "erbt in Song-Reihenfolge")
        let data = try JSONEncoder().encode(song)
        let back = try JSONDecoder().decode(Song.self, from: data)
        #expect(back.scenes[0].bpm == 90 && back.scenes[1].bpm == nil)
        #expect(!String(decoding: try JSONEncoder().encode(SongScene(pattern: 0, bars: 1)), as: UTF8.self).contains("bpm"),
                "ohne Tempo kein Schlüssel")
        // Gleiches Pattern, anderes Tempo: kein Verschmelzen.
        var t1 = SongScene(pattern: 0, bars: 2); t1.bpm = 140
        let merged = Song(scenes: [SongScene(pattern: 0, bars: 2), t1], enabled: true, loops: false)
        #expect(merged.run(from: 0, playing: 0).then == .scene(1))
    }

    /// Unter externer Clock gilt das Szenentempo nicht (der Master bestimmt es).
    @Test func sceneTempoIsIgnoredUnderExternalClock() {
        let e = SequencerEngine()
        var s0 = SongScene(pattern: 0, bars: 1); s0.bpm = 70
        #expect(e.sceneTempo(0) == 0, "ohne Freischaltung klingt kein Szenentempo (R43-01)")
        e.sceneTemposEnabled = true
        e.replaceSong(Song(scenes: [s0], enabled: true))
        #expect(e.sceneTempo(0) == 70)
        e.setClockMode(.external)
        #expect(e.sceneTempo(0) == 0)
        e.setClockMode(.internal)
    }

    /// R43-07: die Eingabe markiert am Projektwert, auch wenn sie der EXT-Schätzung gleicht.
    @Test func typingTheEstimatedTempoMarksTheProject() {
        let e = SequencerEngine()
        e.setBPM(97)
        e.setClockMode(.external)
        e.applyExternalBPMEstimate(133.4)
        e.presetEditorState.hasUnsavedChanges = false
        e.setBPM(133.4)
        #expect(e.projectBPM == 133.4 && e.presetEditorState.hasUnsavedChanges)
        e.setClockMode(.internal)
    }

    /// R43-02: Cycle über zwei gleiche Szenen mit verschiedenem Tempo plant den Wechsel an der Kante; ohne
    /// Freischaltung keinen (kein Wechsel allein wegen des Tempos).
    @Test func cycleSplitsAtATempoEdgeOnlyWhenTemposAreActive() {
        for enabled in [true, false] {
            let e = SequencerEngine()
            e.sceneTemposEnabled = enabled
            var b = SongScene(pattern: 0, bars: 1); b.bpm = 60
            var song = Song(scenes: [SongScene(pattern: 0, bars: 1), b], enabled: true)
            song.cycle = SongCycle(startBar: 0, endBar: 2, enabled: true)
            e.replaceSong(song)
            e.play()
            let pulses = e._songPlanPulses
            e.stop()
            #expect(pulses.contains(96) == enabled, "Kante bei Puls 96 nur mit wirksamen Tempi (\(enabled))")
        }
    }

    /// Zwei Abschnitte, A erbt das Projekttempo, B mit `b`; liefert die F8-Abstände je Seite der Kante bei Puls 96.
    private func edgeIntervals(base: Double, b: Double, at mid: Int, _ action: @escaping (SequencerEngine) -> Void)
        -> (a: Double, b: Double, e: SequencerEngine) {
        var s1 = SongScene(pattern: 1, bars: 1); s1.bpm = b
        let song = Song(scenes: [SongScene(pattern: 0, bars: 1), s1], enabled: true, loops: false)
        let (_, out, e) = run(bpm: base, pulses: 150, song: song, at: mid, action)
        let f8 = out.filter { $0.status == 0xF8 }.map(\.at)
        guard f8.count >= 100 else { return (0, 0, e) }
        let mps = Self.machPerSecond()
        let toBPM = { (d: Double) in mps * 60.0 / (d * 24.0) }
        return (toBPM(Double(f8[95]) - Double(f8[94])), toBPM(Double(f8[98]) - Double(f8[97])), e)
    }

    /// R43-04: ein im Lauf geändertes Projekttempo ändert die Karte der Sitzung nicht — A behält 120, B 60.
    @Test func changingTheProjectTempoInPlayKeepsTheSessionMap() {
        let (a, b, e) = edgeIntervals(base: 120, b: 60, at: 40) { $0.setBPM(90) }
        defer { e.stop() }
        #expect(abs(a - 120) < 0.01 && abs(b - 60) < 0.01, "a \(a) b \(b)")
        #expect(e.projectBPM == 90, "das Projekttempo selbst ist geändert")
    }

    /// R43-04/Codex 44: ein im Lauf geändertes Szenentempo ändert die Zeitachse — es hält zuerst an, danach gilt das Modell.
    @Test func changingASceneTempoInPlayStopsAndAppliesAfterwards() {
        let (a, _, e) = edgeIntervals(base: 120, b: 60, at: 40) { e in
            var s = e.song; s.scenes[1].bpm = 200; s.scenes[0].bpm = 100
            e.setSongUndoable(s, actionName: "")
        }
        #expect(abs(a - 120) < 0.01 || a == 0, "bis zum Stopp unverändert: \(a)")
        #expect(!e.isPlaying, "angehalten")
        #expect(e.sceneTempo(0) == 100 && e.sceneTempo(1) == 200, "nach dem Stopp: das Modell")
    }

    /// Eine im Lauf eingefügte Szene erbt das Kartentempo ihres Vorgängers, ihr eigenes Tempo wirkt erst danach.
    @Test func aSceneInsertedInPlayInheritsFromTheMap() {
        var s0 = SongScene(pattern: 0, bars: 1); s0.bpm = 80
        let map = SessionTempi(song: Song(scenes: [s0, SongScene(pattern: 1, bars: 1)], enabled: true), base: 120)
        var later = Song(scenes: [s0, SongScene(pattern: 1, bars: 1)], enabled: true)
        later.scenes = [SongScene(pattern: 2, bars: 1)] + [s0] + [{ var n = SongScene(pattern: 3, bars: 1); n.bpm = 200; return n }()]
        #expect(map.tempo(at: 0, in: later) == 120, "vor jeder bekannten Szene: Projekttempo der Karte")
        #expect(map.tempo(at: 1, in: later) == 80)
        #expect(map.tempo(at: 2, in: later) == 80, "neu: erbt aus der Karte, eigenes Tempo erst später")
    }

    /// R43-03: Quellenwechsel bei aktiver Tempokarte hält zuerst an (klarer Sitzungswechsel); ohne Tempi läuft es weiter.
    @Test func switchingTheClockSourceWithAMapStopsFirst() {
        for withTempo in [true, false] {
            let e = SequencerEngine()
            e.sceneTemposEnabled = true
            var s1 = SongScene(pattern: 1, bars: 1); if withTempo { s1.bpm = 60 }
            e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), s1], enabled: true))
            e._detachClockSource()
            e.play()
            #expect(e.isPlaying)
            e.setClockMode(.external)
            #expect(e.isPlaying != withTempo, "mit Karte angehalten (\(withTempo))")
            e.stop()
            e.setClockMode(.internal)
        }
    }

    /// R43-04: an einer reinen Tempokante (gleiches Pattern) schneidet Main keine Töne der weiterlaufenden Spur ab.
    @Test func aTempoOnlyEdgeDoesNotCutContinuingNotes() {
        var s1 = SongScene(pattern: 0, bars: 1); s1.bpm = 60
        let song = Song(scenes: [SongScene(pattern: 0, bars: 1), s1], enabled: true, loops: false)
        let cap = Capture()
        let (_, _, e) = run(bpm: 120, pulses: 100, song: song, at: 99) { e in
            e.viewModel(for: e.currentPattern.tracks[0]).lastFiredNotes = [60]
            e.midi._testSendObserver = { b0, b1, _, _, ts in cap.add(b0, b1, ts) }
            e.publishSnapshot()                                       // Main zieht den Wechsel nach
        }
        defer { e.stop() }
        #expect(e._patternSerialForTests > 0, "Wechsel nachgezogen")
        let offs = cap.all().filter { $0.status & 0xF0 == 0x80 && $0.at == 0 }
        #expect(offs.isEmpty, "kein sofortiges Off für die weiterlaufende Spur")
    }

    /// Architektur 12/2026 A6 (R28-15): auch an einem echten Patternwechsel und beim Entfernen einer klingenden Spur
    /// sendet Main kein Off aus der Anzeige; die Töne enden über das Notenbuch an ihrem geplanten Zeitpunkt.
    @Test func mainSendsNoDisplayOffsAtSwitchOrRemoval() {
        let song = Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 1, bars: 1)], enabled: true, loops: false)
        let cap = Capture()
        let (_, _, e) = run(bpm: 120, pulses: 100, song: song, at: 99) { e in
            e.viewModel(for: e.currentPattern.tracks[0]).lastFiredNotes = [60]
            e.midi._testSendObserver = { b0, b1, _, _, ts in cap.add(b0, b1, ts) }
            e.publishSnapshot()                                       // Main zieht den Wechsel nach
        }
        defer { e.stop() }
        #expect(e._patternSerialForTests > 0, "Wechsel nachgezogen")
        var offs = cap.all().filter { $0.status & 0xF0 == 0x80 && $0.at == 0 }
        #expect(offs.isEmpty, "kein sofortiges Off beim Wechsel: \(offs)")
        // Klingende Spur entfernen, Beobachter wieder an (run hat ihn abgeschaltet, Codex 106-2).
        let removed = Capture()
        e.midi._testSendObserver = { b0, b1, _, _, ts in removed.add(b0, b1, ts) }
        let t = e.currentPattern.tracks[0]
        e.viewModel(for: t).lastFiredNotes = [62]
        _ = e.addTrack()
        e.removePlacements([SequencerEngine.TrackPlacement(pattern: e.currentPattern, track: t, index: 0)])
        offs = removed.all().filter { $0.status & 0xF0 == 0x80 }
        #expect(offs.isEmpty, "kein Off aus der Anzeige beim Entfernen: \(offs)")
        // Gegenprobe: der Beobachter sieht Offs, und der Ton der Spur stand im Notenbuch — der Stopp beendet ihn.
        e.stop()
        #expect(removed.all().contains { $0.status & 0xF0 == 0x80 && $0.data == 62 }, "Off aus dem Notenbuch beim Stopp")
    }

    /// R43-05: der Vorlauf für negativen Nudge rechnet im langsamsten Abschnittstempo, nicht im Projekttempo.
    @Test func theNudgeReserveUsesTheSlowestSectionTempo() {
        let e = SequencerEngine()
        e.sceneTemposEnabled = true
        e.setBPM(300)
        let t = e.patterns[0].tracks[0]
        t.lane.steps[0].isActive = true; t.lane.steps[0].nudge = -0.1
        let fast = e.earliestFeel(of: t, meter: e.patterns[0].timeSignature)
        var s1 = SongScene(pattern: 0, bars: 1); s1.bpm = 20
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), s1], enabled: true))
        let slow = e.earliestFeel(of: t, meter: e.patterns[0].timeSignature)
        #expect(e.slowestPlayTempo == 20)
        #expect(abs(slow - fast * 15) < 1e-9, "15-fach länger bei 20 statt 300 BPM: \(fast) \(slow)")
    }

    /// Codex 44: mit Tempokarte hält eine Änderung der Zeitachse im Lauf (Vertauschen, Länge, Song aus) zuerst an;
    /// eine Änderung nur an Zeilen läuft weiter.
    @Test func aTimelineChangeInPlayWithAMapStopsFirst() {
        for (name, change) in [("tauschen", { (s: inout Song) in s.scenes.swapAt(0, 1) }),
                               ("Länge", { (s: inout Song) in s.scenes[0].bars = 2 }),
                               ("Song leer", { (s: inout Song) in s.scenes = [] }),   // Plan A3: statt „Song aus“
                               ("Zeile", { (s: inout Song) in s.scenes[0].rows = [SongRowCell(row: UUID(), pattern: -1, phase: nil)] })] {
            let e = SequencerEngine()
            e.sceneTemposEnabled = true
            var b = SongScene(pattern: 0, bars: 1); b.bpm = 60
            e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), b], enabled: true))
            e._detachClockSource()
            e.play()
            var s = e.song; change(&s)
            e.setSongUndoable(s, actionName: "")
            #expect(e.isPlaying == (name == "Zeile"), "\(name)")
            #expect(e.song == s, "Änderung übernommen (\(name))")
            e.stop()
        }
    }

    /// Codex 44: ein vollzogenes Songende bleibt endgültig, auch wenn danach ein verlängerter Song veröffentlicht wird.
    @Test(arguments: ["länger", "aus-an"])
    func aReachedEndStaysFinalUnderANewPlan(change: String) {
        let song = Song(scenes: [SongScene(pattern: 0, bars: 1)], enabled: true, loops: false)
        let (grid, out, e) = run(bpm: 120, pulses: 96 + 5 * 96, song: song, at: 100) { e in
            var s = e.song
            if change == "länger" { s.scenes[0].bars = 4; e.setSongUndoable(s, actionName: ""); return }
            // Plan A3: statt aus/an alle Abschnitte weg und wieder da.
            let scenes = s.scenes
            s.scenes = []; e.setSongUndoable(s, actionName: "")
            s.scenes = scenes; e.setSongUndoable(s, actionName: "")
        }
        defer { e.stop() }
        let fc = out.filter { $0.status == 0xFC }.map(\.at)
        #expect(fc == [grid[96] + 1], "genau ein Ende auf T+1")
        #expect(out.allSatisfy { $0.status & 0xF0 != 0x90 || $0.at < grid[96] }, "kein Anschlag ab T")
        #expect(out.filter { $0.status == 0xF8 }.count == 97, "kein F8 nach dem Endpuls")
        // Keine Taktanker ab T (vier weitere Taktstriche getaktet): der letzte bleibt der vor dem Ende.
        let w = e.rack.barClock.window()
        for a in [w.a0, w.a1, w.a2, w.a3] where a.isValid { #expect(a.host < grid[96], "kein Anker ab T") }
        #expect([w.a0, w.a1, w.a2, w.a3].contains { $0.isValid && $0.host == grid[0] }, "Vorgeschichte vor T erhalten")
    }

    /// Codex 44 (R43-07): unter EXT ändert die Eingabe nur das Projekttempo, nicht das Wiedergabetempo des Masters.
    @Test func typingUnderExternalClockKeepsTheMasterTempo() {
        let e = SequencerEngine()
        e.setBPM(97)
        e.setClockMode(.external)
        e.applyExternalBPMEstimate(133.4)
        e.setBPM(97)
        #expect(e.bpm == 133.4 && e.projectBPM == 97)
        e.setBPM(110)
        #expect(e.bpm == 133.4 && e.projectBPM == 110)
        e.setClockMode(.internal)
        #expect(e.bpm == 110)
    }

    /// Schritt 3 (Codex 45): Belege der Song-Lage an einer 120→60-Kante — P95/P96/P97 auf den Sollzeiten, dieselbe
    /// Sitzung und Karte, genau eine reguläre Kante, kein Sprung, rechts die neue Pulsdauer; am Ende genau ein Endbeleg.
    @Test func songPulseRecordsAtATempoEdgeAndTheEnd() {
        var s1 = SongScene(pattern: 1, bars: 1); s1.bpm = 60
        let song = Song(scenes: [SongScene(pattern: 0, bars: 1), s1], enabled: true, loops: false)
        var map: UInt64 = 0
        let (grid, _, e) = run(bpm: 120, pulses: 200, song: song, at: 1) { map = $0.sessionTempoMap?.version ?? 0 }
        defer { e.stop() }
        let ring = e.songPulseRing
        let last = ring.latestSeq
        let recs = (1...last).compactMap { ring.record($0) }
        #expect(map != 0 && recs.count == 193, "192 Pulse und ein Ende: \(recs.count)")
        guard recs.count == 193 else { return }
        #expect(recs.allSatisfy { $0.map == map && $0.session == recs[0].session && $0.jump == 0 })
        #expect(recs[0].kind == .entry && recs[0].songPulse == 0)
        for k in 0...191 { #expect(recs[k].host == grid[k] && recs[k].songPulse == k, "P\(k)") }
        #expect(recs.filter { $0.kind == .section }.map(\.songPulse) == [96], "genau eine reguläre Kante")
        let tps = AudioLoopCore.hostTicksPerSecond
        #expect(abs(recs[95].pulseTicks - tps * 60 / (120 * 24)) < 1e-6 && abs(recs[96].pulseTicks - tps * 60 / (60 * 24)) < 1e-6)
        #expect(recs[192].kind == .end && recs[192].host == grid[192] && recs[192].songPulse == 192, "Endkante T")
        #expect(recs.filter { $0.kind == .end }.count == 1)
    }

    /// Song-Loop-Naht ohne Tempowechsel und ein Sprung: Lage nicht Vorgänger + 1 ergibt genau einen Sprung.
    @Test func aLoopSeamIsAJump() {
        let song = Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 1, bars: 1)], enabled: true, loops: true)
        let (_, _, e) = run(bpm: 120, pulses: 200, song: song)
        defer { e.stop() }
        let ring = e.songPulseRing
        let recs = (1...ring.latestSeq).compactMap { ring.record($0) }
        let jumps = recs.filter { $0.kind == .jump }
        #expect(jumps.count == 1 && jumps.first?.songPulse == 0 && jumps.first?.jump == 1, "\(jumps)")
        #expect(recs.filter { $0.kind == .section }.map(\.songPulse) == [96])
        #expect(recs.allSatisfy { $0.map == 0 }, "ohne Tempi keine Karte")
    }

    /// Der Ring meldet überschriebene und künftige Belege als fehlend.
    @Test func theRingRefusesOverwrittenAndFutureRecords() {
        let r = SongPulseRing()
        for k in 0..<(SongPulseRing.capacity + 3) {
            r.push(session: 1, map: 2, host: UInt64(k), songPulse: k, pulseTicks: 1, kind: .pulse, jump: 0)
        }
        #expect(r.record(1) == nil && r.record(3) == nil, "überschrieben")
        #expect(r.record(4)?.songPulse == 3)
        #expect(r.record(UInt64(SongPulseRing.capacity + 4)) == nil, "noch nicht geschrieben")
        #expect(r.last()?.songPulse == SongPulseRing.capacity + 2)
    }

    /// R46-01: Kartenlauf ohne Main — nach dem Planhorizont fehlt die nächste Kante. Die Sitzung endet genau dort mit
    /// eigenem Grund; kein Beleg zeigt die nicht ausgeführte Sollkante, kein Anschlag danach.
    @Test func aMissingMapEdgeEndsTheSessionThere() {
        var a = SongScene(pattern: 0, bars: 1); a.bpm = 120
        let song = Song(scenes: [a, SongScene(pattern: 1, bars: 1)], enabled: true, loops: true)
        let edge = (SequencerEngine.songHorizon + 1) * 96
        let (grid, out, e) = run(bpm: 120, pulses: edge + 200, song: song)
        defer { e.stop() }
        let ring = e.songPulseRing
        let recs = ((ring.latestSeq - 300)...ring.latestSeq).compactMap { ring.record($0) }
        #expect(recs.last?.kind == .fault && recs.last?.host == grid[edge] && recs.last?.songPulse == edge % 192,
                "\(String(describing: recs.last))")
        #expect(!recs.contains { $0.kind != .fault && $0.host >= grid[edge] }, "kein Beleg ab der fehlenden Kante")
        #expect(e.mapFaultCount == 1)
        #expect(out.filter { $0.status == 0xFC }.map(\.at) == [grid[edge] + 1], "gemeinsames Ende")
        #expect(out.allSatisfy { $0.status & 0xF0 != 0x90 || $0.at < grid[edge] })
    }

    /// R47-01: Direktstart hinter dem Cycle-Ende derselben Szene (4 Takte, Cycle Takt 0–2, Start Takt 3): der Cycle gilt
    /// nicht, der Lauf endet natürlich am Stückende — kein Fehlerende, voller letzter Takt, Endbeleg.
    @Test(arguments: [2, 3]) func startBehindTheCycleEndPlaysToTheSongEnd(startBar: Int) {
        var a = SongScene(pattern: 0, bars: 4); a.bpm = 120
        var song = Song(scenes: [a], enabled: true, loops: false)
        song.cycle = SongCycle(startBar: 0, endBar: 2, enabled: true)
        let left = (4 - startBar) * 96
        let (grid, out, e) = run(bpm: 120, pulses: left + 50, song: song, startBar: startBar)
        defer { e.stop() }
        #expect(e.mapFaultCount == 0)
        let ring = e.songPulseRing
        let recs = (1...ring.latestSeq).compactMap { ring.record($0) }
        #expect(recs.first?.kind == .entry && recs.first?.songPulse == startBar * 96)
        #expect(recs.last?.kind == .end && recs.last?.host == grid[left] && recs.last?.songPulse == 384, "\(String(describing: recs.last))")
        #expect(out.filter { $0.status == 0xFC }.map(\.at) == [grid[left] + 1])
    }

    /// R47-01: Eintritt vor dem Cycle-Ende: der Cycle springt (Sprungbelege), kein Fehlerende, solange der Plan reicht.
    @Test func startBeforeTheCycleEndJumps() {
        var a = SongScene(pattern: 0, bars: 4); a.bpm = 120
        var song = Song(scenes: [a], enabled: true, loops: false)
        song.cycle = SongCycle(startBar: 0, endBar: 2, enabled: true)
        let (_, _, e) = run(bpm: 120, pulses: 5 * 192 + 10, song: song)
        defer { e.stop() }
        #expect(e.mapFaultCount == 0)
        let ring = e.songPulseRing
        let recs = (1...ring.latestSeq).compactMap { ring.record($0) }
        // Der Ring hält 512 Belege: die jüngsten Sprünge sichtbar, der Zähler zählt alle.
        let jumps = recs.filter { $0.kind == .jump }
        #expect(recs.last?.jump == 5 && recs.last?.kind == .pulse && !jumps.isEmpty && jumps.allSatisfy { $0.songPulse == 0 },
                "\(jumps.map(\.songPulse)) last=\(String(describing: recs.last))")
    }

    /// R47-01: einheitlicher Loop (eine Szene, `Song.run` ohne Ende) mit Cycle: ist der Cycle-Horizont erschöpft, endet der
    /// Kartenlauf an der versäumten Cycle-Kante mit Fehlerbeleg — kein regulärer Puls über sie hinweg.
    @Test func exhaustedCycleHorizonInAUniformLoopFaults() {
        var a = SongScene(pattern: 0, bars: 2); a.bpm = 120
        var song = Song(scenes: [a], enabled: true, loops: true)
        song.cycle = SongCycle(startBar: 0, endBar: 1, enabled: true)
        let edge = (SongPlanner.horizon + 1) * 96
        let (grid, _, e) = run(bpm: 120, pulses: edge + 100, song: song)
        defer { e.stop() }
        #expect(e.mapFaultCount == 1)
        let ring = e.songPulseRing
        let recs = ((ring.latestSeq - 200)...ring.latestSeq).compactMap { ring.record($0) }
        #expect(recs.last?.kind == .fault && recs.last?.host == grid[edge], "\(String(describing: recs.last))")
        #expect(!recs.contains { $0.kind != .fault && $0.host >= grid[edge] })
    }

    /// R48-03: Positionieren während eines Kartenlaufs ist ein Bedienauftrag, keine Pflichtkante — kein Fehlerende, der
    /// Sprung erscheint als Sprungbeleg.
    @Test func locatingInAMapRunIsNoFault() {
        var a = SongScene(pattern: 0, bars: 4); a.bpm = 120
        var b = SongScene(pattern: 1, bars: 4); b.bpm = 60
        let song = Song(scenes: [a, b], enabled: true, loops: false)
        let (_, _, e) = run(bpm: 120, pulses: 400, song: song, at: 100) { $0.locateSong(bar: 1) }
        defer { e.stop() }
        #expect(e.mapFaultCount == 0)
        let ring = e.songPulseRing
        let recs = (1...ring.latestSeq).compactMap { ring.record($0) }
        #expect(recs.contains { $0.kind == .jump && $0.songPulse == 96 }, "\(recs.filter { $0.kind == .jump }.map(\.songPulse))")
    }

    /// Dasselbe ohne Karte: der bisherige Pfad läuft weiter (Horizont nur gezählt), keine Störung.
    @Test func withoutAMapTheHorizonOnlyCounts() {
        let song = Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 1, bars: 1)], enabled: true, loops: true)
        let (_, out, e) = run(bpm: 120, pulses: (SequencerEngine.songHorizon + 1) * 96 + 200, song: song)
        defer { e.stop() }
        #expect(e.mapFaultCount == 0 && out.filter { $0.status == 0xFC }.isEmpty)
    }

    /// R46-02: ein verspäteter Puls trägt die Lückenmarke, die regulären davor und danach nicht.
    @Test func aLatePulseCarriesAGapMark() {
        let song = Song(scenes: [SongScene(pattern: 0, bars: 2)], enabled: true, loops: false)
        let (_, _, e) = run(bpm: 120, pulses: 13, song: song, late: 6)
        defer { e.stop() }
        let ring = e.songPulseRing
        let recs = (1...ring.latestSeq).compactMap { ring.record($0) }
        #expect(recs.count == 13)
        #expect(recs.enumerated().filter { $0.element.gap }.map(\.offset) == [6, 7], "Lücke vor 6 (verspätet) und vor 7 (zurück aufs Raster)")
    }

    /// R46-05: Anfragen über die jüngste Sequenz sind ungültig, auch mit Überlauf im Platzindex.
    @Test func theRingRefusesSequencesBeyondTheLatest() {
        let r = SongPulseRing()
        r.push(session: 1, map: 0, host: 5, songPulse: 0, pulseTicks: 1, kind: .entry, jump: 0x0123_4567)
        #expect(r.record(1)?.jump == 0x0123_4567, "volle 32 Bit")
        #expect(r.record(1 + (1 << 63)) == nil && r.record(2) == nil)
    }
}
