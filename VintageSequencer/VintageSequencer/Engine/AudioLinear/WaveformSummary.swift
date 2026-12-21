import Foundation
import AVFoundation
import Accelerate
import Combine

// MARK: - Wellenformen der linearen Audiospur (v1.20.233)
//
// Idee nach Audacity (`SqliteSampleBlock::CalcSummary`, Summary256/Summary64k), eigenständig in Swift: je Datei
// Min/Max-Werte in mehreren Stufen (256, 4096, 65536 Frames je Eintrag, alle Kanäle zusammengefasst), einmal im
// Hintergrund aus der Datei gelesen. Die Zeichnung wählt je Bildspalte die gröbste Stufe, die noch in die Spalte passt;
// je Spalte werden so höchstens 16 Einträge zusammengefasst. Reiner Anzeige-Cache: getrennt vom Vorladen der Wiedergabe
// (`AudioStream`), keine Projektdaten, kein Tick- oder Render-Pfad.

/// Unveränderliche Zusammenfassung einer Datei.
final class WaveformSummary: @unchecked Sendable {
    struct Level {
        let block: Int
        let mins: [Float]
        let maxs: [Float]
    }
    /// Stufen; die gröbste (2²⁰ ≈ 22 s bei 48 kHz) hält auch weit herausgezoomte Spalten bei ≤ 16 Einträgen (R16-10).
    static let blocks = [256, 4096, 65536, 1_048_576]

    let frames: Int
    let levels: [Level]

    init(frames: Int, levels: [Level]) {
        self.frames = frames
        self.levels = levels
    }

    /// Speicherbedarf (für die Grenze des Caches).
    var bytes: Int { levels.reduce(0) { $0 + ($1.mins.count + $1.maxs.count) * MemoryLayout<Float>.size } }

    /// Min/Max je Spalte für die Frames `[from, from + length)` in `count` gleich breiten Spalten.
    /// Leere Spalten (außerhalb der Datei) liefern (0, 0).
    /// - Ausschnittgrenzen (R16-08): Einträge, die über `from` bzw. `from + length` hinausreichen, zählen nur, wenn die
    ///   Spalte sonst leer bliebe — eine weggeschnittene Spitze knapp vor dem Regionsanfang erscheint nicht.
    /// - `weight`: größter Pegelfaktor (Blenden, Pegel) in Frames `[a, b)` relativ zu `from`; je Eintrag angewandt,
    ///   damit eine Spalte über einer Blende den Pegel ihrer lautesten Stelle zeigt.
    func columns(from: Int, length: Int, count: Int,
                 weight: ((Int, Int) -> Float)? = nil) -> [(min: Float, max: Float)] {
        guard count > 0, length > 0, let fine = levels.first else { return [] }
        var out = [(min: Float, max: Float)](repeating: (0, 0), count: count)
        let span = Double(length) / Double(count)
        // Gröbste Stufe, deren Eintrag noch in eine Spalte passt; sonst die feinste.
        let level = levels.last { Double($0.block) <= span } ?? fine
        let n = level.mins.count
        guard n > 0 else { return out }
        // Nur Ränder, hinter denen die Datei weitergeht (am Dateiende ist ein angebrochener Eintrag nur Datei).
        let lower = max(0, from), upper = from + length < frames ? from + length : Int.max
        for c in 0..<count {
            let a = from + Int((Double(c) * span).rounded(.down))
            let b = max(a + 1, from + Int((Double(c + 1) * span).rounded(.down)))
            guard b > 0, a < frames else { continue }
            var i0 = max(0, a) / level.block
            var i1 = min(n, (min(b, frames) + level.block - 1) / level.block)
            guard i0 < i1 else { continue }
            // Ränder des Ausschnitts: nur ganz enthaltene Einträge, solange einer bleibt.
            if i0 * level.block < lower, i0 + 1 < i1 { i0 += 1 }
            if i1 * level.block > upper, i1 - 1 > i0 { i1 -= 1 }
            var lo = Float.greatestFiniteMagnitude, hi = -Float.greatestFiniteMagnitude
            var i = i0
            while i < i1 {
                var mn = level.mins[i], mx = level.maxs[i]
                if let weight {
                    let w = weight(max(0, i * level.block - from), min(length, (i + 1) * level.block - from))
                    mn *= w; mx *= w
                    if w < 0 { swap(&mn, &mx) }
                }
                lo = Swift.min(lo, mn); hi = Swift.max(hi, mx)
                i += 1
            }
            out[c] = (lo, hi)
        }
        return out
    }

    /// Baut die Stufen aus fortlaufend angelieferten Frames (alle Kanäle getrennt, Float).
    struct Builder {
        private var mins: [Float] = []
        private var maxs: [Float] = []
        private var curMin = Float.greatestFiniteMagnitude
        private var curMax = -Float.greatestFiniteMagnitude
        private var inBlock = 0
        private(set) var frames = 0
        private let block = WaveformSummary.blocks[0]

        mutating func append(_ channels: [UnsafePointer<Float>], frames n: Int) {
            var done = 0
            while done < n {
                let take = Swift.min(block - inBlock, n - done)
                for ch in channels {
                    var lo: Float = 0, hi: Float = 0
                    vDSP_minv(ch + done, 1, &lo, vDSP_Length(take))
                    vDSP_maxv(ch + done, 1, &hi, vDSP_Length(take))
                    curMin = Swift.min(curMin, lo); curMax = Swift.max(curMax, hi)
                }
                inBlock += take; done += take
                if inBlock == block { flush() }
            }
            frames += n
        }

        private mutating func flush() {
            guard inBlock > 0 else { return }
            mins.append(curMin.isFinite ? curMin : 0); maxs.append(curMax.isFinite ? curMax : 0)
            curMin = .greatestFiniteMagnitude; curMax = -.greatestFiniteMagnitude; inBlock = 0
        }

        mutating func finish() -> WaveformSummary {
            flush()
            var levels = [Level(block: WaveformSummary.blocks[0], mins: mins, maxs: maxs)]
            for b in WaveformSummary.blocks.dropFirst() {
                let prev = levels[levels.count - 1]
                let f = b / prev.block
                var lo: [Float] = [], hi: [Float] = []
                lo.reserveCapacity(prev.mins.count / f + 1); hi.reserveCapacity(prev.mins.count / f + 1)
                var i = 0
                while i < prev.mins.count {
                    let e = Swift.min(prev.mins.count, i + f)
                    lo.append(prev.mins[i..<e].min() ?? 0); hi.append(prev.maxs[i..<e].max() ?? 0)
                    i = e
                }
                levels.append(Level(block: b, mins: lo, maxs: hi))
            }
            return WaveformSummary(frames: frames, levels: levels)
        }
    }

    /// Liest eine Datei ganz (Hintergrund). nil bei Lesefehler; `cancelled` bricht zwischen Paketen ab.
    static func read(url: URL, cancelled: () -> Bool = { false }) -> WaveformSummary? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let chunk: AVAudioFrameCount = 65536
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return nil }
        var builder = Builder()
        while file.framePosition < file.length {
            if cancelled() { return nil }
            do { try file.read(into: buf, frameCount: chunk) } catch { return nil }
            let n = Int(buf.frameLength)
            guard n > 0, let data = buf.floatChannelData else { break }
            let chans = (0..<Int(format.channelCount)).map { UnsafePointer(data[$0]) }
            builder.append(chans, frames: n)
        }
        return builder.finish()
    }
}

/// Änderungszähler einer Datei: nur die Wellenformen dieser Datei zeichnen neu (R16-10, @Published-Disziplin).
final class WaveformFileState: ObservableObject {
    @Published fileprivate(set) var revision = 0
}

/// Cache der Wellenformen (Main). Zeichnungen fragen `summary(for:)`; fehlt eine, wird sie im Hintergrund (eine Datei
/// zur Zeit) gelesen. Zuletzt gezeigte Dateien prüft der Cache alle 2 s abseits von Main auf Ersatz (Kennung, Größe,
/// Änderungszeit); eine ersetzte wird neu gelesen, eine verschwundene ausgetragen (R16-09).
final class WaveformStore {
    static let shared = WaveformStore()

    /// Obergrenze des Caches; älteste Einträge fallen zuerst heraus.
    var byteLimit = 128 << 20

    struct Stamp: Equatable { let file: UInt64?; let modified: Date?; let size: Int64? }
    private struct Entry { let summary: WaveformSummary; let stamp: Stamp; var used: UInt64 }
    private var entries: [String: Entry] = [:]
    private var states: [String: WaveformFileState] = [:]
    private var pending: Set<String> = []
    private var failed: [String: Date] = [:]
    private var lastUse: [String: Date] = [:]
    private var clock: UInt64 = 0
    private var watch: Timer?
    private let queue = DispatchQueue(label: "fof.waveform", qos: .utility)

    static func stamp(_ path: String) -> Stamp? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        return Stamp(file: (a[.systemFileNumber] as? NSNumber)?.uint64Value, modified: a[.modificationDate] as? Date,
                     size: (a[.size] as? NSNumber)?.int64Value)
    }

    /// Änderungszähler der Datei (für die Zeichnung).
    func state(for path: String) -> WaveformFileState {
        if let s = states[path] { return s }
        let s = WaveformFileState()
        states[path] = s
        return s
    }

    /// Vorhandene Zusammenfassung (auch eine ältere, bis die neue fertig ist); stößt bei Bedarf das Lesen an.
    func summary(for path: String) -> WaveformSummary? {
        clock &+= 1
        let now = Date()
        lastUse[path] = now
        startWatching()
        if var e = entries[path] {
            e.used = clock
            entries[path] = e
            return e.summary
        }
        if failed[path].map({ now.timeIntervalSince($0) > 2 }) ?? true { load(path) }
        return nil
    }

    private func load(_ path: String) {
        guard !pending.contains(path) else { return }
        pending.insert(path)
        queue.async { [weak self] in
            // Stempel vor und nach dem Lesen: ändert sich die Datei dabei, gilt das Ergebnis nicht.
            let before = Self.stamp(path)
            let s = before == nil ? nil : WaveformSummary.read(url: URL(fileURLWithPath: path))
            let after = Self.stamp(path)
            DispatchQueue.main.async {
                guard let self else { return }
                self.pending.remove(path)
                guard let s, let before, before == after else {
                    self.failed[path] = Date()
                    if before != nil, before != after { self.load(path) }   // während des Lesens geändert: neu
                    else if self.entries.removeValue(forKey: path) != nil { self.bump(path) }
                    return
                }
                self.failed[path] = nil
                self.clock &+= 1
                self.entries[path] = Entry(summary: s, stamp: before, used: self.clock)
                self.trim()
                self.bump(path)
            }
        }
    }

    private func bump(_ path: String) { states[path]?.revision &+= 1 }

    /// Alle 2 s: zuletzt (10 s) gezeigte Dateien abseits von Main prüfen.
    private func startWatching() {
        guard watch == nil else { return }
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.checkFiles() }
        RunLoop.main.add(t, forMode: .common)
        watch = t
    }

    private func checkFiles() {
        let now = Date()
        lastUse = lastUse.filter { now.timeIntervalSince($0.value) < 10 }
        if lastUse.isEmpty { watch?.invalidate(); watch = nil; return }
        let known = lastUse.keys.map { ($0, entries[$0]?.stamp) }
        queue.async { [weak self] in
            let changed = known.compactMap { path, old -> (String, Bool)? in
                let now = Self.stamp(path)
                guard let old else { return nil }
                return now == old ? nil : (path, now == nil)
            }
            guard !changed.isEmpty else { return }
            DispatchQueue.main.async {
                guard let self else { return }
                for (path, gone) in changed {
                    if gone { if self.entries.removeValue(forKey: path) != nil { self.bump(path) } }
                    else { self.load(path) }
                }
            }
        }
    }

    private func trim() {
        var total = entries.values.reduce(0) { $0 + $1.summary.bytes }
        while total > byteLimit, entries.count > 1,
              let oldest = entries.min(by: { $0.value.used < $1.value.used }) {
            total -= oldest.value.summary.bytes
            entries[oldest.key] = nil
        }
    }

    #if DEBUG
    func _waitIdle() async { while !pending.isEmpty { try? await Task.sleep(nanoseconds: 5_000_000) } }
    var _count: Int { entries.count }
    func _checkFiles() { checkFiles() }
    #endif
}
