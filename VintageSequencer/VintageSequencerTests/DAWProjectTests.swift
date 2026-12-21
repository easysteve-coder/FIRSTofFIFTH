import Testing
import Foundation
import AudioToolbox
@testable import VintageSequencer

/// Export als DAWproject (v1.20.217).
@MainActor
struct DAWProjectTests {

    private func engineWithNotes() -> SequencerEngine {
        let e = SequencerEngine()
        let p = e.patterns[0]
        for t in p.tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } }
        let t = p.tracks[0]
        t.name = "Bass & <Lead>"
        t.lane.stepCount = 4
        for i in 0..<4 { t.lane.steps[i].isActive = true; t.lane.steps[i].notes = [48 + i]; t.lane.steps[i].probability = 1 }
        return e
    }

    @Test func projectCarriesTempoNotesAndEscapedNames() throws {
        let e = engineWithNotes()
        e.bpm = 98
        let (xml, meta, _) = e.dawProject(title: "Test").build()
        #expect(xml.contains("<Project version=\"1.0\">"))
        #expect(xml.contains("unit=\"bpm\"") && xml.contains("value=\"98.000000\""))
        #expect(xml.contains("Bass &amp; &lt;Lead&gt;"))
        let notes = xml.components(separatedBy: "<Note ").count - 1
        #expect(notes >= 4, "\(notes)")
        #expect(xml.contains("key=\"48\"") && xml.contains("key=\"51\""))
        #expect(xml.contains("timeUnit=\"beats\""))
        #expect(meta.contains("<Title>Test</Title>"))
        // Wohlgeformt; Muster für die Schemaprüfung von Hand (xmllint gegen Project.xsd).
        try? Data(xml.utf8).write(to: FileManager.default.temporaryDirectory.appendingPathComponent("fof-dawproject-sample.xml"))
        _ = try XMLDocument(xmlString: xml, options: [])
        _ = try XMLDocument(xmlString: meta, options: [])
    }

    @Test func envelopesBecomeTrackAutomation() throws {
        var t = DAWProjectExport.TrackOut(name: "Synth")
        let ref = PluginRef(description: AudioComponentDescription(
            componentType: kAudioUnitType_MusicDevice, componentSubType: kAudioUnitSubType_Sampler,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0), name: "Synth")
        t.devices = [.init(name: "Synth", ref: ref, role: "instrument")]
        t.envelopes = [
            .init(target: .volume, points: [(beat: 0, value: 1, hold: false), (beat: 4, value: 0.5, hold: false)]),
            .init(target: .pan, points: [(beat: 2, value: -1, hold: true)]),
            .init(target: .parameter(device: 0, address: 42, name: "Cutoff"), points: [(beat: 1, value: 0.25, hold: true)],
                  rest: 0.7),
        ]
        let x = DAWProjectExport(title: "A", appVersion: "1", bpm: 120, sections: [], endTick: 0, tracks: [t]).build().project
        let doc = try XMLDocument(xmlString: x, options: [])
        let param = try #require(try doc.nodes(forXPath: "//AuPlugin/Parameters/RealParameter").first as? XMLElement)
        #expect(param.attribute(forName: "parameterID")?.stringValue == "42")
        #expect(param.attribute(forName: "value")?.stringValue == "0.700000")
        let pid = try #require(param.attribute(forName: "id")?.stringValue)
        let vol = try #require(try doc.nodes(forXPath: "//Channel/Volume").first as? XMLElement)
        let points = try doc.nodes(forXPath: "//Arrangement/Lanes/Lanes/Points")
        #expect(points.count == 3)
        let targets = points.compactMap { (($0 as? XMLElement)?.elements(forName: "Target").first?.attribute(forName: "parameter")?.stringValue) }
        #expect(targets.contains(pid) && targets.contains(vol.attribute(forName: "id")?.stringValue ?? "-"))
        #expect(x.contains("time=\"4.000000\" value=\"0.500000\" interpolation=\"linear\""))
        #expect(x.contains("time=\"2.000000\" value=\"0.000000\" interpolation=\"hold\""), "Panorama links → 0")
        #expect(x.contains("time=\"1.000000\" value=\"0.250000\" interpolation=\"hold\""))
        #expect(x.contains("time=\"0.000000\" value=\"0.250000\" interpolation=\"hold\""), "Startpunkt ab Songbeginn")
        // Adressen jenseits von xs:int ohne parameterID (R30-04); unbekannter Handwert ohne value.
        var big = t
        big.envelopes = [.init(target: .parameter(device: 0, address: UInt64(Int32.max) + 1, name: "Big"),
                               points: [(beat: 0, value: 0.5, hold: true)]),
                         .init(target: .parameter(device: 0, address: UInt64(Int32.max), name: "Edge"),
                               points: [(beat: 0, value: 0.5, hold: true)])]
        let y = DAWProjectExport(title: "B", appVersion: "1", bpm: 120, sections: [], endTick: 0, tracks: [big]).build().project
        #expect(!y.contains("parameterID=\"2147483648\""))
        #expect(y.contains("parameterID=\"2147483647\""))
        #expect(!y.contains("name=\"Big\" parameterID") && !y.contains("RealParameter id=\"id5\" name=\"Big\" unit=\"normalized\" min=\"0\" max=\"1\" value"))
    }

    @Test func notesAreInBeats() throws {
        let e = engineWithNotes()
        let (xml, _, _) = e.dawProject(title: "T").build()
        // Sechzehntel: Step 2 beginnt auf Schlag 0,25.
        #expect(xml.contains("<Note time=\"0.250000\""))
    }

    @Test func zipHasProjectAtTheRoot() throws {
        let e = engineWithNotes()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fof-test-\(UUID().uuidString).dawproject")
        defer { try? FileManager.default.removeItem(at: url) }
        try e.dawProject(title: "T").write(to: url)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zipinfo")
        p.arguments = ["-1", url.path]
        let pipe = Pipe(); p.standardOutput = pipe
        try p.run(); p.waitUntilExit()
        let list = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(list.split(separator: "\n").contains("project.xml"), "\(list)")
        #expect(list.split(separator: "\n").contains("metadata.xml"))
    }

    /// Geräte, Controller-Kurven und Taktartwechsel (Muster für die Schemaprüfung).
    @Test func devicesControllersAndMeterChanges() throws {
        let ref = PluginRef(description: AudioComponentDescription(componentType: 0x61756D75, componentSubType: 0x73616D70,
                                                                   componentManufacturer: 0x6170706C, componentFlags: 0, componentFlagsMask: 0),
                            name: "AUSampler")
        var t = DAWProjectExport.TrackOut(name: "Keys")
        t.devices = [.init(name: "AUSampler", ref: ref, role: "instrument")]
        t.notes = [.init(tick: 0, length: 480, pitch: 60, velocity: 100, channel: 1)]
        t.controls = [.init(tick: 0, number: 74, value: 64, channel: 1), .init(tick: 960, number: 74, value: 127, channel: 1)]
        let p = DAWProjectExport(title: "R", appVersion: "1", bpm: 120,
                                 sections: [.init(name: "A", tick: 0, meter: .common),
                                            .init(name: "B", tick: 3840, meter: TimeSignature(numerator: 7, denominator: 8))],
                                 endTick: 7200, tracks: [t])
        let (xml, _, _) = p.build()
        #expect(xml.contains("deviceID=\"aumu:samp:appl\""))
        #expect(xml.contains("controller=\"74\"") && xml.contains("<TimeSignaturePoint"))
        try? Data(xml.utf8).write(to: FileManager.default.temporaryDirectory.appendingPathComponent("fof-dawproject-rich.xml"))
        _ = try XMLDocument(xmlString: xml, options: [])
    }

    /// 10a-05: zwei Zeilen auf denselben MIDI-Kanal teilen das Notenbuch wie live; getrennte Kanäle nicht.
    @Test func rowsOnTheSameOutputShareTheNoteBook() {
        func count(sameChannel: Bool) -> Int {
            let e = SequencerEngine()
            let p = e.patterns[0]
            for t in p.tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } }
            for (k, t) in p.tracks.prefix(2).enumerated() {
                t.output = .midi; t.midiChannel = sameChannel ? 1 : k + 1
                t.lane.steps[0].isActive = true; t.lane.steps[0].notes = [60]; t.lane.steps[0].probability = 1
                t.lane.steps[0].gate = k == 0 ? 0.5 : 1.0
            }
            let x = e.dawProject(title: "T")
            return x.tracks.reduce(0) { $0 + $1.notes.filter { $0.pitch == 60 && $0.tick == 0 }.count }
        }
        #expect(count(sameChannel: true) == 1)
        #expect(count(sameChannel: false) == 2)
    }

    /// 10a-09, 10a-07, 10a-12, 10a-13.
    @Test func namesSoloMasterAndEmptyMeter() throws {
        var t = DAWProjectExport.TrackOut(name: "Hit\u{01} &\u{0301} Grün 🎹")
        t.solo = true
        t.notes = [.init(tick: 0, length: 480, pitch: 60, velocity: 100, channel: 1)]
        let p = DAWProjectExport(title: "R", appVersion: "1", bpm: 120, meter: TimeSignature(numerator: 7, denominator: 8),
                                 masterVolume: 0.5, sections: [], endTick: 960, tracks: [t])
        let (xml, _, _) = p.build()
        _ = try XMLDocument(xmlString: xml, options: [])
        #expect(xml.contains("Hit &amp;\u{0301} Grün 🎹"))
        #expect(xml.contains("solo=\"true\""))
        #expect(xml.contains("value=\"0.500000\""))
        #expect(xml.contains("numerator=\"7\" denominator=\"8\""))
        #expect(!xml.contains(" rel="))
    }

    /// 10a-01: ein gescheiterter Export lässt die vorhandene Datei stehen.
    @Test func failedWriteKeepsTheExistingFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fof-ro-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }
        let url = dir.appendingPathComponent("a.dawproject")
        try Data("alt".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        #expect(throws: (any Error).self) { try engineWithNotes().dawProject(title: "T").write(to: url) }
        #expect(try Data(contentsOf: url) == Data("alt".utf8))
    }

    /// 10b-03: Spurversatz kehrt die Anschlagfolge um; beide Töne enden zusammen wie live.
    @Test func offsetRowsOnTheSameChannelEndTogether() {
        let e = SequencerEngine()
        e.bpm = 120
        let p = e.patterns[0]
        for t in p.tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } }
        for (k, t) in p.tracks.prefix(2).enumerated() {
            t.output = .midi; t.midiChannel = 1
            t.lane.steps[2].isActive = true; t.lane.steps[2].notes = [60]; t.lane.steps[2].probability = 1
            t.lane.steps[2].gate = k == 0 ? 1.0 : 0.5
            t.timingOffset = k == 0 ? 0.025 : 0
        }
        let notes = e.dawProject(title: "T").tracks.flatMap(\.notes).filter { $0.pitch == 60 && $0.tick < 960 }
        #expect(notes.count == 2, "\(notes)")
        let ends = Set(notes.map { $0.tick + $0.length })
        #expect(ends.count == 1, "\(notes)")
        #expect(notes.allSatisfy { $0.length > 40 }, "\(notes)")
    }

    /// 10b-01: ein Pattern nur mit CC-Werten gehört ohne Song zur Folge.
    @Test func ccOnlyPatternIsExported() {
        let e = SequencerEngine()
        for p in e.patterns { for t in p.tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } } }
        e.addTrack(kind: .cc)
        let p = e.patterns[0]
        guard let cc = p.tracks.first(where: { $0.lane.kind == .cc }) else { Issue.record("keine CC-Spur"); return }
        cc.output = .midi; cc.midiChannel = 7; cc.lane.ccIsMuted = false
        #expect(e.logicExportOrder().contains { $0.pattern == 0 })
        let x = e.dawProject(title: "T")
        #expect(x.tracks.contains { !$0.controls.isEmpty })
    }
}
