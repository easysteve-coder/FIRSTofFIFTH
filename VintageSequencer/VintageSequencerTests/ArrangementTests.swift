import Testing
import Foundation
import SwiftUI
@testable import VintageSequencer

// v1.20.163 — Arrangement, Etappe 1: Zeitstrahl aus der Song-Spur, Ansicht als Presetschlüssel `view`.

@MainActor @Suite(.serialized) struct ArrangementTests {

    private func song(_ scenes: [(Int, Int)], enabled: Bool = true) -> Song {
        Song(scenes: scenes.map { SongScene(pattern: $0.0, bars: $0.1) }, enabled: enabled, loops: true)
    }

    /// Abschnitte zählen in der Taktart ihres Patterns; Takte und Pulse laufen durch.
    @Test func sectionsFollowPatternMeters() {
        let patterns = Pattern.defaultSlots()
        patterns[1].timeSignature = TimeSignature(numerator: 7, denominator: 8)
        let l = ArrangementLayout.build(song: song([(0, 2), (1, 3), (0, 1)]), patterns: patterns, fallbackPattern: 0)
        #expect(l.sections.map(\.startPulse) == [0, 192, 192 + 3 * 84])
        #expect(l.sections.map(\.startBar) == [0, 2, 5])
        #expect(l.totalPulses == 192 + 252 + 96)
        #expect(l.totalBars == 6)
    }

    /// Gleiche Patterns hintereinander: ein Clip je Spur über beide Abschnitte (der Zyklus läuft
    /// durch, wie im Song-Lauf). Jede Spur des Patterns ist ein Clip in ihrer Zeile.
    @Test func consecutiveScenesOfOnePatternFormOneClip() {
        let patterns = Pattern.defaultSlots()
        let l = ArrangementLayout.build(song: song([(0, 2), (0, 2), (3, 1)]), patterns: patterns, fallbackPattern: 0)
        let rowA = patterns[0].tracks[0].row
        let clips = l.clips.filter { $0.row == rowA }
        #expect(clips.map(\.startPulse) == [0, 384])
        #expect(clips.map(\.pulses) == [384, 96])
        #expect(clips.map(\.pattern) == [0, 3])
        #expect(l.clips.count == 2 * patterns[0].tracks.count)
        #expect(clips[0].cyclePulses == 96)          // 16 Sechzehntel
    }

    /// Zeilen: Reihenfolge des ersten Auftretens; leerer Song zeigt die Zeilen des Rückfall-Patterns.
    @Test func rowsInOrderOfFirstAppearance() {
        let patterns = Pattern.defaultSlots()
        let extra = TrackData(name: "Solo", stepCount: 5)
        patterns[2].tracks.append(extra)
        let l = ArrangementLayout.build(song: song([(2, 1), (0, 1)]), patterns: patterns, fallbackPattern: 0)
        #expect(l.rows.map(\.id) == patterns[2].tracks.map(\.row))
        let solo = l.clips.first { $0.row == extra.row }
        #expect(solo?.cyclePulses == 30)
        let empty = ArrangementLayout.build(song: Song(), patterns: patterns, fallbackPattern: 2)
        #expect(empty.rows.count == patterns[2].tracks.count)
        #expect(empty.clips.isEmpty && empty.sections.isEmpty)
    }

    /// Abspielpunkt: Abschnittsbeginn des Laufs plus Fortschritt, über das Ende hinaus von vorn.
    @Test func songPositionFromRunAnchor() {
        let patterns = Pattern.defaultSlots()
        let l = ArrangementLayout.build(song: song([(0, 1), (1, 2)]), patterns: patterns, fallbackPattern: 0)
        #expect(l.songPosition(runScene: 1, runStartPulse: 1000, pulse: 1010) == 106)
        #expect(l.songPosition(runScene: 1, runStartPulse: 1000, pulse: 999) == nil)     // Einstieg noch nicht erreicht
        #expect(l.songPosition(runScene: 1, runStartPulse: 1000, pulse: 1000 + 192 + 5) == 5)
        #expect(l.songPosition(runScene: 7, runStartPulse: 0, pulse: 1) == nil)
        #expect(l.section(at: 100) == 1)
        #expect(l.section(at: 95.5) == 0)
    }

    /// Neues Projekt startet im Arrangement; der Schlüssel `view` hält die Ansicht; Dateien ohne
    /// Schlüssel öffnen in der Pattern-Ansicht.
    @Test func viewKeyRoundTrip() throws {
        let engine = SequencerEngine()
        #expect(engine.resetToNewProject())
        #expect(engine.workspaceState.showsArrangement)
        let saved = try #require(engine.saveData())
        let json = try JSONSerialization.jsonObject(with: saved) as! [String: Any]
        #expect(json["view"] as? String == "arrangement")

        engine.workspaceState.showsArrangement = false
        engine.workspaceState.focus(.editor)          // wie die Taste: Fokus folgt (Plan A3)
        let asPattern = try #require(engine.saveData())
        let other = SequencerEngine()
        #expect(other.loadData(saved))
        #expect(other.workspaceState.showsArrangement)
        #expect(other.loadData(asPattern))
        #expect(!other.workspaceState.showsArrangement)

        var old = json
        old["view"] = nil
        old["layout"] = nil       // Dateien vor v1.20.163: keiner der beiden Schlüssel
        #expect(other.loadData(try JSONSerialization.data(withJSONObject: old)))
        // Ohne Schlüssel: Pattern-Ansicht; der gespeicherte Song-Modus (an) holt das Arrangement dazu (Plan A3).
        #expect(other.workspaceState.layout == .split && other.workspaceState.focus == .arrangement)
    }

    /// Plan A2 (v1.20.366): neues Projekt geteilt; `layout` hält die Aufteilung, alte Dateien mit `view: arrangement`
    /// öffnen geteilt; `view` wird für ältere Versionen weiter geschrieben.
    @Test func layoutKeyRoundTrip() throws {
        let engine = SequencerEngine()
        #expect(engine.resetToNewProject())
        #expect(engine.workspaceState.layout == .split)
        for l in [WorkspaceState.Layout.arrangement, .split, .pattern] {
            // Wie die Aufteilungstasten: Fokus folgt (Plan A3), der gespeicherte Modus passt zur Aufteilung.
            engine.workspaceState.layout = l
            engine.workspaceState.focus(l == .pattern ? .editor : .arrangement)
            let data = try #require(engine.saveData())
            let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            #expect(json["layout"] as? String == l.rawValue)
            #expect(json["view"] as? String == (l == .pattern ? "pattern" : "arrangement"))
            let other = SequencerEngine()
            #expect(other.loadData(data))
            #expect(other.workspaceState.layout == l)
            var old = json
            old["layout"] = nil
            #expect(other.loadData(try JSONSerialization.data(withJSONObject: old)))
            #expect(other.workspaceState.layout == (l == .pattern ? .pattern : .split))
        }
    }

    /// Plan A2: Klick- und Scroll-Zuordnung über die gemeldeten Flächen; Step-Befehle nur mit Editorfokus.
    @Test func workspaceAreasAndFocus() {
        let w = WorkspaceState()
        w.layout = .split
        w.arrangementFrame = CGRect(x: 0, y: 0, width: 800, height: 300)
        w.editorFrame = CGRect(x: 0, y: 307, width: 800, height: 300)
        #expect(w.area(at: CGPoint(x: 10, y: 10)) == .arrangement)
        #expect(w.area(at: CGPoint(x: 10, y: 400)) == .editor)
        #expect(w.area(at: CGPoint(x: 10, y: 303)) == nil, "Trenner")
        #expect(!w.editorActive)
        w.focus(.editor)
        #expect(w.editorActive)
        // Codex 101: Tastaturfokus auf dem Trenner sperrt Step-Befehle, der Bereich bleibt; ein Klick gibt sie zurück.
        w.dividerHasKeys = true
        #expect(!w.editorActive && w.focus == .editor)
        w.focus(.editor)
        #expect(w.editorActive && !w.dividerHasKeys)
        w.layout = .arrangement
        #expect(!w.editorActive && w.area(at: CGPoint(x: 10, y: 400)) == nil)
        w.layout = .pattern
        w.focus(.arrangement)
        #expect(w.editorActive, "nur Pattern: Editor immer aktiv")
    }

    @Test func splitHeightsStayUsable() {
        typealias S = WorkspaceSwitch<EmptyView, EmptyView>
        let e = S.editorMin
        #expect(S.editorHeight(total: 707, fraction: 0.5, editorMin: e) == 350)
        #expect(S.editorHeight(total: 707, fraction: 0.01, editorMin: e) == e)
        #expect(S.editorHeight(total: 707, fraction: 0.99, editorMin: e) == 700 - S.arrangementMin)
        // Zu wenig Höhe (angedockter Mixer): kein Split, nur der Bereich mit Fokus (Codex 97-2).
        #expect(S.editorHeight(total: 300, fraction: 0.5, editorMin: e) == nil)
        #expect(S.editorHeight(total: S.arrangementMin + e + S.handle, fraction: 0.5, editorMin: e) == e)
    }

    /// Pfeiltaste/VoiceOver am Trenner (Codex 97-8): ein Schritt geht vom wirksamen Anteil aus und wirkt auch, wenn
    /// der gespeicherte Wert unter der Mindesthöhe liegt.
    @Test func dividerStepStartsFromEffectiveHeight() {
        typealias S = WorkspaceSwitch<EmptyView, EmptyView>
        let e = S.editorMin
        let before = S.editorHeight(total: 500, fraction: 0.1, editorMin: e)!
        let up = SplitGrip.adjusted(before, by: 493 * 0.05, limits: Double(e)...(493 - Double(S.arrangementMin)))
        #expect(up > Double(before))
        let limits = Double(e)...(700 - Double(S.arrangementMin))
        #expect(SplitGrip.adjusted(350, by: -35, limits: limits) == 315)
        #expect(SplitGrip.adjusted(630, by: 35, limits: limits) == 540.0)
        #expect(SplitGrip.adjusted(630, by: -35, limits: limits) == 505.0)
    }
}

extension ArrangementTests {
    @Test func areaTogglesRespectFocusAndLastPane() {
        let w = WorkspaceState()
        w.arrangementFrame = CGRect(x: 0, y: 0, width: 900, height: 300)
        w.headerGripFrame = CGRect(x: 224, y: 0, width: 7, height: 300)
        #expect(w.area(at: CGPoint(x: 225, y: 20)) == nil)
        #expect(w.area(at: CGPoint(x: 233, y: 20)) == .arrangement)
        var requests: [WorkspaceState.Area] = []
        w.onFocusChange = { requests.append($0) }
        w.toggle(.arrangement, docked: false)
        #expect(w.editorActive && !w.showsArrangement)
        w.toggle(.editor, docked: false)
        #expect(w.layout == .pattern && requests == [.editor])
        w.toggle(.editor, docked: true)
        #expect(w.layout == .mixer && !w.editorActive && !w.arrangementActive)
        #expect(requests == [.editor])
        w.restoreWorkArea()
        #expect(w.editorActive)
        w.toggle(.arrangement, docked: true)
        #expect(w.layout == .split && w.arrangementActive)
        w.toggle(.editor, docked: true)
        w.toggle(.arrangement, docked: true)
        w.toggle(.editor, docked: true)
        #expect(w.layout == .pattern && w.editorActive)
    }

    @Test func rejectedFocusKeepsPlaybackTargetVisible() {
        let w = WorkspaceState()
        w.onFocusChange = { [weak w] _ in w?.setFocusQuietly(.arrangement) }
        w.toggle(.arrangement, docked: false)
        #expect(w.arrangementActive && w.showsEditor)
        #expect(SplitGrip.clamp(480, 160...210) == 210)
        #expect(SplitGrip.clamp(10, 160...210) == 160)
    }
}

extension ArrangementTests {
    @Test func mixerOnlyRoundTripAndSplitLimits() throws {
        let engine = SequencerEngine()
        #expect(engine.resetToNewProject())
        let w = engine.workspaceState
        w.toggle(.arrangement, docked: true)
        w.toggle(.editor, docked: true)
        let other = SequencerEngine()
        let bytes = try #require(engine.saveData())
        #expect(other.loadData(bytes))
        #expect(other.workspaceState.layout == .mixer)
        #expect(other.workspaceState.focus == .editor)
        typealias Dock = DockLayout<EmptyView>
        #expect(Dock.dockLimit(total: 484, split: true) == 140)
        #expect(Dock.dockLimit(total: 600, split: false) == 423)
    }
}
