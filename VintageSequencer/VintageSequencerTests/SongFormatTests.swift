import Testing
import Foundation
@testable import VintageSequencer

// R1a (v1.20.353): Zellen als Regionen, Dateiformat mit Schutz für ältere Versionen (Codex 91-1/91-2).

@Suite struct SongFormatTests {
    /// Nachbau des Songlesers bis v1.20.352: Szenen als Liste, Zeilen mit Pflichtschlüssel `pattern`, tolerant.
    struct OldSong: Decodable {
        struct Cell: Decodable { let row: UUID; let pattern: Int }
        struct Scene: Decodable {
            let pattern: Int, bars: Int, rows: [Cell]
            enum K: String, CodingKey { case pattern, bars, rows }
            init(from d: Decoder) throws {
                let c = try d.container(keyedBy: K.self)
                pattern = try c.decode(Int.self, forKey: .pattern); bars = try c.decode(Int.self, forKey: .bars)
                rows = (try? c.decodeIfPresent([Cell].self, forKey: .rows)) ?? []
            }
        }
        let scenes: [Scene]?
    }

    private let row = UUID()

    private func song(_ cells: [SongRowCell]) -> Song {
        Song(scenes: [SongScene(pattern: 0, bars: 4, rows: cells)], enabled: true)
    }

    @Test func legacyCellsKeepTheOldFormat() throws {
        let s = song([SongRowCell(row: row, pattern: 1, phase: .resume, spans: [BarSpan(from: 1, to: 2)]),
                      SongRowCell(row: UUID(), pattern: -1, phase: .continuous)])
        let data = try JSONEncoder().encode(s)
        let old = try JSONDecoder().decode(OldSong.self, from: data)
        #expect(old.scenes?.first?.rows.count == 2, "ältere Versionen lesen die Datei wie bisher")
        let back = try JSONDecoder().decode(Song.self, from: data)
        #expect(back == s)
        #expect(back.scenes[0].rows[1].phase == .continuous, "stille Zelle behält ihre Phase (91-2)")
    }

    @Test func regionsRefuseOldVersionsAsAWhole() throws {
        let cell = SongRowCell(row: row, regions: [RowRegion(pattern: 0, from: 0, to: 1, phase: nil),
                                                   RowRegion(pattern: 1, from: 1, to: 2, phase: .clip, cut: true)])
        #expect(!cell.isLegacyShaped)
        let data = try JSONEncoder().encode(song([cell]))
        #expect(throws: (any Error).self) { try JSONDecoder().decode(OldSong.self, from: data) }
        // Seit R1d liest diese Version echte Regionen (die Belegung prüft das Laden des Projekts).
        #expect(try JSONDecoder().decode(Song.self, from: data).scenes[0].rows == [cell])
    }

    @Test func brokenOrNewerRegionsAreErrorsNotFill() throws {
        let overlapping = #"{"scenes":{"v":2,"list":[{"pattern":0,"bars":4,"rows":[{"row":"\#(row)","regions":[{"pattern":0,"from":0,"to":3},{"pattern":0,"from":2,"to":4}]}]}]}}"#
        let d = JSONDecoder()
        #expect(throws: (any Error).self) { try d.decode(Song.self, from: Data(overlapping.utf8)) }
        let newer = #"{"scenes":{"v":9,"list":[]}}"#
        #expect(throws: (any Error).self) { try d.decode(Song.self, from: Data(newer.utf8)) }
    }

    /// Codex 92-1: Regionen in der alten Liste sind ein Dateifehler, keine stille Wiedergabe der ersten Quelle.
    @Test func regionsInTheOldListAreRefused() {
        let json = #"{"scenes":[{"pattern":0,"bars":2,"rows":[{"row":"\#(row)","regions":[{"pattern":0,"from":0,"to":1},{"pattern":1,"from":1,"to":2}]}]}]}"#
        let d = JSONDecoder()
        #expect(throws: (any Error).self) { try d.decode(Song.self, from: Data(json.utf8)) }
        #expect(throws: (any Error).self) { try JSONDecoder().decode(Song.self, from: Data(json.utf8)) }
    }

    /// Codex 92-2: ein falsch verpackter Zeilencontainer in der neuen Form macht aus Stille keine Füllung.
    @Test func malformedRowsInFormat2AreErrors() {
        let json = #"{"scenes":{"v":2,"list":[{"pattern":0,"bars":4,"rows":{"row":"\#(row)","regions":[]}}]}}"#
        let d = JSONDecoder()
        #expect(throws: (any Error).self) { try d.decode(Song.self, from: Data(json.utf8)) }
        let ok = #"{"scenes":{"v":2,"list":[{"pattern":0,"bars":4,"rows":[{"row":"\#(row)","regions":[]}]}]}}"#
        #expect((try? d.decode(Song.self, from: Data(ok.utf8)))?.scenes[0].rows.first?.pattern == -1)
    }

    /// Alte Sicht auf die neue Speicherform: Setzen und Lesen wie bisher.
    @Test func legacyViewRoundTrips() {
        var c = SongRowCell(row: row, pattern: 2, phase: .resume)
        #expect(c.spans == nil && c.windows == nil)
        c.spans = [BarSpan(from: 0, to: 1), BarSpan(from: 2, to: 3)]
        #expect(c.windows == [0..<1, 2..<3] && c.phase == .resume && c.pattern == 2)
        c.pattern = -1
        #expect(c.regions.isEmpty && c.phase == .resume)
        c.pattern = 3
        #expect(c.spans == nil && c.phase == .resume, "zurück mit der aufbewahrten Phase")
        var s = song([SongRowCell(row: row, pattern: 0, spans: [BarSpan(from: 5, to: 6)])])
        s.clamp(patternCount: 4)
        #expect(s.scenes[0].rows[0].pattern == -1, "nichts Gültiges = still wie bisher")
    }

    /// Codex R1d-5: Seit dem Fall der Ladesperre prüft das Laden die Belegung neuer Zellen, statt still zu begrenzen.
    @Test @MainActor func loadingChecksNewCells() {
        let e = SequencerEngine()
        let row = e.patterns[0].tracks[0].row
        func check(_ cells: [SongRowCell], bars: Int = 4) -> Bool {
            SequencerEngine.songRegionViolation(Song(scenes: [SongScene(pattern: 0, bars: bars, rows: cells)], enabled: true),
                                                patterns: e.patterns) == nil
        }
        let ok = SongRowCell(row: row, regions: [RowRegion(pattern: 0, from: 0, to: 1, phase: nil),
                                                 RowRegion(pattern: 0, from: 1, to: 2, phase: .clip, cut: true)])
        #expect(check([ok]))
        #expect(!check([SongRowCell(row: row, regions: [RowRegion(pattern: 0, from: 0, to: 1, phase: nil),
                                                        RowRegion(pattern: 16, from: 1, to: 2, phase: nil, cut: true)])]),
                "Quelle hinter dem letzten Slot")
        #expect(!check([ok, SongRowCell(row: row, pattern: 0)]), "doppelte Zelle")
        #expect(!check([SongRowCell(row: row, regions: [RowRegion(pattern: 0, from: 0, to: 6, phase: nil, cut: true)])]),
                "über das Abschnittsende")
        #expect(check([SongRowCell(row: row, pattern: 0, spans: [BarSpan(from: 0, to: 9)])]), "alte Form: begrenzen wie bisher")
        // Codex 95-3: Taktzahl außerhalb des Bereichs würde beim Projektwechsel gekürzt und Regionen löschen.
        let late = SongRowCell(row: row, regions: [RowRegion(pattern: 0, from: 63, to: 64, phase: nil),
                                                   RowRegion(pattern: 0, from: 64, to: 65, phase: .clip, cut: true)])
        #expect(!check([late], bars: 65), "65 Takte")
        #expect(check([SongRowCell(row: row, regions: [RowRegion(pattern: 0, from: 62, to: 63, phase: nil),
                                                       RowRegion(pattern: 0, from: 63, to: 64, phase: .clip, cut: true)])],
                      bars: 64), "64 Takte")
        let many = Song(scenes: (0...Song.maxScenes).map { _ in SongScene(pattern: 0, bars: 4, rows: [ok]) }, enabled: true)
        #expect(SequencerEngine.songRegionViolation(many, patterns: e.patterns) != nil, "zu viele Abschnitte")
        // Codex 95-1: Spur gelöscht, Regionen bleiben (Undo) — still, aber ladbar.
        #expect(check([SongRowCell(row: UUID(), regions: [RowRegion(pattern: 0, from: 0, to: 1, phase: nil),
                                                          RowRegion(pattern: 0, from: 1, to: 2, phase: .clip, cut: true)])]),
                "Zeile ohne Spur")
    }

    /// Codex 95-1: Spur einer geteilten Zeile löschen, speichern, laden — das Projekt öffnet wieder.
    @Test @MainActor func deletingASplitTrackKeepsTheProjectLoadable() throws {
        let e = SequencerEngine()
        let row = e.patterns[0].tracks[0].row
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 2, rows: [
            SongRowCell(row: row, regions: [RowRegion(pattern: 0, from: 0, to: 1, phase: nil),
                                            RowRegion(pattern: 0, from: 1, to: 2, phase: .clip, cut: true)])])], enabled: true))
        e.removeTrack(at: 0)
        #expect(!e.patterns.contains { $0.tracks.contains { $0.row == row } })
        #expect(SequencerEngine.songRegionViolation(e.song, patterns: e.patterns) == nil)
    }
}
