import Foundation

// MARK: - Zeitachse Z2a-1 (v1.20.392)
//
// Konzept `.agent_handoff/konzept_zeitachse.md` („Z2 · überarbeitet nach Codex 112“): Das Arrangement wird gespeicherte
// Wahrheit — eine Pattern-Spur mit Clips, Marker, Taktart- und Tempokarte, Cycle. Z2a-1 ist reines Modell im Speicher:
// Umwandlung des heutigen Songs (mit Verlustbericht) und Auflösung über den bewährten `TimelinePlan`. Kein Leser, keine
// Datei, keine Bedienung. Ein umgewandeltes Projekt ohne Zeilenabweichungen muss denselben Plan ergeben wie heute.
//
// Koordinaten (Codex 112 §2): Clips, Marker, Taktartpunkte und Cycle in ganzen Takten ab 0 (Ende exklusiv), Tempo in
// ganzen Stückpulsen. Identitäten getrennt: Clip-ID bezeichnet Material, nicht eine Kartenstrecke.

/// Pattern-Clip auf der einen Pattern-Spur: Takte [startBar, startBar + bars) spielt Pattern `pattern`.
struct ArrangementClip: Codable, Equatable, Identifiable {
    var id = UUID()
    var startBar: Int
    var bars: Int
    var pattern: Int
    /// nil = Phase des Stücks.
    var phase: ClipPhase? = nil
    /// Läuft lückenlos aus dem unmittelbar vorigen Clip desselben Patterns weiter, statt neu einzusteigen. Nur aus der
    /// Umwandlung tatsächlich verbundener Altgrenzen (Codex 112 §3.3); zwei vom Nutzer gelegte Clips sind zwei Eintritte.
    var joinsPrevious = false
    var endBar: Int { startBar + bars }
}

/// Marker im Lineal (Name an einem Takt).
struct ArrangementMarker: Codable, Equatable, Identifiable {
    var id = UUID()
    var bar: Int
    var name: String
}

/// Taktartpunkt: ab Takt `bar` gilt `meter`. Eigene, vollständige Kodierung samt Gruppierung (Codex 113-6): die
/// Kurzform „7/8“ der Patterns verliert die Gruppierung und repariert ungültige Werte still.
struct MeterPoint: Codable, Equatable {
    var bar: Int
    var meter: TimeSignature

    init(bar: Int, meter: TimeSignature) { self.bar = bar; self.meter = meter }
    enum CodingKeys: String, CodingKey { case bar, num, den, grouping }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bar = try c.decode(Int.self, forKey: .bar)
        meter = TimeSignature(numerator: try c.decode(Int.self, forKey: .num), denominator: try c.decode(Int.self, forKey: .den),
                              grouping: try c.decodeIfPresent([Int].self, forKey: .grouping))
        guard meter.clamped == meter else {
            throw DecodingError.dataCorruptedError(forKey: .num, in: c, debugDescription: "Taktart ungültig")
        }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(bar, forKey: .bar)
        try c.encode(meter.numerator, forKey: .num)
        try c.encode(meter.denominator, forKey: .den)
        try c.encodeIfPresent(meter.grouping, forKey: .grouping)
    }
}

/// Tempopunkt: ab Stückpuls `pulse` gilt `bpm` (stufenweise).
struct TempoPoint: Codable, Equatable {
    var pulse: Int
    var bpm: Double
}

/// Das Arrangement als gespeicherte Zeitachse.
struct ArrangementModel: Codable, Equatable {
    var clips: [ArrangementClip] = []
    var markers: [ArrangementMarker] = []
    /// Sortiert, eindeutig je Takt; ohne Punkt bei 0 gilt 4/4.
    var meters: [MeterPoint] = []
    /// Sortiert, eindeutig je Puls; leer = kartenlos (Projekttempo), kein Zwangspunkt (Codex 112 §5).
    var tempi: [TempoPoint] = []
    var cycle: SongCycle? = nil
    /// Das ganze Stück wiederholt sich am Ende (alte Endlosschleife, Codex 116-6): Herkunft getrennt vom Benutzer-Cycle,
    /// der daneben bestehen bleibt (aktiv wie heute: Sprung im Bereich, Endsprung dahinter). Die Bedienung zeigt es als
    /// Cycle über das ganze Stück (Entscheid 16.12.).
    var loopsWholePiece = false
    /// Die Naht der Endlosschleife verschmilzt baulich (gleiches Pattern, gleiche
    /// Zeilen, gleiche Taktartangabe): dort laufen Spuren weiter, statt wie bei einem Benutzer-Cycle neu einzusteigen (Codex
    /// 112 §3.5). Das Tempo entscheidet erst die Sitzung (Codex 114-1): `TimelinePlan.Entry.cycleSeam(sameTempo:)`.
    var cycleContinuesAtSeam = false
    var phase: ClipPhase = .clip

    /// Ende der Clips in Takten (exklusiv). Marker und spätere Kartenpunkte verlängern das Stück nicht.
    var clipsEndBar: Int { clips.map(\.endBar).max() ?? 0 }

    /// Takt, der Stückpuls `p` enthält (Grenzen gehören zum rechten Takt), über die Taktartkarte (Codex 135-1).
    func barContaining(_ p: Double) -> Int {
        guard p > 0, p.isFinite else { return 0 }
        var at = 0, pulse = 0.0, meter = meters.first { $0.bar == 0 }?.meter ?? .common
        for m in meters where m.bar > 0 {
            let segEnd = pulse + Double(m.bar - at) * Double(max(1, meter.pulsesPerBar))
            if segEnd > p { break }
            pulse = segEnd; at = m.bar; meter = m.meter
        }
        let ppb = Double(max(1, meter.pulsesPerBar))
        let bars = ((p - pulse) / ppb).rounded(.down)
        return at + Int(min(bars, Song.maxTailPulses / ppb))
    }

    /// Kleinster Takt, an dessen Beginn Stückpuls `p` erreicht ist (Aufrunden über die ganze Taktartkarte).
    func barCovering(_ p: Double) -> Int {
        guard p > 0 else { return 0 }
        var at = 0, pulse = 0.0, meter = meters.first { $0.bar == 0 }?.meter ?? .common
        for m in meters where m.bar > 0 {
            let segEnd = pulse + Double(m.bar - at) * Double(max(1, meter.pulsesPerBar))
            if segEnd >= p { break }
            pulse = segEnd; at = m.bar; meter = m.meter
        }
        let ppb = Double(max(1, meter.pulsesPerBar))
        let bars = ((p - pulse) / ppb).rounded(.up)
        return at + Int(min(bars, Song.maxTailPulses / ppb))
    }

    /// Taktart an Takt `bar`.
    func meter(atBar bar: Int) -> TimeSignature {
        meters.last { $0.bar <= bar }?.meter ?? .common
    }

    // MARK: Prüfung

    enum Invalid: Error, Equatable {
        case clipBounds(UUID), overlap(UUID), pattern(UUID), duplicateID, marker(UUID)
        case meters, tempi, cycle, join(UUID)
    }

    /// Stückpuls am Beginn von Takt `bar` über die vollständige Taktartkarte (auch hinter den Clips); nil bei Überlauf.
    func pulse(ofBar bar: Int) -> Int? {
        guard bar >= 0 else { return nil }
        var pulse = 0, at = 0, meter = TimeSignature.common
        func advance(to b: Int) -> Bool {
            let (p, o1) = (b - at).multipliedReportingOverflow(by: max(1, meter.pulsesPerBar))
            let (q, o2) = pulse.addingReportingOverflow(p)
            guard !o1, !o2, q <= Int(Int32.max) else { return false }
            pulse = q; at = b
            return true
        }
        for m in meters where m.bar < bar {
            guard m.bar >= at, advance(to: m.bar) else { return nil }
            meter = m.meter
        }
        return advance(to: bar) ? pulse : nil
    }

    /// Strenge Prüfung (Codex 112 §3, 113-7): gültige Lagen (darstellbar nach der tatsächlichen Taktart), keine
    /// Überlappung, eindeutige IDs, sortierte Karten mit gültigen Werten, Tempo nur an Taktanfängen, Verbindung nur zum
    /// unmittelbar angrenzenden Clip desselben Patterns, Nahtweiterlauf nur mit Cycle.
    /// Obergrenzen einer Datei bzw. eines Kandidaten (Codex 125-1/2): Tempopunkte passen samt vorangestelltem Projekttempo in
    /// die 65 Segmente der Sitzungskarte (`LinearMapView`), die übrigen begrenzen die Auflösung auf Main.
    static let maxTempoPoints = 64
    static let maxClips = 4096
    static let maxMarkers = 4096
    static let maxMeterPoints = 1024

    func validate(patternCount: Int) throws {
        if clips.count > Self.maxClips { throw Invalid.clipBounds(clips[Self.maxClips].id) }
        if markers.count > Self.maxMarkers { throw Invalid.marker(markers[Self.maxMarkers].id) }
        if meters.count > Self.maxMeterPoints { throw Invalid.meters }
        if tempi.count > Self.maxTempoPoints { throw Invalid.tempi }
        var ids = Set<UUID>()
        for c in clips where !ids.insert(c.id).inserted { throw Invalid.duplicateID }
        for m in markers where !ids.insert(m.id).inserted { throw Invalid.duplicateID }
        for (a, b) in zip(meters, meters.dropFirst()) where b.bar <= a.bar { throw Invalid.meters }
        for m in meters where m.bar < 0 || m.meter.clamped != m.meter || pulse(ofBar: m.bar) == nil { throw Invalid.meters }
        if let f = meters.first, f.bar != 0 { throw Invalid.meters }
        var previous: ArrangementClip?
        for c in clips {
            guard c.startBar >= 0, c.bars >= 1, c.bars <= Int(Int32.max) - c.startBar,
                  pulse(ofBar: c.endBar) != nil else { throw Invalid.clipBounds(c.id) }
            guard (0..<patternCount).contains(c.pattern) else { throw Invalid.pattern(c.id) }
            if let p = previous, c.startBar < p.endBar { throw Invalid.overlap(c.id) }
            if c.joinsPrevious {
                guard let p = previous, p.endBar == c.startBar, p.pattern == c.pattern else { throw Invalid.join(c.id) }
                // Verbunden nur bei gleicher Taktart an der Naht (Codex 119-6): nur Altbindungen; ein Wechsel innerhalb
                // eines Clips ist eine technische Grenze, zwischen Clips ein musikalischer Eintritt.
                func meter(_ bar: Int) -> TimeSignature { meters.last { $0.bar <= bar }?.meter ?? .common }
                guard c.startBar == 0 || meter(c.startBar) == meter(c.startBar - 1) else { throw Invalid.join(c.id) }
                // Gleiche wirksame Phase (Codex 123-3): nil und ausdrücklich gleiche Phase sind dieselbe.
                guard (p.phase ?? phase) == (c.phase ?? phase) else { throw Invalid.join(c.id) }
            }
            previous = c
        }
        for m in markers where m.bar < 0 || pulse(ofBar: m.bar) == nil { throw Invalid.marker(m.id) }
        for (a, b) in zip(tempi, tempi.dropFirst()) where b.pulse <= a.pulse { throw Invalid.tempi }
        for t in tempi {
            guard t.pulse >= 0, SongScene.validBPM(t.bpm) == t.bpm, isBarStart(t.pulse) else { throw Invalid.tempi }
        }
        // Cycle wie im Song bis Int32.max Takte; die Wiedergabe begrenzt ihn auf die Stücklänge.
        if let c = cycle, c.startBar < 0 || c.endBar <= c.startBar || c.endBar > Int(Int32.max) { throw Invalid.cycle }
        if cycleContinuesAtSeam, !loopsWholePiece { throw Invalid.cycle }
        // Nahtrecht nur bei baulich gleichem Anfang und Ende (Codex 123-3); die Schlussstille prüft der Befehlsweg.
        if cycleContinuesAtSeam, !seamStructureOK { throw Invalid.cycle }
    }

    /// Anfang und Ende baulich gleich: erster Clip bei Takt 0, gleiches Pattern, gleiche wirksame Phase und Taktart.
    var seamStructureOK: Bool {
        guard let f = clips.first, let l = clips.last else { return false }
        return f.startBar == 0 && f.pattern == l.pattern && (f.phase ?? phase) == (l.phase ?? phase)
            && meter(atBar: 0) == meter(atBar: l.endBar - 1)
    }

    /// Taktartkarte für sich prüfen (vor jeder Pulsrechnung, Codex 123-1).
    static func validMeters(_ points: [MeterPoint]) -> Bool {
        if let f = points.first, f.bar != 0 { return false }
        for (a, b) in zip(points, points.dropFirst()) where b.bar <= a.bar { return false }
        return points.allSatisfy { $0.bar >= 0 && $0.meter.clamped == $0.meter }
    }

    /// Takt, der genau auf Stückpuls `p` beginnt (über die Taktartabschnitte gerechnet); nil, wenn `p` kein Taktanfang ist.
    func bar(atBarStartPulse p: Int) -> Int? {
        guard p >= 0 else { return nil }
        var start = 0, bar = 0, meter = meters.first { $0.bar == 0 }?.meter ?? TimeSignature.common
        for m in meters where m.bar > 0 {
            let ppb = max(1, meter.pulsesPerBar)
            let (len, o1) = (m.bar - bar).multipliedReportingOverflow(by: ppb)
            let (next, o2) = start.addingReportingOverflow(len)
            if o1 || o2 || next > p { break }
            start = next; bar = m.bar; meter = m.meter
        }
        let ppb = max(1, meter.pulsesPerBar)
        guard (p - start) % ppb == 0 else { return nil }
        return bar + (p - start) / ppb
    }

    /// Liegt Stückpuls `p` auf einem Taktanfang der Karte?
    func isBarStart(_ p: Int) -> Bool {
        var start = 0, bar = 0, meter = TimeSignature.common
        for m in meters {
            guard let q = pulse(ofBar: m.bar), q <= p else { break }
            start = q; bar = m.bar; meter = m.meter
        }
        let ppb = max(1, meter.pulsesPerBar)
        guard p >= start, (p - start) % ppb == 0 else { return false }
        // Derselbe Takt muss auch rückwärts darstellbar sein (Codex 114-3).
        return pulse(ofBar: bar + (p - start) / ppb) == p
    }

    // MARK: Auflösung

    /// Zeitstrahl für `TimelinePlan`: je Clip ein Marker mit seinem Pattern als Füllung (keine Zeilenabweichungen),
    /// Lücken ohne Marker (still), Taktartabschnitte aus der Karte, Spuren im Raster ihres Patterns. `contentBars`:
    /// Länge darüber hinaus (linearer Inhalt, Z1a), in Takten ab 0.
    func timeline(patterns: [Pattern], contentBars: Int = 0) -> Timeline {
        var tl = Timeline()
        let total = max(clipsEndBar, contentBars)
        guard total > 0 else { return tl }
        // Taktartabschnitte: Grenzen an Taktartpunkten und Clipgrenzen. Clipgrenzen, weil eine Szene heute ihre Taktart
        // je Abschnitt trägt; Altpläne bleiben so Teilstück für Teilstück gleich.
        var cuts = Set<Int>([0, total])
        for m in meters where m.bar > 0 && m.bar < total { cuts.insert(m.bar) }
        for c in clips { cuts.insert(min(total, c.startBar)); cuts.insert(min(total, c.endBar)) }
        // Tempopunkte sind Grenzen ohne Neueinstieg (Codex 113-5); in Z2a liegen sie auf Taktanfängen (`validate`).
        var tempoBars = Set<Int>()
        // Takt je Tempopunkt direkt aus seinem Taktartabschnitt (Codex 125-1), keine taktweise Suche.
        for t in tempi {
            if let b = bar(atBarStartPulse: t.pulse), b < total { cuts.insert(b); tempoBars.insert(b) }
        }
        let bars = cuts.sorted()
        var pulse = 0
        var pulseOfBar: [Int: Int] = [:]
        for (a, b) in zip(bars, bars.dropFirst()) {
            let meter = meter(atBar: a)
            let span = Timeline.MeterSpan(startPulse: pulse, startBar: a, bars: b - a, meter: meter, own: true)
            tl.meters.append(span)
            pulseOfBar[a] = pulse
            pulse = span.endPulse
        }
        pulseOfBar[total] = pulse
        tl.totalPulses = pulse
        tl.totalBars = total
        // Technische Grenzen innerhalb eines Clips (Taktart-, Tempopunkt): die Spur läuft weiter (Codex 113-3).
        for b in bars where clips.contains(where: { $0.startBar < b && b < $0.endBar }) {
            if let p = pulseOfBar[b] { tl.joins.insert(p) }
        }
        for (i, c) in clips.enumerated() {
            guard let s = pulseOfBar[c.startBar], let e = pulseOfBar[min(total, c.endBar)] else { continue }
            tl.markers.append(Timeline.Marker(startPulse: s, endPulse: e, fill: c.pattern, silent: [], clip: c.id))
            if let ph = c.phase, ph != phase {
                // Eigene Phase des Clips: als Regionen je Zeile seines Patterns (so trägt der Plan sie heute).
                if patterns.indices.contains(c.pattern) {
                    for t in patterns[c.pattern].tracks {
                        tl.regions.append(Timeline.Region(row: t.row, start: s, end: e, pattern: c.pattern, phase: ph))
                    }
                }
            }
            let prev = i > 0 ? clips[i - 1] : nil
            if let p = prev, p.endBar == c.startBar, p.pattern == c.pattern {
                if c.joinsPrevious { tl.joins.insert(s) } else { tl.restarts.insert(s) }
            }
        }
        for t in tempi where t.pulse < tl.totalPulses || tl.totalPulses == 0 {
            tl.tempi.append(Timeline.TempoPoint(pulse: t.pulse, bpm: t.bpm))
        }
        tl.loops = loopsWholePiece
        tl.cycle = cycle
        tl.cycleContinuesAtSeam = cycleContinuesAtSeam
        tl.phase = phase
        return tl
    }
}

// MARK: - Umwandlung alter Projekte

extension ArrangementModel {
    /// Naht letzte → erste Szene verschmilzt baulich wie `Song.runJoins[0]`, ohne Tempovergleich.
    static func seamMergesStructurally(_ song: Song) -> Bool {
        guard let first = song.scenes.first, let last = song.scenes.last else { return false }
        guard song.scenes.count > 1 || !first.hasWindows else { return false }
        return first.pattern == last.pattern && first.rows == last.rows && first.meter == last.meter
            && song.windowsRepeat(0, song.scenes.count - 1)
    }
}

/// Was die Umwandlung nicht übernehmen kann (Codex 112 §3.6): je Abschnitt und Zeile einmal gemeldet.
struct ArrangementMigrationReport: Equatable {
    struct RowLoss: Equatable { let scene: Int; let row: UUID }
    var rowLosses: [RowLoss] = []
    /// Abschnitte mit nicht vorhandenem Pattern: werden Lücken; am Ende verkürzen sie das Stück.
    var invalidScenes: [Int] = []
    /// Nicht hörbar, aber gespeicherte Bindungen (explizit gleiche Phase, Schweigen einer im Pattern fehlenden Zeile):
    /// gehen verloren, wirken erst bei späteren Bearbeitungen (Codex 113, Verlustbericht).
    var bindingLosses: [RowLoss] = []
    var isLossless: Bool {
        rowLosses.isEmpty && invalidScenes.isEmpty
    }
}

extension ArrangementModel {
    /// Umwandlung des heutigen Songs (Entscheide Stephan 16.12.2026): je Abschnitt ein Clip seines Patterns und ein Marker
    /// mit `markerName`; Taktart je Abschnitt als Taktartpunkt (nur bei Wechsel); Tempo je Abschnitt als Tempopunkt;
    /// alte Endlosschleife ohne aktiven Cycle → Cycle über den gespielten Bereich (`playedBars`, mit Z1a-Nachlauf),
    /// dessen Naht weiterläuft. Zeilenabweichungen gehen verloren und stehen im Bericht.
    /// `projectMeter`: Taktart ohne Abschnitte (rein lineare Projekte, Codex 113-4). `playedBars`: gespielter Umfang
    /// samt Z1a-Nachlauf, aus derselben Berechnung wie die Wiedergabe (Cycle der alten Endlosschleife).
    static func migrate(song: Song, patterns: [Pattern], projectMeter: TimeSignature, playedBars: Int,
                        markerName: (Int, SongScene) -> String) -> (ArrangementModel, ArrangementMigrationReport) {
        var a = ArrangementModel()
        var report = ArrangementMigrationReport()
        a.phase = song.phase
        let tl = Timeline(song: song, patterns: patterns)
        if song.scenes.isEmpty { a.meters = [MeterPoint(bar: 0, meter: projectMeter.clamped)] }
        var bar = 0
        for (i, scene) in song.scenes.enumerated() {
            let span = tl.meters[i]
            if a.meters.last?.meter != span.meter { a.meters.append(MeterPoint(bar: bar, meter: span.meter)) }
            if let b = scene.bpm { a.tempi.append(TempoPoint(pulse: span.startPulse, bpm: b)) }
            a.markers.append(ArrangementMarker(bar: bar, name: markerName(i, scene)))
            if patterns.indices.contains(scene.pattern) {
                var clip = ArrangementClip(startBar: bar, bars: span.bars, pattern: scene.pattern)
                // Altgrenze verbunden, wenn die Wiedergabe heute weiterläuft: gleiches Pattern direkt davor, gleiche
                // Taktart (dann auch gleiches Raster), kein teilender Abschnitt.
                // (Gleiches Pattern und gleiche Abschnittstaktart ergeben stets dasselbe Raster.)
                if let p = a.clips.last, p.endBar == bar, p.pattern == scene.pattern, i > 0,
                   tl.meters[i - 1].meter == span.meter {
                    clip.joinsPrevious = true
                }
                a.clips.append(clip)
            } else {
                report.invalidScenes.append(i)
            }
            var seen = Set<UUID>()
            for c in scene.rows where seen.insert(c.row).inserted {
                let identical = patterns.indices.contains(scene.pattern) && c.pattern == scene.pattern
                    && !c.splitsSection && (c.phase ?? song.phase) == song.phase
                    && patterns[scene.pattern].tracks.contains { $0.row == c.row }
                let irrelevant = c.pattern < 0 && !(patterns.indices.contains(scene.pattern)
                    && patterns[scene.pattern].tracks.contains { $0.row == c.row })
                if !identical && !irrelevant { report.rowLosses.append(.init(scene: i, row: c.row)) }
                else { report.bindingLosses.append(.init(scene: i, row: c.row)) }
            }
            bar += span.bars
        }
        // Aktiver Cycle wie heute (`ArrangementLayout.cyclePulses`): eingeschaltet, nicht leer, beginnt im Stück.
        // Endlosschleife und Cycle getrennt wie heute (Codex 116-6): beide bleiben, auch ein ausgeschalteter Cycle.
        a.cycle = song.cycle
        if song.loops, !song.scenes.isEmpty {
            a.loopsWholePiece = true
            // Weiterlauf an der Naht nur, wo die Wiedergabe heute über sie hinweg verschmilzt (Codex 113-1): die Regel von
            // `Song.run` ohne das Tempo — das wirksame Tempo hängt an der Sitzung (INT/EXT, Projekttempo, Codex 114-1).
            // Ein Nachlauf hinter den Szenen ist eine stille Strecke: dann trennt die Naht.
            a.cycleContinuesAtSeam = max(bar, playedBars) == bar && Self.seamMergesStructurally(song) && a.seamStructureOK
        }
        return (a, report)
    }
}
