import Testing
import Foundation
@testable import VintageSequencer

/// v1.20.447 (Plan „kleine DAW“, Schritt 3): Regionen teilen, verbinden, wiederholen, Mehrfachauswahl.
@MainActor @Suite(.serialized) struct RegionEditTests {

    /// 120 BPM, 48 kHz: 1000 Frames je Puls.
    private let time = RegionTime(bpm: 120, map: nil)

    private func note(_ start: Int, _ length: Int, _ pitch: Int = 60) -> MIDINote {
        MIDINote(start: start, length: length, pitch: pitch, velocity: 100)
    }

    private func grouped(_ um: UndoManager, _ body: () -> Void) { um.beginUndoGrouping(); body(); um.endUndoGrouping() }

    @Test func audioSplitAndJoinAreInverse() throws {
        let r = AudioRegionRef(file: "/x.caf", start: 96, offset: 10, length: 96_000, sampleRate: 48_000, fadeIn: 100, fadeOut: 200)
        let (a, b) = try #require(RegionOps.split(r, atPulse: 144, time: time))
        #expect(a.id == r.id && a.start == 96 && a.offset == 10 && a.length == 48_000 && a.fadeIn == 100 && a.fadeOut == 0)
        #expect(b.id != r.id && b.start == 144 && b.offset == 48_010 && b.length == 48_000 && b.fadeIn == 0 && b.fadeOut == 200)
        #expect(RegionOps.split(r, atPulse: 96, time: time) == nil, "am Anfang")
        #expect(RegionOps.split(r, atPulse: 192, time: time) == nil, "am Ende")
        #expect(RegionOps.split(r, atPulse: 50, time: time) == nil, "davor")
        let j = try #require(RegionOps.join(a, b, time: time))
        #expect(j == r, "Verbinden stellt die ursprüngliche Region her")
        var moved = b; moved.start += 6
        #expect(RegionOps.join(a, moved, time: time) == nil, "Lücke im Stück")
        var other = b; other.file = "/y.caf"
        #expect(RegionOps.join(a, other, time: time) == nil, "andere Datei")
    }

    @Test func audioSplitUnderATempoMapStaysSeamless() throws {
        let map = TempoMap(version: 0, tempi: [(pulse: 0, bpm: 120), (pulse: 120, bpm: 60)])
        let t = RegionTime(bpm: 120, map: map)
        let r = AudioRegionRef(file: "/x.caf", start: 96, length: 96_000, sampleRate: 48_000)
        let (a, b) = try #require(RegionOps.split(r, atPulse: 132, time: t))
        // 24 Pulse zu 1000 Frames, dann 12 Pulse zu 2000 Frames.
        #expect(a.length == 48_000)
        #expect(abs(RegionOps.end(a, time: t) - b.start) < 1e-9)
        #expect(abs(RegionOps.end(b, time: t) - RegionOps.end(r, time: t)) < 1e-9)
    }

    @Test func midiSplitMovesLaterNotesRight() throws {
        let r = MIDIRegion(name: "R", start: 3840, length: 3840, notes: [note(0, 2000), note(1920, 10), note(3000, 10)])
        let (a, b) = try #require(RegionOps.split(r, atTick: 3840 + 1920))
        #expect(a.id == r.id && a.length == 1920 && a.notes.map(\.start) == [0] && a.notes[0].length == 2000)
        #expect(b.start == 5760 && b.length == 1920 && b.notes.map(\.start) == [0, 1080])
        #expect(RegionOps.split(r, atTick: 3840) == nil && RegionOps.split(r, atTick: 7680) == nil)
    }

    @Test func midiJoinKeepsOnlyWhatSounds() throws {
        let a = MIDIRegion(name: "A", start: 0, length: 960, notes: [note(0, 2000), note(1000, 10)])   // zweite verdeckt
        let b = MIDIRegion(name: "B", start: 1920, length: 960, notes: [note(100, 10, 64)])
        let j = try #require(RegionOps.join([b, a]))
        #expect(j.id == a.id && j.name == "A" && j.start == 0 && j.length == 2880)
        #expect(j.notes.map(\.start) == [0, 2020] && j.notes.map(\.length) == [960, 10])
        #expect(RegionOps.join([a]) == nil)
    }

    @Test func engineSplitJoinRepeatOnMIDIWithUndo() throws {
        let e = SequencerEngine()
        let um = e.documentUndo; um.groupsByEvent = false
        e.undoManager = um
        var track: TrackData?
        grouped(um) { track = e.addLinearMIDITrackUndoable(actionName: "add") }
        let t = try #require(track)
        var rid: UUID?
        grouped(um) { rid = e.addLinearMIDIRegion(t.id, atTick: 0, lengthTicks: 7680, actionName: "r") }
        let r = try #require(rid)
        grouped(um) {
            e.editLinearMIDIRegion(t.id, region: r, actionName: "x")
            t.lane.regions[0].notes = [MIDINote(start: 0, length: 10, pitch: 60, velocity: 100),
                                       MIDINote(start: 4000, length: 10, pitch: 62, velocity: 100)]
        }
        e.regionSelection.set([r], track: t.id, kind: .midi)
        var made: [UUID] = []
        grouped(um) { made = e.splitLinearMIDIRegions(t.id, regions: [r], atPulse: 96) }
        #expect(made.count == 1 && t.lane.regions.count == 2)
        #expect(t.lane.regions.map(\.start) == [0, 3840] && t.lane.regions[1].notes.map(\.start) == [160])
        grouped(um) { _ = e.joinLinearMIDIRegions(t.id, regions: Set(t.lane.regions.map(\.id))) }
        #expect(t.lane.regions.count == 1 && t.lane.regions[0].length == 7680 && t.lane.regions[0].notes.count == 2)
        var copies: [UUID] = []
        grouped(um) { copies = e.repeatLinearMIDIRegions(t.id, regions: [r]) }
        #expect(copies.count == 1 && t.lane.regions.map(\.start) == [0, 7680])
        #expect(Set(t.lane.regions[1].notes.map(\.id)).isDisjoint(with: t.lane.regions[0].notes.map(\.id)), "neue Notenkennungen")
        um.undo()
        #expect(t.lane.regions.count == 1)
        um.undo()
        #expect(t.lane.regions.map(\.start) == [0, 3840], "Verbinden rückgängig")
        um.undo()
        #expect(t.lane.regions.count == 1 && t.lane.regions[0].length == 7680, "Teilen rückgängig")
        um.redo()
        #expect(t.lane.regions.count == 2)
    }

    @Test func engineAudioCommandsUseTheSelection() throws {
        let e = SequencerEngine()
        let um = e.documentUndo; um.groupsByEvent = false
        e.undoManager = um
        let ch = try #require(e.rack.addLinearChannel(name: "A"))
        let r = AudioRegionRef(file: "/nonexistent.caf", start: 0, length: 192_000, sampleRate: 48_000)
        grouped(um) { e.setLinearRegionsUndoable(ch, [r], actionName: "set") }
        let fpp = e.regionTime.frames(1, at: 0, rate: 48_000)
        e.regionSelection.set([r.id], track: ch, kind: .audio)
        e.songState.startBar = 1
        grouped(um) { e.splitSelectedRegions() }
        var regs = try #require(e.rack.channel(ch)?.audioLinear?.regions)
        #expect(regs.count == 2 && regs[0].length == Int((96 * fpp).rounded()))
        #expect(e.regionSelection.ids == [regs[1].id], "rechter Teil gewählt")
        e.regionSelection.set(regs.map(\.id), track: ch, kind: .audio)
        grouped(um) { e.joinSelectedRegions() }
        regs = try #require(e.rack.channel(ch)?.audioLinear?.regions)
        #expect(regs == [r])
        grouped(um) { e.repeatSelectedRegions() }
        regs = try #require(e.rack.channel(ch)?.audioLinear?.regions)
        #expect(regs.count == 2 && abs(regs[1].start - RegionOps.end(r, time: e.regionTime)) < 1e-9)
        e.regionSelection.set(regs.map(\.id), track: ch, kind: .audio)
        grouped(um) { e.removeSelectedRegions() }
        #expect(e.rack.channel(ch)?.audioLinear?.regions.isEmpty == true && e.regionSelection.isEmpty)
        um.undo()
        #expect(e.rack.channel(ch)?.audioLinear?.regions.count == 2, "ein Undo-Schritt für die ganze Auswahl")
    }

    /// Codex 162-4: Schnitt im absoluten Frameraster, beide Teile schließen ohne fehlenden oder doppelten Frame an.
    @Test func audioSplitIsSeamlessInTheFrameGrid() throws {
        let map = TempoMap(version: 0, tempi: [(pulse: 0, bpm: 120), (pulse: 192, bpm: 60)])
        let t = RegionTime(bpm: 120, map: map)
        let r = AudioRegionRef(file: "/x.caf", start: 6, length: 100_000, sampleRate: 44_100)
        let (a, b) = try #require(RegionOps.split(r, atPulse: 96, time: t))
        let s0 = t.frame(atPulse: a.start, rate: 44_100), s1 = t.frame(atPulse: b.start, rate: 44_100)
        #expect(s0 + Double(a.length) == s1, "links endet genau dort, wo rechts beginnt")
        #expect(b.offset == a.offset + a.length && a.length + b.length == r.length)
    }

    /// Codex 163: ohne Karte rechnet der Schnitt wie `songFrames` (88 BPM, 44,1 kHz, Start 198, Schnitt 288).
    @Test func audioSplitWithoutMapMatchesPlaybackRounding() throws {
        let t = RegionTime(bpm: 88, map: nil)
        let r = AudioRegionRef(file: "/x.caf", start: 198, length: 150_000, sampleRate: 44_100)
        let (a, b) = try #require(RegionOps.split(r, atPulse: 288, time: t))
        let fpp = 44_100 * 2.5 / 88.0
        let leftStart = a.songFrames(framesPerPulse: fpp), rightStart = b.songFrames(framesPerPulse: fpp)
        #expect(leftStart + a.length == rightStart, "\(leftStart) + \(a.length) ≠ \(rightStart)")
        #expect(a.length + b.length == r.length)
    }

    /// Codex 162-2: kein Teil unter einer Sechzehntel (der Schreibweg würde es verlängern).
    @Test func midiSplitRefusesPartsBelowASixteenth() {
        let r = MIDIRegion(name: "R", start: 0, length: 3960, notes: [note(3840, 240)])
        #expect(RegionOps.split(r, atTick: 3840) == nil)
        #expect(RegionOps.split(r, atTick: 100) == nil)
        #expect(RegionOps.split(r, atTick: 3720) != nil)
        // Engine meldet den richtigen Grund (Codex 163).
        let e = SequencerEngine()
        e.undoManager = nil
        guard let tr = e.addLinearMIDITrackUndoable(actionName: "x"),
              let id = e.addLinearMIDIRegion(tr.id, atTick: 0, lengthTicks: 3960, actionName: "r") else {
            Issue.record("Spur oder Region fehlt"); return
        }
        #expect(e.splitLinearMIDIRegions(tr.id, regions: [id], atPulse: 96).isEmpty)
        #expect(e.transportState.transportHint == e.strings.regionSplitTooShort)
        #expect(e.splitLinearMIDIRegions(tr.id, regions: [id], atPulse: 200).isEmpty)
        #expect(e.transportState.transportHint == e.strings.regionSplitOutside)
    }

    /// Codex 162-3: gemischt stumme Regionen werden nicht verbunden.
    @Test func midiJoinRefusesMixedMute() {
        let a = MIDIRegion(name: "A", start: 0, length: 960, notes: [note(0, 10)])
        let b = MIDIRegion(name: "B", start: 960, length: 960, notes: [note(0, 10, 64)], isMuted: true)
        #expect(RegionOps.join([a, b]) == nil)
        var c = a; c.isMuted = true
        #expect(RegionOps.join([c, b])?.isMuted == true)
    }

    /// Codex 162-1/5/6: Rechtsklick wirkt auf die angeklickte Region, verschwundene Kennungen fallen weg, ein gesperrtes
    /// Löschen behält die Auswahl.
    @Test func commandsUseTargetAndOnlyLiveRegions() throws {
        let e = SequencerEngine()
        let um = e.documentUndo; um.groupsByEvent = false
        e.undoManager = um
        let ch = try #require(e.rack.addLinearChannel(name: "A"))
        let a = AudioRegionRef(file: "/nonexistent.caf", start: 0, length: 48_000, sampleRate: 48_000)
        grouped(um) { e.setLinearRegionsUndoable(ch, [a], actionName: "set") }
        var track: TrackData?
        grouped(um) { track = e.addLinearMIDITrackUndoable(actionName: "add") }
        let t = try #require(track)
        var mid: UUID?
        grouped(um) { mid = e.addLinearMIDIRegion(t.id, atTick: 0, lengthTicks: 3840, actionName: "r") }
        let m = try #require(mid)
        e.regionSelection.set([a.id], track: ch, kind: .audio)
        grouped(um) { e.repeatSelectedRegions(target: RegionTarget(track: t.id, id: m, kind: .midi)) }
        #expect(e.rack.channel(ch)?.audioLinear?.regions.count == 1, "Audio unberührt")
        #expect(t.lane.regions.count == 2, "angeklickte MIDI-Region wiederholt")
        let copy = try #require(t.lane.regions.last?.id)
        #expect(e.regionSelection.ids == [copy] && e.regionSelection.track == t.id)
        um.undo()
        #expect(e.regionScope() == nil, "Kopie per Undo weg: keine wirksame Auswahl")
        e.regionSelection.click(m, track: t.id, kind: .midi, extend: true)
        #expect(e.regionScope()?.ids == [m])
        // Gesperrt (Aufnahme hält die Lane): Löschen scheitert, Auswahl bleibt.
        final class Holder {}
        let h = Holder()
        #expect(t.lane.claimRegions(h))
        e.regionSelection.set([m], track: t.id, kind: .midi)
        e.removeSelectedRegions()
        #expect(t.lane.regions.count == 1 && e.regionSelection.ids == [m])
        t.lane.releaseRegions(h)
        grouped(um) { e.removeLinearMIDITrackUndoable(t.id, actionName: "rm") }
        #expect(e.regionScope() == nil, "Spur entfernt")
    }

    // MARK: v1.20.450 – Raster, gemeinsames Ziehen, Zwischenablage

    @Test func snapFollowsTheMeterMap() {
        var m = ArrangementModel()
        m.meters = [MeterPoint(bar: 0, meter: .common), MeterPoint(bar: 2, meter: TimeSignature(numerator: 6, denominator: 8))]
        #expect(RegionSnap.off.snap(13.3, model: m) == 13.3)
        #expect(RegionSnap.sixteenth.snap(13.3, model: m) == 12)
        #expect(RegionSnap.beat.snap(40, model: m) == 48)               // 4/4: Viertel = 24 Pulse
        #expect(RegionSnap.beat.snap(197, model: m) == 192 + 12 * 0)    // ab Takt 2 (Puls 192) Achtel = 12 Pulse
        #expect(RegionSnap.beat.snap(199, model: m) == 204)
        #expect(RegionSnap.bar.snap(140, model: m) == 96)
        #expect(RegionSnap.bar.snap(150, model: m) == 192)
        #expect(RegionSnap.bar.snap(230, model: m) == 192 + 72 * 1)      // 6/8-Takt = 72 Pulse; 230 näher an 264
        let reg = AudioRegionRef(file: "/x.caf", start: 0, length: 48_000, sampleRate: 48_000)
        let e = LinearRegionView.gestureEdit(reg, part: .body, dx: 140, snap: true, time: RegionTime(bpm: 120, map: nil),
                                             pointsPerPulse: 1, fileFrames: nil, grid: .bar, model: m)
        #expect(e.start == 96)
    }

    @Test func groupMoveIsOneUndoStepAndStopsAtZero() throws {
        let e = SequencerEngine()
        let um = e.documentUndo; um.groupsByEvent = false
        e.undoManager = um
        var track: TrackData?
        grouped(um) { track = e.addLinearMIDITrackUndoable(actionName: "add") }
        let t = try #require(track)
        var a: UUID?, b: UUID?, c: UUID?
        grouped(um) {
            a = e.addLinearMIDIRegion(t.id, atTick: 960, lengthTicks: 960, actionName: "r")
            b = e.addLinearMIDIRegion(t.id, atTick: 3840, lengthTicks: 960, actionName: "r")
            c = e.addLinearMIDIRegion(t.id, atTick: 9600, lengthTicks: 960, actionName: "r")
        }
        e.regionSelection.set([try #require(a), try #require(b)], track: t.id, kind: .midi)
        grouped(um) { #expect(e.moveSelectedRegions(byPulses: 48)) }
        #expect(t.lane.regions.map(\.start) == [960 + 1920, 3840 + 1920, 9600])
        grouped(um) { #expect(e.moveSelectedRegions(byPulses: -1000)) }
        #expect(t.lane.regions.map(\.start) == [0, 2880, 9600], "früheste bleibt bei 0, Abstand bleibt")
        um.undo()
        #expect(t.lane.regions.map(\.start) == [2880, 5760, 9600])
        _ = c
        // Audio
        let ch = try #require(e.rack.addLinearChannel(name: "A"))
        let r1 = AudioRegionRef(file: "/n.caf", start: 10, length: 1000, sampleRate: 48_000)
        let r2 = AudioRegionRef(file: "/n.caf", start: 50, length: 1000, sampleRate: 48_000)
        grouped(um) { e.setLinearRegionsUndoable(ch, [r1, r2], actionName: "s") }
        e.regionSelection.set([r1.id, r2.id], track: ch, kind: .audio)
        grouped(um) { #expect(e.moveSelectedRegions(byPulses: -20)) }
        #expect(e.rack.channel(ch)?.audioLinear?.regions.map(\.start) == [0, 40])
    }

    @Test func copyCutPasteAtStartPosition() throws {
        let e = SequencerEngine()
        let um = e.documentUndo; um.groupsByEvent = false
        e.undoManager = um
        var track: TrackData?
        grouped(um) { track = e.addLinearMIDITrackUndoable(actionName: "add") }
        let t = try #require(track)
        var a: UUID?, b: UUID?
        grouped(um) {
            a = e.addLinearMIDIRegion(t.id, atTick: 3840, lengthTicks: 960, actionName: "r")
            b = e.addLinearMIDIRegion(t.id, atTick: 5760, lengthTicks: 960, actionName: "r")
        }
        e.regionSelection.set([try #require(a), try #require(b)], track: t.id, kind: .midi)
        #expect(e.copySelectedRegions())
        e.songState.startBar = 4                                            // Puls 384 = Tick 15360
        grouped(um) { e.pasteRegions() }
        #expect(t.lane.regions.count == 4)
        let pasted = t.lane.regions.suffix(2)
        #expect(pasted.map(\.start) == [15360, 17280], "Abstand bleibt")
        #expect(Set(pasted.map(\.id)).isDisjoint(with: [a!, b!]))
        #expect(e.regionSelection.ids == Set(pasted.map(\.id)))
        um.undo()
        #expect(t.lane.regions.count == 2)
        // Ausschneiden: ein Undo-Schritt, danach an anderer Stelle einsetzen.
        e.regionSelection.set([a!], track: t.id, kind: .midi)
        grouped(um) { e.cutSelectedRegions() }
        #expect(t.lane.regions.map(\.id) == [b!])
        e.songState.startBar = 0
        grouped(um) { e.pasteRegions() }
        #expect(t.lane.regions.map(\.start) == [5760, 0])
        // Audio-Zwischenablage passt nicht auf eine MIDI-Spur: Herkunftsspur.
        let ch = try #require(e.rack.addLinearChannel(name: "A"))
        let r = AudioRegionRef(file: "/n.caf", start: 0, length: 1000, sampleRate: 48_000)
        grouped(um) { e.setLinearRegionsUndoable(ch, [r], actionName: "s") }
        e.regionSelection.set([r.id], track: ch, kind: .audio)
        #expect(e.copySelectedRegions())
        e.regionSelection.set([b!], track: t.id, kind: .midi)
        #expect(e.pasteTarget() == ch)
    }

    /// Codex 164-1/2/3: gesperrtes Ausschneiden behält die Zwischenablage; Rechtsklick-Ziel und Herkunft für Einsetzen.
    @Test func clipboardSurvivesBlockedCutAndPasteFindsTheRightTrack() throws {
        let e = SequencerEngine()
        let um = e.documentUndo; um.groupsByEvent = false
        e.undoManager = um
        var ta: TrackData?, tb: TrackData?
        grouped(um) { ta = e.addLinearMIDITrackUndoable(actionName: "a"); tb = e.addLinearMIDITrackUndoable(actionName: "b") }
        let a = try #require(ta), b = try #require(tb)
        var ra: UUID?, rb: UUID?
        grouped(um) {
            ra = e.addLinearMIDIRegion(a.id, atTick: 0, lengthTicks: 960, actionName: "r")
            rb = e.addLinearMIDIRegion(b.id, atTick: 0, lengthTicks: 960, actionName: "r")
        }
        e.regionSelection.set([try #require(ra)], track: a.id, kind: .midi)
        grouped(um) { e.cutSelectedRegions() }
        guard case .midi(let first)? = e.regionSelection.clipboard else { Issue.record("leer"); return }
        // B ist von einer Aufnahme belegt: Ausschneiden scheitert, die Zwischenablage bleibt A.
        final class Holder {}
        let h = Holder()
        #expect(b.lane.claimRegions(h))
        e.regionSelection.set([try #require(rb)], track: b.id, kind: .midi)
        e.cutSelectedRegions()
        #expect(e.regionSelection.clipboard == .midi(first) && e.regionSelection.clipboardSource == a.id)
        b.lane.releaseRegions(h)
        // Rechtsklick auf B setzt dort ein, nicht auf der gewählten Spur.
        e.regionSelection.clear()
        #expect(e.pasteTarget(RegionTarget(track: b.id, id: rb!, kind: .midi)) == b.id)
        #expect(e.pasteTarget(RegionTarget(track: b.id, id: rb!, kind: .audio)) == nil, "Art passt nicht")
        // Nach Undo einer Einsetzung zählt die verschwundene Auswahl nicht: Herkunft A.
        e.regionSelection.set([rb!], track: b.id, kind: .midi)
        grouped(um) { e.pasteRegions() }
        #expect(b.lane.regions.count == 2)
        um.undo()
        #expect(e.pasteTarget() == a.id)
    }

    /// Codex 164-4/5: Vorschau und Schreiben nutzen denselben zulässigen Versatz; ohne Bereich keine Bewegung.
    @Test func groupMoveRangeIsSharedAndEmptyMeansNoMove() throws {
        let e = SequencerEngine()
        e.undoManager = nil
        let ch = try #require(e.rack.addLinearChannel(name: "A"))
        let r1 = AudioRegionRef(file: "/n.caf", start: 12, length: 1000, sampleRate: 48_000)
        let r2 = AudioRegionRef(file: "/n.caf", start: 60, length: 1000, sampleRate: 48_000)
        e.setLinearRegionsUndoable(ch, [r1, r2], actionName: "s")
        e.regionSelection.set([r1.id, r2.id], track: ch, kind: .audio)
        #expect(e.clampedGroupMove(-36) == -12)
        #expect(e.moveSelectedRegions(byPulses: -36))
        #expect(e.rack.channel(ch)?.audioLinear?.regions.map(\.start) == [0, 48])
        // MIDI mit einer (geladenen) Region über die Höchstlage hinaus: kein zulässiger Bereich.
        let t = try #require(e.addLinearMIDITrackUndoable(actionName: "m"))
        let x = MIDIRegion(name: "x", start: 0, length: 480)
        let y = MIDIRegion(name: "y", start: MIDITime.maxLinearTicks - 240, length: 480)
        t.lane.regions = [x, y]
        e.regionSelection.set([x.id, y.id], track: t.id, kind: .midi)
        #expect(e.groupMoveRange() == nil)
        #expect(!e.moveSelectedRegions(byPulses: 6))
        #expect(t.lane.regions.map(\.start) == [0, MIDITime.maxLinearTicks - 240])
        // Codex 165: erste Region bei 480, Bereich [−480, −240] Ticks: Rechtszug und Nullzug bewegen nichts, Linkszug geht.
        var x2 = x; x2.start = 480
        t.lane.regions = [x2, y]
        e.regionSelection.set([x2.id, y.id], track: t.id, kind: .midi)
        #expect(e.clampedGroupMove(6) == 0 && e.clampedGroupMove(0) == 0)
        #expect(!e.moveSelectedRegions(byPulses: 6) && !e.moveSelectedRegions(byPulses: 0))
        #expect(t.lane.regions.map(\.start) == [480, MIDITime.maxLinearTicks - 240])
        #expect(e.clampedGroupMove(-3) == -6, "Linkszug bis zur oberen Grenze des Bereichs")
        #expect(e.clampedGroupMove(-30) == -12)
    }

    /// Codex 164-6: Tastaturfokus auf dem Trenner gibt die Regionskürzel nicht frei.
    @Test func dividerKeysDisableRegionShortcuts() {
        let w = WorkspaceState()
        w.layout = .split
        w.setFocusQuietly(.arrangement)
        #expect(w.arrangementActive && !w.editorActive)
        w.dividerHasKeys = true
        #expect(!w.arrangementActive && !w.editorActive)
        w.dividerHasKeys = false
        w.setFocusQuietly(.editor)
        #expect(!w.arrangementActive && w.editorActive)
    }

    @Test func selectionClicksReplaceOrExtendOnOneTrack() {
        let s = RegionSelectionState()
        let t1 = UUID(), t2 = UUID(), a = UUID(), b = UUID(), c = UUID()
        s.click(a, track: t1, kind: .audio, extend: false)
        s.click(b, track: t1, kind: .audio, extend: true)
        #expect(s.ids == [a, b] && s.track == t1)
        s.click(a, track: t1, kind: .audio, extend: true)
        #expect(s.ids == [b])
        s.ensure(b, track: t1, kind: .audio)
        #expect(s.ids == [b])
        s.click(c, track: t2, kind: .midi, extend: true)
        #expect(s.ids == [c] && s.track == t2 && s.kind == .midi, "andere Spur beginnt neu")
        s.click(c, track: t2, kind: .midi, extend: true)
        #expect(s.isEmpty && s.track == nil)
    }
}
