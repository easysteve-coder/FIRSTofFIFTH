import Foundation
import Atomics

// MARK: - Abspielzustand der Loop-Spur (v1.20.35, Codex-Prüfung LR-01…LR-05, LR-10)
//
// Eigener Besitzer für alles, was beim Abspielen Zustand hält: Kornplätze (Granular), Auslöser
// und Stimmen der Slice-Spur. Wird ausschließlich vom Ausgangs-Render des Loop-Kanals verändert;
// Main legt nur an und belegt den Speicher vor (`prefault`), bevor die Quelle im Graphen hängt.
// Fester Speicher, keine Allokation, keine Locks.
//
// Reset-Vertrag (LR-04): `enter(material:mode:)` setzt Stimmen und Körner zurück, sobald sich
// Material oder Abspielart ändert; `reset()` ruft der Kern bei neuer Belegung des Slots.
//
// Auslöser (LR-01/02/03/05): Offsets in Frames ab Beginn des Renderaufrufs, wie die
// Warteschlange sie liefert — keine Umrechnung über Host-Zeit (die beim Ausgang um die
// Kettenlatenz vorgezogen ist). Stabil nach Offset einsortiert (gleiche Offsets in
// Ankunftsreihenfolge). Platz für alles, was die Warteschlange je Block abgeben kann; läuft er
// trotzdem über, endet die laufende Stimme am Blockende (kein hängendes Stück) und ein Zähler
// steigt. Stimmenidentität = MIDI-Kanal + Ton.

final class LoopPlaybackDSP {
    static let maxGrains = 16
    /// = `AUEventQueue.pendingCapacity`: mehr gibt die Warteschlange je Block nicht ab.
    static let maxTriggers = AUEventQueue.pendingCapacity
    static let sliceFade = 48

    // Granular
    private let grainStart = UnsafeMutablePointer<Int>.allocate(capacity: LoopPlaybackDSP.maxGrains)
    private let grainAge   = UnsafeMutablePointer<Int>.allocate(capacity: LoopPlaybackDSP.maxGrains)
    private let grainLen   = UnsafeMutablePointer<Int>.allocate(capacity: LoopPlaybackDSP.maxGrains)
    private let grainDir   = UnsafeMutablePointer<Int>.allocate(capacity: LoopPlaybackDSP.maxGrains)
    private var grainHop = 0
    private var grainSerial: UInt64 = 0

    // Auslöser dieses Renderaufrufs
    private let trigOffset = UnsafeMutablePointer<Int>.allocate(capacity: LoopPlaybackDSP.maxTriggers)
    private let trigPacked = UnsafeMutablePointer<UInt32>.allocate(capacity: LoopPlaybackDSP.maxTriggers)
    private var trigCount = 0
    private var trigRead = 0
    private var overflowed = false
    /// Übergelaufene Auslöser (Render schreibt, Main/Diagnose liest; atomar seit v1.20.39, R2-11).
    private let overflowsA = ManagedAtomic<Int>(0)
    var overflows: Int { overflowsA.load(ordering: .relaxed) }

    // Stimmen: laufend (v) und ausblendend (p)
    private var vOn = false, vRel = 0, vPos = 0, vAge = 0, vKey = -1
    private var vGain: Float = 0
    private var pFade = 0, pPos = 0, pAge = 0
    private var pGain: Float = 0

    private var lastMaterial: UInt = 0
    private var lastMode: LoopPlayMode = .forward
    private var lastVariant = 0

    init() {
        for p in [grainStart, grainAge, grainLen, grainDir] { p.initialize(repeating: 0, count: Self.maxGrains) }
        trigOffset.initialize(repeating: 0, count: Self.maxTriggers)
        trigPacked.initialize(repeating: 0, count: Self.maxTriggers)
    }

    deinit {
        for p in [grainStart, grainAge, grainLen, grainDir] { p.deallocate() }
        trigOffset.deallocate(); trigPacked.deallocate()
    }

    /// Main, vor dem ersten Render: Seiten real belegen (LR-10).
    func prefault() {
        for p in [grainStart, grainAge, grainLen, grainDir] { p.update(repeating: 0, count: Self.maxGrains) }
        trigOffset.update(repeating: 0, count: Self.maxTriggers)
        trigPacked.update(repeating: 0, count: Self.maxTriggers)
    }

    // MARK: Lebenszyklus (Render)

    func reset() {
        for k in 0..<Self.maxGrains { grainLen[k] = 0 }
        grainHop = 0
        vOn = false; vRel = 0; vKey = -1; pFade = 0
    }

    /// Je Block: Material-, Art- oder Längenwechsel → frisch beginnen. true = gewechselt (der Kern
    /// setzt dann auch den Stretcher neu auf).
    @inline(__always)
    @discardableResult
    func enter(material: UInt, mode: LoopPlayMode, variant: Int = 0) -> Bool {
        guard material != lastMaterial || mode != lastMode || variant != lastVariant else { return false }
        lastMaterial = material; lastMode = mode; lastVariant = variant; reset()
        return true
    }

    /// Ende des Renderaufrufs: Auslöser verbraucht; bei Überlauf die Stimme beenden.
    @inline(__always)
    func endCall() {
        if overflowed { overflowed = false; overflowsA.wrappingIncrement(ordering: .relaxed); if vOn { vOn = false; vRel = Self.sliceFade } }
        trigCount = 0; trigRead = 0
    }

    // MARK: Auslöser (Render, Quellknoten)

    /// Stabil nach Offset einsortieren. Meist schon geordnet (Ringe einzeln geordnet): von
    /// hinten suchen, wenige Verschiebungen.
    @inline(__always)
    func pushTrigger(offset: Int, packed: UInt32) {
        guard trigCount < Self.maxTriggers else { overflowed = true; return }
        var i = trigCount
        while i > 0, trigOffset[i - 1] > offset {
            trigOffset[i] = trigOffset[i - 1]; trigPacked[i] = trigPacked[i - 1]; i -= 1
        }
        trigOffset[i] = offset; trigPacked[i] = packed
        trigCount += 1
    }

    @inline(__always)
    private func apply(_ packed: UInt32, count: Int, sliceFrames: Int) {
        let status = UInt8(truncatingIfNeeded: packed)
        let kind = status & 0xF0, ch = Int(status & 0x0F)
        let note = Int((packed >> 8) & 0x7F), vel = Int((packed >> 16) & 0x7F)
        let key = ch << 7 | note
        if kind == 0x90, vel > 0 {
            if vOn || vRel > 0 {                    // laufendes Stück blendet aus
                var g = vGain
                if !vOn { g *= Float(vRel) / Float(Self.sliceFade) }
                pPos = vPos; pAge = vAge; pGain = g; pFade = Self.sliceFade
            }
            vPos = LoopPlayMap.slice(forNote: note, count: count) * sliceFrames
            vAge = 0; vGain = Float(vel) / 127; vOn = true; vRel = 0; vKey = key
        } else if kind == 0x80 || kind == 0x90 {
            if vOn, key == vKey { vOn = false; vRel = Self.sliceFade }
        } else if kind == 0xB0, note == 123 || note == 120 {
            if vOn { vOn = false; vRel = Self.sliceFade }
        }
    }

    /// Slice-Spur: `n` Frames ab Offset `base` des Renderaufrufs.
    func renderTriggered(_ st: AudioLoopStorage, base: Int, frames n: Int, sliceFrames sf: Int,
                         l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>) -> Int {
        let total = st.frames
        guard total > 0 else { return -1 }
        let sliceFrames = max(Self.sliceFade * 4, min(sf, total))
        let count = max(1, total / sliceFrames)
        let fade = Float(Self.sliceFade)
        var last = -1
        for f in 0..<n {
            while trigRead < trigCount, trigOffset[trigRead] <= base + f {
                apply(trigPacked[trigRead], count: count, sliceFrames: sliceFrames); trigRead += 1
            }
            var sl: Float = 0, sr: Float = 0
            if pFade > 0 {
                let p = pPos + pAge
                if p < total {
                    let g = pGain * Float(pFade) / fade
                    sl += st.left[p] * g; sr += st.right[p] * g
                }
                pAge += 1; pFade -= 1
            }
            if vOn || vRel > 0 {
                let p = vPos + vAge
                if p >= total {
                    vOn = false; vRel = 0
                } else {
                    var g = vGain
                    if vAge < Self.sliceFade { g *= Float(vAge) / fade }
                    if !vOn { g *= Float(vRel) / fade; vRel -= 1 }
                    sl += st.left[p] * g; sr += st.right[p] * g
                    vAge += 1
                    last = p
                }
            }
            l[f] += sl; r[f] += sr
        }
        return last
    }

    // MARK: Granular (v1.20.31)
    //
    // Körner von `grainFrames` (±25 %) Länge mit Hann-Fenster, alle Viertel Kornlänge ein neues
    // (vier überlappen, Summe des Fensters 2 → Faktor 0,5). Beginn um die Zeitposition, gestreut
    // um bis zu ±¼ Loop × Stärke; ab 75 % Streuung spielt jedes achte Korn rückwärts. Zufall aus
    // Hash(Kornzähler, Kanal).

    @inline(__always)
    func granular(_ st: AudioLoopStorage, tl: Int, total: Int, grainFrames: Int, spread: Float, seed: UInt64) -> (Float, Float) {
        guard total > 0 else { return (0, 0) }
        let gf = max(64, grainFrames)
        if grainHop <= 0 {
            grainHop = max(1, gf / 4)
            for k in 0..<Self.maxGrains where grainLen[k] == 0 {
                grainSerial &+= 1
                let h = LoopPlayMap.hash(grainSerial, 0x6772_6E, seed)
                let range = Double(spread) * Double(total) * 0.25
                let off = Int((Double(h & 0xFFFF) / 65_536 - 0.5) * 2 * range)
                grainStart[k] = ((tl + off) % total + total) % total
                grainLen[k] = max(64, gf * (75 + Int((h >> 16) % 51)) / 100)
                grainAge[k] = 0
                grainDir[k] = spread > 0.5 && (h >> 24) % 8 == 0 ? -1 : 1
                break
            }
        }
        grainHop -= 1
        var sl: Float = 0, sr: Float = 0
        for k in 0..<Self.maxGrains where grainLen[k] > 0 {
            let len = grainLen[k], age = grainAge[k]
            let w = 0.5 - 0.5 * cos(2 * Float.pi * Float(age) / Float(len))
            let p = ((grainStart[k] + grainDir[k] * age) % total + total) % total
            sl += st.left[p] * w; sr += st.right[p] * w
            if age + 1 >= len { grainLen[k] = 0 } else { grainAge[k] = age + 1 }
        }
        return (sl * 0.5, sr * 0.5)
    }

    #if DEBUG
    var _liveGrains: Int { (0..<Self.maxGrains).filter { grainLen[$0] > 0 }.count }
    var _voiceSounding: Bool { vOn || vRel > 0 }
    #endif
}

extension LoopPlayMode {
    /// Index ↔ Art ohne `allCases` im Render (LR-10).
    @inline(__always)
    static func from(index i: Int) -> LoopPlayMode {
        switch i {
        case 1: return .reverse
        case 2: return .pingpong
        case 3: return .slices
        case 4: return .glitch
        case 5: return .granular
        case 6: return .steps
        default: return .forward
        }
    }
    var index: Int {
        switch self {
        case .forward: return 0
        case .reverse: return 1
        case .pingpong: return 2
        case .slices: return 3
        case .glitch: return 4
        case .granular: return 5
        case .steps: return 6
        }
    }
}
