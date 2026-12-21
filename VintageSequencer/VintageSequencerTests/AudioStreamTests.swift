import Testing
import Foundation
import AVFoundation
import Atomics
@testable import VintageSequencer

// Lineare Audiospur, Etappe 3a: Vorladen in Paketen (v1.20.173, Aufträge der Wiedergabe ab v1.20.174), Aufnahme über einen Ring auf die Platte.

private func tempURL(_ name: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("fof-stream-\(UUID().uuidString)-\(name).caf")
}

/// Datei mit Rampenmaterial: links Frame·1e-6, rechts negativ. Jeder Frame ist eindeutig.
private func rampFile(frames: Int, rate: Double = 48_000) throws -> URL {
    let url = tempURL("ramp")
    let f = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
                                                        AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 32,
                                                        AVLinearPCMIsFloatKey: true],
                            commonFormat: .pcmFormatFloat32, interleaved: false)
    let chunk = 65_536
    let buf = try #require(AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(chunk)))
    var pos = 0
    while pos < frames {
        let k = min(chunk, frames - pos)
        for i in 0..<k { buf.floatChannelData![0][i] = ramp(pos + i); buf.floatChannelData![1][i] = -ramp(pos + i) }
        buf.frameLength = AVAudioFrameCount(k)
        try f.write(from: buf)
        pos += k
    }
    return url
}

/// Datei mit konstantem Wert (anderes Material als die Rampe).
private func constFile(frames: Int, value: Float) throws -> URL {
    let url = tempURL("const")
    let f = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000.0,
                                                        AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 32,
                                                        AVLinearPCMIsFloatKey: true],
                            commonFormat: .pcmFormatFloat32, interleaved: false)
    let buf = try #require(AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(frames)))
    for i in 0..<frames { buf.floatChannelData![0][i] = value; buf.floatChannelData![1][i] = value }
    buf.frameLength = AVAudioFrameCount(frames)
    try f.write(from: buf)
    return url
}

private func ramp(_ i: Int) -> Float { Float(i % 1_000_000) * 1e-6 + 1e-3 }

private final class Buffers {
    let l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>, n: Int
    init(_ n: Int) { self.n = n; l = .allocate(capacity: n); r = .allocate(capacity: n); zero() }
    func zero() { l.update(repeating: 0, count: n); r.update(repeating: 0, count: n) }
    deinit { l.deallocate(); r.deallocate() }
}


/// Referenz: Song-Frame `x` einer Region (Lage `s`, Dateianfang `o`).
private struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private func expected(_ x: Int, _ s: Int, _ o: Int) -> (Float, Float) { (ramp(o + x - s), -ramp(o + x - s)) }

/// Spielt `[from, to)` in Aufrufen zu `chunk` Frames, mit einem Lese-Durchlauf vor jedem Aufruf.
/// Rückgabe: Frames, die von der Referenz abweichen (beide Kanäle geprüft).
private func play(_ t: AudioStreamTrack, _ reader: AudioStreamReader, session: UInt64 = 1, from: Int, to: Int,
                  chunk: Int, passes: Int = 1, jump: UInt64 = 0, ref: (Int) -> (Float, Float)) -> Int {
    let b = Buffers(chunk)
    var wrong = 0, f = from
    while f < to {
        let n = min(chunk, to - f)
        for _ in 0..<passes { reader.pass() }
        b.zero()
        t.render(session: session, frame: f, frames: n, jump: f == from ? jump : 0, l: b.l, r: b.r)
        for i in 0..<n {
            let (el, er) = ref(f + i)
            if b.l[i] != el || b.r[i] != er { wrong += 1 }
        }
        f += n
    }
    return wrong
}

@Suite(.serialized) struct AudioStreamTests {

    /// Überlappende Regionen werden zu Abschnitten: [0,10) [10,20) [20,100) [200,210).
    @Test func regionLookupHandlesOverlaps() {
        let map = AudioRegionMap([.init(songStart: 0, length: 100, file: 1, fileOffset: 0),
                                  .init(songStart: 10, length: 10, file: 1, fileOffset: 0),
                                  .init(songStart: 200, length: 10, file: 1, fileOffset: 0)])
        #expect(map.count == 4)
        #expect(map.first(endingAfter: 50) == 2)
        #expect(map.first(endingAfter: 150) == 3)
        #expect(map.first(endingAfter: 500) == 4)
    }


    @Test func laterRegionCoversEarlierOne() {
        let segs = AudioRegionMap.flatten([.init(songStart: 0, length: 100, file: 1, fileOffset: 0),
                                           .init(songStart: 50, length: 20, file: 2, fileOffset: 7)])
        // Stücke tragen die Lage in ihrer ganzen Region (Hüllkurve, R9u-01).
        #expect(segs == [.init(songStart: 0, length: 50, file: 1, fileOffset: 0, envLength: 100),
                         .init(songStart: 50, length: 20, file: 2, fileOffset: 7, envLength: 20),
                         .init(songStart: 70, length: 30, file: 1, fileOffset: 70, envOffset: 70, envLength: 100)])
    }

    // MARK: Pakete (v1.20.174: die Wiedergabe erteilt Aufträge, der Lese-Thread führt aus)

    private func setup(frames: Int = 200_000, rate: Double = 48_000, maxPackets: Int = 96, retry: Int = 500)
        throws -> (URL, AudioStreamFiles, AudioStreamTrack, AudioStreamReader, Int) {
        let url = try rampFile(frames: frames, rate: rate)
        let files = AudioStreamFiles()
        let id = files.register(url)
        let t = AudioStreamTrack(config: AudioStreamConfig(sampleRate: rate), files: files)
        let reader = AudioStreamReader(sampleRate: rate, maxPacketsPerPass: maxPackets, retryPasses: retry)
        #expect(reader.add(t))
        return (url, files, t, reader, id)
    }

    /// Stillstand: Sprungziele vorbereiten (Wiedergabe erteilt, Lese-Thread füllt, Wiedergabe holt ab).
    private func prime(_ t: AudioStreamTrack, _ reader: AudioStreamReader, rounds: Int = 4) {
        for _ in 0..<rounds { t.idle(); reader.pass() }
        t.idle()
    }

    /// Angekündigter Start, beliebige Aufrufgrößen: jedes Sample beider Kanäle wie die Datei, kein Ausfall.
    @Test(arguments: [64, 1000, 4096]) func sequentialPlaybackMatchesTheFile(chunk: Int) throws {
        let (url, _, t, reader, id) = try setup()
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: 0)])
        let c0 = t.setCue(slot: 0, start: 0)
        prime(t, reader)
        #expect(play(t, reader, from: 0, to: 60_000, chunk: chunk, jump: c0) { expected($0, 0, 0) } == 0)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 0)
        #expect(t._ownershipIsExact)
    }

    /// Start ohne Ankündigung: genau der erste Aufruf still (gezählt), danach exakt.
    @Test func unannouncedStartIsLateThenExact() throws {
        let (url, _, t, reader, id) = try setup()
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: 0)])
        let b = Buffers(256)
        t.render(session: 1, frame: 0, frames: 256, l: b.l, r: b.r)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 256)
        #expect(play(t, reader, from: 256, to: 20_000, chunk: 256) { expected($0, 0, 0) } == 0)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 256)
    }

    /// Angekündigter Sprung vorwärts und weit rückwärts: nahtlos am Ziel und über das Ende des Satzes hinaus
    /// (Codex R7-03: die Hauptfolge setzt genau am übernommenen Vorrat fort).
    @Test func announcedJumpsForwardAndBackAreSeamless() throws {
        let (url, _, t, reader, id) = try setup()
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: 0)])
        let c0 = t.setCue(slot: 0, start: 0); let c1 = t.setCue(slot: 1, start: 150_000); let c2 = t.setCue(slot: 2, start: 10_000)
        prime(t, reader, rounds: 8)
        #expect(play(t, reader, from: 0, to: 10_000, chunk: 512, jump: c0) { expected($0, 0, 0) } == 0)
        #expect(play(t, reader, from: 150_000, to: 150_000 + 3 * t.config.cueFrames, chunk: 512, jump: c1) { expected($0, 0, 0) } == 0)
        #expect(play(t, reader, from: 10_000, to: 10_000 + 3 * t.config.cueFrames, chunk: 512, jump: c2) { expected($0, 0, 0) } == 0)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 0)
        #expect(t._ownershipIsExact)
    }

    /// Kurzer Cycle mit Zielende: jeder Durchgang übernimmt den neu vorbereiteten Satz, nichts hinter dem Ende.
    @Test func repeatedCycleReadoptsTheCue() throws {
        let (url, _, t, reader, id) = try setup()
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: 0)])
        t.runEnd.store(30_000, ordering: .relaxed)
        let cc = t.setCue(slot: 0, start: 20_000, end: 30_000)
        prime(t, reader)
        for _ in 0..<4 {
            #expect(play(t, reader, from: 20_000, to: 30_000, chunk: 500, jump: cc) { expected($0, 0, 0) } == 0)
        }
        #expect(t.underrunFrames.load(ordering: .relaxed) == 0)
        #expect(t._ownershipIsExact)
    }

    /// Nicht angekündigter Sprung: genau der Sprungaufruf still, dann exakt an der neuen Lage.
    @Test func unannouncedJumpRecovers() throws {
        let (url, _, t, reader, id) = try setup()
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: 0)])
        let c0 = t.setCue(slot: 0, start: 0)
        prime(t, reader)
        #expect(play(t, reader, from: 0, to: 5_000, chunk: 500, jump: c0) { expected($0, 0, 0) } == 0)
        let b = Buffers(500)
        t.render(session: 1, frame: 100_000, frames: 500, l: b.l, r: b.r)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 500)
        #expect(play(t, reader, from: 100_500, to: 120_000, chunk: 500) { expected($0, 0, 0) } == 0)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 500)
    }

    /// Neue Sitzung am selben Ort: keine Pakete der alten Sitzung, das Startziel ist wieder vorbereitet.
    @Test func newSessionStartsCleanAtTheSamePlace() throws {
        let (url, _, t, reader, id) = try setup()
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: 0)])
        let c0 = t.setCue(slot: 0, start: 0)
        prime(t, reader)
        #expect(play(t, reader, session: 1, from: 0, to: 8_000, chunk: 512, jump: c0) { expected($0, 0, 0) } == 0)
        prime(t, reader)
        #expect(play(t, reader, session: 2, from: 0, to: 8_000, chunk: 512, jump: c0) { expected($0, 0, 0) } == 0)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 0)
        #expect(t._ownershipIsExact)
    }

    /// Lücken und Dateiende sind Stille ohne Zählung; fehlende Datei und falsche Abtastrate still und genau mit
    /// den ausgegebenen Frames gezählt (Codex R7-08), die übrigen Regionen klingen; Mischbeiträge bleiben.
    @Test func gapsEndOfFileAndBadFilesAreSilentAndCountedExactly() throws {
        let (url, files, t, reader, id) = try setup(frames: 30_000)
        defer { try? FileManager.default.removeItem(at: url) }
        let missing = files.register(FileManager.default.temporaryDirectory.appendingPathComponent("fof-missing-\(UUID()).caf"))
        let other = try rampFile(frames: 10_000, rate: 44_100)
        defer { try? FileManager.default.removeItem(at: other) }
        let wrongRate = files.register(other)
        t.setRegions([.init(songStart: 0, length: 2_048, file: missing, fileOffset: 0),
                      .init(songStart: 2_048, length: 2_000, file: wrongRate, fileOffset: 0),
                      .init(songStart: 8_192, length: 40_000, file: id, fileOffset: 0)])   // Datei endet nach 30 000
        _ = t.setCue(slot: 1, start: 100_000)                                                // nie gespielt
        let c0 = t.setCue(slot: 0, start: 0)
        prime(t, reader)
        // Vorhandener Mischbeitrag 0,5 in beiden Kanälen bleibt erhalten.
        let b = Buffers(1_024)
        var f = 0, wrong = 0
        while f < 50_000 {
            reader.pass()
            for i in 0..<1_024 { b.l[i] = 0.5; b.r[i] = 0.5 }
            t.render(session: 1, frame: f, frames: 1_024, jump: f == 0 ? c0 : 0, l: b.l, r: b.r)
            for i in 0..<1_024 {
                let x = f + i
                let (el, er) = (8_192..<38_192).contains(x) ? expected(x, 8_192, 0) : (0, 0)
                if b.l[i] != el + 0.5 || b.r[i] != er + 0.5 { wrong += 1 }
            }
            f += 1_024
        }
        #expect(wrong == 0)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 0)
        #expect(t.failedFrames.load(ordering: .relaxed) == 2_048)
        #expect(t.mismatchFrames.load(ordering: .relaxed) == 2_000)
    }

    /// Fehlende Datei taucht auf: nach der Wartezeit und dem bereits gefüllten Vorlauf klingt sie.
    @Test func missingFileRecoversAfterTheRetryWait() throws {
        let (url, files, t, reader, _) = try setup(retry: 5)
        defer { try? FileManager.default.removeItem(at: url) }
        let later = FileManager.default.temporaryDirectory.appendingPathComponent("fof-later-\(UUID()).caf")
        defer { try? FileManager.default.removeItem(at: later) }
        let missing = files.register(later)
        t.setRegions([.init(songStart: 0, length: 200_000, file: missing, fileOffset: 0)])
        let c0 = t.setCue(slot: 0, start: 0)
        prime(t, reader)
        _ = play(t, reader, from: 0, to: 4_096, chunk: 512, jump: c0) { _ in (0, 0) }
        #expect(t.failedFrames.load(ordering: .relaxed) == 4_096)
        try FileManager.default.copyItem(at: url, to: later)
        let from = 4_096 + t.config.lead + 2 * t.config.packetFrames + t.config.cueFrames
        _ = play(t, reader, from: 4_096, to: from, chunk: 512) { _ in (0, 0) }
        #expect(play(t, reader, from: from, to: from + 20_000, chunk: 512) { expected($0, 0, 0) } == 0)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 0)
    }

    /// Überlappung und Gain: die später gelegte Region verdeckt, Gain wirkt.
    @Test func overlapAndGain() throws {
        let (url, _, t, reader, id) = try setup()
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 20_000, file: id, fileOffset: 0),
                      .init(songStart: 5_000, length: 5_000, file: id, fileOffset: 100_000, gain: 0.5)])
        let c0 = t.setCue(slot: 0, start: 0)
        prime(t, reader)
        #expect(play(t, reader, from: 0, to: 20_000, chunk: 700, jump: c0) { x in
            if (5_000..<10_000).contains(x) { let (a, b) = expected(x, 5_000, 100_000); return (a * 0.5, b * 0.5) }
            return expected(x, 0, 0)
        } == 0)
    }

    /// Viele winzige Regionen vor einer Lücke halten späteres Material nicht auf; der Lese-Durchlauf endet an
    /// seiner Lesegrenze.
    @Test func denseEarlyRegionsDoNotBlockLaterMaterial() throws {
        let (url, _, t, reader, id) = try setup(frames: 600_000)
        defer { try? FileManager.default.removeItem(at: url) }
        var regs: [AudioRegionMap.Region] = (0..<64).map { .init(songStart: $0, length: 1, file: id, fileOffset: $0 * 8_192) }
        regs.append(.init(songStart: 1_024, length: 4_096, file: id, fileOffset: 540_000))
        t.setRegions(regs)
        let c0 = t.setCue(slot: 0, start: 0)
        prime(t, reader)
        #expect(play(t, reader, from: 0, to: 6_000, chunk: 256, jump: c0) { x in
            if x < 64 { return expected(x, x, x * 8_192) }
            if (1_024..<5_120).contains(x) { return expected(x, 1_024, 540_000) }
            return (0, 0)
        } == 0)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 0)
    }

    /// Lesegrenze (Codex R8-04): der Durchlauf endet, sobald die Grenze erreicht ist; das angefangene Paket wird
    /// fertig gefüllt (höchstens so viele Zugriffe, wie Abschnitte hineinfallen). Zwei Spuren, die erste dauerhaft
    /// dicht, Budget ein Paket je Durchlauf: beide kommen abwechselnd dran.
    @Test func readLimitAndFairnessAcrossTracks() throws {
        let url = try rampFile(frames: 600_000)
        defer { try? FileManager.default.removeItem(at: url) }
        let files = AudioStreamFiles(); let id = files.register(url)
        let limited = AudioStreamReader(maxPacketsPerPass: 96, maxReadsPerPass: 10)
        let dense = AudioStreamTrack(files: files), plain = AudioStreamTrack(files: files)
        #expect(limited.add(dense) && limited.add(plain))
        dense.setRegions((0..<4_096).map { .init(songStart: $0 * 2, length: 1, file: id, fileOffset: $0) })
        plain.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: 0)])
        _ = dense.setCue(slot: 0, start: 0); _ = plain.setCue(slot: 0, start: 0)
        dense.idle(); plain.idle()
        let before = limited.readCount.load(ordering: .relaxed)
        let n = limited.pass()
        let reads = limited.readCount.load(ordering: .relaxed) - before
        #expect(n >= 1 && n <= 2)
        #expect(reads >= 10 && reads <= 10 + dense.packetFrames)
        // Ein Paket je Durchlauf: die Spuren wechseln sich ab.
        let one = AudioStreamReader(maxPacketsPerPass: 1)
        limited.remove(dense); limited.remove(plain)
        #expect(one.add(dense) && one.add(plain))
        let d0 = dense.done.count, p0 = plain.done.count
        for _ in 0..<6 { one.pass() }
        #expect(dense.done.count - d0 == 3 && plain.done.count - p0 == 3)
    }

    // MARK: Kanten (Codex R7-01, R7-04, R7-05)

    /// Zwei Ziele auf derselben Lage: nur das ausgeführte zählt. Ist nur das andere vorbereitet, bleibt der
    /// Sprungaufruf still (genau gezählt), danach exakt; das vorbereitete wird nicht verwendet.
    @Test func theExecutedCueDecidesNotThePosition() throws {
        let (url, _, t, reader, id) = try setup()
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: 0)])
        let c0 = t.setCue(slot: 0, start: 0)
        prime(t, reader)
        _ = play(t, reader, from: 0, to: 4_000, chunk: 500, jump: c0) { _ in (0, 0) }
        let seek = t.setCue(slot: 1, start: 40_000)
        prime(t, reader)
        let cycle = t.setCue(slot: 2, start: 40_000)         // angekündigt, aber nicht vorbereitet
        let b = Buffers(500)
        t.render(session: 1, frame: 40_000, frames: 500, jump: cycle, l: b.l, r: b.r)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 500)
        #expect((0..<500).allSatisfy { b.l[$0] == 0 && b.r[$0] == 0 })
        #expect(play(t, reader, from: 40_500, to: 44_000, chunk: 500) { expected($0, 0, 0) } == 0)
        // Das vorbereitete Ziel (gleiche Lage) springt sauber, auch ohne Lageänderung als Kante.
        _ = t.setCue(slot: 1, start: nil)
        let here = t.setCue(slot: 3, start: 44_000)
        prime(t, reader)
        #expect(play(t, reader, from: 44_000, to: 60_000, chunk: 500, jump: here) { expected($0, 0, 0) } == 0)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 500)
        _ = seek
        #expect(t._ownershipIsExact)
    }

    /// Prüft eine Folge auf: erst alte Fassung, ab einem Punkt ≥ `edge` nur die neue, ohne Ausfall.
    private func editRun(_ t: AudioStreamTrack, _ reader: AudioStreamReader, from: Int, to: Int, chunk: Int,
                         edge: Int, oldOff: Int, newOff: Int, passes: Int = 1, stall: Int = 0) -> (wrong: Int, switchAt: Int) {
        let b = Buffers(chunk)
        var f = from, wrong = 0, switchAt = -1, call = 0
        while f < to {
            let n = min(chunk, to - f)
            if call >= stall { for _ in 0..<passes { reader.pass() } }
            call += 1
            b.zero()
            t.render(session: 1, frame: f, frames: n, l: b.l, r: b.r)
            for i in 0..<n {
                let x = f + i
                let isNew = b.l[i] == expected(x, 0, newOff).0 && b.r[i] == expected(x, 0, newOff).1
                let isOld = b.l[i] == expected(x, 0, oldOff).0 && b.r[i] == expected(x, 0, oldOff).1
                if switchAt < 0 {
                    if isNew && x >= edge { switchAt = x } else if !isOld { wrong += 1 }
                } else if !isNew { wrong += 1 }
            }
            f += n
        }
        return (wrong, switchAt)
    }

    /// Regionenänderung mitten in einem Paket: alte Fassung bis zur Kante, ab dort nur die neue, lückenlos.
    @Test(arguments: [300, 4096]) func editEdgeIsExactAndGapless(chunk: Int) throws {
        let (url, _, t, reader, id) = try setup(frames: 400_000)
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: 0)])
        let c0 = t.setCue(slot: 0, start: 0)
        prime(t, reader)
        let at = 10 * chunk + 300
        #expect(play(t, reader, from: 0, to: at, chunk: chunk, jump: c0) { expected($0, 0, 0) } == 0)
        t.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: 100_000)])
        let edge = at + t.config.editLead
        let r = editRun(t, reader, from: at, to: at + 60_000, chunk: chunk, edge: edge, oldOff: 0, newOff: 100_000)
        #expect(r.wrong == 0)
        #expect(r.switchAt == edge)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 0)
        #expect(t._ownershipIsExact)
    }

    /// Verspätete neue Fassung (Lese-Thread steht über die Kante hinaus, danach knappes Budget von 1 bzw. 2
    /// Paketen je Durchlauf): die alte Fassung spielt weiter, bis die neue lückenlos vorliegt; nie eine Lücke,
    /// nie zurück zur alten (Codex R7-02).
    @Test(arguments: [1, 2]) func lateEditKeepsTheOldVersionUntilTheNewIsComplete(budget: Int) throws {
        let (url, _, t, reader, id) = try setup(frames: 400_000, maxPackets: budget)
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 300_000, file: id, fileOffset: 0)])
        let c0 = t.setCue(slot: 0, start: 0)
        prime(t, reader, rounds: 40)
        // Vorlauf aufbauen: kleinere Aufrufe als ein Paket.
        _ = play(t, reader, from: 0, to: 30_000, chunk: 256, passes: 2, jump: c0) { _ in (0, 0) }
        let base = t.underrunFrames.load(ordering: .relaxed)
        t.setRegions([.init(songStart: 0, length: 300_000, file: id, fileOffset: 100_000)])
        let r = editRun(t, reader, from: 30_000, to: 120_000, chunk: 256, edge: 30_000 + t.config.editLead,
                        oldOff: 0, newOff: 100_000, passes: 2, stall: 30)
        #expect(r.wrong == 0)
        #expect(r.switchAt >= 30_000 + 30 * 256)                 // frühestens, wenn der Lese-Thread wieder läuft
        #expect(t.underrunFrames.load(ordering: .relaxed) == base)
        #expect(t._ownershipIsExact)
    }

    /// Zwei Edits kurz hintereinander (A → B → C) und ein Sprung dazwischen: jede klingende Fassung exakt,
    /// nach dem letzten Edit nur noch C (Codex R7-01).
    @Test func editsInQuickSuccessionAndAJump() throws {
        let (url, _, t, reader, id) = try setup(frames: 400_000)
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 300_000, file: id, fileOffset: 0)])
        let c0 = t.setCue(slot: 0, start: 0)
        prime(t, reader)
        _ = play(t, reader, from: 0, to: 8_000, chunk: 512, jump: c0) { _ in (0, 0) }
        t.setRegions([.init(songStart: 0, length: 300_000, file: id, fileOffset: 50_000)])
        _ = play(t, reader, from: 8_000, to: 9_024, chunk: 512) { _ in (0, 0) }
        t.setRegions([.init(songStart: 0, length: 300_000, file: id, fileOffset: 100_000)])
        let j = t.setCue(slot: 1, start: 60_000)
        let b = Buffers(512)
        var f = 9_024, wrong = 0
        for k in 0..<200 {
            reader.pass()
            if k == 40 { f = 60_000 }
            b.zero()
            t.render(session: 1, frame: f, frames: 512, jump: k == 40 ? j : 0, l: b.l, r: b.r)
            for i in 0..<512 {
                let x = f + i
                let ok = [0, 50_000, 100_000].contains { o in b.l[i] == expected(x, 0, o).0 && b.r[i] == expected(x, 0, o).1 }
                if !ok && !(b.l[i] == 0 && b.r[i] == 0) { wrong += 1 }
                if k >= 120, !(b.l[i] == expected(x, 0, 100_000).0) { wrong += 1 }
            }
            f += 512
        }
        #expect(wrong == 0)
        #expect(t._ownershipIsExact)
    }

    /// Teilweise gefülltes Ziel wird übernommen, danach zurückgezogen, dann eine Regionenänderung, dann ein
    /// Sprung ohne Ziel: Rest kommt nach, alte Fassung bis zur Kante, nichts geht verloren (Codex R7-04).
    @Test func adoptedPartialCueThenWithdrawalEditAndPlainJump() throws {
        let (url, _, t, reader, id) = try setup(frames: 400_000, maxPackets: 2)
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: 0)])
        let c = t.setCue(slot: 0, start: 50_000)
        t.idle(); reader.pass(); t.idle()                     // zwei Pakete von zwölf fertig
        let b = Buffers(256)
        t.render(session: 1, frame: 50_000, frames: 256, jump: c, l: b.l, r: b.r)
        #expect((0..<256).allSatisfy { b.l[$0] == expected(50_000 + $0, 0, 0).0 })
        t.setCue(slot: 0, start: nil)
        #expect(play(t, reader, from: 50_256, to: 70_000, chunk: 256, passes: 3) { expected($0, 0, 0) } == 0)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 0)
        t.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: 100_000)])
        let r = editRun(t, reader, from: 70_000, to: 100_000, chunk: 256, edge: 70_000 + t.config.editLead,
                        oldOff: 0, newOff: 100_000, passes: 3)
        #expect(r.wrong == 0 && r.switchAt > 0)
        t.render(session: 1, frame: 5_000, frames: 256, l: b.l, r: b.r)
        _ = play(t, reader, from: 5_256, to: 30_000, chunk: 256, passes: 3) { _ in (0, 0) }
        #expect(t._ownershipIsExact)
    }

    /// Ankündigungen von einem eigenen Thread, während die Wiedergabe liest: jede gelesene Ankündigung ist
    /// in sich stimmig (Nummer gehört zu Lage und Ende).
    @Test func cueAnnouncementsAreReadConsistently() async throws {
        let t = AudioStreamTrack()
        let stop = ManagedAtomic<Bool>(false)
        let finished = ManagedAtomic<Bool>(false)
        let bad = ManagedAtomic<Int>(0)
        // Nur dieser Thread kündigt an: die k-te Ankündigung bekommt die Nummer k, Lage 7k, Ende 7k + 3.
        let th = Thread {
            var k = 0
            while !stop.load(ordering: .relaxed) {
                k += 1
                let id = t.setCue(slot: k & 3, start: k * 7, end: k * 7 + 3)
                if id != UInt64(k) { bad.wrappingIncrement(ordering: .relaxed) }
            }
            finished.store(true, ordering: .releasing)
        }
        th.start()
        for _ in 0..<200_000 {
            for s in 0..<AudioStreamTrack.cueSlots {
                if let c = t.cue(s), c.start != Int(c.id) * 7 || c.end != c.start + 3 { bad.wrappingIncrement(ordering: .relaxed) }
            }
        }
        stop.store(true, ordering: .relaxed)
        while !finished.load(ordering: .acquiring) { try await Task.sleep(nanoseconds: 1_000_000) }
        #expect(bad.load(ordering: .relaxed) == 0)
    }

    // MARK: Nachprüfung 8 (Codex R8-01, R8-03, R8-05, R8-06)

    /// Alle 256 Frames eine neue Karte (mehr als vier Fassungen während der Kante): bis zur tatsächlichen
    /// Kante durchgehend A, danach exakt die zuletzt gewählte Fassung, kein Ausfall; abgelöste Karten werden
    /// freigegeben (Codex R8-01).
    @Test func rapidEditsKeepTheRunningVersionUntilTheEdge() throws {
        let (url, _, t, reader, id) = try setup(frames: 600_000)
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 400_000, file: id, fileOffset: 0)])
        let c0 = t.setCue(slot: 0, start: 0)
        prime(t, reader)
        _ = play(t, reader, from: 0, to: 10_240, chunk: 256, jump: c0) { _ in (0, 0) }
        let b = Buffers(256)
        var f = 10_240, wrong = 0, switchAt = -1, maxHeld = 0
        for k in 0..<400 {
            if k < 30 { t.setRegions([.init(songStart: 0, length: 400_000, file: id, fileOffset: 1_000 * (k + 1))]) }
            b.zero()
            t.render(session: 1, frame: f, frames: 256, l: b.l, r: b.r)
            reader.pass()
            t.pruneMaps()
            maxHeld = max(maxHeld, t._heldMaps)
            for i in 0..<256 {
                let x = f + i
                if switchAt < 0, b.l[i] == expected(x, 0, 0).0, b.r[i] == expected(x, 0, 0).1 { continue }
                if switchAt < 0 { switchAt = x }
                if b.l[i] != expected(x, 0, 30_000).0 || b.r[i] != expected(x, 0, 30_000).1 { wrong += 1 }
            }
            f += 256
        }
        #expect(wrong == 0)
        #expect(switchAt > 10_240 + 30 * 256)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 0)
        #expect(maxHeld <= 3)                                    // laufende, offene neue und neueste (Codex R9a-04)
        #expect(t._heldMaps <= 2)
        #expect(t._ownershipIsExact)
    }

    /// 4096er-Sprungaufruf, vom Ziel ist nur das erste Paket fertig: das Präfix klingt exakt, der Rest des
    /// Aufrufs ist still und genau gezählt, der nächste Aufruf exakt (Codex R8-03).
    @Test func partlyPreparedCueAtALargeCall() throws {
        let (url, _, t, reader, id) = try setup(maxPackets: 1)
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: 0)])
        let c = t.setCue(slot: 0, start: 40_000)
        t.idle(); reader.pass(); t.idle()
        let b = Buffers(4_096)
        t.render(session: 1, frame: 40_000, frames: 4_096, jump: c, l: b.l, r: b.r)
        #expect((0..<1_024).allSatisfy { b.l[$0] == expected(40_000 + $0, 0, 0).0 && b.r[$0] == expected(40_000 + $0, 0, 0).1 })
        #expect((1_024..<4_096).allSatisfy { b.l[$0] == 0 && b.r[$0] == 0 })
        #expect(t.underrunFrames.load(ordering: .relaxed) == 3_072)
        #expect(play(t, reader, from: 44_096, to: 60_000, chunk: 4_096, passes: 12) { expected($0, 0, 0) } == 0)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 3_072)
    }

    /// Unvorbereiteter Sprung mit acht wartenden Zielaufträgen: die Aufträge der neuen Folge gehen vor, der
    /// zweite Aufruf klingt (Codex R8-03).
    @Test func unpreparedJumpIsNotQueuedBehindCues() throws {
        let (url, _, t, reader, id) = try setup(maxPackets: 8)
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: 0)])
        for k in 0..<4 { _ = t.setCue(slot: k, start: 20_000 * (k + 1)) }
        t.idle()                                                 // acht Zielaufträge warten
        let b = Buffers(512)
        t.render(session: 2, frame: 150_000, frames: 512, l: b.l, r: b.r)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 512)
        reader.pass()
        #expect(play(t, reader, session: 2, from: 150_512, to: 170_000, chunk: 512) { expected($0, 0, 0) } == 0)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 512)
    }

    /// Neun einzelne Fehlframes in einem Paket und ein Ratenfehler dazwischen: genau gezählt, Ursachen getrennt;
    /// ein nie gespieltes Ziel mit Fehlern zählt nicht (Codex R8-05).
    @Test func manyBadRunsCountExactly() throws {
        let (url, files, t, reader, id) = try setup()
        defer { try? FileManager.default.removeItem(at: url) }
        let missing = files.register(FileManager.default.temporaryDirectory.appendingPathComponent("fof-missing-\(UUID()).caf"))
        let other = try rampFile(frames: 10_000, rate: 44_100)
        defer { try? FileManager.default.removeItem(at: other) }
        let wrongRate = files.register(other)
        var regs: [AudioRegionMap.Region] = [.init(songStart: 0, length: 4_096, file: id, fileOffset: 0)]
        for k in 0..<9 { regs.append(.init(songStart: 100 + 2 * k, length: 1, file: missing, fileOffset: 0)) }
        regs.append(.init(songStart: 200, length: 5, file: wrongRate, fileOffset: 0))
        regs.append(.init(songStart: 90_000, length: 3_000, file: missing, fileOffset: 0))     // nur im nie gespielten Ziel
        t.setRegions(regs)
        let c0 = t.setCue(slot: 0, start: 0); _ = t.setCue(slot: 1, start: 90_000)
        prime(t, reader)
        _ = play(t, reader, from: 0, to: 2_048, chunk: 512, jump: c0) { _ in (0, 0) }
        #expect(t.failedFrames.load(ordering: .relaxed) == 9)
        #expect(t.mismatchFrames.load(ordering: .relaxed) == 5)
    }

    /// Kaltstart ohne Ziel, ein Paket je Durchlauf, Aufruf = Paket: genau der erste Aufruf still, danach exakt
    /// (Codex R9a-03: angefordert wird ab dem nächsten Aufruf, nicht ab dem schon vergangenen).
    @Test func coldStartCatchesUpWithOnePacketPerPass() throws {
        let (url, _, t, reader, id) = try setup(maxPackets: 1)
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: 0)])
        let b = Buffers(1_024)
        t.render(session: 1, frame: 50_000, frames: 1_024, l: b.l, r: b.r)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 1_024)
        #expect(play(t, reader, from: 51_024, to: 120_000, chunk: 1_024) { expected($0, 0, 0) } == 0)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 1_024)
        #expect(t._ownershipIsExact)
    }

    /// Wiedergabe hinkt einen Block hinterher (zwei Aufrufe ohne Durchlauf): verfallene Aufträge kommen ohne Lesen
    /// zurück, angefordert wird ab der Spielstelle; Ausfall nur in den zwei Aufrufen.
    @Test func expiredJobsDoNotHoldTheRestart() throws {
        let (url, _, t, reader, id) = try setup(maxPackets: 2)
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: 0)])
        let b = Buffers(2_048)
        t.render(session: 1, frame: 10_000, frames: 2_048, l: b.l, r: b.r)
        b.zero()
        t.render(session: 1, frame: 12_048, frames: 2_048, l: b.l, r: b.r)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 4_096)
        let reads0 = reader.readCount.load(ordering: .relaxed)
        #expect(play(t, reader, from: 14_096, to: 80_000, chunk: 2_048) { expected($0, 0, 0) } == 0)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 4_096)
        // Die zwei Pakete für [12 048, 14 096) wurden nie gelesen.
        #expect(reader.readCount.load(ordering: .relaxed) - reads0 <= (80_000 - 14_096) / 1_024 + 2 * 8 + 2)
        #expect(t._ownershipIsExact)
    }

    /// Kurzer Read ohne Fehler (80 bzw. 0 von 100 bis zum Dateiende): genau 20 bzw. 100 Fehlerframes, dahinter
    /// Dateiende ohne Zählung, Teilmix über Paketgrenzen, die Datei wird danach neu geöffnet (Codex R9a-05).
    @Test(arguments: [80, 0]) func shortReadKeepsTheKnownEnd(got: Int) throws {
        let (url, files, t, reader, id) = try setup(frames: 1_124)
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 3_000, file: id, fileOffset: 0)])
        files._limitRead = { n in n == 100 ? got : n }
        let c0 = t.setCue(slot: 0, start: 0)
        prime(t, reader)
        let wrong = play(t, reader, from: 0, to: 4_000, chunk: 300, jump: c0) { x in
            x < 1_024 + got ? expected(x, 0, 0) : (0, 0)
        }
        #expect(wrong == 0)
        #expect(t.failedFrames.load(ordering: .relaxed) == 100 - got)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 0)
        files._limitRead = nil
    }

    /// Fehlerwartezeit endet mit dem Namensraum: die Datei taucht auf, die Spur wird neu angemeldet und klingt
    /// sofort statt erst nach der Wartezeit (Codex R9a-06).
    @Test func failureWaitEndsWithTheRegistration() throws {
        let (url, files, t, reader, _) = try setup(retry: 100_000)
        defer { try? FileManager.default.removeItem(at: url) }
        let later = FileManager.default.temporaryDirectory.appendingPathComponent("fof-later-\(UUID()).caf")
        defer { try? FileManager.default.removeItem(at: later) }
        let missing = files.register(later)
        t.setRegions([.init(songStart: 0, length: 200_000, file: missing, fileOffset: 0)])
        let c0 = t.setCue(slot: 0, start: 0)
        prime(t, reader)
        _ = play(t, reader, from: 0, to: 2_048, chunk: 512, jump: c0) { _ in (0, 0) }
        #expect(t.failedFrames.load(ordering: .relaxed) == 2_048)
        reader.remove(t)
        try FileManager.default.copyItem(at: url, to: later)
        let fresh = AudioStreamTrack(files: files)
        fresh.setRegions([.init(songStart: 0, length: 200_000, file: missing, fileOffset: 0)])
        #expect(reader.add(fresh))
        let c1 = fresh.setCue(slot: 0, start: 0)
        prime(fresh, reader)
        #expect(play(fresh, reader, from: 0, to: 20_000, chunk: 512, jump: c1) { expected($0, 0, 0) } == 0)
        #expect(fresh.failedFrames.load(ordering: .relaxed) == 0)
    }

    /// Rückwärtssprung ohne Ziel, Lese-Thread läuft zwischen den ersten Aufträgen und der Meldung der neuen
    /// Spielstelle (ein gefülltes Paket je Durchlauf): genau der Sprungaufruf still, danach exakt (Codex R9c-01).
    @Test func backwardJumpWithReaderBetweenIssueAndReport() throws {
        let (url, _, t, reader, id) = try setup(maxPackets: 1)
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: 0)])
        let c0 = t.setCue(slot: 0, start: 0)
        prime(t, reader)
        #expect(play(t, reader, from: 0, to: 51_200, chunk: 1_024, passes: 2, jump: c0) { expected($0, 0, 0) } == 0)
        let base = t.underrunFrames.load(ordering: .relaxed)
        t._afterIssue = { _ = reader.pass() }
        defer { t._afterIssue = nil }
        let b = Buffers(1_024)
        var f = 4_000, wrong = 0
        for k in 0..<40 {
            b.zero()
            t.render(session: 1, frame: f, frames: 1_024, l: b.l, r: b.r)
            if k > 0 { for i in 0..<1_024 where b.l[i] != expected(f + i, 0, 0).0 || b.r[i] != expected(f + i, 0, 0).1 { wrong += 1 } }
            f += 1_024
        }
        #expect(wrong == 0)
        #expect(t.underrunFrames.load(ordering: .relaxed) - base == 1_024)
        #expect(t._ownershipIsExact)
    }

    /// Gleichlauf rückwärts (−1 und −4 Frames) mit wartenden Aufträgen: nichts verfällt zu früh, exakt.
    @Test(arguments: [1, 4]) func slipBackKeepsPendingJobs(back: Int) throws {
        let (url, _, t, reader, id) = try setup(maxPackets: 2)
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: 0)])
        let c0 = t.setCue(slot: 0, start: 0)
        prime(t, reader)
        let b = Buffers(1_024)
        var f = 0, wrong = 0
        for k in 0..<60 {
            if k > 0, k % 7 == 0 { f -= back }
            b.zero()
            t.render(session: 1, frame: f, frames: 1_024, jump: k == 0 ? c0 : 0, l: b.l, r: b.r)
            for i in 0..<1_024 where b.l[i] != expected(f + i, 0, 0).0 || b.r[i] != expected(f + i, 0, 0).1 { wrong += 1 }
            reader.pass()
            f += 1_024
        }
        #expect(wrong == 0)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 0)
    }

    /// Main veröffentlicht und gibt frei genau zwischen Übernahme und Nutzungsmeldung, in jedem Aufruf: keine
    /// benutzte Fassung fehlt dem Lese-Thread, kein Ausfall, bis zur Kante die alte Fassung (Codex R9c-02).
    @Test func mapsSurviveReleaseBetweenAdoptionAndReport() throws {
        let (url, _, t, reader, id) = try setup(frames: 600_000)
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 400_000, file: id, fileOffset: 0)])
        let c0 = t.setCue(slot: 0, start: 0)
        prime(t, reader)
        _ = play(t, reader, from: 0, to: 10_240, chunk: 256, jump: c0) { _ in (0, 0) }
        var k = 0
        t._afterIssue = {
            k += 1
            if k < 40 { t.setRegions([.init(songStart: 0, length: 400_000, file: id, fileOffset: 1_000 * k)]) }
            t.pruneMaps()
        }
        defer { t._afterIssue = nil }
        let b = Buffers(256)
        var f = 10_240, wrong = 0, switched = false
        for _ in 0..<600 {
            b.zero()
            reader.pass()
            t.render(session: 1, frame: f, frames: 256, l: b.l, r: b.r)
            for i in 0..<256 {
                let x = f + i
                if !switched, b.l[i] == expected(x, 0, 0).0, b.r[i] == expected(x, 0, 0).1 { continue }
                switched = true
                if b.l[i] != expected(x, 0, 39_000).0 || b.r[i] != expected(x, 0, 39_000).1 { wrong += 1 }
            }
            f += 256
        }
        #expect(wrong == 0)
        #expect(t._missingMaps == 0)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 0)
        #expect(t._ownershipIsExact)
    }

    /// Harte Grenze je Durchlauf: auch wenn nur abgelöste Aufträge warten, entnimmt ein Durchlauf höchstens
    /// `maxTakesPerPass` (Codex R9c-03).
    @Test func passTakesAtMostItsLimit() throws {
        let url = try rampFile(frames: 200_000)
        defer { try? FileManager.default.removeItem(at: url) }
        let files = AudioStreamFiles(); let id = files.register(url)
        let t = AudioStreamTrack(files: files)
        let reader = AudioStreamReader(maxPacketsPerPass: 1, maxTakesPerPass: 5)
        #expect(reader.add(t))
        t.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: 0)])
        let b = Buffers(512)
        for k in 0..<6 { t.render(session: 1, frame: 100_000 * (k % 2) + k * 7, frames: 512, l: b.l, r: b.r) }  // Sprünge
        let before = reader.skippedCount.load(ordering: .relaxed)
        let n = reader.pass()
        #expect(reader.skippedCount.load(ordering: .relaxed) - before + n <= 5)
        #expect(reader.skippedCount.load(ordering: .relaxed) - before >= 4)
    }

    /// Geworfener Read hinter der Längenprüfung: Fehler genau bis zum Dateiende (100 Frames), Wartezeit gilt —
    /// in der Wartezeit kein neuer Öffnungsversuch, danach wieder exakt (Codex R9c-05).
    @Test func thrownReadKeepsTheEndAndWaits() throws {
        let (url, files, t, reader, id) = try setup(frames: 1_124, retry: 6)
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 3_000, file: id, fileOffset: 0),
                      .init(songStart: 20_000, length: 1_124, file: id, fileOffset: 0)])
        files._throwRead = { n in n == 100 }
        let c0 = t.setCue(slot: 0, start: 0)
        prime(t, reader)
        let reads0 = reader.readCount.load(ordering: .relaxed)
        let wrong = play(t, reader, from: 0, to: 4_000, chunk: 300, jump: c0) { x in x < 1_024 ? expected(x, 0, 0) : (0, 0) }
        #expect(wrong == 0)
        #expect(t.failedFrames.load(ordering: .relaxed) == 100)
        files._throwRead = nil
        // Nach der Wartezeit liest dieselbe Datei wieder exakt (zweite Region).
        let w2 = play(t, reader, from: 4_000, to: 22_000, chunk: 300) { x in
            (20_000..<21_124).contains(x) ? expected(x, 20_000, 0) : (0, 0)
        }
        #expect(w2 == 0)
        #expect(t.failedFrames.load(ordering: .relaxed) == 100)
        #expect(reader.readCount.load(ordering: .relaxed) > reads0)
    }

    /// Gleichzeitiges Abmelden aus zwei Threads während eines laufenden Durchlaufs: beide kehren erst nach dem
    /// Durchlauf zurück. Ein zerstörter Leser gibt Spur und Namensraum frei (Codex R8-06).
    @Test func concurrentRemoveWaitsAndDeinitReleases() async throws {
        let (url, _, t, reader, id) = try setup()
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: 0)])
        _ = t.setCue(slot: 0, start: 0)
        t.idle()
        let inFill = ManagedAtomic<Bool>(false), release = ManagedAtomic<Bool>(false), passDone = ManagedAtomic<Bool>(false)
        reader._beforeFill = {
            inFill.store(true, ordering: .releasing)
            while !release.load(ordering: .acquiring) { usleep(200) }
        }
        let worker = Thread { reader.pass(); passDone.store(true, ordering: .releasing) }
        worker.start()
        while !inFill.load(ordering: .acquiring) { try await Task.sleep(nanoseconds: 1_000_000) }
        let early = ManagedAtomic<Int>(0), returned = ManagedAtomic<Int>(0)
        for _ in 0..<2 {
            Thread {
                reader.remove(t)
                // Rückkehr erst nach Freigabe des Durchlaufs (die Sperre wird danach frei).
                if !release.load(ordering: .acquiring) { early.wrappingIncrement(ordering: .relaxed) }
                returned.wrappingIncrement(ordering: .relaxed)
            }.start()
        }
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(returned.load(ordering: .relaxed) == 0)
        // Solange die Abmeldung wartet, gehört der Namensraum dem ersten Leser (Codex R9a-01).
        let other = AudioStreamReader()
        let sibling = AudioStreamTrack(files: t.files)
        #expect(!other.add(sibling))
        reader._beforeFill = nil
        release.store(true, ordering: .releasing)
        while returned.load(ordering: .relaxed) < 2 { try await Task.sleep(nanoseconds: 1_000_000) }
        #expect(early.load(ordering: .relaxed) == 0)
        #expect(other.add(sibling))
        other.remove(sibling)
        // Zerstörter Leser ohne Abmelden.
        var temp: AudioStreamReader? = AudioStreamReader()
        #expect(temp?.add(t) == true)
        temp = nil
        let next = AudioStreamReader()
        #expect(next.add(t))
    }

    // MARK: Besitz und Größe (Codex R7-06, R7-07)

    /// Je Spur und je Dateinamensraum genau ein Leser. Nach dem Abmelden übernimmt ein anderer, auch wartende
    /// Aufträge; der Namensraum geht mit der Spur: dieselbe Kennung in einem anderen Namensraum (anderes
    /// Material) wird nie gelesen (Codex R8-02).
    @Test func exclusiveRegistrationAndHandover() throws {
        let (url, files, t, reader, id) = try setup()
        defer { try? FileManager.default.removeItem(at: url) }
        let other = try constFile(frames: 200_000, value: 0.25)
        defer { try? FileManager.default.removeItem(at: other) }
        let second = AudioStreamReader()
        #expect(!second.add(t))
        let sibling = AudioStreamTrack(files: files)
        #expect(!second.add(sibling))                                       // Namensraum gehört dem ersten Leser
        let files2 = AudioStreamFiles(); let id2 = files2.register(other)
        let foreign = AudioStreamTrack(files: files2)
        foreign.setRegions([.init(songStart: 0, length: 200_000, file: id2, fileOffset: 77)])
        #expect(second.add(foreign))
        #expect(!second.add(AudioStreamTrack(config: AudioStreamConfig(sampleRate: 96_000))))
        t.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: 0)])
        #expect(id == id2)
        let third = second
        let c0 = t.setCue(slot: 0, start: 0)
        prime(t, reader)
        _ = play(t, reader, from: 0, to: 6_000, chunk: 512, jump: c0) { _ in (0, 0) }
        let b = Buffers(512)
        t.render(session: 1, frame: 6_000, frames: 512, l: b.l, r: b.r)   // Aufträge erteilt, noch nicht ausgeführt
        reader.remove(t)
        #expect(third.add(t))
        #expect(play(t, third, from: 6_512, to: 40_000, chunk: 512) { expected($0, 0, 0) } == 0)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 0)
        #expect(t._ownershipIsExact)
    }

    /// Zufällige Folge aus Sprüngen, Ankündigungen, Rücknahmen, Edits, Sitzungen und Aufrufgrößen über viele
    /// Umläufe des Vorrats: nach jedem Schritt jedes Paket genau einmal.
    @Test func everyPacketHasExactlyOneOwner() throws {
        let (url, _, t, reader, id) = try setup(maxPackets: 7)
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: 0)])
        var rng = SplitMix(seed: 7)
        let b = Buffers(4_096)
        var f = 0, session: UInt64 = 1, ids: [UInt64] = [0, 0, 0, 0], ok = true
        for _ in 0..<3_000 {
            switch rng.next() % 20 {
            case 0: let s = Int(rng.next() % 4); ids[s] = t.setCue(slot: s, start: Int(rng.next() % 150_000))
            case 1: t.setCue(slot: Int(rng.next() % 4), start: nil)
            case 2: t.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: Int(rng.next() % 1000))])
            case 3: session += 1
            case 4: f = Int(rng.next() % 150_000)
            case 5: t.idle()
            default: break
            }
            if rng.next() % 3 != 0 { reader.pass() }
            let n = [64, 256, 512, 1_000, 4_096][Int(rng.next() % 5)]
            let jump = rng.next() % 8 == 0 ? ids[Int(rng.next() % 4)] : 0
            if let s = ids.firstIndex(of: jump), jump != 0, let c = t.cue(s) { f = c.start }
            t.render(session: session, frame: f, frames: n, jump: jump, l: b.l, r: b.r)
            f += n
            if !t._ownershipIsExact { ok = false; break }
        }
        #expect(ok)
    }

    /// Lese-Arbeiter und Wiedergabe gleichzeitig (eigene Threads), mit Sprüngen und einem Kartenwechsel:
    /// jedes klingende Sample stimmt mit einer der beiden Fassungen überein, kein Paket geht verloren.
    @Test func concurrentReaderAndRender() async throws {
        let (url, _, t, reader, id) = try setup(frames: 400_000)
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 300_000, file: id, fileOffset: 0)])
        let j0 = t.setCue(slot: 0, start: 0); let j1 = t.setCue(slot: 1, start: 100_000)
        reader.start()
        for _ in 0..<20 { t.idle(); try await Task.sleep(nanoseconds: 5_000_000) }
        let wrong = ManagedAtomic<Int>(0)
        let done = ManagedAtomic<Bool>(false)
        let th = Thread {
            let b = Buffers(512)
            var f = 0
            for k in 0..<1_200 {                              // ≈ 13 s Material, schneller als Echtzeit
                if k == 300 { f = 100_000 }                   // angekündigter Sprung
                if k == 700 { f = 20_000 }                    // nicht angekündigt
                b.zero()
                t.render(session: 1, frame: f, frames: 512, jump: k == 0 ? j0 : k == 300 ? j1 : 0, l: b.l, r: b.r)
                for i in 0..<512 where b.l[i] != 0 {
                    let x = f + i
                    if b.l[i] != ramp(x) && b.l[i] != ramp(x + 7) { wrong.wrappingIncrement(ordering: .relaxed) }
                    if b.r[i] != -b.l[i] { wrong.wrappingIncrement(ordering: .relaxed) }
                }
                f += 512
                usleep(1_500)
            }
            done.store(true, ordering: .releasing)
        }
        th.start()
        try await Task.sleep(nanoseconds: 400_000_000)
        t.setRegions([.init(songStart: 0, length: 300_000, file: id, fileOffset: 7)])
        while !done.load(ordering: .acquiring) { try await Task.sleep(nanoseconds: 10_000_000) }
        reader.stop()
        while reader.isWorkerAlive { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(wrong.load(ordering: .relaxed) == 0)
        // Restliche Aufträge abarbeiten, dann abholen: Bilanz exakt.
        for _ in 0..<4 { reader.pass(); t.idle() }
        #expect(t._ownershipIsExact)
    }

    /// Größe je Abtastrate, gemessen statt gerechnet: vier vorbereitete Ziele, Wiedergabe mit 64er und 4096er
    /// Aufrufen und ein Edit — kein Auftrag scheitert am Vorrat, kein Ausfall (Codex R7-07).
    @Test(arguments: [44_100.0, 48_000, 96_000, 192_000]) func poolCoversLeadEditAndCuesAtEveryRate(rate: Double) throws {
        let (url, _, t, reader, id) = try setup(frames: Int(rate * 4), rate: rate)
        defer { try? FileManager.default.removeItem(at: url) }
        let len = Int(rate * 4)
        t.setRegions([.init(songStart: 0, length: len, file: id, fileOffset: 0)])
        let c0 = t.setCue(slot: 0, start: 0)
        for s in 1..<4 { t.setCue(slot: s, start: Int(rate) * s / 2) }
        prime(t, reader, rounds: 40)
        for chunk in [64, 4_096] {
            _ = play(t, reader, session: UInt64(chunk), from: 0, to: Int(rate), chunk: chunk, passes: 2, jump: c0) { _ in (0, 0) }
            t.setRegions([.init(songStart: 0, length: len, file: id, fileOffset: 3)])
            _ = play(t, reader, session: UInt64(chunk), from: Int(rate), to: Int(rate * 2), chunk: chunk, passes: 2) { _ in (0, 0) }
            prime(t, reader, rounds: 40)
        }
        #expect(t.poolExhausted.load(ordering: .relaxed) == 0)
        #expect(t.underrunFrames.load(ordering: .relaxed) == 0)
        #expect(t._ownershipIsExact)
    }

    /// Genau ein Arbeiter (Codex STR-03): Stopp und sofortiger Neustart lassen den laufenden Arbeiter
    /// weiterlaufen; direkte Durchläufe sind mit ihm serialisiert; Abmelden wartet auf den Durchlauf.
    @Test func readerKeepsASingleWorker() async throws {
        let (url, _, t, reader, id) = try setup()
        defer { try? FileManager.default.removeItem(at: url) }
        t.setRegions([.init(songStart: 0, length: 200_000, file: id, fileOffset: 0)])
        _ = t.setCue(slot: 0, start: 0)
        for _ in 0..<20 { reader.start(); reader.stop(); t.idle(); reader.start(); reader.pass() }
        reader.stop()
        var waited = 0
        while reader.isWorkerAlive, waited < 200 { try await Task.sleep(nanoseconds: 5_000_000); waited += 1 }
        #expect(!reader.isWorkerAlive)
        reader.remove(t)
        t.idle()
        #expect(reader.pass() == 0)
    }

    /// Aufnahme: ein „Render“-Thread schiebt 3 s in 333er-Blöcken, die Datei enthält genau das.
    @MainActor @Test func writerRecordsEveryFrameToDisk() async throws {
        let url = tempURL("rec")
        defer { try? FileManager.default.removeItem(at: url) }
        let w = AudioStreamWriter(capacityFrames: 1 << 16)
        try w.begin(url: url, sampleRate: 48_000)
        let total = 3 * 48_000
        let pushed = ManagedAtomic<Bool>(false)
        let render = Thread {
            let b = Buffers(333)
            var pos = 0
            while pos < total {
                let k = min(333, total - pos)
                for i in 0..<k { b.l[i] = ramp(pos + i); b.r[i] = -ramp(pos + i) }
                w.push(l: b.l, r: b.r, frames: k, session: w.currentSession)
                pos += k
                usleep(500)
            }
            pushed.store(true, ordering: .relaxed)
        }
        render.start()
        while !pushed.load(ordering: .relaxed) { try await Task.sleep(nanoseconds: 10_000_000) }
        let result = await w.finish()
        #expect(result == .init(frames: total))
        let f = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        #expect(f.length == Int64(total))
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(total)))
        try f.read(into: buf)
        let l = buf.floatChannelData![0], r = buf.floatChannelData![1]
        #expect((0..<total).allSatisfy { l[$0] == ramp($0) && r[$0] == -ramp($0) })
    }

    /// Abschluss mitten im Schieben (Codex STR-01): alles Angenommene steht in der Datei, lückenlos
    /// ab Frame 0; danach nimmt der Writer nichts mehr an. Mehrfach mit wechselnder Lage.
    @MainActor @Test func finishWhilePushingKeepsEveryAcceptedFrame() async throws {
        for round in 0..<5 {
            let url = tempURL("race\(round)")
            defer { try? FileManager.default.removeItem(at: url) }
            let w = AudioStreamWriter(capacityFrames: 1 << 16)
            try w.begin(url: url, sampleRate: 48_000)
            let stop = ManagedAtomic<Bool>(false)
            let render = Thread {
                let b = Buffers(128)
                var pos = 0
                while !stop.load(ordering: .relaxed) {
                    for i in 0..<128 { b.l[i] = ramp(pos + i); b.r[i] = -ramp(pos + i) }
                    let before = w.acceptedFrames.load(ordering: .relaxed)
                    w.push(l: b.l, r: b.r, frames: 128, session: w.currentSession)
                    pos += w.acceptedFrames.load(ordering: .relaxed) - before
                    usleep(200)
                }
            }
            render.start()
            try await Task.sleep(nanoseconds: UInt64(20_000_000 + round * 7_000_000))
            let result = await w.finish()
            let accepted = w.acceptedFrames.load(ordering: .relaxed)
            stop.store(true, ordering: .relaxed)
            #expect(result.frames == accepted && !result.truncated && !result.failed)
            let f = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
            #expect(f.length == Int64(result.frames))
            let buf = try #require(AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(max(1, result.frames))))
            try f.read(into: buf)
            let l = buf.floatChannelData![0]
            #expect((0..<result.frames).allSatisfy { l[$0] == ramp($0) })
            try await Task.sleep(nanoseconds: 5_000_000)
            #expect(w.acceptedFrames.load(ordering: .relaxed) == accepted, "nach dem Abschluss nichts mehr angenommen")
        }
    }

    /// Voller Ring: die Annahme endet dort, die Datei ist das lückenlose Anfangsstück.
    @MainActor @Test func overflowTruncatesTheTakeInsteadOfLeavingAGap() async throws {
        let url = tempURL("drop")
        defer { try? FileManager.default.removeItem(at: url) }
        let w = AudioStreamWriter(capacityFrames: 1024)
        try w.begin(url: url, sampleRate: 48_000)
        let b = Buffers(48_000)
        for i in 0..<48_000 { b.l[i] = ramp(i) }
        w.push(l: b.l, r: b.r, frames: 48_000, session: w.currentSession)               // auf einen Schlag, schneller als die Platte
        w.push(l: b.l, r: b.r, frames: 100, session: w.currentSession)                   // nach dem Überlauf: nicht mehr angenommen
        let result = await w.finish()
        #expect(result.truncated)
        #expect(result.frames == w.acceptedFrames.load(ordering: .relaxed))
        #expect(result.frames < 48_000)
        let f = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(result.frames)))
        try f.read(into: buf)
        #expect((0..<result.frames).allSatisfy { buf.floatChannelData![0][$0] == ramp($0) })
    }

    /// Sitzung (Codex STR-02): zweites `begin` abgewiesen, doppeltes `finish` liefert dasselbe,
    /// `finish` ohne Aufnahme kehrt sofort zurück; danach ist ein neues `begin` möglich.
    @MainActor @Test func writerSessionTransitions() async throws {
        let w = AudioStreamWriter(capacityFrames: 4096)
        #expect(await w.finish() == .init(frames: 0))
        let a = tempURL("a"), c = tempURL("c")
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: c) }
        try w.begin(url: a, sampleRate: 48_000)
        #expect(throws: AudioStreamWriter.WriterError.self) { try w.begin(url: c, sampleRate: 48_000) }
        let b = Buffers(100)
        w.push(l: b.l, r: b.r, frames: 100, session: w.currentSession)
        async let r1 = w.finish()
        async let r2 = w.finish()
        let (x, y) = await (r1, r2)
        #expect(x == y && x.frames == 100)
        try w.begin(url: c, sampleRate: 48_000)
        w.push(l: b.l, r: b.r, frames: 50, session: w.currentSession)
        #expect(await w.finish().frames == 50)
    }

    // MARK: Nachprüfung 2 (Codex R2)

    /// R2-01: ein Aufruf, der die Sitzung von Take A las, schreibt nicht in Take B.
    @MainActor @Test func staleCallbackNeverWritesIntoTheNextTake() async throws {
        let a = tempURL("ta"), c = tempURL("tb")
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: c) }
        let w = AudioStreamWriter(capacityFrames: 4096)
        try w.begin(url: a, sampleRate: 48_000)
        let stale = w.currentSession                       // Eintritt eines Aufrufs in Take A
        _ = await w.finish()
        try w.begin(url: c, sampleRate: 48_000)
        let old = Buffers(64); for i in 0..<64 { old.l[i] = 9 }
        w.push(l: old.l, r: old.r, frames: 64, session: stale)   // der alte Aufruf läuft weiter
        let fresh = Buffers(32); for i in 0..<32 { fresh.l[i] = ramp(i) }
        w.push(l: fresh.l, r: fresh.r, frames: 32, session: w.currentSession)
        let r = await w.finish()
        #expect(r.frames == 32)
        let f = try AVAudioFile(forReading: c, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 64))
        try f.read(into: buf)
        #expect(buf.frameLength == 32 && (0..<32).allSatisfy { buf.floatChannelData![0][$0] == ramp($0) })
    }

    /// R2-07: wer auch immer zuerst zurückkommt, kann sofort neu beginnen.
    @MainActor @Test func anyWaiterCanRestartImmediately() async throws {
        let a = tempURL("wa"), c = tempURL("wc")
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: c) }
        let w = AudioStreamWriter(capacityFrames: 4096)
        try w.begin(url: a, sampleRate: 48_000)
        let first = Task { @MainActor () -> Bool in
            _ = await w.finish()
            do { try w.begin(url: c, sampleRate: 48_000); return true } catch { return false }
        }
        let second = Task { @MainActor () -> AudioStreamWriter.Result in await w.finish() }
        #expect(await first.value)
        _ = await second.value
        _ = await w.finish()
    }

    /// R2-07: Schreibfehler vor und nach geschriebenen Blöcken — gemeldet, Präfix exakt in der Datei
    /// (die Datei hat genau die gemeldeten Frames; der Schreib-Thread schreibt in wechselnden Stücken).
    @MainActor @Test func writeFailuresReportTheWrittenPrefix() async throws {
        for failAfter in [0, 2048] {
            let url = tempURL("fail\(failAfter)")
            defer { try? FileManager.default.removeItem(at: url) }
            let w = AudioStreamWriter(capacityFrames: 1 << 16)
            w._failWritesAfterFrames = failAfter
            w._writeChunkFrames = 1024                        // feste Schrittgröße (R4-05)
            try w.begin(url: url, sampleRate: 48_000)
            let b = Buffers(1024)
            for k in 0..<4 {                                  // Stück für Stück, damit je 1024 geschrieben werden
                for i in 0..<1024 { b.l[i] = ramp(k * 1024 + i) }
                w.push(l: b.l, r: b.r, frames: 1024, session: w.currentSession)
            }
            let r = await w.finish()
            #expect(r.failed)
            #expect(r.frames == failAfter)
            let f = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
            #expect(f.length == Int64(r.frames))
        }
    }
}
