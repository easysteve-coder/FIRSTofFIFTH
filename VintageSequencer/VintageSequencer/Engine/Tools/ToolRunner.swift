import Foundation
import AVFoundation
import Combine
import AudioToolbox

// MARK: - Werkzeug-Schnittstelle 1 (v1.20.466, überarbeitet v1.20.468 nach Codex 173, Docs/WERKZEUGE.md)
//
// FoF ruft vom Nutzer installierte Werkzeuge (Programme mit `tool.json`) auf: Auftrag als Arbeitsordner mit `job.json`
// und `input.wav`, Fortschritt als JSON-Zeilen auf stdout, Ergebnis in `result/result.json`. FoF lädt nichts herunter.
// Alles hier läuft auf Main oder Hintergrundthreads, nie im Tick- oder Renderpfad.
//
// Grenzen (Codex 173): Das Programm liegt im Werkzeugordner (relativer Pfad, aufgelöst, ausführbar). Es läuft in einer
// eigenen Prozessgruppe; Abbrechen trifft die ganze Gruppe (SIGTERM, nach 5 s SIGKILL). Ergebnisse werden außerhalb von
// Main gelesen, nur als reguläre Dateien mit Größengrenze, nach Auflösen von Links innerhalb von `result/`.

/// Beschreibung eines Werkzeugs (`tool.json`).
struct ToolDescriptor: Decodable, Equatable, Identifiable {
    let format: Int
    let id: String
    let name: String
    var englishName: String?
    var englishDescription: String?
    func title(_ s: Str) -> String { s.de ? name : englishName ?? name }
    func detail(_ s: Str) -> String { (s.de ? description : englishDescription ?? description) ?? "" }
    var version: String?
    let command: [String]
    var accepts: [String] = []
    var produces: [String] = []
    var description: String?
    /// Ordner des Werkzeugs (nicht in der Datei).
    var folder: URL = URL(fileURLWithPath: "/")

    private enum CodingKeys: String, CodingKey { case format, id, name, version, command, accepts, produces, description, name_en, description_en }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(Int.self, forKey: .format)
        id = try c.decode(String.self, forKey: .id)
        name = String(try c.decode(String.self, forKey: .name).prefix(60))
        englishName = try c.decodeIfPresent(String.self, forKey: .name_en).flatMap { $0.isEmpty ? nil : String($0.prefix(60)) }
        englishDescription = try c.decodeIfPresent(String.self, forKey: .description_en)
        version = try c.decodeIfPresent(String.self, forKey: .version)
        command = try c.decode([String].self, forKey: .command)
        accepts = try c.decodeIfPresent([String].self, forKey: .accepts) ?? []
        produces = try c.decodeIfPresent([String].self, forKey: .produces) ?? []
        description = try c.decodeIfPresent(String.self, forKey: .description)
        guard format == 1, !command.isEmpty, !id.isEmpty, !name.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .format, in: c, debugDescription: "unsupported tool")
        }
    }

    /// Programm: nur ein relativer Pfad, der aufgelöst im Werkzeugordner liegt und ausführbar ist; sonst nil.
    var executable: (url: URL, arguments: [String])? {
        let first = command[0]
        guard !first.hasPrefix("/"), !first.hasPrefix("~") else { return nil }
        let base = folder.resolvingSymlinksInPath().standardizedFileURL
        let url = base.appendingPathComponent(first).resolvingSymlinksInPath().standardizedFileURL
        guard url.path.hasPrefix(base.path + "/"), FileManager.default.isExecutableFile(atPath: url.path) else { return nil }
        return (url, Array(command.dropFirst()))
    }
}

/// Ergebnis (`result/result.json`). Alle Felder optional, Zeiten in Sekunden ab Beginn der Eingabe.
struct ToolResult: Decodable, Equatable {
    struct Tempo: Decodable, Equatable { let seconds: Double; let bpm: Double }
    struct Marker: Decodable, Equatable { let seconds: Double; let name: String }
    struct File: Decodable, Equatable { let file: String; var name: String? }
    var format: Int = 1
    var tempo: [Tempo]? = nil
    var beats: [Double]? = nil
    var downbeats: [Double]? = nil
    var meter: [Int]? = nil
    var markers: [Marker]? = nil
    var stems: [File]? = nil
    var midi: [File]? = nil

    static let maxJSONBytes = 8 << 20
    static let maxFiles = 16
    static let maxMarkers = 256
    static let maxTimes = 200_000

    /// Prüfung gegen unsinnige Werte, Zeiten außerhalb der Eingabe (`duration` in Sekunden) und Dateien außerhalb von
    /// `folder` (nach Auflösen aller Links; nur reguläre Dateien). Dateinamen danach relativ zum aufgelösten Ordner.
    func validated(in folder: URL, duration: Double) -> ToolResult? {
        guard format == 1, duration.isFinite, duration > 0 else { return nil }
        let limit = duration + 1
        func ok(_ t: Double) -> Bool { t.isFinite && t >= 0 && t <= limit }
        var r = self
        r.tempo = tempo.map { Array($0.filter { ok($0.seconds) && (20...300).contains($0.bpm) }.prefix(Self.maxTimes)) }
        r.beats = beats.map { Array($0.filter(ok).prefix(Self.maxTimes)) }
        r.downbeats = downbeats.map { Array($0.filter(ok).prefix(Self.maxTimes)) }
        if let m = meter, m.count != 2 || !(1...32).contains(m[0]) || ![1, 2, 4, 8, 16].contains(m[1]) { r.meter = nil }
        r.markers = markers.map { Array($0.filter { ok($0.seconds) }.prefix(Self.maxMarkers))
            .map { Marker(seconds: $0.seconds, name: String($0.name.prefix(64))) } }
        let base = folder.resolvingSymlinksInPath().standardizedFileURL
        func inside(_ f: File) -> File? {
            guard let u = Self.regularFile(base.appendingPathComponent(f.file), inside: base) else { return nil }
            return File(file: String(u.path.dropFirst(base.path.count + 1)), name: f.name.map { String($0.prefix(40)) })
        }
        r.stems = stems.map { Array($0.prefix(Self.maxFiles)).compactMap(inside) }
        r.midi = midi.map { Array($0.prefix(Self.maxFiles)).compactMap(inside) }
        return r
    }

    /// Aufgelöster Pfad, wenn `url` eine reguläre Datei innerhalb von `base` (bereits aufgelöst) ist.
    static func regularFile(_ url: URL, inside base: URL) -> URL? {
        let u = url.resolvingSymlinksInPath().standardizedFileURL
        guard u.path.hasPrefix(base.path + "/"),
              let type = try? FileManager.default.attributesOfItem(atPath: u.path)[.type] as? FileAttributeType,
              type == .typeRegular else { return nil }
        return u
    }

    /// `result.json` lesen (Hintergrund): Ordner kein Link, Datei regulär und begrenzt.
    static func load(folder: URL, duration: Double) -> ToolResult? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: folder.path),
              attrs[.type] as? FileAttributeType == .typeDirectory else { return nil }
        let base = folder.resolvingSymlinksInPath().standardizedFileURL
        guard let file = regularFile(base.appendingPathComponent("result.json"), inside: base),
              let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue,
              size <= maxJSONBytes, let data = try? Data(contentsOf: file),
              let raw = try? JSONDecoder().decode(ToolResult.self, from: data) else { return nil }
        return raw.validated(in: base, duration: duration)
    }
}

enum ToolCatalog {
    static let folderNames = ["Tools", "Werkzeuge"]

    /// Werkzeuge im FoF-Ordner (Main oder Hintergrund). Ungültige Beschreibungen und Programme außerhalb des
    /// Werkzeugordners werden übergangen.
    static func scan(root: URL = FoFFolders.root()) -> [ToolDescriptor] {
        var out: [ToolDescriptor] = []
        let fm = FileManager.default
        for name in folderNames {
            let dir = root.appendingPathComponent(name, isDirectory: true)
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let file = item.appendingPathComponent("tool.json")
                guard let data = try? Data(contentsOf: file), data.count < 64 << 10,
                      var t = try? JSONDecoder().decode(ToolDescriptor.self, from: data) else { continue }
                t.folder = item
                guard t.executable != nil else { continue }
                if !out.contains(where: { $0.id == t.id }) { out.append(t) }
            }
        }
        return out
    }
}

/// Zeilenpuffer für Prozessausgabe: setzt Bytes über Lesegrenzen zu ganzen Zeilen zusammen (auch geteilte UTF-8-Zeichen).
struct ToolLineBuffer {
    private var pending = Data()
    static let maxLine = 64 << 10

    /// Fertige Zeilen aus `data`; überlange Zeilen werden verworfen.
    mutating func push(_ data: Data) -> [String] {
        pending.append(data)
        var lines: [String] = []
        while let nl = pending.firstIndex(of: 0x0A) {
            if let s = String(data: pending[pending.startIndex..<nl], encoding: .utf8) { lines.append(s) }
            pending = Data(pending[(nl + 1)...])
        }
        if pending.count > Self.maxLine { pending = Data() }
        return lines
    }

    /// Rest ohne Zeilenende (Prozessende).
    mutating func flush() -> [String] {
        defer { pending = Data() }
        guard !pending.isEmpty, let s = String(data: pending, encoding: .utf8) else { return [] }
        return [s]
    }
}

/// Einfache Marke für den Abbruch (Hintergrund liest, Main setzt).
final class ToolStopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.lock(); value = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

/// Ein laufender Auftrag. Main besitzt ihn; Prozessausgabe wird auf Hintergrundthreads gelesen und auf Main gemeldet.
final class ToolJob: ObservableObject {
    enum Phase: Equatable { case preparing, running, finished, failed(String), cancelled }

    let tool: ToolDescriptor
    let workDir: URL
    @Published private(set) var progress: Double = 0
    @Published private(set) var message = ""
    @Published private(set) var phase: Phase = .preparing
    private var pid: pid_t = 0
    private var launched = false
    private var exitSource: DispatchSourceProcess?
    private var errTail = ""
    private(set) var inputDuration: Double = 0
    private let stopFlag = ToolStopFlag()
    var onResult: ((ToolResult) -> Void)?
    /// Prozessgruppe beendet bzw. nie gestartet, nach Fehler oder Abbruch (Main).
    var onSettled: (() -> Void)?

    init(tool: ToolDescriptor, workDir: URL) {
        self.tool = tool; self.workDir = workDir
    }

    /// Auftrag schreiben und starten (Main). `input`: Audiodatei, Ausschnitt ab `startFrame` mit `frames` Frames.
    func start(input: URL, startFrame: Int64, frames: Int64, projectBPM: Double, meter: (Int, Int), language: String) {
        do {
            try FileManager.default.createDirectory(at: workDir.appendingPathComponent("result"), withIntermediateDirectories: true)
        } catch { phase = .failed(error.localizedDescription); settle(); return }
        let wd = workDir, stop = stopFlag
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let ok = Self.writeInput(input, start: startFrame, frames: frames, to: wd.appendingPathComponent("input.wav"), stop: stop)
            DispatchQueue.main.async {
                guard let self else { return }
                guard self.phase == .preparing else { self.settle(); return }
                guard let info = ok, info.frames > 0 else { self.phase = .failed("input"); self.settle(); return }
                self.inputDuration = Double(info.frames) / info.rate
                let job: [String: Any] = [
                    "format": 1,
                    "input": ["audio": "input.wav", "sampleRate": info.rate, "channels": info.channels,
                              "startSeconds": 0.0, "projectBPM": projectBPM, "meter": [meter.0, meter.1]],
                    "output": "result",
                    "language": language,
                ]
                guard let data = try? JSONSerialization.data(withJSONObject: job, options: [.prettyPrinted]),
                      (try? data.write(to: wd.appendingPathComponent("job.json"))) != nil else {
                    self.phase = .failed("job.json"); self.settle(); return
                }
                self.launch()
            }
        }
    }

    /// Ausschnitt als 32-Bit-Float-WAV (Hintergrund). nil bei Fehlern oder Abbruch.
    static func writeInput(_ url: URL, start: Int64, frames: Int64, to out: URL,
                           stop: ToolStopFlag? = nil) -> (rate: Double, channels: Int, frames: Int64)? {
        guard let f = try? AVAudioFile(forReading: url) else { return nil }
        let fmt = f.processingFormat
        guard let outFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: fmt.sampleRate,
                                         channels: fmt.channelCount, interleaved: false) else { return nil }
        var written: Int64 = 0
        do {
            let w = try AVAudioFile(forWriting: out, settings: outFmt.settings, commonFormat: .pcmFormatFloat32,
                                    interleaved: false)
            let begin = max(0, min(start, f.length))
            var left = max(0, min(frames, f.length - begin))
            f.framePosition = begin
            let chunk: AVAudioFrameCount = 65_536
            guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: chunk) else { return nil }
            while left > 0 {
                if stop?.isSet == true { return nil }
                try f.read(into: buf, frameCount: AVAudioFrameCount(min(Int64(chunk), left)))
                if buf.frameLength == 0 { break }
                try w.write(from: buf)
                left -= Int64(buf.frameLength); written += Int64(buf.frameLength)
            }
        } catch { return nil }
        return (fmt.sampleRate, Int(fmt.channelCount), written)
    }

    /// Start in eigener Prozessgruppe (posix_spawn, POSIX_SPAWN_SETPGROUP), Arbeitsverzeichnis = Arbeitsordner.
    private func launch() {
        guard let exe = tool.executable else { phase = .failed("command"); settle(); return }
        var outPipe: [Int32] = [0, 0], errPipe: [Int32] = [0, 0]
        guard pipe(&outPipe) == 0 else { phase = .failed("pipe"); settle(); return }
        guard pipe(&errPipe) == 0 else {
            close(outPipe[0]); close(outPipe[1]); phase = .failed("pipe"); settle(); return
        }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, outPipe[1], 1)
        posix_spawn_file_actions_adddup2(&actions, errPipe[1], 2)
        if #available(macOS 26.0, *) {
            posix_spawn_file_actions_addchdir(&actions, workDir.path)
        } else {
            posix_spawn_file_actions_addchdir_np(&actions, workDir.path)
        }
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        // Eigene Gruppe; nur 0–2 werden vererbt (CLOEXEC_DEFAULT), damit keine fremden Deskriptoren die Pipes halten.
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT))
        posix_spawnattr_setpgroup(&attr, 0)
        let args = [exe.url.path] + exe.arguments + [workDir.appendingPathComponent("job.json").path]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = (env["PATH"].map { $0 + ":" } ?? "") + "/usr/bin:/bin:/usr/sbin:/sbin"
        let cargs: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) } + [nil]
        let cenv: [UnsafeMutablePointer<CChar>?] = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
        var child: pid_t = 0
        let rc = posix_spawn(&child, exe.url.path, &actions, &attr, cargs, cenv)
        for p in cargs { free(p) }
        for p in cenv { free(p) }
        posix_spawn_file_actions_destroy(&actions)
        posix_spawnattr_destroy(&attr)
        close(outPipe[1]); close(errPipe[1])
        guard rc == 0 else {
            close(outPipe[0]); close(errPipe[0])
            phase = .failed(String(cString: strerror(rc))); settle(); return
        }
        pid = child
        launched = true
        phase = .running

        // Leser bis Dateiende; das Prozessende wird erst ausgewertet, wenn beide Leser ihre Zeilen auf Main abgeliefert
        // haben (höchstens 2 s danach, falls Enkel die Pipes offen halten).
        let readers = DispatchGroup()
        read(fd: outPipe[0], group: readers) { [weak self] lines in self?.progressLines(lines) }
        read(fd: errPipe[0], group: readers) { [weak self] lines in
            guard let self, !lines.isEmpty else { return }
            self.errTail = String((self.errTail + lines.joined(separator: "\n") + "\n").suffix(400))
        }
        let src = DispatchSource.makeProcessSource(identifier: child, eventMask: .exit, queue: .global(qos: .utility))
        src.setEventHandler { [weak self] in
            var status: Int32 = 0
            waitpid(child, &status, 0)
            let sig = status & 0x7f
            let code: Int32 = sig == 0 ? (status >> 8) & 0xff : 128 + sig
            let drained = readers.wait(timeout: .now() + 2) == .success
            DispatchQueue.main.async { self?.finished(status: code, drained: drained) }
            src.cancel()
        }
        exitSource = src
        src.resume()
    }

    private func read(fd: Int32, group: DispatchGroup, deliver: @escaping ([String]) -> Void) {
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            var buffer = ToolLineBuffer()
            var chunk = [UInt8](repeating: 0, count: 16 << 10)
            while true {
                let n = chunk.withUnsafeMutableBytes { Foundation.read(fd, $0.baseAddress, $0.count) }
                if n < 0, errno == EINTR { continue }
                if n <= 0 { break }
                let lines = buffer.push(Data(chunk[0..<n]))
                if !lines.isEmpty { DispatchQueue.main.async { deliver(lines) } }
            }
            let rest = buffer.flush()
            close(fd)
            // Leave erst nach der Zustellung auf Main: Main-Aufträge laufen in Reihenfolge, also kommen alle Zeilen vor
            // der Auswertung des Prozessendes an.
            DispatchQueue.main.async { if !rest.isEmpty { deliver(rest) }; group.leave() }
        }
    }

    private func progressLines(_ lines: [String]) {
        for line in lines {
            guard let d = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
            if let p = (obj["progress"] as? NSNumber)?.doubleValue, p.isFinite { progress = min(1, max(0, p)) }
            if let m = obj["message"] as? String { message = String(m.prefix(200)) }
        }
    }

    private func finished(status: Int32, drained: Bool) {
        pid = 0
        guard phase == .running else { settle(); return }
        guard status == 0 else {
            let why = message.isEmpty ? errTail.trimmingCharacters(in: .whitespacesAndNewlines) : message
            phase = .failed(why.isEmpty ? "exit \(status)" : why); settle(); return
        }
        let folder = workDir.appendingPathComponent("result"), dur = inputDuration
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let r = ToolResult.load(folder: folder, duration: dur)
            DispatchQueue.main.async {
                guard let self, self.phase == .running else { return }
                guard let r else { self.phase = .failed("result.json"); self.settle(); return }
                self.progress = 1
                self.phase = .finished
                self.onResult?(r)
            }
        }
    }

    /// Abbrechen: SIGTERM an die ganze Prozessgruppe, nach 5 s SIGKILL an die Gruppe (auch wenn der Starter schon
    /// beendet ist – seine Kinder bleiben in der Gruppe). `settle` erst danach.
    func cancel() {
        guard phase == .running || phase == .preparing else { return }
        let wasRunning = phase == .running
        phase = .cancelled
        stopFlag.set()
        guard wasRunning, pid > 0 else { return }          // Vorbereitung: settle beim Rücksprung aus dem Kopieren
        let group = pid
        killpg(group, SIGTERM)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) { [weak self] in
            killpg(group, SIGKILL)
            DispatchQueue.main.async { self?.settleAfterKill() }
        }
    }

    private var killed = false
    private func settleAfterKill() { killed = true; settle() }

    private var settled = false
    /// Nichts läuft mehr: nach Fehler (Prozess zu Ende) oder Abbruch (Gruppe getötet bzw. Vorbereitung beendet).
    private func settle() {
        guard !settled else { return }
        switch phase {
        case .failed: break
        // Abbruch: erst nach dem SIGKILL an die Gruppe (der Starter kann vorher enden, seine Kinder nicht);
        // ein Abbruch in der Vorbereitung hat nie einen Prozess gestartet.
        case .cancelled: guard killed || !launched else { return }
        default: return
        }
        settled = true
        onSettled?()
    }

    /// Arbeitsordner entfernen (nach Übernahme, Verwerfen, Fehler oder Abbruch; Main).
    func removeWorkDir() {
        let wd = workDir
        DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(at: wd) }
    }

    /// Ergebnisordner (aufgelöst) für die Übernahme.
    var resultFolder: URL { workDir.appendingPathComponent("result").resolvingSymlinksInPath().standardizedFileURL }
}

/// Noten einer Standard-MIDI-Datei in Sekunden (Typ 0/1, alle Spuren, Tempo aus der Datei). Hintergrund.
enum ToolMIDIReader {
    struct Note: Equatable { let seconds: Double; let duration: Double; let pitch: Int; let velocity: Int; let channel: Int }

    static let maxBytes = 16 << 20
    static let maxNotes = 200_000

    /// nil bei Fehlern und bei mehr als `maxNotes` Noten (ganz ablehnen statt still kürzen).
    static func read(_ url: URL) -> [Note]? {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue,
              size <= maxBytes else { return nil }
        var seq: MusicSequence?
        guard NewMusicSequence(&seq) == noErr, let seq else { return nil }
        defer { DisposeMusicSequence(seq) }
        guard MusicSequenceFileLoad(seq, url as CFURL, .midiType, []) == noErr else { return nil }
        var count: UInt32 = 0
        MusicSequenceGetTrackCount(seq, &count)
        var out: [Note] = []
        for i in 0..<count {
            var track: MusicTrack?
            guard MusicSequenceGetIndTrack(seq, i, &track) == noErr, let track else { continue }
            var it: MusicEventIterator?
            guard NewMusicEventIterator(track, &it) == noErr, let it else { continue }
            defer { DisposeMusicEventIterator(it) }
            var has: DarwinBoolean = false
            MusicEventIteratorHasCurrentEvent(it, &has)
            while has.boolValue {
                guard out.count < maxNotes else { return nil }
                var beat: MusicTimeStamp = 0, type: MusicEventType = 0
                var data: UnsafeRawPointer?, size: UInt32 = 0
                MusicEventIteratorGetEventInfo(it, &beat, &type, &data, &size)
                if type == kMusicEventType_MIDINoteMessage, let data {
                    let m = data.load(as: MIDINoteMessage.self)
                    var s0: Float64 = 0, s1: Float64 = 0
                    MusicSequenceGetSecondsForBeats(seq, beat, &s0)
                    MusicSequenceGetSecondsForBeats(seq, beat + MusicTimeStamp(m.duration), &s1)
                    if s0.isFinite, s1.isFinite, s0 >= 0 {
                        out.append(Note(seconds: s0, duration: max(0, s1 - s0), pitch: Int(m.note) & 127,
                                        velocity: max(1, Int(m.velocity) & 127), channel: Int(m.channel & 15) + 1))
                    }
                }
                MusicEventIteratorNextEvent(it)
                MusicEventIteratorHasCurrentEvent(it, &has)
            }
        }
        return out.sorted { ($0.seconds, $0.pitch) < ($1.seconds, $1.pitch) }
    }
}
