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
}
