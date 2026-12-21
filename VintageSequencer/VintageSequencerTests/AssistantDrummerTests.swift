import Testing
import Foundation
@testable import VintageSequencer

/// KI als Drummer, Schritt 1 (v1.20.324): Ghost Notes, Lage der Spur, Humanize, Nudge im Rezept und in der Beschreibung
/// vorhandener Spuren. Schritt 2 (v1.20.325): Phrasen mit "repeat" und "variations".
struct AssistantDrummerTests {

    private func pattern(_ tracks: String) throws -> Pattern {
        let json = #"{"version":1,"tempo":90,"patterns":[{"tracks":["# + tracks + #"]}]}"#
        switch RecipeCompiler.compile(Data(json.utf8), context: AssistantContext(), target: .newProject) {
        case .success(let c): return try #require(c.patterns.first)
        case .failure(let p): Issue.record("\(p.lines)"); throw p
        }
    }

    @Test func ghostNotesOffsetAndHumanizeReachTheTrack() throws {
        let p = try pattern(#"{"name":"Snare","type":"drums","output":"midi","steps":16,"note":38,"velocity":118,"ghost":30,"#
            + #""offsetMs":14,"humanizeMs":3,"humanizeVelocity":8,"hits":"...g x..g .g.. X.g.","#
            + #""events":[{"step":4,"velocity":26,"probability":70,"nudge":15}]}"#)
        let t = try #require(p.tracks.first)
        let s = t.lane.steps
        #expect(s[3].isActive && s[3].velocity == 26 && abs(s[3].probability - 0.7) < 1e-9 && abs(s[3].nudge - 0.15) < 1e-9)
        #expect(s[4].velocity == 118 && s[7].velocity == 30 && s[12].velocity == 127)
        #expect(abs(t.timingOffset - 0.014) < 1e-9)
        #expect(abs(t.humanize.time - 0.003) < 1e-9 && t.humanize.velocity == 8)
    }

    @Test func ghostsAsStepNumbers() throws {
        let p = try pattern(#"{"name":"Snare","type":"drums","output":"midi","steps":16,"on":[5,13],"accents":[5],"ghosts":[8,10]}"#)
        let s = try #require(p.tracks.first).lane.steps
        #expect(s[4].velocity == 127 && s[12].velocity == 100 && s[7].velocity == 35 && s[9].velocity == 35)
    }

    @Test func phraseWithAFillInTheLastBar() throws {
        let p = try pattern(#"{"name":"Snare","type":"drums","output":"midi","steps":16,"repeat":4,"note":38,"velocity":110,"#
            + #""hits":"...g x... .... x...","events":[{"step":13,"nudge":10}],"#
            + #""variations":[{"bar":4,"hits":".... x... ..xx xxxx","events":[{"step":16,"velocity":125,"ratchet":2}]}]}"#)
        let t = try #require(p.tracks.first)
        #expect(t.lane.stepCount == 64)
        let s = t.lane.steps
        for bar in 0..<3 {
            #expect(s[bar * 16 + 3].velocity == 35 && s[bar * 16 + 4].velocity == 110 && s[bar * 16 + 12].isActive)
            #expect(abs(s[bar * 16 + 12].nudge - 0.1) < 1e-9 && !s[bar * 16 + 10].isActive)
        }
        #expect(!s[51].isActive, "der Fill ersetzt den Takt: kein Ghost auf Step 4")
        #expect((58...63).allSatisfy { s[48 + $0 - 48].isActive } && s[63].velocity == 125 && s[63].ratchet == .x2)
        #expect(s[60].nudge == 0, "Nudge des Grundtakts gilt im Fill nicht")
        #expect(Set(s.prefix(64).map(\.id)).count == 64, "jede Wiederholung hat eigene Steps")
    }

    @Test func repeatLimits() {
        func fails(_ track: String) -> [String] {
            let json = #"{"version":1,"tempo":90,"patterns":[{"tracks":["# + track + #"]}]}"#
            if case .failure(let p) = RecipeCompiler.compile(Data(json.utf8), context: AssistantContext(), target: .newProject) { return p.lines }
            return []
        }
        #expect(fails(#"{"name":"K","type":"drums","output":"midi","steps":16,"repeat":5,"hits":"x... .... .... ...."}"#)
            .contains { $0.contains("repeat") })
        #expect(fails(#"{"name":"K","type":"drums","output":"midi","steps":16,"hits":"x... .... .... ....","variations":[{"bar":1,"hits":"x..."}]}"#)
            .contains { $0.contains("variations") })
        #expect(fails(#"{"name":"K","type":"drums","output":"midi","steps":4,"repeat":2,"hits":"x...","variations":[{"bar":3,"hits":"x..."}]}"#)
            .contains { $0.contains("bar") })
        #expect(fails(#"{"name":"K","type":"drums","output":"midi","steps":4,"repeat":2,"hits":"x...","variations":[{"bar":2,"hits":"x.."}]}"#)
            .isEmpty, "eine fehlende Pause am Ende ergänzt FoF auch in der Abweichung")
    }

    /// Harmonie aus den Büchern (v1.20.326): Regeln in Bau- und Planungsanfrage, weitere Folgen im Würfel.
    @Test func harmonyFromTheBooksReachesTheAI() {
        let plan = AssistantPlan.request(wish: "Soul", context: AssistantContext(), catalogSynths: [])
        for text in [AssistantGuide.text, plan] {
            #expect(text.contains("Harmony rules from the books") && text.contains("Secondary dominants"))
            #expect(text.contains("Dorian loop") && text.contains("Lament bass"))
        }
        let more = PadChords.families.filter(\.more)
        #expect(more.count == 19 && PadChords.families.count == 36 + 5 + 16)
        #expect(Set(PadChords.families.map(\.id)).count == PadChords.families.count, "eindeutige Kennungen")
    }

    /// Schritt 3 (v1.20.327): echte Drummer aus der Groove-Bibliothek.
    @Test func grooveLibraryLoads() {
        #expect(GrooveLibrary.all.count > 1500)
        #expect(["funk", "rock", "jazz", "soul", "hiphop", "latin"].allSatisfy(GrooveLibrary.styles.contains))
        #expect(GrooveLibrary.all.contains { $0.isShuffle })
        #expect(GrooveLibrary.guideText.contains("- funk:"))
    }

    @Test func grooveBecomesDrummerTracks() throws {
        let p = try pattern(#"{"type":"groove","output":"midi","style":"funk","tempo":96,"variant":1,"cymbal":"hat","bars":4,"#
            + #""fill":{"variant":2},"crash":true}"#)
        let names = p.tracks.map(\.name)
        #expect(names.contains("Kick") && names.contains("Snare") && names.contains("Crash"))
        #expect(names == GrooveLibrary.trackOrder.filter(names.contains), "feste Reihenfolge")
        let g = try #require(GrooveLibrary.candidates(style: "funk", kind: "beat", tempo: 96, cymbal: "hat", shuffle: nil).first)
        for t in p.tracks {
            #expect(t.isDrum && t.output == .midi && t.midiChannel == 10)
            #expect(t.lane.stepCount == 4 * g.grid)
        }
        let kick = try #require(p.tracks.first { $0.name == "Kick" })
        // Takt 1 und 3 spielen denselben Groove-Takt.
        let bar1 = (0..<g.grid).map { kick.lane.steps[$0].isActive }
        let bar3 = (0..<g.grid).map { kick.lane.steps[2 * g.grid + $0].isActive }
        #expect(bar1 == bar3)
        let crash = try #require(p.tracks.first { $0.name == "Crash" })
        #expect(crash.lane.steps[0].isActive && crash.lane.steps[0].notes.contains(49))
        // Echte Dynamik: verschiedene Anschläge und Nudge.
        let all = p.tracks.flatMap { $0.lane.steps.prefix($0.lane.stepCount).filter(\.isActive) }
        #expect(Set(all.map(\.velocity)).count > 5 && all.contains { $0.nudge != 0 })
    }

    @Test func grooveVariantsDifferAndLimitsHold() throws {
        let a = try pattern(#"{"type":"groove","output":"midi","style":"rock","tempo":120,"variant":1}"#)
        let b = try pattern(#"{"type":"groove","output":"midi","style":"rock","tempo":120,"variant":2}"#)
        func shape(_ p: Pattern) -> [[Bool]] { p.tracks.map { t in t.lane.steps.prefix(t.lane.stepCount).map(\.isActive) } }
        #expect(shape(a) != shape(b))
        let only = try pattern(#"{"type":"groove","output":"midi","style":"rock","tempo":120,"parts":["Kick","Snare"]},"#
            + #"{"name":"Hat","type":"drums","output":"midi","steps":16,"note":42,"hits":"xxxx xxxx xxxx xxxx"}"#)
        #expect(only.tracks.map(\.name) == ["Kick", "Snare", "Hat"])
        func fails(_ tracks: String, meter: String = "4/4") -> [String] {
            let json = #"{"version":1,"tempo":90,"patterns":[{"timeSignature":""# + meter + #"","tracks":["# + tracks + #"]}]}"#
            if case .failure(let p) = RecipeCompiler.compile(Data(json.utf8), context: AssistantContext(), target: .newProject) { return p.lines }
            return []
        }
        #expect(fails(#"{"type":"groove","output":"midi","style":"polka"}"#).contains { $0.contains("polka") })
        #expect(fails(#"{"type":"groove","output":"midi","style":"funk","variant":999}"#).contains { $0.contains("variant") })
        #expect(fails(#"{"type":"groove","output":"midi","style":"funk","feel":"shuffle"}"#, meter: "7/8").contains { $0.contains("shuffle") })
        // Andere Taktarten: der Groove muss in der Taktart des Patterns vorliegen.
        let waltz = try #require(GrooveLibrary.all.first { $0.meter == "3/4" })
        let json = #"{"version":1,"tempo":120,"patterns":[{"timeSignature":"3/4","tracks":[{"type":"groove","output":"midi","style":""#
            + waltz.style + #"","tempo":"# + "\(waltz.bpm)" + #"}]}]}"#
        guard case .success(let c) = RecipeCompiler.compile(Data(json.utf8), context: AssistantContext(), target: .newProject) else {
            Issue.record("3/4-Groove abgelehnt"); return
        }
        #expect(c.patterns[0].tracks.allSatisfy { $0.lane.stepCount == 2 * waltz.grid && $0.lane.stepSixteenths == 1 })
        #expect(fails(#"{"type":"groove","output":"midi","style":"funk","bars":4}"#, meter: "13/8").contains { $0.contains("bars") })
        #expect(fails(#"{"type":"groove","output":"midi","style":"funk","bars":1,"fill":{}}"#).contains { $0.contains("fill") })
        #expect(fails(#"{"type":"groove","output":"midi","style":"funk"},{"name":"Kick","type":"drums","output":"midi","steps":4,"hits":"x..."}"#)
            .contains { $0.contains("two tracks called") })
    }

    /// Baukasten für krumme Takte (v1.20.328).
    @Test func defaultGroupings() {
        func g(_ n: Int, _ d: Int) -> [Int] { GrooveLibrary.groupSixteenths(TimeSignature(numerator: n, denominator: d)) }
        #expect(g(7, 8) == [4, 4, 6] && g(5, 8) == [6, 4] && g(9, 8) == [6, 6, 6] && g(6, 8) == [6, 6])
        #expect(g(11, 8) == [4, 4, 4, 4, 6] && g(5, 4) == [12, 8] && g(7, 4) == [12, 8, 8] && g(13, 16) == [2, 2, 2, 2, 2, 3])
        #expect(GrooveLibrary.groupSixteenths(TimeSignature(numerator: 7, denominator: 8, grouping: [3, 2, 2])) == [6, 4, 4])
    }

    @Test func oddMeterIsBuiltFromARealDrummer() throws {
        let json = #"{"version":1,"tempo":100,"patterns":[{"timeSignature":"7/8","grouping":"2+2+3","tracks":["#
            + #"{"type":"groove","output":"midi","style":"funk","tempo":100,"variant":1,"bars":4,"fill":{"variant":1},"crash":true}]}]}"#
        guard case .success(let c) = RecipeCompiler.compile(Data(json.utf8), context: AssistantContext(), target: .newProject) else {
            Issue.record("7/8 abgelehnt"); return
        }
        let p = try #require(c.patterns.first)
        let source = try #require(GrooveLibrary.candidates(style: "funk", kind: "beat", tempo: 100, cymbal: nil, shuffle: false).first)
        let bar1 = GrooveLibrary.bars(of: source)[0]
        for t in p.tracks {
            #expect(t.lane.stepCount == 56 && t.lane.stepSixteenths == 1)
            guard t.name != "Crash" else { continue }
            // Gruppenanfänge: Eins (0), Backbeat auf 2 (Quelle 4), Backbeat auf 4 (Quelle 12); der Schlag weitergespielt,
            // der nächste Schlag der Gruppe von der Drei (Quelle 8).
            for (out, src) in [(0, 0), (1, 1), (4, 4), (7, 7), (8, 12), (11, 15), (12, 8), (13, 9)] {
                #expect(t.lane.steps[out].isActive == (bar1[t.name]?[src] != nil), "\(t.name) Step \(out + 1)")
                if let h = bar1[t.name]?[src] {
                    #expect(t.lane.steps[out].velocity == h.velocity && t.lane.steps[out].nudge == Double(h.nudge) / 100)
                }
            }
        }
        let crash = try #require(p.tracks.first { $0.name == "Crash" })
        #expect(crash.lane.steps[0].isActive)
        // Fill: die letzten 14 Sechzehntel eines echten Fills im vierten Takt.
        let fill = try #require(GrooveLibrary.candidates(style: "funk", kind: "fill", tempo: 100, cymbal: nil, shuffle: false).first)
        let fillBar = GrooveLibrary.bars(of: fill).last ?? [:]
        for t in p.tracks where t.name != "Crash" {
            for i in 0..<14 {
                #expect(t.lane.steps[42 + i].isActive == (fillBar[t.name]?[i + 2] != nil), "Fill \(t.name) Step \(i + 1)")
            }
        }
    }

    /// Harmonie-Statistik aus Chart-Hits (v1.20.329).
    @Test func chartChainsLoadAndWalk() throws {
        let charts = PadChords.families.filter(\.charts)
        #expect(charts.map(\.id) == ["chartsMajor", "chartsVerse", "chartsChorus", "chartsBridge", "chartsMinor"])
        let major = try #require(ChordChain.chains["major-all"])
        #expect(major.chords.first == ChordSymbol(0, .maj), "die Eins ist der häufigste Akkord")
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<50 {
            let walk = major.walk(count: 8, using: &rng)
            #expect(walk.count == 8 && walk.allSatisfy(major.chords.contains))
            #expect(zip(walk, walk.dropFirst()).allSatisfy { $0 != $1 }, "gezählt werden nur Wechsel")
        }
        // Dur-Tonleiter: nur leitereigene Akkorde, die Kette bleibt eine Kette.
        let scale: Set<Int> = [0, 2, 4, 5, 7, 9, 11]
        let fitted = PadChords.fitted(try #require(charts.first), scale: scale)
        guard case .chain(let c) = fitted.shape else { Issue.record("keine Kette"); return }
        #expect(c.chords.count >= 3 && c.chords.allSatisfy { PadChords.fits($0, scale: scale) })
        #expect(c.walk(count: 16, using: &rng).allSatisfy { PadChords.fits($0, scale: scale) })
        // KI: Statistik in Bau- und Planungsanfrage.
        #expect(ChordChain.guideText.contains("Last chord before the chorus"))
        let plan = AssistantPlan.request(wish: "Pop", context: AssistantContext(), catalogSynths: [])
        #expect(AssistantGuide.text.contains("Harmony statistics of") && plan.contains("Harmony statistics of"))
    }

    /// Harmonie je Stil aus ChoCo (v1.20.330).
    @Test func styleChainsLoad() throws {
        let styles = PadChords.families.filter(\.styles)
        #expect(styles.count == 16 && styles.allSatisfy { $0.isCounted && !$0.charts })
        #expect(styles.contains { $0.id == "style-jazz-major" } && styles.contains { $0.id == "style-rock-minor" })
        let jazz = try #require(ChordChain.styleChains["jazz|major"])
        // Im Jazz folgt auf ii7 meist V7.
        let ii7 = try #require(jazz.chords.firstIndex(of: ChordSymbol(2, .min7)))
        let v7 = try #require(jazz.chords.firstIndex(of: ChordSymbol(7, .dom7)))
        #expect(jazz.next[ii7].max() == jazz.next[ii7][v7])
        #expect(ChordChain.guideText.contains("Harmony by style") && AssistantGuide.text.contains("### jazz, major"))
    }

    @Test func outOfRangeFeelIsRejected() {
        let json = #"{"version":1,"tempo":90,"patterns":[{"tracks":[{"name":"S","type":"drums","output":"midi","steps":4,"#
            + #""offsetMs":80,"humanizeMs":40,"hits":"x...","events":[{"step":1,"nudge":70}]}]}]}"#
        guard case .failure(let p) = RecipeCompiler.compile(Data(json.utf8), context: AssistantContext(), target: .newProject) else {
            Issue.record("angenommen"); return
        }
        #expect(p.lines.contains { $0.contains("offsetMs") })
        #expect(p.lines.contains { $0.contains("humanizeMs") })
        #expect(p.lines.contains { $0.contains("nudge") })
    }

    /// Die KI liest vorhandene Spuren mit denselben Werten, die sie schreiben kann — und daraus entsteht dieselbe Spur.
    @Test func exportShowsTheFeelAndCompilesBack() throws {
        let p = try pattern(#"{"name":"Snare","type":"drums","output":"midi","steps":16,"note":38,"velocity":118,"ghost":30,"#
            + #""offsetMs":14,"humanizeMs":3,"humanizeVelocity":8,"hits":"...g x..g .g.. X.g.","#
            + #""events":[{"step":4,"velocity":26,"nudge":15}]}"#)
        let t = try #require(p.tracks.first)
        let o = AssistantPatternExport.track(t, channelNames: [:])
        #expect(o["hits"] as? String == "...g x..g .g.. X.g.")
        #expect(o["velocity"] as? Int == 118 && o["ghost"] as? Int == 30)
        #expect(o["offsetMs"] as? Double == 14 && o["humanizeMs"] as? Double == 3 && o["humanizeVelocity"] as? Int == 8)
        let events = try #require(o["events"] as? [[String: Any]])
        #expect(events.contains { $0["step"] as? Int == 4 && $0["velocity"] as? Int == 26 && $0["nudge"] as? Int == 15 })
        // Zurück durch den Compiler: dieselben Steps.
        var back = o; back["type"] = "drums"
        let data = try JSONSerialization.data(withJSONObject: back)
        let again = try pattern(String(decoding: data, as: UTF8.self))
        let u = try #require(again.tracks.first)
        for i in 0..<16 {
            #expect(u.lane.steps[i].isActive == t.lane.steps[i].isActive && u.lane.steps[i].velocity == t.lane.steps[i].velocity
                    && u.lane.steps[i].nudge == t.lane.steps[i].nudge, "Step \(i + 1)")
        }
        #expect(u.timingOffset == t.timingOffset && u.humanize == t.humanize)
    }
}
