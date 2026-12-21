import Foundation
import Atomics
import Accelerate

// MARK: - Aufnahme auf die lineare Spur (Etappe 3b-2, ab v1.20.176; Nachprüfung 9b in v1.20.177)
//
// Der Eingangs-Render (`AudioInputEngine`) reicht jeden Block an `LinearInputHub`, der an jede Aufnahmeseite. Eine
// scharfe Spur schreibt, solange der Song läuft, ab der Lage im Stück in eine Datei (`AudioStreamWriter`, Ring →
// Platte). Vier Schreiber je Spur mit genau einem Zustand (`WriterState`): Main öffnet und hält mindestens zwei
// bereit, der Render übernimmt per Vergleich-und-Tausch und gibt beim Ende des Takes zurück. Jeder Take trägt
// Lage, Frames je Puls, Rate, Scharfschaltung und Folgenummer; Main schließt ihn in dieser Reihenfolge ab.
// Vertrag in ENGINEERING „Lineare Audiospur — Aufnahme“.

/// Zustand eines Schreibers. Übergänge: Main 0→1 (geöffnet), Render 1→2 (Take beginnt), Render 2→3 (Take
/// endet, im Ring gemeldet), Main 3→4 (Abschluss läuft) und 1→4 (unbenutzt schließen), Main 4→0.
enum WriterState: Int { case closed = 0, ready = 1, recording = 2, ended = 3, closing = 4 }

/// Ein abgeschlossener Take, wie der Render ihn meldet.
struct LinearTake: Equatable {
    var writer: Int
    /// Lage des ersten Frames im Stück (Frames bei `framesPerPulse`).
    var start: Int
    var framesPerPulse: Double
    var sampleRate: Double
    /// Scharfschaltung, unter der der Take entstand (Main ordnet sie einer Spur zu).
    var armGeneration: UInt64
    /// Folgenummer der Aufnahmeseite (Reihenfolge der Takes).
    var sequence: UInt64
    /// Kartenlauf (v1.20.313): Song-Puls des ersten Frames (ungerundet); −1 = kartenlos, Lage aus `start`/`framesPerPulse`.
    var startPulse: Double = -1
    var cycle: UInt64 = 0
    var transport: UInt64 = 0
    var atCycleStart = false
}

/// Abgeschlossene Takes (Eingangs-Render → Main). Ein Schreiber, ein Leser; höchstens vier Takes unterwegs.
final class LinearTakeRing {
    private let capacity = 16
    private let items: UnsafeMutablePointer<LinearTake>
    private let head = ManagedAtomic<Int>(0)
    private let tail = ManagedAtomic<Int>(0)

    init() {
        items = .allocate(capacity: capacity)
        items.initialize(repeating: LinearTake(writer: 0, start: 0, framesPerPulse: 0, sampleRate: 0,
                                               armGeneration: 0, sequence: 0), count: capacity)
    }
    deinit { items.deinitialize(count: capacity); items.deallocate() }

    /// Render. false = voll (kommt nicht vor: höchstens vier Schreiber).
    @discardableResult
    func push(_ t: LinearTake) -> Bool {
        let i = tail.load(ordering: .relaxed)
        guard i &- head.load(ordering: .acquiring) < capacity else { return false }
        items[i % capacity] = t
        tail.store(i &+ 1, ordering: .releasing)
        return true
    }

    /// Main.
    func pop() -> LinearTake? {
        let h = head.load(ordering: .relaxed)
        guard h != tail.load(ordering: .acquiring) else { return nil }
        let v = items[h % capacity]
        head.store(h &+ 1, ordering: .releasing)
        return v
    }
}

/// Wellenform des laufenden Takes für die Anzeige (v1.20.332). Der Eingangs-Render fasst je `bucketFrames` Frames
/// Spitze unten und oben zusammen, schreibt fertige Abschnitte in festen Speicher und gibt ihre Anzahl mit `.releasing`
/// frei; Main liest nur bis dahin. Ein neuer Take zählt `generation` vor und nach dem Zurücksetzen weiter (ungerade =
/// Umschalten läuft); Main verwirft eine Lesung, während der sich die Zählung änderte. Jeder Abschnitt ist ein atomares
/// Wort (beide Spitzen als Bitmuster, Codex R75-03): ein neuer Take, der dieselben Plätze überschreibt, während Main
/// noch kopiert, ist kein Datenrennen — die Lesung wird verworfen. Keine Sperre, keine Allokation.
final class LiveTakeWave {
    static let bucketFrames = 512
    static let capacity = 1 << 17                      // ≈ 23 min bei 48 kHz; danach wächst die Anzeige nicht weiter
    private typealias Cell = UnsafeAtomic<UInt64>
    private let cells: UnsafeMutablePointer<Cell.Storage>
    let generation = ManagedAtomic<UInt64>(0)
    let count = ManagedAtomic<Int>(0)
    let active = ManagedAtomic<Bool>(false)
    private let startPulseBits = ManagedAtomic<UInt64>(0)
    private let rateBits = ManagedAtomic<UInt64>(0)
    // nur Eingangs-Render
    private var accLo: Float = 0, accHi: Float = 0, accN = 0, written = 0

    init() {
        cells = .allocate(capacity: Self.capacity)
        cells.initialize(repeating: Cell.Storage(0), count: Self.capacity)
    }
    deinit { cells.deinitialize(count: Self.capacity); cells.deallocate() }

    /// Render: neuer Take ab Song-Puls `startPulse`.
    func begin(startPulse: Double, rate: Double) {
        generation.wrappingIncrement(ordering: .releasing)
        startPulseBits.store(startPulse.bitPattern, ordering: .relaxed)
        rateBits.store(rate.bitPattern, ordering: .relaxed)
        count.store(0, ordering: .relaxed)
        accLo = 0; accHi = 0; accN = 0; written = 0
        generation.wrappingIncrement(ordering: .releasing)
        active.store(true, ordering: .releasing)
    }

    /// Render: aufgenommene Frames (links, rechts) anhängen.
    func append(l: UnsafePointer<Float>, r: UnsafePointer<Float>, frames n: Int) {
        var i = 0
        while i < n, written < Self.capacity {
            let k = min(n - i, Self.bucketFrames - accN)
            var a: Float = 0, b: Float = 0, c: Float = 0, d: Float = 0
            vDSP_minv(l + i, 1, &a, vDSP_Length(k)); vDSP_maxv(l + i, 1, &b, vDSP_Length(k))
            vDSP_minv(r + i, 1, &c, vDSP_Length(k)); vDSP_maxv(r + i, 1, &d, vDSP_Length(k))
            accLo = min(accLo, a, c); accHi = max(accHi, b, d); accN += k; i += k
            if accN == Self.bucketFrames {
                Cell(at: cells + written).store(UInt64(accLo.bitPattern) << 32 | UInt64(accHi.bitPattern),
                                                ordering: .relaxed)
                written += 1
                count.store(written, ordering: .releasing)
                accLo = 0; accHi = 0; accN = 0
            }
        }
    }

    /// Render: Take zu Ende (die Region aus der Datei übernimmt die Anzeige).
    func end() { active.store(false, ordering: .releasing) }

    /// Main: Lage des Takes und neue Abschnitte ab `from` (nil = anderer Take als `seen`, alles neu).
    struct Reading { let generation: UInt64; let startPulse: Double; let rate: Double; let from: Int
                     let lo: [Float]; let hi: [Float] }
    func read(seen: UInt64, from known: Int) -> Reading? {
        guard active.load(ordering: .acquiring) else { return nil }
        let g1 = generation.load(ordering: .acquiring)
        guard g1 & 1 == 0 else { return nil }
        let start = Double(bitPattern: startPulseBits.load(ordering: .relaxed))
        let rate = Double(bitPattern: rateBits.load(ordering: .relaxed))
        let c = count.load(ordering: .acquiring)
        let from = g1 == seen ? min(known, c) : 0
        var l = [Float](), h = [Float]()
        l.reserveCapacity(c - from); h.reserveCapacity(c - from)
        for i in from..<c {
            let w = Cell(at: cells + i).load(ordering: .relaxed)
            l.append(Float(bitPattern: UInt32(truncatingIfNeeded: w >> 32)))
            h.append(Float(bitPattern: UInt32(truncatingIfNeeded: w)))
        }
        atomicMemoryFence(ordering: .acquiring)
        guard generation.load(ordering: .relaxed) == g1 else { return nil }
        return Reading(generation: g1, startPulse: start, rate: rate, from: from, lo: l, hi: h)
    }
}

/// Mithören und Gate am Eingang einer linearen Spur (v1.20.321), je Kanalplatz eines; lebt so lange wie der Controller,
/// über Ratenwechsel hinweg. Die Aufnahmeseite schreibt den gewählten Eingang (nach dem Gate) in `stream`, die
/// Wiedergabequelle des Platzes liest ihn und mischt ihn vor den Effekten in den Kanal — derselbe Baustein wie beim
/// Loop-Kanal (`MonitorStream`). `gate` ist das Gate am Eingang (vor Mithören und Aufnahme).
final class LinearInputMonitor {
    static let maxFrames = 8192
    let stream = MonitorStream(maxFrames: LinearInputMonitor.maxFrames)
    /// Main: Mithören ein (Freigabe mit `.releasing` nach dem Vorberühren, Lesen mit `.acquiring`, Codex R74-01).
    let enabled = ManagedAtomic<Bool>(false)
    let gate = GateControl()
    /// Main zählt bei jeder neuen Belegung und jedem Einschalten weiter (Codex R74-03). Die Aufnahmeseite quittiert eine
    /// neue Zählung zu Beginn eines Blocks (`ack`, danach schreibt sie nur noch für sie); die Quelle leert den Ring erst
    /// nach der Quittung — alles davor Geschriebene stammt aus der alten Belegung und fällt weg.
    let epoch = ManagedAtomic<UInt64>(0)
    let ack = ManagedAtomic<UInt64>(0)

    /// Main: neue Belegung bzw. Mithören neu eingeschaltet.
    func renew() { epoch.wrappingIncrement(ordering: .releasing) }
}

/// Aufnahmeseite einer linearen Spur (je Kanalplatz; entsteht beim ersten Scharfschalten bzw. Mithören und lebt so
/// lange wie der Controller, über Ratenwechsel hinweg).
final class LinearRecorder {
    static let writerCount = 4
    let writers = (0..<LinearRecorder.writerCount).map { _ in AudioStreamWriter() }
    let state = (0..<LinearRecorder.writerCount).map { _ in ManagedAtomic<Int>(WriterState.closed.rawValue) }
    /// Je Schreiber: Scharfschaltung und Rate, für die Main ihn geöffnet hat (vor `ready` gesetzt). Der Render
    /// übernimmt nur eine Öffnung seiner eigenen Scharfschaltung und Rate (Codex R9d-01).
    let openGeneration = (0..<LinearRecorder.writerCount).map { _ in ManagedAtomic<UInt64>(0) }
    let openRate = (0..<LinearRecorder.writerCount).map { _ in ManagedAtomic<UInt64>(0) }
    /// Je Schreiber die Eingangswahl der Öffnung: (Kanal 0-basiert) << 1 | Stereo. Der Take nimmt genau diesen
    /// Eingang auf — dieselbe Übergabe wie Scharfschaltung und Rate (Codex R9e-02).
    let openInput = (0..<LinearRecorder.writerCount).map { _ in ManagedAtomic<Int>(0) }
    /// Main publiziert Bereich und Punch-Schalter gemeinsam.
    let punch = ManagedAtomic<UInt64>(0)
    private var previousAnchor: UInt64 = 0
    private var previousRange: UInt64 = 0
    /// Scharfschaltung (0 = nicht scharf). Main zählt bei jedem Scharfschalten weiter.
    let armed = ManagedAtomic<UInt64>(0)
    /// Frames aus einem Kartenlauf ohne passende Karte (Codex 46, R47-06; seit v1.20.313 nimmt die Aufnahme mit Karte
    /// auf): die Fassung hängt am Taktanker-Fenster selbst (`Window.mapVersion`), nicht an Main-Zustand. Aufgenommen
    /// wird nur, wenn `mapView` genau diese Fassung in der Rate des Ausgangs trägt; sonst still und hier gezählt.
    let droppedMap = ManagedAtomic<Int>(0)
    /// Karte der laufenden Sitzung (Main legt sie mit den Wiedergabekarten ab; nil = Aufnahme im Kartenlauf gesperrt).
    private let mapView: LinearMapView?
    /// Ausgangslatenz in Host-Ticks (Main); die Eingangslatenz liefert der Eingangs-Render je Block.
    let outputLatencyTicks = ManagedAtomic<Int>(0)
    /// Abtastrate des Ausgangs (Bitmuster); weicht der Eingang ab, nimmt die Spur nicht auf.
    let rate = ManagedAtomic<UInt64>(0)
    /// Tempo und Frames je Puls, zusammen gelesen (wie bei der Wiedergabe, Main).
    let tempo = TempoStamp()
    let takes = LinearTakeRing()
    /// Wellenform des laufenden Takes (v1.20.332).
    let live = LiveTakeWave()
    // Verworfene Eingangsframes je Ursache (nur während scharf und Song läuft).
    let droppedNoWriter = ManagedAtomic<Int>(0)
    let droppedInput = ManagedAtomic<Int>(0)      // Rate oder Eingang passt nicht
    let droppedTempo = ManagedAtomic<Int>(0)      // Tempowechsel, bis Main nachführt
    let droppedUnstable = ManagedAtomic<Int>(0)   // Sitzungswechsel im Gange
    let slipFrames = ManagedAtomic<Int>(0)
    /// Render nimmt gerade auf (für Main/Tests: −1 = nein).
    let current = ManagedAtomic<Int>(-1)
    /// Eingangswahl, die Main jetzt will (vor dem Zurücknehmen alter Öffnungen gesetzt): der Render übernimmt
    /// nur eine Öffnung mit genau dieser Wahl (R9f-08).
    let inputWanted = ManagedAtomic<Int>(0)
    let droppedNoTime = ManagedAtomic<Int>(0)     // Block ohne Zeitstempel während scharf
    /// Eingangsblöcke bisher (Main erkennt daran einen stehengebliebenen Eingang, R9e-07).
    let blocks = ManagedAtomic<UInt64>(0)
    /// Spitze des gewählten Eingangs seit dem letzten Abholen (Bitmuster, v1.20.317): Pegelanzeige im Spurkopf.
    private let inputPeakBits = ManagedAtomic<UInt32>(0)
    /// Folgenummern aller Aufnahmeseiten des Controllers (eine Folge über Platzwechsel hinweg, R9e-01).
    private let sequenceSource: ManagedAtomic<UInt64>
    private let barClock: BarClock

    // nur Eingangs-Render
    private var writer = -1
    private var next = Int.min
    private var take = LinearTake(writer: 0, start: 0, framesPerPulse: 0, sampleRate: 0, armGeneration: 0, sequence: 0)
    private var session: UInt64 = 0
    private var clockSession: UInt64 = 0
    private var takeTicks = 0
    private var takeMap: UInt64 = 0
    private var inL = 0, inR = 0
    private let scratch: UnsafeMutablePointer<Float>
    private static let scratchFrames = 8
    /// Mithören und Gate am Eingang (v1.20.321); nil in Tests ohne Mithören.
    let monitor: LinearInputMonitor?
    // Eingang nach dem Gate (nur Eingangs-Render): Kanäle, aus denen er stammt (−1 = dieser Block keiner).
    private var gate = GateDSP()
    private let gatedL: UnsafeMutablePointer<Float>
    private let gatedR: UnsafeMutablePointer<Float>
    private var gatedFrom = (l: -1, r: -1)
    private var seenEpoch: UInt64 = 0

    init(barClock: BarClock, sequence: ManagedAtomic<UInt64> = ManagedAtomic<UInt64>(0), mapView: LinearMapView? = nil,
         monitor: LinearInputMonitor? = nil) {
        self.barClock = barClock
        self.mapView = mapView
        self.monitor = monitor
        sequenceSource = sequence
        scratch = .allocate(capacity: 2 * Self.scratchFrames)
        scratch.initialize(repeating: 0, count: 2 * Self.scratchFrames)
        let g = monitor == nil ? 1 : LinearInputMonitor.maxFrames
        gatedL = .allocate(capacity: g); gatedL.initialize(repeating: 0, count: g)
        gatedR = .allocate(capacity: g); gatedR.initialize(repeating: 0, count: g)
    }
    deinit { scratch.deallocate(); gatedL.deallocate(); gatedR.deallocate() }

    /// Eingangs-Render: gewählten Eingang (Main-Wahl `inputWanted`) durch das Gate am Eingang führen und, wenn
    /// mitgehört wird, in den Mithörring schreiben. Liefert, ob die Aufnahme den Block nach dem Gate nehmen soll
    /// (Gate am Eingang an); die Kanäle stehen in `gatedFrom`. Blöcke über `LinearInputMonitor.maxFrames` gehen ungegated
    /// und ungehört durch (kommt bei Gerätepuffern bis 4096 nicht vor).
    private func prepareInput(_ m: LinearInputMonitor, monitoring: Bool, sampleRate: Double,
                              channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>, channelCount: Int,
                              frames n: Int) -> Bool {
        gatedFrom = (-1, -1)
        // Neue Belegung oder neu eingeschaltet: Gate von vorn, Quittung vor dem ersten Schreiben (R74-03).
        let e = m.epoch.load(ordering: .acquiring)
        if e != seenEpoch { seenEpoch = e; gate.reset(); m.ack.store(e, ordering: .releasing) }
        // Kanäle: während eines Takes dessen Eingang (das Gate wirkt auf das Aufgenommene, R74-02), sonst die Wahl von Main.
        let ch: Int, wantStereo: Bool
        if writer >= 0 { ch = inL; wantStereo = inR != inL } else {
            let cfg = inputWanted.load(ordering: .relaxed)
            ch = cfg >> 1; wantStereo = cfg & 1 == 1
        }
        guard n <= LinearInputMonitor.maxFrames, ch >= 0, ch < channelCount, let src = channels[ch] else { return false }
        gatedL.update(from: src, count: n)
        let stereo = wantStereo && ch + 1 < channelCount && channels[ch + 1] != nil
        if stereo { gatedR.update(from: channels[ch + 1]!, count: n) }
        let v = m.gate.values()
        gate.process(gatedL, stereo ? gatedR : gatedL, frames: n, sampleRate: sampleRate, v)
        if !stereo { gatedR.update(from: gatedL, count: n) }
        gatedFrom = (ch, stereo ? ch + 1 : ch)
        if monitoring {
            m.stream.noteInputBlock(frames: n, sampleRate: sampleRate)
            m.stream.write(l: gatedL, r: gatedR, frames: n)
        }
        return v.enabled
    }

    /// Eingangs-Render: Spitze des gewählten Eingangs (Main-Wahl `inputWanted`) halten, bis die Anzeige sie abholt.
    private func meterInput(_ channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>, channelCount: Int, frames n: Int) {
        let cfg = inputWanted.load(ordering: .relaxed)
        let ch = cfg >> 1, st = cfg & 1 == 1
        var peak: Float = 0
        for c in ch...(st ? ch + 1 : ch) where c >= 0 && c < channelCount {     // ohne Array: keine Allokation
            guard let p = channels[c] else { continue }
            var m: Float = 0
            vDSP_maxmgv(p, 1, &m, vDSP_Length(n))
            peak = max(peak, m)
        }
        if peak > Float(bitPattern: inputPeakBits.load(ordering: .relaxed)) {
            inputPeakBits.store(peak.bitPattern, ordering: .relaxed)
        }
    }

    /// Eingangs-Render: Block `channels` (je Kanal ein Puffer) zur geglätteten Host-Zeit `host`, `tpf` Ticks je
    /// Frame, Eingangslatenz `inputLatencyTicks` (vom Gerät dieser Eingangs-Engine), `discontinuity`: die
    /// Geräteuhr setzt neu an (ein laufender Take endet).
    func consume(host: UInt64, frames n: Int, tpf: Double, sampleRate: Double, inputLatencyTicks: Int = 0,
                 discontinuity: Bool = false,
                 channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>, channelCount: Int) {
        blocks.wrappingIncrement(ordering: .relaxed)
        let gen = armed.load(ordering: .acquiring)
        if writer >= 0, gen != take.armGeneration || discontinuity { end() }
        let monitoring = monitor?.enabled.load(ordering: .acquiring) ?? false
        guard gen != 0 || monitoring else { return }
        meterInput(channels, channelCount: channelCount, frames: n)
        // Gate am Eingang und Mithören (v1.20.321): die Aufnahme nimmt dann den Eingang nach dem Gate.
        var gated = false
        if let m = monitor {
            gated = prepareInput(m, monitoring: monitoring, sampleRate: sampleRate, channels: channels,
                                 channelCount: channelCount, frames: n)
        }
        guard gen != 0 else { return }
        let lat = UInt64(max(0, inputLatencyTicks &+ outputLatencyTicks.load(ordering: .relaxed)))
        let h0 = host > lat ? host - lat : 0
        let w = barClock.window()
        if w.mapped, mapView == nil {
            // Kartenlauf ohne Karte: ein offener Take endet mit seinen bis hierher geschriebenen Frames.
            if writer >= 0 { end() }
            droppedMap.wrappingIncrement(by: n, ordering: .relaxed)
            return
        }
        guard h0 != 0, tpf > 0 else {
            if writer >= 0 { end() }
            droppedNoTime.wrappingIncrement(by: n, ordering: .relaxed)       // ohne Zeit oder vor der Latenz
            return
        }
        guard !w.unstable else {
            if writer >= 0 { end() }
            droppedUnstable.wrappingIncrement(by: n, ordering: .relaxed)
            return
        }
        let window = LinearPunch(bits: punch.load(ordering: .acquiring))
        let want = Double(bitPattern: rate.load(ordering: .relaxed))
        let (pt, fpp) = tempo.read() ?? (0, 0)
        var done = 0
        while done < n {
            let (seg, a) = w.segment(h0: h0, tpf: tpf, from: done, count: n)
            let len = seg - done
            let h = h0 &+ UInt64(Double(done) * tpf)
            // Kein Song an dieser Stelle (vor dem Start, nach dem Stopp, Pattern-Modus): nichts aufzunehmen.
            guard a.isValid, a.songPulse >= 0, a.pulseTicks > 0 else { if writer >= 0 { end() }; done = seg; continue }
            let inside = window.inside(a.songPulse)
            let entry = inside && a.songPulse == window.lower && previousAnchor != a.host
            previousAnchor = a.host
            if writer >= 0, entry || previousRange != window.bits { end() }
            previousRange = window.bits
            guard window.allows(a.songPulse) else {
                if writer >= 0 { end() }
                done = seg
                continue
            }
            // Lage im Stück in Frames. Kartenlos: Pulse mal Frames je Puls des Tempostempels. Kartenlauf (v1.20.313):
            // Kartenframe des Ankerpulses plus der Anteil im Takt mit den Frames je Puls dieses Takts — dieselbe Lage,
            // auf die die Wiedergabe eine Region über ihren Startpuls legt. Tempowechsel liegen auf Taktanfängen, also
            // auf Ankern; ein Take läuft über sie hinweg weiter.
            let ideal: Double
            var pulseAt = -1.0
            if w.mapped {
                guard let mv = mapView, let m0 = mv.frame(atPulse: a.songPulse), let m1 = mv.frame(atPulse: a.songPulse + 1),
                      m0.version == w.mapVersion, m1.version == w.mapVersion, abs(m0.rate - want) < 0.5 else {
                    if writer >= 0 { end() }
                    droppedMap.wrappingIncrement(by: len, ordering: .relaxed); done = seg; continue
                }
                let p = Double(h &- a.host) / Double(a.pulseTicks)
                ideal = m0.frame + p * (m1.frame - m0.frame)
                pulseAt = Double(a.songPulse) + p
            } else {
                guard fpp > 0, LinearSource.sameTempo(a.pulseTicks, pt) else {
                    if writer >= 0 { end() }
                    droppedTempo.wrappingIncrement(by: len, ordering: .relaxed); done = seg; continue
                }
                ideal = (Double(a.songPulse) + Double(h &- a.host) / Double(a.pulseTicks)) * fpp
            }
            if writer >= 0, w.session != clockSession || w.mapVersion != takeMap
                || (!w.mapped && (pt != takeTicks || fpp != take.framesPerPulse))
                || abs(ideal - Double(next)) > LinearSource.jumpThreshold {
                end()                                       // Sprung, neue Transportsitzung, Karte oder neues Tempo
            }
            var from = done
            if writer < 0 {
                guard abs(want - sampleRate) < 0.5 else {
                    droppedInput.wrappingIncrement(by: len, ordering: .relaxed); done = seg; continue
                }
                var got = -1, badInput = false, ch = 0, st = false
                for i in 0..<Self.writerCount {
                    guard state[i].compareExchange(expected: WriterState.ready.rawValue, desired: WriterState.recording.rawValue,
                                                   ordering: .acquiringAndReleasing).exchanged else { continue }
                    // Nur eine Öffnung dieser Scharfschaltung und Rate, und die Scharfschaltung gilt noch (R9d-01);
                    // der Eingang ist der dieser Öffnung (R9e-02).
                    let cfg = openInput[i].load(ordering: .acquiring)
                    if openGeneration[i].load(ordering: .acquiring) == gen,
                       openRate[i].load(ordering: .acquiring) == want.bitPattern,
                       cfg == inputWanted.load(ordering: .acquiring),
                       armed.load(ordering: .acquiring) == gen {
                        ch = cfg >> 1; st = cfg & 1 == 1
                        if ch >= 0, ch < channelCount, !st || ch + 1 < channelCount { got = i; break }
                        badInput = true
                    }
                    state[i].store(WriterState.ready.rawValue, ordering: .releasing)      // zurück, unberührt
                }
                guard got >= 0 else {
                    (badInput ? droppedInput : droppedNoWriter).wrappingIncrement(by: len, ordering: .relaxed)
                    done = seg; continue
                }
                writer = got
                current.store(got, ordering: .relaxed)
                session = writers[got].currentSession
                clockSession = w.session
                takeTicks = pt
                takeMap = w.mapVersion
                inL = ch; inR = st ? ch + 1 : ch
                next = Int(ideal.rounded())
                let seq = sequenceSource.wrappingIncrementThenLoad(ordering: .relaxed)
                take = LinearTake(writer: got, start: next, framesPerPulse: w.mapped ? 0 : fpp, sampleRate: want,
                                  armGeneration: gen, sequence: seq, startPulse: w.mapped ? pulseAt : -1)
                // Round only the first sample straddling a cycle anchor, never a later arm or dropout.
                if inside {
                    take.cycle = window.bits
                    take.transport = w.session
                    take.atCycleStart = entry && Double(h &- a.host) < tpf
                    if take.atCycleStart { take.startPulse = Double(a.songPulse) }
                }
                live.begin(startPulse: w.mapped ? pulseAt : Double(next) / fpp, rate: want)
            } else {
                // Gleichlauf zur Hostuhr wie bei der Wiedergabe: höchstens `slipLimit` Frames je Teilblock.
                let e = ideal - Double(next)
                let k = min(LinearSource.slipLimit(len), Self.scratchFrames, Int(abs(e).rounded(.down)) - 1)
                if k > 0, e > 0 {
                    // Lage läuft voraus: Frames verdoppeln.
                    guard let (lp, rp) = source(gated, channels) else { end(); done = seg; continue }
                    for i in 0..<k { scratch[i] = lp[done]; scratch[Self.scratchFrames + i] = rp[done] }
                    writers[writer].push(l: scratch, r: scratch + Self.scratchFrames, frames: k, session: session)
                    live.append(l: scratch, r: scratch + Self.scratchFrames, frames: k)
                    next += k; slipFrames.wrappingIncrement(by: k, ordering: .relaxed)
                } else if k > 0, len > k {
                    from += k; slipFrames.wrappingIncrement(by: k, ordering: .relaxed)    // hinterher: überspringen
                }
            }
            guard inL < channelCount, inR < channelCount, let (lp, rp) = source(gated, channels) else {
                end(); droppedInput.wrappingIncrement(by: len, ordering: .relaxed); done = seg; continue
            }
            writers[writer].push(l: lp + from, r: rp + from, frames: seg - from, session: session)
            live.append(l: lp + from, r: rp + from, frames: seg - from)
            next += seg - from
            done = seg
        }
    }

    /// Eingang des laufenden Takes: nach dem Gate, wenn es aus genau diesen Kanälen stammt, sonst der Geräteeingang.
    @inline(__always)
    private func source(_ gated: Bool, _ channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>)
        -> (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>)? {
        if gated, gatedFrom.l == inL, gatedFrom.r == inR { return (gatedL, gatedR) }
        guard let lp = channels[inL], let rp = channels[inR] else { return nil }
        return (lp, rp)
    }

    /// Main, nur wenn kein Eingangsblock mehr läuft (Eingang gestoppt oder gescheitert): offenen Take melden.
    func endWhileInputStopped() { end() }

    /// Render: Take beenden und an Main melden.
    private func end() {
        guard writer >= 0 else { return }
        state[writer].store(WriterState.ended.rawValue, ordering: .releasing)
        takes.push(take)
        live.end()
        current.store(-1, ordering: .relaxed)
        writer = -1
        next = Int.min
    }
}

/// Alle Aufnahmeseiten, wie der Eingangs-Render sie sieht (feste Plätze, keine Speicheranforderung). Ein Platz
/// trägt das Bitmuster eines nicht gehaltenen Verweises; eine eingetragene Aufnahmeseite lebt so lange wie der
/// Controller und wird nie ersetzt.
final class LinearInputHub {
    let count: Int
    private let slots: [ManagedAtomic<UInt>]

    init(count: Int) {
        self.count = count
        slots = (0..<count).map { _ in ManagedAtomic<UInt>(0) }
    }

    /// Main: Aufnahmeseite für Platz `slot` eintragen (einmal je Platz).
    func install(_ r: LinearRecorder, slot: Int) {
        guard (0..<count).contains(slot), slots[slot].load(ordering: .relaxed) == 0 else { return }
        slots[slot].store(UInt(bitPattern: Unmanaged.passUnretained(r).toOpaque()), ordering: .releasing)
    }

    /// Eingangs-Render.
    func consume(host: UInt64, frames n: Int, tpf: Double, sampleRate: Double, inputLatencyTicks: Int,
                 discontinuity: Bool, channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>, channelCount: Int) {
        for i in 0..<count {
            let bits = slots[i].load(ordering: .acquiring)
            guard bits != 0, let p = UnsafeRawPointer(bitPattern: bits) else { continue }
            Unmanaged<LinearRecorder>.fromOpaque(p)._withUnsafeGuaranteedRef {
                $0.consume(host: host, frames: n, tpf: tpf, sampleRate: sampleRate, inputLatencyTicks: inputLatencyTicks,
                           discontinuity: discontinuity, channels: channels, channelCount: channelCount)
            }
        }
    }
}

extension LinearRecorder: InputPeakSource {
    /// Main: Spitze seit dem letzten Abholen (v1.20.317).
    func takeInputPeak() -> Float { Float(bitPattern: inputPeakBits.exchange(0, ordering: .relaxed)) }
}
