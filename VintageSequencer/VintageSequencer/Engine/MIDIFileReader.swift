import Foundation

// MARK: - MIDI-Dateien lesen (v1.20.319, Dateien hineinziehen)
//
// Standard-MIDI-Datei Format 0 und 1 mit Vierteln als Zeitbasis. Gelesen werden nur Noten und Spurnamen; die Lage
// ist musikalisch (Ticks je Viertel), das Tempo der Datei spielt keine Rolle — die Noten liegen im Takt des Projekts,
// wie beim Import in Logic. Note-On mit Anschlag 0 ist ein Note-Off; gleiche Taste auf demselben Kanal schließt die
// älteste offene Note. Offene Noten enden am Spurende.

struct MIDIFileContent: Equatable {
    struct Track: Equatable {
        var name: String?
        /// Noten in FoF-Ticks (960 je Viertel), Lage ab Dateianfang.
        var notes: [MIDINote]
        static func == (a: Track, b: Track) -> Bool {
            a.name == b.name && a.notes.map(\.key) == b.notes.map(\.key)
        }
    }
    /// Nur Spuren mit Noten.
    var tracks: [Track]
    /// Ende der Datei in FoF-Ticks (letztes Ereignis, mindestens das Ende der letzten Note).
    var lengthTicks: Int
}

private extension MIDINote {
    var key: [Int] { [start, length, pitch, velocity] }
}

enum MIDIFileError: Error, Equatable {
    case notMIDI, unsupportedFormat, smpteTime, truncated, tooManyNotes, tooLong
}

enum MIDIFileReader {
    /// Arbeitsgrenze beim Lesen (Noten über alle Spuren).
    static let maxNotes = 200_000
    /// Arbeitsgrenze der Zeit in Datei-Ticks (Codex R74-04): weit über jeder sinnvollen Länge, weit unter einem Überlauf.
    static let maxFileTicks = Int(Int32.max)

    static func read(_ url: URL) throws -> MIDIFileContent {
        try parse(Data(contentsOf: url, options: .mappedIfSafe))
    }

    static func parse(_ data: Data) throws -> MIDIFileContent {
        let b = [UInt8](data)
        var p = 0
        func u32(_ i: Int) -> Int { Int(b[i]) << 24 | Int(b[i+1]) << 16 | Int(b[i+2]) << 8 | Int(b[i+3]) }
        func u16(_ i: Int) -> Int { Int(b[i]) << 8 | Int(b[i+1]) }
        guard b.count >= 14, b[0] == 0x4D, b[1] == 0x54, b[2] == 0x68, b[3] == 0x64 else { throw MIDIFileError.notMIDI }
        let headerLen = u32(4)
        guard headerLen >= 6, b.count >= 8 + headerLen else { throw MIDIFileError.truncated }
        let format = u16(8), division = u16(12)
        guard format == 0 || format == 1 else { throw MIDIFileError.unsupportedFormat }
        guard division & 0x8000 == 0, division > 0 else { throw MIDIFileError.smpteTime }
        func fof(_ t: Int) -> Int { Int((Double(t) * Double(MIDITime.ticksPerQuarter) / Double(division)).rounded()) }

        p = 8 + headerLen
        var tracks: [MIDIFileContent.Track] = []
        var fileEnd = 0
        var total = 0
        while p + 8 <= b.count {
            let isTrack = b[p] == 0x4D && b[p+1] == 0x54 && b[p+2] == 0x72 && b[p+3] == 0x6B
            let len = u32(p + 4)
            let start = p + 8, end = min(b.count, start + len)
            p = start + len
            guard isTrack else { continue }                       // unbekannte Blöcke überspringen
            // Abgeschnittene Spur (R74-10): nicht raten, ablehnen.
            guard start + len <= b.count else { throw MIDIFileError.truncated }
            var i = start, tick = 0, status: UInt8 = 0
            var name: String?
            // Offene Noten je Kanal·128 + Taste als Warteschlange mit Kopfindex (R74-11: kein Verschieben je Schließen).
            var open: [Int: (items: [(tick: Int, vel: Int)], head: Int)] = [:]
            var notes: [MIDINote] = []
            func varLen() throws -> Int {
                var v = 0
                for _ in 0..<4 {
                    guard i < end else { throw MIDIFileError.truncated }
                    let c = b[i]; i += 1
                    v = v << 7 | Int(c & 0x7F)
                    if c & 0x80 == 0 { return v }
                }
                return v
            }
            func close(_ key: Int, at t: Int) {
                guard let q = open[key], q.head < q.items.count else { return }
                let on = q.items[q.head]
                open[key]!.head += 1
                let a = fof(on.tick), z = fof(t)
                notes.append(MIDINote(start: a, length: max(1, z - a), pitch: key % 128, velocity: max(1, min(127, on.vel))))
            }
            while i < end {
                tick += try varLen()
                guard tick <= maxFileTicks else { throw MIDIFileError.tooLong }
                guard i < end else { break }
                var s = b[i]
                // Laufender Status; Meta und SysEx beenden ihn (R74-10).
                if s & 0x80 != 0 { i += 1; status = s < 0xF0 ? s : 0 } else { s = status }
                switch s {
                case 0xFF:                                           // Meta
                    guard i < end else { throw MIDIFileError.truncated }
                    let type = b[i]; i += 1
                    let n = try varLen()
                    guard i + n <= end else { throw MIDIFileError.truncated }
                    if type == 0x03, name == nil {
                        name = String(bytes: b[i..<i+n], encoding: .utf8) ?? String(bytes: b[i..<i+n], encoding: .isoLatin1)
                    }
                    i += n
                    if type == 0x2F { i = end }                      // Spurende
                case 0xF0, 0xF7:                                     // SysEx
                    let n = try varLen()
                    guard i + n <= end else { throw MIDIFileError.truncated }
                    i += n
                default:
                    guard s & 0x80 != 0 else { throw MIDIFileError.truncated }   // Daten ohne Status
                    let kind = s & 0xF0, ch = Int(s & 0x0F)
                    let size = (kind == 0xC0 || kind == 0xD0) ? 1 : 2
                    guard i + size <= end else { throw MIDIFileError.truncated }
                    if kind == 0x90 || kind == 0x80 {
                        let key = ch * 128 + Int(b[i] & 0x7F), vel = Int(b[i+1] & 0x7F)
                        if kind == 0x90, vel > 0 {
                            open[key, default: ([], 0)].items.append((tick, vel))
                            total += 1
                            guard total <= maxNotes else { throw MIDIFileError.tooManyNotes }
                        } else {
                            close(key, at: tick)
                        }
                    }
                    i += size
                }
            }
            for key in open.keys.sorted() { while let q = open[key], q.head < q.items.count { close(key, at: tick) } }
            fileEnd = max(fileEnd, fof(tick))
            guard !notes.isEmpty else { continue }
            notes.sort { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
            fileEnd = max(fileEnd, notes.map(\.end).max() ?? 0)
            tracks.append(.init(name: name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty, notes: notes))
        }
        return MIDIFileContent(tracks: tracks, lengthTicks: fileEnd)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
