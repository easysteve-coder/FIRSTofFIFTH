import Testing
import Foundation
import AVFoundation
import Atomics
@testable import VintageSequencer

// Durchgängiger Prüfstand der linearen Wiedergabe mit Tempokarte (Etappe 8a Schritt 3, Codex 49):
// play() → prepareSession → Tick → LinearAudioController → LinearSource → AudioStreamReader, mit künstlicher Geräteuhr.
// Die Sollwerte rechnet der Prüfstand unabhängig vom Programm: aus Abschnitten (Takte, Taktart, BPM), Cycle und Schleife
// die Folge der Song-Pulse je Sitzungspuls, daraus das Zeitraster (Pulsdauer nach dem Tempo des Abschnitts) und je
// Ausgabezeit die Lage im Stück (Sekunden des Stücks bis zum Puls + verstrichene Zeit). Der Gerätecallback des Racks ist
// abgeschaltet; nur der Prüfstand ruft die Quelle.

private let tps = AudioLoopCore.hostTicksPerSecond

private func benchValue(_ i: Int) -> Float { Float(i % 1_000_000) * 1e-6 + 1e-3 }

private func benchFile(frames: Int, rate: Double) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("fof-bench-\(UUID().uuidString).caf")
    let f = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
                                                        AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 32,
                                                        AVLinearPCMIsFloatKey: true],
                            commonFormat: .pcmFormatFloat32, interleaved: false)
    let chunk = 65_536
    let buf = try #require(AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(chunk)))
    var pos = 0
    while pos < frames {
        let k = min(chunk, frames - pos)
        for i in 0..<k { buf.floatChannelData![0][i] = benchValue(pos + i); buf.floatChannelData![1][i] = -benchValue(pos + i) }
        buf.frameLength = AVAudioFrameCount(k)
        try f.write(from: buf)
        pos += k
    }
    return url
}

@MainActor @Suite(.serialized) struct LinearMapBenchTests {

    struct Section { var bars: Int; var bpm: Double; var meter = TimeSignature.common }

    struct Result {
        var wrong = 0, firstWrong = -1, audibleAfterEnd = 0, silentInside = 0
        var recordsOffGrid = 0, records = 0, endRecords = 0
        /// Belegfolge (Codex 58): fehlende/verlorene, falsche Art, falsche Dauer/Sitzung/Sprungzählung, Belege nach dem Ende.
        var lostRecords = 0, sequenceErrors: [String] = [], afterEnd = 0
        var compared = 0, expected = 0
        var counters: [String: Int] = [:]
    }

    /// Unabhängiges Modell: Song-Puls je Sitzungspuls und Sekunden des Stücks je Song-Puls.
    struct Model {
        var seq: [Int] = []          // Song-Puls je Sitzungspuls; seq.count = Pulse bis zum Ende
        var songSec: [Double] = []   // Sekunden des Stücks am Anfang jedes Song-Pulses (0…total)
        var dur: [Double] = []       // Dauer jedes Song-Pulses in Sekunden
        var sceneOf: [Int] = []      // Abschnitt je Song-Puls
        var forced: Set<Int> = []    // Sitzungspulse mit ausgeführtem Locate: Sprung, auch wenn die Lage stetig wäre

        init(_ sections: [Section], cycle: (Int, Int)?, loops: Bool, maxPulses: Int, startBar: Int = 0,
             locates: [(atPulse: Int, bar: Int)] = []) {
            var barStart: [Int] = []
            var p = 0
            for (k, s) in sections.enumerated() {
                let ppb = 96 * s.meter.numerator / s.meter.denominator
                for _ in 0..<s.bars { barStart.append(p); p += ppb }
                for _ in 0..<(s.bars * ppb) { sceneOf.append(k) }
            }
            let total = p
            barStart.append(total)
            songSec = [0]
            for q in 0..<total {
                let d = 60 / (sections[sceneOf[q]].bpm * 24)
                dur.append(d); songSec.append(songSec.last! + d)
            }
            var c = cycle.map { (barStart[$0.0], barStart[$0.1]) }
            var sp = barStart[startBar]
            if let cc = c, sp >= cc.1 { c = nil }                  // Eintritt hinter dem Cycle-Ende: Cycle gilt nicht
            while seq.count < maxPulses {
                // Mehrere Aufträge für denselben Puls: der letzte ersetzt die früheren.
                if let l = locates.last(where: { $0.atPulse == seq.count }) { sp = barStart[l.bar]; forced.insert(seq.count) }
                seq.append(sp)
                var nx = sp + 1
                if let c, sp < c.1, nx == c.1 { nx = c.0 }
                if nx == total { if loops { nx = 0 } else { break } }
                sp = nx
            }
        }
    }

    /// Ein Lauf. `chunk`: Frames je Gerätecallback, `phase`: Versatz der Geräteuhr gegen P0 in Host-Ticks (auch zwischen
    /// zwei Frames). `stopAt`: lokaler Stopp am Sitzungspuls plus Versatz in Ticks (echter Stopppfad).
    private func run(_ sections: [Section], cycle: (Int, Int)? = nil, loops: Bool = false, maxPulses: Int = 100_000,
                     chunk: Int, phase: Double, stopAt: (pulse: Int, extra: Double)? = nil,
                     rate forcedRate: Double? = nil, manualReader: Bool = false, startBar: Int = 0,
                     locates: [(callAt: Int, atPulse: Int, bar: Int)] = []) throws -> Result {
        let rig = try Rig(sections, cycle: cycle, loops: loops, rate: forcedRate, manualReader: manualReader)
        defer { rig.close() }
        return try rig.session(maxPulses: maxPulses, chunk: chunk, phase: phase, stopAt: stopAt, startBar: startBar,
                               locates: locates)
    }

    /// Aufbau einer Engine mit einer linearen Spur (ohne Gerätecallback) und einer Rampendatei; darauf beliebig viele
    /// Sitzungen nacheinander (`session`).
    @MainActor final class Rig {
        let e = SequencerEngine()
        let sections: [Section], cycle: (Int, Int)?, loops: Bool
        let src: LinearSource
        let rate: Double, tpf: Double
        let url: URL
        var counterBase: [String: Int] = [:]
        /// Durchgehender Lesecursor über alle Sitzungen (R60-01): zwischen zwei Sitzungen darf kein Beleg entstehen.
        var cursor: UInt64?
        /// Identitäten der bisherigen Sitzungen: jede neue muss sich in Sitzung und Kartenfassung unterscheiden.
        var seen: [(session: UInt32, map: UInt64)] = []

        init(_ sections: [Section], cycle: (Int, Int)?, loops: Bool, rate forcedRate: Double?, manualReader: Bool) throws {
            self.sections = sections; self.cycle = cycle; self.loops = loops
            e.sceneTemposEnabled = true
            var scenes: [SongScene] = []
            for (k, s) in sections.enumerated() {
                e.patterns[k].timeSignature = s.meter
                var sc = SongScene(pattern: k, bars: s.bars); sc.bpm = s.bpm; scenes.append(sc)
            }
            var song = Song(scenes: scenes, enabled: true, loops: loops)
            if let cycle { song.cycle = SongCycle(startBar: cycle.0, endBar: cycle.1, enabled: true) }
            e.replaceSong(song)
            e.setBPM(sections[0].bpm)
            e.setClockMode(.internal)
            e._detachClockSource()
            // Der Prüfstand ist von Anfang an einziger Aufrufer der Quelle (R50-04): ohne Gerätecallback angelegt.
            e.rack.linear._sourcesDetached = true
            e.rack.linear._forcedRate = forcedRate
            e.rack.linear._manualReader = manualReader
            let id = try #require(e.rack.addLinearChannel(name: "Bench"))
            src = try #require(e.rack.linear._source(for: id))
            let attached = src.deviceEnabled.load(ordering: .relaxed)
            try #require(!attached)
            rate = e.rack.linear.rate
            try #require(rate > 0)
            if let forcedRate { try #require(rate == forcedRate, "Prüfstandsrate übernommen") }
            tpf = tps / rate
            let full = Model(sections, cycle: nil, loops: false, maxPulses: 1_000_000)
            // Die Datei endet am Songende (Z1a, v1.20.388): Material dahinter verlängert das Stück um einen stillen
            // Nachlauf, statt abgeschnitten zu werden — der Prüfstand misst das Ende der Abschnitte.
            let fileFrames = Int(full.songSec.last! * rate) + 4      // Rundungsreserve, unter einem MIDI-Tick
            url = try benchFile(frames: fileFrames, rate: rate)
            e.rack.setLinearSettings(LinearAudioSettings(regions: [
                AudioRegionRef(file: url.path, start: 0, length: fileFrames, sampleRate: rate)]), for: id)
            cursor = e.songPulseRing.latestSeq                 // Prüfzeitraum beginnt mit dem fertigen Aufbau (R61-02)
        }

        /// Abbau; auch der letzte Abschluss darf keinen Beleg mehr schreiben (R61-02).
        func close() {
            e.stop()
            if let c = cursor { #expect(e.songPulseRing.latestSeq == c, "Belege nach dem letzten Abschluss") }
            try? FileManager.default.removeItem(at: url)
        }

        func counters() -> [String: Int] {
            [
                "underrun": src.track.underrunFrames.load(ordering: .relaxed),
                "slip": src.slipFrames.load(ordering: .relaxed),
                "unconfirmed": src.unconfirmedFrames.load(ordering: .relaxed),
                "noBase": src.noBaseFrames.load(ordering: .relaxed),
                "scanLimit": src.scanLimitFrames.load(ordering: .relaxed),
                "mapMiss": src.mapMissFrames.load(ordering: .relaxed),
                "mapBusy": src.mapBusyFrames.load(ordering: .relaxed),
                "noMap": src.track.tempoMissFrames.load(ordering: .relaxed),
                "mapFaults": e.mapFaultCount,
            ]
        }

        /// Eine Sitzung. `chunk`: Frames je Gerätecallback, `phase`: Versatz der Geräteuhr gegen P0 in Host-Ticks (auch
        /// zwischen zwei Frames). `stopAt`: lokaler Stopp am Sitzungspuls plus Versatz in Ticks (echter Stopppfad).
        /// Zähler als Zuwachs dieser Sitzung.
        func session(maxPulses: Int = 100_000, chunk: Int, phase: Double, stopAt: (pulse: Int, extra: Double)? = nil,
                     startBar: Int = 0, locates: [(callAt: Int, atPulse: Int, bar: Int)] = []) throws -> Result {
            counterBase = counters()
            e.songState.startBar = startBar
            let m = Model(sections, cycle: cycle, loops: loops, maxPulses: maxPulses, startBar: startBar,
                          locates: locates.map { ($0.atPulse, $0.bar) })
            // Raster in ganzen Host-Ticks: dieselben Werte bekommt der Tick, dieselben entscheiden das Soll.
            let t0 = (Double(mach_absolute_time()) + tps * 30).rounded()
            var exact = t0
            var grid: [Double] = [t0]
            for sp in m.seq { exact += tps * m.dur[sp]; grid.append(exact.rounded()) }
            var endK = m.seq.count                      // Sitzungspulse bis zum Ende (exklusiv)
            var endT = grid[endK]
            if let st = stopAt { endT = (grid[st.pulse] + st.extra).rounded(); endK = st.pulse }
            var res = Result()
            func fail(_ t: String) { if res.sequenceErrors.count < 8 { res.sequenceErrors.append(t) } }
            res.expected = Int(((endT - t0) / tps * rate).rounded())
            let ring = e.songPulseRing
            var lastSeq = ring.latestSeq
            if let c = cursor, c != lastSeq { fail("\(lastSeq &- c) Belege zwischen den Sitzungen") }
            e.play()
            let session = e._transportSession              // Identität dieser Testsitzung (Codex 59)
            // Kartenfassung als Soll von der Engine (R61-03), festgehalten nach `play()`; die Ablage der Quelle muss sie
            // tragen, und jede Sitzung bekommt eine neue, größere Fassung.
            let v = try #require(e.sessionTempoMap?.version, "Sitzungskarte erfasst")
            try #require(v != 0 && src.mapView.currentVersion == v, "Karte vor dem ersten Tick abgelegt")
            if seen.contains(where: { $0.session == session }) || (seen.last.map { v <= $0.map } ?? false) {
                fail("Identität wiederholt oder Fassung nicht steigend")
            }
            seen.append((session, v))
            func stable() { if e.sessionTempoMap?.version != v || src.mapView.currentVersion != v { fail("Fassung im Lauf gewechselt") } }
            let l = UnsafeMutablePointer<Float>.allocate(capacity: chunk), r = UnsafeMutablePointer<Float>.allocate(capacity: chunk)
            defer { l.deallocate(); r.deallocate() }
            // Stillstand vor P0: Ziele vorbereiten.
            for _ in 0..<30 { src.render(host: 1, frames: chunk, tpf: tpf, l: l, r: r); e.rack.linear._readerDrain() }
            let adv = Double(src.outputAdvance.load(ordering: .relaxed))
            let cb0 = t0 - 1_000 * tpf + phase - adv
            let lookahead = tps * 0.01
            var ticked = 0, kSeg = 0
            var anchor: (j: Int, frame: Int)?
            var k = 0
            // Belege laufend abholen, bevor der Ring (512 Plätze) sie überschreibt.
            var collected: [SongPulseRecord] = []
            func collect() {
                let now = ring.latestSeq
                guard now > lastSeq else { return }
                for q in (lastSeq + 1)...now { if let x = ring.record(q) { collected.append(x) } else { res.lostRecords += 1 } }
                lastSeq = now
            }
            while true {
                let start = cb0 + Double(k * chunk) * tpf
                if start > endT + tps * 0.3 { break }
                let host = UInt64(start.rounded())
                // Der Tick läuft der Ausgabe voraus.
                while ticked < grid.count, e.isPlaying, grid[ticked] <= start + Double(chunk) * tpf + adv + lookahead {
                    for lc in locates where ticked == lc.callAt { e._locateSong(bar: lc.bar, atPulse: lc.atPulse) }  // Bedienschritt
                    if e.clockTick(at: UInt64(grid[ticked].rounded())).bpm <= 0, ticked < m.seq.count {
                        fail("Tick \(ticked) abgewiesen")
                    }
                    ticked += 1
                }
                // Stoppbefehl, wenn die Ausgabe die Kante erreicht; der Tick ist dann schon darüber hinaus (wie im Programm).
                if stopAt != nil, e.isPlaying, start + Double(chunk) * tpf + adv >= endT - tps * 0.005 {
                    stable()                                   // Stabilität im Lauf, vor dem Stopp
                    e._stopClock = UInt64(endT)
                    e.stop()
                }
                e.rack.linear._readerDrain()
                l.update(repeating: 0, count: chunk); r.update(repeating: 0, count: chunk)
                src.render(host: host, frames: chunk, tpf: tpf, l: l, r: r)
                for i in 0..<chunk {
                    let j = k * chunk + i
                    let t = Double(host) + adv + Double(i) * tpf
                    if t < grid[0] { if l[i] != 0 || r[i] != 0 { res.wrong += 1 }; continue }
                    if t >= endT { if l[i] != 0 || r[i] != 0 { res.audibleAfterEnd += 1 }; continue }
                    while kSeg + 1 < grid.count, grid[kSeg + 1] <= t {
                        kSeg += 1
                        if kSeg < m.seq.count, m.seq[kSeg] != m.seq[kSeg - 1] + 1 { anchor = nil }   // Sprung: neuer Bezug
                    }
                    let pos = m.songSec[m.seq[kSeg]] + (t - grid[kSeg]) / tps
                    if anchor == nil { anchor = (j, Int((pos * rate).rounded())) }
                    let want = benchValue(anchor!.frame + j - anchor!.j)
                    res.compared += 1
                    if l[i] == 0 { res.silentInside += 1 }
                    if l[i] != want || r[i] != -want {
                        res.wrong += 1
                        if res.firstWrong < 0 { res.firstWrong = j }
                    }
                }
                collect()
                k += 1
            }
            // Naturende: weitere Ticks nach T dürfen keinen Beleg und keinen Anschlag mehr erzeugen.
            if stopAt == nil {
                // Der Transport läuft noch (Main schließt erst zeitgesteuert ab): die Ticks erreichen den Tick-Kern.
                for q in 0..<12 {
                    if !e.isPlaying || e._transportSession != session { fail("Folgetick \(q) ohne laufende Sitzung") }
                    _ = e.clockTick(at: UInt64(endT + Double(q + 1) * tps * 0.02))
                }
                collect()
            }
            // Belegfolge gegen das unabhängige Modell (Codex 58): der k-te reguläre Beleg ist Sitzungspuls k — Zeit auf dem
            // Raster (±1 Host-Tick), Song-Puls, Art (Einstieg, Sprung bei Unstetigkeit oder ausgeführtem Locate, Abschnitt
            // bei Abschnittswechsel, sonst Puls), Pulsdauer, Sitzung und Kartenfassung dieser Testsitzung, Sprungzählung +1
            // je Sprung, keine Lücke; dann höchstens ein Ende (Dauer 0, letzte Sprungzählung, keine Lücke) und danach
            // nichts mehr, auch keine fremde Fassung.
            collect()                                      // letzte Abholung; alles danach fällt am Cursor auf
            if stopAt == nil { stable() }                  // Naturende: Sitzung läuft bis zum Abbau
            if let x = collected.first(where: { $0.map != v || $0.session != session }) { fail("fremder Beleg \(x)") }
            var jumps: UInt32 = 0, ended = false
            for (q, x) in collected.enumerated() {
                if ended { res.afterEnd += 1; continue }
                if x.kind == .end || x.kind == .fault {
                    ended = true; res.endRecords += 1
                    if x.session != session || x.jump != jumps || x.gap || x.pulseTicks != 0 { fail("Endbeleg \(x)") }
                    if x.kind == .fault || abs(Double(x.host) - endT) > 1 || x.songPulse != m.seq[endK - 1] + 1 {
                        res.recordsOffGrid += 1; fail("Ende \(x)")
                    }
                    continue
                }
                res.records += 1
                guard q < m.seq.count, q < grid.count else { fail("Beleg \(q) hinter dem Modell"); continue }
                if abs(Double(x.host) - grid[q]) > 1 || x.songPulse != m.seq[q] { res.recordsOffGrid += 1 }
                if x.session != session { fail("Sitzung bei \(q)") }
                if x.gap { fail("Lücke bei \(q)") }
                if !(abs(x.pulseTicks - tps * m.dur[m.seq[q]]) <= 1e-3) { fail("Pulsdauer bei \(q): \(x.pulseTicks)") }
                let want: Set<SongPulseRecord.Kind>
                if q == 0 { want = [.entry] }
                else if m.seq[q] != m.seq[q - 1] + 1 || m.forced.contains(q) { want = [.jump]; jumps &+= 1 }
                else if m.sceneOf[m.seq[q]] != m.sceneOf[m.seq[q - 1]] { want = [.section] }
                else { want = [.pulse] }
                if !want.contains(x.kind) { fail("Art bei \(q): \(x.kind), erwartet \(want)") }
                if x.jump != jumps { fail("Sprungzählung bei \(q): \(x.jump), erwartet \(jumps)") }
            }
            if res.records != min(ticked, m.seq.count) { fail("reguläre Belege \(res.records), getickt \(ticked)") }
            cursor = lastSeq
            let now = counters()
            res.counters = now.mapValues { $0 }
            for (key, value) in now { res.counters[key] = value - (counterBase[key] ?? 0) }
            return res
        }
    }

    /// `ends`: erwartete Zahl der Endbelege (Naturende 1, lokaler Stopp 0).
    private func check(_ res: Result, ends: Int) {
        #expect(abs(res.compared - res.expected) <= 1, "verglichen \(res.compared) von \(res.expected)")
        #expect(res.wrong == 0, "falsche Samples: \(res.wrong), erstes bei \(res.firstWrong)")
        #expect(res.silentInside == 0, "stille Samples im Lauf: \(res.silentInside)")
        #expect(res.audibleAfterEnd == 0, "hörbar nach dem Ende: \(res.audibleAfterEnd)")
        #expect(res.records > 0 && res.recordsOffGrid == 0, "Belege neben der Sollzeit: \(res.recordsOffGrid) von \(res.records)")
        #expect(res.endRecords == ends, "Endbelege: \(res.endRecords), erwartet \(ends)")
        #expect(res.lostRecords == 0 && res.afterEnd == 0 && res.sequenceErrors.isEmpty,
                "verloren \(res.lostRecords), nach dem Ende \(res.afterEnd): \(res.sequenceErrors)")
        #expect(res.counters.values.allSatisfy { $0 == 0 }, "\(res.counters)")
    }

    /// Tempokante in beide Richtungen und extrem (20 ↔ 300 BPM), verschiedene Callback-Größen, Geräteuhr auf und zwischen
    /// den Frames: jedes Sample zwischen P0 und dem Songende ist der Dateiframe der verstrichenen Zeit, davor und danach
    /// Stille; Belege auf der Sollzeit; keine Zähler.
    @Test(arguments: [(120.0, 60.0), (60.0, 120.0), (20.0, 300.0), (300.0, 20.0)], [(512, 0.0), (128, 123.0), (1_000, 377.0)])
    func benchPlaysEverySampleAcrossTheTempoEdge(tempi: (Double, Double), cb: (Int, Double)) throws {
        let bars = tempi.0 <= 20 || tempi.1 <= 20 ? 1 : 2
        check(try run([Section(bars: bars, bpm: tempi.0), Section(bars: bars, bpm: tempi.1)], chunk: cb.0, phase: cb.1), ends: 1)
    }

    /// Taktart- und Tempowechsel zugleich (4/4 bei 120 → 3/4 bei 97 BPM → 7/8 bei 140 BPM).
    @Test(arguments: [(512, 0.0), (300, 211.0)])
    func benchFollowsMeterAndTempoChanges(cb: (Int, Double)) throws {
        check(try run([Section(bars: 2, bpm: 120), Section(bars: 2, bpm: 97, meter: TimeSignature(numerator: 3, denominator: 4)),
                       Section(bars: 2, bpm: 140, meter: TimeSignature(numerator: 7, denominator: 8))],
                      chunk: cb.0, phase: cb.1), ends: 1)
    }

    /// Cycle über die Tempokante (Takt 1–3 von 120 → 60): jeder Rücksprung setzt am Cycle-Anfang fort, ohne Lücke —
    /// das Ziel ist vorbereitet. Beendet mit lokalem Stopp nach drei Durchgängen.
    @Test(arguments: [(512, 0.0), (128, 77.0)])
    func benchCyclesAcrossTheTempoEdge(cb: (Int, Double)) throws {
        let secs = [Section(bars: 2, bpm: 120), Section(bars: 2, bpm: 60)]
        let m = Model(secs, cycle: (1, 3), loops: false, maxPulses: 96 + 3 * 192 + 40)
        check(try run(secs, cycle: (1, 3), maxPulses: m.seq.count, chunk: cb.0, phase: cb.1, stopAt: (m.seq.count - 20, 0)), ends: 0)
    }

    /// Song-Schleife über zwei Abschnitte mit verschiedenen Tempi: an der Naht weiter am Songanfang, ohne Lücke.
    @Test(arguments: [(512, 0.0), (128, 300.0)])
    func benchLoopsTheSongSeamlessly(cb: (Int, Double)) throws {
        let secs = [Section(bars: 1, bpm: 120), Section(bars: 1, bpm: 90)]
        check(try run(secs, loops: true, maxPulses: 3 * 192 + 50, chunk: cb.0, phase: cb.1, stopAt: (3 * 192 + 30, 500)), ends: 0)
    }

    /// Lokaler Stopp mitten im langsamen Abschnitt, Befehlszeit zwischen zwei Samples, gewonnen vor dem Callback, der die
    /// Kante enthält: bis dahin jedes Sample, danach keines. (Der Stopp während des Mischens: Quelltests in LinearAudioTests.)
    @Test(arguments: [(512, 0.0), (128, 123.0)])
    func benchStopsExactlyAtTheStopEdge(cb: (Int, Double)) throws {
        check(try run([Section(bars: 1, bpm: 120), Section(bars: 2, bpm: 60)], chunk: cb.0, phase: cb.1, stopAt: (150, 1_234.5)), ends: 0)
    }

    /// Codex 50, Nachweis 1: 44,1 kHz (gebrochene Host-Ticks je Frame) im ganzen Ablauf, Lese-Thread nur über
    /// `_readerDrain` (feste Reihenfolge Tick → Lesen → Callback), dazu 48 kHz deterministisch zum Vergleich.
    /// Tempokante bei 97 BPM, Callback-Größen mit und ohne interne Teilung (> 4096 Frames), Phase zwischen zwei Frames.
    @Test(arguments: [44_100.0, 48_000.0], [(512, 0.0), (300, 211.0), (6_000, 377.0)])
    func benchIsExactAt441kHzWithAManualReader(rate: Double, cb: (Int, Double)) throws {
        let res = try run([Section(bars: 2, bpm: 97), Section(bars: 2, bpm: 140, meter: TimeSignature(numerator: 3, denominator: 4))],
                          chunk: cb.0, phase: cb.1, rate: rate, manualReader: true)
        check(res, ends: 1)
    }

    /// Dasselbe mit Stopp mitten im zweiten Abschnitt, 44,1 kHz, Lese-Thread manuell.
    @Test(arguments: [(512, 0.0), (6_000, 99.5)])
    func benchStopsExactlyAt441kHz(cb: (Int, Double)) throws {
        check(try run([Section(bars: 1, bpm: 97), Section(bars: 2, bpm: 61)], chunk: cb.0, phase: cb.1,
                      stopAt: (150, 1_234.5), rate: 44_100, manualReader: true), ends: 0)
    }

    /// Codex 50, Nachweis 3: Start mitten im Stück (Takt 1, im langsamen Abschnitt nach der Tempokante) — jedes Sample ab
    /// P0 ist der Dateiframe der Stücklage dort.
    @Test(arguments: [44_100.0, 48_000.0])
    func benchStartsInTheMiddleOfTheSong(rate: Double) throws {
        check(try run([Section(bars: 1, bpm: 120), Section(bars: 2, bpm: 77)], chunk: 512, phase: 31, rate: rate,
                      manualReader: true, startBar: 2), ends: 1)
    }

    /// Codex 50, Nachweis 3: Positionieren während der Wiedergabe über die Tempokante — zurück (Start Takt 2 bei 60 BPM,
    /// am Sitzungspuls 96 auf Takt 0 bei 120 BPM; Stopp danach) und nach vorn (Start Takt 0, am Puls 96 auf Takt 3 bei
    /// 60 BPM; natürliches Ende). Das Ziel ist vorbereitet; jedes Sample folgt der neuen Lage ohne Lücke.
    @Test(arguments: [(callAt: 40, bar: 0, start: 2, stop: true), (callAt: 20, bar: 3, start: 0, stop: false)])
    func benchLocatesAcrossTheTempoEdge(l: (callAt: Int, bar: Int, start: Int, stop: Bool)) throws {
        check(try run([Section(bars: 2, bpm: 120), Section(bars: 2, bpm: 60)], maxPulses: 500, chunk: 512, phase: 0,
                      stopAt: l.stop ? (400, 0) : nil, rate: 44_100, manualReader: true, startBar: l.start,
                      locates: [(l.callAt, 96, l.bar)]), ends: l.stop ? 0 : 1)
    }

    /// Codex 50, Nachweis 3: ersetzter Locate — zuerst auf Takt 3, dann (vor der Ausführung) auf Takt 1, beide für
    /// Sitzungspuls 96. Es gilt der zweite; jedes Sample folgt ihm. Takt 1 beginnt genau bei Puls 96: die Lage ist stetig,
    /// der Beleg trotzdem ein Sprung (Bedienschritt).
    @Test func benchFollowsAReplacedLocate() throws {
        check(try run([Section(bars: 2, bpm: 120), Section(bars: 2, bpm: 60)], maxPulses: 500, chunk: 512, phase: 0,
                      rate: 44_100, manualReader: true, locates: [(20, 96, 3), (60, 96, 1)]), ends: 1)
    }

    /// Codex 50, Nachweis 3: knapper Locate — der Auftrag kommt einen Puls vor seiner Ausführung (Puls 95 für 96).
    @Test(arguments: [44_100.0, 48_000.0])
    func benchFollowsALocateOnePulseAhead(rate: Double) throws {
        check(try run([Section(bars: 2, bpm: 120), Section(bars: 2, bpm: 60)], maxPulses: 500, chunk: 512, phase: 17,
                      rate: rate, manualReader: true, locates: [(95, 96, 3)]), ends: 1)
    }

    /// Codex 50, Nachweis 2: Stopp A → sofort Start B → Stopp B auf derselben Engine und Spur, B auch mit Start im
    /// Stück. Jede Sitzung für sich sampelgenau, mit eigener Belegfolge und ohne neue Zähler; danach eine dritte mit
    /// Naturende.
    @Test(arguments: [44_100.0, 48_000.0])
    func benchRunsSessionsBackToBack(rate: Double) throws {
        let rig = try Rig([Section(bars: 2, bpm: 120), Section(bars: 2, bpm: 60)], cycle: nil, loops: false, rate: rate,
                          manualReader: true)
        defer { rig.close() }
        check(try rig.session(chunk: 512, phase: 0, stopAt: (150, 777)), ends: 0)
        check(try rig.session(chunk: 300, phase: 55, stopAt: (100, 0), startBar: 1), ends: 0)
        check(try rig.session(chunk: 1_000, phase: 3, startBar: 2), ends: 1)
    }

    /// R60-01: langer Vorgänger (mehr Belege als das Suchbudget des Renderers) und danach eine neue Sitzung. Vor ihrem
    /// ersten Beleg ist sie still, ohne den Suchabbruch zu zählen; danach sampelgenau.
    @Test func benchStartsCleanlyAfterALongPredecessor() throws {
        let rig = try Rig([Section(bars: 4, bpm: 120), Section(bars: 4, bpm: 60)], cycle: nil, loops: false, rate: 48_000,
                          manualReader: true)
        defer { rig.close() }
        check(try rig.session(chunk: 512, phase: 0, stopAt: (600, 0)), ends: 0)
        #expect(rig.e.songPulseRing.latestSeq > UInt64(LinearSource.maxScan) + 30)
        check(try rig.session(chunk: 512, phase: 11, stopAt: (120, 0), startBar: 1), ends: 0)
        check(try rig.session(chunk: 4_096, phase: 0, startBar: 6), ends: 1)
    }

    /// R60-02: ersetzter Locate mit zwei unterscheidbaren, unstetigen Zielen (Takt 3, dann Takt 2, beide für Puls 96):
    /// Samples und Belege folgen nur dem zweiten.
    @Test func benchFollowsAReplacedLocateToADistinctTarget() throws {
        check(try run([Section(bars: 2, bpm: 120), Section(bars: 2, bpm: 60)], maxPulses: 500, chunk: 512, phase: 5,
                      rate: 48_000, manualReader: true, locates: [(20, 96, 3), (60, 96, 2)]), ends: 1)
    }
}
