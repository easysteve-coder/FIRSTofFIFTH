import Testing
import Foundation
@testable import VintageSequencer

/// Dateien hineinziehen (v1.20.319): MIDI-Dateien lesen, Dateiarten, Regionen auf linearen Spuren, neue Spuren.
struct FileDropTests {

    /// Kleine Standard-MIDI-Datei bauen.
    static func smf(format: Int = 1, division: Int = 480, tracks: [[UInt8]]) -> Data {
        func u32(_ v: Int) -> [UInt8] { [UInt8(v >> 24 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
        func u16(_ v: Int) -> [UInt8] { [UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
        var b: [UInt8] = Array("MThd".utf8) + u32(6) + u16(format) + u16(tracks.count) + u16(division)
        for t in tracks { b += Array("MTrk".utf8) + u32(t.count) + t }
        return Data(b)
    }
    static let endOfTrack: [UInt8] = [0x00, 0xFF, 0x2F, 0x00]
    static func name(_ s: String) -> [UInt8] { [0x00, 0xFF, 0x03, UInt8(s.utf8.count)] + Array(s.utf8) }

    @Test func readsNotesInFoFTicks() throws {
        // 480 je Viertel: Note 60 auf 0 für ein Viertel, Note 64 (laufender Status, Off als On mit 0) ab Viertel 2.
        let track: [UInt8] = Self.name("Bass")
            + [0x00, 0x90, 60, 100,  0x83, 0x60, 0x80, 60, 0]      // Δ 480: Off
            + [0x83, 0x60, 0x90, 64, 90,  0x81, 0x70, 64, 0]       // Δ 480: On 64; Δ 240: On 64 vel 0 (laufend)
            + Self.endOfTrack
        let c = try MIDIFileReader.parse(Self.smf(tracks: [track]))
        #expect(c.tracks.count == 1)
        #expect(c.tracks[0].name == "Bass")
        let n = c.tracks[0].notes
        #expect(n.count == 2)
        #expect(n[0].start == 0 && n[0].length == 960 && n[0].pitch == 60 && n[0].velocity == 100)
        #expect(n[1].start == 1920 && n[1].length == 480 && n[1].pitch == 64)
        #expect(c.lengthTicks == 2400)
    }

    @Test func tracksWithoutNotesAreLeftOutAndOpenNotesEndAtTrackEnd() throws {
        let tempo: [UInt8] = Self.name("Tempo") + [0x00, 0xFF, 0x51, 0x03, 0x07, 0xA1, 0x20] + Self.endOfTrack
        let open: [UInt8] = [0x00, 0x91, 50, 80,  0x87, 0x40, 0xFF, 0x2F, 0x00]   // Δ 960 bis zum Spurende
        let c = try MIDIFileReader.parse(Self.smf(tracks: [tempo, open]))
        #expect(c.tracks.count == 1)
        #expect(c.tracks[0].notes.first?.length == 1920)
    }

    @Test func rejectsWhatItCannotRead() {
        #expect(throws: MIDIFileError.notMIDI) { try MIDIFileReader.parse(Data("hello world, no midi".utf8)) }
        #expect(throws: MIDIFileError.smpteTime) { try MIDIFileReader.parse(Self.smf(division: 0xE728, tracks: [Self.endOfTrack])) }
        #expect(throws: MIDIFileError.unsupportedFormat) { try MIDIFileReader.parse(Self.smf(format: 2, tracks: [Self.endOfTrack])) }
        #expect(throws: MIDIFileError.truncated) {
            try MIDIFileReader.parse(Self.smf(tracks: [[0x00, 0x90, 60]]))
        }
    }

    @Test func fileKinds() {
        #expect(DroppedFileKind.of(URL(fileURLWithPath: "/x/a.mid")) == .midi)
        #expect(DroppedFileKind.of(URL(fileURLWithPath: "/x/a.MIDI")) == .midi)
        #expect(DroppedFileKind.of(URL(fileURLWithPath: "/x/a.wav")) == .audio)
        #expect(DroppedFileKind.of(URL(fileURLWithPath: "/x/a.aif")) == .audio)
        #expect(DroppedFileKind.of(URL(fileURLWithPath: "/x/a.txt")) == .other)
    }

    @Test func dropSnapsToSixteenthsAndRegionLengthToBars() throws {
        #expect(SequencerEngine.dropPulse(8) == 6)
        #expect(SequencerEngine.dropPulse(10) == 12)
        #expect(SequencerEngine.dropPulse(-5) == 0)
        let r = try #require(SequencerEngine.midiRegion([MIDINote(start: 0, length: 100, pitch: 60, velocity: 90)],
                                                         length: 4000, at: 3840, name: "x"))
        #expect(r.start == 3840 && r.length == 7680)
        #expect(SequencerEngine.midiRegion([], length: 10, at: 0, name: "x") == nil)
    }

    private func writeTemp(_ data: Data, _ name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fof-drop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private static let oneNote: [UInt8] = [0x00, 0x90, 60, 100, 0x83, 0x60, 0x80, 60, 0] + endOfTrack

    @MainActor @Test func midiFilesLandOneAfterAnotherOnTheTrackWithOneUndo() throws {
        let e = SequencerEngine()
        let um = UndoManager(); um.groupsByEvent = false
        e.undoManager = um
        um.beginUndoGrouping()
        let t = try #require(e.addLinearMIDITrackUndoable(actionName: "add"))
        um.endUndoGrouping()
        let a = try writeTemp(Self.smf(tracks: [Self.oneNote]), "A.mid")
        let b = try writeTemp(Self.smf(tracks: [Self.oneNote]), "B.mid")
        let txt = try writeTemp(Data("x".utf8), "c.txt")
        um.beginUndoGrouping()
        e.dropFiles([a, txt, b], onMIDITrack: t.id, atPulse: 97)           // gerastet auf Puls 96 = Takt 2
        um.endUndoGrouping()
        let r = t.lane.regions
        #expect(r.count == 2)
        #expect(r[0].start == 96 * MIDITime.ticksPerPulse && r[0].name == "A")
        #expect(r[1].start == r[0].end && r[1].name == "B")
        #expect(r[0].notes.first?.length == 960)
        um.undo()
        #expect(t.lane.regions.isEmpty)
        #expect(e.linearMIDI.tracks.count == 1)
    }

    /// Codex R74-10/R74-04: laufender Status endet mit Meta-Ereignissen; abgeschnittene SysEx und unsinnig lange Zeiten
    /// werden abgelehnt.
    @Test func rejectsBrokenEvents() {
        let afterMeta: [UInt8] = [0x00, 0x90, 60, 100,  0x00, 0xFF, 0x01, 0x00,  0x00, 62, 100] + Self.endOfTrack
        #expect(throws: MIDIFileError.truncated) { try MIDIFileReader.parse(Self.smf(tracks: [afterMeta])) }
        let cut = Self.smf(tracks: [[0x00, 0x90, 60, 100, 0x00, 0xF0, 0x10, 1, 2]])   // SysEx erklärt 16 Bytes, da sind 2
        #expect(throws: MIDIFileError.truncated) { try MIDIFileReader.parse(cut) }
        var long: [UInt8] = []
        for _ in 0..<40 { long += [0xFF, 0xFF, 0xFF, 0x7F, 0xFF, 0x01, 0x00] }   // je 2^28−1 Ticks, Meta ohne Inhalt
        #expect(throws: MIDIFileError.tooLong) { try MIDIFileReader.parse(Self.smf(division: 1, tracks: [long + Self.endOfTrack])) }
    }

    /// Codex R74-11: viele offene Noten derselben Taste schließen ohne quadratischen Aufwand.
    @Test func manyOpenNotesOfOneKeyCloseQuickly() throws {
        var t: [UInt8] = []
        for _ in 0..<100_000 { t += [0x00, 0x90, 60, 100] }
        t += Self.endOfTrack
        let start = Date()
        let c = try MIDIFileReader.parse(Self.smf(tracks: [t]))
        #expect(c.tracks.first?.notes.count == 100_000)
        #expect(Date().timeIntervalSince(start) < 5, "\(Date().timeIntervalSince(start)) s")
    }

    /// Codex R74-09: ein verspätet zugestelltes Ablegen aus einem anderen Projekt ändert nichts.
    @MainActor @Test func dropFromAnotherProjectIsIgnored() throws {
        let e = SequencerEngine()
        let a = try writeTemp(Self.smf(tracks: [Self.oneNote]), "A.mid")
        let stale = e.rack.linear.document &+ 1
        e.dropFilesAsNewTracks([a], atPulse: 0, document: stale)
        #expect(e.linearMIDI.tracks.isEmpty)
        e.dropFilesAsNewTracks([a], atPulse: 0, document: e.rack.linear.document)
        #expect(e.linearMIDI.tracks.count == 1)
        let t = try #require(e.linearMIDI.tracks.first)
        e.dropFiles([a], onMIDITrack: t.id, atPulse: 96, document: stale)
        #expect(t.lane.regions.count == 1)
    }

    @MainActor @Test func midiFileBelowTheTracksMakesOneTrackPerFileTrack() throws {
        let e = SequencerEngine()
        let um = UndoManager(); um.groupsByEvent = false
        e.undoManager = um
        let two = try writeTemp(Self.smf(tracks: [Self.name("Drums") + Self.oneNote, Self.name("Keys") + Self.oneNote,
                                                  Self.name("Leer") + Self.endOfTrack]), "Song.mid")
        um.beginUndoGrouping()
        e.dropFilesAsNewTracks([two], atPulse: 0)
        um.endUndoGrouping()
        #expect(e.linearMIDI.tracks.map(\.name) == ["Drums", "Keys"])
        #expect(e.linearMIDI.tracks.allSatisfy { $0.lane.regions.count == 1 && $0.lane.regions[0].start == 0 })
        um.undo()
        #expect(e.linearMIDI.tracks.isEmpty)
        um.redo()
        #expect(e.linearMIDI.tracks.count == 2)
        #expect(e.linearMIDI.tracks.allSatisfy { $0.lane.regions.count == 1 })
    }
}
