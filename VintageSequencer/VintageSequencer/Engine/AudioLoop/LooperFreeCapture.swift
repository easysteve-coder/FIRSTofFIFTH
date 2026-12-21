import Atomics
import Foundation

/// Freie erste Aufnahme des Looper-Pedals (v1.20.461, Looper Schritt 2): Solange ein Looper-Pedal auf eine leere
/// Loop-Spur wartet, schreibt der Eingangs-Render jeden Block in einen festen Ring und meldet, welche Hostzeit zu
/// welchem Frame gehört. Main schneidet daraus nach dem zweiten Tritt genau die Strecke zwischen beiden Tritten
/// (Eingangszeiten der Pedal-Pakete) – kein Taktraster, kein voreingestelltes Tempo.
///
/// Echtzeit: nur Kopieren in vorab belegten Speicher und Atomics. Main belegt den Speicher einmal (`prepare`) und gibt
/// ihn nie frei (lebt so lange wie das Rack); der Leser kopiert nur Frames, die nicht mehr überschrieben werden können.
final class LooperFreeCapture: @unchecked Sendable {
    /// 2^22 Frames ≈ 87 s bei 48 kHz (zweimal 16 MB).
    static let capacity = 1 << 22

    private let leftPtr = ManagedAtomic<UInt>(0)
    private let rightPtr = ManagedAtomic<UInt>(0)
    private let enabledA = ManagedAtomic<Bool>(false)
    private let channelA = ManagedAtomic<Int>(0)
    private let stereoA = ManagedAtomic<Bool>(false)
    /// Geschriebene Frames insgesamt (monoton).
    private let writtenA = ManagedAtomic<Int>(0)
    /// Zeitbezug des letzten Blocks unter einer Folgenummer (ungerade = wird geschrieben).
    private let seqA = ManagedAtomic<UInt64>(0)
    private let anchorHostA = ManagedAtomic<UInt64>(0)
    private let anchorFrameA = ManagedAtomic<Int>(0)
    private let tpfBitsA = ManagedAtomic<UInt64>(0)
    private let rateBitsA = ManagedAtomic<UInt64>(0)
    /// Zählt Brüche der Gerätezeit (Aussetzer, Gerätewechsel): eine Strecke darüber ist unbrauchbar.
    private let breaksA = ManagedAtomic<Int>(0)
    /// Eingangswahl als Fassung (Main zählt hoch); der Render meldet, ab welchem Frame sie gilt (Codex 171-1).
    private let configGenA = ManagedAtomic<Int>(0)
    private let appliedGenA = ManagedAtomic<Int>(0)
    private let appliedFrameA = ManagedAtomic<Int>(0)
    private var seenGen = 0
    private(set) var configured: (channel: Int, stereo: Bool) = (-1, false)

    // MARK: Main

    /// Speicher belegen (einmal) und Aufzeichnen ein-/ausschalten.
    func setEnabled(_ on: Bool, channel: Int, stereo: Bool) {
        if on, leftPtr.load(ordering: .relaxed) == 0 {
            let l = UnsafeMutablePointer<Float>.allocate(capacity: Self.capacity)
            let r = UnsafeMutablePointer<Float>.allocate(capacity: Self.capacity)
            l.initialize(repeating: 0, count: Self.capacity); r.initialize(repeating: 0, count: Self.capacity)
            leftPtr.store(UInt(bitPattern: l), ordering: .relaxed)
            rightPtr.store(UInt(bitPattern: r), ordering: .relaxed)
        }
        if configured != (channel, stereo) {
            configured = (channel, stereo)
            channelA.store(channel, ordering: .relaxed)
            stereoA.store(stereo, ordering: .relaxed)
            configGenA.wrappingIncrement(ordering: .releasing)
        }
        enabledA.store(on, ordering: .releasing)
    }

    /// Fassung der Eingangswahl (Main) und ab welchem Frame der Render sie schreibt (nil: noch nicht angekommen).
    var configGeneration: Int { configGenA.load(ordering: .acquiring) }
    func frameWhereApplied(_ gen: Int) -> Int? {
        guard appliedGenA.load(ordering: .acquiring) == gen else { return nil }
        return appliedFrameA.load(ordering: .relaxed)
    }

    var isEnabled: Bool { enabledA.load(ordering: .relaxed) }
    var breaks: Int { breaksA.load(ordering: .acquiring) }
    var written: Int { writtenA.load(ordering: .acquiring) }

    /// Frame (fortlaufend) zur Hostzeit `t`, aus dem letzten Zeitbezug; nil ohne Bezug.
    func frame(at t: UInt64) -> (frame: Double, sampleRate: Double)? {
        for _ in 0..<8 {
            let s0 = seqA.load(ordering: .acquiring)
            guard s0 & 1 == 0, s0 > 0 else { continue }
            let h = anchorHostA.load(ordering: .relaxed), f = anchorFrameA.load(ordering: .relaxed)
            let tpf = Double(bitPattern: tpfBitsA.load(ordering: .relaxed))
            let sr = Double(bitPattern: rateBitsA.load(ordering: .relaxed))
            guard seqA.load(ordering: .acquiring) == s0, tpf > 0 else { continue }
            let dt = t >= h ? Double(t - h) : -Double(h - t)
            return (Double(f) + dt / tpf, sr)
        }
        return nil
    }

    /// Kopiert die Frames `[start, start + count)` (fortlaufend gezählt), sofern sie noch im Ring stehen und fertig
    /// geschrieben sind.
    func copy(start: Int, count: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) -> Bool {
        let w = written
        guard count > 0, start >= 0, start + count <= w, w - start <= Self.capacity - 4096,
              let l = UnsafeMutablePointer<Float>(bitPattern: leftPtr.load(ordering: .relaxed)),
              let r = UnsafeMutablePointer<Float>(bitPattern: rightPtr.load(ordering: .relaxed)) else { return false }
        var done = 0
        while done < count {
            let k = (start + done) & (Self.capacity - 1)
            let n = min(count - done, Self.capacity - k)
            left.advanced(by: done).update(from: l + k, count: n)
            right.advanced(by: done).update(from: r + k, count: n)
            done += n
        }
        return true
    }

    // MARK: Eingangs-Render

    @inline(__always)
    func write(host: UInt64, frames n: Int, ticksPerFrame: Double, sampleRate: Double, discontinuity: Bool,
               channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>, channelCount: Int) {
        guard enabledA.load(ordering: .acquiring),
              let l = UnsafeMutablePointer<Float>(bitPattern: leftPtr.load(ordering: .relaxed)),
              let r = UnsafeMutablePointer<Float>(bitPattern: rightPtr.load(ordering: .relaxed)) else { return }
        if discontinuity { breaksA.wrappingIncrement(ordering: .releasing) }
        let gen = configGenA.load(ordering: .acquiring)
        let ch = channelA.load(ordering: .relaxed)
        guard ch < channelCount, let src = channels[ch] else { return }
        let srcR = stereoA.load(ordering: .relaxed) && ch + 1 < channelCount ? (channels[ch + 1] ?? src) : src
        let w = writtenA.load(ordering: .relaxed)
        var done = 0
        while done < n {
            let k = (w + done) & (Self.capacity - 1)
            let m = min(n - done, Self.capacity - k)
            (l + k).update(from: src + done, count: m)
            (r + k).update(from: srcR + done, count: m)
            done += m
        }
        let s = seqA.load(ordering: .relaxed)
        seqA.store(s &+ 1, ordering: .releasing)
        anchorHostA.store(host, ordering: .relaxed)
        anchorFrameA.store(w, ordering: .relaxed)
        tpfBitsA.store(ticksPerFrame.bitPattern, ordering: .relaxed)
        rateBitsA.store(sampleRate.bitPattern, ordering: .relaxed)
        seqA.store(s &+ 2, ordering: .releasing)
        writtenA.store(w + n, ordering: .releasing)
        if gen != seenGen {
            seenGen = gen
            appliedFrameA.store(w, ordering: .relaxed)
            appliedGenA.store(gen, ordering: .releasing)
        }
    }
}
