import AVFoundation
import Atomics

enum BounceError: Error, Equatable { case dropout, cancelled, file, verification, audio(OSStatus) }

/// Grund eines Bounce-Abbruchs (Kennzahl in der Meldung).
enum BounceDrop: Int {
    case unknown = 0, configuration = 1, overload = 2, device = 3, recovery = 4, tempoMap = 5, linearStream = 6,
         transport = 7, ring = 8, align = 9, stall = 10, session = 11, end = 12, invalidSample = 13, naturalEnd = 14,
         final = 15
}

struct BounceFormat {
    var aiff = false
    var bits = 24
    var normalize = false
    var suffix: String { aiff ? (bits == 32 ? "aifc" : "aiff") : "wav" }

    // Float AIFF uses the uncompressed floating-point variant of AIFF-C.
    func encode(raw: URL, to url: URL, frames: Int, rate: Double, gain: Double,
                check: () throws -> Void) throws {
        let bytes = UInt32(bits / 8 * 2)
        guard frames > 0, frames < Int(UInt32.max - 65536) / Int(bytes) else { throw BounceError.file }
        let flags = kAudioFormatFlagIsPacked | (bits == 32 ? kAudioFormatFlagIsFloat : kAudioFormatFlagIsSignedInteger)
            | (aiff ? kAudioFormatFlagIsBigEndian : 0)
        var desc = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: flags, mBytesPerPacket: bytes, mFramesPerPacket: 1, mBytesPerFrame: bytes,
            mChannelsPerFrame: 2, mBitsPerChannel: UInt32(bits), mReserved: 0)
        let type = aiff ? (bits == 32 ? kAudioFileAIFCType : kAudioFileAIFFType) : kAudioFileWAVEType
        var ref: ExtAudioFileRef?
        func checked(_ status: OSStatus) throws {
            if status != noErr { throw BounceError.audio(status) }
        }
        try checked(ExtAudioFileCreateWithURL(url as CFURL, type, &desc, nil, 0, &ref))
        guard let file = ref else { throw BounceError.file }
        defer { if ref != nil { ExtAudioFileDispose(file) } }
        var client = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked, mBytesPerPacket: 8, mFramesPerPacket: 1,
            mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        try checked(ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat,
                                      UInt32(MemoryLayout.size(ofValue: client)), &client))
        let input = try FileHandle(forReadingFrom: raw)
        defer { try? input.close() }
        var left = frames
        while left > 0 {
            try check()
            let n = min(left, 16384)
            guard var data = try input.read(upToCount: n * 8), data.count == n * 8 else { throw BounceError.file }
            try data.withUnsafeMutableBytes { (p: UnsafeMutableRawBufferPointer) in
                let samples = p.bindMemory(to: Float.self)
                if gain != 1 {
                    for i in samples.indices { samples[i] = Float(Double(samples[i]) * gain) }
                }
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2,
                    mDataByteSize: UInt32(n * 8), mData: p.baseAddress))
                try checked(ExtAudioFileWrite(file, UInt32(n), &list))
            }
            left -= n
        }
        ref = nil
        try checked(ExtAudioFileDispose(file))
        let result = try AVAudioFile(forReading: url)
        guard result.length == frames, result.fileFormat.sampleRate == rate else { throw BounceError.verification }
    }
}

struct BounceTail {
    let rate: Double
    private var quiet = 0
    private var tail = 0

    init(rate: Double) { self.rate = rate }

    mutating func finished(_ peak: Float) -> Bool {
        tail += 1
        quiet = peak < 0.0000316227766 ? quiet + 1 : 0
        return quiet >= Int(ceil(rate * 0.2)) || tail >= Int(rate * 10)
    }
}

// One worker owns all file handles. Only a complete, verified set becomes visible.
final class BounceWriter: @unchecked Sendable {
    let rings: [BounceRing]
    let rate: Double
    let names: [String]
    let format: BounceFormat
    let destination: URL
    let clock: BarClock
    let session: UInt64
    let cancelled = ManagedAtomic<Bool>(false)
    let interrupted = ManagedAtomic<Bool>(false)
    /// Erster Abbruchgrund (`BounceDrop`), für die Meldung an den Nutzer (v1.20.482).
    let reason = ManagedAtomic<Int>(0)
    /// Unterkennung bei `.ring`: erster Grund eines Rings (`BounceRing.failReason`).
    var ringReason: Int { rings.lazy.map { $0.failReason.load(ordering: .relaxed) }.first { $0 != 0 } ?? 0 }
    func interrupt(_ r: BounceDrop) {
        _ = reason.compareExchange(expected: 0, desired: r.rawValue, ordering: .acquiringAndReleasing)
        interrupted.store(true, ordering: .releasing)
    }
    private func drop(_ r: BounceDrop) -> BounceError {
        _ = reason.compareExchange(expected: 0, desired: r.rawValue, ordering: .acquiringAndReleasing)
        return .dropout
    }
    let converting = ManagedAtomic<Bool>(false)
    let natural = ManagedAtomic<UInt64>(0)

    init(names: [String], rate: Double, format: BounceFormat, destination: URL, clock: BarClock) {
        self.names = names
        self.rate = rate
        self.format = format
        self.destination = destination
        self.clock = clock
        session = clock.window().session &+ 1
        rings = names.map { _ in BounceRing(rate: rate) }
    }

    private func check() throws {
        if cancelled.load(ordering: .acquiring) { throw BounceError.cancelled }
        if interrupted.load(ordering: .acquiring) { throw BounceError.dropout }
    }

    func run(onCaptured: () -> Void = {}) throws {
        let fm = FileManager.default
        let staging = destination.deletingLastPathComponent().appendingPathComponent(".bounce-" + UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        let raw = names.indices.map { staging.appendingPathComponent("\($0).raw") }
        let (frames, peak) = try capture(raw)
        onCaptured()
        converting.store(true, ordering: .releasing)
        // One gain from the master preserves the mix relationship across stems.
        let gain = format.normalize && peak > 0 ? 1 / Double(peak) : 1
        for i in names.indices {
            let file = staging.appendingPathComponent(names[i]).appendingPathExtension(format.suffix)
            try format.encode(raw: raw[i], to: file, frames: frames, rate: rate, gain: gain, check: check)
            try fm.removeItem(at: raw[i])
        }
        try check()
        try fm.moveItem(at: staging, to: destination)
    }

    private func capture(_ raw: [URL]) throws -> (Int, Float) {
        let files = try raw.map { url -> FileHandle in
            guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw BounceError.file }
            return try FileHandle(forWritingTo: url)
        }
        var block = [Float](repeating: 0, count: 8192)
        var start: UInt64 = 0
        var aligned = 0
        var frames = 0
        var peak: Float = 0
        var tail = BounceTail(rate: rate)
        var last = ProcessInfo.processInfo.systemUptime
        var done = false
        while !done {
            try check()
            if rings.contains(where: { $0.failed }) { throw drop(.ring) }
            guard ProcessInfo.processInfo.systemUptime - last < 3 else { throw drop(.stall) }
            // Only drain frames already published when sampling the clock edge.
            let n = aligned == rings.count ? min(4096, rings.map(\.available).min() ?? 0) : 0
            let w = clock.window()
            guard w.unstable || w.session <= session else { throw drop(.session) }
            if !w.unstable, w.session == session, start == 0 {
                start = [w.a0,w.a1,w.a2,w.a3].first { $0.isValid && $0.pulse == 0 }?.host ?? 0
            }
            if start != 0 {
                do { while aligned < rings.count, try rings[aligned].align(start: start) { aligned += 1 } }
                catch { throw drop(.align) }
            }
            guard !w.unstable, aligned == rings.count, n > 0 else {
                Thread.sleep(forTimeInterval: 0.004)
                continue
            }
            last = ProcessInfo.processInfo.systemUptime
            let end = w.end == .max ? Int.max : Int((Double(w.end - min(start, w.end)) / rings[0].ticks).rounded(.up))
            guard end > 0 else { throw drop(.end) }
            var count = n
            for i in rings.indices {
                rings[i].pull(count, into: &block)
                for j in 0..<count {
                    let l = block[2*j], r = block[2*j+1]
                    guard l.isFinite, r.isFinite else { throw drop(.invalidSample) }
                    if i == 0 {
                        let level = max(abs(l), abs(r))
                        peak = max(peak, level)
                        if frames + j >= end, tail.finished(level) {
                            count = j + 1
                            done = true
                            break
                        }
                    }
                }
                try block.withUnsafeBytes { try files[i].write(contentsOf: UnsafeRawBufferPointer(rebasing: $0[..<(count * 8)])) }
            }
            frames += count
        }
        for f in files { try f.close() }
        // Main confirms that this was the scheduled end, not a local/remote Stop.
        while natural.load(ordering: .acquiring) == 0 {
            try check()
            guard ProcessInfo.processInfo.systemUptime - last < 3 else { throw drop(.naturalEnd) }
            Thread.sleep(forTimeInterval: 0.01)
        }
        let final = clock.window()
        guard !final.unstable, final.session == session, natural.load(ordering: .acquiring) == final.end,
              !rings.contains(where: { $0.failed }) else { throw drop(.final) }
        return (frames, peak)
    }
}
