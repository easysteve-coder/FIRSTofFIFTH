import Testing
import Combine
import Foundation
import AppKit
import SwiftUI
@testable import VintageSequencer

// v1.12.20 — Beobachtungshygiene: hochfrequente Zustände (Playhead, Scroll, Drag-Session,
// gespielte Noten) dürfen den Lane-Body nicht neu laufen lassen. Gemessen an der echten
// MainView, offscreen, über die kumulierten body-Zähler (BodyRunCounter.total).
// Die Suite läuft seriell auf Main; die Zähler sind prozessweit, deshalb wird nur mit
// Differenzen innerhalb eines Tests gearbeitet und andere Render-Tests können mitzählen —
// die Erwartung „0" gilt für Views DIESER Szene nur, weil parallel keine weitere MainView
// Playhead-/Scroll-Updates bekommt (andere Render-Tests rendern statisch).
@MainActor
@Suite(.serialized) struct ObservationHygieneTests {

    private func host(_ engine: SequencerEngine) -> NSWindow {
        engine.workspaceState.showsArrangement = false   // Pattern-Ansicht: ein neues Projekt startet seit v1.20.163 im Arrangement.
        let view = MainView()
            .environmentObject(NotesStore())
            .environmentObject(engine)
            .environmentObject(engine.transportState)
            .environmentObject(engine.presetEditorState)
            .environmentObject(engine.midiLearnState).environmentObject(engine.stepSelection)
            .environmentObject(engine.playbackDisplay)
            .environmentObject(engine.scrollState)
            .environmentObject(engine.stepWidthState)
            .environmentObject(engine.viewportController)
            .environmentObject(engine.interactionController)
            .environmentObject(engine.clockDiagnostics)
            .environmentObject(engine.midi)
        let size = CGSize(width: 1200, height: 700)
        let hostView = NSHostingView(rootView: view)
        let win = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                           styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = hostView
        hostView.frame = NSRect(origin: .zero, size: size)
        hostView.layoutSubtreeIfNeeded()
        spin(0.5)
        return win
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func delta(_ names: [String], during body: () -> Void) -> [String: Int] {
        let before = Dictionary(uniqueKeysWithValues: names.map { ($0, BodyRunCounter.shared.total($0)) })
        body()
        return Dictionary(uniqueKeysWithValues: names.map { ($0, BodyRunCounter.shared.total($0) - before[$0]!) })
    }

    @Test func zoomPreviewKeepsPlayheadIndependentWithinStepWindow() {
        let engine = SequencerEngine()
        let win = host(engine)
        defer { win.contentView = nil }
        let preview = engine.stepWidthState.preview
        let id = UUID()
        preview.begin(id)
        let first = engine.currentPattern.tracks[0]
        let before = engine.stepWidthState.size
        let d = delta(["StepGrid", "StepRow", "StepPlayhead"]) {
            for i in 0..<8 {
                let w = before + Double(i)
                let pad = VintageTheme.stepSpacing
                preview.update(id, value: w, factor: (w + pad) / (before + pad))
                engine.playbackDisplay.set(first.id, step: i)
                spin(0.03)
            }
        }
        #expect(d["StepGrid"] == 0)
        #expect(d["StepRow"] == 0)
        #expect(d["StepPlayhead"]! > 0)
        #expect(engine.stepWidthState.size == before)
        #expect(preview.end(id) == before + 7)
    }

    @Test func playheadUpdatesDoNotRerunLaneBodies() {
        let engine = SequencerEngine()
        let win = host(engine)
        defer { win.contentView = nil }
        let tracks = engine.currentPattern.tracks.count
        let updates = 24
        let d = delta(["StepGrid", "TrackRow", "StepPlayhead", "StepRow"]) {
            for i in 0..<updates {
                for t in engine.currentPattern.tracks { engine.playbackDisplay.set(t.id, step: i % 16) }
                spin(0.02)
            }
        }
        #expect(d["StepGrid"] == 0, "Lane-Body lief \(d["StepGrid"]!)× bei \(updates) Playhead-Updates")
        #expect(d["TrackRow"] == 0)
        #expect(d["StepRow"] == 0, "Tastenreihe darf dem Playhead nicht folgen (v1.20.14)")
        // Je Update und Spur höchstens zwei Zellen (alte aus, neue an).
        #expect(d["StepPlayhead"]! <= updates * tracks * 2, "Playhead-LED-Bodies: \(d["StepPlayhead"]!)")
        #expect(d["StepPlayhead"]! > 0, "Playhead muss die betroffenen Zellen erreichen")
    }

    /// v1.20.7 (Codex GUI-P02): Schaltet nur eine Spur weiter, laufen nur deren Zellen.
    @Test func onePlayheadUpdateWakesOnlyItsOwnTrack() {
        let engine = SequencerEngine()
        let win = host(engine)
        defer { win.contentView = nil }
        let tracks = engine.currentPattern.tracks
        #expect(tracks.count > 1)
        for t in tracks { engine.playbackDisplay.set(t.id, step: 0) }
        spin(0.05)
        let updates = 24
        let d = delta(["StepGrid", "StepPlayhead"]) {
            for i in 1...updates {
                engine.playbackDisplay.set(tracks[0].id, step: i % 16)
                spin(0.02)
            }
        }
        #expect(d["StepGrid"] == 0)
        #expect(d["StepPlayhead"]! <= updates * 2, "nur alte und neue Zelle der einen Spur: \(d["StepPlayhead"]!)")
        #expect(d["StepPlayhead"]! > 0)
    }

    /// v1.20.8: Einfügen einer Spur lässt nur deren Tasten laufen. Vorher setzte jede
    /// Strukturänderung das (ohnehin leere) Learn-Ziel neu; das @Published weckte alle Tasten.
    @Test func insertingATrackRunsOnlyTheNewTracksButtons() {
        let engine = SequencerEngine()
        let win = host(engine)
        defer { win.contentView = nil }
        let d = delta(["StepPlayhead"]) {
            _ = engine.addTrack(kind: .step)
            spin(0.1)
        }
        let newSteps = engine.currentPattern.tracks.last!.lane.stepCount
        #expect(d["StepPlayhead"]! <= newSteps, "Playhead-LED-Bodies: \(d["StepPlayhead"]!) bei \(newSteps) neuen Steps")
        // Ein gleichbleibendes Learn-Ziel veröffentlicht nichts.
        var fired = 0
        let sub = engine.midiLearnState.objectWillChange.sink { fired += 1 }
        engine.learnTarget = nil
        #expect(fired == 0)
        _ = sub
        // Die Vergleichsgrenze der Zeilen darf eine Taktartänderung nicht schlucken.
        let m = delta(["StepGrid"]) {
            engine.setTimeSignatureUndoable(TimeSignature(numerator: 7, denominator: 8), actionName: "t")
            spin(0.1)
        }
        // Die Spurliste ist faul (v1.20.10): nur sichtbare Raster existieren und laufen neu.
        #expect(m["StepGrid"]! >= 1, "StepGrid nach Taktart: \(m["StepGrid"]!)")
    }

    @Test func scrollUpdatesDoNotRerunLaneBodies() {
        let engine = SequencerEngine()
        for t in engine.currentPattern.tracks { t.lane.stepCount = 64 }   // scrollbarer Inhalt
        // Feste Breite: 20 × 12 pt bleiben so in einem Ausschnitt (Achtergruppen, `StepWindow.chunk`);
        // ein Gruppenwechsel baut bewusst neu auf. Seit v1.20.150 startet die Breite bei 68.
        engine.stepWidthState.size = 75
        let win = host(engine)
        defer { win.contentView = nil }
        let d = delta(["StepGrid", "TrackRow", "StepPlayhead"]) {
            for i in 1...20 {
                engine.scrollState.hScrollOffset = CGFloat(i * 12)
                spin(0.02)
            }
        }
        #expect(d["StepGrid"] == 0, "Lane-Body lief \(d["StepGrid"]!)× bei 20 Scroll-Updates")
        #expect(d["TrackRow"] == 0)
        #expect(d["StepPlayhead"] == 0)
    }

    @Test func firedNotesDoNotInvalidateTrackRows() {
        let engine = SequencerEngine()
        let win = host(engine)
        defer { win.contentView = nil }
        let vm = engine.viewModel(for: engine.currentPattern.tracks[0])
        let d = delta(["StepGrid", "TrackRow", "StepPlayhead"]) {
            for i in 0..<20 {
                vm.lastFiredNotes = [60 + i]
                spin(0.01)
                vm.lastFiredNotes = []
                spin(0.01)
            }
        }
        #expect(d["StepGrid"] == 0 && d["TrackRow"] == 0 && d["StepPlayhead"] == 0)
    }

    @Test func sessionCanBeAbortedWhenItsTrackDisappears() {
        let engine = SequencerEngine()
        let ic = engine.interactionController
        let td = engine.currentPattern.tracks[3]
        ic.beginPitchDrag(track: td, stepIndex: 0)
        #expect(ic.activeSession != nil)
        engine.removeTrack(at: 3)                    // die View der Session verschwindet
        #expect(ic.activeSession == nil, "Session darf nach Strukturänderung nicht hängen bleiben")
        ic.beginPitchDrag(track: engine.currentPattern.tracks[0], stepIndex: 0)
        #expect(ic.activeSession != nil, "neue Sessions müssen wieder möglich sein")
        engine.cancelInteractionSession()
    }

    @Test func stepWidthIsClampedToProductRange() {
        let state = StepWidthState()
        let saved = state.size
        defer { state.size = saved }
        state.size = 170
        #expect(state.size == 120)
        state.size = 5
        #expect(state.size == 16)          // v1.20.150: untere Grenze 16
    }

    /// v1.16.2: Jeder Start beginnt in der Mitte des Schiebers; ein alter gespeicherter Wert
    /// wird ignoriert, Verstellen wird nicht mehr gespeichert.
    @Test func stepWidthStartsAtMidpointAndIsNotPersisted() {
        let key = "stepWidthSize"
        let before = UserDefaults.standard.object(forKey: key)
        defer {
            if let before { UserDefaults.standard.set(before, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        UserDefaults.standard.set(120.0, forKey: key)
        let state = StepWidthState()
        #expect(state.size == 68)          // Mitte von 16…120 (v1.20.150)
        #expect(MaterialFaderMath.fraction(state.size, range: StepWidthState.range) == 0.5)
        state.size = 100
        #expect(UserDefaults.standard.double(forKey: key) == 120, "Verstellen schreibt nichts mehr")
    }
}
