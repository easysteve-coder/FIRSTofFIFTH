import Atomics

// MARK: - Tempokarte für die Wiedergabe der linearen Spur (Etappe 8a Schritt 3, Codex 46)
//
// Main legt die `TempoMap` der Sitzung samt Geräte-Rate hier ab, bevor der erste Tick der Sitzung läuft; die
// Echtzeit liest sie wartefrei. Seqlock aus Atomics (wie `BarClock`): ungerade während des Schreibens, ein Leser
// bekommt nur eine in sich stimmige Fassung oder nil. Fester Speicher für höchstens `capacity` Segmente.

final class LinearMapView {
    static let capacity = Song.maxScenes + 1

    private let seq = ManagedAtomic<UInt64>(0)
    private let version = ManagedAtomic<UInt64>(0)
    private let rateBits = ManagedAtomic<UInt64>(0)
    private let count = ManagedAtomic<Int>(0)
    private let starts: UnsafeMutablePointer<UnsafeAtomic<Int>>
    private let secs: UnsafeMutablePointer<UnsafeAtomic<UInt64>>
    private let spps: UnsafeMutablePointer<UnsafeAtomic<UInt64>>

    init() {
        let n = Self.capacity
        starts = .allocate(capacity: n); secs = .allocate(capacity: n); spps = .allocate(capacity: n)
        for i in 0..<n {
            (starts + i).initialize(to: .create(0)); (secs + i).initialize(to: .create(0)); (spps + i).initialize(to: .create(0))
        }
    }

    deinit {
        for i in 0..<Self.capacity { starts[i].destroy(); secs[i].destroy(); spps[i].destroy() }
        starts.deallocate(); secs.deallocate(); spps.deallocate()
    }

    /// Main. nil oder zu viele Segmente: keine Karte (Fassung 0, die Quelle spielt den bisherigen Pfad).
    func set(_ map: TempoMap?, rate: Double) {
        seq.wrappingIncrement(ordering: .acquiringAndReleasing)           // ungerade: Schreiben läuft
        // Wie beim Belegring (R47-05): ein Leser, der schon ein neues Nutzwort sieht, sieht danach (Schluss-Fence) auch
        // die ungerade Nummer.
        atomicMemoryFence(ordering: .releasing)
        if let map, map.segments.count <= Self.capacity, rate >= 1, rate.isFinite {
            for (i, s) in map.segments.enumerated() {
                starts[i].store(s.startPulse, ordering: .relaxed)
                secs[i].store(s.startSeconds.bitPattern, ordering: .relaxed)
                spps[i].store(s.secondsPerPulse.bitPattern, ordering: .relaxed)
            }
            count.store(map.segments.count, ordering: .relaxed)
            rateBits.store(rate.bitPattern, ordering: .relaxed)
            version.store(map.version, ordering: .relaxed)
        } else {
            count.store(0, ordering: .relaxed)
            version.store(0, ordering: .relaxed)
        }
        seq.wrappingIncrement(ordering: .releasing)                       // gerade: fertig
    }

    /// Fassung der abgelegten Karte (0 = keine). Main/Tests.
    var currentVersion: UInt64 { version.load(ordering: .acquiring) }

    /// Echtzeit: Fassung aus einer abgeschlossenen Veröffentlichung (0 = keine Karte), nil = gerade im Umbau (R47-05:
    /// die Wahl des Pfads liest dieselbe Sicht wie die Lage).
    @inline(__always)
    func stableVersion() -> UInt64? {
        for _ in 0..<3 {
            let s1 = seq.load(ordering: .acquiring)
            guard s1 & 1 == 0 else { continue }
            let v = version.load(ordering: .relaxed)
            atomicMemoryFence(ordering: .acquiring)
            if seq.load(ordering: .relaxed) == s1 { return v }
        }
        return nil
    }

    /// Echtzeit, wartefrei: Fassung und ungerundete Stückframe-Lage von Song-Puls `pulse` (nil = keine Karte oder
    /// gerade im Umbau). Gleiche Rechnung wie `TempoMap.seconds(atPulse:) * rate`.
    @inline(__always)
    func frame(atPulse pulse: Int) -> (version: UInt64, frame: Double, rate: Double)? {
        for _ in 0..<3 {
            let s1 = seq.load(ordering: .acquiring)
            guard s1 & 1 == 0 else { continue }
            let v = version.load(ordering: .relaxed), n = count.load(ordering: .relaxed)
            guard v != 0, n > 0, n <= Self.capacity else {
                if seq.load(ordering: .acquiring) == s1 { return nil } else { continue }
            }
            var lo = 0, hi = n - 1
            while lo < hi {
                let mid = (lo + hi + 1) / 2
                if starts[mid].load(ordering: .relaxed) <= pulse { lo = mid } else { hi = mid - 1 }
            }
            let sp = starts[lo].load(ordering: .relaxed)
            let sec = Double(bitPattern: secs[lo].load(ordering: .relaxed))
            let spp = Double(bitPattern: spps[lo].load(ordering: .relaxed))
            let rate = Double(bitPattern: rateBits.load(ordering: .relaxed))
            atomicMemoryFence(ordering: .acquiring)
            guard seq.load(ordering: .relaxed) == s1 else { continue }
            let f = (sec + Double(pulse - sp) * spp) * rate
            return f.isFinite ? (v, f, rate) : nil
        }
        return nil
    }
}
