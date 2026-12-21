import CoreMIDI
import Foundation
import Testing
import Atomics
@testable import VintageSequencer

/// Looper-Pedal (v1.20.458): Tritte gehen mit Zeit an Main, Main erkennt Tippen, Doppeltippen, Halten.
/// Ohne Aufnahme (die öffnete den Mikrofoneingang): Spielen, Stoppen und Löschen mit vorhandenem Material.
@MainActor
struct LooperPedalTests {

    @Test func pedalEdgesGoToMainAndAreConsumed() {
        let q = AUEventQueue(); q.setActive(true)
        let qs = UnsafeMutablePointer<Unmanaged<AUEventQueue>>.allocate(capacity: 1); qs[0] = Unmanaged.passRetained(q)
        defer { qs[0].release(); qs.deallocate() }
        let keys = LiveKeys(queues: qs, count: 1, owner: NSObject())
        keys.setTarget(0)
        keys.controls.publish([ControllerEntry(cc: 64, channel: -1, source: 0, mode: .button, pass: false, effect: false,
                                               queue: 5, epoch: 0, address: 0, a: 0, b: 0, state: 0, stamp: 1,
                                               inputStamp: 1, startsAtA: false, looper: true, mirror: false)])
        func ms(_ v: UInt64) -> UInt64 { HostTime.nanosToMachTime(v * 1_000_000) }
        keys.receive(0xB0, 64, 0, time: ms(10))      // erstes „oben“: kein Tritt
        keys.receive(0xB0, 64, 127, time: ms(200))
        keys.receive(0xB0, 64, 100, time: ms(250))   // weiter unten
        keys.receive(0xB0, 64, 0, time: ms(300))
        var got: [(Int, Bool, UInt64)] = []
        keys.controls.looperEvents.drain { got.append(($0, $1, $2)) }
        #expect(got.map(\.0) == [5, 5] && got.map(\.1) == [true, false] && got.map(\.2) == [ms(200), ms(300)])
        var midi = 0
        q.render(hostStart: 1_000, hostValid: true, frames: 512, ticksPerFrame: 1) { _, _ in midi += 1 }
        #expect(midi == 0, "das Pedal geht nicht ans Instrument")
    }

    @Test func pedalRoundTrip() throws {
        var c = InstrumentChannelData(name: "Loop")
        c.looperPedal = LooperPedal(cc: 64, midiChannel: 2)
        let d = try JSONEncoder().encode(c)
        #expect(try JSONDecoder().decode(InstrumentChannelData.self, from: d).looperPedal == c.looperPedal)
        #expect(!String(decoding: try JSONEncoder().encode(InstrumentChannelData(name: "x")), as: UTF8.self).contains("looperPedal"))
        c.looperPedal = LooperPedal(cc: 121)
        let bad = try JSONEncoder().encode(c)
        #expect(throws: (any Error).self) { try JSONDecoder().decode(InstrumentChannelData.self, from: bad) }
    }

    private func loopEngine() throws -> (SequencerEngine, UUID) {
        let e = SequencerEngine()
        let ch = try #require(e.addAudioLoopTrack().first?.track.instrumentID)
        let st = try #require(AudioLoopStorage(bars: 1, sampleRate: 48_000, bpm: 120))
        for i in 0..<st.frames { st.left[i] = 0.3; st.right[i] = 0.3 }
        e.rack._setLoopStorage(st, for: ch)
        return (e, ch)
    }

    private func t(_ s: Double) -> UInt64 { HostTime.nanosToMachTime(UInt64(s * 1e9)) + 1_000_000 }

    @Test func tapPlaysDoubleTapStops() throws {
        let (e, ch) = try loopEngine()
        e.setLooperPedalUndoable(ch, LooperPedal(cc: 64), actionName: "Learn")
        e.looperPedal(ch, down: true, at: t(0))
        #expect(!e.transportState.isPlaying, "im Stillstand mit Material erst beim Loslassen (Codex 170-4)")
        e.looperPedal(ch, down: false, at: t(0.1))
        #expect(e.transportState.isPlaying)
        e.looperPedal(ch, down: true, at: t(0.25))
        e.looperPedal(ch, down: false, at: t(0.3))
        #expect(!e.transportState.isPlaying, "Doppeltippen hält an")
        // Später einzeln: spielt wieder.
        e.looperPedal(ch, down: true, at: t(2))
        e.looperPedal(ch, down: false, at: t(2.1))
        #expect(e.transportState.isPlaying)
        e.stop()
    }

    @Test func holdClearsWithUndo() async throws {
        let (e, ch) = try loopEngine()
        e.setLooperPedalUndoable(ch, LooperPedal(cc: 64), actionName: "Learn")
        let um = e.documentUndo
        e.undoManager = um
        e.looperPedal(ch, down: true, at: t(0))
        try await Task.sleep(nanoseconds: UInt64((SequencerEngine.looperHoldTime + 0.3) * 1e9))
        try await waitUntil(10) { e.rack.loopCore(for: ch)?.hasMaterial == false }
        #expect(!e.transportState.isPlaying)
        #expect(e.rack.loopCore(for: ch)?.hasMaterial == false)
        e.looperPedal(ch, down: false, at: t(2))
        um.undo()
        #expect(e.rack.loopCore(for: ch)?.hasMaterial == true)
    }

    /// Codex 170-5: Main beschäftigt, Tritt 1,7 s nach Eingangszeit gehalten – löscht ohne vorher zu spielen.
    @Test func longHoldByInputTimeClearsEvenIfMainWasBusy() throws {
        let (e, ch) = try loopEngine()
        e.setLooperPedalUndoable(ch, LooperPedal(cc: 64), actionName: "Learn")
        e.undoManager = e.documentUndo
        e.looperPedal(ch, down: true, at: t(0))
        e.looperPedal(ch, down: false, at: t(1.7))
        #expect(!e.transportState.isPlaying)
        #expect(e.rack.loopCore(for: ch)?.hasMaterial == false)
    }

    /// Codex 170-2: Pedal während des Haltens entfernt – nichts wird gelöscht.
    @Test func removingPedalCancelsHold() async throws {
        let (e, ch) = try loopEngine()
        e.setLooperPedalUndoable(ch, LooperPedal(cc: 64), actionName: "Learn")
        e.looperPedal(ch, down: true, at: t(0))
        #expect(e.setLooperPedalUndoable(ch, nil, actionName: "x"))
        try await Task.sleep(nanoseconds: UInt64((SequencerEngine.looperHoldTime + 0.3) * 1e9))
        #expect(e.rack.loopCore(for: ch)?.hasMaterial == true)
    }

    // MARK: Freie erste Aufnahme (Schritt 2)

    @Test func barChoiceKeepsTempoInOneOctave() {
        #expect(SequencerEngine.freeTakeBars(seconds: 2, quartersPerBar: 4) == (1, 120, 1))
        #expect(SequencerEngine.freeTakeBars(seconds: 8, quartersPerBar: 4) == (4, 120, 1))
        // Kurze Phrase (v1.20.469): 1,37 s füllt einen Takt zweimal bei rund 87,6 BPM statt 175 BPM.
        let short = SequencerEngine.freeTakeBars(seconds: 1.37, quartersPerBar: 4)
        #expect(short.bars == 1 && short.repeats == 2 && abs(short.bpm - 87.59) < 0.05)
        #expect(SequencerEngine.freeTakeBars(seconds: 0.6, quartersPerBar: 4).repeats == 4)
        let r = SequencerEngine.freeTakeBars(seconds: 5.1, quartersPerBar: 4)
        #expect(r.bars == 2 && (70...140).contains(r.bpm))
    }

    /// Zwei Tritte im Abstand von 2,5 s: Schleife aus genau dieser Strecke, Tempo daraus, Wiedergabe läuft.
    @Test func freeTakeCutsBetweenTapsAndSetsTempo() throws {
        let e = SequencerEngine()
        let ch = try #require(e.addAudioLoopTrack().first?.track.instrumentID)
        e.setLooperPedalUndoable(ch, LooperPedal(cc: 64), actionName: "Learn")
        e.undoManager = e.documentUndo
        e.refreshLooperFreeCapture()
        let sr = try #require(e.rack.loopSampleRate)
        let cap = e.rack.loops.freeCapture
        #expect(cap.isEnabled)
        // Eingang: Frame-Index als Wert (Rampe), Blöcke à 512 mit passender Hostzeit, 4 s lang.
        let tpf = Double(HostTime.nanosToMachTime(1_000_000_000)) / sr
        let base = mach_absolute_time()
        let block = 512
        let buf = UnsafeMutablePointer<Float>.allocate(capacity: block); defer { buf.deallocate() }
        let chans = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: 1); defer { chans.deallocate() }
        chans[0] = buf
        var f = 0
        while Double(f) < 4 * sr {
            for i in 0..<block { buf[i] = Float(f + i) / 1e6 }
            cap.write(host: base &+ UInt64(Double(f) * tpf), frames: block, ticksPerFrame: tpf, sampleRate: sr,
                      discontinuity: false, channels: chans, channelCount: 1)
            f += block
        }
        let t1 = base &+ UInt64(0.5 * sr * tpf), t2 = base &+ UInt64(3.0 * sr * tpf)
        #expect(e.nextPedalMode() == .free)
        e.rack.kickLoopDisplays()
        #expect(e.controllers.pedalMode == .free)
        e.finishFreeTake(ch, from: t1, to: t2)
        let st = try #require(e.rack.loopMaterial(ch))
        #expect(st.bars == 1 && abs(Double(st.frames) - 2.5 * sr) <= 2)
        #expect(abs(e.projectBPM - 96) < 0.05, "4 Viertel in 2,5 s = 96 BPM")
        // Inhalt beginnt beim ersten Tritt (hinter der Einblendung).
        let k = 1000
        #expect(abs(Double(st.left[k]) * 1e6 - (0.5 * sr + Double(k))) <= 2)
        #expect(e.transportState.isPlaying)
        e.stop()
        e.documentUndo.undo()
        #expect(e.rack.loopCore(for: ch)?.hasMaterial == false)
    }

    /// v1.20.469: kurze Phrase (1,37 s) füllt einen Takt zweimal hintereinander, Tempo rund 87,6 statt 175 BPM.
    @Test func shortPhraseRepeatsToFillABar() throws {
        let e = SequencerEngine()
        let ch = try #require(e.addAudioLoopTrack().first?.track.instrumentID)
        e.setLooperPedalUndoable(ch, LooperPedal(cc: 64), actionName: "Learn")
        e.refreshLooperFreeCapture()
        let sr = try #require(e.rack.loopSampleRate)
        let cap = e.rack.loops.freeCapture
        let tpf = Double(HostTime.nanosToMachTime(1_000_000_000)) / sr
        let base = mach_absolute_time()
        let block = 512
        let buf = UnsafeMutablePointer<Float>.allocate(capacity: block); defer { buf.deallocate() }
        let chans = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: 1); defer { chans.deallocate() }
        chans[0] = buf
        var f = 0
        while Double(f) < 3 * sr {
            for i in 0..<block { buf[i] = Float(f + i) / 1e6 }
            cap.write(host: base &+ UInt64(Double(f) * tpf), frames: block, ticksPerFrame: tpf, sampleRate: sr,
                      discontinuity: false, channels: chans, channelCount: 1)
            f += block
        }
        e.finishFreeTake(ch, from: base &+ UInt64(0.5 * sr * tpf), to: base &+ UInt64(1.87 * sr * tpf))
        let st = try #require(e.rack.loopMaterial(ch))
        let phrase = st.frames / 2
        #expect(st.bars == 1 && abs(Double(phrase) - 1.37 * sr) <= 2)
        #expect(abs(e.projectBPM - 87.59) < 0.05)
        #expect(st.left[1000] == st.left[phrase + 1000], "zweite Hälfte wiederholt die Phrase")
        e.stop()
    }

    /// Codex 171-5: zu kurze Phrase (über 300 BPM) wird nicht übernommen.
    @Test func tooShortPhraseIsRejected() throws {
        let e = SequencerEngine()
        let ch = try #require(e.addAudioLoopTrack().first?.track.instrumentID)
        e.setLooperPedalUndoable(ch, LooperPedal(cc: 64), actionName: "Learn")
        e.refreshLooperFreeCapture()
        let sr = try #require(e.rack.loopSampleRate)
        let cap = e.rack.loops.freeCapture
        let tpf = Double(HostTime.nanosToMachTime(1_000_000_000)) / sr
        let base = mach_absolute_time()
        let buf = UnsafeMutablePointer<Float>.allocate(capacity: 512); defer { buf.deallocate() }
        buf.initialize(repeating: 0.1, count: 512)
        let chans = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: 1); defer { chans.deallocate() }
        chans[0] = buf
        var f = 0
        while Double(f) < 2 * sr {
            cap.write(host: base &+ UInt64(Double(f) * tpf), frames: 512, ticksPerFrame: tpf, sampleRate: sr,
                      discontinuity: false, channels: chans, channelCount: 1)
            f += 512
        }
        let bpm = e.projectBPM
        e.finishFreeTake(ch, from: base &+ UInt64(0.2 * sr * tpf), to: base &+ UInt64(0.35 * sr * tpf))   // 0,15 s: auch ×4 zu schnell
        #expect(e.rack.loopCore(for: ch)?.hasMaterial == false)
        #expect(e.projectBPM == bpm)
    }

    // MARK: Overdub auf den Tritt (Schritt 3)

    /// Beginn und Ende zur Hostzeit statt am Takt: nur die Strecke zwischen den Tritten wird überspielt.
    @Test func punchOverdubWritesOnlyBetweenTaps() throws {
        let sr = 48_000.0
        let tps = AudioLoopCore.hostTicksPerSecond
        let tpf = tps / sr
        let barTicks = UInt64(2 * tps)                       // 120 BPM, 4/4
        let clock = BarClock(); clock.beginSession()
        let core = AudioLoopCore(barClock: clock)
        let st = try #require(AudioLoopStorage(bars: 1, sampleRate: sr, bpm: 120))
        core.bind(st)
        core.configure(AudioLoopSettings(), latencyFrames: 0, sampleRate: sr)
        let h0: UInt64 = 1_000_000_000
        for b in 0..<4 { clock.publish(bar: b, host: h0 + UInt64(b) * barTicks) }
        let buf = UnsafeMutablePointer<Float>.allocate(capacity: 100); defer { buf.deallocate() }
        buf.update(repeating: 0.5, count: 100)
        let ptrs = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: 1); defer { ptrs.deallocate() }
        ptrs[0] = buf
        var host = h0
        func feed(untilSeconds s: Double) {
            while host < h0 + UInt64(s * tps) {
                core.consumeInput(host: host, frames: 100, sampleRate: sr, channels: ptrs, channelCount: 1)
                host += UInt64(100 * tpf)
            }
        }
        feed(untilSeconds: 0.2)
        // Tritt bei 0,5 s (mitten im Takt 0), Ende bei 1,0 s.
        core.setPunch(in: h0 + UInt64(0.5 * tps))
        core.setRecording(true)
        feed(untilSeconds: 0.8)
        #expect(core.state == .recording, "Beginn auf den Tritt, nicht erst am nächsten Takt")
        core.punchOut(at: h0 + UInt64(1.0 * tps))
        feed(untilSeconds: 1.2)
        #expect(core.state == .idle, "Ende auf den Tritt, nicht erst am Schleifenende")
        let at = { (s: Double) in st.left[Int(s * sr)] }
        #expect(at(0.3) == 0, "vor dem Tritt nichts")
        #expect(abs(at(0.75) - 0.5) < 1e-6, "dazwischen überspielt")
        #expect(at(1.1) == 0, "nach dem zweiten Tritt nichts")
    }

    /// Codex 172-4/3: Taktwechsel vor dem Tritt startet nichts; liegt das Ende schon zurück, wird nichts geschrieben.
    @Test func punchIgnoresBarBeforeTapAndLateEnd() throws {
        let sr = 48_000.0
        let tps = AudioLoopCore.hostTicksPerSecond
        let tpf = tps / sr
        let barTicks = UInt64(2 * tps)
        let clock = BarClock(); clock.beginSession()
        let core = AudioLoopCore(barClock: clock)
        let st = try #require(AudioLoopStorage(bars: 2, sampleRate: sr, bpm: 120))
        core.bind(st)
        core.configure(AudioLoopSettings(), latencyFrames: 0, sampleRate: sr)
        let h0: UInt64 = 1_000_000_000
        for b in 0..<4 { clock.publish(bar: b, host: h0 + UInt64(b) * barTicks) }
        let buf = UnsafeMutablePointer<Float>.allocate(capacity: 100); defer { buf.deallocate() }
        buf.update(repeating: 0.5, count: 100)
        let ptrs = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: 1); defer { ptrs.deallocate() }
        ptrs[0] = buf
        var host = h0
        func feed(untilSeconds s: Double) {
            while host < h0 + UInt64(s * tps) {
                core.consumeInput(host: host, frames: 100, sampleRate: sr, channels: ptrs, channelCount: 1)
                host += UInt64(100 * tpf)
            }
        }
        feed(untilSeconds: 1.9)
        core.setPunch(in: h0 + UInt64(2.1 * tps))           // Tritt kurz nach der Eins von Takt 1
        core.setRecording(true)
        feed(untilSeconds: 2.05)
        #expect(core.state != .recording, "Taktwechsel vor dem Tritt startet nicht")
        feed(untilSeconds: 2.3)
        #expect(core.state == .recording)
        #expect(st.left[Int(2.02 * sr)] == 0 && abs(st.left[Int(2.25 * sr)] - 0.5) < 1e-6)
        core.punchOut(at: h0 + UInt64(2.5 * tps))
        feed(untilSeconds: 2.7)
        #expect(core.state == .idle)
        // Spät verarbeitet: Ein- und Austritt liegen beide schon zurück → nichts geschrieben.
        core.setPunch(in: h0 + UInt64(2.8 * tps), out: h0 + UInt64(2.9 * tps))
        core.setRecording(true)
        feed(untilSeconds: 3.3)
        #expect(core.state == .idle)
        #expect(st.left[Int(3.1 * sr)] == 0)
    }

    /// v1.20.469: Werte um 64 (Expression-Pedal, Regler, zitterndes Pedal) und Kontaktprellen lösen keine Tritte aus.
    @Test func pedalIgnoresWobbleAndBounce() {
        let q = AUEventQueue(); q.setActive(true)
        let qs = UnsafeMutablePointer<Unmanaged<AUEventQueue>>.allocate(capacity: 1); qs[0] = Unmanaged.passRetained(q)
        defer { qs[0].release(); qs.deallocate() }
        let keys = LiveKeys(queues: qs, count: 1, owner: NSObject())
        keys.setTarget(0)
        keys.controls.publish([ControllerEntry(cc: 4, channel: -1, source: 0, mode: .button, pass: false, effect: false,
                                               queue: 2, epoch: 0, address: 0, a: 0, b: 0, state: 0, stamp: 1,
                                               inputStamp: 1, startsAtA: false, looper: true, mirror: false)])
        func ms(_ v: UInt64) -> UInt64 { HostTime.nanosToMachTime(v * 1_000_000) }
        var t: UInt64 = 0
        keys.receive(0xB0, 4, 10, time: ms(t))
        for v: UInt8 in [60, 66, 62, 70, 58, 90, 40, 64, 95, 33] { t += 30; keys.receive(0xB0, 4, v, time: ms(t)) }
        var got: [Bool] = []
        keys.controls.looperEvents.drain { _, d, _ in got.append(d) }
        #expect(got.isEmpty, "Schwanken um 64 ist kein Tritt")
        // Echter Tritt mit Prellen: 127, 10 ms später 0 und wieder 127 → ein Unten; Loslassen später → ein Oben.
        t += 100; keys.receive(0xB0, 4, 127, time: ms(t))
        keys.receive(0xB0, 4, 0, time: ms(t + 5)); keys.receive(0xB0, 4, 127, time: ms(t + 10))
        t += 300; keys.receive(0xB0, 4, 0, time: ms(t))
        keys.controls.looperEvents.drain { _, d, _ in got.append(d) }
        #expect(got == [true, false])
    }

    @Test func relearnSurvivesRoutingAndDoesNotPlay() throws {
        let (e, ch) = try loopEngine()
        defer { e.cancelControllerLearn(announce: false) }
        for cc in [64, 64, 66] {
            e.learnLooperPedal(channel: ch)
            e.controllerLearnStructureDidChange()
            #expect(e.controllers.phase != .idle)
            e.liveKeys.receive(0xB0, 64, 127, time: mach_absolute_time())
            var edges = 0
            e.liveKeys.controls.looperEvents.drain { _, _, _ in edges += 1 }
            #expect(edges == 0)
            e.finishControllerLearn((0, 0, cc))
            #expect(e.controllers.projectPedal?.cc == cc)
        }
    }

    @Test func deletingLoopOwnsChannel() throws {
        let (e, ch) = try loopEngine()
        e.undoManager = e.documentUndo
        let track = try #require(e.looperTrack(ch))
        let storage = e.rack.loopMaterial(ch)
        let index = try #require(e.currentPattern.tracks.firstIndex { $0 === track })
        e.removeTrackUndoable(at: index, actionName: "Delete")
        #expect(e.rack.channel(ch) == nil)
        e.documentUndo.undo()
        #expect(e.looperTrack(ch) === track)
        #expect(e.rack.loopMaterial(ch) === storage)
        e.documentUndo.redo()
        #expect(e.rack.channel(ch) == nil)
    }

    @Test func repeatedCaptureThroughMIDI() throws {
        let (e, ch) = try loopEngine()
        defer { e.cancelControllerLearn(announce: false) }
        func send(_ cc: UInt32, _ value: UInt32) {
            var list = MIDIEventList()
            var word: UInt32 = 0x20B20000 | cc << 8 | value
            withUnsafeMutablePointer(to: &list) { ptr in
                let packet = MIDIEventListInit(ptr, ._1_0)
                _ = MIDIEventListAdd(ptr, MemoryLayout<MIDIEventList>.size, packet, mach_absolute_time(), 1, &word)
                e.midi.handleKeys(ptr, source: 0)
            }
        }
        e.learnLooperPedal(channel: ch)
        send(12, 127)
        e.cancelControllerLearn(announce: false)
        for cc: UInt32 in [64, 64, 65] {
            e.learnLooperPedal(channel: ch)
            send(1, 23)
            send(64, 0)
            #expect(e.midi.takeControllerCapture() == nil)
            send(cc, 127)
            let cap = try #require(e.midi.takeControllerCapture())
            #expect(cap.cc == Int(cc) && cap.channel == 2)
            e.finishControllerLearn(cap)
            #expect(e.controllers.learnedPedal?.cc == Int(cc))
            send(cc, 108)
            send(cc, 45)
            send(cc, 0)
            var edges = 0
            e.liveKeys.controls.looperEvents.drain { _, _, _ in edges += 1 }
            #expect(edges == 0)
            #expect(e.controllers.phase == .idle)
        }
    }

    @Test func queuedTapCannotCrossAssignment() throws {
        let (e, ch) = try loopEngine()
        e.setLooperPedalUndoable(ch, LooperPedal(cc: 64), actionName: "Learn")
        e.liveKeys.receive(0xB0, 64, 127, time: t(1))
        e.liveKeys.receive(0xB0, 64, 0, time: t(1.1))
        e.setLooperPedalUndoable(ch, LooperPedal(cc: 65), actionName: "Learn")
        e.liveKeys.controls.looperEvents.onEvents?()
        #expect(!e.isPlaying)
        #expect(e.controllers.looperGesture[ch] == nil)
        e.liveKeys.receive(0xB0, 65, 127, time: t(2))
        e.liveKeys.receive(0xB0, 65, 0, time: t(2.1))
        e.liveKeys.controls.looperEvents.onEvents?()
        #expect(e.isPlaying)
        e.stop()
    }

    @Test func duplicateHasIndependentLoopAndSliceStaysBound() throws {
        let (e, ch) = try loopEngine()
        e.setLooperPedalUndoable(ch, LooperPedal(cc: 64), actionName: "Learn")
        let index = try #require(e.currentPattern.tracks.firstIndex { $0.isAudioLoop })
        let copy = try #require(e.duplicateTrack(at: index).first?.track.instrumentID)
        #expect(copy != ch && e.rack.channel(copy)?.looperPedal == nil)
        #expect(e.rack.loopMaterial(copy) != nil && e.rack.loopMaterial(copy) !== e.rack.loopMaterial(ch))
        let slice = try #require(e.currentPattern.tracks.first { !$0.isAudioLoop })
        slice.output = .instrument(ch)
        e.undoManager = e.documentUndo
        e.removeLoopChannelUndoable(ch, actionName: "Delete")
        #expect(e.rack.channel(ch) == nil && e.rack.channel(copy) != nil)
        #expect(slice.output == .instrument(ch))
        e.documentUndo.undo()
        #expect(e.looperTrack(ch) != nil && slice.output == .instrument(ch))
    }

    @Test func orphanRecoversOnceMuted() throws {
        let e = SequencerEngine()
        let id = try #require(e.rack.addAudioLoopChannel(name: "Recovered"))
        for _ in 0..<2 {
            let data = try #require(e.saveData())
            #expect(e.loadData(data))
            for p in e.patterns {
                let rows = p.tracks.filter { $0.output == .audioLoop(id) }
                #expect(rows.count == 1 && rows.first?.isMuted == true)
            }
        }
    }

    @Test func linearChannelReturnsAtSameIndex() throws {
        let e = SequencerEngine()
        let id = try #require(e.addLinearAudioTrackUndoable(actionName: "Add"))
        let index = e.rack.channels.firstIndex { $0.id == id }
        e.undoManager = e.documentUndo
        e.removeLinearAudioTrackUndoable(id, actionName: "Delete")
        #expect(e.rack.channel(id) == nil)
        e.documentUndo.undo()
        #expect(e.rack.channels.firstIndex { $0.id == id } == index)
        e.documentUndo.redo()
        #expect(e.rack.channel(id) == nil)
    }

    @Test func quickReleaseCannotBecomeDestructiveHold() throws {
        let (e, ch) = try loopEngine()
        e.setLooperPedalUndoable(ch, LooperPedal(cc: 64), actionName: "Learn")
        e.liveKeys.receive(0xB0, 64, 127, time: t(1))
        e.liveKeys.receive(0xB0, 64, 0, time: t(1.005))
        e.liveKeys.controls.looperEvents.onEvents?()
        #expect(e.controllers.looperGesture[ch]?.hold == nil)
        #expect(e.rack.loopCore(for: ch)?.hasMaterial == true)
        e.stop()
    }

    @Test func oldSharedLoopOnlyLeavesWithLastRow() throws {
        let (e, ch) = try loopEngine()
        let t = try #require(e.looperTrack(ch))
        let copy = t.freshCopy()
        copy.row = UUID()
        e.currentPattern.tracks.append(copy)
        let i = try #require(e.currentPattern.tracks.firstIndex { $0 === t })
        let removed = e.removeTrack(at: i)
        #expect(e.rack.channel(ch) != nil)
        let last = e.removeTrack(at: try #require(e.currentPattern.tracks.firstIndex { $0 === copy }))
        #expect(e.rack.channel(ch) == nil)
        e.insertPlacements(last)
        e.insertPlacements(removed)
        #expect(e.rack.loopCore(for: ch)?.hasMaterial == true)
        #expect(e.looperTrack(ch) === t)
    }

    @Test func busyLoopRemovalLeavesRowAndChannel() throws {
        let (e, ch) = try loopEngine()
        let core = try #require(e.rack.loopCore(for: ch))
        core.setRecording(true)
        defer { core.setRecording(false) }
        e.removeLoopChannelUndoable(ch, actionName: "Delete")
        #expect(e.looperTrack(ch) != nil && e.rack.loopCore(for: ch) === core)
    }

    @Test func disconnectCancelsHoldAndResetsInput() throws {
        let (e, ch) = try loopEngine()
        e.setLooperPedalUndoable(ch, LooperPedal(cc: 64), actionName: "Learn")
        e.liveKeys.receive(0xB0, 64, 127, time: t(1))
        e.liveKeys.controls.looperEvents.onEvents?()
        #expect(e.controllers.looperGesture[ch]?.hold != nil)
        e.midi.onKeySourcesChanged?()
        #expect(e.controllers.looperGesture[ch] == nil)
        e.liveKeys.receive(0xB0, 64, 127, time: t(2))
        e.liveKeys.receive(0xB0, 64, 0, time: t(2.1))
        e.liveKeys.controls.looperEvents.onEvents?()
        #expect(e.isPlaying)
        e.stop()
    }

    @Test func overflowInvalidatesIncompleteGestures() throws {
        let (e, ch) = try loopEngine()
        e.setLooperPedalUndoable(ch, LooperPedal(cc: 64), actionName: "Learn")
        for i in 0...LooperEventRing.capacity {
            e.liveKeys.receive(0xB0, 64, i.isMultiple(of: 2) ? 127 : 0, time: t(1 + Double(i) * 0.1))
        }
        e.liveKeys.controls.looperEvents.onEvents?()
        #expect(e.controllers.droppedPedalEdges == 1)
        #expect(!e.isPlaying && e.controllers.looperGesture[ch] == nil)
    }

    @Test func patternReplacementPreservesLastOwnerMuted() throws {
        let (e, ch) = try loopEngine()
        for p in e.patterns.dropFirst() { p.tracks.removeAll { $0.isAudioLoop } }
        let old = try #require(e.looperTrack(ch))
        e.undoManager = e.documentUndo
        #expect(e.replacePatternUndoable(at: 0, with: Pattern(name: "New"), actionName: "Paste"))
        #expect(e.looperTrack(ch)?.isMuted == true)
        e.documentUndo.undo()
        #expect(e.looperTrack(ch) === old)
    }

    @Test func onePedalFollowsFocusAndHalfDamperCannotRetrigger() throws {
        let (e, a) = try loopEngine()
        let b = try #require(e.addAudioLoopTrack().first?.track.instrumentID)
        e.rack._setLoopStorage(try #require(e.rack.loopMaterial(a)?.copy()), for: b)
        e.setLooperPedalUndoable(a, LooperPedal(cc: 64), actionName: "Learn")
        #expect(e.controllers.looperSlots.count == 1 && e.controllers.pedalTarget == a)
        #expect(e.nextPedalMode() == .play)
        var time = 0.0
        func send(_ value: UInt8) {
            time += 0.05
            e.liveKeys.receive(0xB0, 64, value, time: t(time))
            e.liveKeys.controls.looperEvents.onEvents?()
        }
        for v: UInt8 in [0, 35, 55, 70, 95, 63, 42, 30] { send(v) }
        #expect(!e.isPlaying && e.controllers.looperGesture.isEmpty)
        send(100)
        #expect(e.controllers.looperGesture[a]?.hold != nil && e.controllers.looperGesture[b] == nil)
        e.selectLoopTarget(b)
        for v: UInt8 in [127, 70, 32, 96, 110, 31, 0] { send(v) }
        #expect(!e.isPlaying && e.controllers.looperGesture[a] == nil)
        send(127)
        #expect(e.controllers.looperGesture[b]?.hold != nil && e.controllers.looperGesture[a] == nil)
        send(0)
        #expect(e.isPlaying)
        e.stop()
    }

    @Test func projectPedalMigrationAndUndo() throws {
        let e = SequencerEngine()
        let a = try #require(e.addAudioLoopTrack().first?.track.instrumentID)
        let b = try #require(e.addAudioLoopTrack().first?.track.instrumentID)
        let pedal = LooperPedal(cc: 64, midiChannel: 3)
        var channels = e.rack.channels
        channels[0].looperPedal = pedal
        channels[1].looperPedal = LooperPedal(cc: 66)
        let old = try #require(e.presetManager.encode(bpm: 120, swing: 50, patterns: e.patterns, instruments: channels))
        #expect(e.loadData(old))
        #expect(e.controllers.projectPedal == pedal && e.controllers.pedalTarget == a)
        #expect(e.loadWarning?.contains(e.strings.pedalMigration) == true)
        #expect(e.rack.channels.allSatisfy { $0.looperPedal == nil })
        e.selectLoopTarget(b)
        #expect(e.controllers.looperSlots.count == 1 && e.controllers.looperSlots.values.first?.channel == b)
        let saved = try #require(e.saveData())
        #expect(String(decoding: saved, as: UTF8.self).components(separatedBy: "looperPedal").count == 2)
        #expect(e.loadData(saved))
        #expect(e.controllers.projectPedal == pedal)
        e.undoManager = e.documentUndo
        e.setLooperPedalUndoable(nil, nil, actionName: "Remove")
        #expect(e.controllers.projectPedal == nil)
        e.documentUndo.undo()
        #expect(e.controllers.projectPedal == pedal)
        e.documentUndo.redo()
        #expect(e.controllers.projectPedal == nil)
    }

    @Test func modeFollowsSelectedChannelAndWaveformClearUndo() throws {
        let (e, a) = try loopEngine()
        let b = try #require(e.addAudioLoopTrack().first?.track.instrumentID)
        e.setLooperPedalUndoable(b, LooperPedal(cc: 64), actionName: "Learn")
        var settings = try #require(e.rack.channel(b)?.audioLoop)
        settings.bars = 4
        e.rack.setAudioLoopSettings(settings, for: b)
        #expect(e.controllers.pedalMode == .tempo(120, 4))
        settings.meter = LoopMeter(beats: 5, unit: 4, repeats: 2)
        e.rack.setAudioLoopSettings(settings, for: b)
        #expect(e.controllers.pedalMode == .meter("5/4 ×2"))
        #expect(e.rack.loopDisplay(b)?.settings.meter == settings.meter)
        #expect(!e.freeTakeReady(b))
        e.selectLoopTarget(a)
        #expect(e.controllers.pedalMode == .play)
        e.undoManager = e.documentUndo
        e.clearAudioLoopUndoable(a, actionName: "Clear")
        #expect(e.rack.loops.freeCaptureNeeded)
        e.documentUndo.undo()
        #expect(e.controllers.pedalMode == .play && !e.rack.loops.freeCaptureNeeded)
    }
}
