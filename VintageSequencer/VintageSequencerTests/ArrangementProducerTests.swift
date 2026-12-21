import Testing
import Foundation
@testable import VintageSequencer

/// Z2a-3c (Codex 118 §.402): Erzeuger über den Konverter — Laden alter Dateien, KI-Rezept, DAWproject. Alle Wege mit
/// ausdrücklichem `arrangementMode: true`, solange die Umschaltung aus ist.
@MainActor @Suite(.serialized) struct ArrangementProducerTests {

    private let drum = #"{"name":"K","type":"drums","output":"midi","steps":4,"hits":"x..."}"#

    private func recipe(song: String?) -> String {
        let s = song.map { #","song":"# + $0 } ?? ""
        return #"{"version":1,"tempo":120,"patterns":[{"tracks":["# + drum + #"]},{"tracks":["# + drum + #"]}]"# + s + "}"
    }

    @Test func recipeAABBecomesClips() throws {
        let e = SequencerEngine()
        let json = recipe(song: #"[{"pattern":1,"bars":2},{"pattern":1,"bars":2},{"pattern":2,"bars":1}]"#)
        guard case .proposal(let p) = ProjectAssistant.check(answer: json, context: e.assistantContext(), target: .newProject,
                                                             arrangementMode: true)
        else { Issue.record("kein Vorschlag"); return }
        #expect(e.loadAssistantProject(p.data))
        let a = try #require(e.arrangementModel)
        #expect(a.clips.map(\.pattern) == [0, 0, 1] && a.clips.map(\.bars) == [2, 2, 1])
        #expect(e.song.scenes.isEmpty && e.song.enabled)
        // Speichern und Öffnen: dasselbe Modell, derselbe Modus.
        let data = try #require(e.saveData())
        let f = SequencerEngine()
        #expect(f.loadData(data) && f.arrangementModel == a && f.song.enabled)
    }

    @Test func recipeWithoutSongInventsNoClips() throws {
        let e = SequencerEngine()
        guard case .proposal(let p) = ProjectAssistant.check(answer: recipe(song: nil), context: e.assistantContext(),
                                                             target: .newProject, arrangementMode: true)
        else { Issue.record("kein Vorschlag"); return }
        #expect(e.loadAssistantProject(p.data))
        // Codex 128-5: Taktart des ersten Patterns, Modus wie bisher (Editor), keine Clips oder Marker.
        let a = try #require(e.arrangementModel)
        #expect(a.clips.isEmpty && a.markers.isEmpty && a.meters == [MeterPoint(bar: 0, meter: e.patterns[0].timeSignature)])
        #expect(!e.song.enabled)
        let f = SequencerEngine()
        #expect(f.loadData(try #require(e.saveData())) && f.arrangementModel == a && !f.song.enabled)
    }

    /// Einzelpattern in einem belegten Arrangement: das Arrangement bleibt.
    @Test func singlePatternKeepsTheArrangement() throws {
        let e = SequencerEngine()
        var a = ArrangementModel()
        a.clips = [ArrangementClip(startBar: 0, bars: 2, pattern: 0), ArrangementClip(startBar: 2, bars: 1, pattern: 1)]
        e._installArrangement(a)
        let json = #"{"version":1,"patterns":[{"tracks":["# + drum + #"]}]}"#
        guard case .proposal(let p) = ProjectAssistant.check(answer: json, context: e.assistantContext(), target: .pattern(1),
                                                             arrangementMode: true)
        else { Issue.record("kein Vorschlag"); return }
        #expect(e.adoptAssistantPattern(p.data, at: 1, fingerprint: p.fingerprint) == .adopted)
        #expect(e.arrangementModel == a)
    }

    private func dawProject(meterAt beat: Int, endBeat: Int) -> Data {
        let structure = "<Track id=\"t1\" name=\"A\" contentType=\"notes\"><Channel id=\"c\" role=\"regular\"/></Track>"
        let lanes = "<Lanes id=\"x\" track=\"t1\"><Clips id=\"k\"><Clip time=\"0\" duration=\"\(endBeat)\"><Notes id=\"n\"><Note time=\"\(endBeat - 1)\" duration=\"1\" key=\"60\" vel=\"1\"/></Notes></Clip></Clips></Lanes>"
        let ts = "<TimeSignatureAutomation id=\"tsa\" timeUnit=\"beats\"><Target parameter=\"s\"/><TimeSignaturePoint time=\"\(beat)\" numerator=\"3\" denominator=\"4\"/></TimeSignatureAutomation>"
        return Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <Project version="1.0">
          <Transport><Tempo id="t" value="120"/><TimeSignature id="s" numerator="4" denominator="4"/></Transport>
          <Structure>\(structure)</Structure>
          <Arrangement id="a"><Lanes id="l" timeUnit="beats">\(lanes)</Lanes>\(ts)</Arrangement>
        </Project>
        """.utf8)
    }

    /// Taktartwechsel nach mehr als 64 Takten: Taktartkarte statt Abschnitte, keine Clips, keine Marker, Patternplätze frei.
    @Test func dawImportBuildsAMeterMap() throws {
        let data = dawProject(meterAt: 70 * 4, endBeat: 70 * 4 + 30)
        guard case .success(let r) = DAWProjectImport.build(projectXML: data, arrangementMode: true)
        else { Issue.record("Import abgelehnt"); return }
        let a = try #require(r.file.arrangement)
        #expect(a.meters == [MeterPoint(bar: 0, meter: .common), MeterPoint(bar: 70, meter: TimeSignature(numerator: 3, denominator: 4))])
        #expect(a.clips.isEmpty && a.markers.isEmpty)
        #expect(r.file.patterns.allSatisfy { $0.timeSignature == .common })
        // Neben dem Taktstrich: abgelehnt.
        guard case .failure(let e) = DAWProjectImport.build(projectXML: dawProject(meterAt: 6, endBeat: 20), arrangementMode: true)
        else { Issue.record("nicht abgelehnt"); return }
        #expect(e.problem == .meterOffBar(beat: 6))
        // Übernahme, Pattern A füllen und spielen lassen ändert die lineare Spur nicht; Rundlauf.
        let engine = SequencerEngine()
        let encoded = try JSONEncoder().encode(r.file)
        #expect(engine.loadData(encoded))
        let regions = engine.linearMIDI.tracks.map { $0.lane.regions.map { [$0.start, $0.end, $0.notes.count] } }
        #expect(engine.arrangementModel == a && engine.song.enabled)
        let saved = try #require(engine.saveData())
        let again = SequencerEngine()
        #expect(again.loadData(saved) && again.arrangementModel == a && again.linearMIDI.tracks.map { $0.lane.regions.map { [$0.start, $0.end, $0.notes.count] } } == regions)
    }

    /// Altdatei mit Song: beim Laden umgewandelt, Länge wie gespielt, Modus bleibt.
    @Test func legacyFileConvertsOnLoad() throws {
        let e = SequencerEngine()
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 2), SongScene(pattern: 1, bars: 1)], enabled: false, loops: true))
        let data = try #require(e.saveData())
        let f = SequencerEngine()
        #expect(f.loadData(data, arrangementMode: true))
        let a = try #require(f.arrangementModel)
        #expect(a.clips.map(\.pattern) == [0, 1] && a.loopsWholePiece && !f.song.enabled && f.song.scenes.isEmpty)
        // Ohne Umschaltung: unverändert Songmodus.
        let g = SequencerEngine()
        #expect(g.loadData(data, arrangementMode: false) && g.arrangementModel == nil && g.song.scenes.count == 2)
    }

    // MARK: Codex 128

    /// Leerer Song: Taktart des Startplatzes, nicht die Dateivorgabe.
    @Test func emptySongConvertsWithTheStartSlotMeter() throws {
        let e = SequencerEngine()
        let threeFour = TimeSignature(numerator: 3, denominator: 4)
        e.patterns[0].timeSignature = threeFour
        e.patterns[0].timeSignatureFromFile = true
        e.patterns[1].timeSignature = .common
        e.patterns[1].timeSignatureFromFile = true
        e.replaceSong(Song(enabled: true))
        let data = try #require(e.saveData())
        let f = SequencerEngine()
        #expect(f.loadData(data, startPattern: 0, arrangementMode: true))
        #expect(f.arrangementModel?.meters == [MeterPoint(bar: 0, meter: threeFour)])
        let g = SequencerEngine()
        #expect(g.loadData(data, startPattern: 1, arrangementMode: true))
        #expect(g.arrangementModel?.meters == [MeterPoint(bar: 0, meter: .common)])
    }

    private func daw(_ lanes: String, structure: String? = nil, extra: String = "") -> Data {
        let st = structure ?? "<Track id=\"t1\" name=\"A\" contentType=\"notes\"><Channel id=\"c\" role=\"regular\"/></Track>"
        return Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <Project version="1.0">
          <Transport><Tempo id="t" value="120"/><TimeSignature id="s" numerator="4" denominator="4"/></Transport>
          <Structure>\(st)</Structure>
          <Arrangement id="a"><Lanes id="l" timeUnit="beats">\(lanes)</Lanes>\(extra)</Arrangement>
        </Project>
        """.utf8)
    }

    private func clip(_ notes: String, duration: String = "4", track: String = "t1") -> String {
        "<Lanes id=\"x\(track)\" track=\"\(track)\"><Clips id=\"k\(track)\"><Clip time=\"0\" duration=\"\(duration)\"><Notes id=\"n\(track)\">\(notes)</Notes></Clip></Clips></Lanes>"
    }

    @Test func dawImportSurvivesExtremeValues() throws {
        let note = "<Note time=\"0\" duration=\"1\" key=\"60\" vel=\"1\"/>"
        // Riesige Dauer: kontrollierte Ablehnung statt Absturz.
        guard case .failure = DAWProjectImport.build(projectXML: daw(clip(note, duration: "1e17")), arrangementMode: true)
        else { Issue.record("nicht abgelehnt"); return }
        // Übergroße Velocity und Kanalnummer.
        let wild = "<Note time=\"0\" duration=\"1\" key=\"60\" vel=\"1e20\" channel=\"9223372036854775807\"/>"
        guard case .success(let r) = DAWProjectImport.build(projectXML: daw(clip(wild)), arrangementMode: true)
        else { Issue.record("abgelehnt"); return }
        let n = try #require(r.file.linearMIDI?.first?.lane.regions.first?.notes.first)
        #expect(n.velocity == 127 && r.skipped.contains(.invalidChannels))
    }

    @Test func dawImportKeepsLateTracks() throws {
        let structure = (1...257).map { "<Track id=\"t\($0)\" name=\"T\($0)\" contentType=\"notes\"><Channel id=\"c\($0)\" role=\"regular\"/></Track>" }.joined()
        let note = "<Note time=\"1\" duration=\"1\" key=\"60\" vel=\"1\"/>"
        let lanes = clip(note, track: "t1") + clip(note, track: "t257")
        guard case .success(let r) = DAWProjectImport.build(projectXML: daw(lanes, structure: structure), arrangementMode: true)
        else { Issue.record("abgelehnt"); return }
        #expect(r.file.linearMIDI?.map(\.name) == ["T1", "T257"] && r.notes == 2)
    }

    @Test func dawImportReportsNotesLostToRounding() {
        let lost = "<Note time=\"0.9996\" duration=\"0.0004\" key=\"60\" vel=\"1\"/>"
        guard case .failure(let e) = DAWProjectImport.build(projectXML: daw(clip(lost, duration: "1")), arrangementMode: true)
        else { Issue.record("nicht abgelehnt"); return }
        #expect(e.problem == .nothing)
        let both = lost + "<Note time=\"0\" duration=\"0.5\" key=\"62\" vel=\"1\"/>"
        guard case .success(let r) = DAWProjectImport.build(projectXML: daw(clip(both, duration: "1")), arrangementMode: true)
        else { Issue.record("abgelehnt"); return }
        #expect(r.notes == 1 && r.skipped.contains(.roundedNotes))
    }

    @Test func dawImportNamesMeterConflicts() {
        let note = "<Note time=\"0\" duration=\"1\" key=\"60\" vel=\"1\"/>"
        let ts = "<TimeSignatureAutomation id=\"tsa\" timeUnit=\"beats\"><Target parameter=\"s\"/><TimeSignaturePoint time=\"8\" numerator=\"3\" denominator=\"4\"/><TimeSignaturePoint time=\"8\" numerator=\"5\" denominator=\"4\"/></TimeSignatureAutomation>"
        guard case .failure(let e) = DAWProjectImport.build(projectXML: daw(clip(note, duration: "20"), extra: ts), arrangementMode: true)
        else { Issue.record("nicht abgelehnt"); return }
        #expect(e.problem == .meterConflict(beat: 8))
    }

    // MARK: Codex 129

    @Test func review129ImportLimitsAndLosses() {
        let note = "<Note time=\"0\" duration=\"1\" key=\"60\" vel=\"1\"/>"
        // Taktartwechsel weit hinten im Szenenpfad: Ablehnung statt Absturz.
        let far = "<TimeSignatureAutomation id=\"tsa\" timeUnit=\"beats\"><Target parameter=\"s\"/><TimeSignaturePoint time=\"1e20\" numerator=\"3\" denominator=\"4\"/></TimeSignatureAutomation>"
        guard case .failure(let e1) = DAWProjectImport.build(projectXML: daw(clip(note, duration: "16"), extra: far), arrangementMode: false)
        else { Issue.record("Szenenpfad nicht abgelehnt"); return }
        #expect(e1.problem == .tooLong)
        // Ganz weggerundeter zweiter Clip: gemeldet.
        let lanes = "<Lanes id=\"x\" track=\"t1\"><Clips id=\"k\"><Clip time=\"0\" duration=\"1\"><Notes id=\"n\">\(note)</Notes></Clip><Clip time=\"2\" duration=\"0.0004\"><Notes id=\"m\"><Note time=\"0\" duration=\"0.0004\" key=\"62\" vel=\"1\"/></Notes></Clip></Clips></Lanes>"
        for mode in [false, true] {
            guard case .success(let r) = DAWProjectImport.build(projectXML: daw(lanes), arrangementMode: mode)
            else { Issue.record("abgelehnt"); return }
            #expect(r.notes == 1 && r.skipped.contains(.roundedNotes))
        }
        // Lineare Grenze im Arrangement: Zeitachse, nicht Abschnitte.
        let long = DAWProjectImport.build(projectXML: daw(clip(note + "<Note time=\"131072\" duration=\"1\" key=\"60\" vel=\"1\"/>", duration: "131073")), arrangementMode: true)
        guard case .failure(let e2) = long else {
            if case .success(let r) = long { Issue.record("Zeitachse nicht abgelehnt \(r.file.linearMIDI?.first?.lane.regions.map { [$0.start, $0.end] } ?? []) max \(MIDITime.maxLinearTicks)") }
            return
        }
        #expect(e2.problem == .timelineTooLong)
    }
}
