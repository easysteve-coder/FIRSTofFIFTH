import Testing
import Foundation
import Atomics
@testable import VintageSequencer

// v1.20.44 — Codex-Prüfung 5: Geräteuhr stetig, Durchlaufnaht der Aufnahme, verspätete und
// verfrühte Taktanker, Lesepunkt in allen Abspielarten, Startgatter des Mithörens.

private let sr = 1000.0
private let tps = AudioLoopCore.hostTicksPerSecond
private let tpf = tps / sr
private let barTicks = UInt64(2.0 * tps)          // 120 BPM, 1 Takt = 2 s = 2000 Frames

/// Reproduzierbarer Zufall (Tests mit Seed, R5-Testbefund).
private struct SeededRandom {
    var state: UInt64
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(1 << 53)
    }
}

@Suite(.serialized) struct AudioTimelineTests {

    // MARK: Geräteuhr

    /// Blöcke grenzen lückenlos aneinander, auch bei Zittern und wechselnden Paketgrößen
    /// (Adriaensen: Blockbeginn = Ende des vorigen, Codex R5-02).
    @Test(arguments: [UInt64(1), 7, 42])
    func deviceClockMappingIsContinuous(seed: UInt64) {
        let sr = 48_000.0, nominal = tps / sr, real = nominal * 1.00005
        var rnd = SeededRandom(state: seed)
        var clock = DeviceClock()
        let sizes = [512, 4096, 256, 512, 1024]
        var sample = 0.0, prevEnd: Double?
        var worstGap = 0.0, worstPhase = 0.0
        for k in 0..<3_000 {
            let n = sizes[k % sizes.count]
            let trueHost = 1e12 + sample * real
            let jitter = (rnd.next() * 6 - 3) * nominal
            let m = clock.smooth(sampleTime: sample, sampleValid: true, host: UInt64(trueHost + jitter),
                                 frames: n, nominal: nominal, ticksPerSecond: tps)
            if k > 0 { #expect(!m.discontinuity) }
            if let e = prevEnd { worstGap = max(worstGap, abs(Double(m.host) - e)) }
            prevEnd = Double(m.host) + m.ticksPerFrame * Double(n)
            if k > 1_500 { worstPhase = max(worstPhase, abs(Double(m.host) - trueHost) / nominal) }
            sample += Double(n)
        }
        #expect(worstGap <= 2, "Lücke/Überlapp zwischen Blöcken \(worstGap) Ticks")
        // 4096er Pakete mit ±3 Frames Zittern: wenige Messpunkte je Sekunde, Rest ≈ 2 Frames
        // (≈ 40 µs) — die Stetigkeit oben ist der Vertrag, nicht dieser Absolutwert.
        #expect(worstPhase < 3, "Blockbeginn \(worstPhase) Frames daneben")
        #expect(clock.resets == 0)
    }

    /// Lücke im Sample-Zähler und grober Sprung: als Diskontinuität gemeldet.
    @Test func deviceClockReportsDiscontinuity() {
        let nominal = tps / 48_000.0
        var clock = DeviceClock()
        let first = clock.smooth(sampleTime: 0, sampleValid: true, host: 1_000_000_000_000,
                                 frames: 512, nominal: nominal, ticksPerSecond: tps)
        #expect(first.discontinuity, "erster Block beginnt neu")
        for k in 1..<10 {
            let m = clock.smooth(sampleTime: Double(k * 512), sampleValid: true,
                                 host: UInt64(1e12 + Double(k * 512) * nominal),
                                 frames: 512, nominal: nominal, ticksPerSecond: tps)
            #expect(!m.discontinuity)
        }
        let gap = clock.smooth(sampleTime: 30 * 512, sampleValid: true, host: UInt64(1e12 + 30 * 512 * nominal),
                               frames: 512, nominal: nominal, ticksPerSecond: tps)
        #expect(gap.discontinuity && clock.resets == 1)
        let bad = clock.smooth(sampleTime: 31 * 512, sampleValid: true, host: 5,
                               frames: 512, nominal: .nan, ticksPerSecond: tps)
        #expect(bad.discontinuity, "ungültige Nennrate")
    }

    // MARK: Aufnahme

    private struct Rig {
        let clock = BarClock()
        let core: AudioLoopCore
        let st: AudioLoopStorage
        let buf = UnsafeMutablePointer<Float>.allocate(capacity: 100)
        let ptrs = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: 1)
        var host: UInt64
        let anchors: [UInt64]
        var published = 0
        init(bars: Int, anchors: [UInt64], start: UInt64) throws {
            clock.beginSession()
            core = AudioLoopCore(barClock: clock)
            st = try #require(AudioLoopStorage(bars: bars, sampleRate: sr, bpm: 120))
            core.bind(st)
            core.configure(AudioLoopSettings(), latencyFrames: 0, sampleRate: sr)
            self.anchors = anchors
            ptrs[0] = buf
            host = start
            publishAhead()
        }
        /// Anker wie der Tick: einen Takt im Voraus (der Ring hält vier).
        mutating func publishAhead() {
            while published < anchors.count, published < 2 || anchors[published] <= host &+ barTicks / 2 {
                clock.publish(bar: published, host: anchors[published]); published += 1
            }
        }
        func free() { buf.deallocate(); ptrs.deallocate() }
        mutating func feed(until h: UInt64, rate: Double, value: (UInt64) -> Float) {
            while host < h {
                publishAhead()
                for f in 0..<100 { buf[f] = value(host &+ UInt64(Double(f) * tpf * rate)) }
                core.consumeInput(host: host, frames: 100, sampleRate: sr, rateScalar: rate,
                                  channels: ptrs, channelCount: 1)
                host += UInt64(100 * tpf * rate)
            }
        }
    }

    /// Overdub über die Loop-Naht: Positionen vor dem Taktbeginn gehören dem alten Durchlauf.
    /// Loop-UNDO nimmt genau den letzten Durchlauf zurück — auch den Frame direkt vor der Naht
    /// (bis v1.20.43 unter der neuen Epoche gesichert, Codex R5-01).
    @Test(arguments: [0.9997, 1.0, 1.0003])
    func overdubAcrossSeamUndoesOnlyLastPass(rate: Double) throws {
        let h0: UInt64 = 1_000_000_000
        for phase in 0..<5 {
            let anchors = (0..<6).map { h0 + UInt64($0) * barTicks }
            var rig = try Rig(bars: 1, anchors: anchors, start: h0 + UInt64(Double(phase) * tpf / 5))
            defer { rig.free() }
            let seam2 = anchors[2]
            rig.core.setRecording(true)
            // Takt 0 scharf, Takt 1 = Durchlauf A (0,5), Takt 2 = Durchlauf B (0,25).
            rig.feed(until: anchors[2] + barTicks / 2, rate: rate) { $0 < seam2 ? 0.5 : 0.25 }
            rig.core.setRecording(false)                       // endet am Anfang von Takt 3
            rig.feed(until: anchors[4], rate: rate) { $0 < seam2 ? 0.5 : 0.25 }
            #expect(rig.core.state == .idle)
            #expect(rig.core.recordResyncs == 0)
            let total = rig.st.frames
            let fade = AudioLoopCore.fadeFrames + 2
            // Nach dem Take: Mitte = A + B.
            #expect(abs(rig.st.left[total / 2] - 0.75) < 1e-6)
            let undone = try #require(rig.core.undoSwapped(), "Undo verfügbar")
            // Vor B: überall A (außer Einblenden am Anfang), auch der letzte Frame.
            var bad: [Int] = []
            for i in fade..<total where abs(undone.left[i] - 0.5) > 0.26 || undone.left[i] < 0.24 { bad.append(i) }
            #expect(bad.isEmpty, "Phase \(phase): falscher Stand nach Undo \(bad.prefix(6))")
            #expect(undone.left[total - 1] > 0.24, "Phase \(phase): Frame vor der Naht gehört A")
            for i in fade..<(total - 2) { if abs(undone.left[i] - 0.5) > 1e-6 { bad.append(i) } }
            #expect(bad.isEmpty, "Phase \(phase): A nicht unverändert \(bad.prefix(6))")
        }
    }

    /// Taktanker einige Frames zu spät oder zu früh (verspäteter Tick): keine Lücke, kein
    /// doppelter Frame, kein Neuansatz (Codex R5-03).
    @Test(arguments: [-4, 4, 20])
    func shiftedBarAnchorLeavesNoHoleOrDouble(shiftFrames: Int) throws {
        let h0: UInt64 = 2_000_000_000
        var anchors = (0..<6).map { h0 + UInt64($0) * barTicks }
        let shift = Int64(Double(shiftFrames) * tpf)
        anchors[2] = UInt64(Int64(anchors[2]) + shift)      // Beginn Takt 2 verschoben (mitten im Take)
        var rig = try Rig(bars: 4, anchors: anchors, start: h0 + UInt64(tpf / 3))
        defer { rig.free() }
        rig.core.setRecording(true)                         // Takt 0 scharf, Aufnahme ab Takt 1
        rig.feed(until: anchors[2] + barTicks / 2, rate: 1.0) { _ in 0.5 }
        rig.core.setRecording(false)                        // endet am Loopanfang (Takt 4)
        rig.feed(until: anchors[4] + barTicks / 4, rate: 1.0) { _ in 0.5 }
        #expect(rig.core.state == .idle)
        #expect(rig.core.recordResyncs == 0, "kein Neuansatz")
        let f = AudioLoopCore.fadeFrames + 2
        var bad: [Int] = []
        for i in (2000 + f)..<(rig.st.frames - f) where abs(rig.st.left[i] - 0.5) > 1e-6 { bad.append(i) }
        #expect(bad.isEmpty, "Verschiebung \(shiftFrames): Frames ≠ 0,5 \(bad.prefix(8))")
    }

    /// Beginn und Ende einer Aufnahme gelten am veröffentlichten Anker, nicht an der
    /// Fortrechnung: ein 20 Frames später Anker startet/beendet den Take dort (Codex R6-04).
    @Test func takeStartsAndEndsAtThePublishedAnchor() throws {
        let h0: UInt64 = 4_000_000_000
        var anchors = (0..<6).map { h0 + UInt64($0) * barTicks }
        let late = UInt64(20 * tpf)
        anchors[1] += late                                  // Beginn (scharf → Aufnahme)
        anchors[4] += late                                  // Ende (Loopanfang beim Beenden)
        var rig = try Rig(bars: 2, anchors: anchors, start: h0 + UInt64(tpf / 3))
        defer { rig.free() }
        // Vor dem echten Beginn und nach dem echten Ende 0,9 am Eingang, dazwischen 0,5.
        let value: (UInt64) -> Float = { h in h >= anchors[1] && h < anchors[4] ? 0.5 : 0.9 }
        rig.core.setRecording(true)
        rig.feed(until: anchors[3] + barTicks / 2, rate: 1.0, value: value)
        rig.core.setRecording(false)                        // endet am Anfang von Takt 4
        rig.feed(until: anchors[5], rate: 1.0, value: value)
        #expect(rig.core.state == .idle)
        // Takt 1 und 3 → Positionen 2000…3999 (zweimal 0,5), Takt 2 → 0…1999 (einmal).
        var bad: [Int] = []
        for i in 0..<rig.st.frames where rig.st.left[i] > 1.0 + 1e-5 { bad.append(i) }
        for i in 70..<1990 where abs(rig.st.left[i] - 0.5) > 1e-5 { bad.append(i) }
        #expect(bad.isEmpty, "0,9 von außerhalb des Takes oder falsche Summe: \(bad.prefix(8))")
        #expect(rig.core.barJumpMaxForTest >= 19, "Ankerabweichung gemessen")
    }

    /// Taktmarken fallen aus (mehr als ein Takt ohne Anker): die Aufnahme endet sauber statt
    /// unbegrenzt zu warten (Codex R7-06).
    @Test func takeEndsWhenBarAnchorsStop() throws {
        let h0: UInt64 = 6_000_000_000
        let anchors = (0..<3).map { h0 + UInt64($0) * barTicks }   // nach Takt 2 keine Anker mehr
        var rig = try Rig(bars: 4, anchors: anchors, start: h0)
        defer { rig.free() }
        rig.core.setRecording(true)
        rig.feed(until: anchors[2] + 3 * barTicks, rate: 1.0) { _ in 0.5 }
        #expect(rig.core.state == .idle)
        #expect(rig.core.recordAborts == 1)
        #expect(rig.core.canUndo, "der geschriebene Teil ist ein Schritt")
    }

    /// Neue Transportsitzung mit denselben Taktnummern: der alte Take endet, bevor ein Frame
    /// der neuen Sitzung geschrieben wird (Codex R8-05).
    @Test func newSessionEndsTheTake() throws {
        let h0: UInt64 = 7_000_000_000
        let anchors = (0..<3).map { h0 + UInt64($0) * barTicks }
        var rig = try Rig(bars: 4, anchors: anchors, start: h0)
        defer { rig.free() }
        rig.core.setRecording(true)
        rig.feed(until: anchors[1] + barTicks / 2, rate: 1.0) { _ in 0.5 }
        #expect(rig.core.state == .recording)
        // Stopp/Neustart zwischen zwei Eingangsblöcken: neue Sitzung, Takt 0 und 1 neu.
        rig.clock.beginSession()
        let h1 = rig.host
        // Erster beobachteter Frame der neuen Sitzung in Takt 1 — derselbe Takt wie der alte
        // Take, kein Rücksprung: nur die Sitzungsnummer beendet ihn (Gegenprobe R9-02).
        rig.clock.publish(bar: 0, host: h1 - barTicks - barTicks / 2)
        rig.clock.publish(bar: 1, host: h1 - barTicks / 2)
        rig.feed(until: h1 + barTicks, rate: 1.0) { _ in 0.9 }
        #expect(rig.core.state == .idle)
        #expect(rig.core.recordAborts == 1)
        var bad = 0
        for i in 0..<rig.st.frames where rig.st.left[i] > 0.5 + 1e-5 { bad += 1 }
        #expect(bad == 0, "\(bad) Frames aus der neuen Sitzung im alten Take")
    }

    /// Diskontinuität der Geräteuhr: die Aufnahme interpoliert nicht über die Lücke.
    @Test func recordingDoesNotInterpolateAcrossClockReset() throws {
        let h0: UInt64 = 3_000_000_000
        let anchors = (0..<4).map { h0 + UInt64($0) * barTicks }
        var rig = try Rig(bars: 1, anchors: anchors, start: h0)
        defer { rig.free() }
        rig.core.setRecording(true)
        rig.feed(until: anchors[1] + barTicks / 4, rate: 1.0) { _ in 0.5 }
        // Lücke von 30 Frames mit Neuansatz der Uhr: Positionen dazwischen bleiben leer.
        rig.host += UInt64(30 * tpf)
        rig.buf.update(repeating: 0.5, count: 100)
        rig.core.consumeInput(host: rig.host, frames: 100, sampleRate: sr, discontinuity: true,
                              channels: rig.ptrs, channelCount: 1)
        #expect(rig.core.inputClockResets == 1)
        let gapStart = Int(Double(rig.host - anchors[1]) / tpf) - 30
        var filled = 0
        for i in (gapStart + 2)..<(gapStart + 28) where rig.st.left[i] != 0 { filled += 1 }
        #expect(filled == 0, "\(filled) Frames über die Lücke interpoliert")
    }

    // MARK: Wiedergabe

    /// Rückwärts mit Drift: Lesepunkt fraktional wie vorwärts — keine Wiederholung, kein Sprung
    /// (bis v1.20.43 nur vorwärts, Codex R5-05).
    @Test(arguments: [1.0005, 0.9995])
    func reversePlaybackUnderDriftIsContinuous(rate: Double) throws {
        let clock = BarClock(); clock.beginSession()
        let core = AudioLoopCore(barClock: clock)
        let st = try #require(AudioLoopStorage(bars: 2, sampleRate: sr, bpm: 120))
        for i in 0..<st.frames { st.left[i] = Float(i); st.right[i] = 0 }
        core.bind(st)
        var ls = AudioLoopSettings(); ls.play.mode = .reverse
        core.configure(ls, latencyFrames: 0, sampleRate: sr)
        let h0: UInt64 = 5_000_000_000
        for b in 0..<4 { clock.publish(bar: b, host: h0 + UInt64(b) * barTicks) }
        core.markActive(tickTime: h0, spanTicks: 10 * barTicks, epoch: core.occupancyEpoch)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 100); defer { l.deallocate() }
        let r = UnsafeMutablePointer<Float>.allocate(capacity: 100); defer { r.deallocate() }
        var host = h0 + UInt64(tpf / 3)
        var out: [Float] = []
        while out.count < 3_600 {
            core.renderOutput(host: host, frames: 100, sampleRate: sr, rateScalar: rate, l: l, r: r)
            out.append(contentsOf: UnsafeBufferPointer(start: l, count: 100))
            host += UInt64(100 * tpf * rate)
        }
        var worst: Float = 0
        for i in 1..<out.count {
            let step = out[i - 1] - out[i]                   // rückwärts: fallend
            guard step > -100 else { continue }              // Umlauf
            worst = max(worst, abs(step - 1))
        }
        #expect(worst <= 0.00101, "größte Abweichung der Lesegeschwindigkeit \(worst)")
        #expect(core.driftSlips == 0)
    }

    // MARK: Mithören

    /// Startgatter: bis die Reserve im Ring liegt, Stille; danach kein Leerlauf in der Phase
    /// zweier Ausgangsaufrufe je Eingangspaket (Codex R5-06).
    @Test func monitorWaitsForReserveBeforeReading() throws {
        let core = AudioLoopCore(barClock: BarClock())
        var s = AudioLoopSettings(); s.monitor = true
        core.configure(s, latencyFrames: 0, sampleRate: sr)
        let inBuf = UnsafeMutablePointer<Float>.allocate(capacity: 512); defer { inBuf.deallocate() }
        inBuf.update(repeating: 0.25, count: 512)
        let ptrs = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: 1)
        defer { ptrs.deallocate() }
        ptrs[0] = inBuf
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 256); defer { l.deallocate() }
        let r = UnsafeMutablePointer<Float>.allocate(capacity: 256); defer { r.deallocate() }
        // Eingang 512 je Paket, Ausgang 256 je Aufruf: zwei Ausgaben je Eingang.
        for k in 0..<4_000 {
            if k % 2 == 0 { core.consumeInput(host: 1, frames: 512, sampleRate: sr, channels: ptrs, channelCount: 1) }
            core.renderOutput(host: 0, frames: 256, sampleRate: sr, l: l, r: r)
        }
        #expect(core.monitorUnderrunFrames == 0, "kein Leerlauf (\(core.monitorUnderrunFrames) Frames)")
        #expect(abs(l[128] - 0.25) < 1e-6, "Signal läuft durch")
        #expect(core.monitorFill <= 512 + 256 + 64 + 64, "Verzögerung ≈ Reserve, nicht \(core.monitorFill)")
    }
}

// v1.20.45/47 — Absturz des Plug-in-Hosts beim Live-Spiel (iMac 2026-11-22): Messung je Block,
// Spielhilfen vom Keyboard ausgedünnt (die Obergrenze aus v1.20.45/46 ist wieder entfernt).
@Suite struct AUEventBudgetTests {
    /// Seit v1.20.47 ohne Obergrenze: alles Fällige geht im selben Block in Reihenfolge hinaus;
    /// die Messung zählt die tatsächlichen Aufrufe.
    @Test func allDueMIDIGoesOutInOrderAndIsMeasured() {
        let q = AUEventQueue()
        q.setActive(true)
        for k in 0..<150 { _ = q.pushLive(0x90, UInt8(k % 128), 100) }
        var got: [UInt32] = []
        q.render(hostStart: 1_000, hostValid: true, frames: 512, ticksPerFrame: 1) { _, p in got.append(p) }
        #expect(got.count == 150)
        #expect(got.map { ($0 >> 8) & 0x7F } == (0..<150).map { UInt32($0 % 128) }, "Reihenfolge")
        #expect(q.peakEmits.load(ordering: .relaxed) == 150 && q.peakFrames.load(ordering: .relaxed) == 512)
    }

    @Test func liveBendAndPressureAreThinnedNotNotes() {
        let q = AUEventQueue()
        q.setActive(true)
        _ = q.pushLive(0x90, 60, 100)
        for v in 0..<40 { _ = q.pushLive(0xE0, 0, UInt8(v)); _ = q.pushLive(0xD0, UInt8(v), 0) }
        _ = q.pushLive(0x80, 60, 0)
        var got: [UInt32] = []
        q.render(hostStart: 1_000, hostValid: true, frames: 512, ticksPerFrame: 1) { _, p in got.append(p) }
        let kinds = got.map { UInt8(truncatingIfNeeded: $0) & 0xF0 }
        #expect(kinds == [0x90, 0xE0, 0xD0, 0x80], "\(kinds)")
        #expect((got[1] >> 16) & 0x7F == 39, "letzter Wert des Tonhöhenrads")
    }

    /// Zustandsregler (RPN-Auswahl, Data Entry, Bank) werden nie zusammengefasst (Codex R6-02).
    @Test func stateControllersAreNeverThinned() {
        let q = AUEventQueue()
        q.setActive(true)
        let seq: [(UInt8, UInt8, UInt8)] = [(0xB0, 101, 0), (0xB0, 100, 0), (0xB0, 6, 12),
                                            (0xB0, 101, 127), (0xB0, 100, 127), (0xB0, 0, 1), (0xB0, 0, 2),
                                            (0xB1, 1, 10), (0xB0, 1, 20), (0xB0, 1, 30)]
        for m in seq { _ = q.pushLive(m.0, m.1, m.2) }
        var got: [UInt32] = []
        q.render(hostStart: 1_000, hostValid: true, frames: 512, ticksPerFrame: 1) { _, p in got.append(p) }
        // Nur die beiden Modulationsrad-Werte auf Kanal 1 werden zu einem; Kanal 2 bleibt getrennt.
        let want = seq.prefix(8).map { AUEvent.pack($0.0, $0.1, $0.2) } + [AUEvent.pack(0xB0, 1, 30)]
        #expect(got == want)
    }

    /// Drum-Gruppe: die Messung zählt die Choke-Offs mit.
    @Test func drumChokeCallsAreMeasured() {
        let q = AUEventQueue()
        q.setActive(true)
        var keys = [UInt8](repeating: 0, count: 128)
        for k in 40..<48 { keys[k] = 1 }                    // Gruppe 1 mit 8 Tasten
        q.setDrumMap(DrumMap(keys: keys))
        for _ in 0..<5 { _ = q.pushLive(0x90, 42, 100) }   // je Anschlag 8 Offs + On = 9
        var calls = 0
        q.render(hostStart: 1_000, hostValid: true, frames: 512, ticksPerFrame: 1) { _, _ in calls += 1 }
        #expect(calls == 45 && q.peakEmits.load(ordering: .relaxed) == 45)
    }
}
