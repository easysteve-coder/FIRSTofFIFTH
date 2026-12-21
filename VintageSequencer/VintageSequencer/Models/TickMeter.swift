import Foundation

// MARK: - Taktraster in Ticks (v1.20.232)
//
// Raster der Piano Roll auf der Zeitachse einer MIDI-Spur: Taktstriche, Schläge, Rasterfang.
// Eine Spur im Pattern läuft in der Taktart ihres Patterns (gleichmäßig). Eine lineare Spur liegt
// auf dem Zeitstrahl des Songs: jeder Abschnitt hat die Taktart seines Patterns (wie
// `ArrangementLayout.build`), hinter dem letzten Abschnitt gilt dessen Taktart weiter.
// Ein Raster unterhalb eines Takts beginnt an jedem Taktstrich neu (7/8 mit Vierteln:
// 0, 960, 1920, 2880 und der nächste Takt bei 3360).

struct TickMeter: Equatable {
    struct Segment: Equatable {
        let start: Int
        let barTicks: Int
        let beatTicks: Int
        /// Erster Takt des Segments (0-basiert).
        let firstBar: Int
    }

    /// Nicht leer, `start` aufsteigend, das erste bei 0; das letzte gilt bis ins Unendliche.
    let segments: [Segment]

    init(uniform meter: TimeSignature) {
        segments = [Self.segment(start: 0, meter: meter, firstBar: 0)]
    }

    /// Zeitstrahl des Songs; ohne Abschnitte gleichmäßig in `fallback`.
    init(song: Song, patterns: [Pattern], fallback: TimeSignature) {
        var segs: [Segment] = []
        var tick = 0, bar = 0
        for scene in song.scenes {
            let meter = scene.meter?.clamped
                ?? (patterns.indices.contains(scene.pattern) ? patterns[scene.pattern].timeSignature : .common)   // L2b
            let seg = Self.segment(start: tick, meter: meter, firstBar: bar)
            let bars = max(1, scene.bars)
            if let last = segs.last, last.barTicks == seg.barTicks, last.beatTicks == seg.beatTicks {
                // gleiche Taktart läuft durch
            } else {
                segs.append(seg)
            }
            tick += bars * seg.barTicks
            bar += bars
        }
        segments = segs.isEmpty ? [Self.segment(start: 0, meter: fallback, firstBar: 0)] : segs
    }

    /// Taktartkarte eines Arrangements (Codex 118 §.404): Punkte am Taktanfang, der letzte gilt weiter.
    init(arrangement a: ArrangementModel) {
        let points = a.meters.isEmpty ? [MeterPoint(bar: 0, meter: .common)] : a.meters
        var segs: [Segment] = []
        var tick = 0, bar = 0
        for p in points {
            if let last = segs.last { tick += (p.bar - bar) * last.barTicks }
            bar = p.bar
            let seg = Self.segment(start: tick, meter: p.meter.clamped, firstBar: bar)
            if let last = segs.last, last.barTicks == seg.barTicks, last.beatTicks == seg.beatTicks { continue }
            segs.append(seg)
        }
        segments = segs
    }

    private static func segment(start: Int, meter: TimeSignature, firstBar: Int) -> Segment {
        Segment(start: start, barTicks: MIDITime.ticksPerBar(meter),
                beatTicks: MIDITime.ticksPerSixteenth * max(1, meter.sixteenthsPerBeat), firstBar: firstBar)
    }

    func segment(at t: Int) -> Segment {
        segments.last { $0.start <= t } ?? segments[0]
    }

    /// Beginn des Takts, in dem `t` liegt (vor 0: der erste Takt).
    func barStart(at t: Int) -> Int {
        let s = segment(at: t)
        return s.start + max(0, t - s.start) / s.barTicks * s.barTicks
    }

    /// Takt (0-basiert), in dem `t` liegt.
    func bar(at t: Int) -> Int {
        let s = segment(at: t)
        return s.firstBar + max(0, t - s.start) / s.barTicks
    }

    /// Beginn von Takt `bar` (0-basiert).
    func tick(ofBar bar: Int) -> Int {
        let s = segments.last { $0.firstBar <= bar } ?? segments[0]
        return s.start + max(0, bar - s.firstBar) * s.barTicks
    }

    /// Taktstriche in `[from, to]` mit ihrer Taktnummer (0-basiert).
    func barLines(from: Int, to: Int) -> [(tick: Int, bar: Int)] {
        var out: [(tick: Int, bar: Int)] = []
        var b = bar(at: from)
        var t = tick(ofBar: b)
        if t < from { b += 1; t = tick(ofBar: b) }
        while t <= to {
            out.append((t, b))
            b += 1
            t = tick(ofBar: b)
        }
        return out
    }

    /// Raster `grid` (Ticks, 0 = aus) an der Stelle `t`, an jedem Taktstrich neu begonnen.
    /// `nearest`: zum nächsten Rasterpunkt (höchstens bis zum nächsten Taktstrich), sonst abgerundet.
    func snap(_ t: Int, grid: Int, nearest: Bool = true) -> Int {
        guard grid > 1 else { return t }
        let bs = barStart(at: t)
        let next = tick(ofBar: bar(at: t) + 1)
        let off = max(0, t - bs)
        let k = nearest ? Int((Double(off) / Double(grid)).rounded()) : off / grid
        let c = min(bs + k * grid, next)
        // Ein kurzer letzter Rasterschritt im Takt: der nächste Taktstrich kann näher liegen.
        return nearest && next - t < abs(t - c) ? next : c
    }
}
