import Foundation
import Combine

// MARK: - Performance aufnehmen (v1.20.258, Etappe 7)
//
// Im Pattern-Modus (kein Song-Lauf) schreibt FoF mit, was live gespielt wird: Patternwechsel und Stummschaltungen, wie
// der Takt-Thread sie gespielt und gemeldet hat (v1.20.264), Stummschaltungen auf den nächstgelegenen Taktstrich des
// laufenden Patterns gerundet. Nach dem Stopp wird daraus
// eine Folge von Song-Abschnitten, die hinten an den Song angehängt wird (ein Undo-Schritt), und der Song wird
// eingeschaltet. Stummschaltungen erscheinen als schweigende Zeilen (`SongRowCell.pattern == -1`) in den Abschnitten;
// Zeilen, die während der Aufnahme umgeschaltet wurden, sind danach im Pattern selbst nicht mehr stumm — die Stille
// steht nur noch im Arrangement. Solo wird nicht aufgenommen.
//
// Bau der Aufnahme aus den Meldungen: `SequencerEngine.buildTake`.

struct PerformanceTake: Equatable {
    enum Event: Equatable {
        case pattern(Int)
        case mute(pattern: Int, row: UUID, muted: Bool)
    }
    var startPattern: Int
    /// Stumme Zeilen je Pattern beim Start.
    var startMuted: [Int: Set<UUID>]
    /// Beginn in Pulsen der Sitzung (0 = Start; später eingeschaltete Taste: Taktstrich der Lage).
    var startPulse: Double = 0
    var events: [(pulse: Double, event: Event)] = []
    var endPulse: Double = 0
    /// Gehörtes Tempo (Codex 45): ein festes INT-Tempo über die ganze Aufnahme, sonst nil (geändert oder EXT).
    var tempo: Double? = nil

    /// Patterns, die in der Aufnahme gespielt haben (vor der Endlage).
    var playedPatterns: Set<Int> {
        var out: Set<Int> = [startPattern]
        for e in events where e.pulse < endPulse { if case .pattern(let p) = e.event { out.insert(p) } }
        return out
    }

    static func == (a: PerformanceTake, b: PerformanceTake) -> Bool {
        a.startPattern == b.startPattern && a.startMuted == b.startMuted && a.endPulse == b.endPulse
            && a.startPulse == b.startPulse && a.tempo == b.tempo && a.events.count == b.events.count
            && zip(a.events, b.events).allSatisfy { $0.pulse == $1.pulse && $0.event == $1.event }
    }

    struct Result: Equatable {
        var song: Song
        /// Zeilen (Pattern → Zeilen), die im Pattern entstummt werden; bisherige Abschnitte bleiben über stumme
        /// Zellen so hörbar wie vorher (R33-04).
        var unmute: [Int: Set<UUID>]
        var appended: Int
        /// Patterns der übernommenen Abschnitte.
        var patterns: Set<Int> = []
        /// Abschnitte, die über die Grenze von `Song.maxScenes` hinaus wegfielen.
        var dropped: Int
    }

    /// Anhängen an `song`. `currentMuted`: stumme Zeilen je Pattern jetzt (das Arrangement spielt mit ihnen).
    /// Regel: Eine umgeschaltete Zeile, die jetzt stumm ist, aber in einem angehängten Abschnitt klingt, wird im Pattern
    /// entstummt; alle bisherigen Abschnitte bekommen für sie eine stumme Zelle, wo sie aus diesem Pattern spielte.
    /// Nie wird eine Zeile neu stumm geschaltet. In angehängten Abschnitten schweigt eine nicht stumme umgeschaltete
    /// Zeile über eine stumme Zelle, wo sie in der Aufnahme stumm war.
    func apply(to song: Song, currentMuted: [Int: Set<UUID>], pulsesPerBar: (Int) -> Int) -> Result {
        // Läufe je Pattern: [start, end) in Pulsen.
        var runs: [(pattern: Int, start: Double, end: Double)] = []
        var cur = startPattern, at = startPulse
        for (p, e) in events.sorted(by: { $0.pulse < $1.pulse }) {
            guard case .pattern(let idx) = e, p >= at, p < endPulse else { continue }
            if idx != cur {
                if p > at { runs.append((cur, at, p)) }   // Wechsel genau am Beginn: ersetzt das Startpattern (R33-06)
                cur = idx; at = p
            }
        }
        if endPulse > at { runs.append((cur, at, endPulse)) }

        // Umgeschaltet: gehörte Änderungen (vor der Endlage).
        var toggled: [Int: Set<UUID>] = [:]
        for ev in events where ev.pulse < endPulse { if case let .mute(p, row, _) = ev.event { toggled[p, default: []].insert(row) } }
        let mutes = events.compactMap { ev -> (pulse: Double, pattern: Int, row: UUID, muted: Bool)? in
            guard case let .mute(p, row, m) = ev.event, ev.pulse < endPulse else { return nil }
            return (ev.pulse, p, row, m)
        }.sorted { $0.pulse < $1.pulse }
        var state = startMuted

        // Rohe Abschnitte: Pattern, Takte, in der Aufnahme stumme umgeschaltete Zeilen.
        var raw: [(pattern: Int, bars: Int, silent: Set<UUID>)] = []
        func push(_ p: Int, _ bars: Int, _ silent: Set<UUID>) {
            var rest = bars
            if let l = raw.last, l.pattern == p, l.silent == silent, l.bars < SongScene.barRange.upperBound {
                let add = min(rest, SongScene.barRange.upperBound - l.bars)
                raw[raw.count - 1].bars += add; rest -= add
            }
            while rest > 0 { let n = min(rest, SongScene.barRange.upperBound); raw.append((p, n, silent)); rest -= n }
        }
        var mi = 0
        for r in runs {
            let ppb = Double(max(1, pulsesPerBar(r.pattern)))
            let bars = max(1, Int(((r.end - r.start) / ppb).rounded()))
            var cuts: [Int: [(pattern: Int, row: UUID, muted: Bool)]] = [:]
            while mi < mutes.count, mutes[mi].pulse < r.end {
                let m = mutes[mi]; mi += 1
                if m.pattern != r.pattern {
                    if m.muted { state[m.pattern, default: []].insert(m.row) } else { state[m.pattern]?.remove(m.row) }
                    continue
                }
                // Auf den nächstgelegenen Taktstrich des Laufs (R33-07: so beschrieben).
                let bar = min(bars, max(0, Int(((m.pulse - r.start) / ppb).rounded())))
                cuts[bar, default: []].append((m.pattern, m.row, m.muted))
            }
            let marks = Array(Set(cuts.keys).union([0])).sorted()
            for (k, b) in marks.enumerated() {
                for c in cuts[b] ?? [] {
                    if c.muted { state[c.pattern, default: []].insert(c.row) } else { state[c.pattern]?.remove(c.row) }
                }
                let next = k + 1 < marks.count ? marks[k + 1] : bars
                guard next > b else { continue }
                push(r.pattern, next - b, (state[r.pattern] ?? []).intersection(toggled[r.pattern] ?? []))
            }
        }
        let room = max(0, Song.maxScenes - song.scenes.count)
        let dropped = max(0, raw.count - room)
        if dropped > 0 { raw.removeLast(dropped) }

        // Entstummen nur, wo eine jetzt stumme umgeschaltete Zeile in einem übernommenen Abschnitt klingt.
        var unmute: [Int: Set<UUID>] = [:]
        for sec in raw {
            for row in toggled[sec.pattern] ?? [] where (currentMuted[sec.pattern] ?? []).contains(row) && !sec.silent.contains(row) {
                unmute[sec.pattern, default: []].insert(row)
            }
        }
        func silentIn(_ p: Int, _ row: UUID) -> Bool { !(currentMuted[p] ?? []).contains(row) || (unmute[p] ?? []).contains(row) }
        var out = song
        // Bisherige Abschnitte: entstummte Zeilen schweigen dort weiter, wo sie aus diesem Pattern spielten.
        for (p, rows) in unmute {
            for i in out.scenes.indices {
                for row in rows {
                    // Ausdrückliche Zelle (R1d, Codex R1d-1): nur die Regionen dieser Quelle schweigen; andere Quellen bleiben
                    // mit Phase, Ende und Schnitt. Füllung aus diesem Pattern: die Zeile schweigt im Abschnitt.
                    if let c = out.scenes[i].cell(for: row) {
                        guard c.regions.contains(where: { $0.pattern == p }) else { continue }
                        let rest = c.regions.filter { $0.pattern != p }
                        out.scenes[i].rows.removeAll { $0.row == row }
                        out.scenes[i].rows.append(rest.isEmpty ? SongRowCell(row: row, pattern: -1, phase: nil)
                                                               : SongRowCell(row: row, regions: rest))
                    } else if out.scenes[i].pattern == p {
                        out.scenes[i].rows.append(SongRowCell(row: row, pattern: -1, phase: nil))
                    }
                }
            }
        }
        for sec in raw {
            let rows = sec.silent.filter { silentIn(sec.pattern, $0) }.sorted { $0.uuidString < $1.uuidString }
                .map { SongRowCell(row: $0, pattern: -1, phase: nil) }
            out.scenes.append(SongScene(pattern: sec.pattern, bars: sec.bars, rows: rows))
        }
        if !raw.isEmpty { out.enabled = true }
        return Result(song: out, unmute: unmute, appended: raw.count, patterns: Set(raw.map(\.pattern)), dropped: dropped)
    }
}

/// Zustand der Taste und der laufenden Mitschrift (Main). Die Ereignisse kommen aus den Meldungen des Takt-Threads.
final class PerformanceRecorder: ObservableObject {
    /// Taste „Performance aufnehmen“ (gilt für den nächsten Start im Pattern-Modus und den laufenden).
    @Published var armed = false
    /// Läuft gerade eine Mitschrift?
    @Published private(set) var recording = false
    /// Transportsitzung der Mitschrift.
    private(set) var session: UInt32 = 0
    /// Projekt der Mitschrift (`documentEpoch` beim Beginn).
    private(set) var document = 0
    /// Zu viele Stände für die Zuordnung: die Mitschrift wird verworfen.
    var overflowed = false
    /// Auftrag an den Takt-Thread (Sitzung << 32 | Aufnahmekennung).
    private(set) var key: UInt64 = 0
    /// Letzte Kennung und Lage beim Stopp-Befehl.
    var stampAtStop: UInt32?
    var hostAtStop: UInt64?

    func begin(session: UInt32, document: Int, key: UInt64 = 0) {
        self.session = session
        self.key = key
        stampAtStop = nil
        hostAtStop = nil
        self.document = document
        overflowed = false
        recording = true
    }
    func finish() { recording = false; overflowed = false }
    func cancel() { recording = false; overflowed = false }
}
