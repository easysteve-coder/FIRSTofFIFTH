import Testing
import Foundation
import Atomics
@testable import VintageSequencer

// v1.20.122 — Nachprüfung 29f: Freeze-Stimmen in Host-Zeit; ein Block, der nicht ausgeben kann, ändert
// keine Stimme (Suite von FreezeTests, seriell).
extension FreezeTests {

    private func take5(_ n: Int, content: Int, rate: Double = 48_000) -> FreezeTake {
        let a = (0..<n).map { Float($0 + 1) }
        return FreezeTake(sampleRate: rate, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, content)])
    }

    private func render5(_ core: FreezeCore, host: UInt64, frames: Int = 256, rate: Double = 48_000, source: UInt64 = 0) -> [Float] {
        var l = [Float](repeating: 0, count: frames), r = l
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            core.render(host: host, ticksPerFrame: 1000, sampleRate: rate, frames: frames, l: lp.baseAddress!, r: rp.baseAddress!, source: source)
        } }
        return l
    }

    // R29f-01: ein schon zugelassener alter Block (44,1 kHz) entnimmt den B-Start — er geht nicht
    // verloren, der erste Block der neuen Quelle spielt ihn an der richtigen Lage.
    @Test func admittedOldBlockDoesNotLoseTheNewStart() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        let old = core.authorizeNewSource()
        core.bind(take5(4000, content: 4000, rate: 44_100))
        var new: UInt64 = 0
        var once = true
        core.queue._afterCountersLoaded = {
            guard once else { return }
            once = false
            let e = core.bind(self.take5(4000, content: 4000))
            new = core.authorizeNewSource()
            core.pushStart(pattern: 0, value: -1, at: 1_000_000, epoch: e)
        }
        let first = render5(core, host: 1_000_000, rate: 44_100, source: old)
        core.queue._afterCountersLoaded = nil
        #expect(first.allSatisfy { $0 == 0 } && core.missing.load(ordering: .relaxed) == 0)
        let second = render5(core, host: 1_256_000, source: new)
        #expect(second[0] == 257, "Lage nach Host-Zeit: \(second[0])")
        #expect(core.started.load(ordering: .relaxed) == 1)
    }

    // R29f-02: A gehalten, zwei B-Starts im selben Block (0 und 256), B hat 100 Frames Inhalt —
    // der erste liegt beim zweiten Start im Ausklang und klingt im ersten B-Block weiter.
    @Test func waitingTailIsJudgedAtTheFollowingStart() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        core.bind(take5(4000, content: 4000))
        var once = true
        core.queue._afterCountersLoaded = {
            guard once else { return }
            once = false
            let e = core.bind(self.take5(4000, content: 100))
            core.pushStart(pattern: 0, value: -1, at: 1_000_000, epoch: e)
            core.pushStart(pattern: 0, value: -1, at: 1_256_000, epoch: e)
        }
        _ = render5(core, host: 1_000_000, frames: 512)
        core.queue._afterCountersLoaded = nil
        let next = render5(core, host: 1_512_000)
        #expect(next[0] == 513 + 257, "Ausklang des ersten (Frame 512) plus zweiter (Frame 256): \(next[0])")
    }

    // Ein Block mit anderer Rate ändert keine Stimme; der nächste passende richtet sie aus.
    @Test func mismatchedBlockLeavesVoicesUntouched() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        let e = core.bind(take5(4000, content: 4000))
        core.pushStart(pattern: 0, value: -1, at: 1_000_000, epoch: e)
        _ = render5(core, host: 1_000_000)                                       // Frames 0…255
        _ = render5(core, host: 1_256_000, rate: 44_100)                         // kann nicht ausgeben
        let third = render5(core, host: 1_512_000)
        #expect(third[0] == 513, "nach Host-Zeit ausgerichtet: \(third[0])")
    }
}

// v1.20.123 — Nachprüfung 29g: Ereigniszeit, Sitzungsgrenze und Ausblendzeit als ein Zeitablauf.
extension FreezeTests {

    private func take6(_ n: Int = 8000, content: Int = 8000) -> FreezeTake {
        let a = (0..<n).map { Float($0 + 1) }
        return FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, content)])
    }

    private func r6(_ core: FreezeCore, host: UInt64, frames: Int = 256, tpf: Double = 1000, rate: Double = 48_000) -> [Float] {
        var l = [Float](repeating: 0, count: frames), r = l
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            core.render(host: host, ticksPerFrame: tpf, sampleRate: rate, frames: frames, l: lp.baseAddress!, r: rp.baseAddress!)
        } }
        return l
    }

    // R29g-01: gültig → ohne Host-Zeit → gültig: Lage nach der Zeit, ein im Fenster eingereihter Start bleibt.
    @Test func blockWithoutHostTimeTouchesNothing() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        let e = core.bind(take6())
        core.pushStart(pattern: 0, value: -1, at: 10_000_000, epoch: e)
        _ = r6(core, host: 10_000_000)
        core.pushStart(pattern: 0, value: 10, at: 10_512_000, epoch: e)        // Lage 1000, ab Frame 512
        _ = r6(core, host: 0)
        #expect(core.noHost.load(ordering: .relaxed) == 1)
        let third = r6(core, host: 10_512_000)
        // erste Stimme: Frame 512 (Inhalt → durch den zweiten Start ausgeblendet, g = 1 am ersten Frame);
        // zweite Stimme: Frame 1000.
        #expect(third[0] == 513 + 1001, "\(third[0])")
    }

    // R29g-02: Start der alten Sitzung in der Zukunft, Stopp davor, sofort neue Sitzung — er erklingt nie.
    @Test func queuedStartOfAStoppedSessionNeverSounds() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        let e = core.bind(take6())
        core.pushStart(pattern: 0, value: -1, at: 2_000_000, epoch: e)
        clock.stop(at: 1_500_000)
        clock.beginSession()                                                    // Folgestart, Take unverändert
        var heard = false
        for k in 0..<12 where r6(core, host: 1_000_000 + UInt64(k) * 256_000).contains(where: { $0 != 0 }) { heard = true }
        #expect(!heard && core.staleSession.load(ordering: .relaxed) == 1)
        // Natürliches Ende: Start hinter dem Ende beginnt nicht.
        let core2 = FreezeCore(barClock: clock)
        let e2 = core2.bind(take6())
        core2.pushStart(pattern: 0, value: -1, at: 1_100_000, epoch: e2)
        clock.stop(at: 1_050_000)
        var heard2 = false
        for k in 0..<4 where r6(core2, host: 1_000_000 + UInt64(k) * 256_000).contains(where: { $0 != 0 }) { heard2 = true }
        #expect(!heard2 && core2._activeVoices == 0)
    }

    // R29g-03: Ausblendung läuft über eine Lücke in der Zeit weiter — nach Ablauf stumm.
    @Test func fadeRunsOnThroughAGap() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        let e = core.bind(take6())
        core.pushStart(pattern: 0, value: -1, at: 1_000_000, epoch: e)
        core.pushCut(at: 1_200_000, epoch: e)                                   // Ausblenden ab Frame 200 (480 Frames)
        _ = r6(core, host: 1_000_000)
        let late = r6(core, host: 2_024_000)                                    // Frame 1024: seit 680 zu Ende
        #expect(late.allSatisfy { $0 == 0 } && core._activeVoices == 0)
    }

    // R29g-04: derselbe Start, ob ein Block mit falscher Rate ihn zuerst entnimmt oder der gültige
    // Block verspätet — Lage nach der eingereihten Zeit; anderes Blockraster.
    @Test func startAnchorIsTheQueuedTime() {
        func run(_ wrongFirst: Bool) -> Float {
            let clock = BarClock(); clock.beginSession()
            let core = FreezeCore(barClock: clock)
            let e = core.bind(take6())
            core.pushStart(pattern: 0, value: -1, at: 1_000_000, epoch: e)
            if wrongFirst { _ = r6(core, host: 1_000_000, frames: 441, tpf: 1088.4, rate: 44_100) }
            return r6(core, host: 1_512_000, frames: 128)[0]
        }
        #expect(run(true) == 513 && run(false) == 513, "\(run(true)) \(run(false))")
    }
}

// v1.20.124 — Nachprüfung 29h: Sitzung nach dem Drain, Schnitte in Zeitordnung, Schnitt am Cursor.
extension FreezeTests {

    private func take7(content: Int = 8000) -> FreezeTake {
        let a = (0..<8000).map { Float($0 + 1) }
        return FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, content)])
    }

    private func r7(_ core: FreezeCore, host: UInt64, frames: Int = 256, tpf: Double = 1000) -> [Float] {
        var l = [Float](repeating: 0, count: frames), r = l
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            core.render(host: host, ticksPerFrame: tpf, sampleRate: 48_000, frames: frames, l: lp.baseAddress!, r: rp.baseAddress!)
        } }
        return l
    }

    // R29h-01: Sitzungswechsel nach Erfassung, vor dem Drain — der erste B-Start bleibt.
    @Test func firstStartOfANewSessionSurvivesTheSwitchingBlock() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        let e = core.bind(take7())
        var once = true
        core.queue._afterCountersLoaded = {
            guard once else { return }
            once = false
            clock.stop(at: 900_000); clock.beginSession()
            core.pushStart(pattern: 0, value: -1, at: 1_000_000, epoch: e)
        }
        let out = r7(core, host: 1_000_000)
        core.queue._afterCountersLoaded = nil
        let next = r7(core, host: 1_256_000)
        #expect(out[0] == 1 || next[0] == 257, "\(out[0]) \(next[0])")
        #expect(core.started.load(ordering: .relaxed) == 1 && core.staleSession.load(ordering: .relaxed) == 0)
    }

    // R29h-01 Gegenrichtung: wartender A-Start, Wechsel im selben Block — A bleibt stumm.
    @Test func pendingOldStartStaysSilentInTheSwitchingBlock() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        let e = core.bind(take7())
        core.pushStart(pattern: 0, value: -1, at: 1_000_000, epoch: e)
        var once = true
        core.queue._afterCountersLoaded = {
            guard once else { return }
            once = false
            clock.stop(at: 900_000); clock.beginSession()
        }
        var heard = r7(core, host: 1_000_000).contains { $0 != 0 }
        core.queue._afterCountersLoaded = nil
        for k in 1..<6 where r7(core, host: 1_000_000 + UInt64(k) * 256_000).contains(where: { $0 != 0 }) { heard = true }
        #expect(!heard && core.staleSession.load(ordering: .relaxed) == 1)
    }

    // R29h-02: Schnitt vor dem früheren Start eingereiht — gleiche Audiofolge wie umgekehrt.
    @Test func cutBeforeItsEarlierStartInTheRing() {
        func run(cutFirst: Bool) -> [Float] {
            let clock = BarClock(); clock.beginSession()
            let core = FreezeCore(barClock: clock)
            let e = core.bind(take7())
            if cutFirst { core.pushCut(at: 1_200_000, epoch: e) }
            core.pushStart(pattern: 0, value: -1, at: 1_100_000, epoch: e)
            if !cutFirst { core.pushCut(at: 1_200_000, epoch: e) }
            return r7(core, host: 1_000_000, frames: 512) + r7(core, host: 1_512_000, frames: 512)
        }
        let a = run(cutFirst: true), b = run(cutFirst: false)
        #expect(a == b)
        #expect(a[199] == 100 && a[201] < 102 && a[800] == 0, "\(a[199]) \(a[201]) \(a[800])")
    }

    // R29h-03: Schnitt genau am Inhaltsende bei anderer Steigung — der Ausklang bleibt.
    @Test func cutAtContentEndKeepsTailUnderChangingSlope() {
        for tpf2 in [1000.0, 1004.0] {
            let clock = BarClock(); clock.beginSession()
            let core = FreezeCore(barClock: clock)
            let e = core.bind(take7(content: 256))
            core.pushStart(pattern: 0, value: -1, at: 1_000_000, epoch: e)
            _ = r7(core, host: 1_000_000)
            core.pushCut(at: 1_256_000, epoch: e)
            let out = r7(core, host: 1_256_000, tpf: tpf2)
            #expect(out[0] == 257 && out[100] == 357, "tpf \(tpf2): \(out[0]) \(out[100])")
        }
    }
}

// R29h-04: Stopp ohne Folgestart gibt den veröffentlichten Bundle samt Songplan frei (Teardown nach
// Quieszenz, RT-3b) — kein leerer Plan, sondern kein Bundle.
@MainActor @Test func stopReleasesThePublishedSongPlan() async {
    let engine = SequencerEngine()
    engine.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 1, bars: 1)],
                            enabled: true, loops: true))
    engine.play()
    for _ in 0..<100 where engine._publishedPlanCount == 0 { try? await Task.sleep(nanoseconds: 20_000_000) }
    #expect(engine._publishedPlanCount > 0)
    engine.stop()
    for _ in 0..<100 where engine._publishedPlanCount > 0 { try? await Task.sleep(nanoseconds: 20_000_000) }
    #expect(engine._publishedPlanCount == 0 && engine._rt3AtomicRaw == 0 && engine._rt3CurrentBoxRaw == 0)
}

// v1.20.125 — Nachprüfung 29i: sammeln → zulassen → in Zeitordnung anwenden.
extension FreezeTests {

    private func take8() -> FreezeTake {
        let a = (0..<20_000).map { Float($0 + 1) }
        return FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, 20_000)])
    }

    private func r8(_ core: FreezeCore, host: UInt64, frames: Int = 256) -> [Float] {
        var l = [Float](repeating: 0, count: frames), r = l
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            core.render(host: host, ticksPerFrame: 1000, sampleRate: 48_000, frames: frames, l: lp.baseAddress!, r: rp.baseAddress!)
        } }
        return l
    }

    // R29i-01: A-Start hinter As Stopp; B beginnt nach dem Drain, vor der Sitzungsprüfung — A bleibt stumm.
    @Test func oldStartBehindItsStopStaysSilentWhenTheSessionSwitchesAfterTheDrain() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        let e = core.bind(take8())
        core.pushStart(pattern: 0, value: -1, at: 1_128_000, epoch: e)
        clock.stop(at: 1_064_000)
        var once = true
        core._afterQueueRender = { guard once else { return }; once = false; clock.beginSession() }
        var heard = r8(core, host: 1_000_000).contains { $0 != 0 }
        core._afterQueueRender = nil
        for k in 1..<4 where r8(core, host: 1_000_000 + UInt64(k) * 256_000).contains(where: { $0 != 0 }) { heard = true }
        #expect(!heard)
    }

    // R29i-02: alte Schnitte und Starts verändern B nicht — gleiche PCM-Folge wie ohne sie, auch bei vollen Stimmen.
    @Test func oldEventsDoNotTouchNewVoices() {
        func run(withOld: Bool) -> [Float] {
            let clock = BarClock(); clock.beginSession()
            let core = FreezeCore(barClock: clock)
            let e = core.bind(take8())
            if withOld {
                core.pushCut(at: 1_300_000, epoch: e)
                for k in 0..<3 { core.pushStart(pattern: 0, value: Float(k), at: 1_400_000 + UInt64(k), epoch: e) }
            }
            clock.stop(at: 999_000); clock.beginSession()
            for k in 0..<4 { core.pushStart(pattern: 0, value: Float(10 * k), at: 1_000_000 + UInt64(k) * 1000, epoch: e) }
            return (0..<4).flatMap { r8(core, host: 1_000_000 + UInt64($0) * 256_000) }
        }
        let a = run(withOld: true), b = run(withOld: false)
        #expect(a == b && b.contains { $0 != 0 })
    }

    // R29i-03: Start in der letzten halben Frame des Blocks, Stopp und Folgestart — A bleibt stumm.
    @Test func resolvedButSilentStartStaysSilentAfterTheSwitch() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        let e = core.bind(take8())
        core.pushStart(pattern: 0, value: -1, at: 1_255_600, epoch: e)
        let first = r8(core, host: 1_000_000)
        #expect(first.allSatisfy { $0 == 0 })
        clock.stop(at: 1_256_000); clock.beginSession()
        var heard = false
        for k in 1..<4 where r8(core, host: 1_000_000 + UInt64(k) * 256_000).contains(where: { $0 != 0 }) { heard = true }
        #expect(!heard)
    }

    // R29i-04: fünf Starts in einem Block, beide Ringreihenfolgen — gleiche Stimmen und Ausgabe.
    @Test func voiceStealingFollowsTimeNotArrival() {
        func run(reversed: Bool) -> [Float] {
            let clock = BarClock(); clock.beginSession()
            let core = FreezeCore(barClock: clock)
            let e = core.bind(take8())
            var order = Array(0..<5)
            if reversed { order.reverse() }
            for k in order { core.pushStart(pattern: 0, value: Float(20 * k), at: 1_000_000 + UInt64(k) * 10_000, epoch: e) }
            return r8(core, host: 1_000_000) + r8(core, host: 1_256_000)
        }
        let a = run(reversed: false), b = run(reversed: true)
        #expect(a == b && b.contains { $0 != 0 })
    }
}

// v1.20.126 — Nachprüfung 29j: Stoppgrenze vor jeder Stimmänderung, Verdrängung am Sample-Offset.
extension FreezeTests {

    private func take9() -> FreezeTake {
        let a = (0..<20_000).map { Float($0 + 1) }
        return FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, 20_000)])
    }

    private func r9(_ core: FreezeCore, host: UInt64, frames: Int = 256) -> [Float] {
        var l = [Float](repeating: 0, count: frames), r = l
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            core.render(host: host, ticksPerFrame: 1000, sampleRate: 48_000, frames: frames, l: lp.baseAddress!, r: rp.baseAddress!)
        } }
        return l
    }

    // R29j-01: vier klingende Stimmen, Stopp bei Frame 100 des Blocks, Start derselben Sitzung am/nach dem Ende.
    @Test func startBehindTheStopNeverStealsASoundingVoice() {
        for offset in [100, 200] as [UInt64] {
            func run(extra: Bool) -> ([Float], Int) {
                let clock = BarClock(); clock.beginSession()
                let core = FreezeCore(barClock: clock)
                let e = core.bind(take9())
                for k in 0..<4 { core.pushStart(pattern: 0, value: Float(20 * k), at: 1_000_000 + UInt64(k) * 1000, epoch: e) }
                _ = r9(core, host: 1_000_000)
                clock.stop(at: 1_256_000 + 100_000)
                if extra { core.pushStart(pattern: 0, value: 50, at: 1_256_000 + offset * 1000, epoch: e) }
                let out = r9(core, host: 1_256_000) + r9(core, host: 1_512_000) + r9(core, host: 1_768_000)
                return (out, core.stolen.load(ordering: .relaxed))
            }
            let (a, sa) = run(extra: true), (b, _) = run(extra: false)
            #expect(a == b && sa == 0 && b.contains { $0 != 0 }, "Frame \(offset)")
        }
    }

    // R29j-02: fünf Starts — die erste Stimme klingt bis zum fünften Start; geteilte Blöcke = ein Block.
    @Test func stealingActsAtTheStartsSampleOffset() {
        func run(split: Bool) -> [Float] {
            let clock = BarClock(); clock.beginSession()
            let core = FreezeCore(barClock: clock)
            let e = core.bind(take9())
            for k in 0..<5 { core.pushStart(pattern: 0, value: Float(20 * k), at: 1_000_000 + UInt64(k) * 10_000, epoch: e) }
            if split { return r9(core, host: 1_000_000, frames: 32) + r9(core, host: 1_032_000, frames: 224) + r9(core, host: 1_256_000) }
            return r9(core, host: 1_000_000) + r9(core, host: 1_256_000)
        }
        let a = run(split: false), b = run(split: true)
        #expect(a[0] == 1 && a[9] == 10, "Präfix der ersten Stimme: \(a[0]) \(a[9])")
        #expect(a == b)
    }
}

// v1.20.127 — Nachprüfung 29k: Abschnitte bis zum nächsten Ereignis; Belegung am Sample-Offset.
extension FreezeTests {

    private func rK(_ core: FreezeCore, host: UInt64, frames: Int) -> [Float] {
        var l = [Float](repeating: 0, count: frames), r = l
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            core.render(host: host, ticksPerFrame: 1000, sampleRate: 48_000, frames: frames, l: lp.baseAddress!, r: rp.baseAddress!)
        } }
        return l
    }

    private func render(_ core: FreezeCore, from host: UInt64, sizes: [Int]) -> [Float] {
        var out: [Float] = [], h = host
        for n in sizes { out += rK(core, host: h, frames: n); h += UInt64(n) * 1000 }
        return out
    }

    // R29k-01: neun Starts (Reserve erschöpft) — Präfix der ersten Stimme bleibt, ein Block = zwei Blöcke.
    @Test func reserveOverflowKeepsThePrefix() {
        func run(_ sizes: [Int]) -> ([Float], Int) {
            let clock = BarClock(); clock.beginSession()
            let core = FreezeCore(barClock: clock)
            let a = (0..<20_000).map { Float($0 + 1) }
            let e = core.bind(FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, 1)]))
            for k in 0..<9 { core.pushStart(pattern: 0, value: Float(20 * k), at: 1_000_000 + UInt64(k) * 10_000, epoch: e) }
            return (render(core, from: 1_000_000, sizes: sizes), core.slotOverflow.load(ordering: .relaxed))
        }
        let (a, oa) = run([256, 256]), (b, ob) = run([32, 224, 256])
        #expect(a[0] == 1 && a[9] == 10, "\(a[0]) \(a[9])")
        #expect(a == b && oa == ob && oa > 0, "Überlauf tatsächlich erreicht: \(oa)")
    }

    // R29k-02: eine kürzere Stimme endet bei Frame 104 des zweiten Blocks, ein Start bei Frame 200 —
    // kein Verdrängen, gleich mit und ohne Teilung bei Frame 128.
    @Test func naturallyEndedVoiceFreesItsSlotBeforeTheNextStart() {
        func run(_ sizes: [Int]) -> ([Float], Int) {
            let clock = BarClock(); clock.beginSession()
            let core = FreezeCore(barClock: clock)
            let long = (0..<20_000).map { Float($0 + 1) }, short = (0..<300).map { _ in Float(1000) }
            let e = core.bind(FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0,
                                         audio: [0: (long, long, 1), 1: (short, short, 1)]))
            for k in 0..<3 { core.pushStart(pattern: 0, value: Float(10 * k), at: 1_000_000 + UInt64(k) * 20_000, epoch: e) }
            core.pushStart(pattern: 1, value: -1, at: 1_060_000, epoch: e)          // endet bei 360 = Block 2, Frame 104
            core.pushStart(pattern: 0, value: 50, at: 1_456_000, epoch: e)          // Block 2, Frame 200
            return (render(core, from: 1_000_000, sizes: sizes), core.stolen.load(ordering: .relaxed))
        }
        let (a, sa) = run([256, 256, 256]), (b, sb) = run([256, 128, 128, 256])
        #expect(sa == 0 && sb == 0, "\(sa) \(sb)")
        #expect(a == b)
    }
}

// v1.20.128 — Nachprüfung 29l: Abschnittsende, einmalige Rasterung, gleichzeitige Starts, Blöcke ohne Ausgabe.
extension FreezeTests {

    private func rL(_ core: FreezeCore, host: UInt64, frames: Int, rate: Double = 48_000) -> [Float] {
        var l = [Float](repeating: 0, count: frames), r = l
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            core.render(host: host, ticksPerFrame: 1000, sampleRate: rate, frames: frames, l: lp.baseAddress!, r: rp.baseAddress!)
        } }
        return l
    }

    private func fourWithShort(_ core: FreezeCore, followAt: UInt64) {
        let long = (0..<20_000).map { Float($0 + 1) }, short = (0..<300).map { _ in Float(1000) }
        let e = core.bind(FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0,
                                     audio: [0: (long, long, 1), 1: (short, short, 1)]))
        for k in 0..<3 { core.pushStart(pattern: 0, value: Float(10 * k), at: 1_000_000 + UInt64(k) * 20_000, epoch: e) }
        core.pushStart(pattern: 1, value: -1, at: 1_060_000, epoch: e)          // letztes Sample: Block 2, Frame 103
        core.pushStart(pattern: 0, value: 50, at: followAt, epoch: e)
    }

    // R29l-01: Folgestart genau am natürlichen Ende (Block 2, Frame 104) — kein Verdrängen.
    @Test func voiceEndingExactlyAtTheEventFreesItsSlot() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        fourWithShort(core, followAt: 1_360_000)
        for k in 0..<3 { _ = rL(core, host: 1_000_000 + UInt64(k) * 256_000, frames: 256) }
        #expect(core.stolen.load(ordering: .relaxed) == 0)
    }

    // R29l-02: Start knapp vor, auf und nach einem halben Frame — erstes Sample = Rampenwert 1, an einem Frame.
    @Test func halfFrameStartIsRasteredOnce() {
        for (off, frame) in [(10_499, 10), (10_500, 11), (10_501, 11), (255_500, 256)] as [(UInt64, Int)] {
            let clock = BarClock(); clock.beginSession()
            let core = FreezeCore(barClock: clock)
            let a = (0..<4000).map { Float($0 + 1) }
            let e = core.bind(FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, 4000)]))
            core.pushStart(pattern: 0, value: -1, at: 1_000_000 + off, epoch: e)
            let out = rL(core, host: 1_000_000, frames: 256) + rL(core, host: 1_256_000, frames: 256)
            let first = out.firstIndex { $0 != 0 }
            #expect(first == frame && out[frame] == 1, "Versatz \(off): \(String(describing: first)) \(out[frame])")
        }
    }

    // R29l-03: fünf gleichzeitige Starts — genau vier klingen, ab dem gemeinsamen Anfang.
    @Test func simultaneousStartsDropTheStolenOneSilently() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        let a = (0..<20_000).map { Float($0 + 1) }
        let e = core.bind(FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, 1)]))
        for k in 0..<5 { core.pushStart(pattern: 0, value: Float(10 * k), at: 1_000_000, epoch: e) }
        let out = rL(core, host: 1_000_000, frames: 256)
        // Stimmen mit Lage 1000, 2000, 3000, 4000 (die erste, Lage 0, weicht): 1001+2001+3001+4001.
        #expect(out[0] == 10_004 && core._activeVoices == 4, "\(out[0]) \(core._activeVoices)")
    }

    // R29l-04: ein Block falscher Rate mitten im Ablauf — der erste passende Folgeblock gleicht der Referenz.
    @Test func blockWithoutOutputDoesNotChangeTheNextAudibleBlock() {
        func run(wrong: Bool) -> [Float] {
            let clock = BarClock(); clock.beginSession()
            let core = FreezeCore(barClock: clock)
            fourWithShort(core, followAt: 1_456_000)
            var out = rL(core, host: 1_000_000, frames: 256)
            if wrong { _ = rL(core, host: 1_256_000, frames: 256, rate: 44_100) }
            else { _ = rL(core, host: 1_256_000, frames: 256) }
            out += rL(core, host: 1_512_000, frames: 256)
            return out
        }
        let a = run(wrong: true), b = run(wrong: false)
        #expect(Array(a[256...]) == Array(b[256...]))
    }
}

// v1.20.129 — Nachprüfung 29m: Vorrat je Belegung, Nachholen auf dem Raster, kein voller Ring.
extension FreezeTests {

    private func rM(_ core: FreezeCore, host: UInt64, frames: Int = 256, rate: Double = 48_000) -> [Float] {
        var l = [Float](repeating: 0, count: frames), r = l
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            core.render(host: host, ticksPerFrame: 1000, sampleRate: rate, frames: frames, l: lp.baseAddress!, r: rp.baseAddress!)
        } }
        return l
    }

    private func takeB() -> FreezeTake {
        let long = (0..<20_000).map { Float($0 + 1) }, short = (0..<100).map { _ in Float(1000) }
        return FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (long, long, 1), 1: (short, short, 1)])
    }

    private func pushFourPlusOne(_ core: FreezeCore, epoch e: UInt32) {
        for k in 0..<3 { core.pushStart(pattern: 0, value: Float(10 * k), at: 1_000_000 + UInt64(k) * 20_000, epoch: e) }
        core.pushStart(pattern: 1, value: -1, at: 1_060_000, epoch: e)          // endet bei Frame 160
        core.pushStart(pattern: 0, value: 50, at: 1_200_000, epoch: e)          // Frame 200
    }

    // R29m-01: Block hält Take A, im Drain wird B gebunden und vier plus eins eingereiht —
    // der erste B-Block gleicht der durchgehenden B-Referenz, keine Verdrängung.
    @Test func foreignOccupancyWaitsForItsTake() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        core.bind(takeB())
        var once = true
        core.queue._afterCountersLoaded = {
            guard once else { return }
            once = false
            let e = core.bind(self.takeB())
            self.pushFourPlusOne(core, epoch: e)
        }
        _ = rM(core, host: 1_000_000)
        core.queue._afterCountersLoaded = nil
        let test = rM(core, host: 1_256_000) + rM(core, host: 1_512_000)
        let rc = FreezeCore(barClock: clock)
        pushFourPlusOne(rc, epoch: rc.bind(takeB()))
        _ = rM(rc, host: 1_000_000)
        let ref = rM(rc, host: 1_256_000) + rM(rc, host: 1_512_000)
        #expect(test == ref && core.stolen.load(ordering: .relaxed) == 0 && ref.contains { $0 != 0 })
    }

    // R29m-02: zwei verspätete Schnitte im Ausklang (0,6 und 1,2 Frames) nach einem Block ohne Ausgabe —
    // gleiche Rampe wie durchgehend; fünf Starts mit verschiedenen Zeiten in einem Sample = gleichzeitig.
    @Test func lateEventsKeepTheRaster() {
        func run(silentMiddle: Bool) -> [Float] {
            let clock = BarClock(); clock.beginSession()
            let core = FreezeCore(barClock: clock)
            let a = (0..<20_000).map { Float($0 + 1) }
            let e = core.bind(FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, 1)]))
            core.pushStart(pattern: 0, value: -1, at: 1_000_000, epoch: e)
            _ = rM(core, host: 1_000_000)
            core.pushCut(at: 1_256_600, epoch: e); core.pushCut(at: 1_257_200, epoch: e)
            _ = rM(core, host: 1_256_000, rate: silentMiddle ? 44_100 : 48_000)
            return rM(core, host: 1_512_000)
        }
        let a = run(silentMiddle: true), b = run(silentMiddle: false)
        #expect(a == b && a[0] == 513, "\(a[0]) \(b[0])")

        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        let r = (0..<20_000).map { Float($0 + 1) }
        let e = core.bind(FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (r, r, 1)]))
        for k in 0..<5 { core.pushStart(pattern: 0, value: Float(10 * k), at: 1_000_000 + UInt64(k) * 100, epoch: e) }
        let out = rM(core, host: 1_000_000)
        #expect(out[0] == 10_004 && core._activeVoices == 4, "\(out[0]) \(core._activeVoices)")
    }

    // R29m-03: lange Unterbrechung mit gefülltem Ring der alten Belegung, dann Bind B und B-Start —
    // der erste passende Block spielt B.
    @Test func fullOldRingDoesNotBlockTheNewStart() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        let a = (0..<20_000).map { Float($0 + 1) }
        let ea = core.bind(FreezeTake(sampleRate: 44_100, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, 20_000)]))
        for k in 0..<200 {
            core.pushStart(pattern: 0, value: -1, at: 1_000_000 + UInt64(k) * 1000, epoch: ea)
            if k % 32 == 31 { _ = rM(core, host: 1_000_000 + UInt64(k) * 1000) }   // Blöcke falscher Rate
        }
        let eb = core.bind(FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, 20_000)]))
        let pushed = core.pushStart(pattern: 0, value: -1, at: 2_000_000, epoch: eb)
        let out = rM(core, host: 2_000_000)
        #expect(pushed && out[0] == 1, "\(pushed) \(out[0])")
    }
}

// v1.20.130 — Nachprüfung 29n: voller Vorrat, Rückkehr-Callback gemessen.
extension FreezeTests {

    private func rN(_ core: FreezeCore, host: UInt64, frames: Int = 256, rate: Double = 48_000) -> [Float] {
        var l = [Float](repeating: 0, count: frames), r = l
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            core.render(host: host, ticksPerFrame: 1000, sampleRate: rate, frames: frames, l: lp.baseAddress!, r: rp.baseAddress!)
        } }
        return l
    }

    private func fillReserve(_ core: FreezeCore, count: Int, epoch: UInt32, from: UInt64) {
        for k in 0..<count {
            core.pushStart(pattern: 0, value: -1, at: from + UInt64(k), epoch: epoch)
            if k % 32 == 31 || k == count - 1 { _ = rN(core, host: from + UInt64(k), rate: 44_100) }   // ohne Ausgabe
        }
    }

    // R29n-01: genau voller und überfüllter Vorrat aus A, dann Bind B — Bs erster Start klingt.
    @Test func fullReserveOfAnOldOccupancyKeepsTheNewStart() {
        for count in [FreezeCore.blockEventCapacity, FreezeCore.blockEventCapacity + 40] {
            let clock = BarClock(); clock.beginSession()
            let core = FreezeCore(barClock: clock)
            let a = (0..<4000).map { Float($0 + 1) }
            let ea = core.bind(FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, 4000)]))
            fillReserve(core, count: count, epoch: ea, from: 500_000)
            let eb = core.bind(FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, 4000)]))
            #expect(core.pushStart(pattern: 0, value: -1, at: 2_000_000, epoch: eb))
            let out = rN(core, host: 2_000_000)
            #expect(out[0] == 1, "Vorrat \(count): \(out[0])")
        }
    }

    // Ersetzt in v1.20.131 (R29o-01): siehe `returnCallbackWithAFullReserveIsMeasured`.
}

// v1.20.131 — Nachprüfung 29o: Messung mit nachweislich vollem Vorrat, Zulassung vor Verdrängung,
// volle Warteliste der alten Belegung.
extension FreezeTests {

    private final class Buffers {
        var l = [Float](repeating: 0, count: 256), r = [Float](repeating: 0, count: 256)
    }

    private func renderO(_ core: FreezeCore, _ b: Buffers, host: UInt64, frames: Int, rate: Double = 48_000) {
        b.l.withUnsafeMutableBufferPointer { lp in b.r.withUnsafeMutableBufferPointer { rp in
            core.render(host: host, ticksPerFrame: 1000, sampleRate: rate, frames: frames, l: lp.baseAddress!, r: rp.baseAddress!)
        } }
    }

    /// Füllt den Vorrat über Blöcke ohne Ausgabe mit `count` fälligen Meldungen (jede Annahme geprüft).
    private func fill(_ core: FreezeCore, _ b: Buffers, epoch: UInt32, count: Int, base: UInt64,
                      spacing: UInt64 = 700, value: (Int) -> Float = { Float($0 % 50) }) -> Bool {
        var ok = true, k = 0
        while k < count {
            let batch = min(32, count - k)
            for j in 0..<batch {
                let i = k + j, t = base + UInt64(count - 1 - i) * spacing          // umgekehrte Zeitfolge
                ok = ok && core.pushStart(pattern: 0, value: value(i), at: t, epoch: epoch)
            }
            k += batch
            renderO(core, b, host: base + UInt64(count) * spacing, frames: 64, rate: 44_100)   // fällig, ohne Ausgabe
        }
        return ok
    }

    // R29o-01: voller Vorrat (64) nachweislich gefüllt; acht Kanäle im selben Audiozyklus summiert.
    @Test func returnCallbackWithAFullReserveIsMeasured() {
        let a = (0..<40_000).map { Float($0 + 1) }
        let cap = FreezeCore.blockEventCapacity
        var cores: [FreezeCore] = [], bufs: [Buffers] = []
        let clock = BarClock(); clock.beginSession()
        for _ in 0..<8 {
            let core = FreezeCore(barClock: clock), b = Buffers()
            let e = core.bind(FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, 1)]))
            #expect(fill(core, b, epoch: e, count: cap, base: 1_000_000))
            #expect(core._carried == cap, "\(core._carried)")
            cores.append(core); bufs.append(b)
        }
        let host: UInt64 = 1_000_000 + UInt64(cap) * 700 + 64_000
        let t0 = DispatchTime.now().uptimeNanoseconds
        for i in 0..<8 { renderO(cores[i], bufs[i], host: host, frames: 64) }
        let sum = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
        #expect(cores.allSatisfy { $0._carried == 0 && $0.started.load(ordering: .relaxed) > 0 })
        // Überlauf: voller gültiger Vorrat plus 64 weitere fällige Meldungen je Kanal.
        var over: [FreezeCore] = []
        for _ in 0..<8 {
            let core = FreezeCore(barClock: clock), b = Buffers()
            let e = core.bind(FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, 1)]))
            _ = fill(core, b, epoch: e, count: cap, base: 1_000_000)
            for j in 0..<64 { _ = core.pushStart(pattern: 0, value: 1, at: 1_000_000 + UInt64(j), epoch: e) }
            over.append(core)
        }
        let t1 = DispatchTime.now().uptimeNanoseconds
        for i in 0..<8 { renderO(over[i], bufs[i], host: host, frames: 64) }
        let sumOver = Double(DispatchTime.now().uptimeNanoseconds - t1) / 1e6
        #expect(over.allSatisfy { $0.overflow.load(ordering: .relaxed) == 64 })
        let block = 64.0 / 48.0
        try? String(format: "Rückkehr (8 Kanäle × voller Vorrat, 64 Frames): %.3f ms; mit Überlauf (+64 je Kanal): %.3f ms; Blockzeit %.3f ms\n",
                    sum, sumOver, block).write(toFile: NSTemporaryDirectory() + "fof-freeze-return.txt", atomically: true, encoding: .utf8)
        // Zeitgrenze nur für optimierten Code (gemessen 0,10/0,09 ms, -O); ohne Optimierung nur notiert.
        if !_isDebugAssertConfiguration() { #expect(sum < block && sumOver < block, "\(sum) \(sumOver)") }
    }

    // R29o-02: voller gültiger Vorrat (ein Start, 255 Schnitte im Ausklang) plus ein Start genau am
    // bekannten Ende — er verdrängt nichts; PCM wie ohne ihn.
    @Test func inadmissibleIncomingEventDoesNotEvict() {
        func run(extra: Bool) -> ([Float], Int) {
            let clock = BarClock(); clock.beginSession()
            let core = FreezeCore(barClock: clock), b = Buffers()
            let a = (0..<40_000).map { Float($0 + 1) }
            let e = core.bind(FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, 1)]))
            var ok = core.pushStart(pattern: 0, value: -1, at: 1_000_000, epoch: e)
            for k in 0..<(FreezeCore.blockEventCapacity - 1) {
                ok = ok && core.pushCut(at: 1_001_000 + UInt64(k) * 10, epoch: e)
            }
            renderO(core, b, host: 1_010_000, frames: 64, rate: 44_100)
            #expect(ok && core._carried == FreezeCore.blockEventCapacity)
            clock.stop(at: 1_400_000)
            if extra { _ = core.pushStart(pattern: 0, value: 5, at: 1_400_000, epoch: e) }
            renderO(core, b, host: 1_256_000, frames: 256)
            let out = b.l
            return (out, core.overflow.load(ordering: .relaxed))
        }
        let (x, ox) = run(extra: true), (y, oy) = run(extra: false)
        #expect(x == y && ox == oy && y.contains { $0 != 0 })
    }

    // R29o-03: 64 zukünftig datierte A-Meldungen füllen die Warteliste; Bind B, B-Start fällig —
    // der erste B-Block spielt ihn.
    @Test func fullPendingListOfTheOldOccupancyDoesNotDelayB() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock), b = Buffers()
        let a = (0..<4000).map { Float($0 + 1) }
        let ea = core.bind(FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, 4000)]))
        for k in 0..<64 { _ = core.pushStart(pattern: 0, value: -1, at: 9_000_000 + UInt64(k), epoch: ea) }
        renderO(core, b, host: 1_000_000, frames: 256)                         // Warteliste voll, nichts fällig
        let eb = core.bind(FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, 4000)]))
        #expect(core.pushStart(pattern: 0, value: -1, at: 1_256_000, epoch: eb))
        renderO(core, b, host: 1_256_000, frames: 256)
        #expect(b.l[0] == 1, "\(b.l[0])")
    }
}

// v1.20.132 — Nachprüfung 29p: eine Sicht für Vorrat und Neuankünfte, Warteliste bei jedem Wechsel bereinigt,
// kombinierte Last über viele Zyklen.
extension FreezeTests {

    private func rP(_ core: FreezeCore, host: UInt64, frames: Int = 256, rate: Double = 48_000) -> [Float] {
        var l = [Float](repeating: 0, count: frames), r = l
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            core.render(host: host, ticksPerFrame: 1000, sampleRate: rate, frames: frames, l: lp.baseAddress!, r: rp.baseAddress!)
        } }
        return l
    }

    private func longTake() -> FreezeTake {
        let a = (0..<40_000).map { Float($0 + 1) }
        return FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, 1)])
    }

    // R29p-01: Stopp zwischen Drain und Zulassung — der Zusatzstart am Ende verdrängt den gültigen Start nicht.
    @Test func stopBetweenDrainAndAdmissionDoesNotEvict() {
        func run(extra: Bool) -> [Float] {
            let clock = BarClock(); clock.beginSession()
            let core = FreezeCore(barClock: clock)
            let e = core.bind(longTake())
            _ = core.pushStart(pattern: 0, value: -1, at: 1_000_000, epoch: e)
            for k in 0..<(FreezeCore.blockEventCapacity - 1) { _ = core.pushCut(at: 1_001_000 + UInt64(k) * 10, epoch: e) }
            _ = rP(core, host: 1_010_000, frames: 64, rate: 44_100)
            if extra { _ = core.pushStart(pattern: 0, value: 5, at: 1_400_000, epoch: e) }
            var once = true
            core._afterQueueRender = { guard once else { return }; once = false; clock.stop(at: 1_400_000) }
            let out = rP(core, host: 1_256_000)
            core._afterQueueRender = nil
            return out
        }
        let x = run(extra: true), y = run(extra: false)
        #expect(x == y && y.contains { $0 != 0 })
    }

    // R29p-01: ein schon gespeicherter Start am inzwischen bekannten Ende verdrängt beim nächsten
    // gültigen Schnitt nicht den gültigen Start.
    @Test func storedInadmissibleEventDoesNotEvictAtCapacity() {
        func run(stored: Bool) -> [Float] {
            let clock = BarClock(); clock.beginSession()
            let core = FreezeCore(barClock: clock)
            let e = core.bind(longTake())
            _ = core.pushStart(pattern: 0, value: -1, at: 1_000_000, epoch: e)
            for k in 0..<62 { _ = core.pushCut(at: 1_001_000 + UInt64(k) * 10, epoch: e) }
            if stored { _ = core.pushStart(pattern: 0, value: 5, at: 1_400_000, epoch: e) }   // Vorrat voll (64)
            _ = rP(core, host: 1_500_000, frames: 64, rate: 44_100)            // alles fällig, ohne Ausgabe
            clock.stop(at: 1_400_000)
            _ = core.pushCut(at: 1_002_000, epoch: e)
            return rP(core, host: 1_256_000)
        }
        let x = run(stored: true), y = run(stored: false)                      // Referenz: 63 + 1, ohne Verdrängung
        #expect(x == y && y.contains { $0 != 0 })
    }

    // R29p-02: 63 zukünftige A-Einträge, Bind B, eine zukünftige B-Meldung, dann ein fälliger B-Start.
    @Test func partlyFullPendingListOfTheOldOccupancyDoesNotDelayB() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        let a = (0..<4000).map { Float($0 + 1) }
        let ea = core.bind(FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, 4000)]))
        for k in 0..<63 { _ = core.pushStart(pattern: 0, value: -1, at: 9_000_000 + UInt64(k), epoch: ea) }
        _ = rP(core, host: 1_000_000)
        let eb = core.bind(FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, 4000)]))
        _ = core.pushCut(at: 9_500_000, epoch: eb)
        #expect(core.pushStart(pattern: 0, value: -1, at: 1_256_000, epoch: eb))
        let out = rP(core, host: 1_256_000)
        #expect(out[0] == 1, "\(out[0])")
    }

    // R29p-03/R29q-01: kombinierte Last — voller Vorrat plus 64 Neuankünfte, die überlebenden 64 kommen
    // in umgekehrter Zeitfolge an (teure Sortierung), Starts über den Block verteilt, laufende
    // Ausklänge; acht Kanäle, 50 Zyklen; Referenz ohne Überlauf. Optimierter Lauf:
    // xcodebuild … -configuration Debug -derivedDataPath $TMPDIR/fof-opttest SWIFT_OPTIMIZATION_LEVEL=-O
    //   -only-testing:"VintageSequencerTests/FreezeTests/combinedLoadIsMeasuredOverManyCycles()" test
    @Test func combinedLoadIsMeasuredOverManyCycles() {
        func measure(overflow: Bool) -> (median: Double, max: Double, ok: Bool) {
            let a = (0..<200_000).map { Float($0 + 1) }
            let clock = BarClock(); clock.beginSession()
            var cores: [FreezeCore] = []
            var lb = [Float](repeating: 0, count: 64), rb = lb
            for _ in 0..<8 {
                let core = FreezeCore(barClock: clock)
                _ = core.bind(FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 0, audio: [0: (a, a, 1)]))
                cores.append(core)
            }
            var times: [Double] = [], ok = true
            var host: UInt64 = 1_000_000
            for cycle in 0..<50 {
                var before: [Int] = []
                for core in cores {
                    let e = core.occupancyEpoch
                    if overflow {
                        for k in 0..<64 { ok = core.pushStart(pattern: 0, value: Float((k + cycle) % 40), at: host - 64_000 + UInt64(k) * 1000, epoch: e) && ok }
                        lb.withUnsafeMutableBufferPointer { lp in rb.withUnsafeMutableBufferPointer { rp in
                            core.render(host: host - 64_000, ticksPerFrame: 1000, sampleRate: 44_100, frames: 64, l: lp.baseAddress!, r: rp.baseAddress!)
                        } }
                        ok = ok && core._carried == FreezeCore.blockEventCapacity
                    }
                    // Die Überlebenden: umgekehrte Ankunft, Zeiten über den Messblock verteilt.
                    for k in (0..<64).reversed() { ok = core.pushStart(pattern: 0, value: Float(k % 40), at: host + UInt64(k) * 1000, epoch: e) && ok }
                    before.append(core.overflow.load(ordering: .relaxed))
                }
                let t0 = DispatchTime.now().uptimeNanoseconds
                for core in cores {
                    lb.withUnsafeMutableBufferPointer { lp in rb.withUnsafeMutableBufferPointer { rp in
                        core.render(host: host, ticksPerFrame: 1000, sampleRate: 48_000, frames: 64, l: lp.baseAddress!, r: rp.baseAddress!)
                    } }
                }
                times.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6)
                for (i, core) in cores.enumerated() {
                    ok = ok && core.overflow.load(ordering: .relaxed) - before[i] == (overflow ? 64 : 0)
                }
                host += 128_000
            }
            let s = times.sorted()
            return (s[25], s[49], ok && cores.allSatisfy { $0.started.load(ordering: .relaxed) > 0 })
        }
        let full = measure(overflow: true), ref = measure(overflow: false)
        let block = 64.0 / 48.0
        try? String(format: "Kombinierte Last (8 Kanäle, 64 + 64 Meldungen, Überlebende umgekehrt, 64 Frames, 50 Zyklen): Median %.3f ms, Maximum %.3f ms; ohne Überlauf: Median %.3f ms, Maximum %.3f ms; Blockzeit %.3f ms (%@)\n",
                    full.median, full.max, ref.median, ref.max, block, _isDebugAssertConfiguration() ? "ohne Optimierung" : "-O")
            .write(toFile: NSTemporaryDirectory() + "fof-freeze-load.txt", atomically: true, encoding: .utf8)
        #expect(full.ok && ref.ok)
        if !_isDebugAssertConfiguration() { #expect(full.max < block && ref.max < block, "\(full.max) \(ref.max) ms") }
    }

    /// Testprüfung 29 (v1.20.140): ein abgelehnter Freeze-Start bzw. -Schnitt (voller Ring) wird
    /// im nächsten Puls wiederholt — Start mit Lage, Schnitt erneut; danach Ruhe.
    @Test func freezeTickRetriesARejectedPush() {
        var log: [String] = []
        var accept = false
        func step(muted: Bool, start atStart: Bool, joined: Bool = false, _ audible: Bool) -> Bool {
            TickKernel.freezeStep(muted: muted, atLoopStart: atStart, joined: joined, wasAudible: audible,
                                  cut: { log.append("cut"); return accept },
                                  start: { log.append($0 ? "start" : "join"); return accept })
        }
        var audible = false
        audible = step(muted: false, start: true, audible)         // Schleifenbeginn abgelehnt
        #expect(!audible && log == ["start"])
        accept = true
        audible = step(muted: false, start: false, audible)        // nächster Puls: Einstieg mit Lage
        #expect(audible && log == ["start", "join"])
        audible = step(muted: false, start: false, audible)        // läuft: keine Meldung
        #expect(audible && log.count == 2)
        accept = false
        audible = step(muted: true, start: false, audible)         // Schnitt abgelehnt
        #expect(audible && log.last == "cut")
        accept = true
        audible = step(muted: true, start: false, audible)         // wiederholt, angenommen
        #expect(!audible && log.suffix(2) == ["cut", "cut"])
        audible = step(muted: true, start: false, audible)         // stumm: keine Meldung
        #expect(!audible && log.count == 4)
        // Neue Spur mitten in der Schleife: Einstieg mit Lage, auch wenn „hörbar“ schon gilt.
        #expect(step(muted: false, start: false, joined: true, true) && log.last == "join")
    }

    /// R29x-03: Wiederholung abgelehnter Freeze-Meldungen im echten Takt-Thread mit vollem Ring.
    /// Start auf dem Schleifenbeginn abgelehnt → im nächsten Puls genau ein Einstieg mit dessen Lage
    /// und Host-Zeit, danach Ruhe; Schnitt beim Verstummen abgelehnt → im nächsten Puls genau ein
    /// Schnitt, danach Ruhe.
    @Test func freezeRetryThroughTheTickWithAFullRing() async throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        rack._instantiateOverride = { _, done in done(AVAudioUnitSampler()) }
        defer { rack._instantiateOverride = nil }
        let ch = try #require(rack.addChannel(name: "Frz"))
        rack.setMuted(ch, true)
        rack.setInstrument(Self.retrySampler, for: ch)
        try #require(rack.instrumentStatus[ch] == .ready)
        for x in engine.patterns[0].tracks { for i in x.lane.steps.indices { x.lane.steps[i].isActive = false } }
        let t = engine.patterns[0].tracks[0]
        t.instrumentID = ch
        t.lane.stepCount = 4
        t.lane.steps[0].isActive = true; t.lane.steps[0].notes = [60]; t.lane.steps[0].probability = 1
        engine.publishSnapshot()
        guard rack.outputSampleRate != nil else { Issue.record("kein Audiogerät"); return }
        engine.freezeChannel(ch)
        let deadline = Date().addingTimeInterval(60)
        while engine.freezeRecords[ch] == nil, engine.freezeJobs[ch] != nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try #require(engine.freezeRecords[ch] != nil, "nicht eingefroren")
        let core = rack.freezeCore(rack.route(for: ch))
        let q = core.queue
        let holdBy = Date().addingTimeInterval(5)
        while !q._holdConsumer() {
            try #require(Date() < holdBy, "Konsument nicht übernommen")
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        defer { q._releaseConsumer() }
        _ = q._popAllForTest()
        try #require(q.isActive, "Freeze-Warteschlange inaktiv")
        let epoch = q.occupancyEpoch
        // Genau so viele Versuche, wie der Ring fasst, und einer mehr: der letzte muss abgewiesen werden.
        func fill() throws {
            let r0 = q._rejectedCount
            var ok = 0
            for _ in 0...64 where q.pushParameterFromTick(address: 99, value: 0, at: 1, epoch: epoch) { ok += 1 }
            try #require(ok == 64 && q._rejectedCount == r0 + 1, "Ring nicht voll: \(ok)")
        }
        engine.publishSnapshot()
        engine._rt1SetupRuntimesForTest()
        let gap = HostTime.nanosToMachTime(UInt64(60.0 / (engine.bpm * 24.0) * 1_000_000_000))
        let t0 = mach_absolute_time() + 1_000_000_000
        func tick(_ p: Int) -> [AUEvent] {
            engine.clockTick(at: t0 + UInt64(p) * gap)
            return q._popAllForTest().filter { $0.address != 99 }
        }
        try fill()
        let before = q._rejectedCount
        #expect(tick(0).isEmpty && q._rejectedCount == before + 1, "Start auf dem Schleifenbeginn abgelehnt")
        _ = q._popAllForTest()                                          // Platz schaffen
        let rejoin = tick(1)
        #expect(rejoin.count == 1, "\(rejoin.count)")
        if let e = rejoin.first {
            #expect(e.isParameter && UInt32(truncatingIfNeeded: e.address) == 0 && Float(bitPattern: e.packed) == 1,
                    "Einstieg mit Lage 1: \(Float(bitPattern: e.packed))")
            #expect(e.hostTime == t0 + gap - q.latencyAdvance, "Host-Zeit des Pulses")
        }
        #expect(tick(2).isEmpty && tick(3).isEmpty, "danach Ruhe")
        // Verstummen: eine andere Spur solo — die Freeze-Spur wird stumm.
        let other = engine.patterns[0].tracks[1]
        other.isSolo = true
        engine.publishSnapshot()
        try #require(engine.freezeRecords[ch] != nil, "Solo taut nicht auf")
        try fill()
        let beforeCut = q._rejectedCount
        #expect(tick(4).isEmpty && q._rejectedCount == beforeCut + 1, "Schnitt abgelehnt")
        _ = q._popAllForTest()
        let cut = tick(5)
        #expect(cut.count == 1 && cut.first.map { UInt32(truncatingIfNeeded: $0.address) == UInt32(truncatingIfNeeded: FreezeCore.cutAddress) } == true,
                "ein wiederholter Schnitt: \(cut.map { $0.address })")
        #expect(tick(6).isEmpty && tick(7).isEmpty, "danach Ruhe")
        engine.stop()
    }

    // R9zj-01: Start am Schleifenanfang mit Vorlauf schneidet die alte Stimme erst am Schleifenanfang, nicht am früheren
    // Startzeitpunkt des Vorlaufs.
    @Test func prerollStartKeepsTheOldVoiceUntilTheLoopStart() {
        let clock = BarClock(); clock.beginSession()
        let core = FreezeCore(barClock: clock)
        let a = [Float](repeating: 0.25, count: 8000), z = [Float](repeating: 0, count: 8000)
        let take = FreezeTake(sampleRate: 48_000, framesPerPulse: 100, prerollFrames: 100, audio: [0: (a, a, 8000), 1: (z, z, 8000)])
        let e = core.bind(take)
        core.pushStart(pattern: 0, value: 10, at: 1_000_000, epoch: e)
        core.pushStart(pattern: 1, value: -1, at: 1_050_000, epoch: e)        // Vorlauf 100 Frames → Schleifenanfang Frame 150
        let out = r6(core, host: 1_000_000)
        #expect(out[140] == 0.25, "alte Stimme bis zum Schleifenanfang ungedämpft: \(out[140])")
        #expect(out[250] < 0.25, "danach Ausblendung")
    }

    private static let retrySampler = PluginRef(description: AudioComponentDescription(
        componentType: kAudioUnitType_MusicDevice, componentSubType: kAudioUnitSubType_Sampler, componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0, componentFlagsMask: 0), name: "AUSampler")
}
