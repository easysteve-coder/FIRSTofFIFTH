import Testing
import Foundation
import AVFoundation
@testable import VintageSequencer

// v1.20.112 — Export für Logic: Noten nach den Regeln des Ticks, MIDI-Datei, .aupreset, Ordner.
@MainActor @Suite(.serialized) struct LogicExportTests {

    /// Pattern A mit einer Spur: 4 Sechzehntel, Steps 0 und 1 aktiv; alle anderen Spuren leer.
    private func engine(swing: Double = 50, ratchet: RatchetCount = .x1) -> SequencerEngine {
        let e = SequencerEngine()
        e.swing = swing
        let tracks = e.patterns[0].tracks
        for t in tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } }
        let lane = tracks[0].lane
        lane.stepCount = 4; lane.stepLengthNumerator = 1; lane.stepLengthDenominator = 1
        for i in 0..<2 {
            lane.steps[i].isActive = true; lane.steps[i].notes = [60 + i]; lane.steps[i].velocity = 100
            lane.steps[i].gate = 0.5; lane.steps[i].probability = 1; lane.steps[i].ratchet = ratchet
        }
        return e
    }

    @Test func notesFollowStepLengthsAndRepeatForOneBar() {
        let x = engine().renderForLogic()
        #expect(x.endTick == 3840, "ein Takt: alle Spuren einmal durch")
        let n = x.lanes[0].notes
        #expect(n.count == 8, "\(n.count)")
        #expect(n.prefix(2).map { [$0.tick, $0.length, $0.pitch] } == [[0, 120, 60], [240, 120, 61]])
    }

    @Test func swingDelaysOddSteps() {
        let n = engine(swing: 66).renderForLogic().lanes[0].notes
        // 6 Pulse · (0,66 − 0,5) · 0,66 = 0,6336 Pulse ≈ 25 Ticks
        #expect(n[1].tick == 240 + 25, "\(n[1].tick)")
    }

    @Test func ratchetsSplitTheStep() {
        let n = engine(ratchet: .x2).renderForLogic().lanes[0].notes
        #expect(n.prefix(2).map { [$0.tick, $0.length] } == [[0, 60], [120, 60]])
    }

    @Test func midiFileHasHeaderTracksAndTempo() {
        let e = engine()
        let x = e.renderForLogic()
        let d = x.midiFile()
        #expect(Array(d.prefix(4)) == Array("MThd".utf8))
        #expect(d[9] == 1, "Format 1")
        #expect(Int(d[10]) << 8 | Int(d[11]) == x.lanes.count + 1)
        #expect(Int(d[12]) << 8 | Int(d[13]) == 960)
        #expect(d.range(of: Data([0xFF, 0x51, 0x03])) != nil, "Tempo")
        #expect(LogicExport.vlq(0x80) == [0x81, 0x00] && LogicExport.vlq(0x3FFF) == [0xFF, 0x7F])
    }

    @Test func aupresetIsTheStateAsXML() throws {
        let a = AVAudioUnitDelay(); a.delayTime = 0.33
        let state = try #require(PluginLifecycle.stateData(of: a))
        let xml = try #require(LogicExport.aupreset(state))
        #expect(String(decoding: xml.prefix(5), as: UTF8.self) == "<?xml")
        let b = AVAudioUnitDelay()
        PluginLifecycle.restoreState(xml, into: b)
        #expect(abs(b.delayTime - 0.33) < 0.0001)
    }

    @Test func exportWritesTheFolder() throws {
        let e = engine()
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent("fof-logic-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        let r = try e.exportForLogic(into: parent, name: "Test")
        let files = try FileManager.default.contentsOfDirectory(atPath: r.folder.path)
        #expect(files.contains("Test.mid"))
        #expect(files.contains(e.strings.logicExportOverviewFile))
        let again = try e.exportForLogic(into: parent, name: "Test")
        #expect(again.folder != r.folder, "vorhandener Ordner wird nicht überschrieben")
    }

    // MARK: Abschnittstempi (Etappe 8a)

    /// Vier Abschnitte à ein Takt: 120 (Projekt), 60, 60 (geerbt), 120.
    private func tempoSong(_ e: SequencerEngine, enabled: Bool) {
        e.sceneTemposEnabled = enabled
        e.setBPM(120)
        var b = SongScene(pattern: 0, bars: 1); b.bpm = 60
        var d = SongScene(pattern: 0, bars: 1); d.bpm = 120
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), b, SongScene(pattern: 0, bars: 1), d], enabled: true))
    }

    @Test func sectionTemposGoIntoTheMIDIFileAndTheDAWproject() {
        let e = engine()
        tempoSong(e, enabled: true)
        let x = e.renderForLogic()
        #expect(x.tempos == [.init(tick: 0, bpm: 120), .init(tick: 3840, bpm: 60), .init(tick: 11520, bpm: 120)], "\(x.tempos)")
        let d = x.midiFile()
        // 500 000 µs (120) und 1 000 000 µs (60) je Viertel
        #expect(d.range(of: Data([0xFF, 0x51, 0x03, 0x07, 0xA1, 0x20])) != nil)
        #expect(d.range(of: Data([0xFF, 0x51, 0x03, 0x0F, 0x42, 0x40])) != nil)
        let xml = e.dawProject(title: "T").build().project
        let block = xml.components(separatedBy: "<TempoAutomation").dropFirst().first?.components(separatedBy: "</TempoAutomation>").first ?? ""
        #expect(block.components(separatedBy: "<RealPoint").count - 1 == 3, "\(block)")
        #expect(block.contains("time=\"4.000000\"") && block.contains("value=\"60.000000\""), "\(block)")
    }

    @Test func withoutTheSwitchTheExportKeepsOneTempo() {
        let e = engine()
        tempoSong(e, enabled: false)
        let x = e.renderForLogic()
        #expect(x.tempos == [.init(tick: 0, bpm: 120)])
        #expect(!e.dawProject(title: "T").build().project.contains("TempoAutomation"))
    }

    /// Spurversatz in Sekunden rechnet je Abschnitt mit dessen Pulsdauer: 10 ms sind bei 120 BPM 19,2 Ticks, bei 60 BPM 9,6.
    @Test func timingOffsetFollowsTheSectionTempo() {
        let e = engine()
        e.patterns[0].tracks[0].timingOffset = 0.010
        tempoSong(e, enabled: true)
        let n = e.renderForLogic().lanes[0].notes
        #expect(n.first { $0.tick < 3840 }?.tick == 19, "\(n.map(\.tick))")
        #expect(n.first { $0.tick >= 3840 }?.tick == 3840 + 10, "\(n.map(\.tick))")
    }

    /// Codex 73: Ein negativer Versatz am Anfang des 60-BPM-Abschnitts legt den Anschlag live 40 ms vor die Kante — im
    /// 120-BPM-Abschnitt davor sind das 1,92 Pulse (76,8 Ticks), nicht 0,96 Pulse.
    @Test func negativeOffsetCrossesTheTempoEdgeInTime() {
        let e = engine()
        e.patterns[0].tracks[0].timingOffset = -0.040
        tempoSong(e, enabled: true)
        let ticks = e.renderForLogic().lanes[0].notes.map(\.tick)
        #expect(ticks.contains(3763), "\(ticks)")                 // 3840 − 76,8
        #expect(!ticks.contains(3802), "\(ticks)")                // alte Rechnung: 3840 − 38,4
    }

    /// Eine Note, die über die Tempokante reicht, hält so lange, wie der Tick sie hält: die Dauer gilt als Zeit im Tempo
    /// des Anschlags. Puls 90 bei 120 BPM, 12 Pulse = 250 ms; ab Puls 96 60 BPM: Ende bei Puls 99.
    @Test func noteLengthAcrossTheTempoEdgeIsTime() {
        let axis = LogicExport.TempoAxis([(pulses: 96, pulseSeconds: 1.0 / 48), (pulses: 96, pulseSeconds: 1.0 / 24)])
        let p = axis.remap(LogicExport.Played(at: 90, dur: 12, pitch: 60, value: 100, emit: 90))
        #expect(abs(p.at - 90) < 1e-9 && abs(p.dur - 9) < 1e-9, "\(p)")
        // Versatz −40 ms ab Ausgabepuls 96 (Tempo 60) landet bei Puls 94,08 im Abschnitt davor.
        let q = axis.remap(LogicExport.Played(at: 96 - 0.96, dur: 1, pitch: 60, value: 100, emit: 96))
        // Dauer 1 Puls bei 60 BPM = 41,7 ms: 40 ms im Abschnitt davor (1,92 Pulse), 1,7 ms danach (0,04 Pulse).
        #expect(abs(q.at - 94.08) < 1e-9 && abs(q.dur - 1.96) < 1e-9, "\(q)")
        // Ohne Kante unverändert.
        let r = axis.remap(LogicExport.Played(at: 10.5, dur: 3, pitch: 60, value: 100, emit: 10))
        #expect(abs(r.at - 10.5) < 1e-9 && abs(r.dur - 3) < 1e-9)
    }
}
