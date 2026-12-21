import Foundation
import SwiftUI
import Combine
import Atomics

// MARK: - Lineare Audiospur, Anbindung (Etappe 3b, ab v1.20.175)
//
// Verbindet `AudioStreamTrack` (Vorladen in Paketen) mit dem Rack: je Kanalplatz eine Wiedergabequelle,
// ein Lese-Thread für alle Spuren, Regionen in Frames des Stücks, Sprungziele aus Startposition, Cycle und
// Song-Schleife. Vertrag in ENGINEERING „Lineare Audiospur — Anbindung“.

/// Zeitstrahl, den die linearen Spuren brauchen (Main → Controller). Pulse sind Song-Pulse (96 je Ganze).
struct LinearTimeline: Equatable {
    var bpm: Double
    /// Tempokarte der laufenden Sitzung (Etappe 8a Schritt 3); nil = ein Tempo (`bpm`), bisheriger Pfad.
    var map: TempoMap? = nil
    /// Startposition im Stillstand bzw. Ziel des letzten Positionierens.
    var startPulse: Int
    var cycle: Range<Int>?
    var songLoops: Bool
    var totalPulses: Int
    var punch = LinearPunch(bits: 0)
}

/// Tempo der Fassung (Host-Ticks je Puls, dieselbe Rechnung wie der Takt-Thread) und Frames je Puls als ein Paar
/// (Seqlock; Main schreibt, Echtzeit liest). Nie ein Tempo mit den Frames eines anderen (Codex R9d-05).
final class TempoStamp {
    private let version = ManagedAtomic<UInt64>(0)
    private let pulseTicks = ManagedAtomic<Int>(0)
    private let fppBits = ManagedAtomic<UInt64>(0)

    /// Main.
    func set(pulseTicks pt: Int, framesPerPulse fpp: Double) {
        version.wrappingIncrement(ordering: .acquiringAndReleasing)          // ungerade: Schreiben läuft
        pulseTicks.store(pt, ordering: .relaxed)
        fppBits.store(fpp.bitPattern, ordering: .relaxed)
        version.wrappingIncrement(ordering: .releasing)
    }

    /// Zahl der Schreibvorgänge (Diagnose, Tests).
    var writes: UInt64 { version.load(ordering: .relaxed) / 2 }

    /// Echtzeit, wartefrei: nil, wenn gerade geschrieben wird (der Aufrufer bleibt diesen Block still).
    @inline(__always) func read() -> (pulseTicks: Int, framesPerPulse: Double)? {
        for _ in 0..<3 {
            let v1 = version.load(ordering: .acquiring)
            guard v1 & 1 == 0 else { continue }
            let pt = pulseTicks.load(ordering: .relaxed), f = fppBits.load(ordering: .relaxed)
            atomicMemoryFence(ordering: .acquiring)
            if version.load(ordering: .relaxed) == v1 { return (pt, Double(bitPattern: f)) }
        }
        return nil
    }
}

/// Wiedergabeseite einer linearen Spur (Echtzeit). Lebt, solange der Controller lebt (je Kanalplatz und
/// Abtastrate eine; nach einem Ratenwechsel im Ruhestand), damit ein Quellknoten nie ein freigegebenes
/// Objekt erreicht.
final class LinearSource {
    let track: AudioStreamTrack
    private let barClock: BarClock
    /// Belegung des Platzes (jede Neubelegung zählt weiter): die Wiedergabe beginnt dann neu.
    let occupancy = ManagedAtomic<UInt64>(0)
    /// Vorgezogene Host-Zeit (Latenz der Kette hinter der Quelle), wie beim Loop-Kern.
    let outputAdvance = ManagedAtomic<UInt64>(0)
    /// Abweichungen der Lage von der Hostuhr ab hier: Sprung statt Gleichlauf (Frames).
    static let jumpThreshold = 256.0
    /// Ausgeglichene Frames (Diagnose: Gleichlauf zur Hostuhr).
    let slipFrames = ManagedAtomic<Int>(0)
    /// Tempo der Fassung und Frames je Puls (von Main mit derselben Rechnung wie die Regionen; nicht aus den
    /// gerundeten `pulseTicks`, deren Rundung über das Stück auf viele Frames wüchse). Die Karten tragen dasselbe
    /// Tempo; der Baustein übernimmt nur Karten dieses Tempos (Codex R9b-04, R9d-05).
    let tempo = TempoStamp()
    /// Frames ohne Klang, weil das Tempo im Anker nicht zur Fassung der Regionen passt (Tempowechsel im Lauf).
    let tempoFrames = ManagedAtomic<Int>(0)
    /// Frames ohne Zeitstempel des Geräts bei laufendem Transport (still, gezählt; R9g-08).
    let noTimeFrames = ManagedAtomic<Int>(0)

    // nur Wiedergabe
    private var next = Int.min
    private var seenOccupancy: UInt64 = 0
    private var playedTicks = 0
    private var playedFpp = 0.0
    private var seenSession: UInt64 = .max
    /// Sitzung des Vorlade-Bausteins: neu bei jeder Belegung, Transportsitzung und Tempofassung — der Baustein
    /// setzt dann immer mit einem Sprung neu an und spielt nichts aus einer älteren Fassung weiter (R9f-03).
    private var streamSession: UInt64 = 1

    // Kartenpfad (Etappe 8a Schritt 3, Codex 46): Lage aus den Song-Puls-Belegen des Ticks und der Karte der Sitzung.
    /// Karte der Sitzung samt Geräte-Rate (Main legt sie vor dem ersten Tick ab); Fassung 0 = bisheriger Pfad.
    let mapView = LinearMapView()
    private let pulses: SongPulseRing?
    private let endEdge: ManagedAtomic<DoubleWord>?
    private let transport: ManagedAtomic<UInt64>?
    private let history: SessionEndHistory?
    private let tickEnd: ManagedAtomic<DoubleWord>?
    private let wonStop: ManagedAtomic<DoubleWord>?
    /// Frames ohne bestätigten Beleg (Lücke, fehlender Folgebeleg, Pulsende ohne Nachfolger) im Kartenlauf (still).
    let unconfirmedFrames = ManagedAtomic<Int>(0)
    /// Frames ohne Basisbeleg, weil die Vorgeschichte überschrieben ist (still; R48-05 getrennt von der Suchgrenze).
    let noBaseFrames = ManagedAtomic<Int>(0)
    /// Frames ohne Basisbeleg, weil die Suchgrenze `maxScan` erreicht ist (still).
    let scanLimitFrames = ManagedAtomic<Int>(0)
    /// Frames, deren Kartenansicht beim Umrechnen eine andere Fassung zeigte (still, gezählt).
    let mapMissFrames = ManagedAtomic<Int>(0)
    /// Frames, während die Karte gerade neu abgelegt wird — bei der Pfadwahl oder beim Umrechnen (still, R47-05/R48-05).
    let mapBusyFrames = ManagedAtomic<Int>(0)
    /// Frames, die nach dem Mischen hinter einer inzwischen gewonnenen Stoppkante lagen und vor der Übergabe gelöscht
    /// wurden (R48-04, Diagnose).
    let stopCutFrames = ManagedAtomic<Int>(0)
    // Folgenkennung des zuletzt gespielten Belegs (R47-02, R48-01): stetig = gleiche Sitzung, Fassung und
    // Sprungzählung, Song-Puls + 1 (Ringfolge zählt nicht: alte Vorlaufbelege können dazwischen stehen).
    private var lastSeq: UInt64 = 0
    private var lastPulse = Int.min
    private var lastSession: UInt32 = .max
    private var lastJump: UInt32 = 0
    private var lastMap: UInt64 = 0
    /// Gleichlauf-Guthaben in Frames (R47-07): 1 Frame je 1024 gespielte, unabhängig von der Teilblockgröße.
    private var slipCredit = 0.0
    private let window: UnsafeMutablePointer<SongPulseRecord>
    /// Eigener Mischpuffer (R48-04): erst nach der letzten Prüfung der Stoppkante auf die gemeinsame Summe.
    private let mixL: UnsafeMutablePointer<Float>, mixR: UnsafeMutablePointer<Float>
    static let mixFrames = 4096
    /// Der Gerätecallback des Racks spielt diese Quelle (Standard). Der Prüfstand schaltet ihn ab und treibt die Quelle
    /// mit einer künstlichen Geräteuhr selbst — nie zwei Aufrufer zugleich.
    let deviceEnabled = ManagedAtomic<Bool>(true)
    /// Mithören des Eingangs (v1.20.321): je Platz ein Baustein, den auch die Aufnahmeseite dieses Platzes kennt.
    let monitor: LinearInputMonitor?
    private let monitorRate: Double
    private let monL: UnsafeMutablePointer<Float>, monR: UnsafeMutablePointer<Float>
    private var monEpoch: UInt64 = 0
    /// Neue Zählung gesehen, Quittung der Aufnahmeseite steht noch aus: still.
    private var monAwaitAck = false
    /// Unbestätigte Bereiche eines Stücks, erst nach dem letzten Schnitt gezählt (R49-05). Höchstens einer je Beleg des
    /// Durchgangs plus einer davor (R50-03): kein Überlauf.
    private let unconfRanges: UnsafeMutablePointer<(Int, Int)>
    static let maxRanges = LinearSource.maxScan + 2
    #if DEBUG
    var _afterMix: (() -> Void)?
    /// Tests (R51-01): läuft einmal unmittelbar vor dem Lesen des Endes.
    var _edgeProbe: (() -> Void)?
    /// Tests (R54-01): läuft einmal zwischen dem ersten Lesen des Transportworts und dem Lesen des Tickendes.
    var _ledgerProbe: (() -> Void)?
    /// Tests (R55-02): läuft einmal nach dem Lesen des Tickendes, vor dem zweiten Transportlesen.
    var _tickReadProbe: (() -> Void)?
    #endif

    init(config: AudioStreamConfig, barClock: BarClock, files: AudioStreamFiles = AudioStreamFiles(),
         pulses: SongPulseRing? = nil, endEdge: ManagedAtomic<DoubleWord>? = nil, transport: ManagedAtomic<UInt64>? = nil,
         history: SessionEndHistory? = nil, tickEnd: ManagedAtomic<DoubleWord>? = nil,
         wonStop: ManagedAtomic<DoubleWord>? = nil, monitor: LinearInputMonitor? = nil) {
        track = AudioStreamTrack(config: config, files: files)
        self.monitor = monitor
        monitorRate = config.sampleRate
        let mf = monitor == nil ? 1 : LinearInputMonitor.maxFrames
        monL = .allocate(capacity: mf); monL.initialize(repeating: 0, count: mf)
        monR = .allocate(capacity: mf); monR.initialize(repeating: 0, count: mf)
        self.barClock = barClock
        self.pulses = pulses
        self.endEdge = endEdge
        self.transport = transport
        self.history = history
        self.tickEnd = tickEnd
        self.wonStop = wonStop
        unconfRanges = .allocate(capacity: Self.maxRanges)
        unconfRanges.initialize(repeating: (0, 0), count: Self.maxRanges)
        window = .allocate(capacity: Self.maxScan)
        window.initialize(repeating: SongPulseRecord(seq: 0, session: 0, map: 0, host: 0, songPulse: 0, pulseTicks: 0,
                                                     kind: .pulse, jump: 0), count: Self.maxScan)
        mixL = .allocate(capacity: Self.mixFrames); mixR = .allocate(capacity: Self.mixFrames)
        mixL.initialize(repeating: 0, count: Self.mixFrames); mixR.initialize(repeating: 0, count: Self.mixFrames)
    }
    deinit {
        window.deinitialize(count: Self.maxScan); window.deallocate()
        mixL.deallocate(); mixR.deallocate(); monL.deallocate(); monR.deallocate()
        unconfRanges.deinitialize(count: Self.maxRanges); unconfRanges.deallocate()
    }

    /// Mithören (v1.20.321): Eingang aus dem Ring des Platzes auf den Klang addieren, unabhängig von Transport und
    /// Regionen. Neue Zählung (Belegung, Einschalten): still, bis die Aufnahmeseite quittiert hat, dann Ring und Regelung
    /// neu (R74-03). Aus: Regelung ruht (Startgatter beim nächsten Einschalten).
    private func mixMonitor(_ m: LinearInputMonitor, frames n: Int,
                            l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>) {
        let e = m.epoch.load(ordering: .acquiring)
        if e != monEpoch { monEpoch = e; monAwaitAck = true }
        if monAwaitAck {
            guard m.ack.load(ordering: .acquiring) == e else { m.stream.idle(); return }
            monAwaitAck = false
            m.stream.reset()
        }
        guard m.enabled.load(ordering: .acquiring) else { m.stream.idle(); return }
        m.stream.noteOutputCall(frames: n)
        var k = 0
        while k < n {
            let c = min(LinearInputMonitor.maxFrames, n - k)
            m.stream.render(frames: c, outputRate: monitorRate, l: monL, r: monR)
            if r == l {
                for f in 0..<c { l[k + f] += 0.5 * (monL[f] + monR[f]) }
            } else {
                for f in 0..<c { l[k + f] += monL[f]; r[k + f] += monR[f] }
            }
            k += c
        }
    }

    /// Bindung der Regionsfassung an Kartenfassung und Belegung des Platzes (R47-05): positiv, nie gleich einem
    /// `pulseTicks`-Wert des alten Pfads; 40 Bit Fassung, 20 Bit Belegung.
    @inline(__always) static func mapKey(_ version: UInt64, occupancy: UInt64) -> Int {
        (1 << 62) | Int(truncatingIfNeeded: (occupancy & 0xF_FFFF) << 40) | Int(truncatingIfNeeded: version & 0xFF_FFFF_FFFF)
    }

    /// Gleiches Tempo: Abweichung höchstens 1000 ppm (Rundung; geschätztes Tempo bei externer Clock schwankt um
    /// 0,1 BPM ≈ 830 ppm, ohne dass die Spur verstummen soll; den Rest gleicht der Gleichlauf aus, R9d-06).
    @inline(__always) static func sameTempo(_ a: Int, _ b: Int) -> Bool { a > 0 && b > 0 && abs(a - b) <= max(2, b / 1_000) }

    /// Höchstens so viele Frames Gleichlauf je Teilblock: ~1000 ppm bei jeder Blockgröße (Codex R9b-09).
    /// Nie mehr als der Baustein ohne Sprung zulässt (`AudioStreamTrack.slipLimit`).
    @inline(__always) static func slipLimit(_ len: Int) -> Int { min(AudioStreamTrack.slipLimit, max(1, len / 1024)) }

    /// Echtzeit: addiert den Klang auf `l`/`r`. `host`: geglättete Host-Zeit des ersten Frames (0 = unbekannt),
    /// `tpf`: Host-Ticks je Frame, `discontinuity`: die Geräteuhr setzt hier neu an. Ohne laufenden Song
    /// (Stillstand, Pattern-Modus) bereitet die Spur nur vor.
    ///
    /// Der Block wird an Ankern und am Sitzungsende geteilt (`BarClock.Window.segment`): ein Start oder Stopp
    /// mitten im Block gilt ab genau diesem Frame. Lage im Stück: am Anker `songPulse + (h − host) / pulseTicks`
    /// Pulse mal `framesPerPulse`. Passt das Tempo des Ankers nicht zur Fassung der Regionen (Tempowechsel,
    /// bis Main sie nachführt), bleibt der Teilblock still (`tempoFrames`); danach setzt die Spur neu an.
    /// Weicht die Lage um mehr als `jumpThreshold` ab, ist es ein Sprung; kleinere Abweichungen gleicht die
    /// Quelle mit höchstens `slipLimit` Frames je Teilblock aus.
    func render(host: UInt64, frames n: Int, tpf: Double, discontinuity: Bool = false,
                l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>) {
        let occ = occupancy.load(ordering: .acquiring)
        if let m = monitor { mixMonitor(m, frames: n, l: l, r: r) }
        if occ != seenOccupancy || discontinuity { seenOccupancy = occ; next = Int.min; streamSession &+= 1 }
        // Kartenpfad: abgelegte Karte und Belegquelle vorhanden; gewählt aus einer abgeschlossenen Ablage (R47-05).
        if pulses != nil {
            guard let v = mapView.stableVersion() else {
                mapBusyFrames.wrappingIncrement(by: n, ordering: .relaxed)
                track.idle(tempo: -1); next = Int.min; return
            }
            if v != 0 {
                // In Stücken des eigenen Mischpuffers, auf der Zeitachse des ganzen Aufrufs (R49-05, R50-02): ein Vorlauf,
                // Kanten je Sample des Aufrufs entschieden, erst danach auf das Stück begrenzt.
                let base = host == 0 ? 0 : host &+ outputAdvance.load(ordering: .relaxed)
                var k = 0
                while k < n {
                    let m = min(Self.mixFrames, n - k)
                    renderMapped(base: base, offset: k, frames: m, tpf: tpf, version: v,
                                 occupancy: occ, l: l + k, r: r + k)
                    k += m
                }
                return
            }
        }
        let w = barClock.window()
        // Fenster einer Kartensitzung ohne abgelegte Karte (Main hat sie schon verworfen, R48 zu R47-05): die Anker allein
        // beschreiben die Zeit nicht — still, bis eine kartenlose Sitzung beginnt.
        if w.mapped {
            mapBusyFrames.wrappingIncrement(by: n, ordering: .relaxed)
            track.idle(tempo: -1); next = Int.min; return
        }
        let stamp = tempo.read()
        let (pt, fpp) = stamp ?? (0, 0)
        // Fassung = Ticks und Frames je Puls (R9h-04, R9i-08); -1 = Stempel wird gerade geschrieben.
        let key = stamp == nil ? -1 : pt
        guard host != 0, !w.unstable, tpf > 0, fpp > 0 else {
            if host == 0, barClock.isRunning { noTimeFrames.wrappingIncrement(by: n, ordering: .relaxed) }
            track.idle(tempo: key, framesPerPulse: fpp); next = Int.min; return
        }
        if w.session != seenSession { seenSession = w.session; next = Int.min; streamSession &+= 1 }   // R9d-07
        // Neue Fassung: Tempo oder Frames je Puls (gleiche gerundete Ticks bei anderem Tempo, R9f-03/R9g-05).
        if pt != playedTicks || fpp != playedFpp { playedTicks = pt; playedFpp = fpp; next = Int.min; streamSession &+= 1 }
        let h0 = host &+ outputAdvance.load(ordering: .relaxed)
        let session = streamSession
        var done = 0, rendered = false
        while done < n {
            let (seg, a) = w.segment(h0: h0, tpf: tpf, from: done, count: n)
            let len = seg - done
            let h = h0 &+ UInt64(Double(done) * tpf)
            guard a.isValid, a.songPulse >= 0, a.pulseTicks > 0 else { next = Int.min; done = seg; continue }
            guard Self.sameTempo(a.pulseTicks, pt) else {
                tempoFrames.wrappingIncrement(by: len, ordering: .relaxed)
                next = Int.min; done = seg; continue
            }
            let ideal = (Double(a.songPulse) + Double(h &- a.host) / Double(a.pulseTicks)) * fpp
            var f = next, jump: UInt64 = 0
            if next == Int.min || abs(ideal - Double(next)) > Self.jumpThreshold {
                f = Int(ideal.rounded())
                if let c = track.cue(near: f) { f = c.start; jump = c.id }
            } else {
                let e = ideal - Double(next)
                let k = min(Self.slipLimit(len), Int(abs(e).rounded(.down)) - 1)
                if k > 0 { f += e > 0 ? k : -k; slipFrames.wrappingIncrement(by: k, ordering: .relaxed) }
            }
            track.render(session: session, frame: f, frames: len, jump: jump, tempo: key, framesPerPulse: fpp,
                         l: l + done, r: r + done)
            rendered = true
            next = f + len
            done = seg
        }
        if !rendered { track.idle(tempo: key, framesPerPulse: fpp) }
    }

    /// Wirksames Ende der Sitzung `session` (R47-04 … R55-02): `.max` = keins, 0 = abgelöster Puffer, ganz verworfen.
    ///
    /// - **Sie läuft** (Transportwort vor und nach dem Lesen des Tickendes: Sitzung und Phase running). Dann gilt ihr
    ///   Tickende. Laufen ist je Sitzung einseitig; läuft sie bei beiden Lesevorgängen, kann keine spätere Sitzung das
    ///   Tickendwort dazwischen überschrieben haben (R54-01). Übergabepunkte (R55-02): für das Tickende sein eigenes
    ///   Lesen, für einen Stopp das zweite Transportlesen — was danach erscheint, wirkt höchstens auf den Rest dieses
    ///   Stücks (≤ `mixFrames`) nicht mehr.
    /// - **Sie läuft nicht mehr.** Abgelegt → das endgültige Ende der Ablage. Verdrängt → 0. Noch nicht abgelegt (Stopp
    ///   gewonnen, Abschluss läuft, R55-01): die Kante des Siegers (`wonStop`, vom Sieger nach seinem CAS geschrieben,
    ///   nie von einem verlorenen Versuch, nie über eine jüngere Sitzung hinweg, R56-01) und das Tickende, das frühere
    ///   von beiden. Beide werden zwischen zwei Lesen der Ablage gelesen: steht sie danach noch auf „noch nicht“, ist
    ///   keine spätere Sitzung gestartet (Main legt ab, bevor eine neue beginnt), die Wörter gehören also noch dieser
    ///   Sitzung. Lesepunkte sind die beiden eigenen Loads; ein danach geschriebener Wert wirkt erst beim nächsten
    ///   Aufruf von `edgeHost` (die Schlussprüfung desselben Stücks kann ihn schon sehen). Fehlt die Siegerkante — der Sieger ist zwischen CAS und Schreiben, ohne feste Zeitgrenze, weil ein Thread
    ///   dort unterbrochen werden kann —, gilt 0. Ein erster Kantentest mit 0 mischt das Stück gar nicht; der Schnitt
    ///   kann es später nicht wiederherstellen.
    @inline(__always) private func edgeHost(for session: UInt32) -> UInt64 {
        let tag = UInt(session) | 1 << 32
        @inline(__always) func running() -> Bool {
            guard let t = transport else { return true }
            let tw = TransportWord(packed: t.load(ordering: .sequentiallyConsistent))
            return tw.session == session && tw.phase == .running
        }
        @inline(__always) func own(_ a: ManagedAtomic<DoubleWord>?) -> UInt64? {
            guard let v = a?.load(ordering: .sequentiallyConsistent), v.second == tag else { return nil }
            return UInt64(v.first)
        }
        #if DEBUG
        if let p = _edgeProbe { _edgeProbe = nil; p() }          // Tests: Wechsel unmittelbar vor der Prüfung
        #endif
        if running() {
            #if DEBUG
            if let p = _ledgerProbe { _ledgerProbe = nil; p() }  // Tests: Wechsel zwischen den beiden Lesevorgängen
            #endif
            let te = own(tickEnd)
            #if DEBUG
            if let p = _tickReadProbe { _tickReadProbe = nil; p() }  // Tests: nach dem Lesen des Tickendes (R55-02)
            #endif
            if running() { return te ?? .max }
        }
        guard let history else { return 0 }
        switch history.state(of: session) {
        case .archived(let e): return e
        case .superseded: return 0
        case .notYet: break
        }
        let w = own(wonStop), te = own(tickEnd)
        switch history.state(of: session) {
        case .archived(let e): return e
        case .superseded: return 0
        case .notYet:
            guard let w else { return 0 }
            return te.map { min($0, w) } ?? w
        }
    }

    /// Kartenpfad (R47-02/03/04/07, R48-01/04/05, R49-01/04/05, R50-01/02/03). Je Aufruf ein begrenzter Durchgang durch die
    /// Belege der abgelegten Kartenfassung `v` (andere Fassungen zählen nicht als Basis; eine ältere positive Fassung
    /// beendet die Suche wie der Ringanfang, Fassung 0 und jüngere werden übersprungen, R60-01/R61-01), vom jüngsten
    /// zurück bis zum Beleg mit Ausgabezeit ≤ Stückanfang. Jeder Beleg gilt
    /// ab seiner Ausgabezeit bis zum stetigen Nachfolger (Song-Puls + 1, Puls/Abschnitt, gleiche Sitzung und Sprungzählung,
    /// keine Lücke), sonst höchstens bis zum Ende seines eigenen Pulses (exklusiv) bzw. bis zum nächsten Beleg. Lage =
    /// Kartenframe des Pulses + verstrichene Host-Zeit in Kartenframes (Nennrate). Gemischt wird in den eigenen Puffer;
    /// unmittelbar vor der Übergabe wird das wirksame Ende noch einmal gelesen (`edgeHost`) und alles dahinter gelöscht.
    /// Ein Stopp, der nach dem Übergabepunkt gewinnt, kann höchstens dieses Stück (≤ `mixFrames`) betreffen. Zeitachse: Frame `offset + i` des Aufrufs liegt bei
    /// `base + (offset + i) · tpf`; jede Kante wird gegen diese Samplezeiten entschieden.
    private func renderMapped(base: UInt64, offset: Int, frames n: Int, tpf: Double, version v: UInt64, occupancy occ: UInt64,
                              l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>) {
        let key = Self.mapKey(v, occupancy: occ)        // Fassung der abgelegten Karte: Ziele bereiten sich darauf vor
        guard let ring = pulses, base != 0, tpf > 0 else {
            if base == 0 { noTimeFrames.wrappingIncrement(by: n, ordering: .relaxed) }
            track.idle(tempo: key); next = Int.min; return
        }
        // Zeit relativ zum ersten Frame des Aufrufs; Frame-Index im Stück zu einer solchen Zeit (erster Frame ≥ Zeit).
        @inline(__always) func g(_ t: UInt64) -> Double { t >= base ? Double(t &- base) : -Double(base &- t) }
        let startG = Double(offset) * tpf
        // Erster Frame des Stücks, dessen Samplezeit `(offset + j) · tpf` ≥ `gt` ist (R51-02): Schätzung per Division,
        // dann gegen genau diese Samplezeiten berichtigt — dieselbe Rechnung, mit der die Samplezeit definiert ist.
        @inline(__always) func frameAt(_ gt: Double) -> Int {
            guard gt > startG else { return 0 }
            guard gt <= Double(offset + n) * tpf else { return n }   // auch ∞ (keine Kante) ohne Umwandlungsfehler
            var k = Int((gt / tpf).rounded(.up))
            while k > offset, Double(k - 1) * tpf >= gt { k -= 1 }
            while Double(k) * tpf < gt { k += 1 }
            return min(n, max(0, k - offset))
        }
        // Begrenzter Durchgang rückwärts, nur Belege dieser Fassung; kein Abbruch am Einstieg (R49-04).
        let latest = ring.latestSeq
        var count = 0, steps = 0, seq = latest
        var after: SongPulseRecord?
        var reachedBase = false, lost = false, older = false
        while seq > 0, steps < Self.maxScan {
            steps += 1
            guard let x = ring.record(seq) else { lost = true; break }       // überschrieben: Vorgeschichte fehlt
            seq &-= 1
            // Andere Fassung (R48-01). Positive Fassungen steigen je Sitzung streng (Main), und der Tick schreibt den Ring
            // in Sitzungsfolge: ein Beleg einer älteren positiven Fassung liegt vor jedem Beleg von v — dahinter gibt es
            // nichts mehr von v (R60-01). Fassung 0 (ohne Karte) ordnet nichts ein und wird wie jüngere Fassungen
            // (Ablage noch nicht nachgezogen) übersprungen (R61-01): eine kartenlose Folgesitzung kann hinter v liegen.
            guard x.map == v else { if x.map != 0, x.map < v { older = true; break }; continue }
            if frameAt(g(x.host)) >= n { after = x; continue }           // erst nach dem letzten Sample des Stücks
            window[count] = x; count += 1
            if frameAt(g(x.host)) == 0 { reachedBase = true; break }
        }
        if !reachedBase, seq == 0 || older { reachedBase = true }             // Ringanfang/ältere Fassung: nichts davor
        // Ältester gefundener eigener Beleg ein Einstieg: davor gehört nichts zu diesem Lauf (keine Suchgrenze, R49-05).
        let oldest: SongPulseRecord? = count > 0 ? window[count - 1] : after
        if !reachedBase, !lost, oldest?.kind == .entry { reachedBase = true }
        let limited = !reachedBase && !lost
        let session = oldest?.session ?? 0
        let edge = oldest == nil ? UInt64.max : edgeHost(for: session)
        mixL.update(repeating: 0, count: n); mixR.update(repeating: 0, count: n)
        var done = 0, rendered = false, ranges = 0
        /// Still bis Frame `k`; gezählt höchstens bis Frame `countTo`. Unbestätigtes erst nach dem letzten Schnitt.
        func silence(to k: Int, counter: ManagedAtomic<Int>?, countTo: Int = Int.max) {
            guard k > done else { return }
            let c = min(k, countTo) - done
            if c > 0, let counter {
                if counter === unconfirmedFrames { unconfRanges[ranges] = (done, done + c); ranges += 1 }
                else { counter.wrappingIncrement(by: c, ordering: .relaxed) }
            }
            next = Int.min; done = k
        }
        @inline(__always) func continues(_ a: SongPulseRecord, _ b: SongPulseRecord) -> Bool {
            (b.kind == .pulse || b.kind == .section) && !b.gap && b.songPulse == a.songPulse &+ 1
                && b.session == a.session && b.map == a.map && b.jump == a.jump
        }
        var i = count - 1
        let before = i >= 0 ? frameAt(g(window[i].host)) : n
        silence(to: before, counter: lost ? noBaseFrames : (limited ? scanLimitFrames : nil))
        while i >= 0, done < n {
            let x = window[i]
            let y: SongPulseRecord? = i > 0 ? window[i - 1] : after
            i -= 1
            // Folgenkennung: stetig nur mit dem unmittelbaren Nachfolger desselben Laufs.
            let cont = x.seq == lastSeq || (x.songPulse == lastPulse &+ 1 && (x.kind == .pulse || x.kind == .section)
                                            && !x.gap && x.session == lastSession && x.jump == lastJump && x.map == lastMap)
            if !cont { next = Int.min; streamSession &+= 1 }
            lastSeq = x.seq; lastPulse = x.songPulse; lastSession = x.session; lastJump = x.jump; lastMap = x.map
            let nextStart = y.map { frameAt(g($0.host)) } ?? n
            if x.kind == .end || x.kind == .fault {
                silence(to: nextStart, counter: nil); continue            // ab der Endkante still (gewollt)
            }
            // Ende dieses Belegs: stetiger Nachfolger, sonst eigenes Pulsende bzw. nächster Beleg; wirksames Ende.
            var endT: Double
            if let y, continues(x, y) {
                endT = g(y.host)
            } else {
                endT = g(x.host) + max(0, x.pulseTicks)
                if let y { endT = min(endT, g(y.host)) }
            }
            let stopT = x.session == session && edge != .max ? g(edge) : .infinity
            endT = min(endT, stopT)
            let kb = frameAt(endT)
            if kb > done {
                let len = kb - done
                if let (ver, fr, rate) = mapView.frame(atPulse: x.songPulse), rate > 0 {
                    if ver == x.map {
                        let t = Double(offset + done) * tpf - g(x.host)            // Host-Ticks seit dem Beleg (≥ 0)
                        let ideal = fr + t * rate / AudioLoopCore.hostTicksPerSecond
                        var f = next, jump: UInt64 = 0
                        if next == Int.min || abs(ideal - Double(next)) > Self.jumpThreshold {
                            f = Int(ideal.rounded())
                            if let c = track.cue(near: f), c.start <= f { jump = c.id }   // Lage gilt, Ziel deckt mit
                            slipCredit = 0
                        } else {
                            slipCredit = min(Double(AudioStreamTrack.slipLimit), slipCredit + Double(len) / 1024)
                            let e = ideal - Double(next)
                            let k = min(Int(slipCredit), Int(abs(e).rounded(.down)) - 1)
                            if k > 0 {
                                f += e > 0 ? k : -k; slipCredit -= Double(k)
                                slipFrames.wrappingIncrement(by: k, ordering: .relaxed)
                            }
                        }
                        track.render(session: streamSession, frame: f, frames: len, jump: jump, tempo: key,
                                     framesPerPulse: 0, l: mixL + done, r: mixR + done)
                        rendered = true
                        next = f + len
                        done = kb
                    } else {
                        silence(to: kb, counter: mapMissFrames)
                    }
                } else {
                    // Umbau der Ablage (busy) oder inzwischen zurückgezogene Karte (Fassung 0, R49-05).
                    silence(to: kb, counter: mapView.stableVersion() == 0 ? mapMissFrames : mapBusyFrames)
                }
            }
            // Hinter dem Beleg bis zum nächsten: unbestätigt (gezählt, höchstens 1 s) — nur vor dem wirksamen Ende.
            silence(to: nextStart, counter: unconfirmedFrames,
                    countTo: min(frameAt(endT + AudioLoopCore.hostTicksPerSecond), frameAt(stopT)))
        }
        if !rendered { track.idle(tempo: key) }
        #if DEBUG
        _afterMix?()                                        // Tests: Stopp zwischen Mischen und Übergabe
        #endif
        // Letzter Freigabepunkt (R48-04, R49-01, R50-01): das wirksame Ende der gespielten Sitzung — Natur-/Fehlerende des
        // Ticks oder ein inzwischen gewonnener Stopp, auch wenn eine spätere Sitzung den gemeinsamen Endbeleg schon
        // überschrieben hat — schneidet, was dahinter gemischt wurde; auch ohne Gemischtes, für die Zähler (R50-03).
        var cut = n
        if oldest != nil {
            let e2 = edgeHost(for: rendered ? lastSession : session)
            if e2 != .max { cut = frameAt(g(e2)) }
        }
        if rendered {
            if cut < n {
                var loud = 0
                for j in cut..<n where mixL[j] != 0 || mixR[j] != 0 { loud += 1 }
                if loud > 0 { stopCutFrames.wrappingIncrement(by: loud, ordering: .relaxed) }
                (mixL + cut).update(repeating: 0, count: n - cut); (mixR + cut).update(repeating: 0, count: n - cut)
            }
            for j in 0..<n { l[j] += mixL[j]; r[j] += mixR[j] }
        }
        // Unbestätigtes nur vor dem wirksamen Ende (R49-05, R50-03).
        var unconf = 0
        for q in 0..<ranges { let (a, b) = unconfRanges[q]; if a < cut { unconf += min(b, cut) - a } }
        if unconf > 0 { unconfirmedFrames.wrappingIncrement(by: unconf, ordering: .relaxed) }
    }

    /// Höchstens so viele Belege je Aufruf (R47-07): bei 300 BPM (120 Belege/s) gut 2 s — weit mehr als Geräteblock
    /// (≤ 4096 Frames ≈ 93 ms), Ausgabelatenz und Vorlauf des Ticks; der Ring hält 512.
    static let maxScan = 256
}

/// Anzeige der linearen Spuren (Arrangement): eigenes beobachtbares Objekt, veröffentlicht nur bei Änderung von
/// Name oder Regionen (nicht bei Fader, Solo, Sends).
final class LinearRowsState: ObservableObject {
    struct Row: Equatable, Identifiable {
        let id: UUID
        let name: String
        let regions: [AudioRegionRef]
        var input: Int = 0
        var stereo: Bool = false
        var isMuted = false
        var isSoloed = false
        var monitor = false
        var gate = GateSettings()
        /// Farbindex der Spur (aufgelöst: eigene Wahl oder nach der Lage).
        var colorIndex = 0
        var color: Color { VintageTheme.color(forTrack: colorIndex) }
    }
    @Published private(set) var rows: [Row] = []
    /// Scharfe Spuren (Aufnahme, v1.20.176).
    @Published fileprivate(set) var armed: Set<UUID> = []

    func update(_ channels: [InstrumentChannelData]) {
        let linear = channels.filter { $0.audioLinear != nil }
        let new = linear.enumerated().compactMap { i, c in
            c.audioLinear.map { Row(id: c.id, name: c.name, regions: $0.regions, input: $0.input, stereo: $0.stereo,
                                    isMuted: c.isMuted, isSoloed: c.isSoloed, monitor: $0.monitor, gate: $0.gate,
                                    colorIndex: $0.colorIndex ?? (i + 4) % 16) }
        }
        if new != rows { rows = new }
    }
}

/// Main: Lese-Thread, Dateien und Wiedergabequellen der linearen Spuren.
final class LinearAudioController {
    struct Binding { var slot: Int; var settings: LinearAudioSettings; var token: UInt64 = 0 }

    private let barClock: BarClock
    /// Belegquelle und Stoppkante des Takt-Threads für den Kartenpfad (Etappe 8a Schritt 3). Einmal beim Aufbau der
    /// Engine gesetzt, vor der ersten Quelle; jede Quelle übernimmt sie bei ihrer Erzeugung.
    var songPulses: SongPulseRing?
    var sessionEnd: ManagedAtomic<DoubleWord>?
    var transportWord: ManagedAtomic<UInt64>?
    var endHistory: SessionEndHistory?
    var tickEnd: ManagedAtomic<DoubleWord>?
    var wonStop: ManagedAtomic<DoubleWord>?
    #if DEBUG
    /// Prüfstand (R50-04): neue Quellen beginnen ohne Gerätecallback — der Prüfstand ist ihr einziger Aufrufer von Anfang an.
    var _sourcesDetached = false
    /// Prüfstand (Codex 50, Nachweis 1): Abtastrate der Quellen statt der Geräterate (Gerätecallback ist abgeschaltet).
    var _forcedRate: Double?
    /// Prüfstand: Lese-Thread nicht starten; Durchgänge laufen nur über `_readerDrain` (deterministische Reihenfolge).
    var _manualReader = false
    #endif
    /// Ziele bzw. Stückenden, die die Karte nicht abbilden konnte (Diagnose, R47-07).
    private(set) var unmappedCues = 0
    /// Regionen, deren Lage die Karte nicht abbilden konnte (Diagnose, R47-07).
    private(set) var unmappedRegions = 0
    private(set) var rate: Double = 0
    private var files = AudioStreamFiles()
    private var reader: AudioStreamReader?
    private var sources: [Int: LinearSource] = [:]
    private var retired: [LinearSource] = []
    // Aufnahme (v1.20.176, überarbeitet nach Codex 9b in v1.20.177)
    let hub = LinearInputHub(count: 64)
    /// Je Platz eine Aufnahmeseite, beim ersten Scharfschalten bzw. Mithören angelegt; lebt über Ratenwechsel hinweg.
    private var recorders: [Int: LinearRecorder] = [:]
    /// Je Platz Mithören und Gate am Eingang (v1.20.321), geteilt von Quelle und Aufnahmeseite des Platzes.
    private var monitors: [Int: LinearInputMonitor] = [:]
    private func inputMonitor(slot: Int) -> LinearInputMonitor {
        if let m = monitors[slot] { return m }
        let m = LinearInputMonitor()
        monitors[slot] = m
        return m
    }
    /// Aufnahmeseite des Platzes, beim ersten Bedarf angelegt und am Eingang eingetragen.
    private func recorder(slot: Int) -> LinearRecorder {
        if let r = recorders[slot] { return r }
        let r = LinearRecorder(barClock: barClock, sequence: takeSequence, mapView: recordMap, monitor: inputMonitor(slot: slot))
        recorders[slot] = r
        hub.install(r, slot: slot)
        return r
    }
    /// Folgenummern aller Takes (eine Folge über alle Plätze, R9e-01).
    private let takeSequence = ManagedAtomic<UInt64>(0)
    /// Platz → Scharfschaltung → Spur und Dokument: ein Take gehört der Spur und dem Dokument, unter denen er
    /// entstand (Codex R9b-02, R9d-03).
    private var armOwner: [Int: [UInt64: (id: UUID, document: UInt64)]] = [:]
    /// Dokument (jedes Laden und jedes neue Projekt zählt weiter): Takes eines abgelösten Dokuments landen nie
    /// im neuen; ihre Dateien bleiben im Ordner.
    private(set) var document: UInt64 = 1
    private var armCounter: UInt64 = 0
    private var takeURLs: [ObjectIdentifier: URL] = [:]            // je Schreiber die geöffnete Datei
    /// Eine Kette aller Abschlüsse: Takes erscheinen in der Reihenfolge, in der Main sie abholt — auch über
    /// Platzwechsel hinweg (Codex R9d-03).
    private var finishChain: Task<Void, Never>?
    private var pendingFinishes = 0
    private var dropSeen: [Int: [Int]] = [:]
    private var warned: [UUID: Set<Int>] = [:]
    /// Takes, deren Spur gerade fehlt (entfernt während des Abschlusses); kommen beim Wiedereinsetzen zurück.
    private var orphanTakes: [UUID: [(document: UInt64, region: AudioRegionRef)]] = [:]
    /// Ausgangslatenz in Frames der Ausgangsrate (vom Rack); die Eingangslatenz kommt vom Eingangs-Render.
    var outputLatencyFrames: (() -> Int)?
    /// Eingang wird gebraucht oder nicht mehr (Rack startet/stoppt den Eingang).
    var onInputNeedChanged: (() -> Void)?
    /// Ein Take ist fertig: Region an den Kanal (Engine, mit Undo).
    var onTake: ((UUID, AudioRegionRef) -> Void)?
    /// Aufnahme scheitert (Datei, Rate, Eingang): Hinweis.
    var onRecordProblem: ((String) -> Void)?
    private var retiredReaders: [AudioStreamReader] = []
    private(set) var bindings: [UUID: Binding] = [:]
    let rows = LinearRowsState()
    /// Zeitstrahl vom Sequencer (Main); nil = kein Song.
    var timeline: (() -> LinearTimeline?)?
    private var applied: [UUID: (fpp: Double, pt: Int, settings: LinearAudioSettings)] = [:]
    private var lastTimeline: LinearTimeline?
    private var timer: Timer?

    init(barClock: BarClock) {
        self.barClock = barClock
    }

    /// Karte der Sitzung für alle Aufnahmeseiten (v1.20.313): eine Ablage über Ratenwechsel hinweg, gesetzt in
    /// `refresh` zusammen mit den Wiedergabekarten (vor dem ersten Tick einer Kartensitzung, `publishLinearMap`).
    let recordMap = LinearMapView()
    private var recordMapRate = 0.0

    deinit { timer?.invalidate(); reader?.stop(); for r in retiredReaders { r.stop() } }

    /// Quelle für Platz `slot` bei Abtastrate `rate` (Main, beim Einbau des Knotens). Ein Ratenwechsel baut
    /// Lese-Thread und Dateien neu; alte Quellen bleiben im Ruhestand (ihr Knoten ist da schon abgelöst).
    func source(slot: Int, rate deviceRate: Double) -> LinearSource {
        var newRate = deviceRate
        #if DEBUG
        if let f = _forcedRate { newRate = f }                  // Prüfstand: Rate unabhängig vom Testgerät
        #endif
        if abs(newRate - rate) > 0.5 {
            retired.append(contentsOf: sources.values); sources = [:]
            // Laufende Takes enden im nächsten Eingangsblock (Rate passt nicht mehr) und werden abgeschlossen.
            for id in rows.armed { setArmed(id, false) }
            if let r = reader { r.stop(); retiredReaders.append(r) }
            rate = newRate
            files = AudioStreamFiles()
            let r = AudioStreamReader(sampleRate: newRate)
            reader = r
            #if DEBUG
            if !_manualReader { r.start() }                      // Prüfstand: Durchgänge nur über `_readerDrain`
            #else
            r.start()
            #endif
            applied = [:]
        }
        if let s = sources[slot] { return s }
        let s = LinearSource(config: AudioStreamConfig(sampleRate: rate), barClock: barClock, files: files,
                             pulses: songPulses, endEdge: sessionEnd, transport: transportWord, history: endHistory,
                             tickEnd: tickEnd, wonStop: wonStop, monitor: inputMonitor(slot: slot))
        #if DEBUG
        if _sourcesDetached { s.deviceEnabled.store(false, ordering: .sequentiallyConsistent) }
        #endif
        sources[slot] = s
        reader?.add(s.track)
        return s
    }

    /// Kennung dieser Belegung der Spur `id` (nil = nicht belegt): ändert sich bei jedem Belegen.
    func bindingToken(_ id: UUID) -> UInt64? { bindings[id]?.token }
    private var tokenCounter: UInt64 = 0
    private var rateWarned: Set<UUID> = []
    private var cycleWarned = false

    /// Kanal `id` belegt Platz `slot` (Main). Die Quelle beginnt neu; Regionen und Ziele folgen sofort.
    func occupy(_ id: UUID, slot: Int, settings: LinearAudioSettings) {
        tokenCounter &+= 1
        bindings[id] = Binding(slot: slot, settings: settings, token: tokenCounter)
        sources[slot]?.occupancy.wrappingIncrement(ordering: .releasing)
        inputMonitor(slot: slot).renew()                // Mithören und Gate beginnen für die neue Belegung neu (R74-03)
        applied[id] = nil
        applyMonitor(id)
        refresh()
        startTimer()
        // Takes, die während der Abwesenheit der Spur fertig wurden (Entfernen, Rückgängig).
        // Gilt nur im Dokument, in dem sie warteten — auch wenn bis zur Zustellung ein anderes geladen wird (R9e-01).
        // Über die Abschlusskette (Reihenfolge, zählt als offen für Abschluss und Undo, R9f-02/07).
        if let held = orphanTakes.removeValue(forKey: id) {
            let prev = finishChain
            pendingFinishes += 1
            finishChain = Task { @MainActor [weak self] in
                await prev?.value
                guard let self else { return }
                self.pendingFinishes -= 1
                for t in held where t.document == self.document { self.onTake?(id, t.region) }
            }
        }
    }

    func vacate(_ id: UUID) {
        if rows.armed.contains(id) { setArmed(id, false) }
        guard let b = bindings.removeValue(forKey: id) else { return }
        applied[id] = nil
        if let m = monitors[b.slot] {
            m.enabled.store(false, ordering: .releasing)
            m.renew()
            m.gate.apply(GateSettings(), enabled: false)
            onInputNeedChanged?()
        }
        if let s = sources[b.slot] {
            s.track.setRegions([])
            for k in 0..<AudioStreamTrack.cueSlots { s.track.setCue(slot: k, start: nil) }
            s.occupancy.wrappingIncrement(ordering: .releasing)
        }
        refresh()                                        // hält den Takt, solange Takes abzuschließen sind
    }

    func settingsChanged(_ id: UUID, _ settings: LinearAudioSettings) {
        guard bindings[id] != nil else { return }
        bindings[id]?.settings = settings
        applyMonitor(id)
        refresh()
    }

    /// Mithören und Gate am Eingang nach den Einstellungen der Spur (Main). Mithören braucht die Aufnahmeseite des
    /// Platzes (sie liest den Eingang) und den Eingang selbst.
    private func applyMonitor(_ id: UUID) {
        guard let b = bindings[id] else { return }
        let m = inputMonitor(slot: b.slot)
        m.gate.apply(b.settings.gate, enabled: b.settings.gate.position == .input)
        let on = b.settings.monitor
        if on {
            m.stream.prefault()                         // vor dem ersten Render beider Seiten (Main)
            let rec = recorder(slot: b.slot)
            rec.inputWanted.store(b.settings.input << 1 | (b.settings.stereo ? 1 : 0), ordering: .releasing)
        }
        guard m.enabled.load(ordering: .relaxed) != on else { return }
        if on { m.renew() }                             // leerer Ring ab dem Einschalten (R74-03)
        m.enabled.store(on, ordering: .releasing)       // nach dem Vorberühren veröffentlicht (R74-01)
        onInputNeedChanged?()
    }

    /// Spur hört ihren Eingang mit.
    func isMonitoring(_ id: UUID) -> Bool { bindings[id]?.settings.monitor ?? false }

    // MARK: Aufnahme

    /// Eingang nötig: eine Spur ist scharf, ein Schreiber ist offen oder ein Take noch nicht abgeschlossen —
    /// erst nach der Quittung jedes Takes darf der Eingang stoppen (Codex R9b-02).
    /// Nach dem Entschärfen nur, solange ein Take noch im Render läuft: Dateischluss und Zustellung brauchen
    /// keinen Eingang (R9f-05).
    var isInputNeeded: Bool {
        !rows.armed.isEmpty || bindings.values.contains { $0.settings.monitor } || recorders.values.contains { rec in
            rec.state.contains { $0.load(ordering: .acquiring) == WriterState.recording.rawValue } }
    }

    private var recordersBusy: Bool {
        recorders.values.contains { rec in rec.state.contains { $0.load(ordering: .acquiring) != WriterState.closed.rawValue } }
    }

    /// Scharfschalten: die Spur nimmt auf, solange der Song läuft (Main).
    func setArmed(_ id: UUID, _ on: Bool) {
        HangWatchdog.mark("Lineare Spur \(on ? "scharf" : "entschärft")"); defer { HangWatchdog.mark("Scharfschalten fertig") }
        guard let b = bindings[id] else { return }
        guard on || recorders[b.slot] != nil else { return }
        let rec = recorder(slot: b.slot)
        if on {
            rows.armed.insert(id)
            armCounter &+= 1
            armOwner[b.slot, default: [:]][armCounter] = (id, document)
            warned[id] = nil
            rec.armed.store(armCounter, ordering: .releasing)
            service(slot: b.slot, rec)                  // Tempo, Rate, Latenz, Schreiber dieser Scharfschaltung
        } else {
            rows.armed.remove(id)
            rec.armed.store(0, ordering: .releasing)
        }
        refresh()
        startTimer()
        onInputNeedChanged?()
    }

    func isArmed(_ id: UUID) -> Bool { rows.armed.contains(id) }
    /// Eingangspegel der Spur (v1.20.317): ihre Aufnahmeseite misst, solange sie scharf ist.
    func inputMeter(_ id: UUID) -> InputPeakSource? { bindings[id].flatMap { recorders[$0.slot] } }
    /// Wellenform des laufenden Takes der Spur (v1.20.332); nil = Spur hat noch nie aufgenommen.
    func liveTake(_ id: UUID) -> LiveTakeWave? { bindings[id].flatMap { recorders[$0.slot]?.live } }

    /// Eingang verloren (Start oder Neustart gescheitert; kein Eingangsblock läuft mehr): offene Takes auf Main
    /// beenden, Spuren entschärfen, Hinweis.
    ///
    /// Offene Takes beendet Main nur, wenn der Eingang nachweislich steht (`inputRunning` falsch: kein Block läuft
    /// mehr, R9d-02), und vor dem Entschärfen, das den Eingang für Loops neu starten kann. Kein Wiedereintritt.
    func inputLost() {
        guard !handlingInputLoss else { return }
        handlingInputLoss = true
        defer { handlingInputLoss = false }
        let hadArmed = !rows.armed.isEmpty
        if !(inputRunning?() ?? false) { for (_, rec) in recorders { rec.endWhileInputStopped() } }
        for id in rows.armed { setArmed(id, false) }
        refresh()
        if hadArmed {
            let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
            onRecordProblem?(s.linearRecordInputFailed)
        }
    }

    /// Aufnahme versorgen (Main, 10 Hz und bei Änderungen): Tempo, Rate, Latenz, Eingang, fertige Takes der
    /// Reihe nach abschließen, freie Schreiber bereithalten bzw. schließen, Hinweise.
    private func service(slot: Int, _ rec: LinearRecorder) {
        let owner = bindings.first { $0.value.slot == slot }
        // Tempo nur bei Änderung schreiben: ein Schreibvorgang, den der Render mitten trifft, gälte als
        // Tempowechsel und schnitte den Take (R9e-04).
        if let s = sources[slot], let t = s.tempo.read(), rec.tempo.read().map({ $0 != t }) ?? true {
            rec.tempo.set(pulseTicks: t.pulseTicks, framesPerPulse: t.framesPerPulse)
        }
        rec.punch.store(lastTimeline?.punch.bits ?? 0, ordering: .releasing)
        rec.rate.store(rate.bitPattern, ordering: .relaxed)
        let lat = outputLatencyFrames?() ?? 0
        rec.outputLatencyTicks.store(Int(Double(lat) / max(1, rate) * Self.ticksPerSecond), ordering: .relaxed)
        let input = owner.map { $0.value.settings.input << 1 | ($0.value.settings.stereo ? 1 : 0) } ?? 0
        rec.inputWanted.store(input, ordering: .releasing)      // vor dem Zurücknehmen: gemeinsame Grenze (R9f-08)
        let gen = rec.armed.load(ordering: .relaxed)
        // Bereite Schreiber einer anderen Scharfschaltung, Rate oder Eingangswahl zurücknehmen (R9d-01, R9e-02).
        for i in 0..<LinearRecorder.writerCount
        where gen == 0 || rec.openGeneration[i].load(ordering: .relaxed) != gen
            || rec.openRate[i].load(ordering: .relaxed) != rate.bitPattern
            || rec.openInput[i].load(ordering: .relaxed) != input {
            if rec.state[i].compareExchange(expected: WriterState.ready.rawValue, desired: WriterState.closing.rawValue,
                                            ordering: .acquiringAndReleasing).exchanged { closeUnused(slot: slot, rec, i) }
        }
        if gen != 0 {
            // Zwei freie, geöffnete Schreiber, solange scharf (ein Sprung beginnt sofort den nächsten Take).
            var ready = rec.state.filter { $0.load(ordering: .acquiring) == WriterState.ready.rawValue }.count
            for i in 0..<LinearRecorder.writerCount
            where ready < 2 && rec.state[i].load(ordering: .acquiring) == WriterState.closed.rawValue {
                if openWriter(rec, i, generation: gen, input: input, name: owner.flatMap { channelName?($0.key) } ?? "Audio") { ready += 1 }
            }
        }
        let armed = gen != 0
        if let id = owner?.key, armed { warnDrops(id, slot: slot, rec) }
        // Eigentümer nur für Scharfschaltungen, die noch einen Schreiber haben oder gelten (R9e-10).
        if var owners = armOwner[slot] {
            let live = Set((0..<LinearRecorder.writerCount)
                .filter { rec.state[$0].load(ordering: .acquiring) != WriterState.closed.rawValue }
                .map { rec.openGeneration[$0].load(ordering: .relaxed) }).union([gen])
            owners = owners.filter { live.contains($0.key) }
            armOwner[slot] = owners.isEmpty ? nil : owners
        }
        watchStall(slot: slot, rec, armed: armed)
    }

    /// Ein Take läuft (scharf oder nach dem Entschärfen), und seit einer halben Sekunde kam kein Eingangsblock:
    /// der Eingang steht, ohne es zu melden. Main lässt ihn anhalten (danach läuft kein Block mehr) und beendet
    /// den Take (R9e-07).
    private func watchStall(slot: Int, _ rec: LinearRecorder, armed: Bool) {
        let open = (0..<LinearRecorder.writerCount).contains { rec.state[$0].load(ordering: .acquiring) == WriterState.recording.rawValue }
        let blocks = rec.blocks.load(ordering: .relaxed)
        // Scharf oder Mithören, aber der Eingang steht als gestoppt gemeldet: erneut anstoßen, höchstens alle 0,5 s
        // (R9h-07; Mithören seit R74-05).
        let monitoring = monitors[slot]?.enabled.load(ordering: .relaxed) ?? false
        if armed || monitoring, !open, !(inputRunning?() ?? true) {
            if Date().timeIntervalSince(lastStartAsk) >= 0.5 { lastStartAsk = Date(); onInputNeedChanged?() }
            stall[slot] = nil; return
        }
        // Auch scharf vor dem ersten Take: der Eingang soll laufen, liefert aber nichts (R9g-07).
        guard open || (armed && (inputRunning?() ?? false)) else { stall[slot] = nil; return }
        let now = Date()
        if let seen = stall[slot], seen.blocks == blocks {
            if now.timeIntervalSince(seen.since) >= 0.5 { stall[slot] = nil; onInputStalled?() }
        } else {
            stall[slot] = (blocks, now)
        }
    }

    /// Main, nachdem der Eingang angehalten ist (kein Block läuft mehr): offene Takes beenden.
    func inputQuiesced() {
        guard !(inputRunning?() ?? true) else { return }
        for (_, rec) in recorders { rec.endWhileInputStopped() }
        refresh()
    }

    private var stall: [Int: (blocks: UInt64, since: Date)] = [:]
    private var lastStartAsk = Date.distantPast
    private var lastCauses: [UUID: [String: Int]] = [:]
    /// Diagnoseprotokoll (Rack): Verluste je Ursache.
    var onDiagnostic: (([String: Any]) -> Void)?
    /// Eingang steht ohne Meldung: anhalten (Rack) und `inputQuiesced` rufen.
    var onInputStalled: (() -> Void)?

    /// Takes, die gerade aufgenommen, beendet oder geschrieben werden (Undo wartet darauf).
    var takesInFlight: Bool {
        pendingFinishes > 0 || recorders.values.contains { rec in
            rec.state.contains { let v = $0.load(ordering: .acquiring)
                return v == WriterState.recording.rawValue || v == WriterState.ended.rawValue }
        }
    }

    /// Verworfene Eingangsframes je Ursache: einmal je Scharfschalten melden.
    private func warnDrops(_ id: UUID, slot: Int, _ rec: LinearRecorder) {
        let now = [rec.droppedInput.load(ordering: .relaxed), rec.droppedNoWriter.load(ordering: .relaxed)]
        let seen = dropSeen[slot] ?? now
        dropSeen[slot] = now
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        for k in 0..<now.count where now[k] > seen[k] && !(warned[id]?.contains(k) ?? false) {
            warned[id, default: []].insert(k)
            onRecordProblem?(k == 0 ? s.linearRecordInputMismatch : s.linearRecordNoWriter)
        }
    }

    /// Ordner für Aufnahmen (Tests setzen einen eigenen).
    var recordFolder: () -> URL? = { FoFFolders.folder(.audio, german: FoFFolders.german) }

    #if DEBUG
    func _recorder(slot: Int) -> LinearRecorder? { recorders[slot] }
    #endif

    /// Name des Kanals für Dateinamen (Engine).
    var channelName: ((UUID) -> String?)?

    /// Schreiber `i` (Zustand geschlossen) öffnen und freigeben.
    private func openWriter(_ rec: LinearRecorder, _ i: Int, generation: UInt64, input: Int, name: String) -> Bool {
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        guard let folder = recordFolder() else { onRecordProblem?(s.linearRecordNoFolder); return false }
        let stamp = Self.stampFormatter.string(from: Date())
        let name = String(name.map { "/:\\".contains($0) ? "-" : $0 }).trimmingCharacters(in: .whitespaces)
        let url = Self.reserve(folder: folder, base: "\(name) \(stamp)")
        let w = rec.writers[i]
        let ok: Bool = MainActor.assumeIsolated { (try? w.begin(url: url, sampleRate: rate)) != nil }
        guard ok else { Self.release(url); onRecordProblem?(s.linearRecordFileFailed); return false }
        takeURLs[ObjectIdentifier(w)] = url
        rec.openGeneration[i].store(generation, ordering: .relaxed)
        rec.openRate[i].store(rate.bitPattern, ordering: .relaxed)
        rec.openInput[i].store(input, ordering: .relaxed)
        rec.state[i].store(WriterState.ready.rawValue, ordering: .releasing)          // nach der Bindung
        return true
    }

    /// Ungenutzt geöffneten Schreiber schließen und seine leere Datei löschen (Zustand ist schon `closing`).
    private func closeUnused(slot: Int, _ rec: LinearRecorder, _ i: Int) {
        let w = rec.writers[i], key = ObjectIdentifier(w), url = takeURLs[key]
        pendingFinishes += 1
        Task { @MainActor [weak self] in
            _ = await w.finish()
            if let url { try? FileManager.default.removeItem(at: url); Self.release(url) }
            rec.state[i].store(WriterState.closed.rawValue, ordering: .releasing)
            guard let self else { return }
            self.takeURLs[key] = nil
            self.pendingFinishes -= 1
            self.onInputNeedChanged?()
        }
    }

    /// Take abholen (R9g-03): Dateischluss beginnt sofort, der Schreiber ist nach seinem eigenen Schluss wieder
    /// frei. Die Quittung (Ergebnis, Datei, Dokument, Spur, Folgenummer) wartet auf die Zustellung in Folge.
    private func closeTake(slot: Int, _ rec: LinearRecorder, _ t: LinearTake) {
        let w = rec.writers[t.writer], key = ObjectIdentifier(w)
        rec.state[t.writer].store(WriterState.closing.rawValue, ordering: .releasing)
        let url = takeURLs[key]
        let owner = armOwner[slot]?[t.armGeneration]
        pendingFinishes += 1
        let closing = Task { @MainActor [weak self] () -> AudioStreamWriter.Result in
            let result = await w.finish()
            rec.state[t.writer].store(WriterState.closed.rawValue, ordering: .releasing)
            self?.takeURLs[key] = nil
            self?.refresh()
            self?.onInputNeedChanged?()
            return result
        }
        receipts.append(Receipt(take: t, url: url, owner: owner, closing: closing))
    }

    private struct Receipt {
        let take: LinearTake
        let url: URL?
        let owner: (id: UUID, document: UInt64)?
        let closing: Task<AudioStreamWriter.Result, Never>
    }
    /// Abgeholte Takes in Folgenummer-Reihenfolge; zugestellt wird lückenlos ab `nextSequence` (R9g-02).
    private var receipts: [Receipt] = []
    private var nextSequence: UInt64 = 1

    /// Quittungen lückenlos in Aufnahmefolge zustellen. Fehlt eine Nummer, warten die späteren, bis sie kommt
    /// (R9h-01): jede vergebene Nummer wird gemeldet — der Render vergibt sie erst mit einem Schreiber, und jeder
    /// Take endet mit einer Meldung (Ring mit 16 Plätzen, höchstens 4 Meldungen je Ring unterwegs).
    private func deliverReceipts() {
        receipts.sort { $0.take.sequence < $1.take.sequence }
        while let first = receipts.first, first.take.sequence <= nextSequence {
            receipts.removeFirst()
            nextSequence = max(nextSequence, first.take.sequence &+ 1)
            deliver(first)
        }
    }

    private var passGroups: [UUID: (arm: UInt64, session: UInt64, range: UInt64, id: UUID)] = [:]

    func recordedRegion(_ t: LinearTake, track: UUID, file: String, frames: Int) -> AudioRegionRef {
        let start = t.startPulse >= 0 ? t.startPulse : Double(t.start) / t.framesPerPulse
        var region = AudioRegionRef(file: file, start: start, length: frames, sampleRate: t.sampleRate)
        if t.cycle != 0 {
            if t.atCycleStart, let g = passGroups[track], g.arm == t.armGeneration, g.session == t.transport, g.range == t.cycle {
                region.id = g.id
            }
            passGroups[track] = (t.armGeneration, t.transport, t.cycle, region.id)
        } else { passGroups[track] = nil }
        return region
    }

    private func deliver(_ r: Receipt) {
        let prev = finishChain, t = r.take
        finishChain = Task { @MainActor [weak self] in
            await prev?.value
            let result = await r.closing.value
            guard let self else { return }
            self.pendingFinishes -= 1
            if let url = r.url {
                if result.frames > 0, t.framesPerPulse > 0 || t.startPulse >= 0, let owner = r.owner, owner.document == self.document {
                    // Kartenlauf (v1.20.313): Startpuls aus dem Render; die Länge bleibt in Frames.
                    let region = self.recordedRegion(t, track: owner.id, file: url.path, frames: result.frames)
                    self.onTake?(owner.id, region)
                } else if result.frames == 0 {
                    try? FileManager.default.removeItem(at: url)
                }
                Self.release(url)
            }
            if result.failed || result.truncated {
                let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
                self.onRecordProblem?(result.failed ? s.linearRecordWriteFailed : s.linearRecordTruncated)
            }
            self.refresh()
            self.onInputNeedChanged?()
        }
    }

    /// Eine Geste hält gerade eine Region (Arrangement): Projekt-Undo wartet (wie bei MIDI-Regionen).
    var gestureActive = false

    private var handlingInputLoss = false
    /// Läuft der Eingang (Rack)? Nur wenn nicht, darf Main offene Takes beenden.
    var inputRunning: (() -> Bool)?

    /// Neues Dokument (Laden, neues Projekt): entschärfen; Takes des alten Dokuments landen nicht im neuen,
    /// wartende Regionen verfallen (die Dateien bleiben im Ordner).
    func newDocument() {
        for id in rows.armed { setArmed(id, false) }
        document &+= 1
        acceptedOpen = nil
        orphanTakes = [:]
        passGroups = [:]
    }

    /// Dateien in anderer Abtastrate bleiben still (gezählt): einmal je Spur melden, mit beiden Raten (Codex R9b-08,
    /// v1.20.483 auch unter Tempokarte und mit Weg zur Einstellung).
    private func warnRate(_ id: UUID, _ settings: LinearAudioSettings) {
        if let other = settings.regions.first(where: { abs($0.sampleRate - rate) > 0.5 }) {
            if rateWarned.insert(id).inserted {
                onRecordProblem?(Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
                    .linearRateMismatch(file: other.sampleRate, device: rate))
            }
        } else { rateWarned.remove(id) }
    }

    /// Alle Spuren entschärfen und warten, bis jeder Take geschrieben und eingesetzt ist (Beenden, R9d-04).
    /// Höchstens `timeout` Sekunden.
    /// true = alles abgeschlossen; false = Zeitgrenze erreicht (ein Take bleibt offen, seine Datei im Ordner).
    @MainActor @discardableResult
    func finishAllRecordings(timeout: Double = 5) async -> Bool {
        for id in rows.armed { setArmed(id, false) }
        let deadline = Date().addingTimeInterval(timeout)
        while isRecording, Date() < deadline {
            refresh()
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return !isRecording
    }

    /// Aufnahme abschließen, dann `done(ok)` — genau einmal je Anstoß; ein Anstoß, während schon einer läuft, wird
    /// verworfen (false). Für Beenden, Öffnen und Neu (R9e-06).
    @discardableResult
    func settle(_ done: @escaping (Bool) -> Void) -> Bool {
        guard !settling else { return false }
        settling = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            let ok = await self.finishAllRecordings()
            done(ok)
            self.settling = false
        }
        return true
    }
    private(set) var settling = false

    /// Stand der Aufnahmetätigkeit: ändert sich mit jedem Scharfschalten und jedem neuen Take. Nach „Trotzdem
    /// fortfahren“ gilt ein offener Alt-Take als bestätigt, eine danach begonnene Aufnahme nicht (R9h-06).
    struct Mark: Equatable { let arms: UInt64; let takes: UInt64 }
    var mark: Mark { Mark(arms: armCounter, takes: takeSequence.load(ordering: .acquiring)) }
    /// Stand, den „Trotzdem fortfahren“ zuletzt bestätigt hat (gilt bis zum nächsten Dokument oder bis nichts mehr
    /// offen ist).
    var acceptedOpen: Mark?
    /// Läuft eine Aufnahme, die nicht durch die Bestätigung gedeckt ist? Grenze jeder Ersetzung des Dokuments und
    /// des Beendens (R9i-03).
    var busyBeyondAccepted: Bool { busy(since: acceptedOpen) }
    /// Läuft eine Aufnahme, die nicht durch `confirmed` gedeckt ist?
    func busy(since confirmed: Mark?) -> Bool {
        guard isRecording else { return false }
        guard let confirmed else { return true }
        return mark != confirmed || !rows.armed.isEmpty
    }

    var isRecording: Bool { !rows.armed.isEmpty || pendingFinishes > 0 || recordersBusy }

    /// Take, dessen Spur fehlt (Engine): beim Wiedereinsetzen der Spur nachreichen.
    func holdOrphan(_ id: UUID, _ region: AudioRegionRef) { orphanTakes[id, default: []].append((document, region)) }

    // Dateinamen, die gerade angelegt werden (Aufnahme und Import, alle Threads): kein Name zweimal.
    private static let reservedLock = NSLock()
    private static var reserved: Set<String> = []

    /// Freien Namen `base[ n].caf` in `folder` wählen und vormerken (Codex R9b-10).
    static func reserve(folder: URL, base: String) -> URL {
        reservedLock.lock(); defer { reservedLock.unlock() }
        var url = folder.appendingPathComponent(base + ".caf")
        var k = 2
        while reserved.contains(url.path) || FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) \(k).caf"); k += 1
        }
        reserved.insert(url.path)
        return url
    }

    static func release(_ url: URL) {
        reservedLock.lock(); reserved.remove(url.path); reservedLock.unlock()
    }

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH-mm-ss"; return f
    }()
    static let ticksPerSecond: Double = {
        var info = mach_timebase_info_data_t(); mach_timebase_info(&info)
        return 1e9 * Double(info.denom) / Double(info.numer)
    }()

    func setOutputAdvance(slot: Int, host: UInt64) {
        guard let s = sources[slot], s.outputAdvance.load(ordering: .relaxed) != host else { return }
        s.outputAdvance.store(host, ordering: .relaxed)
    }

    /// Diagnose: Ausfall- und Fehlerframes je Kanal.
    func counters(_ id: UUID) -> (underrun: Int, failed: Int, mismatch: Int, slip: Int)? {
        guard let b = bindings[id], let s = sources[b.slot] else { return nil }
        return (s.track.underrunFrames.load(ordering: .relaxed), s.track.failedFrames.load(ordering: .relaxed),
                s.track.mismatchFrames.load(ordering: .relaxed), s.slipFrames.load(ordering: .relaxed))
    }

    /// Diagnose mit Ursachen (R9e-10): Wiedergabe (Tempo des Ankers, fehlende Fassung) und Aufnahme.
    func causes(_ id: UUID) -> [String: Int] {
        guard let b = bindings[id] else { return [:] }
        var d: [String: Int] = [:]
        if let s = sources[b.slot] {
            d["playTempo"] = s.tempoFrames.load(ordering: .relaxed)
            d["playNoMap"] = s.track.tempoMissFrames.load(ordering: .relaxed)
            d["playUnderrun"] = s.track.underrunFrames.load(ordering: .relaxed)
            d["playReadFailed"] = s.track.failedFrames.load(ordering: .relaxed)
            d["playRate"] = s.track.mismatchFrames.load(ordering: .relaxed)
            d["playNoTime"] = s.noTimeFrames.load(ordering: .relaxed)
            d["playUnconfirmed"] = s.unconfirmedFrames.load(ordering: .relaxed)
            d["playNoBase"] = s.noBaseFrames.load(ordering: .relaxed)
            d["playScanLimit"] = s.scanLimitFrames.load(ordering: .relaxed)
            d["playStopCut"] = s.stopCutFrames.load(ordering: .relaxed)
            d["playMapMiss"] = s.mapMissFrames.load(ordering: .relaxed)
            d["playMapBusy"] = s.mapBusyFrames.load(ordering: .relaxed)
            d["playSlip"] = s.slipFrames.load(ordering: .relaxed)
            d["unmappedCues"] = unmappedCues
            d["unmappedRegions"] = unmappedRegions
        }
        if let r = recorders[b.slot] {
            d["recNoWriter"] = r.droppedNoWriter.load(ordering: .relaxed)
            d["recInput"] = r.droppedInput.load(ordering: .relaxed)
            d["recTempo"] = r.droppedTempo.load(ordering: .relaxed)
            d["recUnstable"] = r.droppedUnstable.load(ordering: .relaxed)
            d["recSlip"] = r.slipFrames.load(ordering: .relaxed)
            d["recNoTime"] = r.droppedNoTime.load(ordering: .relaxed)
            d["recMap"] = r.droppedMap.load(ordering: .relaxed)
        }
        return d
    }

    private func startTimer() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Frames je Puls bei `bpm` (gleiche Rechnung wie die Quelle über `pulseTicks`).
    func framesPerPulse(bpm: Double) -> Double { rate * 2.5 / max(1, bpm) }

    /// Regionen, Ziele und Folgenende aller Spuren an Zeitstrahl und Einstellungen angleichen (Main; 10 Hz und
    /// bei jeder Änderung). Ändert nur, was sich geändert hat.
    func refresh() {
        guard rate > 0 else { return }
        let tl = timeline?()
        let timelineChanged = tl != lastTimeline
        lastTimeline = tl
        let fpp = framesPerPulse(bpm: tl?.bpm ?? 120)
        let pt = Self.pulseTicks(bpm: tl?.bpm ?? 120)
        // Kürzester unterstützter Cycle für lineare Spuren: 0,25 s (zwei Kanten in einem großen Gerätepuffer,
        // Versorgung der Schreiber); darunter ein Hinweis (Entscheidung zu Codex R9d-08).
        let shortCycle = !bindings.isEmpty && (tl?.cycle.map { Double($0.count) * 2.5 / max(1, tl?.bpm ?? 120) < 0.25 } ?? false)
        if shortCycle, !cycleWarned {
            onRecordProblem?(Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en").linearCycleTooShort)
        }
        cycleWarned = shortCycle
        // Kartenlauf: die Aufnahme rechnet mit der Karte der Fassung, die das Taktanker-Fenster trägt (R47-06, v1.20.313).
        let mapped = tl?.map
        // Fällt die Karte weg (Stoppabschluss, etwa nach einem Tempo-Edit im Lauf), bleibt die Aufnahmekarte stehen,
        // solange das Ankerfenster noch ihre Fassung trägt: der letzte Eingangsblock vor der Endkante kommt erst nach
        // dem Abschluss an und braucht sie (Codex 73). Der nächste Sitzungsbeginn setzt die Fassung des Fensters neu.
        let windowHoldsRecordMap = mapped == nil && recordMap.currentVersion != 0
            && barClock.window().mapVersion == recordMap.currentVersion
        if !windowHoldsRecordMap,
           recordMap.currentVersion != (mapped?.version ?? 0) || (mapped != nil && recordMapRate != rate) {
            recordMap.set(mapped, rate: rate); recordMapRate = rate
        }
        for (id, b) in bindings {
            guard let s = sources[b.slot] else { continue }
            s.track.pruneMaps()
            if let map = mapped {
                // Regionen und Ziele in Kartenframes, gebunden an die Kartenfassung; danach die Karte für die Echtzeit.
                let key = LinearSource.mapKey(map.version, occupancy: s.occupancy.load(ordering: .acquiring))
                if applied[id].map({ $0.pt != key || $0.settings != b.settings }) ?? true {
                    s.track.setRegions(mappedRegions(b.settings, map: map), tempo: key, framesPerPulse: 0)
                    applied[id] = (0, key, b.settings)
                    warnRate(id, b.settings)
                    applyCues(s, tl, frame: { map.frame(atPulse: Double($0), sampleRate: self.rate).flatMap { Int(exactly: $0) } },
                              endFrame: { _ in Int.max })
                } else if timelineChanged {
                    applyCues(s, tl, frame: { map.frame(atPulse: Double($0), sampleRate: self.rate).flatMap { Int(exactly: $0) } },
                              endFrame: { _ in Int.max })
                }
                if s.mapView.currentVersion != map.version { s.mapView.set(map, rate: rate) }
                continue
            }
            if s.mapView.currentVersion != 0 { s.mapView.set(nil, rate: rate) }
            if applied[id].map({ $0.fpp != fpp || $0.pt != pt || $0.settings != b.settings }) ?? true {   // R9j-06
                // Regionen mit ihrem Tempo, danach Tempo und Frames je Puls als Paar (Codex R9b-04, R9d-05): die
                // Wiedergabe übernimmt nur Karten des Tempos, das sie gelesen hat.
                s.track.setRegions(regions(b.settings, fpp: fpp), tempo: pt, framesPerPulse: fpp)
                // Stempel nur bei geänderter Fassung schreiben: ein Schreibvorgang, den der Render trifft, ließe den
                // Block still und setzte neu an — ein reiner Regionsedit soll das nie (R9h-05).
                if s.tempo.read().map({ $0 != (pt, fpp) }) ?? true { s.tempo.set(pulseTicks: pt, framesPerPulse: fpp) }
                applied[id] = (fpp, pt, b.settings)
                applyCues(s, tl, frame: { Int((Double($0) * fpp).rounded()) as Int? })
                warnRate(id, b.settings)
            } else if timelineChanged {
                applyCues(s, tl, frame: { Int((Double($0) * fpp).rounded()) as Int? })
            }
        }
        // Fertige Takes aller Plätze in Aufnahmefolge abschließen (R9e-01), dann jede Aufnahmeseite versorgen.
        // Abholen: Dateischluss sofort; Zustellung lückenlos in Aufnahmefolge (R9g-02/03).
        for (slot, rec) in recorders { while let t = rec.takes.pop() { closeTake(slot: slot, rec, t) } }
        deliverReceipts()
        for (slot, rec) in recorders { service(slot: slot, rec) }
        // Verluste je Ursache ins Diagnoseprotokoll, nur bei Änderung (R9e-10).
        if let report = onDiagnostic {
            for id in bindings.keys {
                let c = causes(id)
                if c != lastCauses[id], c.values.contains(where: { $0 > 0 }) { var f: [String: Any] = c; f["track"] = id.uuidString; report(f) }
                lastCauses[id] = c
            }
        }
        if !isRecording { acceptedOpen = nil }
        if bindings.isEmpty, !isRecording { timer?.invalidate(); timer = nil }
    }

    /// Host-Ticks je Puls bei `bpm` — dieselbe Rechnung wie der Takt-Thread für die Anker.
    static func pulseTicks(bpm: Double) -> Int { bpm > 0 ? Int(AudioLoopCore.hostTicksPerSecond * 2.5 / bpm) : 0 }

    func regions(_ settings: LinearAudioSettings, fpp: Double) -> [AudioRegionMap.Region] {
        settings.regions.filter(\.isValid).map { reg in
            let id = files.register(URL(fileURLWithPath: reg.file))
            return AudioRegionMap.Region(songStart: reg.songFrames(framesPerPulse: fpp), length: reg.length,
                                         file: id, fileOffset: reg.offset, gain: reg.gain,
                                         fadeIn: reg.fadeIn, fadeOut: reg.fadeOut)
        }
    }

    // Kartenpfad (R49-03): Cue-Enden und `runEnd` bleiben offen — die Ausgabe begrenzt die bestätigte Host-Kante; eine
    // Vorladegrenze aus der Nennrate könnte bei abweichender Geräteuhr gültige Frames abschneiden.

    /// Regionen in Kartenframes (Kartenpfad): Startpuls einmal über die Karte; Länge, Dateiversatz und Blenden bleiben
    /// Frames. Eine Region, deren Lage die Karte nicht abbilden kann, entfällt (gezählt über den Leerlauf).
    func mappedRegions(_ settings: LinearAudioSettings, map: TempoMap) -> [AudioRegionMap.Region] {
        settings.regions.filter(\.isValid).compactMap { reg in
            guard let start = map.frame(atPulse: reg.start, sampleRate: rate), let s = Int(exactly: start) else {
                unmappedRegions &+= 1; return nil
            }
            let id = files.register(URL(fileURLWithPath: reg.file))
            return AudioRegionMap.Region(songStart: s, length: reg.length, file: id, fileOffset: reg.offset, gain: reg.gain,
                                         fadeIn: reg.fadeIn, fadeOut: reg.fadeOut)
        }
    }

    /// Ziele: Startposition, Cycle-Anfang, Song-Anfang bei Schleife — je Lage einmal. Ende je Ziel: Ende der
    /// Folge, die dort beginnt (Cycle-Ende oder Stückende). `runEnd` der Hauptfolge entsprechend. `frame`: Song-Puls →
    /// Stückframe (ein Tempo oder Karte).
    /// `frame` nil = Lage nicht abbildbar (Karte): kein Ziel dort, gezählt in `unmappedCues` (R47-07); ein nicht
    /// abbildbares Stückende lässt die Hauptfolge offen.
    /// `endFrame`: Ende einer Folge (Cue-Ende, `runEnd`) als exklusive Vorladegrenze; ohne = wie `frame`.
    private func applyCues(_ s: LinearSource, _ tl: LinearTimeline?, frame fm: (Int) -> Int?,
                           endFrame em: ((Int) -> Int?)? = nil) {
        func f(_ p: Int) -> Int { if let x = fm(p) { return x }; unmappedCues &+= 1; return Int.max }
        func fe(_ p: Int) -> Int { if let em { if let x = em(p) { return x }; unmappedCues &+= 1; return Int.max }; return f(p) }
        guard let tl else {
            for k in 0..<AudioStreamTrack.cueSlots { s.track.setCue(slot: k, start: nil) }
            s.track.runEnd.store(Int.max, ordering: .relaxed)
            return
        }
        let total = fe(max(0, tl.totalPulses))
        func end(from p: Int) -> Int {
            if let c = tl.cycle, p < c.upperBound, p >= c.lowerBound { return fe(c.upperBound) }
            return tl.songLoops || tl.totalPulses <= 0 ? Int.max : max(f(p), total)
        }
        var want: [(Int, Int)] = []
        func add(_ p: Int) {
            let x = f(p)
            if x != Int.max, !want.contains(where: { $0.0 == x }) { want.append((x, end(from: p))) }
        }
        add(tl.startPulse)
        if let c = tl.cycle { add(c.lowerBound) }
        if tl.songLoops { add(0) }
        for k in 0..<AudioStreamTrack.cueSlots {
            let cur = s.track.cue(k)
            if k < want.count {
                if cur?.start != want[k].0 || cur?.end != want[k].1 { s.track.setCue(slot: k, start: want[k].0, end: want[k].1) }
            } else if cur != nil {
                s.track.setCue(slot: k, start: nil)
            }
        }
        // Hauptfolge bis zum Stückende (Schleife: der Sprung an den Anfang ist ein Ziel). Nicht das Cycle-Ende: ein Positionieren in den Cycle
        // gilt erst am Taktstrich, bis dahin läuft die alte Folge weiter (Codex R9b-05).
        s.track.runEnd.store(tl.totalPulses > 0 ? total : Int.max, ordering: .relaxed)
    }

    #if DEBUG
    /// Prüfstand: Lesedurchgänge, bis nichts mehr ansteht (höchstens `max`).
    func _readerDrain(max: Int = 64) { for _ in 0..<max { if (reader?.pass() ?? 0) == 0 { break } } }
    func _source(for id: UUID) -> LinearSource? { bindings[id].flatMap { sources[$0.slot] } }
    #endif
}
