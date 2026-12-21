import AVFoundation
import Atomics

// One permanent port per meter. Main publishes a borrowed pointer only after allocation.
// SC ordering: a reader which saw the old pointer incremented before the withdrawal.
// Keep that ring alive off the tap until every such reader has left.
final class BouncePort: @unchecked Sendable {
    private let target = ManagedAtomic<UnsafeMutableRawPointer?>(nil)
    private let readers = ManagedAtomic<Int>(0)

    func attach(_ ring: BounceRing) {
        target.store(Unmanaged.passUnretained(ring).toOpaque(), ordering: .sequentiallyConsistent)
    }

    func detach() { target.store(nil, ordering: .sequentiallyConsistent) }

    func drain() {
        while readers.load(ordering: .sequentiallyConsistent) != 0 { Thread.sleep(forTimeInterval: 0.001) }
    }

    func feed(_ buffer: AVAudioPCMBuffer, _ time: AVAudioTime) {
        guard target.load(ordering: .relaxed) != nil else { return }
        readers.wrappingIncrement(ordering: .sequentiallyConsistent)
        defer { readers.wrappingDecrement(ordering: .sequentiallyConsistent) }
        guard let ptr = target.load(ordering: .sequentiallyConsistent) else { return }
        let ring = Unmanaged<BounceRing>.fromOpaque(ptr).takeUnretainedValue()
        guard time.sampleRate == ring.rate else { ring.fail(2); return }
        guard time.isHostTimeValid, time.isSampleTimeValid,
              let data = buffer.floatChannelData, buffer.stride == 1, buffer.format.channelCount == 2 else {
            ring.fail(1)
            return
        }
        ring.push(data[0], data[1], Int(buffer.frameLength), host: time.hostTime, sample: time.sampleTime)
    }
}

// One producer per node, one disk consumer. Absolute sample numbers never wrap within a run.
final class BounceRing {
    let rate: Double
    let ticks: Double
    private let capacity: Int
    private let samples: UnsafeMutablePointer<Float>
    private let written = ManagedAtomic<Int>(0)
    private let read = ManagedAtomic<Int>(0)
    private let invalid = ManagedAtomic<Bool>(false)
    private let busy = ManagedAtomic<Bool>(false)
    private var nextSample: Int64 = 0
    private var nextHost: UInt64 = 0
    // Headers for the first two seconds only. No reuse while the reader aligns.
    private struct Header { let host: UInt64; let offset: Int; let count: Int }
    private let headers = UnsafeMutablePointer<Header>.allocate(capacity: 4096)
    private var headerCount = 0
    private var cursor = 0

    init(rate: Double) {
        self.rate = rate
        ticks = AudioLoopCore.hostTicksPerSecond / rate
        capacity = Int(rate * 4)
        samples = .allocate(capacity: capacity * 2)
        headers.initialize(repeating: Header(host: 0, offset: 0, count: 0), count: 4096)
        samples.initialize(repeating: 0, count: capacity * 2)
    }

    deinit { samples.deallocate(); headers.deallocate() }
    /// Erster Fehlergrund (v1.20.482, Meldung „Kennung 8.x“): 1 Zeit/Format, 2 Abtastrate, 3 gleichzeitiger Aufruf,
    /// 4 Puffer voll, 5 Lücke in der Abtastzählung, 6 Hostzeit springt.
    let failReason = ManagedAtomic<Int>(0)
    func fail(_ why: Int = 0) {
        _ = failReason.compareExchange(expected: 0, desired: why, ordering: .relaxed)
        invalid.store(true, ordering: .releasing)
    }
    var failed: Bool { invalid.load(ordering: .acquiring) }

    func push(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, _ n: Int, host: UInt64, sample: Int64) {
        guard !busy.exchange(true, ordering: .acquiring) else { fail(3); return }
        defer { busy.store(false, ordering: .releasing) }
        let w = written.load(ordering: .relaxed)
        guard n > 0, host > 0 else { fail(1); return }
        guard w + n - read.load(ordering: .acquiring) <= capacity else { fail(4); return }
        guard w == 0 || sample == nextSample else { fail(5); return }
        // Lückenlos ist die Abtastzählung (5); die Hostzeit der Abgriffe schwankt je Gerät um mehr als wenige Frames
        // (iMac, 96 kHz: Abbruch 8). Toleranz 2 ms, mindestens 4 Frames.
        guard w == 0 || abs(Double(host) - Double(nextHost)) < max(ticks * 4, AudioLoopCore.hostTicksPerSecond * 0.002)
        else { fail(6); return }
        if w < capacity, headerCount < 4096 {
            headers[headerCount] = Header(host: host, offset: w, count: n)
            headerCount += 1
        }
        nextSample = sample &+ Int64(n)
        nextHost = host &+ UInt64((Double(n) * ticks).rounded())
        var p = (w % capacity) * 2
        for i in 0..<n {
            samples[p] = l[i]
            samples[p+1] = r[i]
            p += 2
            if p == capacity * 2 { p = 0 }
        }
        written.store(w + n, ordering: .releasing)
    }

    var available: Int { written.load(ordering: .acquiring) - read.load(ordering: .relaxed) }

    // Same half-open host window as BarClock.segment. Do not silently pad a missed start.
    func align(start: UInt64) throws -> Bool {
        let limit = written.load(ordering: .acquiring)
        var offset = read.load(ordering: .relaxed)
        while offset < limit {
            guard cursor < 4096 else { throw BounceError.dropout }
            let h = headers[cursor]
            guard h.offset == offset, h.count > 0,
                  h.host <= start || (cursor > 0 && Double(h.host - start) < ticks * 4)
            else { throw BounceError.dropout }
            let skip = Int((Double(start - min(h.host, start)) / ticks).rounded(.up))
            if skip < h.count {
                read.store(offset + skip, ordering: .releasing)
                return true
            }
            offset += h.count
            cursor += 1
        }
        read.store(offset, ordering: .releasing)
        return false
    }

    func pull(_ n: Int, into block: inout [Float]) {
        let r = read.load(ordering: .relaxed)
        let offset = r % capacity
        let first = min(capacity - offset, n)
        block.withUnsafeMutableBufferPointer { dst in
            dst.baseAddress!.update(from: samples + offset * 2, count: first * 2)
            if first < n { (dst.baseAddress! + first * 2).update(from: samples, count: (n - first) * 2) }
        }
        read.store(r + n, ordering: .releasing)
    }
}
