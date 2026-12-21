import Testing
import Foundation
@testable import VintageSequencer

// Zeitachse Z2a-1 (v1.20.392): Arrangement als Modell im Speicher. Ein umgewandeltes Altprojekt ohne Zeilenabweichungen
// ergibt denselben Plan wie heute (Quelle, Vorlauf, Weiterlauf, Clips, Tempo); neue Clips folgen den Z2-Regeln.

private struct Rand {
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

struct ArrangementModelTests {

    private static let meters = [TimeSignature.common, TimeSignature(numerator: 7, denominator: 8),
                                 TimeSignature(numerator: 3, denominator: 4), TimeSignature(numerator: 5, denominator: 4)]

    /// Altprojekt ohne Zeilenabweichungen, mit eigenen Abschnittstaktarten, Tempi, ungültigen Patterns.
    private func randomCase(_ seed: UInt64) -> (Song, [Pattern]) {
        var r = Rand(s: seed)
        let patterns = Pattern.defaultSlots()
        for k in 0..<6 {
            let p = patterns[k]
            p.timeSignature = Self.meters[r.int(0...3)]
            for t in p.tracks { t.lane.stepCount = r.int(3...16) }
            if r.chance(0.3) { p.tracks.removeLast() }
            if r.chance(0.3) { p.tracks.append(TrackData(name: "X\(k)", stepCount: r.int(2...9), midiChannel: 1, colorIndex: k)) }
        }
        var scenes: [SongScene] = []
        for _ in 0..<r.int(1...8) {
            // Häufig dasselbe Pattern hintereinander (verbundene Altgrenzen).
            let pattern = r.chance(0.05) ? 30 : (r.chance(0.4) ? scenes.last?.pattern ?? 0 : r.int(0...5))
            scenes.append(SongScene(pattern: pattern, bars: r.int(1...3),
                                    bpm: r.chance(0.3) ? Double(r.int(60...180)) : nil,
                                    meter: r.chance(0.25) ? Self.meters[r.int(0...3)] : nil))
        }
        var song = Song(scenes: scenes, enabled: true, loops: r.chance(0.5))
        song.phase = [ClipPhase.clip, .resume, .continuous][r.int(0...2)]
        return (song, patterns)
    }

    private func mismatch(_ song: Song, _ patterns: [Pattern]) -> String? {
        let old = TimelinePlan(Timeline(song: song, patterns: patterns), patterns: patterns)
        let (a, report) = ArrangementModel.migrate(song: song, patterns: patterns, projectMeter: .common, playedBars: 0) { i, _ in "\(i)" }
        guard report.rowLosses.isEmpty else { return "Verlust ohne Abweichung" }
        let oldTL = Timeline(song: song, patterns: patterns)
        let newTL = a.timeline(patterns: patterns, contentBars: report.invalidScenes.isEmpty ? 0 : oldTL.totalBars)
        guard oldTL.totalPulses == newTL.totalPulses, oldTL.totalBars == newTL.totalBars else { return "Länge" }
        for b in 0...(oldTL.totalBars + 2) where oldTL.pulse(ofBar: b) != newTL.pulse(ofBar: b) { return "Takt \(b)" }
        let new = TimelinePlan(newTL, patterns: patterns)
        // Aufeinanderfolgende Lücken (ungültige Altabschnitte) sind neu ein Teilstück; sonst gleiche Grenzen.
        func newIndex(_ k: Int) -> Int? { new.segments.firstIndex { $0.start <= old.segments[k].start && old.segments[k].start < $0.end } }
        struct K: Hashable { let row: UUID; let track: UUID; let lead: Int; let cont: Bool; let raster: TimeSignature }
        for k in old.segments.indices {
            let o = old.segments[k]
            guard let nk = newIndex(k) else { return "fehlt \(k)" }
            let n = new.segments[nk]
            if !o.playable { if !n.cells.isEmpty { return "still \(k)" }; continue }
            guard o.start == n.start, o.end == n.end, o.meter == n.meter else { return "Grenzen \(k)" }
            if oldTL.bpm(atPulse: o.start) != newTL.bpm(atPulse: n.start) { return "Tempo \(k)" }
            for prev in [nil, k - 1, old.segments.count - 1] as [Int?] {
                let pv = prev.flatMap { old.segments.indices.contains($0) ? $0 : nil }
                let a = Set(old.cells(k, after: pv).map { K(row: $0.row, track: $0.trackID, lead: $0.lead, cont: $0.continues, raster: $0.raster) })
                let b = Set(new.cells(nk, after: pv.flatMap(newIndex)).map { K(row: $0.row, track: $0.trackID, lead: $0.lead, cont: $0.continues, raster: $0.raster) })
                if a != b { return "Zellen \(k) nach \(String(describing: pv))" }
                // Ausdrückliche Eintrittsart: Start neu; direkter Lauf wie nach dem Vorgänger.
                if new.cells(nk, entry: .start, previous: nil).contains(where: \.continues) { return "Start \(k)" }
                if let pv, pv == k - 1, nk > 0 {
                    let c = Set(new.cells(nk, entry: .sequential, previous: nil).map { K(row: $0.row, track: $0.trackID, lead: $0.lead, cont: $0.continues, raster: $0.raster) })
                    if new.segments[nk - 1].start == old.segments[pv].start, c != a { return "Lauf \(k)" }
                }
            }
        }
        struct C: Hashable { let row: UUID; let track: UUID; let start: Int; let end: Int; let phase: ClipPhase; let origin: Int }
        let oc = Set(old.runs.map { C(row: $0.row, track: $0.trackID, start: $0.start, end: $0.end, phase: $0.phase, origin: $0.phaseOrigin) })
        let nc = Set(new.runs.map { C(row: $0.row, track: $0.trackID, start: $0.start, end: $0.end, phase: $0.phase, origin: $0.phaseOrigin) })
        return oc == nc && old.runs.count == new.runs.count ? nil : "Clips"
    }

    @Test func migratedSongsResolveLikeBefore() {
        for seed in 0..<1_000 as Range<UInt64> {
            let (song, patterns) = randomCase(seed)
            let m = mismatch(song, patterns)
            #expect(m == nil, "Seed \(seed): \(m ?? "")")
            if m != nil { return }
        }
    }

    @Test func migratedModelsAreValidAndRoundTrip() throws {
        for seed in 0..<200 as Range<UInt64> {
            let (song, patterns) = randomCase(seed)
            let (a, _) = ArrangementModel.migrate(song: song, patterns: patterns, projectMeter: .common, playedBars: 0) { i, _ in "M\(i)" }
            try a.validate(patternCount: patterns.count)
            let back = try JSONDecoder().decode(ArrangementModel.self, from: JSONEncoder().encode(a))
            #expect(back == a)
        }
    }

    /// Zwei vom Nutzer gelegte A-Clips sind zwei Eintritte; ein verbundener Clip läuft weiter.
    @Test func twoClipsOfOnePatternRestartUnlessJoined() {
        let patterns = Pattern.defaultSlots()
        for t in patterns[0].tracks { t.lane.stepCount = 3 }           // 72 Pulse je Durchgang
        var a = ArrangementModel()
        a.clips = [ArrangementClip(startBar: 0, bars: 1, pattern: 0), ArrangementClip(startBar: 1, bars: 1, pattern: 0)]
        var plan = TimelinePlan(a.timeline(patterns: patterns), patterns: patterns)
        #expect(plan.runs.count == patterns[0].tracks.count * 2)
        #expect(plan.cells(1, after: 0).allSatisfy { !$0.continues && $0.lead == 0 })
        a.clips[1].joinsPrevious = true
        plan = TimelinePlan(a.timeline(patterns: patterns), patterns: patterns)
        #expect(plan.runs.count == patterns[0].tracks.count)
        #expect(plan.cells(1, after: 0).allSatisfy { $0.continues && $0.lead == 96 })
        // Ein Sprung (Locate, Cycle) ist immer ein Einstieg.
        #expect(plan.cells(1, after: nil).allSatisfy { !$0.continues })
    }

    /// Ein verbundener Clip läuft auch über einen Taktartpunkt weiter (technische Teilung).
    @Test func joinedClipContinuesAcrossAMeterPoint() {
        let patterns = Pattern.defaultSlots()
        var a = ArrangementModel()
        a.meters = [MeterPoint(bar: 0, meter: .common), MeterPoint(bar: 1, meter: TimeSignature(numerator: 3, denominator: 4))]
        a.clips = [ArrangementClip(startBar: 0, bars: 1, pattern: 0),
                   ArrangementClip(startBar: 1, bars: 1, pattern: 0, joinsPrevious: true)]
        let plan = TimelinePlan(a.timeline(patterns: patterns), patterns: patterns)
        #expect(plan.segments.map(\.end) == [96, 168])
        #expect(plan.cells(1, after: 0).allSatisfy { $0.continues && $0.lead == 96 && $0.raster == .common })
    }

    /// Lücken schweigen und trennen; Clips im Raster ihres Patterns.
    @Test func gapsAreSilentAndBreakTheChain() {
        let patterns = Pattern.defaultSlots()
        var a = ArrangementModel()
        a.phase = .resume
        a.clips = [ArrangementClip(startBar: 0, bars: 1, pattern: 0), ArrangementClip(startBar: 2, bars: 1, pattern: 0)]
        let plan = TimelinePlan(a.timeline(patterns: patterns), patterns: patterns)
        #expect(plan.segments.count == 3 && plan.segments[1].cells.isEmpty)
        #expect(plan.cells(2, after: 1).allSatisfy { !$0.continues && $0.lead == 0 })
    }

    @Test func migrationReportsRowOverridesOnly() {
        let patterns = Pattern.defaultSlots()
        let rows = patterns[0].tracks.map(\.row)
        let song = Song(scenes: [
            SongScene(pattern: 0, bars: 1, rows: [SongRowCell(row: rows[0], pattern: 0)]),     // gleiche Füllung
            SongScene(pattern: 0, bars: 1, rows: [SongRowCell(row: rows[1], pattern: 1)]),     // andere Quelle
            SongScene(pattern: 0, bars: 1, rows: [SongRowCell(row: rows[2], pattern: -1)]),    // schweigt
        ], enabled: true, loops: false)
        let (_, report) = ArrangementModel.migrate(song: song, patterns: patterns, projectMeter: .common, playedBars: 0) { i, _ in "\(i)" }
        #expect(report.rowLosses == [.init(scene: 1, row: rows[1]), .init(scene: 2, row: rows[2])])
    }

    /// Alte Endlosschleife → Schleife über das ganze Stück, getrennt vom Cycle, der unverändert bleibt (Codex 116-6).
    @Test func loopingSongKeepsLoopAndCycleApart() {
        let patterns = Pattern.defaultSlots()
        var song = Song(scenes: [SongScene(pattern: 0, bars: 2), SongScene(pattern: 1, bars: 1)], enabled: true, loops: true)
        var (a, report) = ArrangementModel.migrate(song: song, patterns: patterns, projectMeter: .common, playedBars: 5) { _, s in "\(s.pattern)" }
        // A → B an der Naht ist ein Wechsel: kein Weiterlauf.
        #expect(a.loopsWholePiece && a.cycle == nil && !a.cycleContinuesAtSeam && report.isLossless)
        #expect(a.markers.map(\.bar) == [0, 2] && a.clips.map(\.startBar) == [0, 2])
        song.cycle = SongCycle(startBar: 1, endBar: 2, enabled: false)
        (a, report) = ArrangementModel.migrate(song: song, patterns: patterns, projectMeter: .common, playedBars: 0) { _, _ in "" }
        #expect(a.cycle == song.cycle && a.loopsWholePiece && report.isLossless)
        song.cycle?.enabled = true
        (a, report) = ArrangementModel.migrate(song: song, patterns: patterns, projectMeter: .common, playedBars: 0) { _, _ in "" }
        #expect(a.cycle == SongCycle(startBar: 1, endBar: 2, enabled: true) && a.loopsWholePiece && report.isLossless)
        song.loops = false
        (a, _) = ArrangementModel.migrate(song: song, patterns: patterns, projectMeter: .common, playedBars: 0) { _, _ in "" }
        #expect(!a.loopsWholePiece)
    }

    /// Codex 113-1: die Naht läuft nur weiter, wo die Wiedergabe heute verschmilzt (Taktartangabe nil gegen 4/4, Tempo).
    @Test func seamContinuesOnlyWhereTheOldRunMerged() {
        let patterns = Pattern.defaultSlots()
        func seam(_ s: [SongScene]) -> Bool {
            ArrangementModel.migrate(song: Song(scenes: s, enabled: true, loops: true), patterns: patterns,
                                     projectMeter: .common, playedBars: 0) { _, _ in "" }.0.cycleContinuesAtSeam
        }
        #expect(seam([SongScene(pattern: 0, bars: 1), SongScene(pattern: 0, bars: 1)]))
        #expect(!seam([SongScene(pattern: 0, bars: 1), SongScene(pattern: 0, bars: 1, meter: .common)]))
        // Tempo entscheidet die Sitzung (Codex 114-1): baulich verschmilzt die Naht, die Sitzung vergleicht die Tempi.
        #expect(seam([SongScene(pattern: 0, bars: 1, bpm: 100), SongScene(pattern: 0, bars: 1, bpm: 140)]))
        #expect(seam([SongScene(pattern: 0, bars: 1), SongScene(pattern: 0, bars: 1, bpm: 120)]))
        #expect(!seam([SongScene(pattern: 0, bars: 1), SongScene(pattern: 1, bars: 1)]))
    }

    /// Codex 114-2/116-6: Nachlauf hinter den Szenen trennt die Naht; ein Cycle im Nachlauf bleibt.
    @Test func tailSeparatesTheSeam() {
        let patterns = Pattern.defaultSlots()
        let one = Song(scenes: [SongScene(pattern: 0, bars: 1)], enabled: true, loops: true,
                       cycle: SongCycle(startBar: 1, endBar: 2, enabled: true))
        let (b, rb) = ArrangementModel.migrate(song: one, patterns: patterns, projectMeter: .common, playedBars: 3) { _, _ in "" }
        #expect(b.cycle == one.cycle && b.loopsWholePiece && rb.isLossless && !b.cycleContinuesAtSeam)
        let (c, _) = ArrangementModel.migrate(song: Song(scenes: [SongScene(pattern: 0, bars: 1)], enabled: true, loops: true),
                                              patterns: patterns, projectMeter: .common, playedBars: 1) { _, _ in "" }
        #expect(c.cycleContinuesAtSeam)
    }

    /// Codex 113-3/5: ein Clip läuft über einen inneren Taktart- oder Tempopunkt weiter; der Tempopunkt ist eine Grenze.
    @Test func singleClipContinuesAcrossInnerPoints() {
        let patterns = Pattern.defaultSlots()
        for t in patterns[0].tracks { t.lane.stepCount = 3 }
        var a = ArrangementModel()
        a.meters = [MeterPoint(bar: 0, meter: .common), MeterPoint(bar: 1, meter: TimeSignature(numerator: 3, denominator: 4))]
        a.tempi = [TempoPoint(pulse: 0, bpm: 100), TempoPoint(pulse: 168, bpm: 140)]
        a.clips = [ArrangementClip(startBar: 0, bars: 3, pattern: 0)]
        let plan = TimelinePlan(a.timeline(patterns: patterns), patterns: patterns)
        #expect(plan.segments.map(\.end) == [96, 168, 240])
        #expect(plan.runs.count == patterns[0].tracks.count)
        #expect(plan.cells(1, entry: .sequential, previous: nil).allSatisfy { $0.continues && $0.lead == 96 })
        #expect(plan.cells(2, entry: .sequential, previous: nil).allSatisfy { $0.continues && $0.lead == 168 })
        #expect(plan.cells(2, entry: .start, previous: nil).allSatisfy { !$0.continues })
        // Codex 114-3: Tempopunkt nur, wo der Takt auch rückwärts darstellbar ist.
        var big = ArrangementModel()
        big.tempi = [TempoPoint(pulse: 2_147_483_712, bpm: 120)]
        #expect(big.pulse(ofBar: 22_369_622) == nil && !big.isBarStart(2_147_483_712))
        #expect(throws: ArrangementModel.Invalid.self) { try big.validate(patternCount: 16) }
        #expect(plan.segments.allSatisfy { $0.clip == a.clips[0].id })
    }

    /// Codex 113-5: Benutzer-Cycle steigt an der Naht neu ein, umgewandelte Endlosschleife läuft weiter.
    @Test func cycleSeamEntryFollowsTheOrigin() {
        let patterns = Pattern.defaultSlots()
        var a = ArrangementModel()
        a.clips = [ArrangementClip(startBar: 0, bars: 1, pattern: 0)]
        a.cycle = SongCycle(startBar: 0, endBar: 1, enabled: true)
        var plan = TimelinePlan(a.timeline(patterns: patterns), patterns: patterns)
        #expect(plan.cells(0, entry: .cycleSeam(sameTempo: true), previous: 0).allSatisfy { !$0.continues })
        a.cycleContinuesAtSeam = true
        plan = TimelinePlan(a.timeline(patterns: patterns), patterns: patterns)
        #expect(plan.cells(0, entry: .cycleSeam(sameTempo: true), previous: 0).allSatisfy { $0.continues })
        #expect(plan.cells(0, entry: .cycleSeam(sameTempo: false), previous: 0).allSatisfy { !$0.continues })
    }

    /// Codex 113-4: rein lineares Altprojekt behält die Projekttaktart.
    @Test func linearOnlyProjectKeepsTheProjectMeter() {
        let m = TimeSignature(numerator: 3, denominator: 4)
        let (a, r) = ArrangementModel.migrate(song: Song(enabled: true), patterns: Pattern.defaultSlots(), projectMeter: m,
                                              playedBars: 2) { _, _ in "" }
        #expect(a.meters == [MeterPoint(bar: 0, meter: m)] && a.cycle == nil && r.isLossless)
        #expect(a.timeline(patterns: [], contentBars: 2).totalPulses == 144)
    }

    /// Codex 113-6: Gruppierung übersteht die Datei, ungültige Taktart wird abgelehnt statt repariert.
    @Test func meterPointsKeepGroupingAndRejectInvalid() throws {
        let p = MeterPoint(bar: 2, meter: TimeSignature(numerator: 7, denominator: 8, grouping: [3, 4]))
        #expect(try JSONDecoder().decode(MeterPoint.self, from: JSONEncoder().encode(p)) == p)
        let bad = Data(#"{"bar":0,"num":0,"den":4}"#.utf8)
        #expect(throws: (any Error).self) { try JSONDecoder().decode(MeterPoint.self, from: bad) }
    }

    // MARK: Z2a-2a · Plan auf Main gegen die heutige Wiedergabefassung

    /// Erste Abweichung zwischen `LivePlan.derive` und `playSong`/`ArrangementLayout` (nil = gleich).
    private func liveMismatch(_ song: Song, _ patterns: [Pattern], contentEnd: Double, meter: TimeSignature) -> String? {
        let time = Timeline(song: song, patterns: patterns)
        let played = song.withTail(contentEnd: contentEnd, scenesEnd: time.totalPulses, meter: time.meters.last?.meter ?? meter)
        let layout = ArrangementLayout.build(song: played, patterns: patterns, fallbackPattern: 0)
        guard case .native(let live) = LivePlan.derive(song: song, patterns: patterns, contentEnd: contentEnd,
                                                       projectMeter: meter) else { return "nicht nativ" }
        guard live.totalPulses == layout.totalPulses, live.totalBars == layout.totalBars else {
            return "Länge \(live.totalPulses)/\(layout.totalPulses)"
        }
        for b in 0...(layout.totalBars + 2) where live.timeline.pulse(ofBar: b) != layout.pulse(ofBar: b) { return "Takt \(b)" }
        // Cycle wie heute; Endlosschleife getrennt.
        if live.cycle != layout.cyclePulses(played.cycle) { return "Cycle" }
        if live.model.loopsWholePiece != (played.loops && !song.scenes.isEmpty) { return "Endlosschleife" }
        for (i, sec) in layout.sections.enumerated() {
            guard let (k, off) = live.position(atPulse: sec.startPulse), off == 0 else { return "Anfang \(i)" }
            let iv = live.intervals[k]
            guard iv.end == sec.startPulse + sec.pulses, iv.meter == sec.meter else { return "Strecke \(i)" }
            guard iv.base == (played.scenes[i].isSilent ? -1 : sec.pattern) else { return "Basis \(i)" }
            let t = played.tempo(at: i)
            if iv.bpm != (t == 0 ? nil : t) { return "Tempo \(i)" }
            if !played.scenes[i].isSilent, iv.legacyScene != i { return "Szene \(i)" }
            let old = layout.cells[i].map { "\($0.trackID)/\($0.lead)" }
            let new = live.plan.segments[k].cells.map { "\($0.trackID)/\($0.lead)" }
            if Set(old) != Set(new) { return "Zellen \(i)" }
            if old != new { return "Reihenfolge \(i)" }
            // Weiterlauf im direkten Lauf wie die Engine: gleiche Taktart des Vorgängers, Spur dort klingend.
            if i > 0 {
                let p = layout.sections[i - 1]
                let before = p.meter == sec.meter && !played.scenes[i - 1].isSilent ? Set(layout.cells[i - 1].map(\.trackID)) : []
                let want = Set(layout.cells[i].filter { before.contains($0.trackID) }.map(\.trackID))
                let got = Set(live.plan.cells(k, entry: .sequential, previous: nil).filter(\.continues).map(\.trackID))
                if want != got { return "Weiterlauf \(i)" }
            }
        }
        return nil
    }

    @Test func livePlanMatchesThePlaybackVersion() {
        var native = 0
        for seed in 0..<1_000 as Range<UInt64> {
            var (song, patterns) = randomCase(seed)
            var r = Rand(s: seed &* 7 &+ 3)
            song.scenes.removeAll { !patterns.indices.contains($0.pattern) }
            if r.chance(0.1) { song.scenes = [] }
            let scenesEnd = Timeline(song: song, patterns: patterns).totalPulses
            let contentEnd: Double = [0, Double(scenesEnd) - 0.01, Double(scenesEnd) + 0.02,
                                      Double(scenesEnd + r.int(1...500))][r.int(0...3)]
            if r.chance(0.3), scenesEnd > 0 {
                let bars = Timeline(song: song, patterns: patterns).totalBars + 3
                let a = r.int(0...bars - 1)
                song.cycle = SongCycle(startBar: a, endBar: r.int(a + 1...bars), enabled: r.chance(0.8))
            }
            let meter = Self.meters[r.int(0...3)]
            if case .legacy(let why) = LivePlan.derive(song: song, patterns: patterns, contentEnd: contentEnd, projectMeter: meter) {
                // Eigene gegen geerbte gleiche Taktart bleibt Altweg (Codex 119-7), gezählt.
                if why != .unrepresentable { Issue.record("Seed \(seed): \(why)") }
                continue
            }
            native += 1
            let m = liveMismatch(song, patterns, contentEnd: contentEnd, meter: meter)
            #expect(m == nil, "Seed \(seed): \(m ?? "")")
            if m != nil { return }
        }
        #expect(native > 850)                                 // Rest: Altweg (Codex 119-7)
    }

    @Test func livePlanKeepsLegacyProjectsOnTheOldPath() {
        let patterns = Pattern.defaultSlots()
        let row = patterns[0].tracks[0].row
        func why(_ s: Song) -> LivePlan.LegacyReason? {
            if case .legacy(let w) = LivePlan.derive(song: s, patterns: patterns, contentEnd: 0, projectMeter: .common) { return w }
            return nil
        }
        #expect(why(Song(scenes: [SongScene(pattern: 0, bars: 1, rows: [SongRowCell(row: row, pattern: 1)])], enabled: true)) == .rows)
        #expect(why(Song(scenes: [SongScene(pattern: 30, bars: 1)], enabled: true)) == .invalidPattern)
        let a = SongScene(pattern: 0, bars: 1)
        #expect(why(Song(scenes: [a, a], enabled: true)) == .duplicateSceneID)
        // Stabile Kennungen: zweimal abgeleitet, dieselben Clips und Marker.
        let s = Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 0, bars: 2)], enabled: true, loops: false)
        guard case .native(let x) = LivePlan.derive(song: s, patterns: patterns, contentEnd: 0, projectMeter: .common),
              case .native(let y) = LivePlan.derive(song: s, patterns: patterns, contentEnd: 0, projectMeter: .common) else {
            Issue.record("nicht nativ"); return
        }
        #expect(x.model == y.model && x.model.clips.map(\.id) == s.scenes.map(\.id))
    }

    // MARK: Z2a-2b · Wiedergabefassung

    /// Die Fassung aus dem Plan ist für umwandelbare Altprojekte genau die bisherige (Felder, Kennungen, Schleife).
    @Test func playbackSongEqualsTheCurrentVersion() {
        for seed in 0..<1_000 as Range<UInt64> {
            var (song, patterns) = randomCase(seed)
            var r = Rand(s: seed &* 11 &+ 5)
            song.scenes.removeAll { !patterns.indices.contains($0.pattern) }
            let scenesEnd = Timeline(song: song, patterns: patterns).totalPulses
            let contentEnd: Double = [0, Double(scenesEnd) + Double(r.int(1...400))][r.int(0...1)]
            let meter = Self.meters[r.int(0...3)]
            if r.chance(0.3) {
                let bars = Timeline(song: song, patterns: patterns).totalBars + 3
                let a = r.int(0...bars - 1)
                song.cycle = SongCycle(startBar: a, endBar: r.int(a + 1...bars), enabled: r.chance(0.8))
            }
            if r.chance(0.1) { song.enabled = false }
            guard case .native(let live) = LivePlan.derive(song: song, patterns: patterns, contentEnd: contentEnd,
                                                           projectMeter: meter) else { continue }
            let time = Timeline(song: song, patterns: patterns)
            let old = song.withTail(contentEnd: contentEnd, scenesEnd: time.totalPulses, meter: time.meters.last?.meter ?? meter)
            let new = live.playbackSong(legacy: song)
            #expect(new == old && new.scenes.map(\.id) == old.scenes.map(\.id),
                    "Seed \(seed): \(new.scenes.map { "\($0.pattern)/\($0.bars)/\(String(describing: $0.meter))/\(String(describing: $0.bpm))/\($0.restart)" }) vs \(old.scenes.map { "\($0.pattern)/\($0.bars)/\(String(describing: $0.meter))/\(String(describing: $0.bpm))/\($0.restart)" }) loops \(new.loops)/\(old.loops) cycle \(String(describing: new.cycle))/\(String(describing: old.cycle)) phase \(new.phase)/\(old.phase) en \(new.enabled)/\(old.enabled)")
            if new != old { return }
        }
    }

    /// Zwei eigenständige A-Clips: zwei Abschnitte, kein Verschmelzen, kein Weiterlauf; verbunden verschmelzen sie.
    @MainActor @Test func engineRestartsAnIndependentClip() {
        let engine = SequencerEngine()
        engine.replaceSong(Song(enabled: true))
        var a = ArrangementModel()
        a.clips = [ArrangementClip(startBar: 0, bars: 1, pattern: 0), ArrangementClip(startBar: 1, bars: 1, pattern: 0)]
        engine._installArrangement(a)
        defer { engine._installArrangement(nil) }
        var s = engine.playSong
        #expect(s.scenes.count == 2 && s.scenes[1].restart && !s.loops)
        #expect(s.run(from: 0, playing: 0).then == .scene(1))
        var step = SongPlanner.Step(pattern: 0, scene: 1, pulse: 96)
        step.sequential = true
        #expect(engine.predecessor(step) == nil)
        a.clips[1].joinsPrevious = true
        engine._installArrangement(a)
        s = engine.playSong
        #expect(!s.scenes[1].restart && s.run(from: 0, playing: 0).then == .end)
        #expect(engine.predecessor(step) == 0)
        // Cycle und Endlosschleife getrennt aus dem Modell.
        a.cycle = SongCycle(startBar: 0, endBar: 2, enabled: true)
        engine._installArrangement(a)
        #expect(engine.playSong.cycle == a.cycle && !engine.playSong.loops)
        a.loopsWholePiece = true
        engine._installArrangement(a)
        #expect(engine.playSong.loops && engine.playSong.cycle == a.cycle && engine.playSong.scenes[0].restart)
        a.cycleContinuesAtSeam = true
        engine._installArrangement(a)
        #expect(!engine.playSong.scenes[0].restart)
        // Leeres Arrangement ohne Inhalt: Pattern-Schleife wie bisher.
        engine._installArrangement(ArrangementModel())
        #expect(!engine.playSong.isActive)
    }

    /// Lücke zwischen Clips ist still, der Nachlauf folgt dem linearen Inhalt.
    @MainActor @Test func engineArrangementHasGapsAndTail() throws {
        let engine = SequencerEngine()
        engine.replaceSong(Song(enabled: true))
        engine.rack.linear._sourcesDetached = true
        let id = try #require(engine.rack.addLinearChannel(name: "A"))
        engine.rack.setLinearSettings(LinearAudioSettings(regions: [
            AudioRegionRef(file: "/nonexistent.caf", start: 0, length: 7 * 48_000, sampleRate: 48_000)]), for: id)
        engine.setBPM(120)
        var a = ArrangementModel()
        a.clips = [ArrangementClip(startBar: 0, bars: 1, pattern: 0), ArrangementClip(startBar: 2, bars: 1, pattern: 1)]
        engine._installArrangement(a)
        defer { engine._installArrangement(nil) }
        let s = engine.playSong
        #expect(s.scenes.map(\.pattern) == [0, -1, 1, -1])           // 7 s bei 120 = 3,5 Takte → Nachlauf bis Takt 4
        #expect(s.scenes.last?.id == SongScene.tailID && s.scenes.map(\.bars) == [1, 1, 1, 1])
    }

    // MARK: Nachprüfung Codex 116

    /// 116-3/4: zwei eigenständige A — der zweite beginnt seine Phase bei 0, auch bei jedem Umlauf.
    @Test func independentClipsRestartTheirPhase() {
        let patterns = Pattern.defaultSlots()
        for t in patterns[0].tracks { t.lane.stepCount = 3 }           // 72 Pulse je Durchgang
        var a = ArrangementModel()
        a.clips = [ArrangementClip(startBar: 0, bars: 1, pattern: 0), ArrangementClip(startBar: 1, bars: 1, pattern: 0)]
        a.loopsWholePiece = true
        let song = LivePlan(model: a, patterns: patterns, contentBars: 2).playbackSong()
        let layout = ArrangementLayout.build(song: song, patterns: patterns, fallbackPattern: 0)
        #expect(layout.cells[1].allSatisfy { $0.lead == 0 })
        #expect(layout.clips.count == patterns[0].tracks.count * 2)
        // Jeder Umlauf: ab A2 zurück zu A1 und wieder A2 — nie verschluckt.
        #expect(song.run(from: 1, playing: 0).then == .scene(0) || song.run(from: 1, playing: 0).then == .scene(1))
        #expect(song.run(from: 0, playing: 0).then == .scene(1))
        var planner = SongPlanner()
        planner.beginRun(scene: 0, pulse: 0)
        _ = planner.schedule(song: song, playing: 0, patternCount: 16, maxDistinct: 16,
                             pulsesPerBar: { _ in 96 }, scenePulses: { layout.sections[$0].pulses },
                             cycle: nil, sceneStarts: layout.sceneStarts)
        #expect(Array(planner.plan.prefix(4).map(\.pulse)) == [96, 192, 288, 384])
        // Mit Cycle über beide: der Neustart bei 96 bleibt.
        var p2 = SongPlanner()
        p2.beginRun(scene: 0, pulse: 0)
        _ = p2.schedule(song: song, playing: 0, patternCount: 16, maxDistinct: 16,
                        pulsesPerBar: { _ in 96 }, scenePulses: { layout.sections[$0].pulses },
                        cycle: 0..<192, sceneStarts: layout.sceneStarts)
        #expect(p2.plan.first?.pulse == 96)
        // Naht mit Weiterlauf: ab A2 läuft A1 über die Naht weiter, A2 steigt jedes Mal neu ein.
        a.cycleContinuesAtSeam = true
        let song2 = LivePlan(model: a, patterns: patterns, contentBars: 2).playbackSong()
        var p3 = SongPlanner()
        p3.beginRun(scene: 0, pulse: 0)
        _ = p3.schedule(song: song2, playing: 0, patternCount: 16, maxDistinct: 16,
                        pulsesPerBar: { _ in 96 }, scenePulses: { layout.sections[$0].pulses },
                        cycle: nil, sceneStarts: layout.sceneStarts)
        #expect(Array(p3.plan.prefix(3).map(\.pulse)) == [96, 288, 480])
    }

    /// 116-8/9: eindeutige Kennungen auch bei Clip = Nachlaufkennung; Altfassung behält `enabled`.
    @Test func projectedIDsAreUniqueAndEnabledIsKept() {
        let patterns = Pattern.defaultSlots()
        var a = ArrangementModel()
        a.clips = [ArrangementClip(id: SongScene.tailID, startBar: 0, bars: 1, pattern: 0)]
        let song = LivePlan(model: a, patterns: patterns, contentBars: 3).playbackSong()
        #expect(Set(song.scenes.map(\.id)).count == song.scenes.count && song.scenes.last?.id == SongScene.tailID)
        let off = Song(scenes: [SongScene(pattern: 0, bars: 1)], enabled: false, loops: false)
        guard case .native(let live) = LivePlan.derive(song: off, patterns: patterns, contentEnd: 0, projectMeter: .common) else {
            Issue.record("nicht nativ"); return
        }
        #expect(!live.playbackSong(legacy: off).enabled)
    }

    /// 116-5: Ende über alle Karten des Modells, auch ohne Clips.
    @Test func arrangementEndFollowsTheModelMaps() {
        var a = ArrangementModel()
        a.meters = [MeterPoint(bar: 0, meter: .common), MeterPoint(bar: 1, meter: TimeSignature(numerator: 3, denominator: 4))]
        #expect(a.barCovering(190) == 3 && a.barCovering(168) == 2 && a.barCovering(96) == 1 && a.barCovering(0) == 0)
    }

    @MainActor @Test func arrangementAudioEndUsesTheTempoPoints() throws {
        let engine = SequencerEngine()
        engine.replaceSong(Song(enabled: true))
        engine.rack.linear._sourcesDetached = true
        let id = try #require(engine.rack.addLinearChannel(name: "A"))
        engine.rack.setLinearSettings(LinearAudioSettings(regions: [
            AudioRegionRef(file: "/nonexistent.caf", start: 0, length: 2 * 48_000, sampleRate: 48_000)]), for: id)
        engine.setBPM(120)
        // Warmer Zwischenstand mit leerem Modell, dann nur das Modell ersetzen (Codex 117-2).
        engine._installArrangement(ArrangementModel())
        _ = engine.playSong
        var a = ArrangementModel()
        a.tempi = [TempoPoint(pulse: 0, bpm: 240)]
        a.meters = [MeterPoint(bar: 0, meter: .common), MeterPoint(bar: 1, meter: TimeSignature(numerator: 3, denominator: 4))]
        engine._installArrangement(a)
        defer { engine._installArrangement(nil) }
        // 2 s bei 240 = 192 Pulse → 4/4 + 3/4 + 3/4 (240); ohne Abschnittstempi 96 Pulse → ein Takt.
        let want = engine.sceneTemposActive ? 3 : 1
        #expect(engine.playSong.scenes.map(\.bars).reduce(0, +) == want)
    }

    /// 117-1: offener Aufnahmelauf zählt Takte vorwärts in der Karte; ein später Punkt verkürzt ihn nicht.
    @MainActor @Test func openRunCountsBarsOnTheMap() {
        let engine = SequencerEngine()
        engine.replaceSong(Song(enabled: true))
        var a = ArrangementModel()
        a.meters = [MeterPoint(bar: 0, meter: TimeSignature(numerator: 16, denominator: 2)),
                    MeterPoint(bar: 10_000, meter: TimeSignature(numerator: 1, denominator: 16))]
        engine._installArrangement(a)
        defer { engine._installArrangement(nil) }
        var t = SequencerEngine.TimelineInputs()
        t.recordOpen = true
        #expect(engine.contentEnd(t, engine.song) == Double(SequencerEngine.openRunBars * 768))
        t.midiEnd = 100                                                 // mitten im ersten Takt
        #expect(engine.contentEnd(t, engine.song) == Double((SequencerEngine.openRunBars + 1) * 768))
    }

    /// 116-1/7: Leser der Wiedergabe nehmen die Fassung des Arrangements, nicht den gespeicherten Song.
    @MainActor @Test func playbackReadersUseTheArrangement() {
        let engine = SequencerEngine()
        engine.replaceSong(Song(enabled: true))
        var a = ArrangementModel()
        a.meters = [MeterPoint(bar: 0, meter: TimeSignature(numerator: 3, denominator: 4))]
        a.clips = [ArrangementClip(startBar: 0, bars: 1, pattern: 0)]
        engine._installArrangement(a)
        defer { engine._installArrangement(nil) }
        let layout = engine.playbackLayout()
        #expect(engine.compositePattern(0, layout: layout) != nil)
        #expect(engine.cellRaster(0, layout.cells[0][0], layout: layout) == engine.patterns[0].timeSignature)
        #expect(engine.recordableTrack(engine.patterns[0].tracks[0].id) != nil)
    }

    // MARK: Z2a-2d · Zeitstrahl aus dem Plan

    /// Für umwandelbare Altprojekte gleicht der Zeitstrahl aus dem Plan dem bisherigen (Abschnitte, Zellen mit Vorlauf).
    @Test func planLayoutMatchesTheSceneLayout() {
        for seed in 0..<500 as Range<UInt64> {
            var (song, patterns) = randomCase(seed)
            song.scenes.removeAll { !patterns.indices.contains($0.pattern) }
            guard case .native(let live) = LivePlan.derive(song: song, patterns: patterns, contentEnd: 0,
                                                           projectMeter: .common) else { continue }
            let old = ArrangementLayout.build(song: live.playbackSong(legacy: song), patterns: patterns, fallbackPattern: 0)
            let new = live.layout(patterns: patterns)
            #expect(old.sections == new.sections, "Seed \(seed): Abschnitte")
            let a = old.cells.map { Set($0.map { "\($0.trackID)/\($0.lead)" }) }
            let b = new.cells.map { Set($0.map { "\($0.trackID)/\($0.lead)" }) }
            #expect(a == b, "Seed \(seed): Zellen")
            #expect(Set(old.clips.map { "\($0.trackID)/\($0.startPulse)/\($0.pulses)/\($0.phaseOrigin)" })
                    == Set(new.clips.map { "\($0.trackID)/\($0.startPulse)/\($0.pulses)/\($0.phaseOrigin)" }), "Seed \(seed): Clips")
            if a != b || old.sections != new.sections { return }
        }
    }

    /// Eigene Phase je Clip und Lage über einen Taktartpunkt im verbundenen Clip.
    @MainActor @Test func engineLayoutCarriesClipPhaseAndJoinedLead() {
        let engine = SequencerEngine()
        engine.replaceSong(Song(enabled: true))
        var a = ArrangementModel()
        a.clips = [ArrangementClip(startBar: 0, bars: 1, pattern: 0),
                   ArrangementClip(startBar: 2, bars: 1, pattern: 0, phase: .continuous)]
        engine._installArrangement(a)
        defer { engine._installArrangement(nil) }
        var layout = engine.playbackLayout()
        #expect(layout.sections.count == 3 && layout.cells[2].allSatisfy { $0.lead == 192 })
        a.meters = [MeterPoint(bar: 0, meter: .common), MeterPoint(bar: 1, meter: TimeSignature(numerator: 3, denominator: 4))]
        a.clips = [ArrangementClip(startBar: 0, bars: 2, pattern: 0)]
        engine._installArrangement(a)
        layout = engine.playbackLayout()
        #expect(layout.sections.count == 2 && layout.cells[1].allSatisfy { $0.lead == 96 })
        // Verbunden über einen Taktartwechsel ist kein gültiges Modell (Codex 119-6).
        a.clips = [ArrangementClip(startBar: 0, bars: 1, pattern: 0),
                   ArrangementClip(startBar: 1, bars: 1, pattern: 0, joinsPrevious: true)]
        #expect(throws: ArrangementModel.Invalid.join(a.clips[1].id)) { try a.validate(patternCount: 16) }
    }

    /// Z2a-2d: Ein Clip über 4/4 → 3/4 läuft im Tick ohne musikalische Neuaktivierung weiter (neuer Abschnitt für Takt
    /// und Host), Noten mit Puls wie ohne Wechsel; ein eigenständiger Clip aktiviert neu und beginnt von vorn.
    @MainActor @Test func technicalJoinKeepsTheMusicalActivation() {
        func run(_ a: ArrangementModel, pulses: Int) -> (act: (section: Int, music: Int), notes: [Int]) {
            let e = SequencerEngine()
            let lane = e.patterns[0].tracks[0].lane
            lane.stepCount = 12                              // 72 Pulse: ein Neustart bei 96 wäre hörbar
            for i in 0..<12 { lane.steps[i].isActive = true; lane.steps[i].notes = [60 + i]; lane.steps[i].probability = 1 }
            e.replaceSong(Song(enabled: true))
            e._installArrangement(a)
            e.setBPM(120)
            e.setClockMode(.internal)
            e._detachClockSource()
            final class Log: @unchecked Sendable { var n: [Int] = []; let l = NSLock()
                func add(_ x: Int) { l.lock(); n.append(x); l.unlock() } }
            let log = Log()
            var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
            let perSec = 1_000_000_000.0 * Double(tb.denom) / Double(tb.numer)
            let t0 = Double(mach_absolute_time()) + perSec * 5
            let iv = perSec * 60.0 / (120 * 24.0)
            // Ton und Puls des Anschlags (ohne Timing-Versatz der Spur).
            e.midi._testSendObserver = { b0, b1, b2, _, ts in
                if b0 & 0xF0 == 0x90, b2 > 0 { log.add(Int(b1) * 1000 + Int(((Double(ts) - t0) / iv).rounded())) }
            }
            e.play()
            var t = t0
            for k in 0..<pulses {
                _ = e.clockTick(at: UInt64(t.rounded()))
                t += perSec * 60.0 / (120 * 24.0)
                if k % 24 == 23 { e.publishSnapshot() }
            }
            let act = e._tickActivations
            e.midi._testSendObserver = nil
            e.stop()
            return (act, log.n)
        }
        var one = ArrangementModel()
        one.meters = [MeterPoint(bar: 0, meter: .common), MeterPoint(bar: 1, meter: TimeSignature(numerator: 3, denominator: 4))]
        one.clips = [ArrangementClip(startBar: 0, bars: 2, pattern: 0)]
        let j = run(one, pulses: 150)
        #expect(j.act.section == 2 && j.act.music == 1, "\(j.act)")
        var flat = ArrangementModel()
        flat.clips = [ArrangementClip(startBar: 0, bars: 2, pattern: 0)]
        let f = run(flat, pulses: 150)
        // 150 Pulse: Sechzehntel auf 0, 6, …, 144 = 25 Anschläge, Lage und Puls wie ohne Taktartwechsel.
        #expect(f.notes.count == 25 && j.notes == f.notes, "\(j.notes) vs \(f.notes)")
        var separate = one
        separate.clips = [ArrangementClip(startBar: 0, bars: 1, pattern: 0), ArrangementClip(startBar: 1, bars: 1, pattern: 0)]
        let s = run(separate, pulses: 150)
        #expect(s.act.music == 2 && s.notes != f.notes, "\(s.act)")
    }

    /// Codex 119-1/2/4: Positionieren hinter eine technische Grenze plant sie als Brücke und den Sprung auf einen Takt
    /// des dann gespielten Abschnitts; Main bestätigt die technische Grenze ohne Patternwechsel; kein Kartenfehler.
    @MainActor @Test(arguments: [false, true]) func locateBehindATechnicalEdgeKeepsTheEdge(twice: Bool) {
        let e = SequencerEngine()
        e.replaceSong(Song(enabled: true))
        var a = ArrangementModel()
        a.meters = [MeterPoint(bar: 0, meter: .common), MeterPoint(bar: 1, meter: TimeSignature(numerator: 3, denominator: 4))]
        a.clips = [ArrangementClip(startBar: 0, bars: 4, pattern: 0)]
        e._installArrangement(a)
        e.setBPM(120)
        e.setClockMode(.internal)
        e._detachClockSource()
        e.play()
        defer { e.stop() }
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
        let perSec = 1_000_000_000.0 * Double(tb.denom) / Double(tb.numer)
        var t = Double(mach_absolute_time()) + perSec * 5
        func tick(_ n: Int) {
            for _ in 0..<n { _ = e.clockTick(at: UInt64(t.rounded())); t += perSec * 60.0 / (120 * 24.0) }
            e.publishSnapshot()
        }
        tick(10)
        #expect(e.strictSongEdges)
        // Zweimal (Codex 120-1): erst rechtzeitig für 96 (Sprung ersetzt die Grenze), dann zu spät — die Grenze muss
        // aus dem bestätigten Lauf zurück in den Plan.
        if twice {
            e._locateSong(bar: 0, atPulse: 96)
            #expect(Array(e._songPlanPulses.prefix(1)) == [96], "\(e._songPlanPulses)")
        }
        e._locateSong(bar: 0, atPulse: 192)
        #expect(Array(e._songPlanPulses.prefix(2)) == [96, 240], "\(e._songPlanPulses)")
        let index = e.currentPatternIndex
        for _ in 0..<10 { tick(24) }                         // bis Puls 250: Grenze 96, Sprung 240
        #expect(e.mapFaultCount == 0 && e.isPlaying)
        #expect(e._tickActivations.section == 3 && e._tickActivations.music == 2, "\(e._tickActivations)")
        #expect(e._patternSerialForTests >= 2 && e.currentPatternIndex == index)
    }

    /// Codex 119-3/7: Loop-Aufnahme prüft das spielende Modell; nil gegen ausdrücklich gleiche Taktart bleibt Altweg.
    @MainActor @Test func loopRecordingAndLegacyMeterOptionality() {
        let e = SequencerEngine()
        var a = ArrangementModel()
        a.clips = [ArrangementClip(startBar: 0, bars: 2, pattern: 0)]
        e._installArrangement(a)
        #expect(e.loopRecordingFitsPlayback)
        a.meters = [MeterPoint(bar: 0, meter: .common), MeterPoint(bar: 1, meter: TimeSignature(numerator: 3, denominator: 4))]
        e._installArrangement(a)
        #expect(!e.loopRecordingFitsPlayback)
        // Leere Taktartliste = 4/4 gegen ein 3/4-Projekt (Codex 120-4).
        a.meters = []
        e.transportState.timeSignature = TimeSignature(numerator: 3, denominator: 4)
        e.patterns[0].timeSignature = e.timeSignature
        e._installArrangement(a)
        #expect(!e.loopRecordingFitsPlayback)
        e._installArrangement(nil)
        let patterns = Pattern.defaultSlots()
        var b = SongScene(pattern: 0, bars: 1); b.meter = .common
        let song = Song(scenes: [SongScene(pattern: 0, bars: 1), b], enabled: true, loops: false)
        guard case .legacy(.unrepresentable) = LivePlan.derive(song: song, patterns: patterns, contentEnd: 0,
                                                               projectMeter: .common) else { Issue.record("nicht Altweg"); return }
    }

    /// Codex 120-6: ein endlicher Plan mit mehr als 64 Wechseln endet regulär, ohne Horizontkante.
    @Test func longFinitePlanEndsRegularly() {
        let scenes = (0..<70).map { SongScene(pattern: $0 % 2, bars: 1) }
        let song = Song(scenes: scenes, enabled: true, loops: false)
        var p = SongPlanner()
        p.beginRun(scene: 0, pulse: 0)
        p.schedule(song: song, playing: 0, patternCount: 2, maxDistinct: 2)
        #expect(p.plan.count == 69 && p.stopAtPulse == 70 * 96 && p.planEndPulse == -1, "\(p.plan.count) \(p.stopAtPulse)")
    }

    /// Codex 121: Gleichstand Ende/Sprung — der rechtzeitige Sprung gewinnt; hinter einem unerreichbaren Cycle plant ein
    /// endliches Stück bis zum Ende.
    @Test func plannerJumpOnTheEndAndFiniteRestBehindTheCycle() {
        let one = Song(scenes: [SongScene(pattern: 0, bars: 1)], enabled: true, loops: false)
        var p = SongPlanner()
        p.beginRun(scene: 0, pulse: 0)
        p.jump(scene: 0, offset: 0, at: 96, keepEdges: true)
        p.schedule(song: one, playing: 0, patternCount: 2, maxDistinct: 2)
        #expect(p.plan.map(\.pulse) == [96] && p.stopAtPulse == 192, "\(p.plan) \(p.stopAtPulse)")
        let scenes = (0..<20).map { SongScene(pattern: $0 % 2, bars: 1) }
        let song = Song(scenes: scenes, enabled: true, loops: false)
        var q = SongPlanner()
        q.beginRun(scene: 2, pulse: 0)
        q.schedule(song: song, playing: 0, patternCount: 2, maxDistinct: 2,
                   cycle: 0..<96, sceneStarts: (0..<20).map { $0 * 96 })
        #expect(q.plan.count == 17 && q.stopAtPulse == 18 * 96 && q.planEndPulse == -1, "\(q.plan.count) \(q.stopAtPulse)")
    }

    /// Codex 121: Locate mit altem Taktanker nach bestätigter Grenze — der Sprung fällt auf einen Taktstrich des 3/4-Teils.
    @MainActor @Test func locateAfterTheEdgeUsesTheConfirmedRunsGrid() {
        let e = SequencerEngine()
        e.replaceSong(Song(enabled: true))
        var a = ArrangementModel()
        a.meters = [MeterPoint(bar: 0, meter: .common), MeterPoint(bar: 1, meter: TimeSignature(numerator: 3, denominator: 4))]
        a.clips = [ArrangementClip(startBar: 0, bars: 5, pattern: 0)]
        e._installArrangement(a)
        e.setBPM(120)
        e.setClockMode(.internal)
        e._detachClockSource()
        e.play()
        defer { e.stop() }
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
        let perSec = 1_000_000_000.0 * Double(tb.denom) / Double(tb.numer)
        var t = Double(mach_absolute_time()) + perSec * 5
        for _ in 0..<100 { _ = e.clockTick(at: UInt64(t.rounded())); t += perSec * 60.0 / (120 * 24.0) }
        e._locateSong(bar: 0, atPulse: 192)                   // 192 ist im 3/4-Teil kein Taktstrich
        #expect(e._songPlanPulses.first == 240, "\(e._songPlanPulses)")
    }

    @Test func validationRejectsBrokenModels() {
        var a = ArrangementModel()
        a.clips = [ArrangementClip(startBar: 0, bars: 2, pattern: 0), ArrangementClip(startBar: 1, bars: 1, pattern: 0)]
        #expect(throws: ArrangementModel.Invalid.self) { try a.validate(patternCount: 16) }
        a.clips = [ArrangementClip(startBar: 0, bars: 1, pattern: 0), ArrangementClip(startBar: 1, bars: 1, pattern: 1, joinsPrevious: true)]
        #expect(throws: ArrangementModel.Invalid.self) { try a.validate(patternCount: 16) }
        a.clips = [ArrangementClip(startBar: 0, bars: 1, pattern: 16)]
        #expect(throws: ArrangementModel.Invalid.self) { try a.validate(patternCount: 16) }
        a.clips = []
        a.tempi = [TempoPoint(pulse: 0, bpm: 120), TempoPoint(pulse: 0, bpm: 90)]
        #expect(throws: ArrangementModel.Invalid.self) { try a.validate(patternCount: 16) }
        a.tempi = [TempoPoint(pulse: 1, bpm: 120)]                    // mitten im Takt
        #expect(throws: ArrangementModel.Invalid.self) { try a.validate(patternCount: 16) }
        a.tempi = [TempoPoint(pulse: 0, bpm: 120)]
        a.markers = [ArrangementMarker(bar: -1, name: "")]
        #expect(throws: ArrangementModel.Invalid.self) { try a.validate(patternCount: 16) }
        a.markers = []
        a.clips = [ArrangementClip(startBar: 0, bars: 1, pattern: 0)]
        a.cycleContinuesAtSeam = true
        #expect(throws: ArrangementModel.Invalid.self) { try a.validate(patternCount: 16) }
        a.loopsWholePiece = true
        a.cycle = SongCycle(startBar: 0, endBar: 22_369_622, enabled: true)    // alter gültiger Wert
        #expect(throws: Never.self) { try a.validate(patternCount: 16) }
    }
}
