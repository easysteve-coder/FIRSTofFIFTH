import Foundation
import AVFoundation
import Atomics

// MARK: - Freeze wie in Logic (v1.20.113) — Offline-Berechnung
//
// Eigene Instanzen von Instrument und eingeschalteten Effekten (gleicher Klangzustand, gleiche
// Ladeart) rendern in einer eigenen AVAudioEngine im Offline-Modus, schneller als Echtzeit und
// ohne die laufende Wiedergabe zu berühren. Je Pattern: Zustand neu setzen, kurz einschwingen,
// Vorlauf + Schleife + Ausklang (bis Stille, höchstens `maxTailSeconds`) rendern; die erklärte
// Latenz der Kette wird vorn abgeschnitten (der Take liegt auf dem geplanten Zeitpunkt).
// Host-Takt: eigene Blöcke mit Tempo, Taktart und Lage im Pattern.

struct FreezeJob {
    enum Target: Equatable { case instrument, effect(Int) }   // Index unter den eingeschalteten Effekten
    struct Event { var frame: Int; var midi: (UInt8, UInt8, UInt8)?; var target: Target = .instrument
                   var address: UInt64 = 0; var value127: Int = 0 }
    struct PatternJob { var index: Int; var loopFrames: Int; var events: [Event]
                        var meter: TimeSignature; var noteEnd: Int }
    var instrument: PluginRef
    var effects: [PluginRef]
    var sampleRate: Double
    var bpm: Double
    var prerollFrames: Int
    var framesPerPulse: Double
    var patterns: [PatternJob]
}

enum FreezeRenderError: Error, LocalizedError {
    case load(String), engine(String), cancelled
    var errorDescription: String? {
        switch self {
        case .load(let n): return "plug-in \(n) could not be loaded"
        case .engine(let m): return m
        case .cancelled: return "cancelled"
        }
    }
}

final class FreezeRenderer {
    static let blockFrames = 512
    static let settleSeconds = 0.25
    static let maxTailSeconds = 8.0
    static let silenceSeconds = 0.5
    static let silenceLevel: Float = 1e-4            // −80 dBFS
    /// Bereitschaftsprobe (v1.20.152): höchstens so lange (Wanduhr) auf ein klingendes Plug-in warten.
    nonisolated(unsafe) static var maxReadySeconds = 10.0
    static let probeSeconds = 0.1
    /// Plug-ins, die nur in Echtzeit-Tempo sauber offline rechnen (v1.20.154): die TUS-Emulatoren
    /// (Osirus, OsTIrus, Xenia, Vavra, JE8086) betreiben den nachgebildeten DSP auf eigenem Strang;
    /// schneller als Echtzeit (und unter Last) entstanden hörbare Verzerrungen (Stephan, Xenia).
    static let realtimeManufacturers: Set<OSType> = [0x5475_7350]      // 'TusP'
    /// Tests: Tempo-Bremse auch für andere Plug-ins.
    nonisolated(unsafe) static var _forcePaced = false
    static func needsRealtime(_ units: [AVAudioUnit]) -> Bool {
        _forcePaced || units.contains { realtimeManufacturers.contains($0.audioComponentDescription.componentManufacturer) }
    }
    static let probePause: TimeInterval = 0.05

    /// Höchster Speicherbedarf eines Auftrags in Byte (vor dem Rendern geprüft, R29-05): je Pattern
    /// Vorlauf + Schleife + Noten-Ende + Latenz (1 s) + Ausklang, Stereo Float.
    static func estimatedBytes(_ job: FreezeJob) -> Int {
        job.patterns.reduce(0) { sum, pj in
            let frames = max(job.prerollFrames + pj.loopFrames, pj.noteEnd) + Int((1 + maxTailSeconds) * job.sampleRate) + blockFrames
            return sum + 8 * frames
        }
    }

    /// Lädt eigene Instanzen auf Main (Abschluss auf Main).
    static func instantiate(_ ref: PluginRef) async -> AVAudioUnit? {
        var d = ref.componentDescription
        guard PluginLifecycle.isInstalled(&d) else { return nil }
        let inProcess = PluginLifecycle.runsInProcess(ref)
        return await withCheckedContinuation { c in
            AVAudioUnit.instantiate(with: d, options: inProcess ? [] : .loadOutOfProcess) { u, _ in c.resume(returning: u) }
        }
    }

    /// Lage des Offline-Renderns für die Host-Blöcke (ein Schreiber: der Render-Strang).
    private final class Position {
        let sample = ManagedAtomic<Int>(0)        // Frame relativ zum Schleifenbeginn (kann negativ sein)
        let moving = ManagedAtomic<Bool>(false)
        var bpm = 120.0, num = 4, den = 4, sampleRate = 48_000.0
    }

    /// Rendert alle Patterns des Auftrags (Hintergrund). `units`: Instrument zuerst, dann die Effekte.
    static func render(_ job: FreezeJob, units: [AVAudioUnit], progress: (Double) -> Void,
                       cancelled: () -> Bool) throws -> FreezeTake {
        let format = AVAudioFormat(standardFormatWithSampleRate: job.sampleRate, channels: 2)!
        let e = AVAudioEngine()
        try e.enableManualRenderingMode(.offline, format: format, maximumFrameCount: AVAudioFrameCount(blockFrames))
        let pos = Position()
        pos.bpm = job.bpm; pos.sampleRate = job.sampleRate
        for u in units {
            if let f = FoFEngineAttach(e, u) { throw FreezeRenderError.engine(f) }
            u.auAudioUnit.musicalContextBlock = { tempo, num, den, beat, toNext, downbeat in
                let spb = pos.sampleRate * 60 / pos.bpm
                let b = Double(pos.sample.load(ordering: .relaxed)) / spb
                let perBar = Double(pos.num) * 4 / Double(max(1, pos.den))
                tempo?.pointee = pos.bpm
                num?.pointee = Double(pos.num)
                den?.pointee = pos.den
                beat?.pointee = b
                let frac = b - b.rounded(.down)
                toNext?.pointee = frac == 0 ? 0 : Int((1 - frac) * spb)
                downbeat?.pointee = (b / perBar).rounded(.down) * perBar
                return true
            }
            u.auAudioUnit.transportStateBlock = { flags, sample, cycleStart, cycleEnd in
                flags?.pointee = pos.moving.load(ordering: .relaxed) ? [.moving] : []
                sample?.pointee = Double(pos.sample.load(ordering: .relaxed))
                cycleStart?.pointee = 0; cycleEnd?.pointee = 0
                return true
            }
        }
        // Instrument → (Umrechnung) → Effekte → Summe.
        let pre = AVAudioMixerNode()
        e.attach(pre)
        var chain: [AVAudioNode] = [units[0], pre]
        chain += units.dropFirst().map { $0 as AVAudioNode }
        chain.append(e.mainMixerNode)
        for i in 0..<(chain.count - 1) {
            let f: AVAudioFormat? = i == 0 ? nil : format
            if let fault = FoFEngineConnect(e, chain[i], chain[i + 1], f) { throw FreezeRenderError.engine(fault) }
        }
        e.mainMixerNode.outputVolume = 1
        if let f = FoFEnginePrepareAndStart(e, nil) { throw FreezeRenderError.engine(f) }
        defer { e.stop() }
        guard let buf = AVAudioPCMBuffer(pcmFormat: e.manualRenderingFormat, frameCapacity: AVAudioFrameCount(blockFrames))
        else { throw FreezeRenderError.engine("buffer") }
        // Latenz je Plug-in vor jeder Umwandlung prüfen (R29-05): endlich, 0…1 s, Summe höchstens 1 s.
        let latency = min(1.0, units.reduce(0.0) { sum, u in
            let x = u.auAudioUnit.latency
            return sum + (x.isFinite && x > 0 ? min(x, 1.0) : 0)
        })
        let latencyFrames = Int((latency * job.sampleRate).rounded())
        let midi = units[0].auAudioUnit.scheduleMIDIEventBlock
        // Ein Block; hält die Offline-Engine an (Konfigurationswechsel der Geräte, Neustart der
        // Live-Engine), einmal neu starten und wiederholen.
        func block(_ n: Int) throws -> AVAudioEngineManualRenderingStatus {
            do { return try e.renderOffline(AVAudioFrameCount(n), to: buf) }
            catch {
                guard !e.isRunning, FoFEnginePrepareAndStart(e, nil) == nil else { throw error }
                return try e.renderOffline(AVAudioFrameCount(n), to: buf)
            }
        }
        var audio: [Int: FreezeTake.Buffer] = [:]
        var owned = true
        defer { if owned { for b in audio.values { b.left.deallocate(); b.right.deallocate() } } }
        let totalFrames = max(1, job.patterns.reduce(0) { $0 + $1.loopFrames + job.prerollFrames })
        var doneFrames = 0
        for pj in job.patterns {
            if cancelled() { throw FreezeRenderError.cancelled }
            pos.num = pj.meter.numerator; pos.den = pj.meter.denominator
            // Frischer Zustand je Pattern.
            for (i, u) in units.enumerated() {
                let ref = i == 0 ? job.instrument : job.effects[i - 1]
                PluginLifecycle.restoreState(ref.state, into: u)
                u.auAudioUnit.reset()
            }
            for ch in 0..<16 { _ = midi?(AUEventSampleTimeImmediate, 0, 3, [0xB0 | UInt8(ch), 123, 0]) }
            pos.moving.store(false, ordering: .relaxed)
            // Bereitschaft (v1.20.152, Stephan: „es fehlen die ersten Töne“): Frische Instanzen laden
            // nach dem Zustand oft in Wanduhrzeit nach (Decent Sampler: Samples; TUS: Firmware). Das
            // Offline-Rendern ist schneller als Echtzeit, das Einschwingen allein reichte nicht. Erste
            // Note des Patterns als Probe, bis sie klingt (höchstens `maxReadySeconds`), dann
            // Ausklang, zurücksetzen, weiter wie bisher.
            if let first = pj.events.first(where: { $0.midi.map { $0.0 & 0xF0 == 0x90 && $0.2 > 0 } ?? false }),
               let m = first.midi {
                let deadline = Date().addingTimeInterval(Self.maxReadySeconds)
                var ready = false
                while !ready, !cancelled() {
                    _ = midi?(AUEventSampleTimeImmediate, 0, 3, [m.0, m.1, m.2])
                    var left = Int(Self.probeSeconds * job.sampleRate)
                    while left > 0 {
                        let n = min(blockFrames, left)
                        guard try block(n) == .success, let ch = buf.floatChannelData else { break }
                        for i in 0..<Int(buf.frameLength) where abs(ch[0][i]) > Self.silenceLevel { ready = true; break }
                        left -= n
                    }
                    _ = midi?(AUEventSampleTimeImmediate, 0, 3, [0x80 | (m.0 & 0x0F), m.1, 0])
                    if ready || Date() >= deadline { break }
                    Thread.sleep(forTimeInterval: Self.probePause)      // Hintergrund: Zeit zum Nachladen
                }
                if cancelled() { throw FreezeRenderError.cancelled }
                for ch in 0..<16 { _ = midi?(AUEventSampleTimeImmediate, 0, 3, [0xB0 | UInt8(ch), 123, 0]) }
                var tail = Int(Self.maxTailSeconds * job.sampleRate), quietFrames = 0
                while tail > 0, quietFrames < Int(Self.silenceSeconds * job.sampleRate) {
                    guard try block(blockFrames) == .success, let ch = buf.floatChannelData else { break }
                    let loud = (0..<Int(buf.frameLength)).contains { abs(ch[0][$0]) > Self.silenceLevel }
                    quietFrames = loud ? 0 : quietFrames + blockFrames
                    tail -= blockFrames
                }
                for u in units { u.auAudioUnit.reset() }
            }
            pos.sample.store(-job.prerollFrames - Int(settleSeconds * job.sampleRate), ordering: .relaxed)
            var settle = Int(settleSeconds * job.sampleRate)
            while settle > 0 {
                let n = min(blockFrames, settle)
                _ = try block(n)
                settle -= n
                pos.sample.wrappingIncrement(by: n, ordering: .relaxed)
            }
            pos.moving.store(true, ordering: .relaxed)
            pos.sample.store(-job.prerollFrames, ordering: .relaxed)
            let contentEnd = job.prerollFrames + pj.loopFrames
            let mustRun = max(contentEnd, pj.noteEnd) + latencyFrames
            let hardEnd = mustRun + Int(maxTailSeconds * job.sampleRate)
            // Direkt in die Puffer des Takes (keine Arrays, keine Vollkopie; R29-05).
            let capacity = hardEnd + blockFrames
            let l = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
            let r = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
            audio[pj.index] = FreezeTake.Buffer(left: l, right: r, frames: 0, capacity: capacity, contentEnd: contentEnd)
            var count = 0
            var frame = 0, ev = 0, quiet = 0
            // Echtzeit-Tempo für Emulatoren: nie schneller als die Wanduhr.
            let paced = Self.needsRealtime(units)
            let wallStart = DispatchTime.now().uptimeNanoseconds
            let silenceFrames = Int(silenceSeconds * job.sampleRate)
            while frame < hardEnd {
                if cancelled() { throw FreezeRenderError.cancelled }
                let n = blockFrames
                while ev < pj.events.count, pj.events[ev].frame < frame + n {
                    let x = pj.events[ev]
                    let off = AUEventSampleTimeImmediate + AUEventSampleTime(max(0, x.frame - frame))
                    if let m = x.midi {
                        _ = midi?(off, 0, 3, [m.0, m.1, m.2])
                    } else {
                        let u: AVAudioUnit
                        switch x.target {
                        case .instrument: u = units[0]
                        case .effect(let i): u = units[min(units.count - 1, 1 + i)]
                        }
                        if let p = u.auAudioUnit.parameterTree?.parameter(withAddress: x.address) {
                            let v = p.minValue + (p.maxValue - p.minValue) * Float(x.value127) / 127
                            u.auAudioUnit.scheduleParameterBlock(off, 0, x.address, v)
                        }
                    }
                    ev += 1
                }
                let status = try block(n)
                guard status == .success, let ch = buf.floatChannelData else { throw FreezeRenderError.engine("render \(status.rawValue)") }
                let got = Int(buf.frameLength)
                var peak: Float = 0
                for i in 0..<min(got, capacity - count) {
                    let a = ch[0][i].isFinite ? ch[0][i] : 0
                    let b = (buf.format.channelCount > 1 ? ch[1][i] : ch[0][i])
                    let bb = b.isFinite ? b : 0
                    l[count] = a; r[count] = bb; count += 1; peak = max(peak, abs(a), abs(bb))
                }
                frame += got
                if paced {
                    let due = wallStart + UInt64(Double(frame) / job.sampleRate * 1_000_000_000)
                    let now = DispatchTime.now().uptimeNanoseconds
                    if due > now { Thread.sleep(forTimeInterval: Double(due - now) / 1_000_000_000) }
                }
                pos.sample.wrappingIncrement(by: got, ordering: .relaxed)
                doneFrames += got
                progress(min(0.99, Double(doneFrames) / Double(totalFrames)))
                if frame >= mustRun {
                    quiet = peak < silenceLevel ? quiet + got : 0
                    if quiet >= silenceFrames { break }
                }
            }
            // Latenz vorn abschneiden, ausklingende Stille hinten.
            let drop = min(latencyFrames, count)
            if drop > 0 {
                memmove(l, l + drop, (count - drop) * MemoryLayout<Float>.size)
                memmove(r, r + drop, (count - drop) * MemoryLayout<Float>.size)
                count -= drop
            }
            var last = count
            while last > contentEnd, abs(l[last - 1]) < silenceLevel, abs(r[last - 1]) < silenceLevel { last -= 1 }
            audio[pj.index]?.frames = last
        }
        pos.moving.store(false, ordering: .relaxed)
        progress(1)
        owned = false
        return FreezeTake(sampleRate: job.sampleRate, framesPerPulse: job.framesPerPulse,
                          prerollFrames: job.prerollFrames, buffers: audio)
    }
}
