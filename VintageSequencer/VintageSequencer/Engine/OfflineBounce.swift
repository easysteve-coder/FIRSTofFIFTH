import Foundation
import AVFoundation
import Atomics

// MARK: - Offline-Bounce, Stufe 1 (v1.20.485)
//
// Wie Logic rechnet der Bounce schneller als Echtzeit, wenn kein Gerät und keine Echtzeitquelle beteiligt ist. Stufe 1
// deckt Projekte aus linearen Audiospuren ab: Regionen (Pegel, Blenden, Überdeckung wie `AudioRegionMap`), Effekte
// (eigene Instanzen mit dem gesicherten Klang, wie Freeze), Kanal-EQ, Fader, Panorama, Stumm/Solo, Summenpegel.
// Alles andere (Instrumente, Patterns, Loops, Busse, Sends, Automation, Tempokarte, Gate, Stems) bleibt beim
// Echtzeit-Bounce; `SequencerEngine.offlineBounceJob` entscheidet. Die erklärte Latenz der Effekte wird je Kanal
// ausgeglichen (Ausgabe aller Kanäle deckungsgleich, Vorlauf abgeschnitten).

struct OfflineBounceJob {
    struct Channel {
        let name: String
        let regions: [AudioRegionMap.Region]
        let files: [URL]                 // Index = `Region.file`
        let eq: ChannelEQ
        let volume: Float
        let pan: Float
        let effects: [PluginRef]
    }
    var channels: [Channel]
    var rate: Double
    var bpm: Double
    var meter: TimeSignature
    /// Songframe des Bounce-Beginns und des natürlichen Endes (Ausklang folgt).
    var startFrame: Int
    var endFrame: Int
    var masterVolume: Float
}

enum OfflineBounce {
    static let blockFrames = 4096

    /// Effekte laden (Main), Klang setzen. nil = ein Effekt fehlt.
    @MainActor static func instantiate(_ job: OfflineBounceJob) async -> [[AVAudioUnit]]? {
        var all: [[AVAudioUnit]] = []
        for c in job.channels {
            var units: [AVAudioUnit] = []
            for ref in c.effects {
                guard let u = await FreezeRenderer.instantiate(ref) else { return nil }
                PluginLifecycle.restoreState(ref.state, into: u)
                units.append(u)
            }
            all.append(units)
        }
        return all
    }

    /// Lesequelle einer Spur: liest im Render-Aufruf (Offline: der aufrufende Strang, Dateizugriff erlaubt).
    private final class Source {
        let map: AudioRegionMap
        let files: [AVAudioFile?]
        let delay: Int
        let start: Int
        var scratch: AVAudioPCMBuffer?
        var failed = false

        init(_ c: OfflineBounceJob.Channel, start: Int, delay: Int) {
            map = AudioRegionMap(c.regions)
            files = c.files.map { try? AVAudioFile(forReading: $0, commonFormat: .pcmFormatFloat32, interleaved: false) }
            self.start = start
            self.delay = delay
        }

        /// Frames ab Renderzeit `t` in `l`/`r` (vorher genullt).
        func fill(t: Int, n: Int, _ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>) {
            let f0 = start + t - delay, f1 = f0 + n
            guard map.count > 0 else { return }
            var i = map.first(endingAfter: f0)
            while i < map.count {
                let seg = map[i]
                if seg.songStart >= f1 { break }
                let a = max(f0, seg.songStart), b = min(f1, seg.songEnd)
                if b > a, seg.file < files.count, let file = files[seg.file] {
                    read(file, seg, from: a - seg.songStart, count: b - a, into: l + (a - f0), r + (a - f0))
                }
                i += 1
            }
        }

        private func read(_ file: AVAudioFile, _ seg: AudioRegionMap.Region, from pos: Int, count n: Int,
                          into l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>) {
            let fmt = file.processingFormat
            if scratch == nil || scratch!.format != fmt || Int(scratch!.frameCapacity) < n {
                scratch = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(max(n, OfflineBounce.blockFrames)))
            }
            guard let buf = scratch else { failed = true; return }
            let at = Int64(seg.fileOffset + pos)
            guard at >= 0, at < file.length else { return }
            file.framePosition = at
            do { try file.read(into: buf, frameCount: AVAudioFrameCount(n)) } catch { failed = true; return }
            let got = Int(buf.frameLength)
            guard got > 0, let ch = buf.floatChannelData else { return }
            let right = fmt.channelCount > 1 ? ch[1] : ch[0]
            // Wie die Wiedergabe: Pegel und Blenden der Region (`shape`), dann eintragen.
            let tl = UnsafeMutablePointer<Float>.allocate(capacity: got), tr = UnsafeMutablePointer<Float>.allocate(capacity: got)
            defer { tl.deallocate(); tr.deallocate() }
            tl.update(from: ch[0], count: got); tr.update(from: right, count: got)
            seg.shape(tl, tr, from: pos, count: got)
            for j in 0..<got { l[j] += tl[j]; r[j] += tr[j] }
        }
    }

    /// Rendert und schreibt die Summe nach `destination` (Ordner mit einer Datei `name`). Hintergrund.
    static func run(_ job: OfflineBounceJob, units: [[AVAudioUnit]], format: BounceFormat, destination: URL,
                    name: String, progress: (Double) -> Void, cancelled: () -> Bool) throws {
        let rate = job.rate
        let fmt = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        let e = AVAudioEngine()
        try e.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: AVAudioFrameCount(blockFrames))
        // Latenz je Kanal (endlich, 0…1 s je Plug-in), Ausgleich auf die größte.
        let latencies = units.map { list in
            Int((list.reduce(0.0) { s, u in let x = u.auAudioUnit.latency; return s + (x.isFinite && x > 0 ? min(x, 1) : 0) }
                 * rate).rounded())
        }
        let maxLatency = latencies.max() ?? 0
        let position = ManagedAtomic<Int>(0)
        let spb = rate * 60 / max(1, job.bpm)
        var sources: [Source] = []
        for (k, c) in job.channels.enumerated() {
            let src = Source(c, start: job.startFrame, delay: maxLatency - latencies[k])
            sources.append(src)
            let node = AVAudioSourceNode(format: fmt) { _, ts, count, abl -> OSStatus in
                let list = UnsafeMutableAudioBufferListPointer(abl)
                guard list.count >= 2, let l = list[0].mData?.assumingMemoryBound(to: Float.self),
                      let r = list[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
                let n = Int(count)
                l.initialize(repeating: 0, count: n); r.initialize(repeating: 0, count: n)
                src.fill(t: Int(ts.pointee.mSampleTime), n: n, l, r)
                return noErr
            }
            e.attach(node)
            for u in units[k] {
                if let f = FoFEngineAttach(e, u) { throw FreezeRenderError.engine(f) }
                u.auAudioUnit.musicalContextBlock = { tempo, num, den, beat, toNext, downbeat in
                    let b = Double(job.startFrame + position.load(ordering: .relaxed)) / spb
                    let perBar = Double(job.meter.numerator) * 4 / Double(max(1, job.meter.denominator))
                    tempo?.pointee = job.bpm; num?.pointee = Double(job.meter.numerator); den?.pointee = job.meter.denominator
                    beat?.pointee = b
                    let frac = b - b.rounded(.down)
                    toNext?.pointee = frac == 0 ? 0 : Int((1 - frac) * spb)
                    downbeat?.pointee = (b / perBar).rounded(.down) * perBar
                    return true
                }
                u.auAudioUnit.transportStateBlock = { flags, sample, cs, ce in
                    flags?.pointee = [.moving]
                    sample?.pointee = Double(job.startFrame + position.load(ordering: .relaxed))
                    cs?.pointee = 0; ce?.pointee = 0
                    return true
                }
            }
            // Wie der Kanal (InstrumentRack.rewire/applyMix): Quelle → Effekte → Gain-Stufe mit Kanal-EQ und +6 dB
            // Reserve → Mischstufe (Fader ÷ Reserve, Panorama) → Summe.
            let gain = AVAudioUnitEQ(numberOfBands: ChannelEQ.unitBandCount)
            InstrumentRack.apply(c.eq, to: gain)
            gain.globalGain = InstrumentRack.maxGainDecibels
            let mixer = AVAudioMixerNode()
            e.attach(gain); e.attach(mixer)
            let chain: [AVAudioNode] = [node] + units[k] + [gain, mixer, e.mainMixerNode]
            for i in 0..<(chain.count - 1) {
                if let f = FoFEngineConnect(e, chain[i], chain[i + 1], fmt) { throw FreezeRenderError.engine(f) }
            }
            mixer.outputVolume = InstrumentRack.mixerVolume(c.volume)
            mixer.pan = c.pan
        }
        e.mainMixerNode.outputVolume = 1
        if let f = FoFEnginePrepareAndStart(e, nil) { throw FreezeRenderError.engine(f) }
        defer { e.stop() }
        guard let buf = AVAudioPCMBuffer(pcmFormat: e.manualRenderingFormat, frameCapacity: AVAudioFrameCount(blockFrames))
        else { throw FreezeRenderError.engine("buffer") }

        let fm = FileManager.default
        let staging = destination.deletingLastPathComponent().appendingPathComponent(".bounce-" + UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        let raw = staging.appendingPathComponent("0.raw")
        guard fm.createFile(atPath: raw.path, contents: nil) else { throw BounceError.file }
        let out = try FileHandle(forWritingTo: raw)

        let length = max(1, job.endFrame - job.startFrame)
        let master = job.masterVolume
        var t = 0, frames = 0, peak: Float = 0
        var tail = BounceTail(rate: rate)
        var done = false
        var block = [Float](repeating: 0, count: blockFrames * 2)
        while !done {
            if cancelled() { try? out.close(); throw BounceError.cancelled }
            position.store(t - maxLatency, ordering: .relaxed)
            let status = try e.renderOffline(AVAudioFrameCount(blockFrames), to: buf)
            guard status == .success, let ch = buf.floatChannelData else { throw BounceError.dropout }
            if sources.contains(where: { $0.failed }) { throw BounceError.file }
            let n = Int(buf.frameLength)
            var count = 0
            for j in 0..<n {
                let k = t + j - maxLatency                 // Frame der Ausgabe (vor dem Ausgleich verworfen)
                guard k >= 0 else { continue }
                let l = ch[0][j] * master, r = ch[1][j] * master
                guard l.isFinite, r.isFinite else { throw BounceError.dropout }
                let level = max(abs(l), abs(r))
                peak = max(peak, level)
                block[2 * count] = l; block[2 * count + 1] = r
                count += 1
                if k >= length, tail.finished(level) { done = true; break }
            }
            if count > 0 {
                try block.withUnsafeBytes { try out.write(contentsOf: UnsafeRawBufferPointer(rebasing: $0[..<(count * 8)])) }
                frames += count
            }
            t += n
            progress(min(1, Double(max(0, t - maxLatency)) / Double(length)))
        }
        try out.close()
        let gainValue = format.normalize && peak > 0 ? 1 / Double(peak) : 1
        let file = staging.appendingPathComponent(name).appendingPathExtension(format.suffix)
        try format.encode(raw: raw, to: file, frames: frames, rate: rate, gain: gainValue) {
            if cancelled() { throw BounceError.cancelled }
        }
        try fm.removeItem(at: raw)
        try fm.moveItem(at: staging, to: destination)
    }
}

extension SequencerEngine {
    /// Auftrag für den Offline-Bounce oder nil (dann Echtzeit). Main.
    func offlineBounceJob(plan: BouncePlan, rate: Double, stems: Bool) -> OfflineBounceJob? {
        guard !stems, rate > 0, linearMIDI.tracks.isEmpty,
              patterns.allSatisfy({ $0.tracks.isEmpty }),
              arrangementModel.map({ $0.clips.isEmpty && $0.tempi.count <= 1 }) ?? true else { return nil }
        rack.captureStates()
        let channels = rack.channels
        guard !channels.isEmpty else { return nil }
        var bpm = projectBPM
        if let t = arrangementModel?.tempi.first {
            guard t.pulse == 0 else { return nil }
            bpm = t.bpm
        }
        let fpp = rate * 2.5 / max(1, bpm)
        var out: [OfflineBounceJob.Channel] = []
        for c in channels {
            guard let settings = c.audioLinear, c.sends.isEmpty, c.out == nil, c.frozen != true,
                  settings.gate.position == .off,
                  !c.automation.contains(where: { $0.enabled && !$0.points.isEmpty }) else { return nil }
            guard rack.isAudible(c) else { continue }
            var files: [URL] = []
            var regions: [AudioRegionMap.Region] = []
            for reg in settings.regions where reg.isValid && abs(reg.sampleRate - rate) <= 0.5 {
                let url = URL(fileURLWithPath: reg.file)
                let id: Int
                if let i = files.firstIndex(of: url) { id = i } else { files.append(url); id = files.count - 1 }
                regions.append(AudioRegionMap.Region(songStart: reg.songFrames(framesPerPulse: fpp), length: reg.length,
                                                     file: id, fileOffset: reg.offset, gain: reg.gain,
                                                     fadeIn: reg.fadeIn, fadeOut: reg.fadeOut))
            }
            out.append(.init(name: c.name, regions: regions, files: files, eq: c.eq, volume: c.volume, pan: c.pan,
                             effects: c.effects.filter { !$0.bypassed }))
        }
        let start = Int((Double(plan.layout.pulse(ofBar: plan.startBar)) * fpp).rounded())
        let end = Int((Double(plan.layout.totalPulses) * fpp).rounded())
        guard end > start else { return nil }
        return OfflineBounceJob(channels: out, rate: rate, bpm: bpm, meter: timeSignature, startFrame: start, endFrame: end,
                                masterVolume: rack.masterVolume)
    }
}
