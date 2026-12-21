import Testing
import Foundation
import CoreMIDI
import AppKit
@testable import VintageSequencer

/// v1.20.439 (Plan „kleine DAW“, Punkt 2): Projekte ganz ohne Step-Spuren, Farbe der linearen MIDI-Spur.
@MainActor @Suite(.serialized) struct DAWBasicsTests {

    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var notes: [UInt8] = []
        func add(_ n: UInt8) { lock.lock(); notes.append(n); lock.unlock() }
        var all: [UInt8] { lock.lock(); defer { lock.unlock() }; return notes }
    }

    private func removeAllStepRows(_ e: SequencerEngine, _ um: UndoManager) {
        um.beginUndoGrouping()
        while !e.editedPattern.tracks.isEmpty { e.removeTrackUndoable(at: 0, actionName: "Remove") }
        um.endUndoGrouping()
    }

    private func grouped<T>(_ um: UndoManager, _ body: () -> T) -> T {
        um.beginUndoGrouping(); defer { um.endUndoGrouping() }
        return body()
    }

    /// Die letzte Step-Spur lässt sich löschen; leere Patterns werden gespeichert und geladen, Undo bringt alle Zeilen
    /// zurück, danach lässt sich wieder eine Spur anlegen.
    @Test func lastStepTrackCanBeRemoved() throws {
        let e = SequencerEngine()
        let um = e.documentUndo; um.groupsByEvent = false
        e.undoManager = um
        let rowsBefore = e.patterns.map { $0.tracks.map(\.row) }
        #expect(!rowsBefore[0].isEmpty)
        removeAllStepRows(e, um)
        #expect(e.patterns.allSatisfy { $0.tracks.isEmpty })

        let data = try #require(e.saveData())
        let f = SequencerEngine()
        #expect(f.loadData(data))
        #expect(f.patterns.count == e.patterns.count && f.patterns.allSatisfy { $0.tracks.isEmpty })

        um.undo()
        #expect(e.patterns.map { $0.tracks.map(\.row) } == rowsBefore)
        um.redo()
        #expect(e.patterns.allSatisfy { $0.tracks.isEmpty })

        grouped(um) { e.addTrackUndoable(kind: .step, actionName: "Add") }
        #expect(e.patterns.allSatisfy { $0.tracks.count == 1 })
    }

    /// Ohne Step-Spuren: das Arrangement spielt seine lineare MIDI-Spur, der leere Pattern-Clip schweigt, nichts hängt.
    /// Auch im Pattern-Modus läuft der Transport über ein leeres Pattern.
    @Test func emptyPatternsPlayLinearTracks() throws {
        let e = SequencerEngine()
        let um = e.documentUndo; um.groupsByEvent = false
        e.undoManager = um
        removeAllStepRows(e, um)
        e.replaceSong(Song(enabled: true))
        var a = ArrangementModel()
        a.clips = [ArrangementClip(startBar: 0, bars: 2, pattern: 0)]
        e._installArrangement(a)
        let t = try #require(grouped(um) { e.addLinearMIDITrackUndoable(actionName: "x") })
        #expect(t.output == .midi)
        let tpp = MIDITime.ticksPerPulse
        let region = MIDIRegion(name: "R", start: 0, length: a.pulse(ofBar: 2)! * tpp,
                                notes: [MIDINote(start: 0, length: 12 * tpp, pitch: 50, velocity: 90),
                                        MIDINote(start: 96 * tpp, length: 12 * tpp, pitch: 51, velocity: 90)])
        ModelWriter().apply(.setRegions(trackID: t.id, old: t.lane.regions, new: [region], actionName: "x"), to: t,
                            undoManager: nil)

        for song in [true, false] {
            e.replaceSong(Song(enabled: song))
            if song { e._installArrangement(a) }
            let log = Log()
            e.midi._testSendObserver = { b0, b1, b2, _, _ in if b0 & 0xF0 == 0x90, b2 > 0 { log.add(b1) } }
            e.setClockMode(.external)
            e.play()
            let gap: UInt64 = 20_000_000
            let t0 = mach_absolute_time() + 5_000_000_000
            for p in 0..<240 { e._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
            e.stop()
            e.midi._testSendObserver = nil
            if song {
                #expect(log.all.sorted() == [50, 51], "Arrangement spielt die lineare Spur")
            } else {
                #expect(log.all.isEmpty, "leeres Pattern schweigt")
            }
        }
    }

    /// Lineare MIDI-Spuren haben eine wählbare Farbe (Undo, gespeichert); neue Spuren starten in Indigo.
    @Test func linearMIDITrackColor() throws {
        let e = SequencerEngine()
        let um = e.documentUndo; um.groupsByEvent = false
        e.undoManager = um
        let t = try #require(grouped(um) { e.addLinearMIDITrackUndoable(actionName: "x") })
        #expect(t.colorIndex == LinearMIDIState.defaultColorIndex)
        um.beginUndoGrouping()
        ModelWriter().apply(.setTrackColor(trackID: t.id, oldIndex: t.colorIndex, oldCustom: nil, newIndex: 3, newCustom: nil),
                            to: t, undoManager: um)
        um.endUndoGrouping()
        #expect(t.colorIndex == 3)
        let f = SequencerEngine()
        #expect(f.loadData(try #require(e.saveData())))
        #expect(f.linearMIDI.tracks.first?.colorIndex == 3)
        um.undo()
        #expect(t.colorIndex == LinearMIDIState.defaultColorIndex)
    }

    /// „Ende Spur 1“ mit leerem Pattern (Codex 156/157): der Wechsel greift genau am nächsten Taktstrich (Puls 96), mit
    /// neuer Taktart, genau einer neuen Aktivierung und genau einem Anschlag des Ziels auf diesem Puls; auch wenn die
    /// letzte Zeile während der Vormerkung verschwindet.
    @Test func manualSwitchFromEmptyPatternTakesTheNextBarLine() async throws {
        final class Sent: @unchecked Sendable {
            private let lock = NSLock(); private var v: [(note: UInt8, ts: UInt64)] = []
            func add(_ n: UInt8, _ ts: UInt64) { lock.lock(); v.append((n, ts)); lock.unlock() }
            var all: [(note: UInt8, ts: UInt64)] { lock.lock(); defer { lock.unlock() }; return v }
        }
        for removeDuringCue in [false, true] {
            let e = SequencerEngine()
            e.replaceSwitchOnBar(false)
            e.switchPattern(1)
            e.setTimeSignatureUndoable(TimeSignature(numerator: 3, denominator: 4), actionName: "T")
            e.switchPattern(0)
            if !removeDuringCue {
                let b = e.patterns[1].tracks[0]
                b.humanize = Humanize()
                b.lane.stepCount = 16
                for k in b.lane.steps.indices { b.lane.steps[k].nudge = 0 }
                b.lane.steps[0].isActive = true; b.lane.steps[0].notes = [60]; b.lane.steps[0].probability = 1
                e.patterns[0].tracks.removeAll()
            }
            let sent = Sent()
            e.midi._testSendObserver = { b0, b1, b2, _, ts in if b0 & 0xF0 == 0x90, b2 > 0 { sent.add(b1, ts) } }
            e.setClockMode(.external)
            e.play()
            let sync = e.rack.hostSync
            let gap: UInt64 = 20_000_000
            let t0 = mach_absolute_time() + 5_000_000_000
            var st: [Int: HostSync.State] = [:]
            for p in 0...100 {
                if p == 10 { e.switchPattern(1) }
                if p == 20, removeDuringCue {
                    for _ in 0..<32 where !e.patterns[0].tracks.isEmpty { e.removeTrack(at: 0) }
                    #expect(e.patterns[0].tracks.isEmpty)
                }
                e._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap)
                if [11, 95, 96, 100].contains(p) { st[p] = sync.state(at: t0 + UInt64(p) * gap) }
            }
            // Regulärer Abgleich auf Main vor dem Stopp (Stop holte ihn sonst selbst nach).
            try await waitUntil(5) { e.currentPatternIndex == 1 && e.queuedPatternIndex == nil }
            #expect(e.currentPatternIndex == 1 && e.queuedPatternIndex == nil, "Main zieht den Wechsel nach")
            e.stop()
            e.midi._testSendObserver = nil
            let tag = "Löschen in der Vormerkung: \(removeDuringCue)"
            #expect(st[11]?.pattern == 0 && st[11]?.nextPattern == 1, "\(tag)")
            #expect(st[95]?.pattern == 0 && st[95]?.nextPattern == 1 && st[95]?.numerator == 4 && st[95]?.denominator == 4,
                    "\(tag)")
            #expect(st[96]?.pattern == 1 && st[96]?.nextPattern == -1, "\(tag)")
            #expect(st[96]?.numerator == 3 && st[96]?.denominator == 4, "\(tag)")
            #expect(st[96].map { $0.activation } == st[95].map { $0.activation + 1 }, "\(tag): genau eine Aktivierung")
            #expect(st[100]?.activation == st[96]?.activation && st[100]?.pattern == 1, "\(tag)")
            if removeDuringCue {
                #expect(sent.all.isEmpty, "\(tag): beide Patterns leer")
            } else {
                // Zielzeit genau Puls 96 (vorbereitete Note ohne Versatz).
                #expect(sent.all.count == 1 && sent.all.first?.note == 60 && sent.all.first?.ts == t0 + 96 * gap,
                        "erste Note von B genau einmal auf Puls 96: \(sent.all.map { (Int64($0.ts) - Int64(t0)) / Int64(gap) })")
            }
        }
    }

    /// Farbfelder und Farbrad offen, Spur gelöscht, dann Farbe gewählt (Codex 156/157): nichts wird geschrieben, kein
    /// Undo-Schritt entsteht; genau ein Undo bringt dieselbe Spur mit ihrer ursprünglichen Farbe zurück.
    @Test func colorPickOnDeletedLinearMIDITrackWritesNothing() throws {
        let e = SequencerEngine()
        let um = e.documentUndo; um.groupsByEvent = false
        e.undoManager = um
        let t = try #require(grouped(um) { e.addLinearMIDITrackUndoable(actionName: "x") })
        TrackColorPanel.shared._quiet = true
        defer { TrackColorPanel.shared._quiet = false; TrackColorPalette.shared.close() }
        // Palette und Farbrad öffnen, solange die Spur lebt.
        LinearMIDILanes.pickColor(t, engine: e, s: Str("en"))
        let pick = try #require(TrackColorPalette.shared._pick)
        LinearMIDILanes.pickColor(t, engine: e, s: Str("en"))
        let wheel = try #require(TrackColorPalette.shared._wheel)
        wheel()
        grouped(um) { e.removeLinearMIDITrackUndoable(t.id, actionName: "rm") }
        #expect(e.linearMIDI.tracks.isEmpty)
        // Ohne künstliche Gruppe: eine Registrierung öffnete hier eine Ereignisgruppe (groupingLevel 1).
        um.groupsByEvent = true
        pick(3)
        TrackColorPanel.shared._choose(.systemRed)
        #expect(um.groupingLevel == 0, "kein unsichtbarer Undo-Schritt")
        um.groupsByEvent = false
        #expect(t.colorIndex == LinearMIDIState.defaultColorIndex && t.customColor == nil)
        #expect(um.undoActionName == "rm")
        um.undo()
        #expect(e.linearMIDI.tracks.first === t && t.colorIndex == LinearMIDIState.defaultColorIndex && t.customColor == nil)

        // Lebende Spur: Palette und Farbrad wirken und haben Undo.
        LinearMIDILanes.pickColor(t, engine: e, s: Str("en"))
        let pick2 = try #require(TrackColorPalette.shared._pick)
        grouped(um) { pick2(3) }
        #expect(t.colorIndex == 3)
        LinearMIDILanes.pickColor(t, engine: e, s: Str("en"))
        let wheel2 = try #require(TrackColorPalette.shared._wheel)
        wheel2()
        grouped(um) { TrackColorPanel.shared._choose(.systemRed) }
        #expect(t.customColor != nil)
        um.undo()
        #expect(t.customColor == nil && t.colorIndex == 3)
        um.undo()
        #expect(t.colorIndex == LinearMIDIState.defaultColorIndex)
    }
}
