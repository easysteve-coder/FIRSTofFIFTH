import Testing
import Foundation
import AVFoundation
import Atomics
@testable import VintageSequencer

// Paralleles Rendern: Teil-Engine auf eigenem Strang, ein Block voraus (v1.20.226 Stufe 1, v1.20.228 Stufe 2,
// v1.20.229/230 nach Codex 13a/13b: Ring mit einem Besteller, endgültige Stilllegung bei jedem Bruch).

private let rate = 48_000.0
private let block = 512
private let noteSample = 5 * 512 + 137          // mitten in einem Block
private let base: UInt64 = 1_000_000_000

/// Hostzeit passend zur Sampleposition (lückenlose Gerätezeit).
private func H(_ sample: Int) -> UInt64 { base + UInt64(Double(sample) * ParallelVoice.hostTicksPerSecond / rate) }

/// Note-On für den Block, der `noteSample` enthält, am genauen Offset.
private func schedule(_ unit: AVAudioUnit, blockStart: Int, frames: Int) {
    guard noteSample >= blockStart, noteSample < blockStart + frames else { return }
    let off = AUEventSampleTime(noteSample - blockStart)
    var bytes: [UInt8] = [0x90, 69, 110]
    unit.auAudioUnit.scheduleMIDIEventBlock?(AUEventSampleTimeImmediate + off, 0, 3, &bytes)
}

private func onset(_ x: [Float]) -> Int? { x.firstIndex { abs($0) > 1e-4 } }

/// Direkter Weg: Offline-Engine mit demselben Instrument, dieselbe Planung.
private func renderDirect(blocks: Int) throws -> [Float] {
    let unit = AVAudioUnitSampler()
    let e = AVAudioEngine()
    let f = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
    try e.enableManualRenderingMode(.offline, format: f, maximumFrameCount: AVAudioFrameCount(block))
    e.attach(unit)
    let pre = AVAudioMixerNode(); e.attach(pre)
    e.connect(unit, to: pre, format: nil)
    e.connect(pre, to: e.mainMixerNode, format: f)
    try e.start()
    defer { e.stop() }
    let buf = AVAudioPCMBuffer(pcmFormat: e.manualRenderingFormat, frameCapacity: AVAudioFrameCount(block))!
    var out: [Float] = []
    for b in 0..<blocks {
        schedule(unit, blockStart: b * block, frames: block)
        _ = try e.renderOffline(AVAudioFrameCount(block), to: buf)
        out += UnsafeBufferPointer(start: buf.floatChannelData![0], count: block)
    }
    return out
}

/// Prüfgerüst: Voice, Puffer, Pull mit passender Hostzeit.
private final class VoiceRig {
    let v: ParallelVoice
    let l = UnsafeMutablePointer<Float>.allocate(capacity: 4096)
    let r = UnsafeMutablePointer<Float>.allocate(capacity: 4096)
    init(_ units: [AVAudioUnit] = [AVAudioUnitSampler()], slots: Int = 4) throws {
        v = try ParallelVoice(units: units, sampleRate: rate, periodFrames: block, slots: slots)
    }
    deinit { v.stop(); l.deallocate(); r.deallocate() }
    func prime(_ s: Int = 0) { v.prime(sampleTime: Int64(s), hostTime: H(s)) }
    var last = block
    func pull(_ s: Int, frames: Int = block, host: UInt64? = nil) {
        last = frames
        v.pull(sampleTime: Int64(s), hostTime: host ?? H(s), frames: frames, left: l, right: r)
    }
    var audible: Bool { UnsafeBufferPointer(start: l, count: last).contains { abs($0) > 1e-4 } }
    var missed: Int { v.missed.load(ordering: .relaxed) }
}

@Suite(.serialized) struct ParallelVoiceTests {

    @Test func onsetLandsOnTheSameSampleAsTheDirectPath() throws {
        let unit = AVAudioUnitSampler()
        let g = try VoiceRig([unit])
        g.v.prepare = { job in schedule(unit, blockStart: Int(job.sampleTime), frames: job.frames) }
        var out: [Float] = []
        g.prime()
        #expect(g.v._waitIdle())
        for b in 0..<12 {
            g.pull(b * block)
            out += UnsafeBufferPointer(start: g.l, count: block)
            #expect(g.v._waitIdle())
        }
        let direct = try renderDirect(blocks: 12)
        #expect(g.missed == 0)
        #expect(g.v.brokenReason == .none)
        #expect(onset(out) != nil)
        #expect(onset(out) == onset(direct), "parallel \(String(describing: onset(out))) direkt \(String(describing: onset(direct)))")
        #expect((onset(out) ?? 0) >= noteSample)
    }

    /// Verspäteter Strang: genau dieser Block wird Stille und gezählt, der Strom bleibt lückenlos und läuft weiter.
    @Test func lateBlockBecomesSilenceOnce() throws {
        let unit = AVAudioUnitSampler()
        let g = try VoiceRig([unit])
        var held: [UInt8] = [0x90, 60, 110]
        g.v.prepare = { job in
            if job.sampleTime == 0 { unit.auAudioUnit.scheduleMIDIEventBlock?(AUEventSampleTimeImmediate, 0, 3, &held) }
            if job.sampleTime == Int64(3 * block) { usleep(60_000) }           // dieser Block kommt zu spät
        }
        g.prime()
        #expect(g.v._waitIdle())
        var silent: [Int] = []
        for b in 0..<8 {
            if b != 3 { #expect(g.v._waitIdle()) }
            g.pull(b * block)
            if !g.audible { silent.append(b) }
        }
        #expect(g.v._waitIdle())
        #expect(silent == [3], "\(silent)")
        #expect(g.missed == 1)
        #expect(g.v.stale.load(ordering: .relaxed) == 1)
        #expect(g.v.brokenReason == .none)
    }

    /// Ohne `prime` nur Stille; `invalidate` legt still, der fertige Block wird nie gehört; Stopp zweimal harmlos.
    @Test func invalidateStallsAndStopIsIdempotent() throws {
        let g = try VoiceRig()
        g.pull(0)
        #expect(g.v._openSlots == 0)
        g.prime(block)
        #expect(g.v._waitIdle())
        g.v.invalidate()
        g.pull(block)
        #expect(!g.audible)
        #expect(g.v.brokenReason == .invalidated)
        #expect(g.v._openSlots == 0)
        #expect(g.v.stop())
        #expect(g.v.stop())
        #expect(g.v.isFinished)
    }

    // MARK: Brüche legen still (13b-01/02/05)

    /// Jeder Bruch des Stroms: Stille ab diesem Block, keine Bestellung, kein weiteres `prepare`, Grund gemeldet.
    @Test(arguments: [ParallelVoiceBreak.discontinuity, .blockSize, .hostTime])
    func breakStallsForGood(_ kind: ParallelVoiceBreak) throws {
        let unit = AVAudioUnitSampler()
        let g = try VoiceRig([unit])
        var held: [UInt8] = [0x90, 60, 110]
        var prepared: [Int64] = []
        g.v.prepare = { job in
            prepared.append(job.sampleTime)
            if job.sampleTime == 0 { unit.auAudioUnit.scheduleMIDIEventBlock?(AUEventSampleTimeImmediate, 0, 3, &held) }
        }
        g.prime()
        for b in 0..<3 { _ = g.v._waitIdle(); g.pull(b * block); #expect(g.audible) }
        _ = g.v._waitIdle()
        switch kind {
        case .discontinuity: g.pull(0)                                         // Rücksprung
        case .blockSize:     g.pull(3 * block, frames: 256)                    // Puffergröße geändert
        default:             g.pull(3 * block, host: H(3 * block) + 50_000_000) // Gerät neu gestartet
        }
        #expect(!g.audible)
        #expect(g.v.brokenReason == kind)
        let count = prepared.count
        for b in 4..<8 { g.pull(b * block); #expect(!g.audible) }
        _ = g.v._waitIdle()
        #expect(prepared.count == count, "\(prepared)")
        #expect(g.v._openSlots == 0)
    }

    /// Ring voll (Strang hängt, Pulls laufen weiter): abgewiesene Bestellung legt still, statt eine Lücke im DSP-Strom
    /// zu hinterlassen (13b-02).
    @Test func fullRingStalls() throws {
        let g = try VoiceRig(slots: 2)
        let gate = DispatchSemaphore(value: 0)
        var prepared: [Int64] = []
        g.v.prepare = { j in prepared.append(j.sampleTime); if j.sampleTime == Int64(block) { gate.wait() } }
        g.prime()
        _ = g.v._waitIdle()
        g.pull(0)                       // bestellt 512 (hängt)
        usleep(10_000)
        g.pull(block)                   // fehlt, bestellt 1024
        g.pull(2 * block)               // fehlt, Ring voll
        #expect(g.v.brokenReason == .overrun)
        gate.signal()
        _ = g.v._waitIdle()
        #expect(!prepared.contains(Int64(2 * block)), "\(prepared)")
        g.pull(3 * block)
        #expect(!g.audible)
    }

    /// Reihenfolge: auch mit Rückstau rechnet der Strang streng aufsteigend und keinen Block zweimal (13a-02).
    @Test func workerKeepsRequestOrderUnderBacklog() throws {
        let g = try VoiceRig(slots: 4)
        var seen: [Int64] = []
        g.v.prepare = { j in seen.append(j.sampleTime); if j.sampleTime == Int64(block) { usleep(15_000) } }
        g.prime()
        _ = g.v._waitIdle()
        for b in 0..<6 { g.pull(b * block); usleep(3_000) }
        _ = g.v._waitIdle()
        // Läuft der Ring unter Last voll, legt das still (`.overrun`); die Reihenfolge gilt in beiden Fällen.
        #expect(seen == seen.sorted() && Set(seen).count == seen.count, "\(seen)")
        #expect(g.v.brokenReason == .none || g.v.brokenReason == .overrun)
    }

    /// Hängt das Instrument im Rendern, kehrt `stop` nach der Frist zurück; der Kern räumt nach dem Ende selbst auf.
    @Test func hungRenderDoesNotBlockStop() throws {
        weak var engine: AVAudioEngine?
        do {
            let v = try ParallelVoice(units: [AVAudioUnitSampler()], sampleRate: rate, periodFrames: block)
            engine = v.engine
            v.prepare = { _ in usleep(1_500_000) }
            v.prime(sampleTime: 0, hostTime: H(0))
            usleep(50_000)
            let t0 = Date()
            #expect(v.stop() == false)
            #expect(Date().timeIntervalSince(t0) < 1.0)
        }
        #expect(engine != nil)                                   // der Strang hält den Kern noch
        var waited = 0
        while engine != nil, waited < 40 { usleep(100_000); waited += 1 }
        #expect(engine == nil)
    }

    /// Hängender Strang: jede Wiederholung von `stop` meldet „läuft noch“, bis er wirklich beendet ist (13a-03).
    @Test func repeatedStopReportsRunningUntilFinished() throws {
        let v = try ParallelVoice(units: [AVAudioUnitSampler()], sampleRate: rate, periodFrames: block)
        v.prepare = { _ in usleep(800_000) }
        v.prime(sampleTime: 0, hostTime: H(0))
        usleep(30_000)
        #expect(v.stop(timeout: 0.1) == false)
        #expect(v.stop(timeout: 0.1) == false)
        #expect(!v.isFinished)
        #expect(v.stop(timeout: 2) == true)
        #expect(v.isFinished)
        #expect(!v.engine.isRunning)
    }

    /// Nach `stop() == true` hängen Instrument und Insert an keiner Engine mehr und lassen sich anderswo einhängen,
    /// auch solange die Voice noch gehalten wird (13b-04).
    @Test func stopDetachesUnitsForReuse() throws {
        let inst = AVAudioUnitSampler(), fx = AVAudioUnitDelay()
        let v = try ParallelVoice(units: [inst, fx], sampleRate: rate, periodFrames: block)
        #expect(inst.engine === v.engine)
        #expect(v.stop())
        #expect(inst.engine == nil && fx.engine == nil)
        let e = AVAudioEngine()
        e.attach(inst); e.attach(fx)
        e.connect(inst, to: fx, format: nil); e.connect(fx, to: e.mainMixerNode, format: nil)
        #expect(inst.engine === e)
        withExtendedLifetime(v) {}
    }

    /// Diagnose: Rechenzeit und Durchlaufzeit werden gemessen; Startmeldung mit Echtzeit-Bewilligung.
    @Test func measuresTimesAndReportsStart() throws {
        let g = try VoiceRig()
        let st = g.v.startStatus()
        #expect(st?.realtime == true)
        #expect(st?.workgroup == false)
        g.prime()
        #expect(g.v._waitIdle())
        #expect(g.v.renderMaxSeconds > 0)
        #expect(g.v.turnaroundMaxSeconds >= g.v.renderMaxSeconds)
    }

    /// Ungeeignete Kapazität wird beim Bau abgewiesen (13b-05).
    @Test func periodAboveCapacityThrows() {
        #expect(throws: ParallelVoiceError.self) {
            _ = try ParallelVoice(units: [AVAudioUnitSampler()], sampleRate: rate, maxFrames: 256, periodFrames: 512)
        }
    }
}
