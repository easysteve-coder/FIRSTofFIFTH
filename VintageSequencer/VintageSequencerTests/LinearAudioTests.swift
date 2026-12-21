import Testing
import Foundation
import AVFoundation
import Atomics
@testable import VintageSequencer

// Lineare Audiospur, Anbindung (v1.20.175): Lage aus den Taktankern, Sprung am Anker, Gleichlauf zur Hostuhr.
// Zeitbasis der Tests: 24 MHz Hostuhr, 48 kHz, 120 BPM → 500 Ticks je Frame, 500 000 Ticks und 1000 Frames je Puls.

private let tps = 24_000_000.0
private let tpfNominal = 500.0
private let pulseTicks = 500_000
private let fpp = 1_000.0

private func rampValue(_ i: Int) -> Float { Float(i % 1_000_000) * 1e-6 + 1e-3 }

private func rampFile(frames: Int, rate: Double = 48_000) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("fof-linear-\(UUID().uuidString).caf")
    let f = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
                                                        AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 32,
                                                        AVLinearPCMIsFloatKey: true],
                            commonFormat: .pcmFormatFloat32, interleaved: false)
    let chunk = 65_536
    let buf = try #require(AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(chunk)))
    var pos = 0
    while pos < frames {
        let k = min(chunk, frames - pos)
        for i in 0..<k { buf.floatChannelData![0][i] = rampValue(pos + i); buf.floatChannelData![1][i] = -rampValue(pos + i) }
        buf.frameLength = AVAudioFrameCount(k)
        try f.write(from: buf)
        pos += k
    }
    return url
}

/// Spielt eine Quelle gegen eine Folge von Takten (je 96 Pulse) mit gegebenen Song-Pulsen.
private final class LinearRig {
    let url: URL
    let files = AudioStreamFiles()
    let reader: AudioStreamReader
    let clock = BarClock()
    let source: LinearSource
    let l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>
    let h0: UInt64 = 1_000_000_000
    let fileID: Int
    let frames: Int

    init(frames: Int = 600_000) throws {
        url = try rampFile(frames: frames)
        reader = AudioStreamReader()
        source = LinearSource(config: AudioStreamConfig(), barClock: clock, files: files)
        _ = reader.add(source.track)
        let id = files.register(url)
        fileID = id
        self.frames = frames
        source.track.setRegions([.init(songStart: 0, length: frames, file: id, fileOffset: 0)], tempo: pulseTicks, framesPerPulse: fpp)
        source.tempo.set(pulseTicks: pulseTicks, framesPerPulse: fpp)
        l = .allocate(capacity: 8192); r = .allocate(capacity: 8192)
    }
    deinit { l.deallocate(); r.deallocate(); try? FileManager.default.removeItem(at: url) }

    /// Stillstand: Ziele vorbereiten.
    func prime() {
        for _ in 0..<6 { source.render(host: 1, frames: 512, tpf: tpfNominal, l: l, r: r); reader.pass() }
    }

    func start() { clock.beginSession() }

    /// Takt `bar` mit Song-Lage `songPulse` am Host-Zeitpunkt.
    func publish(bar: Int, host: UInt64, songPulse: Int) {
        clock.publish(bar: bar, host: host, pulse: bar * 96, barPulses: 96, pulseTicks: pulseTicks, songPulse: songPulse)
    }
}

@Suite(.serialized) struct LinearAudioTests {

    /// Lage aus den Taktankern: jeder Frame beider Kanäle ist der Song-Frame der Datei, über Taktgrenzen und
    /// Aufrufgrößen hinweg, ohne Ausfall und ohne Gleichlauf-Korrektur.
    @Test(arguments: [128, 512, 1_000]) func positionFollowsTheBarAnchors(chunk: Int) throws {
        let rig = try LinearRig()
        _ = rig.source.track.setCue(slot: 0, start: 0)
        rig.prime()
        rig.start()
        let barTicks = UInt64(96 * pulseTicks)
        var host = rig.h0, frame = 0, wrong = 0, bar = 0
        rig.publish(bar: 0, host: rig.h0, songPulse: 0)
        while frame < 300_000 {
            // Der Tick veröffentlicht den nächsten Takt rechtzeitig vor seinem Beginn.
            while rig.h0 &+ UInt64(bar + 1) * barTicks <= host &+ UInt64(Double(chunk) * tpfNominal) + barTicks / 2 {
                bar += 1; rig.publish(bar: bar, host: rig.h0 &+ UInt64(bar) * barTicks, songPulse: bar * 96)
            }
            rig.reader.pass()
            rig.l.update(repeating: 0, count: chunk); rig.r.update(repeating: 0, count: chunk)
            rig.source.render(host: host, frames: chunk, tpf: tpfNominal, l: rig.l, r: rig.r)
            for i in 0..<chunk where rig.l[i] != rampValue(frame + i) || rig.r[i] != -rampValue(frame + i) { wrong += 1 }
            frame += chunk
            host &+= UInt64(Double(chunk) * tpfNominal)
        }
        #expect(wrong == 0)
        #expect(rig.source.track.underrunFrames.load(ordering: .relaxed) == 0)
        #expect(rig.source.slipFrames.load(ordering: .relaxed) == 0)
    }

    /// Cycle über zwei Takte: am Anker springt die Song-Lage zurück; die Quelle teilt den Block dort,
    /// übernimmt das vorbereitete Ziel und spielt lückenlos weiter.
    @Test func cycleWrapAtTheAnchorIsSeamless() throws {
        let rig = try LinearRig()
        let cycleEnd = Int(192 * fpp)
        _ = rig.source.track.setCue(slot: 0, start: 0, end: cycleEnd)
        rig.source.track.runEnd.store(cycleEnd, ordering: .relaxed)
        rig.prime()
        rig.start()
        let barTicks = UInt64(96 * pulseTicks)
        var host = rig.h0, out = 0, wrong = 0, bar = 0
        rig.publish(bar: 0, host: rig.h0, songPulse: 0)
        let chunk = 700                                    // Blöcke liegen nicht auf den Taktgrenzen
        while out < 5 * cycleEnd {
            while rig.h0 &+ UInt64(bar + 1) * barTicks <= host &+ UInt64(Double(chunk) * tpfNominal) + barTicks / 2 {
                bar += 1; rig.publish(bar: bar, host: rig.h0 &+ UInt64(bar) * barTicks, songPulse: (bar % 2) * 96)
            }
            rig.reader.pass(); rig.reader.pass()
            rig.l.update(repeating: 0, count: chunk); rig.r.update(repeating: 0, count: chunk)
            rig.source.render(host: host, frames: chunk, tpf: tpfNominal, l: rig.l, r: rig.r)
            for i in 0..<chunk {
                let x = (out + i) % cycleEnd
                if rig.l[i] != rampValue(x) || rig.r[i] != -rampValue(x) { wrong += 1 }
            }
            out += chunk
            host &+= UInt64(Double(chunk) * tpfNominal)
        }
        #expect(wrong == 0)
        #expect(rig.source.track.underrunFrames.load(ordering: .relaxed) == 0)
    }

    /// Geräteuhr läuft 100 ppm schneller als die Hostuhr: die Quelle gleicht mit einzelnen Frames aus, bleibt
    /// höchstens zwei Frames neben der Lage der Anker und fällt nicht aus.
    @Test func driftIsCorrectedFrameByFrame() throws {
        let rig = try LinearRig()
        _ = rig.source.track.setCue(slot: 0, start: 0)
        rig.prime()
        rig.start()
        let barTicks = UInt64(96 * pulseTicks)
        let tpf = tpfNominal * (1 + 100e-6)
        var host = Double(rig.h0), bar = 0, maxErr = 0.0, frames = 0
        rig.publish(bar: 0, host: rig.h0, songPulse: 0)
        let chunk = 512
        while frames < 480_000 {
            while rig.h0 &+ UInt64(bar + 1) * barTicks <= UInt64(host) &+ barTicks / 2 {
                bar += 1; rig.publish(bar: bar, host: rig.h0 &+ UInt64(bar) * barTicks, songPulse: bar * 96)
            }
            rig.reader.pass()
            rig.l.update(repeating: 0, count: chunk); rig.r.update(repeating: 0, count: chunk)
            rig.source.render(host: UInt64(host), frames: chunk, tpf: tpf, l: rig.l, r: rig.r)
            // Gespielte Lage aus dem Rampenwert, Soll aus der Hostzeit.
            let played = Double(Int(((rig.l[0] - 1e-3) / 1e-6).rounded()))
            let ideal = (host - Double(rig.h0)) / Double(pulseTicks) * fpp
            if frames > 0 { maxErr = max(maxErr, abs(played - ideal)) }
            frames += chunk
            host += Double(chunk) * tpf
        }
        #expect(rig.source.slipFrames.load(ordering: .relaxed) > 20)
        #expect(maxErr <= 3)
        #expect(rig.source.track.underrunFrames.load(ordering: .relaxed) == 0)
    }

    /// Stillstand und Pattern-Modus (keine Song-Lage): still, nur Vorbereitung.
    @Test func silentWithoutSongPosition() throws {
        let rig = try LinearRig()
        rig.start()
        rig.clock.publish(bar: 0, host: rig.h0, pulse: 0, barPulses: 96, pulseTicks: pulseTicks, songPulse: -1)
        rig.l.update(repeating: 0, count: 512)
        rig.source.render(host: rig.h0 + 1_000, frames: 512, tpf: tpfNominal, l: rig.l, r: rig.r)
        #expect((0..<512).allSatisfy { rig.l[$0] == 0 })
        #expect(rig.source.track.underrunFrames.load(ordering: .relaxed) == 0)
    }

    /// Controller: Regionen in Pulsen werden mit derselben Zahl Frames je Puls abgebildet wie die Quelle sie
    /// erwartet; Ziele aus Startposition, Cycle und Song-Anfang, je Lage einmal.
    @Test func controllerMapsRegionsAndCues() throws {
        let c = LinearAudioController(barClock: BarClock())
        let s = c.source(slot: 3, rate: 48_000)
        let id = UUID()
        c.timeline = { LinearTimeline(bpm: 120, startPulse: 96, cycle: 96..<288, songLoops: true, totalPulses: 960) }
        c.occupy(id, slot: 3, settings: LinearAudioSettings(regions: [
            AudioRegionRef(file: "/tmp/x.caf", start: 48, length: 1_000, sampleRate: 48_000)]))
        #expect(s.tempo.read()?.framesPerPulse == 1_000)
        #expect(s.tempo.read()?.pulseTicks == LinearAudioController.pulseTicks(bpm: 120))
        let cues = (0..<AudioStreamTrack.cueSlots).compactMap { s.track.cue($0) }
        #expect(cues.map(\.start).sorted() == [0, 96_000])          // Start = Cycle-Anfang, einmal
        #expect(cues.first { $0.start == 96_000 }?.end == 288_000)
        #expect(s.track.runEnd.load(ordering: .relaxed) == 960_000)     // Stückende, nicht Cycle-Ende (R9b-05)
        c.vacate(id)
        #expect((0..<AudioStreamTrack.cueSlots).allSatisfy { s.track.cue($0) == nil })
    }

    // MARK: Aufnahme (v1.20.176)

    /// Scharf: zwei Dateien geöffnet, Eingang gebraucht. Ein fertiger Take wird Region an seiner Lage (in Pulsen,
    /// Länge in Frames); Entschärfen schließt den ungenutzten Schreiber und löscht seine leere Datei.
    @MainActor @Test func armingOpensFilesAndATakeBecomesARegion() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fof-rec-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let c = LinearAudioController(barClock: BarClock())
        c.recordFolder = { folder }
        _ = c.source(slot: 2, rate: 48_000)
        let id = UUID()
        c.timeline = { LinearTimeline(bpm: 120, startPulse: 0, cycle: nil, songLoops: false, totalPulses: 960) }
        c.channelName = { _ in "Gesang/1" }
        var takes: [AudioRegionRef] = []
        c.onTake = { _, r in takes.append(r) }
        c.occupy(id, slot: 2, settings: LinearAudioSettings(regions: []))
        #expect(!c.isInputNeeded)
        c.setArmed(id, true)
        #expect(c.isInputNeeded)
        let rec = try #require(c._recorder(slot: 2))
        let ready = WriterState.ready.rawValue
        #expect(rec.state.filter { $0.load(ordering: .relaxed) == ready }.count == 2)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(files.count == 2 && files.allSatisfy { $0.hasPrefix("Gesang-1 ") })
        // Wie der Render: Schreiber übernehmen, 4800 Frames schreiben, Take an Frame 24 000 abschließen.
        let i = try #require((0..<LinearRecorder.writerCount).first { rec.state[$0].load(ordering: .relaxed) == ready })
        #expect(rec.state[i].compareExchange(expected: ready, desired: WriterState.recording.rawValue, ordering: .relaxed).exchanged)
        let buf = [Float](repeating: 0.5, count: 4_800)
        buf.withUnsafeBufferPointer { p in
            rec.writers[i].push(l: p.baseAddress!, r: p.baseAddress!, frames: 4_800, session: rec.writers[i].currentSession)
        }
        rec.state[i].store(WriterState.ended.rawValue, ordering: .relaxed)
        rec.takes.push(LinearTake(writer: i, start: 24_000, framesPerPulse: 1_000, sampleRate: 48_000,
                                  armGeneration: rec.armed.load(ordering: .relaxed), sequence: 1))
        c.refresh()
        for _ in 0..<200 where takes.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(takes.count == 1)
        #expect(takes.first?.start == 24)                       // 1000 Frames je Puls bei 120 BPM, 48 kHz
        #expect(takes.first?.length == 4_800)
        #expect(takes.first.map { FileManager.default.fileExists(atPath: $0.file) } == true)
        c.setArmed(id, false)
        #expect(!c.isInputNeeded)                                // kein Take im Render: Eingang frei (R9f-05)
        for _ in 0..<200 where c.isRecording { try await Task.sleep(nanoseconds: 5_000_000); c.refresh() }
        #expect(!c.isRecording)
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(left.count == 1)                                 // nur der Take, leere Dateien gelöscht
    }

    /// Eingangsblöcke mit einer Rampe; Lage aus den Ankern minus Latenz. Nach jedem Block schließt der Test wie
    /// Main fertige Takes ab und öffnet einen neuen Schreiber. Ergebnis: je Take Startframe und Inhalt.
    @MainActor private func record(blocks: Int, chunk: Int, latencyFrames: Int, songPulse: (Int) -> Int,
                                   disarmAfter: Int? = nil, firstAnchorFrame: Int = 0,
                                   stopAtFrame: Int? = nil, mapVersion: UInt64 = 0, map: TempoMap? = nil,
                                   pulseTicksOf: ((Int) -> Int)? = nil, monitor: LinearInputMonitor? = nil,
                                   punch: LinearPunch = LinearPunch(bits: 0))
        async throws -> [(start: Int, samples: [Float], startPulse: Double)] {
        let clock = BarClock()
        let mv = LinearMapView()
        if let map { mv.set(map, rate: 48_000) }
        let rec = LinearRecorder(barClock: clock, mapView: mv, monitor: monitor)
        rec.punch.store(punch.bits, ordering: .releasing)
        rec.rate.store(48_000.0.bitPattern, ordering: .relaxed)
        rec.tempo.set(pulseTicks: pulseTicks, framesPerPulse: fpp)
        rec.outputLatencyTicks.store(Int(Double(latencyFrames) * tpfNominal), ordering: .relaxed)
        var urls: [URL?] = Array(repeating: nil, count: LinearRecorder.writerCount)
        func open(_ i: Int) throws {
            let u = FileManager.default.temporaryDirectory.appendingPathComponent("fof-take-\(UUID().uuidString).caf")
            try rec.writers[i].begin(url: u, sampleRate: 48_000)
            urls[i] = u
            rec.openGeneration[i].store(1, ordering: .relaxed)
            rec.openRate[i].store(48_000.0.bitPattern, ordering: .relaxed)
            rec.state[i].store(WriterState.ready.rawValue, ordering: .releasing)
        }
        try open(0); try open(1)
        var all: [URL] = []
        defer { for u in all { try? FileManager.default.removeItem(at: u) } }
        var out: [(Int, [Float], Double)] = []
        func collect() async throws {
            while let t = rec.takes.pop() {
                let r = await rec.writers[t.writer].finish()
                let u = try #require(urls[t.writer]); all.append(u)
                let f = try AVAudioFile(forReading: u, commonFormat: .pcmFormatFloat32, interleaved: false)
                let b = try #require(AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(max(1, r.frames))))
                try f.read(into: b)
                out.append((t.start, Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength))), t.startPulse))
                rec.state[t.writer].store(WriterState.closed.rawValue, ordering: .releasing)
                try open(t.writer)
            }
        }
        rec.armed.store(1, ordering: .releasing)
        clock.beginSession(mapVersion: mapVersion)
        let h0: UInt64 = 1_000_000_000
        let a0 = h0 &+ UInt64(Double(firstAnchorFrame) * tpfNominal)
        if let s = stopAtFrame { clock.stop(at: h0 &+ UInt64(Double(s) * tpfNominal)) }
        // Takte mit eigenem Tempo (Kartenlauf): Anker auf den aufsummierten Taktlängen.
        func ticks(_ k: Int) -> Int { pulseTicksOf?(k) ?? pulseTicks }
        func barStart(_ k: Int) -> UInt64 { (0..<max(0, k)).reduce(a0) { $0 &+ UInt64(96 * ticks($1)) } }
        var bar = -1
        func publishUpTo(_ h: UInt64) {
            while barStart(bar + 1) <= h &+ UInt64(96 * ticks(bar + 1)) / 2 {
                bar += 1
                clock.publish(bar: bar, host: barStart(bar), pulse: bar * 96, barPulses: 96,
                              pulseTicks: ticks(bar), songPulse: songPulse(bar))
            }
        }
        let buf = UnsafeMutablePointer<Float>.allocate(capacity: chunk)
        defer { buf.deallocate() }
        let chans = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: 2)
        defer { chans.deallocate() }
        chans[0] = buf; chans[1] = buf
        var host = h0 &+ UInt64(Double(latencyFrames) * tpfNominal)        // erster Frame entstand bei h0
        for k in 0..<blocks {
            if k == disarmAfter { rec.armed.store(0, ordering: .releasing) }
            for i in 0..<chunk { buf[i] = Float(k * chunk + i) }
            publishUpTo(host)
            rec.consume(host: host, frames: chunk, tpf: tpfNominal, sampleRate: 48_000, channels: chans, channelCount: 2)
            host &+= UInt64(Double(chunk) * tpfNominal)
            try await collect()
        }
        rec.armed.store(0, ordering: .releasing)
        rec.consume(host: host, frames: chunk, tpf: tpfNominal, sampleRate: 48_000, channels: chans, channelCount: 2)
        try await collect()
        for i in 0..<LinearRecorder.writerCount {
            _ = await rec.writers[i].finish()
            if let u = urls[i] { all.append(u) }
        }
        return out
    }

    // MARK: Aufnahme im Kartenlauf (v1.20.313)

    /// Karte: Takt 1 mit 120 BPM (1000 Frames je Puls), ab Puls 96 60 BPM (2000 Frames je Puls).
    private func rampMap(_ version: UInt64) -> TempoMap { TempoMap(version: version, tempi: [(0, 120), (96, 60)], totalPulses: 960) }
    private func rampTicks(_ songBar: Int) -> Int { songBar == 0 ? pulseTicks : 2 * pulseTicks }

    /// Ein Take läuft über den Tempowechsel hinweg lückenlos weiter und beginnt bei Puls 0.
    @MainActor @Test func mappedRecordingRunsAcrossATempoChange() async throws {
        let takes = try await record(blocks: 300, chunk: 512, latencyFrames: 0, songPulse: { $0 * 96 }, disarmAfter: 280,
                                     mapVersion: 5, map: rampMap(5), pulseTicksOf: rampTicks)
        #expect(takes.count == 1, "\(takes.map(\.start))")
        #expect(takes.first?.start == 0 && takes.first?.startPulse == 0)
        #expect(takes.first?.samples.count == 280 * 512, "über die Kante bei Frame 96 000")
        #expect(takes.first.map { t in t.samples.enumerated().allSatisfy { $0.element == Float($0.offset) } } == true)
    }

    /// Einstieg im dritten Takt: Lage und Startpuls aus der Karte (Puls 192 = 96 000 + 96 · 2000 = Frame 288 000;
    /// mit dem Tempo allein wäre es Frame 192 000).
    @MainActor @Test func mappedRecordingStartsAtTheMappedPosition() async throws {
        let takes = try await record(blocks: 100, chunk: 512, latencyFrames: 0, songPulse: { 192 + $0 * 96 }, disarmAfter: 90,
                                     mapVersion: 5, map: rampMap(5), pulseTicksOf: { _ in 2 * pulseTicks })
        #expect(takes.count == 1)
        #expect(takes.first?.start == 288_000 && takes.first?.startPulse == 192, "\(takes.map(\.start))")
        #expect(takes.first?.samples.count == 90 * 512)
    }

    /// Codex 73: Ein Tempo-Edit im Lauf stoppt die Kartensitzung; der Abschluss nimmt die Karte aus dem Zeitstrahl, bevor
    /// der letzte Eingangsblock ankommt. Die Aufnahmekarte bleibt, solange das Ankerfenster ihre Fassung trägt, und
    /// wechselt erst mit dem nächsten Sitzungsbeginn.
    @Test func recordMapOutlivesTheTimelineUntilTheNextSession() {
        let clock = BarClock()
        let c = LinearAudioController(barClock: clock)
        _ = c.source(slot: 1, rate: 48_000)
        var tl = LinearTimeline(bpm: 120, map: rampMap(5), startPulse: 0, cycle: nil, songLoops: false, totalPulses: 960)
        c.timeline = { tl }
        clock.beginSession(mapVersion: 5)
        c.refresh()
        #expect(c.recordMap.currentVersion == 5)
        tl.map = nil                                      // Stoppabschluss: Sitzungskarte gelöscht
        c.refresh()
        #expect(c.recordMap.currentVersion == 5, "Fenster trägt noch Fassung 5")
        clock.beginSession(mapVersion: 0)                 // nächste Sitzung ohne Karte
        c.refresh()
        #expect(c.recordMap.currentVersion == 0)
    }

    /// Karte einer anderen Fassung oder keine Karte: nichts aufgenommen.
    @MainActor @Test func mappedRecordingNeedsTheSessionsMap() async throws {
        let other = try await record(blocks: 50, chunk: 512, latencyFrames: 0, songPulse: { $0 * 96 },
                                     mapVersion: 5, map: rampMap(6), pulseTicksOf: rampTicks)
        #expect(other.isEmpty)
        let none = try await record(blocks: 50, chunk: 512, latencyFrames: 0, songPulse: { $0 * 96 },
                                    mapVersion: 5, map: nil, pulseTicksOf: rampTicks)
        #expect(none.isEmpty)
    }

    /// Gate am Eingang (v1.20.321): die Aufnahme nimmt den Eingang nach dem Gate. Der erste Eingangsframe ist 0 (Gate zu),
    /// danach öffnet es mit 1 ms Anstieg — die ersten Frames sind gedämpft, später ist alles wie der Eingang.
    @MainActor @Test func inputGateShapesTheRecording() async throws {
        let m = LinearInputMonitor()
        var g = GateSettings(); g.position = .input; g.thresholdDB = -80
        m.gate.apply(g, enabled: true)
        let takes = try await record(blocks: 40, chunk: 512, latencyFrames: 0, songPulse: { $0 * 96 }, disarmAfter: 30,
                                     monitor: m)
        let t = try #require(takes.first)
        #expect(t.samples[1] < 1, "Anstieg des Gates")
        #expect(abs(t.samples[2_000] - 2_000) < 0.01, "offen: praktisch unverändert")
        // Ohne Gate (aus): Frame für Frame wie der Eingang.
        let raw = try await record(blocks: 40, chunk: 512, latencyFrames: 0, songPulse: { $0 * 96 }, disarmAfter: 30,
                                   monitor: LinearInputMonitor())
        #expect(raw.first?.samples[1] == 1)
    }

    /// Take ab Song-Frame 0 (Latenz ausgeglichen), Inhalt Frame für Frame wie der Eingang, Länge bis zum Entschärfen.
    @MainActor @Test func recordingStartsAtTheSongPositionAndKeepsEveryFrame() async throws {
        let takes = try await record(blocks: 200, chunk: 512, latencyFrames: 300, songPulse: { $0 * 96 }, disarmAfter: 150)
        #expect(takes.count == 1)
        #expect(takes.first?.start == 0)
        #expect(takes.first?.samples.count == 150 * 512)
        #expect(takes.first.map { t in t.samples.enumerated().allSatisfy { $0.element == Float($0.offset) } } == true)
    }

    /// Cycle über zwei Takte, vier Durchgänge: an jedem Rücksprung endet der Take genau, der nächste beginnt
    /// lückenlos am Cycle-Anfang (auch der dritte und vierte, mit nachgeöffneten Schreibern; Codex R9b-07).
    @MainActor @Test func cycleJumpStartsTheNextTakeWithoutGap() async throws {
        let cycle = Int(192 * fpp)
        // Blöcke zu 500 Frames liegen nicht auf den Taktgrenzen: der Block wird am Anker geteilt.
        let takes = try await record(blocks: 1_400, chunk: 500, latencyFrames: 0, songPulse: { ($0 % 2) * 96 },
                                     disarmAfter: 1_300)
        #expect(takes.count == 4)
        #expect(takes.allSatisfy { $0.start == 0 })
        var expectedFirst: Float = 0
        for (k, t) in takes.enumerated() {
            #expect(t.samples.first == expectedFirst)
            if k < 3 { #expect(t.samples.count == cycle) }
            #expect(t.samples.enumerated().allSatisfy { $0.element == expectedFirst + Float($0.offset) })
            expectedFirst += Float(t.samples.count)
        }
    }

    /// Start und Stopp mitten im Eingangsblock: der Take beginnt genau am ersten Frame des Songs und endet genau
    /// am Stopp (Codex R9b-01).
    @MainActor @Test func recordingStartAndStopInsideABlock() async throws {
        let takes = try await record(blocks: 100, chunk: 512, latencyFrames: 0, songPulse: { $0 * 96 },
                                     firstAnchorFrame: 300, stopAtFrame: 40_123)
        #expect(takes.count == 1)
        #expect(takes.first?.start == 0)
        #expect(takes.first?.samples.first == 300)
        #expect(takes.first?.samples.count == 40_123 - 300)
    }

    /// Wiedergabe: Start mitten im Block klingt ab genau diesem Frame, Stopp mitten im Block endet genau dort.
    @Test func playbackStartAndStopInsideABlock() throws {
        let rig = try LinearRig()
        _ = rig.source.track.setCue(slot: 0, start: 0)
        rig.prime()
        rig.start()
        let startAt = 300, stopAt = 30_123
        let a0 = rig.h0 &+ UInt64(Double(startAt) * tpfNominal)
        rig.clock.stop(at: rig.h0 &+ UInt64(Double(stopAt) * tpfNominal))
        let barTicks = UInt64(96 * pulseTicks)
        for bar in 0..<2 { rig.publish(bar: bar, host: a0 &+ UInt64(bar) * barTicks, songPulse: bar * 96) }
        var host = rig.h0, frame = 0, wrong = 0
        let chunk = 512
        while frame < 40_000 {
            rig.reader.pass()
            rig.l.update(repeating: 0, count: chunk); rig.r.update(repeating: 0, count: chunk)
            rig.source.render(host: host, frames: chunk, tpf: tpfNominal, l: rig.l, r: rig.r)
            for i in 0..<chunk {
                let x = frame + i
                let want: Float = x >= startAt && x < stopAt ? rampValue(x - startAt) : 0
                if rig.l[i] != want { wrong += 1 }
            }
            frame += chunk
            host &+= UInt64(Double(chunk) * tpfNominal)
        }
        #expect(wrong == 0)
        #expect(rig.source.track.underrunFrames.load(ordering: .relaxed) == 0)
    }

    /// Tempo im Anker passt nicht zur Fassung der Regionen (Tempowechsel, bevor Main nachführt): still und
    /// gezählt statt an falscher Lage; mit der passenden Fassung klingt die Spur wieder (Codex R9b-04).
    @Test func tempoMismatchIsSilentAndCounted() throws {
        let rig = try LinearRig()
        _ = rig.source.track.setCue(slot: 0, start: 0)
        rig.prime()
        rig.start()
        rig.clock.publish(bar: 0, host: rig.h0, pulse: 0, barPulses: 96, pulseTicks: pulseTicks * 2, songPulse: 0)
        rig.l.update(repeating: 0, count: 512)
        rig.source.render(host: rig.h0, frames: 512, tpf: tpfNominal, l: rig.l, r: rig.r)
        #expect((0..<512).allSatisfy { rig.l[$0] == 0 })
        #expect(rig.source.tempoFrames.load(ordering: .relaxed) == 512)
        // Main führt nach: Karte im neuen Tempo, dann Tempo und Frames je Puls als Paar.
        rig.source.track.setRegions([.init(songStart: 0, length: rig.frames, file: rig.fileID, fileOffset: 0)], tempo: pulseTicks * 2, framesPerPulse: fpp * 2)
        rig.source.tempo.set(pulseTicks: pulseTicks * 2, framesPerPulse: fpp * 2)
        var host = rig.h0 &+ 512 * 500
        for _ in 0..<6 {
            rig.reader.pass()
            rig.source.render(host: host, frames: 512, tpf: tpfNominal, l: rig.l, r: rig.r)
            host &+= 512 * 500
        }
        rig.l.update(repeating: 0, count: 512)
        rig.source.render(host: host, frames: 512, tpf: tpfNominal, l: rig.l, r: rig.r)
        let x = Int((host - rig.h0) / 500)
        #expect(rig.l[0] == rampValue(x))
        #expect(rig.source.tempoFrames.load(ordering: .relaxed) == 512)
    }

    /// Takes erscheinen in der Reihenfolge ihres Entstehens; ein Take ohne Spur wartet und kommt beim
    /// Wiedereinsetzen der Spur (Codex R9b-02, R9b-06).
    @MainActor @Test func takesKeepTheirOrderAndFindTheirTrack() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fof-rec-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let c = LinearAudioController(barClock: BarClock())
        c.recordFolder = { folder }
        _ = c.source(slot: 1, rate: 48_000)
        let id = UUID(), other = UUID()
        c.timeline = { LinearTimeline(bpm: 120, startPulse: 0, cycle: nil, songLoops: false, totalPulses: 960) }
        var got: [(UUID, AudioRegionRef)] = []
        c.onTake = { i, r in got.append((i, r)) }
        c.occupy(id, slot: 1, settings: LinearAudioSettings(regions: []))
        c.setArmed(id, true)
        let rec = try #require(c._recorder(slot: 1))
        let gen = rec.armed.load(ordering: .relaxed)
        let ready = WriterState.ready.rawValue
        // Zwei Takes: der erste lang (schließt langsamer), der zweite kurz.
        var seq: UInt64 = 0
        for len in [200_000, 100] {
            let i = try #require((0..<LinearRecorder.writerCount).first { rec.state[$0].load(ordering: .relaxed) == ready })
            rec.state[i].store(WriterState.recording.rawValue, ordering: .relaxed)
            let buf = [Float](repeating: 0.25, count: len)
            buf.withUnsafeBufferPointer { p in
                rec.writers[i].push(l: p.baseAddress!, r: p.baseAddress!, frames: len, session: rec.writers[i].currentSession)
            }
            rec.state[i].store(WriterState.ended.rawValue, ordering: .relaxed)
            seq += 1
            rec.takes.push(LinearTake(writer: i, start: Int(seq) * 1_000, framesPerPulse: 1_000, sampleRate: 48_000,
                                      armGeneration: gen, sequence: seq))
            c.refresh()
        }
        // Spur weg, Platz neu belegt von einer anderen Spur, bevor die Takes fertig sind.
        c.vacate(id)
        c.occupy(other, slot: 1, settings: LinearAudioSettings(regions: []))
        for _ in 0..<400 where got.count < 2 { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(got.count == 2)
        #expect(got.map(\.0) == [id, id])                                // nicht der neuen Spur auf dem Platz
        #expect(got.map(\.1.start) == [1, 2])                            // Reihenfolge des Entstehens
        for _ in 0..<400 where c.isInputNeeded { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(!c.isInputNeeded)
        // Engine-Weg: Spur fehlt → wartet; Wiedereinsetzen liefert nach.
        c.vacate(other)
        c.holdOrphan(id, got[0].1)
        got = []
        c.occupy(id, slot: 1, settings: LinearAudioSettings(regions: []))
        for _ in 0..<200 where got.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(got.map(\.0) == [id])
    }

    // MARK: Nachprüfung 9d (v1.20.179)

    /// Neue Karte im neuen Tempo veröffentlicht, Tempo noch nicht: die Wiedergabe bleibt bei der Fassung ihres
    /// Tempos und spielt exakt weiter (Codex R9d-05).
    @Test func mapOfAnotherTempoIsNotAdopted() throws {
        let rig = try LinearRig()
        _ = rig.source.track.setCue(slot: 0, start: 0)
        rig.prime()
        rig.start()
        let barTicks = UInt64(96 * pulseTicks)
        var host = rig.h0, frame = 0, wrong = 0, bar = 0
        rig.publish(bar: 0, host: rig.h0, songPulse: 0)
        let chunk = 512
        while frame < 100_000 {
            while rig.h0 &+ UInt64(bar + 1) * barTicks <= host &+ barTicks / 2 {
                bar += 1; rig.publish(bar: bar, host: rig.h0 &+ UInt64(bar) * barTicks, songPulse: bar * 96)
            }
            if frame == 20_480 {      // anderes Material und anderes Tempo, Tempo-Stempel bleibt alt
                rig.source.track.setRegions([.init(songStart: 0, length: rig.frames, file: rig.fileID, fileOffset: 77)],
                                            tempo: pulseTicks * 2, framesPerPulse: fpp * 2)
            }
            rig.reader.pass()
            rig.l.update(repeating: 0, count: chunk); rig.r.update(repeating: 0, count: chunk)
            rig.source.render(host: host, frames: chunk, tpf: tpfNominal, l: rig.l, r: rig.r)
            for i in 0..<chunk where rig.l[i] != rampValue(frame + i) { wrong += 1 }
            frame += chunk
            host &+= UInt64(Double(chunk) * tpfNominal)
        }
        #expect(wrong == 0)
        #expect(rig.source.track.underrunFrames.load(ordering: .relaxed) == 0)
    }

    /// Neue Transportsitzung mit fast gleicher Lage (128 Frames gespielt, Neustart an 0): die Quelle setzt neu
    /// an und spielt ab 0 (Codex R9d-07).
    @Test func newSessionRestartsEvenNearTheOldPosition() throws {
        let rig = try LinearRig()
        _ = rig.source.track.setCue(slot: 0, start: 0)
        rig.prime()
        rig.start()
        rig.publish(bar: 0, host: rig.h0, songPulse: 0)
        rig.reader.pass()
        rig.source.render(host: rig.h0, frames: 128, tpf: tpfNominal, l: rig.l, r: rig.r)
        let h1 = rig.h0 &+ 128 * 500
        rig.clock.stop(at: h1)
        rig.start()
        rig.publish(bar: 0, host: h1, songPulse: 0)
        for _ in 0..<4 { rig.reader.pass(); rig.source.track.idle(tempo: pulseTicks, framesPerPulse: fpp) }
        var host = h1, frame = 0, wrong = 0
        for _ in 0..<20 {
            rig.reader.pass()
            rig.l.update(repeating: 0, count: 512)
            rig.source.render(host: host, frames: 512, tpf: tpfNominal, l: rig.l, r: rig.r)
            for i in 0..<512 where rig.l[i] != rampValue(frame + i) { wrong += 1 }
            frame += 512; host &+= 512 * 500
        }
        #expect(wrong == 0)
    }

    /// Ein Schreiber, den Main für eine frühere Scharfschaltung geöffnet hat, wird nicht übernommen (Codex R9d-01).
    @MainActor @Test func writerOfAnotherArmingIsNotTaken() async throws {
        let clock = BarClock()
        let rec = LinearRecorder(barClock: clock)
        rec.rate.store(48_000.0.bitPattern, ordering: .relaxed)
        rec.tempo.set(pulseTicks: pulseTicks, framesPerPulse: fpp)
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("fof-take-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: u) }
        try rec.writers[0].begin(url: u, sampleRate: 48_000)
        rec.openGeneration[0].store(1, ordering: .relaxed)
        rec.openRate[0].store(48_000.0.bitPattern, ordering: .relaxed)
        rec.state[0].store(WriterState.ready.rawValue, ordering: .releasing)
        rec.armed.store(2, ordering: .releasing)
        clock.beginSession()
        let h0: UInt64 = 1_000_000_000
        clock.publish(bar: 0, host: h0, pulse: 0, barPulses: 96, pulseTicks: pulseTicks, songPulse: 0)
        let buf = UnsafeMutablePointer<Float>.allocate(capacity: 512); defer { buf.deallocate() }
        buf.initialize(repeating: 0.5, count: 512)
        let chans = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: 2); defer { chans.deallocate() }
        chans[0] = buf; chans[1] = buf
        rec.consume(host: h0, frames: 512, tpf: tpfNominal, sampleRate: 48_000, channels: chans, channelCount: 2)
        #expect(rec.state[0].load(ordering: .relaxed) == WriterState.ready.rawValue)
        #expect(rec.current.load(ordering: .relaxed) == -1)
        #expect(rec.droppedNoWriter.load(ordering: .relaxed) == 512)
        _ = await rec.writers[0].finish()
    }

    /// Ein Take, der nach einem Dokumentwechsel fertig wird, landet nicht im neuen Dokument (Codex R9d-03).
    @MainActor @Test func takeOfAnOldDocumentIsNotDelivered() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fof-rec-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let c = LinearAudioController(barClock: BarClock())
        c.recordFolder = { folder }
        _ = c.source(slot: 0, rate: 48_000)
        let id = UUID()
        c.timeline = { LinearTimeline(bpm: 120, startPulse: 0, cycle: nil, songLoops: false, totalPulses: 960) }
        var got = 0
        c.onTake = { _, _ in got += 1 }
        c.occupy(id, slot: 0, settings: LinearAudioSettings(regions: []))
        c.setArmed(id, true)
        let rec = try #require(c._recorder(slot: 0))
        let gen = rec.armed.load(ordering: .relaxed)
        let ready = WriterState.ready.rawValue
        let i = try #require((0..<LinearRecorder.writerCount).first { rec.state[$0].load(ordering: .relaxed) == ready })
        rec.state[i].store(WriterState.recording.rawValue, ordering: .relaxed)
        let buf = [Float](repeating: 0.25, count: 1_000)
        buf.withUnsafeBufferPointer { p in
            rec.writers[i].push(l: p.baseAddress!, r: p.baseAddress!, frames: 1_000, session: rec.writers[i].currentSession)
        }
        rec.state[i].store(WriterState.ended.rawValue, ordering: .relaxed)
        rec.takes.push(LinearTake(writer: i, start: 0, framesPerPulse: 1_000, sampleRate: 48_000, armGeneration: gen, sequence: 1))
        c.newDocument()
        c.vacate(id)
        c.occupy(id, slot: 0, settings: LinearAudioSettings(regions: []))
        await c.finishAllRecordings(timeout: 60)
        #expect(got == 0)
        #expect(!c.isInputNeeded)
    }

    // MARK: Nachprüfung 9e (v1.20.180)

    /// Stempel hat Tempo B, übernommen ist die Karte A, neueste ist C: keine Fassung passt — der Block bleibt
    /// gezählt still, nichts aus A klingt (Codex R9e-03).
    @Test func noMapOfTheStampTempoStaysSilent() throws {
        let rig = try LinearRig()
        _ = rig.source.track.setCue(slot: 0, start: 0)
        rig.prime()
        rig.start()
        rig.publish(bar: 0, host: rig.h0, songPulse: 0)
        rig.reader.pass()
        rig.source.render(host: rig.h0, frames: 512, tpf: tpfNominal, l: rig.l, r: rig.r)   // A übernommen
        // B nur im Stempel und im Anker, die neueste Karte trägt C.
        rig.source.track.setRegions([.init(songStart: 0, length: rig.frames, file: rig.fileID, fileOffset: 0)], tempo: pulseTicks * 3, framesPerPulse: fpp * 3)
        rig.source.tempo.set(pulseTicks: pulseTicks * 2, framesPerPulse: fpp * 2)
        rig.clock.publish(bar: 1, host: rig.h0 &+ 512 * 500, pulse: 0, barPulses: 96, pulseTicks: pulseTicks * 2, songPulse: 96)
        rig.l.update(repeating: 0, count: 512)
        rig.source.render(host: rig.h0 &+ 512 * 500, frames: 512, tpf: tpfNominal, l: rig.l, r: rig.r)
        #expect((0..<512).allSatisfy { rig.l[$0] == 0 })
        #expect(rig.source.track.tempoMissFrames.load(ordering: .relaxed) == 512)
    }

    /// Die Eingangswahl gehört zur Öffnung: nach einem Wechsel nimmt Main die bereiten Schreiber zurück und
    /// öffnet sie mit der neuen Wahl; eine Öffnung mit fehlendem Eingang gibt der Render unberührt zurück und
    /// zählt die Frames als Eingangsfehler (Codex R9e-02).
    @MainActor @Test func inputChoiceTravelsWithTheOpening() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fof-rec-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = BarClock()
        let c = LinearAudioController(barClock: clock)
        c.recordFolder = { folder }
        _ = c.source(slot: 0, rate: 48_000)
        let id = UUID()
        c.timeline = { LinearTimeline(bpm: 120, startPulse: 0, cycle: nil, songLoops: false, totalPulses: 960) }
        c.occupy(id, slot: 0, settings: LinearAudioSettings(input: 0, regions: []))
        c.setArmed(id, true)
        let rec = try #require(c._recorder(slot: 0))
        let ready = { (0..<LinearRecorder.writerCount).filter { rec.state[$0].load(ordering: .relaxed) == WriterState.ready.rawValue } }
        #expect(ready().allSatisfy { rec.openInput[$0].load(ordering: .relaxed) == 0 })
        c.settingsChanged(id, LinearAudioSettings(input: 3, stereo: true, regions: []))
        for _ in 0..<50 where !(ready().count == 2 && ready().allSatisfy { rec.openInput[$0].load(ordering: .relaxed) == 3 << 1 | 1 }) {
            try await Task.sleep(nanoseconds: 10_000_000); c.refresh()
        }
        #expect(ready().count == 2)
        #expect(ready().allSatisfy { rec.openInput[$0].load(ordering: .relaxed) == 3 << 1 | 1 })
        // Zweikanaliges Gerät: Eingang 4/5 fehlt — kein Schreiber wird übernommen.
        clock.beginSession()
        let h0: UInt64 = 1_000_000_000
        clock.publish(bar: 0, host: h0, pulse: 0, barPulses: 96, pulseTicks: LinearAudioController.pulseTicks(bpm: 120), songPulse: 0)
        let buf = UnsafeMutablePointer<Float>.allocate(capacity: 256); defer { buf.deallocate() }
        buf.initialize(repeating: 0.5, count: 256)
        let chans = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: 2); defer { chans.deallocate() }
        chans[0] = buf; chans[1] = buf
        rec.consume(host: h0, frames: 256, tpf: tpfNominal, sampleRate: 48_000, channels: chans, channelCount: 2)
        #expect(rec.current.load(ordering: .relaxed) == -1)
        #expect(ready().count == 2)
        #expect(rec.droppedInput.load(ordering: .relaxed) == 256)
        await c.finishAllRecordings(timeout: 60)
        #expect(!c.isInputNeeded)
    }

    /// Ein wartender Take, dessen Zustellung schon eingeplant ist, landet nicht im Dokument, das bis dahin
    /// geladen wurde (Codex R9e-01).
    @MainActor @Test func plannedOrphanDeliveryRespectsTheDocument() async throws {
        let c = LinearAudioController(barClock: BarClock())
        _ = c.source(slot: 0, rate: 48_000)
        let id = UUID()
        var got = 0
        c.onTake = { _, _ in got += 1 }
        c.holdOrphan(id, AudioRegionRef(file: "/tmp/x.caf", start: 0, length: 100, sampleRate: 48_000))
        c.occupy(id, slot: 0, settings: LinearAudioSettings(regions: []))   // Zustellung eingeplant
        c.newDocument()                                                      // vor dem Lauf ersetzt
        try await Task.sleep(nanoseconds: 20_000_000)
        #expect(got == 0)
        // Im selben Dokument kommt sie an.
        c.holdOrphan(id, AudioRegionRef(file: "/tmp/y.caf", start: 0, length: 100, sampleRate: 48_000))
        c.vacate(id)
        c.occupy(id, slot: 0, settings: LinearAudioSettings(regions: []))
        try await Task.sleep(nanoseconds: 20_000_000)
        #expect(got == 1)
    }

    /// Doppelte Regionskennungen aus einer Datei werden beim Laden eindeutig, Lage und Inhalt bleiben (R9e-09).
    @Test func duplicateRegionIDsBecomeUnique() throws {
        let r = AudioRegionRef(file: "/tmp/a.caf", start: 4, length: 100, sampleRate: 48_000)
        var r2 = r; r2.start = 8
        let data = try JSONEncoder().encode(LinearAudioSettings(regions: [r, r2]))
        let back = try JSONDecoder().decode(LinearAudioSettings.self, from: data)
        #expect(back.regions.count == 2)
        #expect(Set(back.regions.map(\.id)).count == 2)
        #expect(back.regions.map(\.start) == [4, 8])
    }

    // MARK: Nachprüfung 9f (v1.20.181)

    /// Kleiner Tempowechsel bei fast gleicher Lage (Unterschied unter dem Gleichlauf): nach dem Wechsel klingt
    /// kein Frame der alten Fassung mehr (Codex R9f-03).
    @Test func smallTempoStepDoesNotKeepTheOldVersion() throws {
        let rig = try LinearRig()
        _ = rig.source.track.setCue(slot: 0, start: 0)
        rig.prime()
        rig.start()
        let barTicks = UInt64(96 * pulseTicks)
        rig.publish(bar: 0, host: rig.h0, songPulse: 0)
        var host = rig.h0, frame = 0
        for _ in 0..<8 {
            rig.reader.pass()
            rig.source.render(host: host, frames: 512, tpf: tpfNominal, l: rig.l, r: rig.r)
            frame += 512; host &+= 512 * 500
        }
        // Fassung B: Tempo minimal anders, gleiche Frames je Puls (Lage unverändert), anderes Material.
        let pt2 = pulseTicks + 1
        rig.source.track.setRegions([.init(songStart: 0, length: rig.frames, file: rig.fileID, fileOffset: 77)], tempo: pt2, framesPerPulse: fpp)
        rig.source.tempo.set(pulseTicks: pt2, framesPerPulse: fpp)
        rig.clock.publish(bar: 1, host: rig.h0 &+ barTicks, pulse: 0, barPulses: 96, pulseTicks: pt2, songPulse: 96)
        var old = 0, fresh = 0
        for _ in 0..<40 {
            rig.reader.pass()
            rig.l.update(repeating: 0, count: 512)
            rig.source.render(host: host, frames: 512, tpf: tpfNominal, l: rig.l, r: rig.r)
            for k in 0..<512 where rig.l[k] != 0 {
                if rig.l[k] == rampValue(frame + k + 77) { fresh += 1 } else { old += 1 }
            }
            frame += 512; host &+= 512 * 500
        }
        #expect(old == 0)
        #expect(fresh > 0)
    }

    /// Ein abgeholter Take wartet, solange ein früher begonnener auf einem anderen Platz noch läuft; danach
    /// erscheinen beide in Aufnahmefolge. Der Eingang wird nach dem Entschärfen nicht für den Dateischluss
    /// gebraucht (Codex R9f-05/07).
    @MainActor @Test func takesWaitForAnEarlierRunningTake() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fof-rec-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let c = LinearAudioController(barClock: BarClock())
        c.recordFolder = { folder }
        _ = c.source(slot: 0, rate: 48_000); _ = c.source(slot: 1, rate: 48_000)
        c.timeline = { LinearTimeline(bpm: 120, startPulse: 0, cycle: nil, songLoops: false, totalPulses: 960) }
        let a = UUID(), b = UUID()
        var got: [UUID] = []
        c.onTake = { id, _ in got.append(id) }
        c.occupy(a, slot: 0, settings: LinearAudioSettings(regions: []))
        c.occupy(b, slot: 1, settings: LinearAudioSettings(regions: []))
        c.setArmed(a, true); c.setArmed(b, true)
        let ra = try #require(c._recorder(slot: 0)), rb = try #require(c._recorder(slot: 1))
        func take(_ rec: LinearRecorder, seq: UInt64) throws -> Int {
            let i = try #require((0..<LinearRecorder.writerCount).first { rec.state[$0].load(ordering: .relaxed) == WriterState.ready.rawValue })
            rec.state[i].store(WriterState.recording.rawValue, ordering: .relaxed)
            let buf = [Float](repeating: 0.25, count: 500)
            buf.withUnsafeBufferPointer { p in
                rec.writers[i].push(l: p.baseAddress!, r: p.baseAddress!, frames: 500, session: rec.writers[i].currentSession)
            }
            return i
        }
        let gens = [ObjectIdentifier(ra): ra.armed.load(ordering: .relaxed), ObjectIdentifier(rb): rb.armed.load(ordering: .relaxed)]
        func end(_ rec: LinearRecorder, _ i: Int, seq: UInt64) {
            rec.state[i].store(WriterState.ended.rawValue, ordering: .relaxed)
            rec.takes.push(LinearTake(writer: i, start: 0, framesPerPulse: 1_000, sampleRate: 48_000,
                                      armGeneration: gens[ObjectIdentifier(rec)]!, sequence: seq))
        }
        let ia = try take(ra, seq: 1)
        let ib = try take(rb, seq: 2)
        end(rb, ib, seq: 2)                                      // Take 2 auf Platz 1 ist schon fertig
        c.refresh()
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(got.isEmpty)
        // Der Schreiber von Take 2 ist nach seinem eigenen Dateischluss frei, obwohl die Zustellung wartet (R9g-03).
        for _ in 0..<200 where rb.state[ib].load(ordering: .relaxed) != WriterState.closed.rawValue {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        #expect(rb.state[ib].load(ordering: .relaxed) == WriterState.closed.rawValue)
        #expect(got.isEmpty)
        c.setArmed(a, false); c.setArmed(b, false)
        #expect(c.isInputNeeded)                                  // Take 1 läuft noch im Render
        end(ra, ia, seq: 1)
        #expect(await c.finishAllRecordings(timeout: 60))
        #expect(got == [a, b])
        #expect(!c.isInputNeeded)
    }

    /// Eine Öffnung, deren Eingangswahl nicht mehr die gewünschte ist, übernimmt der Render nicht; eine
    /// passende dahinter schon (Codex R9f-08).
    @MainActor @Test func openingWithAnOldInputIsSkipped() async throws {
        let clock = BarClock()
        let rec = LinearRecorder(barClock: clock)
        rec.rate.store(48_000.0.bitPattern, ordering: .relaxed)
        rec.tempo.set(pulseTicks: pulseTicks, framesPerPulse: fpp)
        var urls: [URL] = []
        defer { urls.forEach { try? FileManager.default.removeItem(at: $0) } }
        for (i, input) in [(0, 0), (1, 1 << 1)] {
            let u = FileManager.default.temporaryDirectory.appendingPathComponent("fof-take-\(UUID().uuidString).caf")
            urls.append(u)
            try rec.writers[i].begin(url: u, sampleRate: 48_000)
            rec.openGeneration[i].store(1, ordering: .relaxed)
            rec.openRate[i].store(48_000.0.bitPattern, ordering: .relaxed)
            rec.openInput[i].store(input, ordering: .relaxed)
            rec.state[i].store(WriterState.ready.rawValue, ordering: .releasing)
        }
        rec.inputWanted.store(1 << 1, ordering: .relaxed)       // Eingang 2 gewählt
        rec.armed.store(1, ordering: .releasing)
        clock.beginSession()
        let h0: UInt64 = 1_000_000_000
        clock.publish(bar: 0, host: h0, pulse: 0, barPulses: 96, pulseTicks: pulseTicks, songPulse: 0)
        let buf = UnsafeMutablePointer<Float>.allocate(capacity: 256); defer { buf.deallocate() }
        buf.initialize(repeating: 0.5, count: 256)
        let chans = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: 2); defer { chans.deallocate() }
        chans[0] = buf; chans[1] = buf
        rec.consume(host: h0, frames: 256, tpf: tpfNominal, sampleRate: 48_000, channels: chans, channelCount: 2)
        #expect(rec.current.load(ordering: .relaxed) == 1)
        #expect(rec.state[0].load(ordering: .relaxed) == WriterState.ready.rawValue)
        _ = await rec.writers[0].finish(); _ = await rec.writers[1].finish()
    }

    // MARK: Nachprüfung 9g (v1.20.182)

    /// Gleiche gerundete Host-Ticks je Puls, aber andere Frames je Puls (Tempo 120 gegen 119,9999): auch das ist
    /// eine neue Fassung, nichts aus der alten klingt nach (Codex R9g-05).
    @Test func framesPerPulseChangeAloneIsANewVersion() throws {
        let rig = try LinearRig()
        _ = rig.source.track.setCue(slot: 0, start: 0)
        rig.prime()
        rig.start()
        rig.publish(bar: 0, host: rig.h0, songPulse: 0)
        var host = rig.h0, frame = 0
        for _ in 0..<8 {
            rig.reader.pass()
            rig.source.render(host: host, frames: 512, tpf: tpfNominal, l: rig.l, r: rig.r)
            frame += 512; host &+= 512 * 500
        }
        let fpp2 = fpp * (1 + 1e-7)
        rig.source.track.setRegions([.init(songStart: 0, length: rig.frames, file: rig.fileID, fileOffset: 77)], tempo: pulseTicks, framesPerPulse: fpp2)
        rig.source.tempo.set(pulseTicks: pulseTicks, framesPerPulse: fpp2)
        var old = 0, fresh = 0
        for _ in 0..<40 {
            rig.reader.pass()
            rig.l.update(repeating: 0, count: 512)
            rig.source.render(host: host, frames: 512, tpf: tpfNominal, l: rig.l, r: rig.r)
            for k in 0..<512 where rig.l[k] != 0 {
                if rig.l[k] == rampValue(frame + k) { old += 1 } else { fresh += 1 }
            }
            frame += 512; host &+= 512 * 500
        }
        #expect(old == 0)
        #expect(fresh > 0)
    }

    // MARK: Nachprüfung 9h (v1.20.183)

    /// Neue Karte mit gleichen Ticks, aber anderen Frames je Puls; der Stempel ist noch alt: die Wiedergabe bleibt
    /// bei der alten Fassung und spielt exakt weiter (Codex R9h-04).
    @Test func mapWithSameTicksButOtherFramesIsNotAdopted() throws {
        let rig = try LinearRig()
        _ = rig.source.track.setCue(slot: 0, start: 0)
        rig.prime()
        rig.start()
        let barTicks = UInt64(96 * pulseTicks)
        var host = rig.h0, frame = 0, wrong = 0, bar = 0
        rig.publish(bar: 0, host: rig.h0, songPulse: 0)
        while frame < 60_000 {
            while rig.h0 &+ UInt64(bar + 1) * barTicks <= host &+ barTicks / 2 {
                bar += 1; rig.publish(bar: bar, host: rig.h0 &+ UInt64(bar) * barTicks, songPulse: bar * 96)
            }
            if frame == 10_240 {
                rig.source.track.setRegions([.init(songStart: 0, length: rig.frames, file: rig.fileID, fileOffset: 77)],
                                            tempo: pulseTicks, framesPerPulse: fpp.nextUp)   // kleinster Unterschied (R9i-08)
            }
            rig.reader.pass()
            rig.l.update(repeating: 0, count: 512)
            rig.source.render(host: host, frames: 512, tpf: tpfNominal, l: rig.l, r: rig.r)
            for k in 0..<512 where rig.l[k] != rampValue(frame + k) { wrong += 1 }
            frame += 512; host &+= 512 * 500
        }
        #expect(wrong == 0)
    }

    /// Ein Ende für eine schon abgelöste Sitzung trifft die neue nicht (externer Stopp verspätet, Codex R9h-03).
    @Test func lateStopForAnOldSessionLeavesTheNewOne() {
        let clock = BarClock()
        clock.beginSession()
        let old = clock.sessionNumber
        clock.stop(at: 1_000)
        clock.beginSession()                                   // Neustart
        #expect(clock.isRunning)
        clock.stop(at: 2_000, session: old)
        #expect(clock.isRunning)
        clock.stop(at: 3_000, session: clock.sessionNumber)
        #expect(!clock.isRunning)
    }

    /// Ein Ende, das der MIDI-Thread für die alte Sitzung erst NACH dem Beginn der neuen schreibt, gehört der alten:
    /// das Fenster der neuen bleibt offen (Codex R9i-01).
    @Test func oldSessionEndLandsInItsOwnSlot() {
        let clock = BarClock()
        clock.beginSession()
        let old = clock.sessionNumber
        clock.publish(bar: 0, host: 1_000, pulse: 0, barPulses: 96, pulseTicks: pulseTicks, songPulse: 0)
        clock.beginSession()                                   // neue Sitzung, bevor der alte Stopp ankommt
        clock.publish(bar: 0, host: 5_000, pulse: 0, barPulses: 96, pulseTicks: pulseTicks, songPulse: 0)
        clock.stop(at: 2_000, session: old)                   // verspätet
        let w = clock.window()
        #expect(w.end == .max)
        #expect(clock.isRunning)
    }

    /// Auch nach vier weiteren Sitzungen (früher: derselbe Platz wieder vergeben) trifft ein alter Stopp die laufende
    /// Sitzung nicht (Codex R9j-01).
    /// Ein gewonnener externer Stopp gilt im Fenster ab dem Transport-CAS, bevor das Ende gesenkt wird (Codex R9p-01).
    @Test func wonExternalStopCountsBeforeTheEndIsLowered() {
        let clock = BarClock()
        let transport = ManagedAtomic<UInt64>(TransportWord(phase: .running, source: .ext, session: 7).packed)
        let edge = ManagedAtomic<DoubleWord>(DoubleWord(first: 0, second: 0))
        clock.attachTransport(transport, edge: edge)
        clock.beginSession(transport: 7)
        clock.publish(bar: 0, host: 1_000, pulse: 0, barPulses: 96, pulseTicks: pulseTicks, songPulse: 0)
        // Kante vorab eingetragen, Stopp noch nicht gewonnen: Fenster offen.
        edge.store(DoubleWord(first: 4_000, second: 7 | 1 << 32), ordering: .sequentiallyConsistent)
        #expect(clock.window().end == .max)
        // Lokaler Stopp gewinnt: die Kante gilt nicht.
        transport.store(TransportWord(phase: .stopping, source: .ext, session: 7).packed, ordering: .sequentiallyConsistent)
        #expect(clock.window().end == .max)
        // Externer Stopp gewinnt: sofort T, ohne `stop`.
        transport.store(TransportWord(phase: .stopping, source: .ext, session: 7, extStop: true).packed, ordering: .sequentiallyConsistent)
        #expect(clock.window().end == 4_000)
        // Fenster einer anderen Transportsitzung bleibt unberührt.
        clock.beginSession(transport: 8)
        #expect(clock.window().end == .max)
    }

    /// Ein externer Stopp trifft nur das Fenster seiner Transportsitzung (Codex R9l-01).
    @Test func transportBoundStopHitsOnlyItsWindow() {
        let clock = BarClock()
        clock.beginSession(transport: 7)
        clock.publish(bar: 0, host: 1_000, pulse: 0, barPulses: 96, pulseTicks: pulseTicks, songPulse: 0)
        clock.stop(at: 3_000, transport: 8)                   // fremde Sitzung: nichts
        #expect(clock.window().end == .max)
        clock.stop(at: 3_000, transport: 7)
        #expect(clock.window().end == 3_000)
        clock.beginSession(transport: 8)
        clock.stop(at: 2_000, transport: 7)                   // verspätet für 7: trifft 8 nicht
        #expect(clock.window().end == .max)
    }

    @Test func oldSessionEndAfterManySessionsLeavesTheCurrentOne() {
        let clock = BarClock()
        clock.beginSession()
        let old = clock.sessionNumber
        for i in 0..<4 {
            clock.beginSession()
            clock.publish(bar: 0, host: UInt64(5_000 + i), pulse: 0, barPulses: 96, pulseTicks: pulseTicks, songPulse: 0)
        }
        clock.stop(at: 2_000, session: old)
        #expect(clock.window().end == .max)
        #expect(clock.isRunning)
        clock.stop(at: 9_000, session: clock.sessionNumber)  // das eigene Ende wirkt
        #expect(clock.window().end == 9_000)
    }

    /// Ein reiner Regionsedit bei gleichem Tempo schreibt den Tempostempel nicht neu (sonst könnte der Render einen
    /// halb geschriebenen Stempel treffen und neu ansetzen, Codex R9h-05).
    @MainActor @Test func regionEditKeepsTheTempoStamp() throws {
        let c = LinearAudioController(barClock: BarClock())
        _ = c.source(slot: 0, rate: 48_000)
        let id = UUID()
        c.timeline = { LinearTimeline(bpm: 120, startPulse: 0, cycle: nil, songLoops: false, totalPulses: 960) }
        c.occupy(id, slot: 0, settings: LinearAudioSettings(regions: []))
        let s = try #require(c._source(for: id))
        let before = s.tempo.writes
        c.settingsChanged(id, LinearAudioSettings(regions: [AudioRegionRef(file: "/x.caf", start: 0, length: 100, sampleRate: 48_000)]))
        c.settingsChanged(id, LinearAudioSettings(regions: []))
        #expect(s.tempo.writes == before)
    }
}


// MARK: Regionen bearbeiten (Etappe 3b-3, v1.20.183)

@MainActor @Suite(.serialized) struct LinearRegionEditTests {

    private func caf(frames: Int) throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("fof-region-\(UUID().uuidString).caf")
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let f = try AVAudioFile(forWriting: u, settings: fmt.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(frames))!
        b.frameLength = AVAudioFrameCount(frames)
        try f.write(from: b)
        return u
    }

    private func step(_ um: UndoManager, _ body: () -> Void) {
        um.beginUndoGrouping(); body(); um.endUndoGrouping()
    }

    /// Kürzen und Verschieben per Kennung: ein Undo-Schritt nur für diese Region; eine danach eingesetzte andere
    /// Region und die Eingangswahl bleiben beim Undo; über die Datei hinaus wird abgelehnt.
    /// Kürzen rechnet mit der Datei, wie sie beim Schreiben ist: nach einem Austausch am selben Pfad gilt die neue Länge
    /// (Codex R9m-03).
    @Test func trimComputesWithTheCurrentFile() throws {
        let engine = SequencerEngine()
        let id = try #require(engine.rack.addLinearChannel(name: "A"))
        let file = try caf(frames: 20_000)
        defer { try? FileManager.default.removeItem(at: file) }
        let r = AudioRegionRef(file: file.path, start: 0, offset: 2_000, length: 12_000, sampleRate: 48_000)
        engine.setLinearRegionsUndoable(id, [r], actionName: "add")
        #expect(engine.linearFileFrames(file.path) == 20_000)          // Zwischenspeicher gefüllt
        // Austausch gegen eine kürzere Fassung, dann ein Zug weit über das Ende.
        let short = try caf(frames: 16_000)
        _ = try FileManager.default.replaceItemAt(file, withItemAt: short)
        let far: CGFloat = 10_000
        #expect(engine.editLinearRegion(id, region: r.id, actionName: "trim") { reg, frames in
            LinearRegionView.gestureEdit(reg, part: .right, dx: far, snap: false, bpm: 120, pointsPerPulse: 1, fileFrames: frames)
        })
        #expect(engine.rack.channel(id)?.audioLinear?.regions.first?.length == 14_000)
    }

    /// Blenden und Pegel (3b-4): Rechnung im Lese-Thread, Einpassen beim Kürzen, Undo, Dateiformat, Griffgrenzen.
    @Test func fadesAndGain() throws {
        // Rechnung: Einblendung über 4 Frames, Ausblendung über 2, Pegel 0,5, auf eine Region von 10 Frames.
        let reg = AudioRegionMap.Region(songStart: 0, length: 10, file: 1, fileOffset: 0, gain: 0.5, fadeIn: 4, fadeOut: 2)
        var l = [Float](repeating: 1, count: 10), r = l
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
            reg.shape(lp.baseAddress!, rp.baseAddress!, from: 0, count: 10)
        } }
        let want: [Float] = [0.0625, 0.1875, 0.3125, 0.4375, 0.5, 0.5, 0.5, 0.5, 0.375, 0.125]
        #expect(zip(l, want).allSatisfy { abs($0 - $1) < 1e-6 } && l == r)
        // Teilstück aus der Mitte rechnet mit der Lage in der Region.
        var m = [Float](repeating: 1, count: 2), m2 = m
        m.withUnsafeMutableBufferPointer { lp in m2.withUnsafeMutableBufferPointer { rp in
            reg.shape(lp.baseAddress!, rp.baseAddress!, from: 8, count: 2)
        } }
        #expect(abs(m[0] - 0.375) < 1e-6 && abs(m[1] - 0.125) < 1e-6)

        // Bearbeiten: Blenden setzen, Kürzen passt sie ein, Undo stellt her.
        let engine = SequencerEngine()
        let um = engine.documentUndo; um.groupsByEvent = false
        engine.undoManager = um
        let id = try #require(engine.rack.addLinearChannel(name: "A"))
        let file = try caf(frames: 10_000)
        defer { try? FileManager.default.removeItem(at: file) }
        let r0 = AudioRegionRef(file: file.path, start: 0, length: 8_000, sampleRate: 48_000)
        step(um) { engine.setLinearRegionsUndoable(id, [r0], actionName: "add") }
        step(um) { #expect(engine.editLinearRegion(id, region: r0.id, .init(fadeIn: 3_000, fadeOut: 3_000), actionName: "fade")) }
        step(um) { #expect(engine.editLinearRegion(id, region: r0.id, .init(length: 4_000), actionName: "trim")) }
        var cur = try #require(engine.rack.channel(id)?.audioLinear?.regions.first)
        #expect(cur.fadeIn + cur.fadeOut <= 4_000 && cur.fadeIn == 2_000 && cur.fadeOut == 2_000)
        step(um) { #expect(engine.editLinearRegion(id, region: r0.id, .init(gain: 2), actionName: "gain")) }
        cur = try #require(engine.rack.channel(id)?.audioLinear?.regions.first)
        #expect(cur.gain == 2)
        um.undo(); um.undo()
        cur = try #require(engine.rack.channel(id)?.audioLinear?.regions.first)
        #expect(cur.gain == 1 && cur.length == 8_000 && cur.fadeIn == 3_000 && cur.fadeOut == 3_000)

        // Dateiformat: Schlüssel nur wenn gesetzt, Rundweg, ungültige Blenden abgelehnt.
        let data = try JSONEncoder().encode(cur)
        let back = try JSONDecoder().decode(AudioRegionRef.self, from: data)
        #expect(back == cur)
        let plain = try JSONEncoder().encode(r0)
        #expect(!String(decoding: plain, as: UTF8.self).contains("fade"))
        var bad = r0; bad.fadeIn = 6_000; bad.fadeOut = 3_000
        #expect(!bad.isValid)

        // Griffe: Einblendung nie über den Beginn der Ausblendung, nie negativ.
        let g = AudioRegionRef(file: "x", start: 0, length: 1_000, sampleRate: 48_000, fadeIn: 0, fadeOut: 400)
        let up = LinearRegionView.gestureEdit(g, part: .fadeIn, dx: 1_000_000, snap: true, bpm: 120, pointsPerPulse: 1, fileFrames: nil)
        #expect(up.fadeIn == 600)
        let down = LinearRegionView.gestureEdit(g, part: .fadeOut, dx: 1_000_000, snap: true, bpm: 120, pointsPerPulse: 1, fileFrames: nil)
        #expect(down.fadeOut == 0)
        #expect(LinearRegionView.gainDB(LinearRegionView.gainStep(1, dB: -1)) == -1)

        // Überdeckung (R9u-01): B deckt [30, 60) von A ab; A behält seine Hüllkurve über die ganze Länge.
        let regA = AudioRegionMap.Region(songStart: 0, length: 100, file: 1, fileOffset: 0, fadeIn: 20, fadeOut: 20)
        let regB = AudioRegionMap.Region(songStart: 30, length: 30, file: 2, fileOffset: 0)
        let flat = AudioRegionMap.flatten([regA, regB])
        func factor(atSong x: Int) -> Float {
            let seg = flat.first { $0.songStart <= x && x < $0.songEnd }!
            var v: [Float] = [1], w: [Float] = [1]
            v.withUnsafeMutableBufferPointer { lp in w.withUnsafeMutableBufferPointer { rp in
                seg.shape(lp.baseAddress!, rp.baseAddress!, from: x - seg.songStart, count: 1)
            } }
            return v[0]
        }
        #expect(factor(atSong: 29) == 1 && factor(atSong: 60) == 1)
        #expect(abs(factor(atSong: 0) - 0.025) < 1e-6 && abs(factor(atSong: 99) - 0.025) < 1e-6)
        #expect(factor(atSong: 45) == 1)                               // B selbst ohne Blenden

        // Pegelschritte bei geladenen Werten außerhalb des Menübereichs (R9u-04): nie gegen die Richtung.
        #expect(LinearRegionView.gainStep(10, dB: 1) == 10)
        #expect(LinearRegionView.gainStep(10, dB: -1) < 10)
        #expect(LinearRegionView.gainStep(0.0001, dB: -1) == 0.0001)
        #expect(LinearRegionView.gainStep(0.0001, dB: 1) > 0.0001)
        var loud = r0; loud.gain = 10
        #expect(loud.isValid)

        // Vorschau und Schreiben passen die Blenden gleich ein (R9u-03).
        let f = AudioRegionRef(file: "x", start: 0, length: 8_000, sampleRate: 48_000, fadeIn: 3_000, fadeOut: 3_000)
        #expect(f.fades(forLength: 4_000) == (2_000, 2_000))

        // Griffe bleiben in ihrer Hälfte (R9u-02).
        #expect(LinearRegionView.fadeHandleX(1, width: 72) <= 36 - LinearRegionView.fadeHit)
        // Blende per Menü um eine Sechzehntel, in den Grenzen (R9u-05).
        // Schritt 6 Pulse = 6.000 Frames, geklemmt auf die Restlänge 600; Ausblendung kürzer bis 0.
        #expect(LinearRegionView.fadeStep(g, part: .fadeIn, by: 1, bpm: 120).fadeIn == 600)
        #expect(LinearRegionView.fadeStep(g, part: .fadeOut, by: -1, bpm: 120).fadeOut == 0)
        let long = AudioRegionRef(file: "x", start: 0, length: 48_000, sampleRate: 48_000, fadeIn: 12_000)
        #expect(LinearRegionView.fadeStep(long, part: .fadeIn, by: 1, bpm: 120).fadeIn == 18_000)
        #expect(LinearRegionView.fadeStep(long, part: .fadeIn, by: -1, bpm: 120).fadeIn == 6_000)
        // Invertierte und stumme Pegel (R9v-01): Betrag in dB, Vorzeichen bleibt, Grenzen auf dem Betrag.
        #expect(LinearRegionView.gainDB(-3.981) == 12)
        #expect(LinearRegionView.gainStep(-3.981, dB: 1) == -3.981)
        #expect(LinearRegionView.gainStep(-0.001, dB: -1) == -0.001)
        #expect(LinearRegionView.gainStep(-1, dB: -1) < 0)
        #expect(LinearRegionView.gainStep(0, dB: 1) == AudioRegionRef.gainRange.lowerBound)
        #expect(LinearRegionView.gainStep(0, dB: -1) == 0)
        // Anzeige (R9w-01/02): kurze Blende ≠ keine, Stille eigens, sehr kleine Pegel unverdeckt.
        #expect(LinearRegionView.msLabel(16, rate: 48_000) == "0.33 ms" && LinearRegionView.msLabel(0, rate: 48_000) == "0 ms")
        #expect(LinearRegionView.gainLabel(0, silent: "stumm") == "stumm")
        #expect(LinearRegionView.gainDB(-0.0000001) == -140)
        #expect(LinearRegionView.gainDB(LinearRegionView.gainStep(-0.0000001, dB: 1)) == -139)
    }

    @Test func editIsOneStepForThatRegionOnly() throws {
        let engine = SequencerEngine()
        let um = engine.documentUndo; um.groupsByEvent = false
        engine.undoManager = um
        let id = try #require(engine.rack.addLinearChannel(name: "A"))
        let file = try caf(frames: 10_000)
        defer { try? FileManager.default.removeItem(at: file) }
        let r = AudioRegionRef(file: file.path, start: 96, offset: 1_000, length: 5_000, sampleRate: 48_000)
        step(um) { engine.setLinearRegionsUndoable(id, [r], actionName: "add") }
        step(um) {
            #expect(engine.editLinearRegion(id, region: r.id, .init(start: 120, offset: 2_000, length: 4_000), actionName: "trim"))
        }
        // Danach: andere Region kommt hinzu, Eingang wechselt (ohne Undo).
        let other = AudioRegionRef(file: file.path, start: 0, length: 100, sampleRate: 48_000)
        step(um) { engine.setLinearRegionsUndoable(id, (engine.rack.channel(id)?.audioLinear?.regions ?? []) + [other], actionName: "take") }
        engine.setLinearInput(id, input: 3, stereo: true)
        var cur = try #require(engine.rack.channel(id)?.audioLinear)
        #expect(cur.regions.map(\.id) == [r.id, other.id])
        #expect(cur.regions[0].start == 120 && cur.regions[0].offset == 2_000 && cur.regions[0].length == 4_000)
        // Über das Dateiende hinaus: abgelehnt, nichts geändert.
        #expect(!engine.editLinearRegion(id, region: r.id, .init(length: 9_000), actionName: "x"))
        #expect(!engine.editLinearRegion(id, region: r.id, .init(offset: -1), actionName: "x"))
        #expect(!engine.editLinearRegion(id, region: UUID(), .init(start: 0), actionName: "x"))
        // Undo der Take-Region, dann Undo des Kürzens: Region wie vorher, Eingang bleibt.
        um.undo()
        um.undo()
        cur = try #require(engine.rack.channel(id)?.audioLinear)
        #expect(cur.regions == [r])
        #expect(cur.input == 3 && cur.stereo)
        um.redo()
        cur = try #require(engine.rack.channel(id)?.audioLinear)
        #expect(cur.regions.first?.offset == 2_000 && cur.regions.first?.start == 120)
    }

    /// Undo einer Bearbeitung lässt eine gleichzeitig eingetroffene Region in Ruhe (auch wenn sie in der Liste
    /// davor steht) und die Überdeckungsreihenfolge bleibt.
    @Test func undoKeepsConcurrentRegionsAndOrder() throws {
        let engine = SequencerEngine()
        let um = engine.documentUndo; um.groupsByEvent = false
        engine.undoManager = um
        let id = try #require(engine.rack.addLinearChannel(name: "A"))
        let file = try caf(frames: 10_000)
        defer { try? FileManager.default.removeItem(at: file) }
        let a = AudioRegionRef(file: file.path, start: 0, length: 5_000, sampleRate: 48_000)
        let b = AudioRegionRef(file: file.path, start: 24, length: 5_000, sampleRate: 48_000)
        step(um) { engine.setLinearRegionsUndoable(id, [a, b], actionName: "add") }
        step(um) { #expect(engine.editLinearRegion(id, region: a.id, .init(start: 48), actionName: "move")) }
        // Ohne Undo-Eintrag eingetroffen (wie eine Zustellung mitten in einer Geste) — liegt obenauf.
        let c = AudioRegionRef(file: file.path, start: 12, length: 100, sampleRate: 48_000)
        var st = try #require(engine.rack.channel(id)?.audioLinear)
        st.regions.append(c)
        engine.rack.setLinearSettings(st, for: id)
        um.undo()
        let cur = try #require(engine.rack.channel(id)?.audioLinear)
        #expect(cur.regions.map(\.id) == [a.id, b.id, c.id])
        #expect(cur.regions[0].start == 0)
    }

    /// Gestenrechnung: Raster, Grenzen an Dateianfang und -ende, Lage nie vor 0 (120 BPM, 48 kHz: 1000 Frames je
    /// Puls; 1 Punkt je Puls).
    @Test func gestureMathRespectsGridAndFile() {
        let r = AudioRegionRef(file: "/x.caf", start: 96, offset: 2_000, length: 10_000, sampleRate: 48_000)
        func e(_ p: LinearRegionView.Part, _ dx: CGFloat, snap: Bool = true) -> SequencerEngine.LinearRegionEdit {
            LinearRegionView.gestureEdit(r, part: p, dx: dx, snap: snap, bpm: 120, pointsPerPulse: 1, fileFrames: 20_000)
        }
        #expect(abs((e(.body, 4).start ?? 0) - 102) < 1e-9)     // 4 Pulse → nächste Sechzehntel
        #expect(e(.body, 4, snap: false).start == 100)
        #expect(e(.body, -500).start == 0)                       // nie vor 0
        // Linke Kante 6 Pulse nach rechts: 6000 Frames weniger, Dateianfang 6000 Frames später.
        #expect(e(.left, 6) == .init(start: 102, offset: 8_000, length: 4_000))
        // Linke Kante weit nach links: höchstens bis zum Dateianfang (2 Pulse).
        #expect(e(.left, -50) == .init(start: 94, offset: 0, length: 12_000))
        // Linke Kante über das Ende hinaus: ein Frame bleibt.
        #expect(e(.left, 500).length == 1)
        // Rechte Kante: bis zum Dateiende (18 000 Frames ab Offset 2000), mindestens ein Frame.
        #expect(e(.right, 500).length == 18_000)
        #expect(e(.right, -500).length == 1)
        #expect(e(.right, 2).length == 12_000)                   // Ende 106 + 2 → Raster 108
        // Datei kürzer als der Dateianfang: keine Änderung (R9i-07).
        #expect(LinearRegionView.gestureEdit(r, part: .right, dx: 10, snap: true, bpm: 120, pointsPerPulse: 1, fileFrames: 1_500) == .init())
        // Pfeiltasten: nächster Rasterpunkt in Richtung (R9i).
        #expect(LinearRegionView.nudgeTarget(8, by: 1) == 12)
        #expect(LinearRegionView.nudgeTarget(8, by: -1) == 6)
        #expect(LinearRegionView.nudgeTarget(6, by: 1) == 12)
        #expect(LinearRegionView.nudgeTarget(6, by: -1) == 0)
        #expect(LinearRegionView.nudgeTarget(2, by: -1) == 0)
    }

    /// Ersetzungsgrenze: solange eine Spur scharf ist, ersetzt Laden das Projekt nicht (Codex R9i-03).
    @Test func loadRefusesWhileArmed() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fof-rec-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let engine = SequencerEngine()
        engine.rack.linear.recordFolder = { folder }
        let id = try #require(engine.rack.addLinearChannel(name: "A"))
        let data = try #require(engine.saveData())
        engine.rack.linear.setArmed(id, true)
        #expect(engine.rack.linear.busyBeyondAccepted)
        #expect(!engine.loadData(data))
        // Großzügige Frist: im Volllauf belegen parallele Main-Tests Main (Dateischluss meldet sich dort zurück).
        #expect(await engine.rack.linear.finishAllRecordings(timeout: 60))
        #expect(engine.loadData(data))
    }

    // MARK: Kartenpfad (Etappe 8a Schritt 3)

    /// Quelle mit Belegring und Karte 120 → 60 BPM bei P96: 48 kHz, 24 MHz → links 1000, rechts 2000 Frames je Puls.
    private final class MapRig {
        let base: LinearRig
        let ring = SongPulseRing()
        let edge = ManagedAtomic<DoubleWord>(DoubleWord(first: 0, second: 0))
        let transport = ManagedAtomic<UInt64>(TransportWord(phase: .running, session: 1).packed)
        let history = SessionEndHistory()
        let tickEnd = ManagedAtomic<DoubleWord>(DoubleWord(first: 0, second: 0))
        let won = ManagedAtomic<DoubleWord>(DoubleWord(first: 0, second: 0))
        let source: LinearSource
        let map = TempoMap(version: 7, tempi: [(0, 120), (96, 60)], totalPulses: 288)
        var hostOf: [UInt64] = []                 // Ausgabezeit je Song-Puls

        init() throws {
            base = try LinearRig()
            source = LinearSource(config: AudioStreamConfig(), barClock: base.clock, files: base.files, pulses: ring, endEdge: edge,
                                  transport: transport, history: history, tickEnd: tickEnd, wonStop: won)
            _ = base.reader.add(source.track)
            source.track.setRegions([.init(songStart: 0, length: base.frames, file: base.fileID, fileOffset: 0)],
                                    tempo: LinearSource.mapKey(7, occupancy: 0), framesPerPulse: 0)
            source.mapView.set(map, rate: 48_000)
            var h = base.h0
            for p in 0...300 { hostOf.append(h); h &+= UInt64(p < 96 ? 500_000 : 1_000_000) }
        }
        func ticks(_ p: Int) -> Double { p < 96 ? 500_000 : 1_000_000 }
        func prime() { for _ in 0..<6 { source.render(host: 1, frames: 512, tpf: tpfNominal, l: base.l, r: base.r); base.reader.pass() } }
        /// Belege bis zur Host-Zeit `upTo` (der Tick ist der Ausgabe voraus).
        var pushed = 0
        func publish(upTo t: UInt64, endAt: Int? = nil) {
            while pushed < hostOf.count, hostOf[pushed] <= t {
                let p = pushed
                if let e = endAt, p == e {
                    ring.push(session: 1, map: 7, host: hostOf[p], songPulse: p, pulseTicks: 0, kind: .end, jump: 0)
                    pushed = hostOf.count; return
                }
                ring.push(session: 1, map: 7, host: hostOf[p], songPulse: p, pulseTicks: ticks(p),
                          kind: p == 0 ? .entry : (p == 96 ? .section : .pulse), jump: 0)
                pushed += 1
            }
        }
    }

    /// Über die Tempokante: jeder Frame ist der Kartenframe der Datei (P96 = Frame 96 000), ohne Lücke, Doppel oder
    /// Gleichlauf, bei verschiedenen Blockgrößen.
    @Test(arguments: [128, 512, 1_000, 6_000]) func mapPathIsSeamlessAcrossATempoEdge(chunk: Int) throws {
        let rig = try MapRig()
        _ = rig.source.track.setCue(slot: 0, start: 0)
        rig.prime()
        var host = rig.base.h0, frame = 0, wrong = 0
        while frame < 250_000 {
            rig.publish(upTo: host &+ UInt64(Double(chunk) * tpfNominal) &+ 1_000_000)
            rig.base.reader.pass()
            rig.base.l.update(repeating: 0, count: chunk); rig.base.r.update(repeating: 0, count: chunk)
            rig.source.render(host: host, frames: chunk, tpf: tpfNominal, l: rig.base.l, r: rig.base.r)
            for i in 0..<chunk where rig.base.l[i] != rampValue(frame + i) { wrong += 1 }
            frame += chunk
            host &+= UInt64(Double(chunk) * tpfNominal)
        }
        #expect(wrong == 0, "falsche Frames: \(wrong)")
        #expect(rig.source.slipFrames.load(ordering: .relaxed) == 0 && rig.source.unconfirmedFrames.load(ordering: .relaxed) == 0)
        #expect(rig.map.frame(atPulse: 96, sampleRate: 48_000) == 96_000 && rig.map.frame(atPulse: 97, sampleRate: 48_000) == 98_000)
    }

    /// Endbeleg: ab seiner Ausgabezeit still, davor jeder Frame richtig; ohne Folgebeleg nach einer Pulsdauer still.
    @Test func mapPathEndsAtTheEndRecord() throws {
        let rig = try MapRig()
        _ = rig.source.track.setCue(slot: 0, start: 0)
        rig.prime()
        let endPulse = 100                        // Frame 96 000 + 4 × 2000 = 104 000
        var host = rig.base.h0, frame = 0, wrong = 0, loudAfter = 0
        let chunk = 500
        while frame < 120_000 {
            rig.publish(upTo: host &+ 1_500_000, endAt: endPulse)
            rig.base.reader.pass()
            rig.base.l.update(repeating: 0, count: chunk)
            rig.source.render(host: host, frames: chunk, tpf: tpfNominal, l: rig.base.l, r: rig.base.r)
            for i in 0..<chunk {
                if frame + i < 104_000 { if rig.base.l[i] != rampValue(frame + i) { wrong += 1 } }
                else if rig.base.l[i] != 0 { loudAfter += 1 }
            }
            frame += chunk; host &+= UInt64(Double(chunk) * tpfNominal)
        }
        #expect(wrong == 0 && loudAfter == 0, "vor dem Ende falsch \(wrong), danach hörbar \(loudAfter)")
    }

    /// Andere Kartenfassung im Beleg (alte Sitzung): still, nichts aus der abgelegten Fassung.
    @Test func mapPathRefusesAnotherVersion() throws {
        let rig = try MapRig()
        rig.prime()
        rig.ring.push(session: 1, map: 8, host: rig.base.h0, songPulse: 0, pulseTicks: 500_000, kind: .entry, jump: 0)
        rig.ring.push(session: 1, map: 8, host: rig.base.h0 + 500_000, songPulse: 1, pulseTicks: 500_000, kind: .pulse, jump: 0)
        rig.base.l.update(repeating: 0, count: 512)
        rig.source.render(host: rig.base.h0, frames: 512, tpf: tpfNominal, l: rig.base.l, r: rig.base.r)
        #expect((0..<512).allSatisfy { rig.base.l[$0] == 0 })
        // Belege einer anderen Fassung zählen weder als Basis noch als Grenze (R48-01): nichts gespielt, kein Fehlzähler.
        #expect(rig.source.mapMissFrames.load(ordering: .relaxed) == 0 && rig.source.unconfirmedFrames.load(ordering: .relaxed) == 0)
    }

    /// R61-01: ein Beleg ohne Karte (Fassung 0) hinter den Belegen der abgelegten Fassung 7 — aus derselben Sitzung
    /// (ein noch zugelassener Tick) oder aus einer kartenlosen Folgesitzung, während der Callback noch auf 7 steht — beendet
    /// die Suche nicht: das bestätigte Präfix vor der Kante wird gespielt, ohne Suchabbruch.
    @Test(arguments: [UInt32(1), 2]) func aRecordWithoutMapDoesNotHideTheVersion(zeroSession: UInt32) throws {
        let rig = try MapRig()
        _ = rig.source.track.setCue(slot: 0, start: 0)
        rig.prime()
        for _ in 0..<20 { rig.base.reader.pass(); rig.source.render(host: 1, frames: 512, tpf: tpfNominal, l: rig.base.l, r: rig.base.r) }
        rig.publish(upTo: rig.hostOf[29])                                          // Pulse 0…29 mit Fassung 7
        if zeroSession == 2 {
            rig.history.record(session: 1, edge: DoubleWord(first: UInt(rig.hostOf[30]), second: 1 | 1 << 32))                 // A abgelegt, Kante bei Puls 30
            rig.transport.store(TransportWord(phase: .running, session: 2).packed, ordering: .sequentiallyConsistent)
        }
        rig.ring.push(session: zeroSession, map: 0, host: rig.hostOf[30], songPulse: 30, pulseTicks: 500_000,
                      kind: zeroSession == 1 ? .pulse : .entry, jump: 0)
        let out = play(rig, from: rig.base.h0, blocks: 58)                       // 29 696 Frames, alle vor Puls 30
        let wrong = (0..<out.count).filter { out[$0] != rampValue($0) }
        #expect(wrong.isEmpty, "falsch ab \(wrong.first ?? -1), Anzahl \(wrong.count)")
        #expect(rig.source.scanLimitFrames.load(ordering: .relaxed) == 0 && rig.source.noBaseFrames.load(ordering: .relaxed) == 0)
    }

    /// Spielt `blocks` Blöcke zu `chunk` Frames ab Host-Zeit `start` und liefert je Frame den linken Kanal.
    private func play(_ rig: MapRig, from start: UInt64, blocks: Int, chunk: Int = 512, publish: ((UInt64) -> Void)? = nil) -> [Float] {
        var out: [Float] = []
        var host = start
        for _ in 0..<blocks {
            publish?(host)
            rig.base.reader.pass()
            rig.base.l.update(repeating: 0, count: chunk); rig.base.r.update(repeating: 0, count: chunk)
            rig.source.render(host: host, frames: chunk, tpf: tpfNominal, l: rig.base.l, r: rig.base.r)
            out.append(contentsOf: UnsafeBufferPointer(start: rig.base.l, count: chunk))
            host &+= UInt64(Double(chunk) * tpfNominal)
        }
        // Haken lösen: sie halten den Prüfaufbau fest (R53-03).
        rig.source._afterMix = nil; rig.source._edgeProbe = nil; rig.source._ledgerProbe = nil
        rig.source._tickReadProbe = nil
        return out
    }

    /// R47-02: Einstieg mitten im Block (Frame 200), ohne früheren Beleg: davor still, ab dort jeder Frame (bei
    /// vorbereitetem Ziel schon im ersten Block).
    @Test func entryInsideABlockPlaysFromThere() throws {
        let rig = try MapRig()
        _ = rig.source.track.setCue(slot: 0, start: 0)
        rig.prime()
        for _ in 0..<20 { rig.base.reader.pass(); rig.source.render(host: 1, frames: 512, tpf: tpfNominal, l: rig.base.l, r: rig.base.r) }
        rig.base.reader.pass()
        let start = rig.base.h0 - 200 * 500
        rig.publish(upTo: rig.base.h0 + 5_000_000)
        let out = play(rig, from: start, blocks: 4) { t in rig.publish(upTo: t + 5_000_000) }
        #expect(out[0..<200].allSatisfy { $0 == 0 })
        let wrong = (200..<out.count).filter { out[$0] != rampValue($0 - 200) }
        #expect(wrong.isEmpty, "falsch ab \(wrong.first ?? -1)")
    }

    /// R47-03: ohne Folgebeleg spielt ein Puls genau bis zu seinem exklusiven Ende (Frame 1000), danach still und gezählt.
    @Test func aPulseWithoutSuccessorEndsExactlyAtItsEnd() throws {
        let rig = try MapRig()
        _ = rig.source.track.setCue(slot: 0, start: 0)
        rig.prime()
        for _ in 0..<20 { rig.base.reader.pass(); rig.source.render(host: 1, frames: 512, tpf: tpfNominal, l: rig.base.l, r: rig.base.r) }
        rig.ring.push(session: 1, map: 7, host: rig.base.h0, songPulse: 0, pulseTicks: 500_000, kind: .entry, jump: 0)
        let out = play(rig, from: rig.base.h0, blocks: 3)
        #expect((0..<1_000).allSatisfy { out[$0] == rampValue($0) }, "Puls voll")
        #expect(out[1_000...].allSatisfy { $0 == 0 }, "ab dem Pulsende still")
        #expect(rig.source.unconfirmedFrames.load(ordering: .relaxed) == 3 * 512 - 1_000)
    }

    /// R47-03: der Aufruf beginnt einen Frame nach dem Einstieg; das vorbereitete Ziel bei Frame 0 verschiebt die Lage
    /// nicht — der erste Frame ist Frame 1.
    @Test func aPreparedCueDoesNotMoveTheComputedPosition() throws {
        let rig = try MapRig()
        _ = rig.source.track.setCue(slot: 0, start: 0)
        rig.prime()
        for _ in 0..<20 { rig.base.reader.pass(); rig.source.render(host: 1, frames: 512, tpf: tpfNominal, l: rig.base.l, r: rig.base.r) }
        rig.publish(upTo: rig.base.h0 + 5_000_000)
        let out = play(rig, from: rig.base.h0 + 500, blocks: 2) { t in rig.publish(upTo: t + 5_000_000) }
        #expect(out[0] == rampValue(1), "erster Frame \(out[0]) statt \(rampValue(1))")
        #expect((0..<out.count).allSatisfy { out[$0] == rampValue($0 + 1) })
    }

    /// R47-02: Sprungwechsel ohne Lageabweichung (gleicher Puls, anderer Sprungzähler) und ein Sequenzloch setzen neu
    /// an; kein falscher Frame, danach wieder hörbar.
    @Test func aJumpCounterChangeRestarts() throws {
        let rig = try MapRig()
        _ = rig.source.track.setCue(slot: 0, start: 0)
        rig.prime()
        for _ in 0..<20 { rig.base.reader.pass(); rig.source.render(host: 1, frames: 512, tpf: tpfNominal, l: rig.base.l, r: rig.base.r) }
        // Puls 0…9 normal, ab Puls 10 als „Puls" mit anderem Sprungzähler (Lage stetig).
        var h = rig.base.h0
        for p in 0..<60 {
            rig.ring.push(session: 1, map: 7, host: h, songPulse: p, pulseTicks: 500_000, kind: p == 0 ? .entry : .pulse,
                          jump: p < 10 ? 0 : 1)
            h &+= 500_000
        }
        let before = rig.source.slipFrames.load(ordering: .relaxed)
        let out = play(rig, from: rig.base.h0, blocks: 50, chunk: 500)
        let wrong = (0..<out.count).filter { out[$0] != 0 && out[$0] != rampValue($0) }
        #expect(wrong.isEmpty)
        #expect(out[10_000..<20_000].contains { $0 != 0 }, "nach dem Neuansatz wieder hörbar")
        #expect(rig.source.slipFrames.load(ordering: .relaxed) == before)
    }

    /// R47-04: Stoppkante gilt nur, wenn der Stopp gewonnen hat; dann ab ihr still.
    @Test(arguments: [false, true]) func theStopEdgeCountsOnlyWhenWon(won: Bool) throws {
        let rig = try MapRig()
        _ = rig.source.track.setCue(slot: 0, start: 0)
        rig.prime()
        for _ in 0..<20 { rig.base.reader.pass(); rig.source.render(host: 1, frames: 512, tpf: tpfNominal, l: rig.base.l, r: rig.base.r) }
        rig.publish(upTo: rig.base.h0 + 50_000_000)
        let edgeFrame = 700
        rig.edge.store(DoubleWord(first: UInt(rig.base.h0 + UInt64(edgeFrame * 500)), second: 1 | 1 << 32), ordering: .relaxed)
        if won {
            rig.transport.store(TransportWord(phase: .stopping, session: 1).packed, ordering: .relaxed)
            rig.history.record(session: 1, edge: rig.edge.load(ordering: .relaxed))
        }
        let out = play(rig, from: rig.base.h0, blocks: 3)
        #expect((0..<edgeFrame).allSatisfy { out[$0] == rampValue($0) })
        if won { #expect(out[edgeFrame...].allSatisfy { $0 == 0 }) }
        else { #expect((edgeFrame..<out.count).allSatisfy { out[$0] == rampValue($0) }) }
    }

    /// R47-06: ein Taktanker-Fenster einer Kartensitzung sperrt die lineare Aufnahme, auch wenn schon scharf geschaltet.
    @Test func recordingIsBlockedInAMappedWindow() {
        let clock = BarClock()
        let rec = LinearRecorder(barClock: clock)
        rec.armed.store(1, ordering: .relaxed)
        clock.beginSession(transport: 1, mapVersion: 7)
        clock.publish(bar: 0, host: 1_000_000_000, pulse: 0, barPulses: 96, pulseTicks: pulseTicks, songPulse: 0)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 512), r = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        defer { l.deallocate(); r.deallocate() }
        l.initialize(repeating: 0.5, count: 512); r.initialize(repeating: 0.5, count: 512)
        var ch: [UnsafeMutablePointer<Float>?] = [l, r]
        ch.withUnsafeMutableBufferPointer { b in
            rec.consume(host: 1_000_000_000 + 1_000_000, frames: 512, tpf: tpfNominal, sampleRate: 48_000,
                        channels: b.baseAddress!, channelCount: 2)
        }
        #expect(rec.droppedMap.load(ordering: .relaxed) == 512)
        #expect(clock.window().mapped)
        clock.beginSession(transport: 2)
        #expect(!clock.window().mapped, "nächste kartenlose Sitzung")
    }

    /// R47-05: Regionsfassung an Kartenfassung und Belegung gebunden — andere Belegung, anderer Schlüssel.
    @Test func mapKeyBindsVersionAndOccupancy() {
        #expect(LinearSource.mapKey(7, occupancy: 1) != LinearSource.mapKey(7, occupancy: 2))
        #expect(LinearSource.mapKey(7, occupancy: 1) != LinearSource.mapKey(7 + (1 << 32), occupancy: 1))
        #expect(LinearSource.mapKey(1, occupancy: 0) > 0)
    }

    /// Bereitet die Quelle mit Ziel bei Frame 0 und gefülltem Vorrat vor.
    private func primed() throws -> MapRig {
        let rig = try MapRig()
        _ = rig.source.track.setCue(slot: 0, start: 0)
        rig.prime()
        for _ in 0..<20 { rig.base.reader.pass(); rig.source.render(host: 1, frames: 512, tpf: tpfNominal, l: rig.base.l, r: rig.base.r) }
        return rig
    }

    /// R48-01: alte Vorlaufbelege einer gestoppten Sitzung (andere Fassung) stehen in der Ringfolge hinter dem Einstieg
    /// der neuen; der Einstieg gilt trotzdem ab seiner Zeit (Frame 7), bei mehreren Blockteilungen.
    @Test(arguments: [128, 512]) func oldLeadRecordsDoNotHideTheNewEntry(chunk: Int) throws {
        let rig = try primed()
        let h0 = rig.base.h0
        rig.transport.store(TransportWord(phase: .running, session: 2).packed, ordering: .relaxed)
        rig.ring.push(session: 1, map: 6, host: h0 - 5 * 500, songPulse: 40, pulseTicks: 500_000, kind: .pulse, jump: 0)
        rig.ring.push(session: 1, map: 6, host: h0 + 25 * 500, songPulse: 41, pulseTicks: 500_000, kind: .pulse, jump: 0)
        var h = h0 + 7 * 500
        for p in 0..<40 {
            rig.ring.push(session: 2, map: 7, host: h, songPulse: p, pulseTicks: 500_000, kind: p == 0 ? .entry : .pulse, jump: 0)
            h &+= 500_000
        }
        let out = play(rig, from: h0, blocks: 8 * 512 / chunk, chunk: chunk)
        #expect(out[0..<7].allSatisfy { $0 == 0 })
        let wrong = (7..<out.count).filter { out[$0] != rampValue($0 - 7) }
        #expect(wrong.isEmpty, "falsch ab \(wrong.first ?? -1)")
        #expect(rig.source.mapMissFrames.load(ordering: .relaxed) == 0)
    }

    /// R48-04: der Stopp gewinnt zwischen Mischen und Übergabe; was hinter der Kante gemischt wurde, geht nicht hinaus.
    @Test func aStopWonDuringMixingCutsBeforeHandOver() throws {
        let rig = try primed()
        rig.publish(upTo: rig.base.h0 + 50_000_000)
        let edgeFrame = 300
        rig.edge.store(DoubleWord(first: UInt(rig.base.h0 + UInt64(edgeFrame * 500)), second: 1 | 1 << 32), ordering: .relaxed)
        rig.source._afterMix = {
            rig.transport.store(TransportWord(phase: .stopping, session: 1).packed, ordering: .relaxed)
            rig.history.record(session: 1, edge: rig.edge.load(ordering: .relaxed))      // Abschluss: abgelegt
        }
        let out = play(rig, from: rig.base.h0, blocks: 1)
        #expect((0..<edgeFrame).allSatisfy { out[$0] == rampValue($0) })
        #expect(out[edgeFrame...].allSatisfy { $0 == 0 })
        #expect(rig.source.stopCutFrames.load(ordering: .relaxed) == 512 - edgeFrame)
    }

    /// R48-05: Stopp genau am Pulsende ohne Nachfolger — danach still, nichts als unbestätigt gezählt.
    @Test func aStopAtThePulseEndCountsNothingUnconfirmed() throws {
        let rig = try primed()
        rig.ring.push(session: 1, map: 7, host: rig.base.h0, songPulse: 0, pulseTicks: 500_000, kind: .entry, jump: 0)
        rig.edge.store(DoubleWord(first: UInt(rig.base.h0 + 500_000), second: 1 | 1 << 32), ordering: .relaxed)
        rig.transport.store(TransportWord(phase: .stopping, session: 1).packed, ordering: .relaxed)
        rig.history.record(session: 1, edge: rig.edge.load(ordering: .relaxed))
        let out = play(rig, from: rig.base.h0, blocks: 3)
        #expect((0..<1_000).allSatisfy { out[$0] == rampValue($0) } && out[1_000...].allSatisfy { $0 == 0 })
        #expect(rig.source.unconfirmedFrames.load(ordering: .relaxed) == 0)
    }

    /// R48-05: ein regulärer Beleg mit anderer Sprungzählung bestätigt den Vorgänger nicht über dessen Pulsende hinaus
    /// und setzt neu an; mit Zeitlücke bleibt die Lücke still und gezählt.
    @Test func aJumpCounterChangeAfterAGapBoundsThePredecessor() throws {
        let rig = try primed()
        let h0 = rig.base.h0
        rig.ring.push(session: 1, map: 7, host: h0, songPulse: 0, pulseTicks: 500_000, kind: .entry, jump: 0)
        rig.ring.push(session: 1, map: 7, host: h0 + 600_000, songPulse: 1, pulseTicks: 500_000, kind: .pulse, jump: 1)
        let out = play(rig, from: h0, blocks: 3)
        #expect((0..<1_000).allSatisfy { out[$0] == rampValue($0) })
        #expect(out[1_000..<1_200].allSatisfy { $0 == 0 }, "Lücke still")
        #expect(rig.source.unconfirmedFrames.load(ordering: .relaxed) >= 200)
        #expect((1_200..<out.count).allSatisfy { out[$0] == 0 || out[$0] == rampValue($0 - 200) }, "danach nur Frames ab Puls 1")
    }

    /// R48-02/R49-03: im Kartenpfad schneidet keine Vorladegrenze den letzten gültigen Geräteframe ab (97 BPM, 44,1 kHz:
    /// 109 113,402 Frames für einen Takt) — auch nicht bei abweichender Geräteuhr.
    @Test func mappedRunEndCoversTheLastConfirmedFrame() throws {
        let c = LinearAudioController(barClock: BarClock())
        let s = c.source(slot: 0, rate: 44_100)
        let id = UUID()
        let map = TempoMap(version: 3, tempi: [(0, 97)], totalPulses: 96)
        c.timeline = { LinearTimeline(bpm: 97, map: map, startPulse: 0, cycle: nil, songLoops: false, totalPulses: 96) }
        c.occupy(id, slot: 0, settings: LinearAudioSettings(regions: [
            AudioRegionRef(file: "/tmp/x.caf", start: 0, length: 200_000, sampleRate: 44_100)]))
        let exact = map.seconds(atPulse: 96) * 44_100
        #expect(exact > 109_113 && exact < 109_114)
        // R49-03: im Kartenpfad bleibt die Vorladung offen; die bestätigte Host-Kante begrenzt die Ausgabe.
        #expect(s.track.runEnd.load(ordering: .relaxed) == Int.max)
        #expect(s.mapView.currentVersion == 3)
        c.vacate(id)
    }

    /// R49-01: Stopp A gewinnt, während der Callback nach dem Mischen pausiert; danach startet und stoppt B und
    /// überschreibt den gemeinsamen Endbeleg. A wird trotzdem an seiner eigenen Kante geschnitten (Ablage).
    @Test func aLaterStopDoesNotHideTheFirstEdge() throws {
        let rig = try primed()
        rig.publish(upTo: rig.base.h0 + 50_000_000)
        let edgeFrame = 300
        let edgeA = DoubleWord(first: UInt(rig.base.h0 + UInt64(edgeFrame * 500)), second: 1 | 1 << 32)
        rig.source._afterMix = {
            rig.edge.store(edgeA, ordering: .relaxed)
            rig.history.record(session: 1, edge: edgeA)                         // Stoppabschluss A
            rig.edge.store(DoubleWord(first: UInt(rig.base.h0 + 9_000_000), second: 2 | 1 << 32), ordering: .relaxed)
            rig.transport.store(TransportWord(phase: .stopping, session: 2).packed, ordering: .relaxed)
        }
        let out = play(rig, from: rig.base.h0, blocks: 1)
        #expect((0..<edgeFrame).allSatisfy { out[$0] == rampValue($0) })
        #expect(out[edgeFrame...].allSatisfy { $0 == 0 })
    }

    /// R49-01: abgelöster Puffer ohne auffindbare Kante (Sitzung beendet, Ablage leer): ganz verworfen.
    @Test func aSupersededBufferWithoutEdgeIsDropped() throws {
        let rig = try primed()
        rig.publish(upTo: rig.base.h0 + 50_000_000)
        rig.source._afterMix = { rig.transport.store(TransportWord(phase: .running, session: 2).packed, ordering: .relaxed) }
        let out = play(rig, from: rig.base.h0, blocks: 1)
        #expect(out.allSatisfy { $0 == 0 })
        #expect(rig.source.stopCutFrames.load(ordering: .relaxed) == 512)
    }

    /// R49-01: ein Endbeleg, der während des Mischens erscheint, schneidet noch vor der Übergabe.
    @Test func anEndRecordDuringMixingCuts() throws {
        let rig = try primed()
        rig.publish(upTo: rig.base.h0 + 400 * 500)                // Puls 0 (1000 Frames) bekannt
        rig.source._afterMix = {
            // Wie der Tick: zuerst das Endwort der Sitzung, dann der Endbeleg (R50-01).
            rig.tickEnd.store(DoubleWord(first: UInt(rig.base.h0 + 400 * 500), second: 1 | 1 << 32), ordering: .relaxed)
            rig.ring.push(session: 1, map: 7, host: rig.base.h0 + 400 * 500, songPulse: 1, pulseTicks: 0, kind: .end, jump: 0)
        }
        let out = play(rig, from: rig.base.h0, blocks: 1)
        #expect((0..<400).allSatisfy { out[$0] == rampValue($0) })
        #expect(out[400...].allSatisfy { $0 == 0 })
    }

    /// R49-04: ein zweiter Einstieg derselben Fassung mitten im Block verwirft die gültige Strecke davor nicht.
    @Test func aSecondEntryKeepsTheConfirmedStretchBefore() throws {
        let rig = try primed()
        let h0 = rig.base.h0
        rig.ring.push(session: 1, map: 7, host: h0, songPulse: 0, pulseTicks: 500_000, kind: .entry, jump: 0)
        rig.ring.push(session: 1, map: 7, host: h0 + 130 * 500, songPulse: 50, pulseTicks: 500_000, kind: .entry, jump: 0)
        // Die Suche läuft über den zweiten Einstieg hinaus bis zum ersten: dessen Strecke bleibt hörbar.
        let out = play(rig, from: h0, blocks: 1)
        #expect((0..<130).allSatisfy { out[$0] == rampValue($0) }, "Strecke vor dem zweiten Einstieg")
        #expect((130..<512).allSatisfy { out[$0] == 0 || out[$0] == rampValue(50_000 + $0 - 130) })
    }

    /// Quelle bei 44,1 kHz (gebrochene Ticks je Frame): Einstieg bei `base`, ein langer Puls, Stopp-Kante `edgeTicks`
    /// nach `base`, gewonnen nach dem Mischen. Liefert beide Kanäle eines Aufrufs mit `n` Frames.
    private func play441(n: Int, edgeTicks: UInt64, entryTicks: UInt64 = 0) throws -> (l: [Float], r: [Float]) {
        let rate = 44_100.0, tpf = 24_000_000.0 / rate
        let url = try rampFile(frames: 20_000, rate: rate)
        defer { try? FileManager.default.removeItem(at: url) }
        let files = AudioStreamFiles(), reader = AudioStreamReader(sampleRate: rate)
        let ring = SongPulseRing()
        let edge = ManagedAtomic<DoubleWord>(DoubleWord(first: 0, second: 0))
        let transport = ManagedAtomic<UInt64>(TransportWord(phase: .running, session: 1).packed)
        let history = SessionEndHistory()
        let src = LinearSource(config: AudioStreamConfig(sampleRate: rate), barClock: BarClock(), files: files, pulses: ring,
                               endEdge: edge, transport: transport, history: history)
        _ = reader.add(src.track)
        let id = files.register(url)
        src.track.setRegions([.init(songStart: 0, length: 20_000, file: id, fileOffset: 0)],
                             tempo: LinearSource.mapKey(9, occupancy: 0), framesPerPulse: 0)
        src.mapView.set(TempoMap(version: 9, tempi: [(0, 120)], totalPulses: 960), rate: rate)
        _ = src.track.setCue(slot: 0, start: 0)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        defer { l.deallocate(); r.deallocate() }
        for _ in 0..<30 { src.render(host: 1, frames: 512, tpf: tpf, l: l, r: r); reader.pass() }
        let base: UInt64 = 1_000_000_000
        ring.push(session: 1, map: 9, host: base + entryTicks, songPulse: 0, pulseTicks: 1e9, kind: .entry, jump: 0)
        src._afterMix = {
            let d = DoubleWord(first: UInt(base + edgeTicks), second: 1 | 1 << 32)
            edge.store(d, ordering: .relaxed)
            transport.store(TransportWord(phase: .stopping, session: 1).packed, ordering: .relaxed)
            history.record(session: 1, edge: d)                    // Abschluss: endgültige Kante abgelegt
        }
        for _ in 0..<5 { reader.pass() }
        l.update(repeating: 0, count: n); r.update(repeating: 0, count: n)
        src.render(host: base, frames: n, tpf: tpf, l: l, r: r)
        return (Array(UnsafeBufferPointer(start: l, count: n)), Array(UnsafeBufferPointer(start: r, count: n)))
    }

    /// R50-02: Kante genau auf Frame 4116 eines 6000er-Aufrufs bei 44,1 kHz (zweites Stück der internen Teilung): Frame
    /// 4115 klingt, 4116 nicht, auf beiden Kanälen; einen Tick davor dieselbe Kante, einen Tick dahinter gehört 4116 dazu.
    @Test func anEdgeInTheSecondPieceHitsItsSample() throws {
        let tpf = 24_000_000.0 / 44_100
        let exact = UInt64((4116 * tpf).rounded())                       // 2 240 000
        #expect(exact == 2_240_000)
        for (ticks, last) in [(exact - 1, 4115), (exact, 4115), (exact + 1, 4116)] {
            let o = try play441(n: 6_000, edgeTicks: ticks)
            #expect(o.l[last] != 0 && o.r[last] != 0 && o.l[(last + 1)...].allSatisfy { $0 == 0 }
                    && o.r[(last + 1)...].allSatisfy { $0 == 0 }, "Kante \(ticks): letzter Frame \(last)")
        }
    }

    /// R51-02: Samplezeit von Frame 3969 ist bei 44,1 kHz genau 2 160 000 Ticks, die Division ergibt aber 3969,0000000000005.
    /// Stoppkante auf diesem Sample: 3968 klingt, 3969 nicht; Einstieg auf diesem Sample: 3968 still, 3969 klingt.
    @Test func anEdgeExactlyOnASampleTimeIsExclusiveAndAnEntryInclusive() throws {
        let tpf = 24_000_000.0 / 44_100
        #expect(3969 * tpf == 2_160_000 && (2_160_000 / tpf).rounded(.up) == 3970, "Gegenprobe der Rundung")
        let stop = try play441(n: 4_096, edgeTicks: 2_160_000)
        #expect(stop.l[3968] != 0 && stop.l[3969...].allSatisfy { $0 == 0 } && stop.r[3969...].allSatisfy { $0 == 0 })
        let entry = try play441(n: 4_096, edgeTicks: 10_000_000, entryTicks: 2_160_000)
        #expect(entry.l[..<3969].allSatisfy { $0 == 0 } && entry.r[..<3969].allSatisfy { $0 == 0 }
                && entry.l[3969] != 0 && entry.r[3969] != 0)
    }

    /// R50-03: der ganze Block ist unbestätigt (letzter Puls abgelaufen), der Stopp gewinnt nach der Vormerkung bei Frame
    /// 100 — gezählt werden 100 Frames, nicht 512.
    @Test func aSilentBlockCountsOnlyUpToALateStop() throws {
        let rig = try primed()
        rig.ring.push(session: 1, map: 7, host: rig.base.h0 - 600_000, songPulse: 0, pulseTicks: 500_000, kind: .entry, jump: 0)
        rig.source._afterMix = {
            let d = DoubleWord(first: UInt(rig.base.h0 + 100 * 500), second: 1 | 1 << 32)
            rig.edge.store(d, ordering: .relaxed)
            rig.transport.store(TransportWord(phase: .stopping, session: 1).packed, ordering: .relaxed)
            rig.history.record(session: 1, edge: d)
        }
        let out = play(rig, from: rig.base.h0, blocks: 1)
        #expect(out.allSatisfy { $0 == 0 })
        #expect(rig.source.unconfirmedFrames.load(ordering: .relaxed) == 100)
    }

    /// R51-01/R54-02/R55-01: Songende T (Frame 400) steht schon im Tickendwort; unmittelbar vor der Schlussprüfung
    /// gewinnt ein lokaler Stopp mit früherer Kante S (Frame 200). Abgelegt oder vom Sieger eingetragen (Abschluss läuft
    /// noch): Schnitt bei S auf beiden Kanälen, das gültige Stück davor bleibt. Nur die vorläufige Kante eines
    /// Versuchs, ohne Siegerkante: still.
    @Test(arguments: [0, 1, 2]) func anEarlierStopBeforeTheFinalCheck(stage: Int) throws {
        let rig = try primed()
        rig.publish(upTo: rig.base.h0 + 512 * 500)
        let t = DoubleWord(first: UInt(rig.base.h0 + 400 * 500), second: 1 | 1 << 32)
        rig.tickEnd.store(t, ordering: .relaxed); rig.edge.store(t, ordering: .relaxed)
        rig.source._afterMix = {
            rig.source._edgeProbe = {
                let d = DoubleWord(first: UInt(rig.base.h0 + 200 * 500), second: 1 | 1 << 32)
                rig.edge.store(d, ordering: .relaxed)
                rig.transport.store(TransportWord(phase: .stopping, session: 1).packed, ordering: .relaxed)
                if stage >= 1 { rig.won.store(d, ordering: .relaxed) }
                if stage == 2 { rig.history.record(session: 1, edge: d) }
            }
        }
        let out = play(rig, from: rig.base.h0, blocks: 1)
        let k = stage >= 1 ? 200 : 0
        #expect((0..<k).allSatisfy { out[$0] == rampValue($0) && rig.base.r[$0] == -rampValue($0) })
        #expect(out[k...].allSatisfy { $0 == 0 } && (k..<512).allSatisfy { rig.base.r[$0] == 0 })
        #expect(rig.source.stopCutFrames.load(ordering: .relaxed) == 400 - k, "gemischt war bis T (Frame 400)")
    }

    /// R55-01: Natur-Ende T (Frame 350) ist veröffentlicht, Main hat bei T gestoppt und T als Siegerkante eingetragen,
    /// die Ablage steht noch aus: das gültige Stück bis T bleibt, danach still.
    @Test func aNaturalEndBeforeTheLedgerKeepsThePrefix() throws {
        let rig = try primed()
        rig.publish(upTo: rig.base.h0 + 512 * 500)
        let t = DoubleWord(first: UInt(rig.base.h0 + 350 * 500), second: 1 | 1 << 32)
        rig.source._afterMix = {
            rig.tickEnd.store(t, ordering: .relaxed)
            rig.transport.store(TransportWord(phase: .stopping, session: 1).packed, ordering: .relaxed)
            rig.won.store(t, ordering: .relaxed)
        }
        let out = play(rig, from: rig.base.h0, blocks: 1)
        #expect((0..<350).allSatisfy { out[$0] == rampValue($0) && rig.base.r[$0] == -rampValue($0) })
        #expect(out[350...].allSatisfy { $0 == 0 } && (350..<512).allSatisfy { rig.base.r[$0] == 0 })
    }

    /// R51-01: das Tickende erscheint unmittelbar vor der Schlussprüfung, die Sitzung läuft weiter: Schnitt am Tickende.
    @Test func aTickEndBetweenTheFinalReadsCuts() throws {
        let rig = try primed()
        rig.publish(upTo: rig.base.h0 + 512 * 500)
        rig.source._afterMix = {
            rig.source._edgeProbe = {
                rig.tickEnd.store(DoubleWord(first: UInt(rig.base.h0 + 300 * 500), second: 1 | 1 << 32), ordering: .relaxed)
            }
        }
        let out = play(rig, from: rig.base.h0, blocks: 1)
        #expect((0..<300).allSatisfy { out[$0] == rampValue($0) })
        #expect(out[300...].allSatisfy { $0 == 0 })
    }

    /// R51-01: unmittelbar vor der Schlussprüfung endet A (Stopp bei Frame 250, Ablage), B beginnt und wird gestoppt. Der
    /// A-Puffer wird an seiner Kante aus der Ablage geschnitten, nicht ganz verworfen.
    @Test func aSessionSwitchBetweenTheFinalReadsKeepsAsEdge() throws {
        let rig = try primed()
        rig.publish(upTo: rig.base.h0 + 512 * 500)
        rig.source._afterMix = {
            rig.source._edgeProbe = {
                let a = DoubleWord(first: UInt(rig.base.h0 + 250 * 500), second: 1 | 1 << 32)
                rig.edge.store(a, ordering: .relaxed)
                rig.transport.store(TransportWord(phase: .stopping, session: 1).packed, ordering: .relaxed)
                rig.history.record(session: 1, edge: a)
                rig.transport.store(TransportWord(phase: .running, session: 2).packed, ordering: .relaxed)
                rig.edge.store(DoubleWord(first: UInt(rig.base.h0 + 9_000_000), second: 2 | 1 << 32), ordering: .relaxed)
                rig.transport.store(TransportWord(phase: .stopping, session: 2).packed, ordering: .relaxed)
            }
        }
        let out = play(rig, from: rig.base.h0, blocks: 1)
        #expect((0..<250).allSatisfy { out[$0] == rampValue($0) })
        #expect(out[250...].allSatisfy { $0 == 0 })
    }

    /// R52-01: A wurde bei S (Frame 300) gestoppt; ein schon zugelassener Tick hatte sein Songende T (Frame 150) erst nach
    /// dem Stopp-CAS geschrieben, Main hat T abgelegt. B läuft, sein Tickende steht schon, der gemeinsame Endbeleg trägt
    /// noch A/S. Die abgelegte frühere Kante gilt: still ab T auf beiden Kanälen.
    @Test func theArchivedEarlierEndWinsOverTheSharedRecord() throws {
        let rig = try primed()
        rig.publish(upTo: rig.base.h0 + 512 * 500)
        rig.source._afterMix = {
            rig.source._edgeProbe = {
                rig.edge.store(DoubleWord(first: UInt(rig.base.h0 + 300 * 500), second: 1 | 1 << 32), ordering: .relaxed)
                rig.transport.store(TransportWord(phase: .stopping, session: 1).packed, ordering: .relaxed)
                rig.history.record(session: 1, edge: DoubleWord(first: UInt(rig.base.h0 + 150 * 500), second: 1 | 1 << 32))
                rig.transport.store(TransportWord(phase: .running, session: 2).packed, ordering: .relaxed)
                rig.tickEnd.store(DoubleWord(first: UInt(rig.base.h0 + 9_000_000), second: 2 | 1 << 32), ordering: .relaxed)
            }
        }
        let out = play(rig, from: rig.base.h0, blocks: 1)
        #expect((0..<150).allSatisfy { out[$0] == rampValue($0) })
        #expect(out[150...].allSatisfy { $0 == 0 } && (150..<512).allSatisfy { rig.base.r[$0] == 0 })
    }

    /// R53-01: A wurde bei S (Frame 200) gestoppt, sein Tickende T (Frame 400) steht noch im Tickendwort; Main hat S
    /// abgelegt, danach liefen vier weitere Sitzungen, die fünfte (Sitzung 5) belegt den Platz von A. Über A ist nichts
    /// mehr sicher: der abgelöste Puffer wird ganz verworfen — nichts ab S, auf beiden Kanälen.
    @Test func aSupersededLedgerDropsTheOldBuffer() throws {
        let rig = try primed()
        rig.publish(upTo: rig.base.h0 + 512 * 500)
        rig.source._afterMix = {
            rig.source._edgeProbe = {
                let a = DoubleWord(first: UInt(rig.base.h0 + 200 * 500), second: 1 | 1 << 32)
                rig.tickEnd.store(DoubleWord(first: UInt(rig.base.h0 + 400 * 500), second: 1 | 1 << 32), ordering: .relaxed)
                rig.edge.store(a, ordering: .relaxed)
                rig.history.record(session: 1, edge: a)
                for s: UInt32 in 2...5 {
                    let e = DoubleWord(first: UInt(rig.base.h0 + 9_000_000), second: UInt(s) | 1 << 32)
                    rig.edge.store(e, ordering: .relaxed)
                    rig.history.record(session: s, edge: e)
                }
                rig.transport.store(TransportWord(phase: .stopped, session: 5).packed, ordering: .relaxed)
            }
        }
        let out = play(rig, from: rig.base.h0, blocks: 1)
        #expect(out.allSatisfy { $0 == 0 } && (0..<512).allSatisfy { rig.base.r[$0] == 0 })
    }

    @Test func theLedgerTellsArchivedPendingAndSuperseded() {
        let h = SessionEndHistory()
        #expect(h.state(of: 7) == .notYet)
        h.record(session: 3, edge: DoubleWord(first: 5, second: 3 | 1 << 32))
        #expect(h.state(of: 7) == .notYet, "Platz 3 hält eine frühere Sitzung")
        h.record(session: 7, edge: DoubleWord(first: 9, second: 7 | 1 << 32))
        #expect(h.state(of: 7) == .archived(9) && h.state(of: 3) == .superseded)
        h.record(session: 11, edge: DoubleWord(first: 1, second: 0))
        #expect(h.state(of: 7) == .superseded && h.state(of: 11) == .archived(0))
        h.record(session: 2, edge: DoubleWord(first: 1, second: 2 | 1 << 32))
        h.record(session: 0xFFFF_FFFE, edge: DoubleWord(first: 4, second: UInt(UInt32(0xFFFF_FFFE)) | 1 << 32))
        #expect(h.state(of: 0xFFFF_FFFE) == .archived(4))
        #expect(h.state(of: 2) == .notYet, "Überlauf: Sitzung 2 liegt nach 0xFFFFFFFE, der Platz hält eine frühere")
    }

    /// R54-01: A/T (Frame 300) ist vor der Schlussprüfung veröffentlicht. Die Prüfung liest „A läuft“; danach — vor dem
    /// Lesen des Tickendworts — schließt Main A ab (Ablage T), B startet und schreibt sein Tickende. Das zweite Lesen
    /// sieht A nicht mehr laufen: die Ablage gilt, Schnitt bei T auf beiden Kanälen.
    @Test func aSessionEndBetweenRunningAndTickReadUsesTheLedger() throws {
        let rig = try primed()
        rig.publish(upTo: rig.base.h0 + 512 * 500)
        let t = DoubleWord(first: UInt(rig.base.h0 + 300 * 500), second: 1 | 1 << 32)
        rig.source._afterMix = {
            rig.tickEnd.store(t, ordering: .relaxed)
            rig.source._ledgerProbe = {
                rig.transport.store(TransportWord(phase: .stopping, session: 1).packed, ordering: .relaxed)
                rig.history.record(session: 1, edge: t)
                rig.transport.store(TransportWord(phase: .running, session: 2).packed, ordering: .relaxed)
                rig.tickEnd.store(DoubleWord(first: UInt(rig.base.h0 + 9_000_000), second: 2 | 1 << 32), ordering: .relaxed)
            }
        }
        let out = play(rig, from: rig.base.h0, blocks: 1)
        #expect((0..<300).allSatisfy { out[$0] == rampValue($0) && rig.base.r[$0] == -rampValue($0) })
        #expect(out[300...].allSatisfy { $0 == 0 } && (300..<512).allSatisfy { rig.base.r[$0] == 0 })
    }

    /// R54-03: Überlauf in beide Richtungen und die Halbkreisgrenze.
    @Test func theLedgerComparesSessionsAcrossTheWrap() {
        let h = SessionEndHistory()
        h.record(session: 1, edge: DoubleWord(first: 7, second: 1 | 1 << 32))
        #expect(h.state(of: 0xFFFF_FFFD) == .superseded, "1 liegt nach 0xFFFFFFFD (gleicher Platz)")
        h.record(session: 0xFFFF_FFFD, edge: DoubleWord(first: 3, second: UInt(UInt32(0xFFFF_FFFD)) | 1 << 32))
        #expect(h.state(of: 1) == .notYet, "0xFFFFFFFD liegt vor 1")
        h.record(session: 0x8000_0001, edge: DoubleWord(first: 2, second: UInt(UInt32(0x8000_0001)) | 1 << 32))
        #expect(h.state(of: 1) == .notYet, "Abstand genau 2³¹: als früher gewertet (Leser verwirft)")
        #expect(h.state(of: 0x8000_0001) == .archived(2))
        h.record(session: 0x8000_0005, edge: DoubleWord(first: 2, second: UInt(UInt32(0x8000_0005)) | 1 << 32))
        #expect(h.state(of: 0x8000_0001) == .superseded)
    }

    /// R54-02: Ablage mit der Kante des tatsächlichen Siegers — Engine-Stopp mit Befehlszeit S; der gemeinsame Endbeleg
    /// trägt eine andere Kante derselben Sitzung (verlorener Versuch). Abgelegt wird S.
    @Test func theLedgerHoldsTheWinnersEdge() throws {
        let e = SequencerEngine()
        defer { e.stop() }
        e.setClockMode(.internal)
        e._detachClockSource()
        e.play()
        let s = e._transportSession
        let t0 = mach_absolute_time() + 1_000_000_000
        _ = e.clockTick(at: t0)
        // Ein früherer, verlorener Versuch hat im gemeinsamen Endbeleg eine frühere Kante hinterlassen; der lokale Stopp
        // behält sie dort (früheres Ende bleibt). Abgelegt wird trotzdem die Kante des Siegers.
        e._sessionEndEdge.store(DoubleWord(first: UInt(t0 + 500), second: UInt(s) | 1 << 32), ordering: .relaxed)
        e._stopClock = t0 + 1_000
        e.stop()
        #expect(e._sessionEndEdge.load(ordering: .relaxed).first == UInt(t0 + 500), "Ausgangslage wie beabsichtigt")
        #expect(e._wonStopEdge.load(ordering: .relaxed) == DoubleWord(first: UInt(t0 + 1_000), second: UInt(s) | 1 << 32))
        #expect(e._endHistory.state(of: s) == .archived(t0 + 1_000))
    }

    /// R55-01: offene Ablage, Tickende T (Frame 180) früher als die Siegerkante S (Frame 330): es gilt das frühere, T.
    @Test func anEarlierTickEndWinsOverTheWinnerBeforeTheLedger() throws {
        let rig = try primed()
        rig.publish(upTo: rig.base.h0 + 512 * 500)
        rig.source._afterMix = {
            rig.tickEnd.store(DoubleWord(first: UInt(rig.base.h0 + 180 * 500), second: 1 | 1 << 32), ordering: .relaxed)
            rig.transport.store(TransportWord(phase: .stopping, session: 1).packed, ordering: .relaxed)
            rig.won.store(DoubleWord(first: UInt(rig.base.h0 + 330 * 500), second: 1 | 1 << 32), ordering: .relaxed)
        }
        let out = play(rig, from: rig.base.h0, blocks: 1)
        #expect((0..<180).allSatisfy { out[$0] == rampValue($0) && rig.base.r[$0] == -rampValue($0) })
        #expect(out[180...].allSatisfy { $0 == 0 } && (180..<512).allSatisfy { rig.base.r[$0] == 0 })
    }

    /// R55-02: A läuft weiter; T (Frame 300) erscheint erst nach dem Lesen des Tickendes. Dieser Aufruf behält seine
    /// Beobachtung (dokumentierter Rest: höchstens dieses Stück), der nächste Block ist ab T still.
    @Test func aTickEndAfterItsReadActsFromTheNextCall() throws {
        let rig = try primed()
        rig.publish(upTo: rig.base.h0 + 2_048 * 500)
        rig.source._afterMix = {
            rig.source._afterMix = nil
            rig.source._tickReadProbe = {
                rig.tickEnd.store(DoubleWord(first: UInt(rig.base.h0 + 300 * 500), second: 1 | 1 << 32), ordering: .relaxed)
            }
        }
        let out = play(rig, from: rig.base.h0, blocks: 2)
        #expect((0..<512).allSatisfy { out[$0] == rampValue($0) }, "erster Block: Beobachtung vor T")
        #expect(out[512...].allSatisfy { $0 == 0 }, "nächster Aufruf: ab T still")
    }

    /// R56-01/R57-01: das Siegerwort nimmt nur den Sieger der Sitzung, für die es vorbereitet ist. Ein verspäteter
    /// Sieger von A schreibt weder in das für B vorbereitete noch in das von B gefüllte Wort; ohne Vorbereitung nichts.
    @Test func onlyTheWinnerOfThePreparedSessionFillsTheWord() {
        let w = ManagedAtomic<DoubleWord>(DoubleWord(first: 0, second: 0))
        TickKernel.publishWon(w, DoubleWord(first: 900, second: 1 | 1 << 32))
        #expect(w.load(ordering: .relaxed) == DoubleWord(first: 0, second: 0), "nicht vorbereitet: nichts")
        TickKernel.prepareWon(w, session: 2)
        TickKernel.publishWon(w, DoubleWord(first: 900, second: 1 | 1 << 32))            // verspätetes A
        #expect(w.load(ordering: .relaxed) == DoubleWord(first: 0, second: 2 | 1 << 33))
        TickKernel.publishWon(w, DoubleWord(first: 500, second: 2 | 1 << 32))            // B/S
        TickKernel.publishWon(w, DoubleWord(first: 400, second: 2 | 1 << 32))            // zweiter Versuch derselben
        TickKernel.publishWon(w, DoubleWord(first: 900, second: 1 | 1 << 32))            // verspätetes A
        #expect(w.load(ordering: .relaxed) == DoubleWord(first: 500, second: 2 | 1 << 32))
        // Halbkreisgrenze spielt keine Rolle: A = 1, B = 0x8000_0002.
        TickKernel.prepareWon(w, session: 0x8000_0002)
        TickKernel.publishWon(w, DoubleWord(first: 77, second: UInt(UInt32(0x8000_0002)) | 1 << 32))
        TickKernel.publishWon(w, DoubleWord(first: 1, second: 1 | 1 << 32))
        #expect(w.load(ordering: .relaxed) == DoubleWord(first: 77, second: UInt(UInt32(0x8000_0002)) | 1 << 32))
    }
}

/// Regionen unter Abschnittstempi (v1.20.314): Lage, Breite und Gesten über die Karte wie die Wiedergabe.
/// Karte: bis Puls 96 120 BPM (1000 Frames je Puls bei 48 kHz), danach 60 BPM (2000 Frames je Puls).
struct RegionTimeTests {
    let mapped = RegionTime(bpm: 120, map: TempoMap(version: 1, tempi: [(0, 120), (96, 60)], totalPulses: 960))

    @Test func withoutMapItIsTheProjectTempo() {
        let t = RegionTime(bpm: 120, map: nil)
        #expect(t.frames(6, at: 500, rate: 48_000) == 6_000)
        #expect(t.pulses(1_000, at: 500, rate: 48_000) == 1)
        #expect(t.seconds(atPulse: 48) == 1)
    }

    @Test func widthRunsAcrossTheTempoChange() {
        // 48 Pulse zu 1000 Frames, dann 48 000 Frames zu 2000 je Puls = 24 Pulse.
        #expect(abs(mapped.pulses(96_000, at: 48, rate: 48_000) - 72) < 1e-9)
        #expect(abs(mapped.frames(96, at: 48, rate: 48_000) - 144_000) < 1e-6)
        #expect(abs(mapped.seconds(atPulse: 144) - 4) < 1e-9)
    }

    @Test func fadeTrianglesFollowTheMappedPulses() {
        // Codex 73: 288 000 Frames ab Puls 0 enden bei Puls 192; die Einblendung von 48 000 Frames endet bei Puls 48 —
        // ein Viertel der Breite, nicht ein Sechstel. Die Ausblendung von 96 000 Frames beginnt bei Puls 144.
        let f = LinearRegionView.fadeFractions(mapped, start: 0, length: 288_000, fadeIn: 48_000, fadeOut: 96_000, rate: 48_000)
        #expect(abs(f.fadeIn - 0.25) < 1e-9)
        #expect(abs(f.fadeOut - 0.25) < 1e-9)
        let flat = LinearRegionView.fadeFractions(RegionTime(bpm: 120, map: nil), start: 0, length: 288_000,
                                                  fadeIn: 48_000, fadeOut: 96_000, rate: 48_000)
        #expect(abs(flat.fadeIn - 1.0 / 6) < 1e-9 && abs(flat.fadeOut - 1.0 / 3) < 1e-9)
    }

    @Test func rightEdgeSnapsToTheMappedGrid() {
        let r = AudioRegionRef(file: "x", start: 48, length: 48_000, sampleRate: 48_000)     // Ende bei Puls 96
        let e = LinearRegionView.gestureEdit(r, part: .right, dx: 96, snap: true, time: mapped, pointsPerPulse: 1,
                                             fileFrames: 1_000_000)
        #expect(e.length == 48_000 + 96 * 2_000, "Ende bei Puls 192")
    }

    @Test func leftEdgeInTheSlowSectionKeepsTheAudioInPlace() {
        let r = AudioRegionRef(file: "x", start: 144, offset: 20_000, length: 50_000, sampleRate: 48_000)
        let e = LinearRegionView.gestureEdit(r, part: .left, dx: -24, snap: true, time: mapped, pointsPerPulse: 1,
                                             fileFrames: nil)
        // Gewünscht Puls 120 (48 000 Frames früher), begrenzt auf den Dateianfang: 20 000 Frames = 10 Pulse.
        #expect(e.offset == 0 && e.length == 70_000)
        #expect(e.start.map { abs($0 - 134) < 1e-9 } == true)
    }

    @Test func fadeStepIsASixteenthWhereTheFadeIs() {
        let r = AudioRegionRef(file: "x", start: 96, length: 100_000, sampleRate: 48_000)
        #expect(LinearRegionView.fadeStep(r, part: .fadeIn, by: 1, time: mapped).fadeIn == 12_000)
        #expect(LinearRegionView.fadeStep(r, part: .fadeIn, by: 1, bpm: 120).fadeIn == 6_000)
    }
}

extension LinearAudioTests {
    @MainActor @Test func punchCutsAtBothSamplesAcrossInputBlocks() async throws {
        let window = LinearPunch(range: 96..<192, punch: true)
        let passes = try await record(blocks: 620, chunk: 512, latencyFrames: 85,
                                      songPulse: { [0, 96, 96, 192, 288][$0] },
                                      firstAnchorFrame: 77, punch: window)
        #expect(passes.count == 2)
        for (i, pass) in passes.enumerated() {
            #expect(pass.start == 96_000)
            #expect(pass.samples.count == 96_000)
            #expect(pass.samples.first == Float(96_077 + i * 96_000))
            #expect(pass.samples.last == Float(192_076 + i * 96_000))
        }
    }

    @MainActor @Test func audioPassesUndoAndRoundTrip() throws {
        let e = SequencerEngine()
        let id = try #require(e.rack.addLinearChannel(name: "Audio"))
        let um = e.documentUndo
        um.groupsByEvent = false
        e.undoManager = um
        func step(_ body: () -> Void) { um.beginUndoGrouping(); body(); um.endUndoGrouping() }
        var take = LinearTake(writer: 0, start: 0, framesPerPulse: 1000, sampleRate: 48000,
                              armGeneration: 1, sequence: 1, cycle: 96, transport: 1)
        for n in 1...3 {
            take.sequence = UInt64(n)
            take.start = n == 1 ? 12_000 : 0
            take.atCycleStart = n != 1
            let r = e.rack.linear.recordedRegion(take, track: id, file: "take-\(n).caf", frames: n * 100)
            step { e.addLinearTake(id, r) }
        }
        func regions() -> [AudioRegionRef] { e.rack.channel(id)?.audioLinear?.regions ?? [] }
        let last = try #require(regions().first)
        #expect(regions().count == 1)
        #expect(last.file == "take-3.caf")
        let target = RegionTarget(track: id, id: last.id, kind: .audio)
        step { e.changeTake(target, index: nil, actionName: "Stale", expectedCount: 2) }
        #expect(regions() == [last])
        step { e.changeTake(target, index: 0, actionName: "Choose") }
        #expect(regions().first?.length == 100)
        #expect(regions().first?.start == 12)
        var moved = last
        moved.start = 96
        moved.choosePass(0)
        #expect(moved.start == 108)
        moved.choosePass(2)
        #expect(moved.start == 96)
        let settings = LinearAudioSettings(regions: regions())
        let manager = PresetManager()
        let data = try #require(manager.encode(bpm: 120, swing: 50, patterns: [], instruments: e.rack.channels))
        guard case .modern(let saved) = try manager.decode(data).get() else {
            Issue.record("Expected a project with linear audio")
            return
        }
        #expect(saved.linearChannels?.first?.audioLinear?.regions == settings.regions)
        step { e.changeTake(target, index: nil, actionName: "Delete") }
        #expect(regions().first?.takes == nil)
        um.undo()
        #expect(regions() == settings.regions)
        um.undo()
        #expect(regions() == [last])
        take.transport = 2
        let separate = e.rack.linear.recordedRegion(take, track: id, file: "new.caf", frames: 10)
        #expect(separate.id != last.id)
    }
}
