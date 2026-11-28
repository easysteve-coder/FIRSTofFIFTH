import Testing
import Foundation
@testable import VintageSequencer

/// Akkordnamen im Zusammenhang (v1.20.89): Vorzeichen nach Tonart, Grundton vom Bass.
struct ChordNamerTests {
    private func track(_ name: String, _ hits: [(Int, [Int])], steps: Int = 16) -> TrackData {
        let t = TrackData(name: name, stepCount: steps)
        for (i, notes) in hits { t.lane.steps[i].isActive = true; t.lane.steps[i].notes = notes }
        return t
    }
    private func pattern(_ tracks: [TrackData]) -> Pattern {
        let p = Pattern(name: "A", trackCount: 0); p.tracks = tracks; return p
    }

    /// Cantaloupe Island (Qwen-Rezept): Klavier ohne Grundton, Bass spielt ihn.
    @Test func cantaloupeIslandVoicings() {
        // As C Es G über F  → Fm9
        var p = pattern([track("Piano Comp", [(0, [56, 60, 63, 67]), (6, [56, 60, 63, 67])]),
                         track("Bass", [(0, [41]), (3, [48]), (6, [51]), (8, [41])])])
        var l = ChordNamer.labels(for: p)[p.tracks[0].id]!
        #expect(l[0] == "Fm9")
        // Auf Step 6 spielt der Bass Es, ein Akkordton: der Name bleibt.
        #expect(l[6] == "Fm9")
        // F Ces Es As über Des → Db9
        p = pattern([track("Piano Comp", [(0, [53, 59, 63, 68])]), track("Bass", [(0, [37]), (4, [44])])])
        l = ChordNamer.labels(for: p)[p.tracks[0].id]!
        #expect(l[0] == "Db9")
        // F A C E über D → Dm9
        p = pattern([track("Piano Comp", [(0, [53, 57, 60, 64])]), track("Bass", [(0, [38])])])
        #expect(ChordNamer.labels(for: p)[p.tracks[0].id]![0] == "Dm9")
    }

    @Test func spellingFollowsTheKey() {
        // Ohne Bass: As-Dur-Septakkord in f-Moll-Umgebung heißt Abmaj7, nicht G#maj7.
        let p = pattern([track("Keys", [(0, [56, 60, 63, 67]), (4, [53, 56, 60, 63])])])
        let l = ChordNamer.labels(for: p)[p.tracks[0].id]!
        #expect(l[0] == "Abmaj7" && l[4] == "Fm7")
        // E-Dur-Umgebung: Kreuze.
        let e = pattern([track("Keys", [(0, [52, 56, 59]), (4, [54, 58, 61]), (8, [49, 52, 56])])])
        let le = ChordNamer.labels(for: e)[e.tracks[0].id]!
        #expect(le[0] == "E" && le[4] == "F#" && le[8] == "C#m")
    }

    @Test func scaleOfTheTrackWins() {
        let t = track("Keys", [(0, [54, 58, 61])])            // Fis-Dur-Dreiklang
        t.scaleIndex = 1; t.scaleRoot = 6                       // Fis-Dur
        #expect(ChordNamer.labels(for: pattern([t]))[t.id]![0] == "F#")
        t.scaleIndex = 2; t.scaleRoot = 10                      // b-Moll (Des-Dur-Vorzeichen)
        #expect(ChordNamer.labels(for: pattern([t]))[t.id]![0] == "Gb")
    }

    @Test func newChordMidBarTakesTheBassAtItsOnset() {
        // Takt: C-Dur auf 1, a-Moll auf 9; Bass C dann A.
        let p = pattern([track("Keys", [(0, [60, 64, 67]), (8, [57, 60, 64])]), track("Bass", [(0, [36]), (8, [45])])])
        let l = ChordNamer.labels(for: p)[p.tracks[0].id]!
        #expect(l[0] == "C" && l[8] == "Am")
        // C E G über D ergibt einen eigenen Akkord (D9sus4, Quinte fehlt).
        let q = pattern([track("Keys", [(0, [60, 64, 67])]), track("Bass", [(0, [38])])])
        #expect(ChordNamer.labels(for: q)[q.tracks[0].id]![0] == "D9sus4")
        // Bass außerhalb und ohne bekannten Akkord: Schrägstrich (C E G über Fis).
        let r = pattern([track("Keys", [(0, [60, 64, 67])]), track("Bass", [(0, [42])])])
        #expect(ChordNamer.labels(for: r)[r.tracks[0].id]![0] == "C/F#")
    }

    @Test func bassAboveTheChordIsIgnoredAndSingleNotesStay() {
        let p = pattern([track("Pad", [(0, [48, 52, 55])]), track("Bass", [(0, [70])]), track("Lead", [(0, [72])])])
        let l = ChordNamer.labels(for: p)
        #expect(l[p.tracks[0].id]?[0] == "C")
        #expect(l[p.tracks[2].id] == nil)
    }
}

/// Folgen aus Lizzio/Callipari in der Anleitung der KI (v1.20.90).
struct GuideProgressionTests {
    @Test func everyFamilyIsInTheGuide() throws {
        let text = AssistantGuide.text
        for f in PadChords.families { #expect(text.contains(f.nameEN) && text.contains(f.source)) }
        #expect(text.contains("i – bVII – bVI – V"))                    // Andalusisch
        #expect(text.contains("I7 – I7 – I7 – I7 – IV7"))               // Blues
        #expect(text.contains("i – bVI – bII – V7"))                    // Neapolitaner
        let section = text.components(separatedBy: "## Chord progressions from the books").last ?? ""
        try section.write(toFile: NSTemporaryDirectory() + "fof_guide_progressions.txt", atomically: true, encoding: .utf8)
    }
}
