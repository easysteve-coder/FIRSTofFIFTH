import Testing
import Foundation
@testable import VintageSequencer

/// Z2a-3b (Codex 118 §.401): Dateipaar `arrangement` v1 + Wächter im Song-Schlüssel, strenges Lesen, Umwandlung.
@MainActor @Suite(.serialized) struct ArrangementFileTests {

    private func sample() -> ArrangementModel {
        var a = ArrangementModel()
        a.clips = [ArrangementClip(startBar: 0, bars: 2, pattern: 0),
                   ArrangementClip(startBar: 2, bars: 2, pattern: 0, joinsPrevious: true),
                   ArrangementClip(startBar: 6, bars: 1, pattern: 1, phase: .continuous)]
        a.markers = [ArrangementMarker(bar: 0, name: "Intro"), ArrangementMarker(bar: 6, name: "B")]
        a.meters = [MeterPoint(bar: 0, meter: .common),
                    MeterPoint(bar: 6, meter: TimeSignature(numerator: 7, denominator: 8, grouping: [3, 2, 2]))]
        a.tempi = [TempoPoint(pulse: 0, bpm: 110), TempoPoint(pulse: 4 * 96, bpm: 90)]
        a.cycle = SongCycle(startBar: 2, endBar: 4, enabled: false)
        return a
    }

    private func saved(_ a: ArrangementModel, enabled: Bool = true) -> Data {
        let e = SequencerEngine()
        e.replaceSong(Song(enabled: enabled))
        e._installArrangement(a)
        return e.saveData()!
    }

    private func edited(_ data: Data, _ change: (inout [String: Any]) -> Void) -> Data {
        var obj = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        change(&obj)
        return try! JSONSerialization.data(withJSONObject: obj)
    }

    @Test func roundTripKeepsModelAndMode() throws {
        let a = sample()
        let data = saved(a, enabled: false)
        let obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let song = obj["song"] as! [String: Any]
        #expect(Set(song.keys) == ["enabled", "scenes"])
        #expect((song["scenes"] as! [String: Any])["v"] as? Int == 3)
        #expect((obj["arrangement"] as! [String: Any])["v"] as? Int == 1)
        let e = SequencerEngine()
        #expect(e.loadData(data))
        #expect(e.arrangementModel == a && e.song.enabled == false && e.song.scenes.isEmpty)
        // Leeres Modell: Wächter trotzdem.
        let empty = saved(ArrangementModel())
        let f = SequencerEngine()
        #expect(f.loadData(empty) && f.arrangementModel == ArrangementModel() && f.song.enabled)
    }

    @Test func oldSongReaderRejectsTheGuard() {
        let json = #"{"enabled":true,"scenes":{"v":3,"list":[]}}"#.data(using: .utf8)!
        #expect(throws: (any Error).self) { try JSONDecoder().decode(Song.self, from: json) }
    }

    /// Jede unvollständige oder gemischte Form ist ein Fehler vor der Ersetzung; das offene Projekt bleibt.
    @Test(arguments: ["noGuard", "guardOnly", "nullArrangement", "version2", "guardScenes", "guardLoops", "legacySong",
                      "overlap", "missingField", "badMeter"])
    func brokenPairsAreRejected(_ kind: String) {
        let data = saved(sample())
        let broken = edited(data) { o in
            var arr = o["arrangement"] as! [String: Any]
            switch kind {
            case "noGuard": o["song"] = nil
            case "guardOnly": o["arrangement"] = nil
            case "nullArrangement": o["arrangement"] = NSNull()
            case "version2": arr["v"] = 2; o["arrangement"] = arr
            case "guardScenes": o["song"] = ["enabled": true, "scenes": ["v": 3, "list": [["pattern": 0, "bars": 1]]]]
            case "guardLoops": o["song"] = ["enabled": true, "loops": true, "scenes": ["v": 3, "list": []]]
            case "legacySong": o["song"] = ["enabled": true, "scenes": [["pattern": 0, "bars": 1]]]
            case "overlap":
                var clips = arr["clips"] as! [[String: Any]]
                clips[1]["startBar"] = 1; arr["clips"] = clips; o["arrangement"] = arr
            case "missingField": arr["phase"] = nil; o["arrangement"] = arr
            case "badMeter":
                var meters = arr["meters"] as! [[String: Any]]
                meters[1]["den"] = 0; arr["meters"] = meters; o["arrangement"] = arr
            default: break
            }
        }
        let e = SequencerEngine()
        var keep = ArrangementModel()
        keep.clips = [ArrangementClip(startBar: 0, bars: 1, pattern: 3)]
        e._installArrangement(keep)
        #expect(!e.loadData(broken), "\(kind)")
        #expect(e.arrangementModel == keep, "\(kind): offenes Projekt unverändert")
    }

    /// Seit der Umschaltung (§.405): eine alte Datei wird beim Öffnen umgewandelt; der Altweg bleibt gezielt wählbar.
    @Test func legacyFilesConvertOnOpen() {
        let e = SequencerEngine()
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 2)], enabled: true))
        let data = e.saveData()!
        let f = SequencerEngine()
        #expect(f.loadData(data) && f.arrangementModel?.clips.map(\.bars) == [2])
        let g = SequencerEngine()
        g._installArrangement(sample())
        #expect(g.loadData(data, arrangementMode: false) && g.arrangementModel == nil && g.song.scenes.count == 1)
    }

    /// Umwandlung: Marker nach Patternname bzw. Buchstabe, Abschnitte als Clips, ungültige Abschnitte abgelehnt.
    @Test func legacyConversion() throws {
        let patterns = Pattern.defaultSlots()
        patterns[0].name = "  Verse "
        patterns[1].name = " "
        let song = Song(scenes: [SongScene(pattern: 0, bars: 2), SongScene(pattern: 1, bars: 1)], enabled: true, loops: false)
        let (m, report) = try ArrangementModel.convertLegacy(song: song, patterns: patterns, projectMeter: .common, contentEnd: 0)
        #expect(m.clips.map(\.pattern) == [0, 1] && m.markers.map(\.name) == ["Verse", Pattern.slotNames[1]])
        #expect(report.isLossless)
        let bad = Song(scenes: [SongScene(pattern: 40, bars: 1)], enabled: true, loops: false)
        #expect(throws: (any Error).self) {
            try ArrangementModel.convertLegacy(song: bad, patterns: patterns, projectMeter: .common, contentEnd: 0)
        }
    }

    // MARK: Codex 125

    @Test func review125FileLimits() {
        // 65 Tempopunkte: über der Kapazität der Sitzungskarte.
        var many = sample()
        many.clips = [ArrangementClip(startBar: 0, bars: 70, pattern: 0)]
        many.meters = []; many.cycle = nil
        many.tempi = (0..<65).map { TempoPoint(pulse: $0 * 96, bpm: $0 % 2 == 0 ? 100 : 120) }
        let e = SequencerEngine()
        #expect(!e.loadData(saved(ArrangementModel(), enabled: true).replacingArrangement(many)))
        // Später Tempopunkt weit hinten: ohne taktweise Suche (Main bleibt frei).
        var far = ArrangementModel()
        let sixteenth = TimeSignature(numerator: 1, denominator: 16)
        far.meters = [MeterPoint(bar: 0, meter: sixteenth)]
        far.clips = [ArrangementClip(startBar: 0, bars: 350_000_000, pattern: 0)]
        far.tempi = [TempoPoint(pulse: 2_099_999_994, bpm: 90)]
        let t0 = Date()
        let f = SequencerEngine()
        #expect(f.loadData(saved(ArrangementModel()).replacingArrangement(far)))
        #expect(Date().timeIntervalSince(t0) < 10)
        // Explizites null im Altzweig.
        let legacy = SequencerEngine().saveData()!
        let nullSong = edited(legacy) { $0["song"] = NSNull() }
        #expect(!SequencerEngine().loadData(nullSong))
        // Spurplätze: ein Clip-Pattern mit mehr Spuren, als ein Durchgang spielt.
        let crowded = edited(saved(sample())) { o in
            var pats = o["patterns"] as! [[String: Any]]
            let t = (pats[0]["tracks"] as! [[String: Any]])[0]
            pats[0]["tracks"] = (0...SequencerEngine.maxTracksPerPattern).map { _ -> [String: Any] in
                var c = t; c["id"] = UUID().uuidString; c["row"] = UUID().uuidString; return c
            }
            o["patterns"] = pats
        }
        #expect(!SequencerEngine().loadData(crowded))
    }

    @Test func review125ConversionChecksTheFileFirst() throws {
        let patterns = Pattern.defaultSlots()
        for bad in [SongScene(pattern: 0, bars: Int.max), SongScene(pattern: -2, bars: 1), SongScene(pattern: 0, bars: 65)] {
            let song = Song(scenes: [SongScene(pattern: 0, bars: 1), bad], enabled: true, loops: false)
            #expect(throws: (any Error).self) {
                try ArrangementModel.convertLegacy(song: song, patterns: patterns, projectMeter: .common, contentEnd: 0)
            }
        }
        var explicit = SongScene(pattern: 0, bars: 1); explicit.meter = .common
        let split = Song(scenes: [SongScene(pattern: 0, bars: 1), explicit], enabled: true, loops: false)
        #expect(throws: (any Error).self) {
            try ArrangementModel.convertLegacy(song: split, patterns: patterns, projectMeter: .common, contentEnd: 0)
        }
        // Fokus ändert die Umwandlung nicht.
        var on = Song(scenes: [SongScene(pattern: 0, bars: 1)], enabled: true, loops: true)
        let a = try ArrangementModel.convertLegacy(song: on, patterns: patterns, projectMeter: .common, contentEnd: 150).0
        on.enabled = false
        let b = try ArrangementModel.convertLegacy(song: on, patterns: patterns, projectMeter: .common, contentEnd: 150).0
        #expect(a.clips.map(\.bars) == b.clips.map(\.bars) && a.cycleContinuesAtSeam == b.cycleContinuesAtSeam
                && !a.cycleContinuesAtSeam)
    }

    // MARK: Codex 126

    @Test func review126ConverterRowSpans() {
        let patterns = Pattern.defaultSlots()
        var sc = SongScene(pattern: 0, bars: 1)
        sc.rows = [SongRowCell(row: patterns[0].tracks.first?.row ?? UUID(), pattern: 0, spans: [BarSpan(from: 0, to: Int.max)])]
        let song = Song(scenes: [sc], enabled: true, loops: false)
        #expect(throws: (any Error).self) {
            try ArrangementModel.convertLegacy(song: song, patterns: patterns, projectMeter: .common, contentEnd: 0)
        }
    }

    /// Nahtrecht mit Nachlauf: Datei öffnet wieder, die Wiedergabe steigt an der Naht neu ein.
    @Test func review126SeamWithTailRoundTrips() {
        var a = ArrangementModel()
        a.clips = [ArrangementClip(startBar: 0, bars: 1, pattern: 0)]
        a.loopsWholePiece = true
        a.cycleContinuesAtSeam = true
        let e = SequencerEngine()
        e.replaceSong(Song(enabled: true))
        e._installArrangement(a)
        let data = e.saveData()!
        let withTail = SequencerEngine()
        #expect(withTail.loadData(data))
        #expect(withTail.arrangementModel?.cycleContinuesAtSeam == true)
        let plan = LivePlan(model: a, patterns: Pattern.defaultSlots(), contentBars: 2)
        #expect(plan.playbackSong().scenes.first?.restart == true)
        let plain = LivePlan(model: a, patterns: Pattern.defaultSlots(), contentBars: 0)
        #expect(plain.playbackSong().scenes.first?.restart == false)
    }

    @Test func review126ManyClipsLoadFast() {
        var a = ArrangementModel()
        a.clips = (0..<ArrangementModel.maxClips).map { ArrangementClip(startBar: $0, bars: 1, pattern: 0, phase: .continuous) }
        let t0 = Date()
        let e = SequencerEngine()
        #expect(e.loadData(saved(ArrangementModel()).replacingArrangement(a)))
        #expect(Date().timeIntervalSince(t0) < 20)
    }

    @Test func review127LayoutOfManyClipsIsFast() {
        var a = ArrangementModel()
        let n = ArrangementModel.maxClips
        a.clips = (0..<n).map { ArrangementClip(startBar: $0, bars: 1, pattern: $0 < n - 15 ? 0 : $0 - (n - 16)) }
        let patterns = Pattern.defaultSlots()
        let t0 = Date()
        let plan = LivePlan(model: a, patterns: patterns, contentBars: 0)
        let layout = plan.layout(patterns: patterns)
        #expect(layout.sections.count == n)
        #expect(Date().timeIntervalSince(t0) < 20)
    }
}

private extension Data {
    /// Dieselbe Datei mit anderem Arrangement (ohne die Prüfung des Speicherns).
    func replacingArrangement(_ a: ArrangementModel) -> Data {
        var obj = try! JSONSerialization.jsonObject(with: self) as! [String: Any]
        obj["arrangement"] = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(ArrangementFile(a)))
        return try! JSONSerialization.data(withJSONObject: obj)
    }
}
