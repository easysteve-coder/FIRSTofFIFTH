import Testing
import Foundation
import SwiftUI
import Combine
import AppKit
@testable import VintageSequencer

/// v1.20.443 (Plan „kleine DAW“, Schritt 2): Step-Spuren als Zeilen im Arrangement, Pattern-Clips als Aliase.
@MainActor @Suite(.serialized) struct ArrangementStepRowsTests {

    private func patterns(_ n: Int, tracks: Int) -> [VintageSequencer.Pattern] {
        let p = (0..<n).map { VintageSequencer.Pattern(name: VintageSequencer.Pattern.slotNames[$0], trackCount: tracks) }
        VintageSequencer.Pattern.assignMissingRows(p, all: true)
        return p
    }

    @Test func rowsAreSharedAcrossPatterns() {
        let p = patterns(3, tracks: 2)
        p[2].tracks.removeLast()                         // C hat nur die erste Zeile
        let (rows, content) = StepRowsModel.compute(p)
        #expect(rows.map(\.id) == [p[0].tracks[0].row, p[0].tracks[1].row])
        #expect(rows.map(\.name) == ["Track 1", "Track 2"])
        #expect(Set(content[rows[0].id]?.keys.map { $0 } ?? []) == [0, 1, 2])
        #expect(Set(content[rows[1].id]?.keys.map { $0 } ?? []) == [0, 1])
    }

    @Test func hitsFollowStepLengths() {
        let p = patterns(1, tracks: 2)
        let a = p[0].tracks[0].lane
        a.steps[0].isActive = true; a.steps[4].isActive = true; a.steps[15].isActive = true
        a.steps[20].isActive = true                       // jenseits der Spurlänge: zählt nicht
        let b = p[0].tracks[1].lane
        b.stepCount = 4; b.stepLengthNumerator = 4        // Viertel
        b.steps[1].isActive = true; b.steps[3].isActive = true
        let (rows, content) = StepRowsModel.compute(p)
        let ca = try? #require(content[rows[0].id]?[0])
        let cb = try? #require(content[rows[1].id]?[0])
        #expect(ca?.loop == 96 && ca?.hits == [0, 24, 90])
        #expect(cb?.loop == 96 && cb?.hits == [24, 72])
    }

    @Test func groupedStepsUseThePatternMeter() {
        let p = patterns(1, tracks: 1)
        p[0].timeSignature = TimeSignature(numerator: 7, denominator: 8, grouping: [3, 4])
        let l = p[0].tracks[0].lane
        l.stepCount = 3; l.stepGroup = true
        for k in 0..<3 { l.steps[k].isActive = true }
        let (rows, content) = StepRowsModel.compute(p)
        // 3/8 + 4/8 + 3/8 in Pulsen (12 je Achtel).
        #expect(content[rows[0].id]?[0]?.hits == [0, 36, 84])
        #expect(content[rows[0].id]?[0]?.loop == 120)
    }

    /// Codex 159-1: gebrochene Steplängen (4/5 Sechzehntel) summieren sich über die Umläufe nicht auf.
    @Test func fractionalStepLengthsDoNotDrift() throws {
        let p = patterns(1, tracks: 1)
        let l = p[0].tracks[0].lane
        l.stepCount = 4; l.stepLengthNumerator = 4; l.stepLengthDenominator = 5
        l.steps[0].isActive = true
        let (rows, content) = StepRowsModel.compute(p)
        let c = try #require(content[rows[0].id]?[0])
        #expect(abs(c.loop - 19.2) < 1e-9)
        let bar = c.marks(from: 0, to: 96, limit: 4096)
        #expect(bar.count == 5, "Puls 96 gehört in den nächsten Takt: \(bar)")
        #expect(abs(bar.last! - 76.8) < 1e-9)
        let ten = c.marks(from: 0, to: 960, limit: 4096)
        #expect(ten.count == 50 && abs(ten.last! - 940.8) < 1e-6)
        // Treffer genau am Ende eines größeren Bereichs zählt zum nächsten.
        #expect(c.marks(from: 0, to: 96.001, limit: 4096).count == 6)
        #expect(c.marks(from: 0, to: 96, limit: 3).count == 3)
    }

    /// Codex 160 zu 159-1: Step 5 von 16 zu 4/5 Sechzehnteln trifft im zweiten Umlauf genau Puls 96 und gehört damit in
    /// den nächsten Takt, auch über Clipdauer aus der Karte bei gebrochenem Zoom ab einem späteren Takt.
    @Test func exactBarEndExcludesTheNextHit() throws {
        let p = patterns(1, tracks: 1)
        let l = p[0].tracks[0].lane
        l.stepCount = 16; l.stepLengthNumerator = 4; l.stepLengthDenominator = 5
        l.steps[4].isActive = true
        let (rows, content) = StepRowsModel.compute(p)
        let c = try #require(content[rows[0].id]?[0])
        #expect(abs(c.loop - 76.8) < 1e-9 && c.hits.count == 1 && abs(c.hits[0] - 19.2) < 1e-9)
        #expect(c.marks(from: 0, to: 96, limit: 4096).count == 1)
        let model = ArrangementModel(clips: [ArrangementClip(startBar: 3, bars: 1, pattern: 0)])
        let span = try #require(StepRowLanes.spans(model.clips, TimelineGeometry(model: model, ppp: 0.37)).first)
        #expect(span.pulses == 96)
        #expect(c.marks(from: 0, to: span.pulses, limit: 4096).count == 1)
    }

    /// Codex 160-1: Klick nur mit gleichem Ziel bei Druck und Loslassen, ohne Auslenkung und Abbruch; Doppelklick nur
    /// mit genau zwei Klicks auf demselben Alias derselben Zeile.
    @Test func clickNeedsTheSameTargetAndNoDrag() {
        let a = UUID(), b = UUID(), row = UUID(), other = UUID()
        typealias L = StepRowLanes
        #expect(L.click(start: a, end: a, maxDev: 0, cancelled: false) == .select(a))
        #expect(L.click(start: a, end: b, maxDev: 2, cancelled: false) == .ignore, "A drücken, B loslassen")
        #expect(L.click(start: nil, end: b, maxDev: 1, cancelled: false) == .ignore, "Lücke, dann B")
        #expect(L.click(start: nil, end: nil, maxDev: 0, cancelled: false) == .select(nil), "Lücke leert die Auswahl")
        #expect(L.click(start: a, end: a, maxDev: 30, cancelled: false) == .ignore, "weggezogen und zurück")
        #expect(L.click(start: a, end: a, maxDev: 0, cancelled: true) == .ignore, "Escape")
        #expect(L.opens(clickCount: 2, previous: (row, a), row: row, clip: a))
        #expect(!L.opens(clickCount: 2, previous: (row, b), row: row, clip: a), "zweiter Klick auf anderem Alias")
        #expect(!L.opens(clickCount: 2, previous: (other, a), row: row, clip: a), "andere Zeile")
        #expect(!L.opens(clickCount: 3, previous: (row, a), row: row, clip: a), "Dreifachklick")
        #expect(!L.opens(clickCount: 2, previous: nil, row: row, clip: a))
    }

    /// Codex 161: ein verworfener Druck beendet die Klickfolge; Loslassen außerhalb der Zeile ist kein Klick.
    @Test func rejectedPressEndsTheClickSequence() {
        let a = UUID(), b = UUID(), row = UUID()
        var seq = StepRowLanes.ClickSequence()
        #expect(seq.release(row: row, start: b, end: b, inRow: true, maxDev: 0, cancelled: false, clickCount: 1) == .select(b))
        // Neue Folge: Druck auf A, Loslassen auf B – verworfen.
        #expect(seq.release(row: row, start: a, end: b, inRow: true, maxDev: 2, cancelled: false, clickCount: 1) == .none)
        // Direkt danach B mit AppKit-Klickzahl 2: nur ein gültiger B-Klick in dieser Folge, kein Öffnen.
        #expect(seq.release(row: row, start: b, end: b, inRow: true, maxDev: 0, cancelled: false, clickCount: 2) == .select(b))
        #expect(seq.release(row: row, start: b, end: b, inRow: true, maxDev: 0, cancelled: false, clickCount: 2) == .open(b))
        // Loslassen in der Nachbarzeile.
        #expect(seq.release(row: row, start: a, end: a, inRow: false, maxDev: 2, cancelled: false, clickCount: 1) == .none)
        #expect(seq.last == nil)
    }

    /// Codex 161: verdeckte Noten verdrängen keine hörbare Note, auch in großer Zahl.
    @Test func hiddenNotesNeverHideAnAudibleOne() throws {
        let p = patterns(1, tracks: 0)
        let m = TrackData(name: "M", lane: LaneData(stepCount: 1, kind: .midi))
        m.lane.stepLengthNumerator = 16
        let hidden = (0..<20_000).map { MIDINote(start: 240 + $0 % 200, length: 10, pitch: 60, velocity: 100) }
        m.lane.regions = (0..<4).map { MIDIRegion(name: "h\($0)", start: $0 * 240, length: 240, notes: hidden) }
            + [MIDIRegion(name: "v", start: 960, length: 240, notes: [MIDINote(start: 0, length: 40, pitch: 60, velocity: 100)])]
        p[0].tracks = [m]
        VintageSequencer.Pattern.assignMissingRows(p, all: true)
        let (rows, content) = StepRowsModel.compute(p)
        #expect(try #require(content[rows[0].id]?[0]).hits == [24])
    }

    /// Codex 159-2: nur klingende MIDI-Noten (Regions- und Schleifengrenzen, stumme Regionen), Feinlage erhalten.
    @Test func midiPreviewFollowsPlaybackVisibility() throws {
        let p = patterns(1, tracks: 0)
        let m = TrackData(name: "M", lane: LaneData(stepCount: 1, kind: .midi))
        m.lane.stepLengthNumerator = 16                                   // Schleife 3840 Ticks = 96 Pulse
        func note(_ start: Int) -> MIDINote { MIDINote(start: start, length: 10, pitch: 60, velocity: 100) }
        m.lane.regions = [
            MIDIRegion(name: "a", start: 240, length: 480, notes: [note(479), note(480), note(481), note(39)]),
            MIDIRegion(name: "b", start: 1000, length: 400, notes: [note(0)], isMuted: true),
            MIDIRegion(name: "c", start: 3800, length: 400, notes: [note(20), note(40), note(60)]),   // 3820 sichtbar, 3860 hinter dem Schleifenende
        ]
        p[0].tracks = [m]
        VintageSequencer.Pattern.assignMissingRows(p, all: true)
        var (rows, content) = StepRowsModel.compute(p)
        var c = try #require(content[rows[0].id]?[0])
        #expect(c.loop == 96)
        #expect(c.hits == [Double(279) / 40, Double(719) / 40, Double(3820) / 40])
        m.lane.regions[0].length = 960                                    // wieder verlängert: 480 und 481 klingen
        (rows, content) = StepRowsModel.compute(p)
        c = try #require(content[rows[0].id]?[0])
        #expect(c.hits == [279, 719, 720, 721, 3820].map { Double($0) / 40 })
    }

    /// Codex 159-3: geänderte Gruppierung über den echten Schreibweg samt Undo/Redo, ohne eigenes Signal.
    @Test func groupingChangeReachesThePreview() async throws {
        let e = SequencerEngine()
        let um = e.documentUndo; um.groupsByEvent = false
        e.undoManager = um
        let pat = e.patterns[0]
        pat.timeSignature = TimeSignature(numerator: 8, denominator: 8, grouping: [3, 2, 3])
        let t = pat.tracks[0], own = pat.tracks[1]
        t.lane.stepCount = 3; t.lane.stepGroup = true
        own.lane.stepCount = 2; own.lane.stepGroup = true; own.lane.groups = [4, 4]       // eigene Gruppen: unverändert
        for k in 0..<3 { t.lane.steps[k].isActive = true }
        for k in 0..<2 { own.lane.steps[k].isActive = true }
        // Ersatzlängen schon passend (erste Gruppe 3/8 bzw. 4/8): die Engine passt keine Lane an, nur meterChanged meldet.
        t.lane.stepLengthNumerator = 6; own.lane.stepLengthNumerator = 8
        var laneSignals = 0
        let watch = Publishers.Merge(t.lane.changed, own.lane.changed).sink { laneSignals += 1 }
        defer { watch.cancel() }
        let m = StepRowsModel()
        m.bind(e)
        try await waitUntil(5) { m.content[t.row]?[0]?.hits == [0, 36, 60] }
        #expect(m.content[own.row]?[0]?.hits == [0, 48])
        um.beginUndoGrouping()
        _ = e.setTimeSignatureUndoable(TimeSignature(numerator: 8, denominator: 8, grouping: [3, 3, 2]), actionName: "T")
        um.endUndoGrouping()
        try await waitUntil(5) { m.content[t.row]?[0]?.hits == [0, 36, 72] }
        #expect(m.content[own.row]?[0]?.hits == [0, 48])
        um.undo()
        try await waitUntil(5) { m.content[t.row]?[0]?.hits == [0, 36, 60] }
        um.redo()
        try await waitUntil(5) { m.content[t.row]?[0]?.hits == [0, 36, 72] }
        #expect(laneSignals == 0, "keine Lane-Meldung, die den Test ohne meterChanged bestehen ließe")
        m.unbind()
    }

    /// Treffer eines Klicks: Alias unter x, nur mit Fläche und nur, wo die Zeile im Pattern vorkommt.
    @Test func clickHitsTheAliasUnderTheMouse() {
        let model = ArrangementModel(clips: [ArrangementClip(startBar: 0, bars: 2, pattern: 0),
                                             ArrangementClip(startBar: 2, bars: 1, pattern: 1),
                                             ArrangementClip(startBar: 4, bars: 1, pattern: 0)])
        let geo = TimelineGeometry(model: model, ppp: 0.5)                 // 48 pt je Takt
        let spans = StepRowLanes.spans(model.clips, geo)
        #expect(StepRowLanes.hit(spans, x: 10) { _ in true }?.id == model.clips[0].id)
        #expect(StepRowLanes.hit(spans, x: 96) { _ in true }?.id == model.clips[1].id, "Grenze gehört nach rechts")
        #expect(StepRowLanes.hit(spans, x: 100) { $0 == 0 } == nil, "Zeile fehlt in Pattern B")
        #expect(StepRowLanes.hit(spans, x: 150) { _ in true } == nil, "Lücke")
        let tiny = TimelineGeometry(model: model, ppp: 0.005)              // 0,48 pt je Takt
        #expect(StepRowLanes.hit(StepRowLanes.spans(model.clips, tiny), x: 0.2) { _ in true } == nil, "unter 1 pt kein Treffer")
    }

    @Test func renamedAndEditedTracksReachTheModel() async throws {
        let e = SequencerEngine()
        let m = StepRowsModel()
        m.bind(e)
        try await waitUntil(5) { !m.rows.isEmpty }
        let t = try #require(e.patterns[0].tracks.first)
        t.lane.steps[2].isActive = true
        t.lane.changed.send()
        try await waitUntil(5) { m.content[t.row]?[0]?.hits.contains(12.0) == true }
        t.name = "Kick"
        t.changed.send()
        try await waitUntil(5) { m.rows.first { $0.id == t.row }?.name == "Kick" }
        m.unbind()
    }

    @Test func headersAndLanesKeepTheSameHeight() throws {
        let e = SequencerEngine()
        let m = StepRowsModel()
        m.bind(e)
        m.refresh()
        #expect(!m.rows.isEmpty)
        let model = ArrangementModel(clips: [ArrangementClip(startBar: 0, bars: 2, pattern: 0)])
        let geo = TimelineGeometry(model: model, ppp: 0.5)
        func height<V: View>(_ v: V, _ scale: CGFloat) -> CGFloat {
            let host = NSHostingView(rootView: v.frame(width: 400).environment(\.arrangementTrackScale, scale)
                .environmentObject(e))
            host.layoutSubtreeIfNeeded()
            return host.fittingSize.height
        }
        let r = ArrangementView.trackScaleRange
        for scale in [CGFloat(r.lowerBound), 1, 1.7, CGFloat(r.upperBound)] {
            let head = height(StepRowHeaders(model: m, s: Str("de")), scale)
            let lane = height(StepRowLanes(model: m, geo: geo, clips: model.clips, selection: .constant(nil),
                                           s: Str("de"), tip: { $0 }, onOpen: { _ in }), scale)
            #expect(head == lane, "bei \(scale): \(head) / \(lane)")
            #expect(lane == CGFloat(m.rows.count) * ArrangementTimelineView.stepRowHeight(scale))
        }
        m.unbind()
    }
}
