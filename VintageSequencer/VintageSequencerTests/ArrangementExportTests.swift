import Testing
import Foundation
@testable import VintageSequencer

/// Z2a-4 (Codex 118 §.403): ein endlicher Export eines Arrangements für Logic (SMF) und DAWproject (XML).
@MainActor @Suite(.serialized) struct ArrangementExportTests {

    private func engine() -> SequencerEngine {
        let e = SequencerEngine()
        for (i, pitch) in [(0, 60), (1, 72)] {
            let t = e.patterns[i].tracks[0]
            t.lane.steps[0].isActive = true; t.lane.steps[0].notes = [pitch]; t.lane.steps[0].probability = 1
        }
        return e
    }

    /// Takt 0 still, A über zwei Takte, Lücke mit Marker, B mit Taktartwechsel ohne Marker, Marker ohne Wechsel, Tempo.
    private func model() -> ArrangementModel {
        var a = ArrangementModel()
        a.clips = [ArrangementClip(startBar: 1, bars: 2, pattern: 0), ArrangementClip(startBar: 4, bars: 2, pattern: 1)]
        a.markers = [ArrangementMarker(bar: 3, name: "Gap"), ArrangementMarker(bar: 1, name: "Verse"),
                     ArrangementMarker(bar: 1, name: "Also")]
        a.meters = [MeterPoint(bar: 0, meter: .common), MeterPoint(bar: 4, meter: TimeSignature(numerator: 3, denominator: 4))]
        a.tempi = [TempoPoint(pulse: 2 * 96, bpm: 90)]
        a.cycle = SongCycle(startBar: 1, endBar: 2, enabled: true)
        a.loopsWholePiece = true
        return a
    }

    @Test func oneFinitePassWithIndependentLists() throws {
        let e = engine()
        e._installArrangement(model())
        let x = e.renderForLogic()
        // 4 Takte 4/4 + 2 Takte 3/4.
        #expect(x.endTick == (4 * 96 + 2 * 72) * MIDITime.ticksPerPulse)
        let tpp = MIDITime.ticksPerPulse
        #expect(x.markers.map(\.name) == ["Verse", "Also", "Gap"])
        #expect(x.markers.map(\.tick) == [96 * tpp, 96 * tpp, 3 * 96 * tpp])
        #expect(x.meterChanges.map(\.tick) == [0, 4 * 96 * tpp])
        #expect(x.tempos.map(\.bpm) == [e.projectBPM, 90] && x.tempos.map(\.tick) == [0, 2 * 96 * tpp])
        // Noten: A ab Takt 1 (zwei Takte), B ab Takt 4; nichts in Takt 0 und in der Lücke.
        let notes = x.lanes.flatMap(\.notes).map { ($0.tick / tpp, $0.pitch) }.sorted { $0.0 < $1.0 }
        #expect(notes.allSatisfy { ($0.0 >= 96 && $0.0 < 3 * 96 && $0.1 == 60) || ($0.0 >= 4 * 96 && $0.1 == 72) })
        #expect(notes.contains { $0.1 == 60 } && notes.contains { $0.1 == 72 })
    }

    /// Fokus, Cycle, Taktgeber ändern das Ergebnis nicht.
    @Test func sameResultUnderEveryMode() throws {
        let e = engine()
        e._installArrangement(model())
        let a = e.renderForLogic().midiFile()
        e.replaceSong(Song(enabled: false))
        let b = e.renderForLogic().midiFile()
        var m = model(); m.cycle?.enabled = false; m.loopsWholePiece = false
        e._installArrangement(m)
        let c = e.renderForLogic().midiFile()
        e.setClockMode(.external)
        let d = e.renderForLogic().midiFile()
        #expect(a == b && b == c && c == d)
        // DAWproject: Marker, Taktartautomation und Tempo aus ihren Listen.
        let xml = e.dawProject(title: "T").build().project
        #expect(xml.contains("name=\"Gap\"") && xml.contains("TimeSignatureAutomation") && xml.contains("TempoAutomation"))
    }

    /// Ohne Clips, aber mit linearem MIDI: der Arrangementweg; ohne beides der freie Pattern-Export.
    @Test func linearOnlyAndFreeFallback() throws {
        let e = engine()
        e._installArrangement(ArrangementModel())
        #expect(e.arrangementRenderJob(ArrangementModel()) == nil)
        let t = LinearMIDIState.makeTrack(name: "Lin")
        t.lane.regions = [MIDIRegion(name: "R", start: 0, length: 4 * MIDITime.ticksPerQuarter,
                                     notes: [MIDINote(start: 0, length: 100, pitch: 64, velocity: 100)])]
        e.replaceLinearMIDI([t])
        #expect(e.arrangementRenderJob(ArrangementModel()) != nil)
        let x = e.renderForLogic()
        #expect(x.lanes.flatMap(\.notes).map(\.pitch) == [64])
        #expect(x.markers.isEmpty)
    }

    // MARK: Codex 131

    /// EXT ändert das Exportende nicht: Audio im geschriebenen Tempo des Arrangements.
    @Test func exportEndIgnoresTheClockSource() {
        let e = engine()
        var a = ArrangementModel()
        a.clips = [ArrangementClip(startBar: 0, bars: 1, pattern: 0)]
        a.tempi = [TempoPoint(pulse: 0, bpm: 240)]
        e._installArrangement(a)
        var t = SequencerEngine.TimelineInputs()
        t.audio = [.init(start: 0, seconds: 1.5)]
        let int = e.contentEnd(t, e.song, candidate: a, internalTempo: true)
        e.setClockMode(.external)
        let ext = e.contentEnd(t, e.song, candidate: a, internalTempo: true)
        #expect(int == ext && abs(int - 144) < 1e-6)
    }

    /// Marker am exklusiven Ende gehört nicht in die Datei; mit einem weiteren Takt Inhalt schon.
    @Test func markerAtTheEndIsOutside() {
        let e = engine()
        var a = ArrangementModel()
        a.clips = [ArrangementClip(startBar: 0, bars: 1, pattern: 0)]
        a.markers = [ArrangementMarker(bar: 1, name: "End")]
        e._installArrangement(a)
        #expect(e.renderForLogic().markers.isEmpty)
        a.clips.append(ArrangementClip(startBar: 1, bars: 1, pattern: 1))
        e._installArrangement(a)
        #expect(e.renderForLogic().markers.map(\.name) == ["End"])
    }

    /// Lange Stille vor dem ersten Clip: gültige SMF-Deltas (höchstens vier Bytes).
    @Test func longGapsSplitDeltas() {
        let e = engine()
        var a = ArrangementModel()
        a.clips = [ArrangementClip(startBar: 70_000, bars: 1, pattern: 0)]
        e._installArrangement(a)
        let data = [UInt8](e.renderForLogic().midiFile())
        // Geteilt mit leeren Textereignissen (FF 01 00).
        #expect(data.indices.dropLast(2).contains { data[$0] == 0xFF && data[$0 + 1] == 0x01 && data[$0 + 2] == 0x00 })
        #expect(LogicExport.vlq(LogicExport.maxDelta).count == 4 && LogicExport.vlq(LogicExport.maxDelta + 1).count == 5)
    }

    /// Negativer Nudge am Tempowechsel im Tempo links der Kante; CC über die Kante auf der Zeitachse.
    @Test func edgeTimingLikeTheTick() throws {
        let fast = LogicExport.Part(snapshot: nil, pulses: 96, bpm: 120)
        let e = engine()
        let t = e.patterns[0].tracks[0]
        t.lane.steps[0].nudge = -0.1
        let snap = e.buildPatternSnapshot(for: e.patterns[0], index: 0, bindRuntime: false, freezeAware: false)
        let part = LogicExport.Part(snapshot: snap, names: ["A"], rows: [t.row], pulses: 96, bpm: 240)
        let x = LogicExport.render(parts: [fast, part], bpm: 120, swing: 50)
        let first = try #require(x.lanes.flatMap(\.notes).map(\.tick).min())
        // Linke Kante 120 BPM: −0,1 × 6 Pulse × (60/(120·24)) s = −12,5 ms vor Puls 96; auf der Zeitachse im Tempo 120 also
        // 0,6 Pulse = 24 Ticks vor Tick 3840.
        let step = Double(snap.tracks[0].lane.pulses(ofStep: 0))
        let expected = Int(((96 - 0.1 * step) * LogicExport.tpp).rounded())
        #expect(first == expected)
    }

    /// Codex 132: gebrochene Steplänge (3/7 Sechzehntel), Anschlag mit Ausgabepuls an der Tempokante 120 → 240. Ideale
    /// Lage 95 1/7, negativer Nudge −0,1 im alten Tempo: Tick 3795; Ausgabepuls 96 gehört zum zweiten Abschnitt.
    @Test func fractionalStepAtATempoEdge() throws {
        let e = SequencerEngine()
        let t = e.patterns[0].tracks[0]
        t.lane.stepCount = 16
        t.lane.stepLengthNumerator = 3; t.lane.stepLengthDenominator = 7
        for k in t.lane.steps.indices { t.lane.steps[k].isActive = false }
        t.lane.steps[5].isActive = true; t.lane.steps[5].notes = [60]; t.lane.steps[5].probability = 1
        t.lane.steps[5].nudge = -0.1
        let snap = e.buildPatternSnapshot(for: e.patterns[0], index: 0, bindRuntime: false, freezeAware: false)
        func part(_ bpm: Double) -> LogicExport.Part {
            LogicExport.Part(snapshot: snap, names: ["A"], rows: [t.row], trackIDs: [t.id], pulses: 96, bpm: bpm,
                             continues: [true])
        }
        let x = LogicExport.render(parts: [part(120), part(240)], bpm: 120, swing: 50)
        let notes = x.lanes.flatMap(\.notes)
        #expect(notes.contains { $0.tick == 3795 }, "\(notes.map { ($0.tick, $0.emit) })")
        #expect(!notes.contains { $0.tick == 3785 })
        #expect(notes.first { $0.tick == 3795 }?.emit == 96)
    }
}
