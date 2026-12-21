import Testing
import Foundation
@testable import VintageSequencer

// v1.20.235 — Import aus DAWproject: Clips, Schleifen, Zeiteinheiten, Taktartwechsel, Ablehnungen, Rundlauf.

@MainActor @Suite struct DAWProjectImportTests {

    private func project(transport: String = "<Tempo id=\"t\" value=\"120\"/><TimeSignature id=\"s\" numerator=\"4\" denominator=\"4\"/>",
                         structure: String, lanes: String, extra: String = "") -> Data {
        Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <Project version="1.0">
          <Transport>\(transport)</Transport>
          <Structure>\(structure)</Structure>
          <Arrangement id="a"><Lanes id="l" timeUnit="beats">\(lanes)</Lanes>\(extra)</Arrangement>
        </Project>
        """.utf8)
    }

    /// Die Strukturtests prüfen die Abschnittsform (Altform, gezielt erzeugt); die Arrangementform prüft
    /// ArrangementProducerTests.
    private func ok(_ d: Data) throws -> DAWProjectImport.Result {
        switch DAWProjectImport.build(projectXML: d, arrangementMode: false) {
        case .success(let r): return r
        case .failure(let e): throw DAWProjectImport.Failure(message: "\(e.problem)")
        }
    }

    private func problem(_ d: Data) -> DAWProjectImport.Problem? {
        if case .failure(let e) = DAWProjectImport.build(projectXML: d, arrangementMode: false) { return e.problem }
        return nil
    }

    private func starts(_ t: TrackData) -> [Int] {
        t.lane.regions.flatMap { r in r.notes.map { r.start + $0.start } }.sorted()
    }

    /// Clip mit Schleife und playStart, verschachtelte Spur im Ordner, Clip in Sekunden, Farbe/Stumm/Kanal.
    @Test func clipsLoopsUnitsAndFolders() throws {
        let structure = """
          <Track id="t1" name="Bass" contentType="notes" color="#ff8000"><Channel id="c1" role="regular"><Mute id="m" value="true"/></Channel></Track>
          <Track id="f" name="Folder" contentType="tracks"><Channel id="cf" role="regular"/>
            <Track id="t2" name="Keys" contentType="notes"><Channel id="c2" role="regular" solo="true"/></Track>
          </Track>
          <Track id="au" name="Vox" contentType="audio"><Channel id="ca" role="regular"/></Track>
        """
        let lanes = """
          <Lanes id="x1" track="t1"><Clips id="k1">
            <Clip time="4" duration="8" playStart="1" loopStart="0" loopEnd="2">
              <Notes id="n1"><Note time="0" duration="0.5" key="40" vel="0.5" channel="2"/><Note time="1" duration="3" key="43" vel="1" channel="2"/></Notes>
            </Clip>
          </Clips></Lanes>
          <Lanes id="x2" track="t2" timeUnit="seconds"><Clips id="k2">
            <Clip time="1" duration="2" contentTimeUnit="beats"><Lanes id="y"><Notes id="n2"><Note time="0" duration="1" key="60" vel="0.8"/></Notes></Lanes></Clip>
          </Clips></Lanes>
        """
        let r = try ok(project(structure: structure, lanes: lanes))
        let tr = try #require(r.file.linearMIDI)
        #expect(tr.map(\.name) == ["Bass", "Keys"])
        let q = MIDITime.ticksPerQuarter
        // Durchlauf ab playStart 1: Ton 43 bei 4; dann Schleife [0,2) ab 5: 40 bei 5, 43 bei 6, 40 bei 7 …
        #expect(starts(tr[0]) == [4, 5, 6, 7, 8, 9, 10, 11].map { $0 * q })
        let first = tr[0].lane.regions[0]
        #expect(first.start == 4 * q && first.length == 8 * q)
        #expect(first.notes.last.map { $0.start + $0.length } ?? 0 <= first.length)   // am Clipende gekürzt
        #expect(tr[0].midiChannel == 3 && tr[0].isMuted && tr[0].customColor == "#FF8000")
        // Sekunden bei 120 BPM: 1 s = 2 Schläge.
        #expect(starts(tr[1]) == [2 * q])
        #expect(tr[1].isSolo)
        #expect(r.skipped.contains(.audioTracks))
        #expect(r.file.bpm == 120)
        let song = try #require(r.file.song)
        #expect(song.enabled && song.scenes.map(\.bars) == [3])      // bis Schlag 12 → drei Takte
    }

    /// Taktartwechsel werden Abschnitte mit eigenem Pattern; ein Wechsel neben dem Taktstrich wird abgelehnt.
    @Test func meterChangesBecomeSections() throws {
        let structure = "<Track id=\"t1\" name=\"A\" contentType=\"notes\"><Channel id=\"c\" role=\"regular\"/></Track>"
        let lanes = "<Lanes id=\"x\" track=\"t1\"><Clips id=\"k\"><Clip time=\"0\" duration=\"20\"><Notes id=\"n\"><Note time=\"19\" duration=\"1\" key=\"60\" vel=\"1\"/></Notes></Clip></Clips></Lanes>"
        let ts = "<TimeSignatureAutomation id=\"tsa\" timeUnit=\"beats\"><Target parameter=\"s\"/><TimeSignaturePoint time=\"8\" numerator=\"3\" denominator=\"4\"/></TimeSignatureAutomation>"
        let r = try ok(project(structure: structure, lanes: lanes, extra: ts))
        let song = try #require(r.file.song)
        #expect(song.scenes.map(\.bars) == [2, 4])               // 8 Schläge 4/4, dann 12 Schläge 3/4
        #expect(song.scenes.map(\.pattern) == [0, 1])
        #expect(r.file.patterns[1].timeSignature == TimeSignature(numerator: 3, denominator: 4))
        let bad = "<TimeSignatureAutomation id=\"tsa\" timeUnit=\"beats\"><TimeSignaturePoint time=\"6\" numerator=\"3\" denominator=\"4\"/></TimeSignatureAutomation>"
        #expect(problem(project(structure: structure, lanes: lanes, extra: bad)) == .meterOffBar(beat: 6))
    }

    /// Tempowechsel verschöben jeden Ton danach: abgelehnt. Ohne Noten: nichts zu übernehmen.
    @Test func refusesTempoChangesAndEmptyProjects() {
        let structure = "<Track id=\"t1\" name=\"A\" contentType=\"notes\"><Channel id=\"c\" role=\"regular\"/></Track>"
        let lanes = "<Lanes id=\"x\" track=\"t1\"><Clips id=\"k\"><Clip time=\"0\" duration=\"4\"><Notes id=\"n\"><Note time=\"0\" duration=\"1\" key=\"60\" vel=\"1\"/></Notes></Clip></Clips></Lanes>"
        let tempo = "<TempoAutomation id=\"ta\" timeUnit=\"beats\"><RealPoint time=\"0\" value=\"120\"/><RealPoint time=\"8\" value=\"90\"/></TempoAutomation>"
        #expect(problem(project(structure: structure, lanes: lanes, extra: tempo)) == .tempoChanges)
        #expect(problem(project(structure: structure, lanes: "")) == .nothing)
        #expect(problem(Data("<NoProject/>".utf8)) == .notAProject)
        #expect(problem(project(transport: "", structure: structure, lanes: lanes)) == .noTempo)
    }

    /// Übernahme ins Programm: neues, ungesichertes Projekt mit den linearen Spuren, Song an, Undo leer.
    @Test func importReplacesTheProject() throws {
        let e = SequencerEngine()
        let structure = "<Track id=\"t1\" name=\"Pad\" contentType=\"notes\"><Channel id=\"c\" role=\"regular\"/></Track>"
        let lanes = "<Lanes id=\"x\" track=\"t1\"><Clips id=\"k\"><Clip time=\"4\" duration=\"4\"><Notes id=\"n\"><Note time=\"0\" duration=\"1\" key=\"62\" vel=\"1\"/></Notes></Clip></Clips></Lanes>"
        let r = DAWProjectImport.build(projectXML: project(transport: "<Tempo id=\"t\" value=\"96\"/>", structure: structure, lanes: lanes))
        e.finishDAWImport(r.map { ($0, try? JSONEncoder().encode($0.file)) }, name: "Test")
        #expect(e.linearMIDI.tracks.map(\.name) == ["Pad"])
        #expect(e.linearMIDI.tracks.first?.lane.regions.first?.start == 4 * MIDITime.ticksPerQuarter)
        #expect(e.bpm == 96)
        // Seit der Umschaltung (§.405): Arrangement ohne Clips, die lineare Spur spielt über den Plan.
        #expect(e.arrangementModel != nil && e.arrangementModel?.clips.isEmpty == true)
        #expect(e.currentPresetURL == nil && e.hasUnsavedChanges)
        #expect(e.undoManager?.canUndo != true)
    }

    /// Nach Codex 16: playStop ohne Dauer, ausgeschalteter Clip, Verweis, nicht darstellbare Taktart, gleiche Taktpunkte,
    /// Tempo-Automation ab 0, Ordner-Stumm, gemeinsames Runden von Anfang und Ende.
    @Test func review16Rules() throws {
        let q = MIDITime.ticksPerQuarter
        let structure = """
          <Track id="g" name="Group" contentType="tracks"><Channel id="cg" role="regular"><Mute id="mg" value="true"/></Channel>
            <Track id="t1" name="A" contentType="notes"><Channel id="c1" role="regular"/></Track>
          </Track>
          <Track id="t2" name="B"><Channel id="c2" role="regular"/></Track>
        """
        let lanes = """
          <Lanes id="x1" track="t1"><Clips id="k1">
            <Clip time="8" contentTimeUnit="seconds" playStart="1" playStop="2">
              <Notes id="src"><Note time="1.25" duration="0.25" key="60" vel="1"/><Note time="2.5" duration="0.25" key="61" vel="1"/></Notes>
            </Clip>
            <Clip time="12" duration="2" enable="false"><Notes id="off"><Note time="0" duration="1" key="70" vel="1"/></Notes></Clip>
            <Clip time="16" duration="4" reference="src" contentTimeUnit="seconds"/>
          </Clips></Lanes>
          <Lanes id="x2" track="t2"><Clips id="k2">
            <Clip time="0.0015" duration="1.0005"><Notes id="n2"><Note time="1" duration="0.5" key="50" vel="1"/></Notes></Clip>
          </Clips></Lanes>
        """
        let tempo = "<TempoAutomation id=\"ta\" timeUnit=\"beats\"><RealPoint time=\"0\" value=\"120\"/><RealPoint time=\"32\" value=\"120\"/></TempoAutomation>"
        let ts = "<TimeSignatureAutomation id=\"tsa\" timeUnit=\"beats\"><TimeSignaturePoint time=\"4\" numerator=\"4\" denominator=\"4\"/><TimeSignaturePoint time=\"8\" numerator=\"4\" denominator=\"4\"/></TimeSignatureAutomation>"
        let r = try ok(project(transport: "<Tempo id=\"t\" value=\"100\"/>", structure: structure, lanes: lanes, extra: tempo + ts))
        #expect(r.file.bpm == 120)                             // Automation ab 0 gilt
        let tr = try #require(r.file.linearMIDI)
        #expect(tr.map(\.name) == ["A", "B"])
        // Clip bei 8, Inhalt in Sekunden ab 1 s bis 2 s (= 2 Schläge): Ton 60 bei 1,25 s → Schlag 8,5; 61 fällt weg.
        #expect(starts(tr[0]).prefix(1) == [8 * q + q / 2])
        #expect(!tr[0].lane.regions.flatMap(\.notes).contains { $0.pitch == 70 })
        #expect(tr[0].lane.regions.flatMap(\.notes).filter { $0.pitch == 60 }.count == 2)   // Verweis
        #expect(tr[0].isMuted)                                  // Ordner stumm
        // Gemeinsames Runden: Region 1…962, Anschlag bei 961 bleibt.
        let reg = tr[1].lane.regions[0]
        #expect(reg.start == 1 && reg.length == 961 && reg.notes.map(\.start) == [960])
        #expect(r.file.song?.scenes.count == 1)                // gleiche Taktpunkte: ein Abschnitt
        let bad = "<TimeSignatureAutomation id=\"tsa\" timeUnit=\"beats\"><TimeSignaturePoint time=\"4\" numerator=\"17\" denominator=\"8\"/></TimeSignatureAutomation>"
        #expect(problem(project(structure: structure, lanes: lanes, extra: bad)) == .unsupportedMeter("17/8", beat: 4))
        let broken = lanes.replacingOccurrences(of: "reference=\"src\"", with: "reference=\"nope\"")
        if case .unresolvedReference = problem(project(structure: structure, lanes: broken)) {} else { Issue.record("Verweis") }
    }

    /// Rundlauf: FoF-Export als DAWproject, wieder eingelesen — gleiche Töne an gleicher Stelle.
    @Test func roundTripThroughOwnExport() throws {
        var t = DAWProjectExport.TrackOut(name: "Lead")
        t.notes = [LogicExport.Note(tick: 0, length: 240, pitch: 60, velocity: 100, channel: 1),
                   LogicExport.Note(tick: 1440, length: 480, pitch: 67, velocity: 64, channel: 1)]
        let ex = DAWProjectExport(title: "T", appVersion: "x", bpm: 98, sections: [], endTick: 3840, tracks: [t])
        let r = try ok(Data(ex.build().project.utf8))
        let tr = try #require(r.file.linearMIDI?.first)
        let notes = tr.lane.regions.flatMap { reg in reg.notes.map { (reg.start + $0.start, $0.length, $0.pitch, $0.velocity) } }
        let scale = MIDITime.ticksPerQuarter / LogicExport.ppq
        #expect(notes.map(\.0) == [0, 1440 * scale])
        #expect(notes.map(\.1) == [240 * scale, 480 * scale])
        #expect(notes.map(\.2) == [60, 67])
        #expect(notes.map(\.3) == [100, 64])
        #expect(r.file.bpm == 98)
    }
}
