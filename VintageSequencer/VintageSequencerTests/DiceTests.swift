import Testing
import Foundation
@testable import VintageSequencer

// v1.20.199 — Feste Würfelart (Etappe 4): gleiche Stelle, gleiches Ergebnis; Tick und Export würfeln gleich.
@MainActor @Suite(.serialized) struct DiceTests {

    private final class Log: @unchecked Sendable {
        let lock = NSLock(); var ons: [(note: UInt8, vel: UInt8)] = []
        func add(_ n: UInt8, _ v: UInt8) { lock.lock(); ons.append((n, v)); lock.unlock() }
    }

    /// Spur 0: acht Sechzehntel in Zufallsrichtung, alle aktiv (Töne 60…67), Wahrscheinlichkeit 0,6,
    /// Humanize nur im Anschlag; alle anderen Spuren leer.
    private func engine(seed: UInt64) -> SequencerEngine {
        let e = SequencerEngine()
        e.bpm = 120
        for t in e.patterns[0].tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } }
        let t = e.patterns[0].tracks[0]
        t.lane.stepCount = 8
        t.lane.direction = .random
        for i in 0..<8 {
            t.lane.steps[i].isActive = true; t.lane.steps[i].notes = [60 + i]
            t.lane.steps[i].probability = 0.6; t.lane.steps[i].velocity = 100
        }
        t.humanize = Humanize(time: 0, velocity: 30)
        t.diceSeed = seed
        return e
    }

    private func run(_ e: SequencerEngine, pulses: Int = 192) -> [(note: UInt8, vel: UInt8)] {
        let log = Log()
        e.midi._testSendObserver = { b0, b1, b2, _, _ in if b0 & 0xF0 == 0x90, b2 > 0 { log.add(b1, b2) } }
        defer { e.midi._testSendObserver = nil }
        e.publishSnapshot()
        e._rt1SetupRuntimesForTest()
        let gap = HostTime.nanosToMachTime(UInt64(60.0 / (e.bpm * 24.0) * 1_000_000_000))
        let t0 = mach_absolute_time() + 2_000_000_000
        for p in 0..<pulses { e.clockTick(at: t0 + UInt64(p) * gap) }
        return log.ons
    }

    private func same(_ a: [(note: UInt8, vel: UInt8)], _ b: [(note: UInt8, vel: UInt8)]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { $0.note == $1.note && $0.vel == $1.vel }
    }

    @Test func fixedDicePlaysTheSameEveryTime() {
        let a = run(engine(seed: 12_345)), b = run(engine(seed: 12_345))
        #expect(a.count >= 8)
        #expect(same(a, b), "fest: zweimal dasselbe")
        let c = run(engine(seed: 54_321))
        #expect(!same(a, c), "anderer Startwert: anderes Ergebnis")
        #expect(Set(a.map(\.note)).count > 2 && Set(a.map(\.vel)).count > 1, "es wird tatsächlich gewürfelt")
    }

    @Test func liveDiceStillVaries() {
        // Zwei lebendige Läufe mit je eigener Zufallsfolge: praktisch nie identisch (32 Steps).
        #expect(!same(run(engine(seed: 0)), run(engine(seed: 0))))
    }

    @Test func exportRollsLikeTheTick() throws {
        let e = engine(seed: 777)
        let live = run(e, pulses: 192)
        let t = e.patterns[0].tracks[0]
        let lane = e.buildLaneSnapshot(t, meter: e.patterns[0].timeSignature, cacheMIDI: false)
        var rng = RTRandom(seed: 1)
        let played = LogicExport.play(lane, lengthPulses: 192, offsetPulses: 0, swing: 50, rng: &rng,
                                      humanize: t.humanize, diceSeed: t.diceSeed)
        let exported = played.filter { $0.pitch >= 0 }.map { (note: UInt8($0.pitch), vel: UInt8($0.value)) }
        #expect(same(live, exported), "\(live.map(\.note)) / \(exported.map(\.note))")
    }

    @Test func jumpLandsOnTheSameRoll() {
        let e = engine(seed: 99)
        let t = e.patterns[0].tracks[0]
        let lane = e.buildLaneSnapshot(t, meter: e.patterns[0].timeSignature, cacheMIDI: false)
        // Sechzehntel = 6 Pulse; Puls 6·i + 2 liegt in Step Nr. i.
        for i in [0, 1, 7, 8, 13, 40] {
            var rt = TrackRuntime()
            TickKernel.join(&rt, lane: lane, lastPulse: 6 * i + 2, diceSeed: 99)
            var k = RTRandom.keyed(99, i, 1)
            #expect(rt.fired == i + 1)
            #expect(rt.currentStep == k.nextInt(bound: 8), "Step Nr. \(i)")
        }
        // Lebendig: `join` bleibt bei der Lage wie bisher.
        var rt = TrackRuntime()
        TickKernel.join(&rt, lane: lane, lastPulse: 6 * 3 + 2)
        #expect(rt.currentStep == 3)
    }

    /// Feste Zufallsrichtung mit Gruppen 3+4 (R9x-02): Rhythmus der Vorwärtsfolge, nur der Inhalt gewürfelt; Tick, Export
    /// und Einstieg an jeder Stelle stimmen überein.
    @Test func groupedRandomKeepsItsGrid() throws {
        let e = engine(seed: 2)
        let t = e.patterns[0].tracks[0]
        t.lane.stepCount = 2
        t.lane.stepGroup = true; t.lane.groups = [3, 4]                  // 36 und 48 Pulse
        for i in 0..<2 { t.lane.steps[i].probability = 1 }
        t.humanize = Humanize()
        let live = run(e, pulses: 400)
        let lane = e.buildLaneSnapshot(t, meter: e.patterns[0].timeSignature, cacheMIDI: false)
        var rng = RTRandom(seed: 1)
        let ex = LogicExport.play(lane, lengthPulses: 400, offsetPulses: 0, swing: 50, rng: &rng, diceSeed: 2)
        #expect(same(live, ex.map { (note: UInt8($0.pitch), vel: UInt8($0.value)) }))
        #expect(ex.map(\.at) == [0, 36, 84, 120, 168, 204, 252, 288, 336, 372], "Raster 36/48 bleibt")
        // Einstieg: Platz und Würfelnummer aus der Lage, Rest im Platz.
        for e0 in [0, 35, 36, 83, 84, 167, 168, 170, 399] {
            var at = 0, idx = 0
            while at + (idx % 2 == 0 ? 36 : 48) <= e0 { at += idx % 2 == 0 ? 36 : 48; idx += 1 }
            var rt = TrackRuntime()
            TickKernel.join(&rt, lane: lane, lastPulse: e0, diceSeed: 2)
            var k = RTRandom.keyed(2, idx, 1)
            #expect(rt.fired == idx + 1 && abs(rt.pulseAccumulator - Double(e0 - at)) < 1e-9, "Puls \(e0)")
            #expect(rt.currentStep == k.nextInt(bound: 2))
        }
    }

    /// Gebrochene Steplänge (R9x-03): 19/11 Pulse, fünf Steps; Einstieg an Puls 96 ergibt Würfel Nr. 55 (Grenze bei 95).
    @Test func fractionalLengthJoinsOnTheSameRoll() {
        let e = engine(seed: 42)
        let t = e.patterns[0].tracks[0]
        t.lane.stepCount = 5
        t.lane.stepLengthNumerator = 304; t.lane.stepLengthDenominator = 1056   // in Sechzehnteln
        let lane = e.buildLaneSnapshot(t, meter: e.patterns[0].timeSignature, cacheMIDI: false)
        #expect(abs(lane.pulses(ofStep: 0) - 19.0 / 11.0) < 1e-12)
        var rt = TrackRuntime()
        TickKernel.join(&rt, lane: lane, lastPulse: 95)
        #expect(rt.fired == 56 && rt.currentStep == 0 && rt.pulseAccumulator < 1e-6)
    }

    /// Arrangement-Export (R9x-01): Abschnitt 2 spielt die Zeile aus Pattern B (feste Würfelart, „Fortsetzen“ mit
    /// 96 Pulsen Vorlauf). Export und Tick liefern an denselben Pulsen dieselben Töne und Anschläge.
    @Test func arrangementExportFollowsSourceAndPhase() throws {
        let e = SequencerEngine()
        e.bpm = 120
        for p in e.patterns.prefix(2) { for t in p.tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } } }
        let a = e.patterns[0].tracks[0], b = e.patterns[1].tracks[0]
        b.row = a.row
        a.lane.stepCount = 4
        for i in 0..<4 { a.lane.steps[i].isActive = true; a.lane.steps[i].notes = [60]; a.lane.steps[i].probability = 1 }
        b.lane.stepCount = 16; b.lane.direction = .random
        for i in 0..<16 {
            b.lane.steps[i].isActive = true; b.lane.steps[i].notes = [72 + i % 12]
            b.lane.steps[i].probability = 0.5; b.lane.steps[i].velocity = 100
        }
        b.humanize = Humanize(time: 0, velocity: 20); b.diceSeed = 42
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1),
                                    SongScene(pattern: 0, bars: 1, rows: [SongRowCell(row: a.row, pattern: 1, phase: .resume)])],
                           enabled: true, loops: false))
        // Tick
        final class L: @unchecked Sendable { let lock = NSLock(); var v: [(UInt8, UInt8, UInt64)] = []
            func add(_ n: UInt8, _ x: UInt8, _ t: UInt64) { lock.lock(); v.append((n, x, t)); lock.unlock() } }
        let log = L()
        e.midi._testSendObserver = { b0, b1, b2, _, ts in if b0 & 0xF0 == 0x90, b2 > 0 { log.add(b1, b2, ts) } }
        defer { e.midi._testSendObserver = nil }
        e.setClockMode(.external)
        e.play()
        defer { e.stop() }
        let gap: UInt64 = 20_000_000
        let t0 = mach_absolute_time() + 5_000_000_000
        for p in 0..<192 { e._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap) }
        let tick = log.v.compactMap { n, v, ts -> String? in
            let p = Int((ts &- t0) / gap); return p >= 96 && p < 192 ? "\(p):\(n):\(v)" : nil }
        // Export
        let x = e.renderForLogic()
        let lane = try #require(x.lanes.first)
        let exp = lane.notes.compactMap { n -> String? in
            let p = n.tick / 40; return p >= 96 && p < 192 ? "\(p):\(n.pitch):\(n.velocity)" : nil }
        #expect(!tick.isEmpty && tick.allSatisfy { !$0.contains(":60:") }, "Abschnitt 2 spielt B")
        #expect(tick == exp, "\(tick)\n\(exp)")
    }

    /// Abschnittsende (R9x-04): ein Step, dessen Auslösepuls am Ende liegt, gehört nicht mehr zum Abschnitt.
    @Test func exportStopsAtTheSectionsFirePulse() {
        let e = engine(seed: 0)
        let t = e.patterns[0].tracks[0]
        t.lane.direction = .forward; t.lane.stepCount = 1
        t.lane.stepLengthNumerator = 16; t.lane.stepLengthDenominator = 60      // 1,6 Pulse
        t.lane.steps[0].probability = 1; t.humanize = Humanize()
        let lane = e.buildLaneSnapshot(t, meter: e.patterns[0].timeSignature, cacheMIDI: false)
        var rng = RTRandom(seed: 1)
        let all = LogicExport.play(lane, lengthPulses: 96, offsetPulses: 0, swing: 50, rng: &rng, cutAtFire: true)
        #expect(all.count == 60 && all.allSatisfy { $0.at < 95.5 })
    }

    private final class TLog: @unchecked Sendable { let lock = NSLock(); var v: [(note: UInt8, vel: UInt8, ts: UInt64)] = []
        func add(_ n: UInt8, _ x: UInt8, _ t: UInt64) { lock.lock(); v.append((n, x, t)); lock.unlock() } }

    /// Song über externe Clock fahren; Note-Ons mit Zeitstempel.
    private func drive(_ e: SequencerEngine, pulses: Int, after: ((Int) -> Void)? = nil) -> (TLog, UInt64, UInt64) {
        let log = TLog()
        e.midi._testSendObserver = { b0, b1, b2, _, ts in if b0 & 0xF0 == 0x90, b2 > 0 { log.add(b1, b2, ts) } }
        e.setClockMode(.external)
        e.play()
        let gap: UInt64 = 20_000_000
        let t0 = mach_absolute_time() + 5_000_000_000
        for p in 0..<pulses { e._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap); after?(p) }
        e.stop()
        e.midi._testSendObserver = nil
        return (log, t0, gap)
    }

    /// MIDI-Zeile nur in Abschnitt 2, „Durchlaufend“ (R9y-01): der Export schreibt keine Noten vor ihren Clip.
    @Test func exportKeepsMIDIClipsInsideTheirSection() throws {
        let e = SequencerEngine()
        for p in e.patterns.prefix(2) { for t in p.tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } } }
        let lane = LaneData(stepCount: 1, kind: .midi)
        lane.stepLengthNumerator = 16; lane.stepLengthDenominator = 1
        lane.regions = [MIDIRegion(name: "r", start: 0, length: 3840, notes: [MIDINote(start: 0, length: 100, pitch: 50, velocity: 90)])]
        let m = TrackData(name: "M", lane: lane)
        e.patterns[1].tracks.append(m)
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1),
                                    SongScene(pattern: 0, bars: 1, rows: [SongRowCell(row: m.row, pattern: 1, phase: .continuous)])],
                           enabled: true, loops: false))
        let x = e.renderForLogic()
        let notes = x.lanes.flatMap(\.notes).filter { $0.pitch == 50 }
        #expect(notes.map(\.tick) == [3840])
    }

    /// Gebrochene Steplänge am Szenenwechsel (R9y-02): die Grenze bei Puls 95 gilt in Tick, Einstieg und Export gleich —
    /// Würfel Nr. 55 klingt in beiden noch in Abschnitt 1.
    @Test func fractionalBoundaryAtSceneChangeMatchesExport() throws {
        let e = SequencerEngine()
        e.bpm = 120
        for p in e.patterns.prefix(2) { for t in p.tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } } }
        let a = e.patterns[0].tracks[0], b = e.patterns[1].tracks[0]
        a.lane.stepCount = 5; a.lane.stepLengthNumerator = 304; a.lane.stepLengthDenominator = 1056
        for i in 0..<5 { a.lane.steps[i].isActive = true; a.lane.steps[i].notes = [60 + i]; a.lane.steps[i].probability = 1 }
        a.diceSeed = 42
        b.lane.stepCount = 16; b.lane.steps[0].isActive = true; b.lane.steps[0].notes = [72]; b.lane.steps[0].probability = 1
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 1, bars: 1)], enabled: true, loops: false))
        let (log, _, _) = drive(e, pulses: 192)
        let live = log.v.map { Int($0.note) }
        let x = e.renderForLogic()
        let exp = x.lanes.flatMap(\.notes).sorted { ($0.tick, $0.pitch) < ($1.tick, $1.pitch) }.map(\.pitch)
        #expect(live.filter { $0 < 72 }.count == 56, "Würfel 0…55 in Abschnitt 1")
        #expect(live == exp, "\(live)\n\(exp)")
    }

    /// Patternwechsel „Ende Spur 1“ bei fester Zufallsrichtung mit Gruppen (R9y-04): die Vorschau prüft den Rasterplatz.
    @Test func wrapPreviewUsesTheGrid() throws {
        // Startwert, dessen erste Würfe Step 1, dann Step 0 ergeben.
        var seed: UInt64 = 1
        while true {
            var a = RTRandom.keyed(seed, 0, 1), b = RTRandom.keyed(seed, 1, 1)
            if a.nextInt(bound: 2) == 1 && b.nextInt(bound: 2) == 0 { break }
            seed += 1
        }
        let e = SequencerEngine()
        for p in e.patterns.prefix(2) { for t in p.tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } } }
        let a = e.patterns[0].tracks[0], b = e.patterns[1].tracks[0]
        a.lane.stepCount = 2; a.lane.direction = .random; a.lane.stepGroup = true; a.lane.groups = [3, 4]
        for i in 0..<2 { a.lane.steps[i].isActive = true; a.lane.steps[i].notes = [60 + i]; a.lane.steps[i].probability = 1 }
        a.diceSeed = seed
        b.lane.stepCount = 16; b.lane.steps[0].isActive = true; b.lane.steps[0].notes = [72]; b.lane.steps[0].probability = 1
        e.replaceSwitchOnBar(false)                                      // Wechsel am Ende von Spur 1
        let (log, t0, gap) = drive(e, pulses: 100) { p in if p == 0 { e.switchPattern(1) } }
        let first = try #require(log.v.first { $0.note == 72 })
        #expect((first.ts &- t0) / gap == 36, "B beginnt am ersten Rücksprung (Puls 36)")
    }

    /// Langer Clip (R9z-01): zwei Szenen zu 64 Takten A (1,1 Pulse je Step), dann B. Der Export rechnet Puls für Puls wie
    /// der Tick und verliert den letzten A-Anschlag nicht.
    @Test func longClipExportMatchesTheTick() throws {
        let e = SequencerEngine()
        for p in e.patterns.prefix(2) { for t in p.tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } } }
        let a = e.patterns[0].tracks[0], b = e.patterns[1].tracks[0]
        a.lane.stepCount = 5; a.lane.stepLengthNumerator = 176; a.lane.stepLengthDenominator = 960   // 1,1 Pulse
        for i in 0..<5 { a.lane.steps[i].isActive = true; a.lane.steps[i].notes = [60 + i]; a.lane.steps[i].probability = 1
                         a.lane.steps[i].gate = 0.1 }
        a.diceSeed = 42
        b.lane.stepCount = 16; b.lane.steps[0].isActive = true; b.lane.steps[0].notes = [72]; b.lane.steps[0].probability = 1
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 64), SongScene(pattern: 0, bars: 64), SongScene(pattern: 1, bars: 1)],
                           enabled: true, loops: false))
        let (log, _, _) = drive(e, pulses: 12_300)
        let live = log.v.map { Int($0.note) }
        let exp = e.renderForLogic().lanes.flatMap(\.notes).filter { $0.tick < 12_300 * 40 }
            .sorted { ($0.tick, $0.pitch) < ($1.tick, $1.pitch) }.map(\.pitch)
        #expect(live.count == exp.count && live == exp, "\(live.count) / \(exp.count)")
    }

    /// Freeze-Vorlauf (R9z-02): ein vorgezogener Step bei fester Zufallsrichtung nimmt die Länge seines Rasterplatzes.
    @Test func earliestFeelUsesTheLongestSlot() {
        let e = SequencerEngine()
        e.bpm = 120
        let t = e.patterns[0].tracks[0]
        for i in t.lane.steps.indices { t.lane.steps[i].isActive = false }
        t.lane.stepCount = 2; t.lane.direction = .random; t.lane.stepGroup = true; t.lane.groups = [4, 1]   // 48 und 12 Pulse
        t.lane.steps[1].isActive = true; t.lane.steps[1].nudge = -0.05
        t.diceSeed = 1
        #expect(abs(e.earliestFeel(of: t, meter: e.patterns[0].timeSignature) + 0.05) < 1e-9)
        t.diceSeed = 0
        #expect(abs(e.earliestFeel(of: t, meter: e.patterns[0].timeSignature) + 0.0125) < 1e-9, "lebendig: eigene Länge")
    }

    /// Umschalten auf FEST im Lauf (R9z-03): ab dem Wechsel Raster und Würfel wie bei FEST von Anfang an.
    @Test func switchingToFixedJoinsTheFixedGrid() {
        func make(_ seed: UInt64) -> SequencerEngine {
            let e = SequencerEngine()
            e.bpm = 120
            for t in e.patterns[0].tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } }
            let t = e.patterns[0].tracks[0]
            t.lane.stepCount = 2; t.lane.direction = .random; t.lane.stepGroup = true; t.lane.groups = [3, 4]
            for i in 0..<2 { t.lane.steps[i].isActive = true; t.lane.steps[i].notes = [60 + i]; t.lane.steps[i].probability = 1 }
            t.diceSeed = seed
            return e
        }
        func play(_ e: SequencerEngine, switchAt: Int?) -> [String] {
            let log = TLog()
            e.midi._testSendObserver = { b0, b1, b2, _, ts in if b0 & 0xF0 == 0x90, b2 > 0 { log.add(b1, b2, ts) } }
            defer { e.midi._testSendObserver = nil }
            e.publishSnapshot()
            e._rt1SetupRuntimesForTest()
            let gap = HostTime.nanosToMachTime(UInt64(60.0 / (e.bpm * 24.0) * 1_000_000_000))
            let t0 = mach_absolute_time() + 2_000_000_000
            for p in 0..<400 {
                if p == switchAt { e.patterns[0].tracks[0].diceSeed = 7; e.publishSnapshot() }
                e.clockTick(at: t0 + UInt64(p) * gap)
            }
            return log.v.compactMap { n, _, ts in
                let p = Double(HostTime.machToNanos(ts &- t0)) / Double(HostTime.machToNanos(gap))
                return p >= 61 ? "\(Int(p.rounded())):\(n)" : nil
            }
        }
        let switched = play(make(0), switchAt: 61)
        let fixed = play(make(7), switchAt: nil)
        #expect(!fixed.isEmpty && switched == fixed, "\(switched)\n\(fixed)")
    }

    /// Taktartwechsel (R9za-01): dieselbe Spur in 4/4, dann in 3/4 („Durchlaufend“). Der Tick steigt im neuen Raster neu
    /// ein; der Export darf den alten Zustand nicht fortschreiben.
    @Test func exportRejoinsAcrossAMeterChange() throws {
        let e = SequencerEngine()
        for p in e.patterns.prefix(2) { for t in p.tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } } }
        e.patterns[1].timeSignature = TimeSignature(numerator: 3, denominator: 4)
        let a = e.patterns[0].tracks[0]
        a.lane.stepCount = 2; a.lane.stepGroup = true
        for i in 0..<2 { a.lane.steps[i].isActive = true; a.lane.steps[i].notes = [60 + i]; a.lane.steps[i].probability = 1 }
        a.diceSeed = 5
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1),
                                    SongScene(pattern: 1, bars: 1, rows: [SongRowCell(row: a.row, pattern: 0, phase: .continuous)])],
                           enabled: true, loops: false))
        let (log, t0, gap) = drive(e, pulses: 168)
        let live = log.v.map { "\(Int(((Double($0.ts &- t0) / Double(gap))).rounded())):\($0.note)" }
        let exp = e.renderForLogic().lanes.flatMap(\.notes).filter { $0.tick < 168 * 40 }
            .sorted { $0.tick < $1.tick }.map { "\($0.tick / 40):\($0.pitch)" }
        #expect(live == exp, "\(live)\n\(exp)")
        #expect(exp == ["0:60", "144:60"])
    }

    /// Stumme lebendige Spur (R9za-07): nach dem Advance keine Würfe — der Export gleicht der Spur ohne aktiven Step.
    @Test func mutedTracksDoNotDrawInTheExport() {
        func export(_ muted: Bool) -> [Int] {
            let e = SequencerEngine()
            for t in e.patterns[0].tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } }
            let a = e.patterns[0].tracks[0], b = e.patterns[0].tracks[1]
            a.lane.stepCount = 1; b.lane.stepCount = 1
            a.lane.steps[0].isActive = muted; a.lane.steps[0].notes = [50]; a.lane.steps[0].probability = 0.5
            a.isMuted = muted
            b.lane.steps[0].isActive = true; b.lane.steps[0].notes = [70]; b.lane.steps[0].probability = 0.5
            return e.renderForLogic().lanes.flatMap(\.notes).map(\.tick)
        }
        #expect(export(true) == export(false))
    }

    /// Vorschau beim Umschalten auf FEST (R9za-04): am ersten Tick mit dem neuen Snapshot rechnet sie mit dem neuen Raster.
    @Test func wrapPreviewFollowsTheDiceSwitch() throws {
        var seed: UInt64 = 1
        while true { var k = RTRandom.keyed(seed, 2, 1); if k.nextInt(bound: 2) == 0 { break }; seed += 1 }
        let e = SequencerEngine()
        for p in e.patterns.prefix(2) { for t in p.tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } } }
        let a = e.patterns[0].tracks[0], b = e.patterns[1].tracks[0]
        a.lane.stepCount = 2; a.lane.direction = .random; a.lane.stepGroup = true; a.lane.groups = [3, 4]
        for i in 0..<2 { a.lane.steps[i].isActive = true; a.lane.steps[i].notes = [60 + i]; a.lane.steps[i].probability = 1 }
        b.lane.stepCount = 16; b.lane.steps[0].isActive = true; b.lane.steps[0].notes = [72]; b.lane.steps[0].probability = 1
        e.replaceSwitchOnBar(false)
        let (log, t0, gap) = drive(e, pulses: 130) { p in
            if p == 60 { a.diceSeed = seed; e.switchPattern(1); e.publishSnapshot() }
        }
        let first = try #require(log.v.first { $0.note == 72 })
        #expect((first.ts &- t0) / gap == 84, "erster fester Rücksprung auf Step 0")
        #expect(!log.v.contains { ($0.ts &- t0) / gap == 84 && $0.note < 72 }, "kein A-Anschlag auf Puls 84")
    }

    @Test func fileKeyIsOptional() throws {
        let t = TrackData(name: "a", midiChannel: 1)
        #expect(!String(decoding: try JSONEncoder().encode(t), as: UTF8.self).contains("dice"))
        t.diceSeed = TrackData.newDiceSeed()
        let back = try JSONDecoder().decode(TrackData.self, from: try JSONEncoder().encode(t))
        #expect(back.diceSeed == t.diceSeed && back.diceSeed != 0)
        #expect(t.freshCopy().diceSeed == t.diceSeed)
        // Zu großer Startwert: lebendig.
        var json = String(decoding: try JSONEncoder().encode(t), as: UTF8.self)
        json = json.replacingOccurrences(of: "\"dice\":\(t.diceSeed)", with: "\"dice\":18446744073709551615")
        #expect(try JSONDecoder().decode(TrackData.self, from: Data(json.utf8)).diceSeed == 0)
    }

    @Test func rerollIsAnUndoStep() {
        let t = TrackData(name: "a", midiChannel: 1)
        let um = UndoManager()
        ModelWriter().apply(.setDiceSeed(trackID: t.id, old: 0, new: 42), to: t, undoManager: um)
        #expect(t.diceSeed == 42)
        um.undo()
        #expect(t.diceSeed == 0)
        um.redo()
        #expect(t.diceSeed == 42)
    }
}
