import Foundation
import Atomics

// MARK: - Metronom und Einzähler (v1.20.333)
//
// Stephan: „es fehlt auch noch einzähler und metronom“; entschieden: wie Logic (Taste, „nur bei Aufnahme“ oder
// „immer“), Einzähler 1 Takt vor einer Aufnahme (wählbar 1 oder 2), eigener Klick direkt auf die Summe.
//
// Ein Klick-Erzeuger im Renderweg (eigener `AVAudioSourceNode` am Main-Mixer, `InstrumentRack.installMetronome`).
// Lage: `HostSync` — dieselbe Zeitachse, auf der die Plug-ins ihre Noten hören (Zeitstempel = Ausgabezeit des Ticks).
// Je Block liest der Render die Lage am Blockanfang und -ende und klickt auf jeder Zählzeit (Nenner der Taktart)
// dazwischen, betont auf der Eins. Einzähler: Main legt den ersten Tick in die Zukunft (`ClockSource.start(token:
// firstTickAt:)`) und hinterlegt hier dessen Zeit; der Render klickt die Zählzeiten davor. Keine Sperre, keine
// Allokation im Render: Einstellungen als Atomics, der Einzähler hinter einer Folgenummer.
/// Hält Werte für einen Render-Block und gibt sie mit ihm frei (nur gefangen, im Render nie berührt).
final class RenderRetain {
    private let release: () -> Void
    init(_ release: @escaping () -> Void) { self.release = release }
    deinit { release() }
}

final class MetronomeCore {
    enum Mode: Int { case off = 0, recording = 1, always = 2 }

    /// Main: Klick bei Wiedergabe (Modus) und ob gerade eine Spur scharf ist.
    let mode = ManagedAtomic<Int>(Mode.off.rawValue)
    let recording = ManagedAtomic<Bool>(false)
    private let volumeBits = ManagedAtomic<UInt32>(Float(0.5).bitPattern)

    // Einzähler: `countInSeq` ungerade = Main schreibt gerade.
    private let countInSeq = ManagedAtomic<UInt64>(0)
    private let countInFirst = ManagedAtomic<UInt64>(0)          // Host-Zeit der Eins (0 = keiner)
    private let countInBeatBits = ManagedAtomic<UInt64>(0)       // Host-Ticks je Zählzeit (Double)
    private let countInBeats = ManagedAtomic<Int>(0)
    private let countInPerBar = ManagedAtomic<Int>(4)

    // nur Render
    private var phase = 0.0
    private var remaining = 0
    private var freq = 0.0
    private var amp: Float = 0
    private var age = 0
    private static let maxClicks = 16
    private let clickFrames: UnsafeMutablePointer<Int>
    private let clickAccent: UnsafeMutablePointer<Bool>

    init() {
        clickFrames = .allocate(capacity: Self.maxClicks); clickFrames.initialize(repeating: 0, count: Self.maxClicks)
        clickAccent = .allocate(capacity: Self.maxClicks); clickAccent.initialize(repeating: false, count: Self.maxClicks)
    }
    deinit { clickFrames.deallocate(); clickAccent.deallocate() }

    var volume: Float {
        get { Float(bitPattern: volumeBits.load(ordering: .relaxed)) }
        set { volumeBits.store(max(0, min(1, newValue)).bitPattern, ordering: .relaxed) }
    }

    /// Main: Einzähler hinterlegen — `beats` Zählzeiten zu je `beatTicks` Host-Ticks vor `first`.
    func setCountIn(first: UInt64, beatTicks: Double, beats: Int, perBar: Int) {
        countInSeq.wrappingIncrement(ordering: .releasing)
        countInFirst.store(first, ordering: .relaxed)
        countInBeatBits.store(beatTicks.bitPattern, ordering: .relaxed)
        countInBeats.store(beats, ordering: .relaxed)
        countInPerBar.store(max(1, perBar), ordering: .relaxed)
        countInSeq.wrappingIncrement(ordering: .releasing)
    }

    /// Main: Einzähler verwerfen (Stopp, neuer Start ohne Einzähler).
    func clearCountIn() { setCountIn(first: 0, beatTicks: 0, beats: 0, perBar: 4) }

    /// Main/Tests: hinterlegter Einzähler (Host-Zeit der Eins, 0 = keiner).
    var countInStart: UInt64 { countInFirst.load(ordering: .relaxed) }

    /// Render: Block ab Host-Zeit `host` (`tpf` Host-Ticks je Frame) in `l`/`r` mischen (die Puffer sind vorher genullt).
    func render(host: UInt64, frames n: Int, tpf: Double, sampleRate: Double, hostSync: HostSync,
                l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>) {
        var count = 0
        if host != 0, tpf > 0 {
            count = countInClicks(host: host, frames: n, tpf: tpf)
            let m = Mode(rawValue: mode.load(ordering: .relaxed)) ?? .off
            if m == .always || (m == .recording && recording.load(ordering: .relaxed)) {
                count = beatClicks(host: host, frames: n, tpf: tpf, hostSync: hostSync, into: count)
            } else {
                havePrev = false
            }
        }
        synth(n, sampleRate: sampleRate, clicks: count, l: l, r: r)
    }

    /// Zählzeiten des Einzählers in diesem Block.
    private func countInClicks(host: UInt64, frames n: Int, tpf: Double) -> Int {
        var first: UInt64 = 0, beat = 0.0, beats = 0, perBar = 4
        for _ in 0..<4 {
            let s1 = countInSeq.load(ordering: .acquiring)
            guard s1 & 1 == 0 else { continue }
            first = countInFirst.load(ordering: .relaxed)
            beat = Double(bitPattern: countInBeatBits.load(ordering: .relaxed))
            beats = countInBeats.load(ordering: .relaxed)
            perBar = countInPerBar.load(ordering: .relaxed)
            atomicMemoryFence(ordering: .acquiring)
            if countInSeq.load(ordering: .relaxed) == s1 { break }
            first = 0
        }
        guard first != 0, beat > 0, beats > 0 else { return 0 }
        let end = Double(host) + Double(n) * tpf
        guard Double(first) > Double(host) - beat else { return 0 }          // schon vorbei
        var c = 0
        for k in 0..<beats where c < Self.maxClicks {
            let t = Double(first) - Double(beats - k) * beat
            guard t >= Double(host), t < end else { continue }
            clickFrames[c] = Int((t - Double(host)) / tpf)
            clickAccent[c] = k % perBar == 0
            c += 1
        }
        return c
    }

    /// Zählzeiten der laufenden Wiedergabe in diesem Block (ab `c` angehängt).
    ///
    /// Abgetastet alle `step` Frames (Codex R75-04/05/06): je Stützpunkt die Lage aus `HostSync` (mit dem Tempo und
    /// dem Abschnitt, die dort gelten) und daraus die Zählzeit (Sitzung, Taktbeginn, Schlag im Takt). Beginnt zwischen
    /// zwei Stützpunkten eine neue, klickt es auf dem Frame, an dem sie beginnt (aus Puls und Tempo am späteren
    /// Stützpunkt zurückgerechnet, auf das Intervall begrenzt). Der letzte Stützpunkt eines Blocks ist der erste des
    /// nächsten: keine Zählzeit fällt auf einer Blockgrenze aus oder klickt doppelt. Tempowechsel und neue
    /// Abschnitte (auch ein verkürzter Takt) gelten ab ihrem Anker, die Eins eines neuen Abschnitts ist betont.
    private func beatClicks(host: UInt64, frames n: Int, tpf: Double, hostSync: HostSync, into c0: Int) -> Int {
        var c = c0
        // Anschluss an den vorigen Block nur, wenn dessen Ende hier beginnt (sonst Sprung der Geräteuhr: neu ansetzen).
        if havePrev, abs(Double(host) - Double(prevHost)) > 4 * tpf { havePrev = false }
        var f = havePrev ? min(Self.step, n) : 0
        while true {
            let h = host &+ UInt64(Double(f) * tpf)
            let st = hostSync.state(at: h)
            if st.moving, st.tempo > 0 {
                let bs = st.barStart * HostSync.pulsesPerBeat
                let beatLen = 96 / Double(max(1, st.denominator))
                let k = max(0, ((st.pulse - bs) / beatLen + 1e-6).rounded(.down))
                let barKey = Int((bs * 16).rounded())
                if !havePrev || !prevMoving || st.session != prevSession || barKey != prevBar || Int(k) != prevBeat,
                   c < Self.maxClicks {
                    let ppf = st.tempo / 60 * HostSync.pulsesPerBeat * tpf / hostSync.ticksPerSecond
                    let back = (st.pulse - (bs + k * beatLen)) / max(1e-12, ppf)
                    let lo = havePrev ? Double(f - min(Self.step, f)) : Double(f)
                    let at = max(lo, Double(f) - back)
                    // Nur wenn die Zählzeit in diesem Intervall beginnt — Einstieg mitten in einem Schlag (Metronom
                    // eingeschaltet, Sprung mitten in eine Zählzeit) klickt nicht.
                    if back <= Double(f) - lo + 1 {
                        clickFrames[c] = min(n - 1, Int(at.rounded(.down)))
                        clickAccent[c] = k == 0
                        c += 1
                    }
                }
                prevSession = st.session; prevBar = barKey; prevBeat = Int(k)
            }
            prevMoving = st.moving && st.tempo > 0
            havePrev = true
            if f >= n { break }
            f = min(n, f + Self.step)
        }
        prevHost = host &+ UInt64(Double(n) * tpf)
        return c
    }

    private static let step = 32
    private var havePrev = false, prevMoving = false
    private var prevSession: UInt32 = 0, prevBar = 0, prevBeat = 0
    private var prevHost: UInt64 = 0

    /// Kurzer Sinus mit schnellem Abklingen; ein neuer Klick ersetzt den laufenden.
    private func synth(_ n: Int, sampleRate: Double, clicks: Int, l: UnsafeMutablePointer<Float>,
                       r: UnsafeMutablePointer<Float>) {
        guard clicks > 0 || remaining > 0, sampleRate > 0 else { return }
        let vol = volume
        let decay = Float(exp(-1.0 / (0.012 * sampleRate)))
        let attack = max(1, Int(0.001 * sampleRate))
        var next = 0
        for i in 0..<n {
            while next < clicks, clickFrames[next] <= i {
                let accent = clickAccent[next]
                freq = accent ? 1_660 : 1_245
                amp = vol * (accent ? 0.9 : 0.55)
                phase = 0; age = 0
                remaining = Int(0.06 * sampleRate)
                next += 1
            }
            guard remaining > 0 else { continue }
            let env = age < attack ? Float(age) / Float(attack) : 1
            let v = Float(sin(phase)) * amp * env
            l[i] += v; r[i] += v
            phase += 2 * .pi * freq / sampleRate
            if phase > 2 * .pi { phase -= 2 * .pi }
            amp *= decay
            age += 1
            remaining -= 1
        }
    }
}
