import Testing
import Foundation
@testable import VintageSequencer

/// Z2a-3a (Codex 118 §.400): Bearbeitungen des Arrangements als Kandidat, Verbindungsregeln, Befehlsweg mit Undo.
@Suite struct ArrangementEditTests {

    private func clip(_ start: Int, _ bars: Int, _ pattern: Int = 0, joined: Bool = false) -> ArrangementClip {
        ArrangementClip(startBar: start, bars: bars, pattern: pattern, joinsPrevious: joined)
    }

    @Test func insertMoveResizeCopyDelete() throws {
        var m = ArrangementModel()
        m = try ArrangementEdit.insertClip(clip(4, 2)).apply(to: m, patternCount: 16)
        m = try ArrangementEdit.insertClip(clip(0, 2, 1)).apply(to: m, patternCount: 16)
        #expect(m.clips.map(\.startBar) == [0, 4])                       // sortiert
        let a = m.clips[0].id
        m = try ArrangementEdit.moveClip(a, toBar: 2).apply(to: m, patternCount: 16)
        m = try ArrangementEdit.resizeClip(a, bars: 1).apply(to: m, patternCount: 16)
        m = try ArrangementEdit.copyClip(a, toBar: 8).apply(to: m, patternCount: 16)
        #expect(m.clips.map(\.startBar) == [2, 4, 8] && m.clips[2].id != a && m.clips[2].pattern == 1 && m.clips[2].bars == 1)
        m = try ArrangementEdit.deleteClip(a).apply(to: m, patternCount: 16)
        #expect(m.clips.count == 2)
    }

    @Test func collisionsOverflowAndUnknownIDsAreRejected() {
        var m = ArrangementModel()
        m.clips = [clip(0, 4), clip(4, 4)]
        #expect(throws: ArrangementEdit.Failure.invalid(.overlap(m.clips[1].id))) {
            try ArrangementEdit.resizeClip(m.clips[0].id, bars: 5).apply(to: m, patternCount: 16)
        }
        #expect(throws: ArrangementEdit.Failure.overflow) {
            try ArrangementEdit.moveClip(m.clips[1].id, toBar: Int.max).apply(to: m, patternCount: 16)
        }
        #expect(throws: ArrangementEdit.Failure.unknownClip) { try ArrangementEdit.deleteClip(UUID()).apply(to: m, patternCount: 16) }
        #expect(throws: ArrangementEdit.Failure.invalid(.pattern(m.clips[0].id))) {
            try ArrangementEdit.setPattern(m.clips[0].id, pattern: 16).apply(to: m, patternCount: 16)
        }
    }

    /// Verbindungen bleiben nur mit demselben, passend angrenzenden Vorgänger; eine eigene Phase trennt beide Seiten;
    /// eine neue Nachbarschaft verbindet nie.
    @Test func joinRules() throws {
        var m = ArrangementModel()
        m.clips = [clip(0, 2), clip(2, 2, joined: true), clip(4, 2, joined: true)]
        let ids = m.clips.map(\.id)
        // Unbeteiligte Änderung (Marker) erhält alle.
        var n = try ArrangementEdit.setMarker(ArrangementMarker(bar: 1, name: "A")).apply(to: m, patternCount: 16)
        #expect(n.clips.map(\.joinsPrevious) == [false, true, true])
        // Wegziehen trennt; Zurückziehen verbindet nicht wieder.
        n = try ArrangementEdit.moveClip(ids[2], toBar: 8).apply(to: m, patternCount: 16)
        #expect(n.clips.map(\.joinsPrevious) == [false, true, false])
        n = try ArrangementEdit.moveClip(ids[2], toBar: 4).apply(to: n, patternCount: 16)
        #expect(n.clips.map(\.joinsPrevious) == [false, true, false])
        // Phase am mittleren Clip trennt ihn von beiden Nachbarn.
        n = try ArrangementEdit.setPhase(ids[1], phase: .continuous).apply(to: m, patternCount: 16)
        #expect(n.clips.map(\.joinsPrevious) == [false, false, false])
        // Löschen des Vorgängers: neuer Nachbar, keine Verbindung.
        n = try ArrangementEdit.deleteClip(ids[1]).apply(to: m, patternCount: 16)
        #expect(n.clips.map(\.joinsPrevious) == [false, false])
        // Anderes Pattern trennt.
        n = try ArrangementEdit.setPattern(ids[1], pattern: 3).apply(to: m, patternCount: 16)
        #expect(n.clips.map(\.joinsPrevious) == [false, false, false])
        // Kopie ist nie verbunden.
        n = try ArrangementEdit.copyClip(ids[2], toBar: 6).apply(to: m, patternCount: 16)
        #expect(n.clips.map(\.joinsPrevious) == [false, true, true, false])
    }

    /// Tempopunkte behalten ihren Takt, wenn sich die Taktart davor ändert; die Naht der Endlosschleife fällt mit ihr weg.
    @Test func meterChangeKeepsTempoBarsAndSeamNeedsTheLoop() throws {
        var m = ArrangementModel()
        m.clips = [clip(0, 4)]
        m.tempi = [TempoPoint(pulse: 2 * 96, bpm: 90)]                  // Takt 2 in 4/4
        let n = try ArrangementEdit.setMeters([MeterPoint(bar: 0, meter: TimeSignature(numerator: 3, denominator: 4))])
            .apply(to: m, patternCount: 16)
        #expect(n.tempi == [TempoPoint(pulse: 2 * 72, bpm: 90)])
        m.loopsWholePiece = true; m.cycleContinuesAtSeam = true
        let off = try ArrangementEdit.setLoopsWholePiece(false).apply(to: m, patternCount: 16)
        #expect(!off.cycleContinuesAtSeam)
    }

    /// Codex 123: ungültige Taktart vor jeder Pulsrechnung abgelehnt; Marker ändern nur Marker; gleiche Phase trennt nicht.
    @Test func review123ModelRules() throws {
        var m = ArrangementModel()
        m.clips = [clip(0, 4)]
        m.tempi = [TempoPoint(pulse: 96, bpm: 90)]
        for bad in [TimeSignature(numerator: 4, denominator: 0), TimeSignature(numerator: Int.max, denominator: 4)] {
            #expect(throws: ArrangementEdit.Failure.invalid(.meters)) {
                try ArrangementEdit.setMeters([MeterPoint(bar: 0, meter: bad)]).apply(to: m, patternCount: 16)
            }
        }
        var j = ArrangementModel()
        j.clips = [clip(0, 2), clip(2, 2, joined: true)]
        j.clips[1].phase = .clip                                         // wirksam gleich der Stückphase
        try j.validate(patternCount: 16)
        let n = try ArrangementEdit.setMarker(ArrangementMarker(bar: 0, name: "Intro")).apply(to: j, patternCount: 16)
        #expect(n.clips == j.clips && n.markers.count == 1)
        var k = ArrangementModel()
        k.clips = [clip(0, 2), clip(2, 2, joined: true), clip(4, 2, joined: true)]
        let same = try ArrangementEdit.setPhase(k.clips[1].id, phase: nil).apply(to: k, patternCount: 16)
        #expect(same == k)
    }

    /// Codex 123-7/8: Kürzen setzt eine Startlage hinter dem Ende zurück; Marker-Undo stellt nur Marker zurück.
    @MainActor @Test func startBarAndMarkerUndo() {
        let e = SequencerEngine()
        let um = e.documentUndo; um.groupsByEvent = false
        e.undoManager = um
        e.replaceSong(Song(enabled: true))
        var a = ArrangementModel()
        a.clips = [clip(0, 8)]
        e._installArrangement(a)
        e.songState.startBar = 6
        um.beginUndoGrouping()
        e.applyArrangementEdit(.resizeClip(a.clips[0].id, bars: 2), expectedRevision: e.arrangementRevision,
                               document: e.documentEpoch, actionName: "kurz")
        um.endUndoGrouping()
        #expect(e.songState.startBar == 0)
        um.beginUndoGrouping()
        e.applyArrangementEdit(.setMarker(ArrangementMarker(bar: 1, name: "B")), expectedRevision: e.arrangementRevision,
                               document: e.documentEpoch, actionName: "Marker")
        um.endUndoGrouping()
        um.undo()                                                         // nur der Marker
        #expect(e.arrangementModel?.markers.isEmpty == true && e.arrangementModel?.clips.first?.bars == 2)
        um.undo()                                                         // Kürzen
        #expect(e.arrangementModel?.clips.first?.bars == 8)
    }

    /// Befehlsweg: Stand und Dokument geprüft, ein Undo-Paar, Ablehnung ohne Änderung an Zustand und Verlauf.
    @MainActor @Test func commandPathWithUndoAndRejections() throws {
        let e = SequencerEngine()
        let um = e.documentUndo; um.groupsByEvent = false
        e.undoManager = um
        #expect(e.applyArrangementEdit(.insertClip(clip(0, 1)), expectedRevision: e.arrangementRevision,
                                       document: e.documentEpoch, actionName: "x") == .notArrangement)
        e.replaceSong(Song(enabled: true))
        e._installArrangement(ArrangementModel())
        let r0 = e.arrangementRevision
        um.beginUndoGrouping()
        #expect(e.applyArrangementEdit(.insertClip(clip(0, 2)), expectedRevision: r0, document: e.documentEpoch,
                                       actionName: "Clip") == .applied)
        um.endUndoGrouping()
        #expect(e.arrangementModel?.clips.count == 1 && e.hasUnsavedChanges && e.arrangementRevision == r0 + 1)
        // Veralteter Stand und Kollision: nichts ändert sich, kein neuer Undo-Schritt.
        let before = e.arrangementModel
        #expect(e.applyArrangementEdit(.insertClip(clip(1, 1)), expectedRevision: r0, document: e.documentEpoch,
                                       actionName: "x") == .stale)
        #expect(e.applyArrangementEdit(.insertClip(clip(1, 1)), expectedRevision: e.arrangementRevision,
                                       document: e.documentEpoch, actionName: "x") == .invalid)
        #expect(e.arrangementModel == before && um.canUndo && !um.canRedo)
        um.undo()
        #expect(e.arrangementModel?.clips.isEmpty == true)
        um.redo()
        #expect(e.arrangementModel == before)
        // Altweg gesperrt: kein Song-Schreiben im Arrangement.
        let song = e.song
        e.setSongUndoable(Song(scenes: [SongScene(pattern: 1, bars: 2)], enabled: true), actionName: "x")
        #expect(e.song == song)
        #expect(e.regionToCycle(track: UUID(), region: UUID(), actionName: "x") == nil)
        e.setPerformanceArmed(true)
        #expect(!e.performance.armed)
    }

    /// Abnahmeablauf Codex 118 §.404: leeres Projekt → Clip ab Takt 3 → verlängern → Tempo- und Taktartpunkt im Clip →
    /// weiterhin genau ein Clip → verschieben, kopieren, Pattern wechseln, löschen → Undo bis leer.
    @MainActor @Test func timelineAcceptancePath() throws {
        let e = SequencerEngine()
        let um = e.documentUndo; um.groupsByEvent = false
        e.undoManager = um
        e.replaceSong(Song(enabled: true))
        e._installArrangement(ArrangementModel())
        func run(_ op: ArrangementEdit) -> SequencerEngine.ArrangementEditResult {
            um.beginUndoGrouping()
            defer { um.endUndoGrouping() }
            return e.applyArrangementEdit(op, expectedRevision: e.arrangementRevision, document: e.documentEpoch, actionName: "x")
        }
        #expect(run(.insertClip(ArrangementClip(startBar: 2, bars: 1, pattern: 0))) == .applied)
        let id = try #require(e.arrangementModel?.clips.first?.id)
        #expect(run(.resizeClip(id, bars: 4)) == .applied)
        let p = try #require(e.arrangementModel?.pulse(ofBar: 3))
        #expect(run(.setTempi([TempoPoint(pulse: p, bpm: 90)])) == .applied)
        #expect(run(.setMeters([MeterPoint(bar: 0, meter: .common),
                                MeterPoint(bar: 4, meter: TimeSignature(numerator: 3, denominator: 4))])) == .applied)
        #expect(e.arrangementModel?.clips.count == 1 && e.arrangementModel?.clips.first?.id == id)
        // Der Tempopunkt bleibt an seinem Takt.
        #expect(e.arrangementModel?.tempi.first?.pulse == e.arrangementModel?.pulse(ofBar: 3))
        #expect(run(.moveClip(id, toBar: 3)) == .applied)
        #expect(run(.copyClip(id, toBar: 8)) == .applied)
        #expect(run(.setPattern(id, pattern: 2)) == .applied)
        #expect(run(.deleteClip(id)) == .applied)
        #expect(e.arrangementModel?.clips.count == 1)
        while um.canUndo { um.undo() }
        #expect(e.arrangementModel == ArrangementModel())
    }

    /// Codex 135-1: Takt unter dem Zeiger über die Taktartkarte, Grenzen gehören nach rechts; Einrasten an den beiden
    /// Grenzen des enthaltenden Takts.
    @Test func timelineGeometryFollowsMeterMap() {
        var m = ArrangementModel()
        m.meters = [MeterPoint(bar: 0, meter: .common), MeterPoint(bar: 1, meter: TimeSignature(numerator: 3, denominator: 4))]
        let g = TimelineGeometry(model: m, ppp: 48 / CGFloat(Song.pulsesPerBar))
        #expect(g.x(1) == 48 && g.x(2) == 84 && g.x(3) == 120)
        #expect(g.bar(at: 0) == 0 && g.bar(at: 47.9) == 0 && g.bar(at: 48) == 1 && g.bar(at: 49) == 1)
        #expect(g.bar(at: 66) == 1 && g.bar(at: 83.9) == 1 && g.bar(at: 84) == 2 && g.bar(at: 85) == 2)
        #expect(g.nearestBar(52) == 1 && g.nearestBar(65) == 1 && g.nearestBar(67) == 2 && g.nearestBar(83) == 2)
        #expect(g.nearestBar(20) == 0 && g.nearestBar(30) == 1)
        // Wiedergabeende rundet weiter auf.
        #expect(m.barCovering(97) == 2 && m.barContaining(97) == 1)
    }

    /// Codex 136: gebrochener Zoom (7/16, 240 pt dreimal herausgezoomt) trifft exakte Grenzen; BPM-Entwurf verlustfrei.
    @Test func timelineGeometryAtFractionalZoom() {
        var m = ArrangementModel()
        m.meters = [MeterPoint(bar: 0, meter: TimeSignature(numerator: 7, denominator: 16))]
        let g = TimelineGeometry(model: m, ppp: CGFloat(240.0 / 1.5 / 1.5 / 1.5) / CGFloat(Song.pulsesPerBar))
        for b in [1, 9, 10, 333, 1000] {
            let x = g.x(b)
            #expect(g.bar(at: x) == b && g.bar(at: x.nextDown) == b - 1 && g.bar(at: x.nextUp) == b)
            #expect(g.nearestBar(x) == b)
        }
        for v in [120.0, 120.125, 99.999, 33.333333] {
            #expect(Double(ArrangementTimelineView.bpmDraft(v)) == v)
        }
    }

    /// Codex 137: Linealstriche nur im Fenster, auch bei sehr fernem Inhalt; dieselben Striche wie ab Takt 1.
    @Test func rulerMarksOnlyInWindow() {
        var m = ArrangementModel()
        m.meters = [MeterPoint(bar: 0, meter: .common), MeterPoint(bar: 5, meter: TimeSignature(numerator: 3, denominator: 4))]
        let ppp: CGFloat = 48 / CGFloat(Song.pulsesPerBar)
        let far = RulerScale.marks(model: m, ppp: ppp, from: 1_073_000_000, width: 8192)
        #expect(!far.isEmpty && far.count <= 8192 / 36 + 1)
        let whole = RulerScale.marks(model: m, ppp: ppp, from: 0, width: 4096)
        let part = RulerScale.marks(model: m, ppp: ppp, from: 1024, width: 1024)
        #expect(part == whole.filter { $0.x >= 1024 && $0.x < 2048 })
        #expect(whole.first?.bar == 0 && whole[5].x == 240 && whole[6].x == 276)
    }

    /// Codex 138-3: Taktnummern halten über kurze Taktartabschnitte hinweg Abstand, fensterunabhängig.
    @Test func rulerLabelsKeepDistanceAcrossShortSections() {
        var m = ArrangementModel()
        m.meters = [MeterPoint(bar: 0, meter: .common), MeterPoint(bar: 10, meter: TimeSignature(numerator: 1, denominator: 16)),
                    MeterPoint(bar: 11, meter: .common), MeterPoint(bar: 12, meter: TimeSignature(numerator: 1, denominator: 16)),
                    MeterPoint(bar: 13, meter: TimeSignature(numerator: 1, denominator: 16))]
        let ppp: CGFloat = 12 / CGFloat(Song.pulsesPerBar)
        let whole = RulerScale.marks(model: m, ppp: ppp, from: 0, width: 4000)
        let labels = whole.filter(\.label).map(\.x)
        #expect(labels.count > 3)
        #expect(zip(labels, labels.dropFirst()).allSatisfy { $1 - $0 >= 28 })
        let part = RulerScale.marks(model: m, ppp: ppp, from: 120, width: 1000)
        #expect(part == whole.filter { $0.x >= 120 && $0.x < 1120 })
    }

    /// §.404 Teil 2: Pattern-Ausschnitt über den ganzen Clip (auch über Kartenpunkte), Lücke ohne Pattern-Bezug,
    /// Taktraster der Piano Roll und Regionskarte aus dem Modell.
    @MainActor @Test func linearViewsFollowArrangementMaps() {
        var a = ArrangementModel()
        a.meters = [MeterPoint(bar: 0, meter: .common), MeterPoint(bar: 4, meter: TimeSignature(numerator: 3, denominator: 4))]
        a.clips = [ArrangementClip(startBar: 2, bars: 4, pattern: 0), ArrangementClip(startBar: 9, bars: 1, pattern: 1)]
        a.tempi = [TempoPoint(pulse: a.pulse(ofBar: 3)!, bpm: 90)]
        let p = { (b: Int) in a.pulse(ofBar: b)! }
        // Clip über Taktart- und Tempopunkt: ein Ausschnitt über die ganze Dauer.
        #expect(PatternSectionWindow.current(a, pulse: p(5)) == PatternSectionWindow(start: p(2), pulses: p(6) - p(2)))
        // Lücke zwischen Clips, hinter dem letzten der Takt an der Stelle.
        #expect(PatternSectionWindow.current(a, pulse: p(7)) == PatternSectionWindow(start: p(6), pulses: p(9) - p(6)))
        #expect(PatternSectionWindow.current(a, pulse: p(12)) == PatternSectionWindow(start: p(12), pulses: p(13) - p(12)))
        // Taktraster: 4/4 bis Takt 4, danach 3/4.
        let m = TickMeter(arrangement: a)
        #expect(m.segments.count == 2 && m.tick(ofBar: 5) - m.tick(ofBar: 4) == MIDITime.ticksPerBar(TimeSignature(numerator: 3, denominator: 4)))
        #expect(m.bar(at: m.tick(ofBar: 6)) == 6)
        // Regionskarte: dieselbe wie das Inhaltsende.
        let e = SequencerEngine()
        e.replaceSong(Song(enabled: true))
        e._installArrangement(a)
        let map = e.displayTempoMap(e.arrangementLayout(), song: e.song)
        #expect(map != nil && map?.bpm(atPulse: Double(p(4))) == 90 && map?.bpm(atPulse: 0) == e.projectBPM)
    }

    /// Codex 140: neue lineare MIDI-Region im Arrangement über die Modellkarte (3/4, auch ohne Inhalt, Wechsel darin);
    /// Ausschnitt der Pattern-Zeilen aus der hörbaren Stelle.
    @MainActor @Test func linearMIDIRegionUsesArrangementMap() throws {
        let e = SequencerEngine()
        e.replaceSong(Song(enabled: true))
        var a = ArrangementModel()
        a.meters = [MeterPoint(bar: 0, meter: TimeSignature(numerator: 3, denominator: 4)),
                    MeterPoint(bar: 4, meter: .common)]
        e._installArrangement(a)
        let t = try #require(e.addLinearMIDITrackUndoable(actionName: "x"))
        let id = try #require(e.addLinearMIDIRegion(t.id, atBar: 2, actionName: "x"))
        let r = try #require(t.lane.regions.first { $0.id == id })
        #expect(r.start == a.pulse(ofBar: 2)! * MIDITime.ticksPerPulse)
        #expect(r.length == (a.pulse(ofBar: 6)! - a.pulse(ofBar: 2)!) * MIDITime.ticksPerPulse)
        #expect(TickMeter(arrangement: a).bar(at: r.start) == 2)
        // An der MIDI-Grenze: abgelehnt, nicht verschoben (Codex 141).
        let lateBar = a.barContaining(Double(MIDITime.maxLinearTicks / MIDITime.ticksPerPulse)) - 2
        #expect(e.addLinearMIDIRegion(t.id, atBar: lateBar, actionName: "x") == nil)
        #expect(t.lane.regions.count == 1)
        // Ohne laufenden Song kein gemeldeter Ausschnitt: Startpunkt.
        #expect(e.songRunAnchor == nil)
        // Hörbare Stelle bestimmt den Ausschnitt, nicht der Laufanfang.
        let win = e.patternSectionWindow(e.arrangementLayout(), audible: a.pulse(ofBar: 5)!)
        #expect(win == PatternSectionWindow(start: a.pulse(ofBar: 5)!, pulses: a.pulse(ofBar: 6)! - a.pulse(ofBar: 5)!))
    }

    /// Codex 146: das Projektende der Zeitachse enthält lineare Spuren, auch bei Editor-Fokus (Song aus).
    @MainActor @Test func timelineEndIncludesLinearContentRegardlessOfFocus() throws {
        let e = SequencerEngine()
        e.replaceSong(Song(enabled: false))
        let a = ArrangementModel()
        e._installArrangement(a)
        let t = try #require(e.addLinearMIDITrackUndoable(actionName: "x"))
        _ = try #require(e.addLinearMIDIRegion(t.id, atBar: 100, actionName: "x"))
        let end = try #require(e.arrangementExportEnd(a))
        #expect(a.barCovering(end) >= 104)
    }

    /// Codex 147: gespeicherte Regionen im Arrangement mit geschriebener Karte und Projekttempo, auch wenn die
    /// Abschnittstempi gerade nicht wirken (EXT) oder keine Punkte da sind.
    @MainActor @Test func regionMapIgnoresTransportTempo() throws {
        let e = SequencerEngine()
        e.replaceSong(Song(enabled: true))
        var a = ArrangementModel()
        a.tempi = [TempoPoint(pulse: 0, bpm: 60)]
        e._installArrangement(a)
        e.sceneTemposEnabled = false
        let map = try #require(e.displayTempoMap(e.arrangementLayout(), song: e.song))
        #expect(map.bpm(atPulse: 960) == 60)
        e._installArrangement(ArrangementModel())
        let plain = try #require(e.displayTempoMap(e.arrangementLayout(), song: e.song))
        #expect(plain.bpm(atPulse: 0) == e.projectBPM)
    }
}
