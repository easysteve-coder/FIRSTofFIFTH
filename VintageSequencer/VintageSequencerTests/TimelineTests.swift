import Testing
import Foundation
@testable import VintageSequencer

// Lineare Basis, Etappe L1 (v1.20.335): Der aus dem Song abgeleitete Zeitstrahl, zeitbasiert aufgelöst, ergibt genau
// das, was die Wiedergabe heute aus den Szenen spielt — Quelle, Vorlauf, Weiterlauf, Clips, Takte, Tempo.

private struct Mix {
    var s: UInt64
    mutating func next() -> UInt64 {
        s &+= 0x9E37_79B9_7F4A_7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func int(_ r: ClosedRange<Int>) -> Int { r.lowerBound + Int(next() % UInt64(r.count)) }
    mutating func chance(_ p: Double) -> Bool { Double(next() % 10_000) / 10_000 < p }
}

/// Vergleicht Plan und heutige Ableitung; liefert die erste Abweichung (nil = gleich).
func timelineMismatch(song: Song, patterns: [Pattern]) -> String? {
    let layout = ArrangementLayout.build(song: song, patterns: patterns, fallbackPattern: 0)
    let tl = Timeline(song: song, patterns: patterns)
    let plan = TimelinePlan(tl, patterns: patterns)
    guard tl.totalPulses == layout.totalPulses, tl.totalBars == layout.totalBars else { return "Länge" }
    for b in 0...(layout.totalBars + 3) where tl.pulse(ofBar: b) != layout.pulse(ofBar: b) { return "Takt \(b)" }
    var p = 0.0
    while p < Double(layout.totalPulses + 200) {
        if tl.bar(atPulse: p) != layout.bar(atPulse: p) { return "Takt an Puls \(p)" }
        p += 7.5
    }
    guard layout.totalPulses > 0 else { return plan.segments.isEmpty ? nil : "leer" }
    guard plan.segments.count == layout.sections.count else {
        return "Teilstücke \(plan.segments.count) statt \(layout.sections.count)"
    }
    for (i, sec) in layout.sections.enumerated() {
        let seg = plan.segments[i]
        guard seg.start == sec.startPulse, seg.end == sec.startPulse + sec.pulses else { return "Grenzen \(i)" }
        let tempo = song.tempo(at: i)
        if (tl.bpm(atPulse: sec.startPulse) ?? 0) != tempo { return "Tempo \(i)" }
        struct K: Hashable { let pattern: Int; let track: UUID; let lead: Int }
        let old = Dictionary(layout.cells[i].map { ($0.row, K(pattern: $0.pattern, track: $0.trackID, lead: $0.lead)) },
                             uniquingKeysWith: { a, _ in a })
        let new = Dictionary(seg.cells.map { ($0.row, K(pattern: $0.pattern, track: $0.trackID, lead: $0.lead)) },
                             uniquingKeysWith: { a, _ in a })
        if old != new {
            let d = Set(old.keys).symmetricDifference(new.keys)
            let diff = old.keys.filter { new[$0] != nil && new[$0] != old[$0] }.map { "\(old[$0]!) vs \(new[$0]!)" }
            return "Zellen \(i): nur einseitig \(d.count), verschieden \(diff)"
        }
        // Weiterlauf wie `SequencerEngine` beim Bau des Abschnitts: gleiche Taktart des Vorgängers, Spur dort klingend.
        func meter(_ k: Int) -> TimeSignature? {          // wie die Engine seit L2a: Taktart des Abschnitts
            let pat = layout.sections[k].pattern
            return patterns.indices.contains(pat) ? layout.sections[k].meter : nil
        }
        for prev in [nil, i - 1, layout.sections.count - 1, (i + 2) % layout.sections.count] as [Int?] {
            let pv = prev.flatMap { layout.sections.indices.contains($0) ? $0 : nil }
            let same = pv.map { meter($0) != nil && meter($0) == meter(i) } ?? false
            let before = same ? Set(layout.cells[pv!].map(\.trackID)) : []
            let want = Dictionary(layout.cells[i].map { ($0.row, before.contains($0.trackID)) }, uniquingKeysWith: { a, _ in a })
            let got = Dictionary(plan.cells(i, after: pv).map { ($0.row, $0.continues) }, uniquingKeysWith: { a, _ in a })
            // Abschnitte mit ungültigem Pattern spielt die Engine nicht (kein Abschnitt); dort zählt der Vergleich nicht.
            if meter(i) != nil, want != got { return "Weiterlauf \(i) nach \(String(describing: pv))" }
        }
    }
    struct C: Hashable { let row: UUID; let pattern: Int; let track: UUID; let start: Int; let len: Int
                         let phase: ClipPhase; let origin: Int }
    let oldClips = layout.clips.map { C(row: $0.row, pattern: $0.pattern, track: $0.trackID, start: $0.startPulse,
                                        len: $0.pulses, phase: $0.phase, origin: $0.phaseOrigin) }
    let newClips = plan.runs.map { C(row: $0.row, pattern: $0.pattern, track: $0.trackID, start: $0.start,
                                     len: $0.end - $0.start, phase: $0.phase, origin: $0.phaseOrigin) }
    if Set(oldClips) != Set(newClips) || oldClips.count != newClips.count { return "Clips" }
    // Zeilen: jede klingende Zeile; ein doppelter Szeneneintrag (nur der erste gilt) legt in der Anzeige heute noch eine
    // stumme Zeile an, der Plan nicht.
    let sounding = Set(layout.cells.flatMap { $0.map(\.row) })
    if !sounding.isSubset(of: Set(plan.rows)) || !Set(plan.rows).isSubset(of: Set(layout.rows.map(\.id))) { return "Zeilen" }
    return nil
}

struct TimelineTests {

    private static let meters = [TimeSignature.common, TimeSignature(numerator: 7, denominator: 8),
                                 TimeSignature(numerator: 3, denominator: 4), TimeSignature(numerator: 5, denominator: 4)]

    private func randomCase(_ seed: UInt64) -> (Song, [Pattern]) {
        var r = Mix(s: seed)
        let patterns = Pattern.defaultSlots()
        var extraRows: [UUID] = []
        for k in 0..<6 {
            let p = patterns[k]
            p.timeSignature = Self.meters[r.int(0...3)]
            for t in p.tracks { t.lane.stepCount = r.int(3...16) }
            if r.chance(0.3) { p.tracks.removeLast() }
            if r.chance(0.3) {
                let t = TrackData(name: "Extra \(k)", stepCount: r.int(2...9), midiChannel: 1, colorIndex: k)
                p.tracks.append(t)
                extraRows.append(t.row)
            }
        }
        let rows = patterns[0].tracks.map(\.row) + extraRows
        var scenes: [SongScene] = []
        for _ in 0..<r.int(1...8) {
            var cells: [SongRowCell] = []
            for row in rows where r.chance(0.25) {
                let phases: [ClipPhase?] = [nil, .clip, .resume, .continuous]
                cells.append(SongRowCell(row: row, pattern: r.int(-1...5), phase: phases[r.int(0...3)]))
            }
            let pattern = r.chance(0.05) ? 30 : r.int(0...5)
            scenes.append(SongScene(pattern: pattern, bars: r.int(1...3), rows: cells,
                                    bpm: r.chance(0.3) ? Double(r.int(60...180)) : nil))
        }
        var song = Song(scenes: scenes, enabled: true, loops: r.chance(0.5))
        song.phase = [ClipPhase.clip, .resume, .continuous][r.int(0...2)]
        return (song, patterns)
    }

    @Test func thousandRandomSongsResolveLikeTheScenes() {
        for seed in 0..<1_000 as Range<UInt64> {
            let (song, patterns) = randomCase(seed)
            let m = timelineMismatch(song: song, patterns: patterns)
            #expect(m == nil, "Seed \(seed): \(m ?? "")")
            if m != nil { return }
        }
    }

    /// L2a: Laufplanung aus den Abschnittslängen der Zeitkarte plant genau wie aus Takten × Taktlänge der Patterns,
    /// mit und ohne Cycle, ab jeder Szene.
    @Test func plannerWithSectionLengthsPlansLikeBefore() {
        for seed in 0..<400 as Range<UInt64> {
            var (song, patterns) = randomCase(seed)
            song.clamp(patternCount: patterns.count)
            let layout = ArrangementLayout.build(song: song, patterns: patterns, fallbackPattern: 0)
            var r = Mix(s: seed &* 31)
            if r.chance(0.4), layout.totalBars > 1 {
                let a = r.int(0...(layout.totalBars - 1)), b = r.int((a + 1)...layout.totalBars)
                song.cycle = SongCycle(startBar: a, endBar: b, enabled: true)
            }
            let ppb: (Int) -> Int = { patterns.indices.contains($0) ? patterns[$0].timeSignature.pulsesPerBar : Song.pulsesPerBar }
            // Unabhängige Referenz (Codex R76-02): Szenenanfänge und Lauflängen nach der alten Formel.
            var acc = 0, oldStarts: [Int] = []
            for sc in song.scenes { oldStarts.append(acc); acc += sc.bars * ppb(sc.pattern) }
            #expect(layout.sceneStarts == oldStarts && layout.totalPulses == acc, "Seed \(seed): Anfänge")
            for start in song.scenes.indices {
                let run = song.run(from: start, playing: song.scenes[start].pattern)
                #expect(SongPlanner.runPulses(song, from: start, then: run.then,
                                              scenePulses: { layout.sections[$0].pulses })
                        == run.bars * ppb(song.scenes[start].pattern), "Seed \(seed): Lauf ab \(start)")
            }
            for start in song.scenes.indices {
                let playing = song.scenes[start].pattern
                var a = SongPlanner(), b = SongPlanner()
                a.beginRun(scene: start, pulse: 0); b.beginRun(scene: start, pulse: 0)
                let cycle = layout.cyclePulses(song.cycle)
                _ = a.schedule(song: song, playing: playing, patternCount: patterns.count, maxDistinct: 16,
                               pulsesPerBar: ppb, cycle: cycle, sceneStarts: layout.sceneStarts)
                _ = b.schedule(song: song, playing: playing, patternCount: patterns.count, maxDistinct: 16,
                               pulsesPerBar: ppb, scenePulses: { layout.sections[$0].pulses },
                               cycle: cycle, sceneStarts: layout.sceneStarts)
                #expect(a.plan == b.plan && a.plan.map(\.sequential) == b.plan.map(\.sequential)
                        && a.stopAtPulse == b.stopAtPulse && a.planEndPulse == b.planEndPulse,
                        "Seed \(seed) ab Szene \(start)")
                if a.plan != b.plan { return }
            }
        }
    }

    /// R76-01: Song im Lauf geändert, die Startszene spielt nicht mehr das klingende Pattern: ihr Lauf endet im Raster
    /// des klingenden Patterns (wie bisher), nicht nach der Länge der neuen Szene.
    @Test func staleRunEndsInTheGridOfThePlayingPattern() {
        let patterns = Pattern.defaultSlots()
        patterns[1].timeSignature = TimeSignature(numerator: 3, denominator: 4)
        let song = Song(scenes: [SongScene(pattern: 1, bars: 1)], enabled: true, loops: false)   // A gelöscht, B rückt vor
        let layout = ArrangementLayout.build(song: song, patterns: patterns, fallbackPattern: 0)
        var p = SongPlanner()
        p.beginRun(scene: 0, pulse: 0)
        _ = p.schedule(song: song, playing: 0, patternCount: 16, maxDistinct: 16,
                       pulsesPerBar: { patterns[$0].timeSignature.pulsesPerBar },
                       scenePulses: { layout.sections[$0].pulses }, sceneStarts: layout.sceneStarts)
        #expect(p.stopAtPulse == 96)
    }

    // MARK: Eigene Taktart je Abschnitt (L2b, v1.20.337)

    @Test func sceneMeterSetsTheSectionTimeButNotTheGrid() throws {
        let patterns = Pattern.defaultSlots()
        var song = Song(scenes: [SongScene(pattern: 0, bars: 2, meter: TimeSignature(numerator: 7, denominator: 8)),
                                 SongScene(pattern: 0, bars: 1)], enabled: true, loops: true)
        song.phase = .clip
        let layout = ArrangementLayout.build(song: song, patterns: patterns, fallbackPattern: 0)
        #expect(layout.sections.map(\.pulses) == [168, 96])
        #expect(layout.sections[0].meter == TimeSignature(numerator: 7, denominator: 8))
        #expect(layout.pulse(ofBar: 2) == 168 && layout.bar(atPulse: 170) == 2)
        // Kein Verschmelzen gleicher Patterns mit verschiedener Taktart.
        #expect(song.run(from: 0, playing: 0).then == .scene(1))
        // Datei: optionaler Schlüssel `meter`.
        let data = try JSONEncoder().encode(song)
        #expect(String(data: data, encoding: .utf8)?.contains("\"meter\":\"7\\/8\"") == true)
        let back = try JSONDecoder().decode(Song.self, from: data)
        #expect(back.scenes.map(\.meter) == song.scenes.map(\.meter))
        #expect(timelineMismatch(song: song, patterns: patterns) == nil)
    }

    @Test func emptySongHasNoSegments() {
        let patterns = Pattern.defaultSlots()
        #expect(timelineMismatch(song: Song(), patterns: patterns) == nil)
        #expect(TimelinePlan(Timeline(song: Song(), patterns: patterns), patterns: patterns).segments.isEmpty)
    }

    /// Fortsetzen über einen Quellenwechsel: der Zyklus zählt ab dem Beginn der lückenlosen Belegung.
    @Test func resumeCountsFromTheStartOfTheChain() {
        let patterns = Pattern.defaultSlots()
        let row = patterns[0].tracks[0].row
        let song = Song(scenes: [SongScene(pattern: 0, bars: 1, rows: [SongRowCell(row: row, pattern: -1, phase: nil)]),
                                 SongScene(pattern: 0, bars: 1),
                                 SongScene(pattern: 1, bars: 1, rows: [SongRowCell(row: row, pattern: 1, phase: .resume)])],
                        enabled: true)
        let plan = TimelinePlan(Timeline(song: song, patterns: patterns), patterns: patterns)
        #expect(plan.segments[2].cells.first { $0.row == row }?.lead == 96)
        #expect(timelineMismatch(song: song, patterns: patterns) == nil)
    }

    /// Echte Projekte auf diesem Rechner (falls vorhanden): gleiche Auflösung.
    @Test func realProjectsResolveLikeTheScenes() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var files: [URL] = []
        // Nur die FoF-Ordner (der ganze Dokumente-Ordner dauerte Minuten).
        let docs = (try? FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent("Documents").path)) ?? []
        for dir in docs.filter({ $0.hasPrefix("FIRSTofFIFTH") || $0.hasPrefix("FoF") }).map({ "Documents/" + $0 }) {
            guard let e = FileManager.default.enumerator(at: home.appendingPathComponent(dir),
                                                         includingPropertiesForKeys: nil,
                                                         options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let u as URL in e where u.pathExtension == "fof" { files.append(u) }
        }
        var checked = 0
        defer { #expect(files.isEmpty || checked > 0, "kein Projekt geprüft (Codex)") }
        for u in files {
            guard let data = try? Data(contentsOf: u), case .success(.modern(let f)) = PresetManager().decode(data),
                  let song = f.song else { continue }
            checked += 1
            Pattern.assignMissingRows(f.patterns, all: false)
            let m = timelineMismatch(song: song, patterns: f.patterns)
            #expect(m == nil, "\(u.lastPathComponent): \(m ?? "")")
        }
    }
}
