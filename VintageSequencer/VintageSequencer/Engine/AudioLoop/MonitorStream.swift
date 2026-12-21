import Foundation
import Atomics

// MARK: - Mithören: Taktbrücke (Codex T5, ab v1.20.27 mit veränderlicher Leserate; eigener Baustein ab v1.20.321)
//
// Eingangs- und Ausgangsseite laufen auf eigenen Takten (zwei Engines, ggf. zwei Geräte). Der
// Ring zwischen beiden würde ohne Regelung leer- oder volllaufen. Bis v1.20.26 verwarf bzw.
// wiederholte der Ausgang höchstens einen Frame je Block — das deckt nur 0,2 % ab; auf dem
// iMac (macOS 12, AudioBox iTwo) korrigierte er bei jedem Block und knarzte hörbar (Stephan,
// Audio-Diagnose: ~94 Korrekturen/s). Jetzt liest der Ausgang mit leicht veränderter Rate und
// interpoliert linear: Sollrate = Eingangsrate / Ausgangsrate, darauf eine PI-Regelung auf den
// gemittelten Füllstand (Sollwert nach dem Einschwingen), begrenzt auf ±1 %. Kein Sprung.
//
// Bis v1.20.320 Teil von `AudioLoopCore`; seit v1.20.321 ein eigener Baustein, den Loop-Kanal und lineare Audiospur
// gleich benutzen. Eingangs-Render: `noteInputBlock`, `write`. Ausgangs-Render: `noteOutputCall`, `render`, `idle`,
// `reset`. Beide Seiten sind RT-sicher (Speicher beim Anlegen reserviert, real belegt mit `prefault`).

final class MonitorStream {
    let maxFrames: Int
    let ring: AudioSampleRing
    /// Fassung des Rings in Frames.
    static let capacityFrames = 16384
    private var capacityFrames: Int { Self.capacityFrames }

    static let extraStart = 64
    static let extraStep = 256
    static let extraMax = 4096
    static let fadeFrames = 64
    static let settleBlocks = 200
    /// Notgrenze der Mithörtiefe (v1.20.27: 8192 statt 2048 — Eingänge mit großen Blöcken
    /// wurden sonst bei jedem Block gekappt). Die Regelung hält den Füllstand weit darunter.
    static let maxDepth = 8192
    static let maxCorrection = 0.01
    /// Proportionalanteil je Frame Abweichung und Integralanteil je Block und Frame.
    static let kp = 1e-5
    static let ki = 1e-9
    /// Nach so vielen sauberen Blöcken (≈ 60 s bei 512/48 kHz) geht der Zusatz einen Schritt zurück.
    static let relaxBlocks = 6000

    // Eingangs-Render → Ausgangs-Render/Main
    private let inRateBitsA = ManagedAtomic<UInt64>(0)
    private let inMaxBlockA = ManagedAtomic<Int>(0)
    // Ausgangs-Render → Main (Diagnose)
    private let slipsA = ManagedAtomic<Int>(0)
    private let corrA = ManagedAtomic<Int>(0)
    private let fillA = ManagedAtomic<Int>(0)
    private let skipsA = ManagedAtomic<Int>(0)
    private let extraA = ManagedAtomic<Int>(0)
    private let underrunFramesA = ManagedAtomic<Int>(0)

    // Eingangs-Render
    private let inMix: UnsafeMutablePointer<Float>
    // Ausgangs-Render
    private let rawFrames: Int
    private let monRaw: UnsafeMutablePointer<Float>
    private let outMix: UnsafeMutablePointer<Float>
    private var average: Double = -1
    private var target: Double = -1
    private var blocks = 0
    private var integral: Double = 0
    private var frac: Double = 0
    private var prevL: Float = 0
    private var prevR: Float = 0
    /// Einblenden nach einem Überspringen (Frames verbleibend).
    private var fadeIn = 0
    /// Letztes ausgegebenes Mithörsample (Überblendung nach einem Sprung, Codex R4-06).
    private var hadInput = false
    private var holdL: Float = 0
    private var holdR: Float = 0
    /// Gelernter Zusatzvorrat (Frames): wächst bei jedem Leerlaufen um einen Schritt, bleibt über
    /// Neustarts des Mithörens erhalten (Gerätepaar ändert sich selten). Ausgangs-Render.
    private var extra = MonitorStream.extraStart
    /// Größter Ausgangsaufruf (Frames) — ein Aufruf kann intern in mehrere Blöcke zerfallen.
    private var outMaxCall = 0
    /// Ring ist bis zur Reserve gefüllt; vorher (Start, nach Leerlauf) wird Stille ausgegeben
    /// (v1.20.44, Codex R5-06: Startgatter statt Sollwert, der erst nach dem Füllen schützt).
    private var primed = false
    /// Blöcke ohne Leerlauf seit dem letzten Lernschritt (Rücknahme des Zusatzes).
    private var cleanBlocks = 0

    /// `maxFrames`: größter Block je `write`- bzw. `render`-Schritt (größere Aufrufe teilt der Baustein selbst).
    init(maxFrames: Int) {
        self.maxFrames = maxFrames
        ring = AudioSampleRing(capacityFrames: Self.capacityFrames, channelCount: 2, maxDepthFrames: Self.maxDepth)
        rawFrames = Int(Double(maxFrames) * (1 + 2 * Self.maxCorrection)) + 4
        inMix = ZeroedMemory.allocate(2 * maxFrames, of: Float.self)
        monRaw = ZeroedMemory.allocate(2 * rawFrames, of: Float.self)
        outMix = ZeroedMemory.allocate(2 * (maxFrames + 1), of: Float.self)
    }

    deinit {
        ZeroedMemory.free(inMix, count: 2 * maxFrames)
        ZeroedMemory.free(monRaw, count: 2 * rawFrames)
        ZeroedMemory.free(outMix, count: 2 * (maxFrames + 1))
    }

    private var prefaulted = false
    /// Main: Arbeitspuffer real belegen (einmal, bevor eine Seite rendert).
    func prefault() {
        guard !prefaulted else { return }
        prefaulted = true
        ring.prefault()
        ZeroedMemory.prefault(inMix, count: 2 * maxFrames)
        ZeroedMemory.prefault(monRaw, count: 2 * rawFrames)
        ZeroedMemory.prefault(outMix, count: 2 * (maxFrames + 1))
    }

    // MARK: Diagnose (Main)

    /// Hörbare Brüche beim Mithören: Ring leer (Stille eingefügt) oder zu tief (Sprung).
    var slips: Int { slipsA.load(ordering: .relaxed) }
    /// Aktuelle Korrektur der Leserate in ppm (+ = schneller lesen).
    var correctionPPM: Int { corrA.load(ordering: .relaxed) }
    /// Mittlerer Füllstand des Rings in Frames.
    var fill: Int { fillA.load(ordering: .relaxed) }
    /// Sprünge (Stau abgebaut).
    var skips: Int { skipsA.load(ordering: .relaxed) }
    /// Gelernter Zusatzvorrat in Frames.
    var extraFrames: Int { extraA.load(ordering: .relaxed) }
    /// Fehlende Frames durch Leerlauf (Summe, Diagnose R5-06).
    var underrunFrames: Int { underrunFramesA.load(ordering: .relaxed) }
    var inputSampleRate: Double { Double(bitPattern: inRateBitsA.load(ordering: .relaxed)) }

    // MARK: Eingangs-Render

    /// Je Geräteblock (vor dem Zerlegen): größtes Eingangspaket und Eingangsrate für die Reserve und die Sollrate.
    @inline(__always)
    func noteInputBlock(frames: Int, sampleRate: Double) {
        if frames > inMaxBlockA.load(ordering: .relaxed) { inMaxBlockA.store(frames, ordering: .relaxed) }
        if inRateBitsA.load(ordering: .relaxed) != sampleRate.bitPattern {
            inRateBitsA.store(sampleRate.bitPattern, ordering: .relaxed)
        }
    }

    /// Eingangsframes (je Seite ein Puffer) in den Ring; beliebige Länge.
    func write(l: UnsafePointer<Float>, r: UnsafePointer<Float>, frames: Int) {
        var done = 0
        while done < frames {
            let n = min(frames - done, maxFrames)
            for f in 0..<n { inMix[2 * f] = l[done + f]; inMix[2 * f + 1] = r[done + f] }
            ring.write(inMix, frameCount: n)
            done += n
        }
    }

    // MARK: Ausgangs-Render

    /// Je Ausgangsaufruf (vor dem Zerlegen): größter Aufruf für die Reserve.
    @inline(__always)
    func noteOutputCall(frames: Int) { if frames > outMaxCall { outMaxCall = frames } }

    /// Ausgang ohne Mithören: Regelung zurücksetzen, falls sie lief (Neustart mit Startgatter).
    @inline(__always)
    func idle() { if average >= 0 { resetControl() } }

    /// Neue Belegung: Ring leeren und Regelung neu (Ausgangs-Render; der Eingang schreibt danach wieder).
    func reset() { ring.reset(); resetControl() }

    private func resetControl() {
        average = -1; target = -1; blocks = 0; integral = 0
        frac = 0; prevL = 0; prevR = 0; fadeIn = 0; holdL = 0; holdR = 0; hadInput = false
        primed = false; cleanBlocks = 0; outMaxCall = 0
    }

    /// Schreibt `n` Mithörframes nach `l`/`r` (überschreibt), `n` ≤ `maxFrames`. `outputRate` = Rate dieses Ausgangs.
    func render(frames n: Int, outputRate: Double, l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>) {
        let inRate = inputSampleRate
        read(n, nominal: inRate > 0 && outputRate > 0 ? inRate / outputRate : 1)
        for f in 0..<n { l[f] = outMix[2 * f]; r[f] = outMix[2 * f + 1] }
    }

    /// Erzeugt `n` Mithörframes in `outMix`. `nominal` = Eingangsrate / Ausgangsrate.
    @inline(__always)
    private func read(_ n: Int, nominal: Double) {
        // Sollwert = kleinste sichere Reserve: ein Eingangs- plus ein Ausgangsblock und ein
        // Rand (gleiche Blockgrößen: Füllstand ≈ 1 Block). Bis v1.20.38 war der Sollwert
        // max(gemittelter Füllstand, Reserve) — lief der Ring beim Start voll (Eingang vor dem
        // Ausgang), blieb diese Verzögerung für immer (bis 170 ms; Stephan: „Latenz zu groß").
        // Knackser (Stephan, v1.20.39): mit knapper Reserve lief der Ring bei manchen Geräten leer,
        // und mit großen Eingangspaketen galt jeder Sägezahngipfel als „Stau" (Sprung je Paket).
        // Jetzt: Reserve = größtes Eingangspaket + größter Ausgangsaufruf + gelernter Zusatz;
        // Stau erst oberhalb Reserve + Eingangspaket + Spielraum.
        let inMax = inMaxBlockA.load(ordering: .relaxed)
        // Ausgangsaufruf in Eingangsframes (der Ring zählt Eingangsframes; R5-06: gemeinsame Einheit).
        let outMax = Int((Double(max(n, outMaxCall)) * nominal).rounded(.up))
        // Grundvorrat: das größere der beiden Pakete (v1.20.41; vorher die Summe — iMac-Diagnose:
        // 39 ms im Ring). Reicht er nicht, lernt `extra` dazu.
        // Höchstens so viel, wie der Ring neben einem Eingangsblock fasst — sonst wäre das Startgatter unerreichbar
        // (Codex R74-06: großer Ausgangsaufruf bei viel höherer Eingangsrate).
        let reserve = Double(min(max(inMax, outMax) + extra, max(0, capacityFrames - inMax - 64)))
        var fill = Double(ring.fill / 2)
        // Startgatter: erst lesen, wenn die Reserve tatsächlich im Ring liegt.
        if !primed {
            if fill > 0 { hadInput = true }
            guard fill >= reserve else {
                for f in 0..<n {                                // vom letzten Wert auf Stille
                    let g = f < Self.fadeFrames ? 1 - Float(f + 1) / Float(Self.fadeFrames) : 0
                    outMix[2 * f] = holdL * g; outMix[2 * f + 1] = holdR * g
                }
                holdL = 0; holdR = 0
                fillA.store(Int(fill), ordering: .relaxed)
                return
            }
            primed = true
            prevL = 0; prevR = 0; frac = 0
            fadeIn = Self.fadeFrames
        }
        // Beim Start und bei grobem Überschuss (Aussetzer einer Seite): einmal auf die Reserve
        // springen und kurz einblenden; feine Abweichungen regelt die Leserate ohne Sprung.
        if average < 0 || fill > reserve + Double(inMax) + max(Double(4 * outMax), 2048) {
            if fill > reserve {
                ring.skip(keepingFrames: Int(reserve))
                if average >= 0 { skipsA.wrappingIncrement(ordering: .relaxed) }
                fill = Double(ring.fill / 2)
                // Neuer Lesepunkt: Interpolation dort neu beginnen, vom letzten Ausgabewert überblenden.
                prevL = holdL; prevR = holdR; frac = 0
                fadeIn = Self.fadeFrames
                integral = 0
            }
            average = fill
        } else {
            average += (fill - average) * 0.02
        }
        blocks += 1
        if blocks >= Self.settleBlocks { target = reserve }
        var corr = 0.0
        if target >= 0 {
            let err = average - target
            let lim = Self.maxCorrection
            integral = min(lim, max(-lim, integral + err * Self.ki))
            corr = min(lim, max(-lim, err * Self.kp + integral))
        }
        let step = nominal * (1 + corr)
        let end = frac + Double(n) * step
        let c = min(Int(end), rawFrames - 2)
        monRaw[0] = prevL; monRaw[1] = prevR
        let available = ring.fill / 2
        ring.read(into: monRaw + 2, frameCount: c)
        if target >= 0, available < c || available > Self.maxDepth {
            slipsA.wrappingIncrement(ordering: .relaxed)
        }
        // Leergelaufen, nachdem der Eingang schon geliefert hat: Vorrat einen Schritt höher lernen.
        // Nicht vor dem ersten Eingang — der Ring ist dann leer, weil der Eingang noch anläuft
        // (iMac-Diagnose: 832 Frames fälschlich gelernt, ≈ 17 ms).
        if available > 0 { hadInput = true }
        let underrun = available < c
        if hadInput, underrun {
            if extra < Self.extraMax {
                extra = min(Self.extraMax, extra + Self.extraStep)
                extraA.store(extra, ordering: .relaxed)
            }
            underrunFramesA.wrappingIncrement(by: c - available, ordering: .relaxed)
            cleanBlocks = 0
        } else if extra > Self.extraStart {
            // Lange ohne Leerlauf: Zusatz schrittweise zurücknehmen (Störung war vorübergehend).
            cleanBlocks += 1
            if cleanBlocks >= Self.relaxBlocks {
                cleanBlocks = 0
                extra = max(Self.extraStart, extra - Self.extraStep)
                extraA.store(extra, ordering: .relaxed)
            }
        }
        for f in 0..<n {
            let pos = frac + Double(f) * step
            let i = min(Int(pos), c)
            let j = min(i + 1, c)
            let t = Float(pos - Double(i))
            outMix[2 * f]     = monRaw[2 * i] + (monRaw[2 * j] - monRaw[2 * i]) * t
            outMix[2 * f + 1] = monRaw[2 * i + 1] + (monRaw[2 * j + 1] - monRaw[2 * i + 1]) * t
        }
        if fadeIn > 0 {
            for f in 0..<n where fadeIn > 0 {
                let g = 1 - Float(fadeIn) / Float(Self.fadeFrames)
                outMix[2 * f] = holdL * (1 - g) + outMix[2 * f] * g
                outMix[2 * f + 1] = holdR * (1 - g) + outMix[2 * f + 1] * g
                fadeIn -= 1
            }
        }
        if underrun, hadInput {
            // Leergelaufen: die echten Frames enden bei `available`; danach vom letzten echten Wert
            // auf Stille blenden statt hart auf null, und neu füllen (Startgatter).
            let lastReal = max(0, Int(Double(available) / max(step, 1e-9)) - 1)
            let hl = outMix[2 * min(lastReal, n - 1)], hr = outMix[2 * min(lastReal, n - 1) + 1]
            for f in min(lastReal + 1, n)..<n {
                let k = f - lastReal
                let g = k < Self.fadeFrames ? 1 - Float(k) / Float(Self.fadeFrames) : 0
                outMix[2 * f] = hl * g; outMix[2 * f + 1] = hr * g
            }
            primed = false
        }
        if n > 0 { holdL = outMix[2 * (n - 1)]; holdR = outMix[2 * (n - 1) + 1] }
        frac = max(0, end - Double(c))
        if frac >= 1 { frac = 0 }
        prevL = monRaw[2 * c]; prevR = monRaw[2 * c + 1]
        corrA.store(Int(corr * 1e6), ordering: .relaxed)
        fillA.store(Int(average), ordering: .relaxed)
    }
}
