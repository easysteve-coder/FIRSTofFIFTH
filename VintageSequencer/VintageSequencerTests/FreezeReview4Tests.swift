import Testing
import Foundation
import Atomics
@testable import VintageSequencer

// v1.20.120 — Nachprüfung 29d: Auslöser tragen ihre Belegung bis zur Stimme; Lage und Material
// bestimmt der Take derselben Belegung (Suite von FreezeTests, seriell).
extension FreezeTests {

    private func ramp(_ n: Int, preroll: Int, fpp: Double, patterns: [Int]) -> FreezeTake {
        let a = (0..<n).map { Float($0 + 1) }
        var audio: [Int: (l: [Float], r: [Float], contentEnd: Int)] = [:]
        for p in patterns { audio[p] = (a, a, n) }
        return FreezeTake(sampleRate: 48_000, framesPerPulse: fpp, prerollFrames: preroll, audio: audio)
    }

    private func render4(_ core: FreezeCore, host: UInt64, frames: Int = 256) -> [Float] {
        var l = [Float](repeating: 0, count: frames), r = l
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            core.render(host: host, ticksPerFrame: 1000, sampleRate: 48_000, frames: frames, l: lp.baseAddress!, r: rp.baseAddress!)
        } }
        return l
    }

    // R29d-01: ein angenommener A-Start, danach wird B gebunden — B startet dadurch nicht.
    @Test func oldStartNeverStartsTheNewTake() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        let ea = core.bind(ramp(4000, preroll: 0, fpp: 100, patterns: [0]))
        core.pushStart(pattern: 0, value: -1, at: 1_000_000, epoch: ea)
        var once = true
        core.queue._afterCountersLoaded = {
            guard once else { return }
            once = false
            core.bind(self.ramp(4000, preroll: 0, fpp: 100, patterns: [0]))   // nach dem Annehmen von A
        }
        _ = render4(core, host: 1_000_000)
        core.queue._afterCountersLoaded = nil
        let second = render4(core, host: 1_256_000)
        #expect(second.allSatisfy { $0 == 0 }, "kein Start in B durch eine A-Meldung")
        #expect(core.started.load(ordering: .relaxed) == 0)
    }

    // R29d-02: Pattern nur in B, Einstieg mitten in der Schleife, andere Geometrie als A —
    // Lage nach B (Vorlauf, Frames je Puls) plus der still verstrichenen Zeit.
    @Test func newTakesStartUsesItsOwnGeometry() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        core.bind(ramp(4000, preroll: 0, fpp: 100, patterns: [0]))
        var once = true
        core.queue._afterCountersLoaded = {
            guard once else { return }
            once = false
            let e = core.bind(self.ramp(8000, preroll: 20, fpp: 50, patterns: [3]))
            core.pushStart(pattern: 3, value: 4, at: 1_000_000, epoch: e)   // Puls 4
        }
        let first = render4(core, host: 1_000_000)
        core.queue._afterCountersLoaded = nil
        #expect(first.allSatisfy { $0 == 0 } && core.missing.load(ordering: .relaxed) == 0, "A verwirft nichts")
        let second = render4(core, host: 1_256_000)
        // Lage: Vorlauf 20 + 4 · 50 = 220, dazu 256 still verstrichene Frames → Frame 476 = Wert 477.
        #expect(second[0] == 477, "\(second[0])")
    }

    // R29d-02: ohne Take (nil) eingereihter B-Start geht nicht verloren.
    // Ab v1.20.128: ein Block ohne Take entnimmt nichts; der Start wartet in der Warteschlange und
    // klingt im ersten Block mit Take an seiner Lage.
    @Test func startWithoutTakeWaitsForIt() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        _ = render4(core, host: 744_000)
        let e = core.bind(ramp(4000, preroll: 0, fpp: 100, patterns: [0]))
        core.pushStart(pattern: 0, value: -1, at: 1_000_000, epoch: e)
        let first = render4(core, host: 1_000_000)
        #expect(first[0] == 1, "\(first[0])")
    }

    // R29e-03: verdecktes Material verdrängt keine sichtbare Note; Cache bis zur Änderung.
    @Test func hiddenMaterialDoesNotHideAudibleNotes() {
        let l = LaneData(stepCount: 1, kind: .midi)
        l.stepLengthNumerator = 16; l.stepLengthDenominator = 1                 // Schleife 3840 Ticks
        let hidden = (0..<MIDITime.maxNotesPerRegion).map { MIDINote(start: 4000 + $0 % 3000, length: 5, pitch: 60, velocity: 100) }
        let count = MIDITime.maxScanNotesPerLane / MIDITime.maxNotesPerRegion + 1
        var regions = (0..<count).map { MIDIRegion(name: "\($0)", start: 0, length: 7680, notes: hidden) }
        regions.append(MIDIRegion(name: "hörbar", start: 960, length: 960, notes: [MIDINote(start: 0, length: 40, pitch: 72, velocity: 100)]))
        l.regions = regions
        let t0 = DispatchTime.now().uptimeNanoseconds
        let r = l.midiEventsBudgeted()
        let ms = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
        #expect(!r.scanCapped && r.dropped == 0 && r.events.map(\.pitch) == [72], "\(r.events.count)")
        try? String(format: "Verdeckt %d Noten + 1 hörbare: Bau %.1f ms\n", count * MIDITime.maxNotesPerRegion, ms)
            .write(toFile: NSTemporaryDirectory() + "fof-midi-scan.txt", atomically: true, encoding: .utf8)
        let again = l.midiEventsBudgeted()
        #expect(again.events == r.events, "aus dem Cache")
        l.stepLengthNumerator = 32                                             // andere Schleife: neu gebaut
        #expect(l.midiEventsBudgeted().events.count > 1)
        // Export füllt keinen Cache.
        let e = LaneData(stepCount: 1, kind: .midi)
        e.regions = [MIDIRegion(name: "x", start: 0, length: 960, notes: [MIDINote(start: 0, length: 40, pitch: 60, velocity: 1)])]
        _ = e.midiEventsBudgeted(cache: false)
        #expect(e.midiBudgetCache == nil)
    }

    // R29e-01: nur die zuletzt berechtigte Quelle entnimmt und schreibt Stimmen fort.
    @Test func onlyTheAuthorizedSourceRenders() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        let old = core.authorizeNewSource()
        let e = core.bind(ramp(4000, preroll: 0, fpp: 100, patterns: [0]))
        core.pushStart(pattern: 0, value: -1, at: 1_000_000, epoch: e)
        let new = core.authorizeNewSource()
        var l = [Float](repeating: 0, count: 256), r = l
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            core.render(host: 1_000_000, ticksPerFrame: 1000, sampleRate: 44_100, frames: 256, l: lp.baseAddress!, r: rp.baseAddress!, source: old)
        } }
        #expect(l.allSatisfy { $0 == 0 } && core.started.load(ordering: .relaxed) == 0 && core.missing.load(ordering: .relaxed) == 0,
                "alte Quelle berührt nichts")
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            core.render(host: 1_000_000, ticksPerFrame: 1000, sampleRate: 48_000, frames: 256, l: lp.baseAddress!, r: rp.baseAddress!, source: new)
        } }
        #expect(l[0] == 1 && core.started.load(ordering: .relaxed) == 1, "genau ein Start aus der neuen Quelle")
    }

    // R29e-02: zwei Starts im selben Block — der Ausklang des ersten bleibt (wie über zwei Blöcke).
    @Test func tailSurvivesASecondStartInTheSameBlock() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        let a = (0..<4000).map { Float($0 + 1) }
        let e = core.bind(FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, 100)]))
        core.pushStart(pattern: 0, value: -1, at: 1_000_000, epoch: e)
        core.pushStart(pattern: 0, value: -1, at: 1_256_000, epoch: e)
        let out = render4(core, host: 1_000_000, frames: 512)
        #expect(out[300] == 301 + 45, "Ausklang des ersten plus neuer Start: \(out[300])")
    }

    // R29e-05: B wird nach dem Annehmen des A-Starts gebunden — die Stimme behält As Belegung.
    @Test func acceptedOldStartKeepsItsEpoch() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        let ea = core.bind(ramp(4000, preroll: 0, fpp: 100, patterns: [0]))
        core.pushStart(pattern: 0, value: -1, at: 1_000_000, epoch: ea)
        var once = true
        core._afterQueueRender = {
            guard once else { return }
            once = false
            core.bind(self.ramp(4000, preroll: 0, fpp: 100, patterns: [0]))
        }
        _ = render4(core, host: 1_000_000)
        core._afterQueueRender = nil
        let second = render4(core, host: 1_256_000)
        #expect(second.allSatisfy { $0 == 0 }, "B startet nicht durch eine angenommene A-Meldung")
    }
}
