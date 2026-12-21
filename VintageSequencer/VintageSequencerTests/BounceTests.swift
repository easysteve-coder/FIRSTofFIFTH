import Atomics
import Testing
import Foundation
import AVFoundation
@testable import VintageSequencer

@Suite(.serialized) struct BounceTests {
    private let rate = 48000.0

    @Test(arguments: [16, 24, 32], [false, true])
    func signal(bits: Int, aiff: Bool) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let clock = BarClock()
        let format = BounceFormat(aiff: aiff, bits: bits, normalize: true)
        let writer = BounceWriter(names: ["Master","A","B"], rate: rate, format: format, destination: url, clock: clock)
        let start: UInt64 = 1000000000
        let end = start + UInt64(AudioLoopCore.hostTicksPerSecond / 10)
        clock.beginSession()
        clock.publish(bar: 3, host: start, pulse: 0)
        clock.stop(at: end)
        writer.natural.store(end, ordering: .releasing)
        for (i, ring) in writer.rings.enumerated() {
            let skip = 20 + i
            var l = [Float](repeating: 0, count: 16000)
            l[skip-1] = -1
            l[skip] = [0.5, 0.125, 0.375][i]
            l[skip+4807] = 0.0625
            let r = l.map { -$0 }
            ring.push(l, r, l.count, host: start - UInt64((Double(skip) - 0.25) * ring.ticks), sample: 300)
        }
        try writer.run()
        var values = [Float]()
        for name in writer.names {
            let file = try AVAudioFile(forReading: url.appendingPathComponent(name + "." + format.suffix))
            let fmt = file.fileFormat
            let desc = withExtendedLifetime(fmt) { fmt.streamDescription.pointee }
            #expect(desc.mBitsPerChannel == bits)
            #expect((desc.mFormatFlags & kAudioFormatFlagIsFloat != 0) == (bits == 32))
            #expect(desc.mSampleRate == rate)
            #expect(file.length == 4808 + 9600)
            let b = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16000))
            try file.read(into: b)
            let channels = try #require(b.floatChannelData)
            values.append(channels[0][0])
            #expect(abs(channels[0][0] + channels[1][0]) < 0.0002)
            #expect(abs(channels[0][4807] - 0.125) < 0.0002)
        }
        #expect(abs(values[0] - 1) < 0.0002)
        #expect(abs(values[0] - values[1] - values[2]) < 0.0002)
    }

    @Test func cancelAndDropout() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        for cancel in [true,false] {
            let w = BounceWriter(names: ["Master"], rate: rate, format: .init(),
                                 destination: dir.appendingPathComponent("Mix"), clock: BarClock())
            w.cancelled.store(cancel, ordering: .releasing)
            let ring = w.rings[0]
            ring.push([0],[0],1,host: 100,sample: 5)
            if !cancel { ring.push([0],[0],1,host: 100 + UInt64(ring.ticks),sample: 7) }
            #expect(throws: cancel ? BounceError.cancelled : BounceError.dropout) { try w.run() }
            #expect(try fm.contentsOfDirectory(atPath: dir.path).isEmpty)
        }
    }

    @Test func missedStartAndOverflow() {
        let ring = BounceRing(rate: 100)
        ring.push([0], [0], 1, host: 102, sample: 0)
        #expect(throws: BounceError.dropout) { try ring.align(start: 100) }
        // Speicher für 4 s (v1.20.482): 400 Frames bei 100 Hz.
        let block = [Float](repeating: 0, count: 400)
        ring.push(block, block, block.count, host: 102 + UInt64(ring.ticks), sample: 1)
        #expect(ring.failed)
        #expect(ring.failReason.load(ordering: .relaxed) == 4)
        #expect(ring.available == 1)
    }

    /// Lücke in der Abtastzählung bricht ab (Kennung 8.5); Hostzeit-Schwankung bis 2 ms nicht (v1.20.482).
    @Test func sampleGapFailsHostJitterTolerated() {
        let ring = BounceRing(rate: 48_000)
        let one = [Float](repeating: 0, count: 512)
        ring.push(one, one, 512, host: 1_000_000, sample: 0)
        let jitter = UInt64(AudioLoopCore.hostTicksPerSecond * 0.001)
        ring.push(one, one, 512, host: 1_000_000 + UInt64((512 * ring.ticks).rounded()) + jitter, sample: 512)
        #expect(!ring.failed)
        ring.push(one, one, 512, host: 1_000_000 + UInt64((1024 * ring.ticks).rounded()), sample: 1100)
        #expect(ring.failed)
        #expect(ring.failReason.load(ordering: .relaxed) == 5)
    }

    @Test func cap() {
        var tail = BounceTail(rate: 100)
        let count = (1...1001).first { _ in tail.finished(0.1) }
        #expect(count == 1000)
    }

    @Test func blockTimeAndWrap() throws {
        let ring = BounceRing(rate: 100)
        let h: UInt64 = 100
        let tick = UInt64(ring.ticks)
        let a = (0..<120).map(Float.init)
        ring.push(a, a, 120, host: h, sample: -120)
        let start = h + tick * 130
        #expect(try !ring.align(start: start))
        ring.push(a, a, 120, host: h + tick * 119, sample: 0)
        #expect(try ring.align(start: start))
        var out = [Float](repeating: 0, count: 218)
        ring.pull(109, into: &out)
        #expect(out.first == 11)
        #expect(out.last == 119)
        #expect(ring.available == 0)
    }

    @Test func range() throws {
        var song = Song()
        song.enabled = true
        song.loops = true
        song.scenes = [.init(pattern: 0, bars: 3), .init(pattern: 1, bars: 6), .init(pattern: 0, bars: 2)]
        song.cycle = .init(startBar: 2, endBar: 5, enabled: true)
        let layout = ArrangementLayout.build(song: song, patterns: Pattern.defaultSlots(), fallbackPattern: 0)
        let plan = try #require(BouncePlan(song: song, layout: layout, cycle: true))
        #expect(plan.startBar == 2)
        #expect(plan.layout.totalPulses == layout.pulse(ofBar: 5))
        #expect(plan.song.scenes.map(\.bars) == [3,2])
        #expect(!plan.song.loops && plan.song.cycle == nil)
        let full = try #require(BouncePlan(song: song, layout: layout, cycle: false))
        #expect(full.startBar == 0 && full.layout.totalBars == 11)
        #expect(!full.song.loops && full.song.cycle == nil)
        #expect(song.loops && song.cycle != nil)
    }
}

extension BounceTests {
    // Deterministic reference signals only. No device, input node, or plug-in.
    private func render(dry: Float, bus: Float) throws -> AVAudioPCMBuffer {
        let graph = AVAudioEngine()
        let fmt = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        try graph.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: 4096)
        for (gain, pan) in [(dry, Float(-0.4)), (bus, Float(0.65))] {
            let node = AVAudioSourceNode(format: fmt) { _, _, frames, list in
                for b in UnsafeMutableAudioBufferListPointer(list) {
                    let p = b.mData!.assumingMemoryBound(to: Float.self)
                    for i in 0..<Int(frames) { p[i] = i == 1500 ? 0.4 : 0 }
                }
                return noErr
            }
            let mixer = AVAudioMixerNode()
            graph.attach(node)
            graph.attach(mixer)
            graph.connect(node, to: mixer, format: fmt)
            if pan > 0 {
                let busMixer = AVAudioMixerNode()
                graph.attach(busMixer)
                graph.connect(mixer, to: busMixer, format: fmt)
                graph.connect(busMixer, to: graph.mainMixerNode, format: fmt)
                busMixer.outputVolume = 0.75
            } else {
                graph.connect(mixer, to: graph.mainMixerNode, format: fmt)
            }
            mixer.outputVolume = gain
            mixer.pan = pan
        }
        let block = try #require(AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 4096))
        try graph.start()
        defer { graph.stop() }
        let result = try graph.renderOffline(4096, to: block)
        #expect(result == .success)
        return block
    }

    @Test func mixerThroughTapPort() throws {
        let buffers = try [render(dry: 0.33, bus: 0.5), render(dry: 0.33, bus: 0), render(dry: 0, bus: 0.5)]
        let start = UInt64(AudioLoopCore.hostTicksPerSecond)
        var signals = [[Float]]()
        for b in buffers {
            let ring = BounceRing(rate: rate)
            let port = BouncePort()
            port.attach(ring)
            port.feed(b, AVAudioTime(hostTime: start, sampleTime: 0, atRate: rate))
            port.detach()
            port.drain()
            try #require(try ring.align(start: start))
            var out = [Float](repeating: 0, count: 8192)
            ring.pull(4096, into: &out)
            signals.append(out)
        }
        #expect(signals[0].max()! > 0.05)
        #expect(signals[1] != signals[2])
        let error = signals[0].indices.map { abs(signals[0][$0] - signals[1][$0] - signals[2][$0]) }
        #expect(error.max()! < 0.00001)
    }
}

extension BounceTests {
    @Test func fiveBeatLoopAcrossTwoFourBeatBars() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let clock = BarClock()
        let format = BounceFormat(aiff: false, bits: 32, normalize: false)
        let writer = BounceWriter(names: ["Master"], rate: rate, format: format, destination: url, clock: clock)
        let core = AudioLoopCore(barClock: clock)
        let beat = 9600 // 300 BPM
        let st = try #require(AudioLoopStorage(bars: 1, sampleRate: rate, bpm: 300, barFrames: beat * 5,
                                              meter: LoopMeter(beats: 5, unit: 4)))
        st.left[120] = 0.5
        core.bind(st)
        let start: UInt64 = 5_000_000_000
        let ticks = AudioLoopCore.hostTicksPerSecond / rate
        func time(_ i: Int) -> UInt64 { start + UInt64((Double(i) * ticks).rounded()) }
        clock.beginSession()
        clock.publish(bar: 0, host: start, pulse: 0, songPulse: 0)
        clock.publish(bar: 1, host: time(4 * beat), pulse: 96, songPulse: 96)
        let end = time(8 * beat)
        clock.stop(at: end)
        writer.natural.store(end, ordering: .releasing)
        core.markActive(tickTime: start, spanTicks: end - start, epoch: core.occupancyEpoch)
        var l = [Float](repeating: 0, count: 480), r = l
        for i in stride(from: 0, to: beat * 9 + 480, by: 480) {
            core.renderOutput(host: time(i), frames: 480, sampleRate: rate, l: &l, r: &r)
            writer.rings[0].push(l, r, 480, host: time(i), sample: Int64(i))
        }
        try writer.run()
        let file = try AVAudioFile(forReading: url.appendingPathComponent("Master." + format.suffix))
        let b = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: b)
        let samples = try #require(b.floatChannelData)[0]
        #expect((0..<Int(b.frameLength)).filter { samples[$0] > 0.49 } == [120, beat * 5 + 120])
    }
}
