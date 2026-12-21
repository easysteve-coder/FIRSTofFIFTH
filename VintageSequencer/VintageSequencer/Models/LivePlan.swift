import Foundation

// MARK: - Zeitachse Z2a-2a (v1.20.395)
//
// Entwurf Codex 115: Ein unveränderlicher Plan auf Main aus dem Arrangement-Modell, der später Start, Locate, Cycle,
// Ende und alle Leser speist. In Z2a-2a wird er nur gebaut und gegen die heutige Wiedergabefassung (`playSong`,
// `ArrangementLayout`) verglichen; das Produkt liest weiter alt.
//
// Umschalten nur für vollständig darstellbare Altprojekte (Adapter, Codex 115 §2a.3): gültige, eindeutige Szenen ohne
// Zeilenzellen und Fenster, ohne verlorenen Endsprung und ohne gespeicherte Bindungen. Alles andere bleibt auf dem alten
// Pfad (`legacy` mit Grund). Kein Teilumwandeln, keine Änderung am Dokument.

struct LivePlan {
    /// Warum ein Projekt auf dem alten Pfad bleibt.
    enum LegacyReason: Equatable {
        case rows, windows, invalidPattern, duplicateSceneID, unrepresentable
    }

    /// Strecke des Plans zwischen zwei Grenzen (Clip, Lücke, Taktart- oder Tempopunkt). Identität (Revision, Index).
    struct Interval: Equatable {
        let index: Int
        let start: Int
        let end: Int
        let startBar: Int
        let meter: TimeSignature
        /// Clip, der die Strecke deckt; nil in Lücken und im Nachlauf.
        let clip: UUID?
        /// Pattern des Clips; −1 = still (Lücke, Nachlauf). Ein Pattern ohne Spuren behält seine Nummer.
        let base: Int
        /// Szene des Altprojekts (Anzeige, Altadapter); nil im Nachlauf.
        let legacyScene: Int?
        /// Tempo ab Beginn der Strecke; nil = Projekttempo.
        let bpm: Double?
    }

    let model: ArrangementModel
    let timeline: Timeline
    let plan: TimelinePlan
    let intervals: [Interval]
    let totalBars: Int
    let totalPulses: Int
    /// Benutzer-Cycle (aktiv, in Pulsen); die Endlosschleife des ganzen Stücks steht getrennt im Modell.
    let cycle: Range<Int>?

    /// Plan aus dem Modell. `contentBars`: gespielter Umfang (Takte samt Nachlauf), `legacyScenes`: Clip → Szene.
    init(model: ArrangementModel, patterns: [Pattern], contentBars: Int, legacyScenes: [UUID: Int] = [:]) {
        self.model = model
        let tl = model.timeline(patterns: patterns, contentBars: contentBars)
        timeline = tl
        plan = TimelinePlan(tl, patterns: patterns)
        totalBars = tl.totalBars
        totalPulses = tl.totalPulses
        let clips = Dictionary(model.clips.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        intervals = plan.segments.enumerated().map { k, seg in
            Interval(index: k, start: seg.start, end: seg.end, startBar: tl.bar(atPulse: Double(seg.start)),
                     meter: seg.meter, clip: seg.clip, base: seg.clip.flatMap { clips[$0]?.pattern } ?? -1,
                     legacyScene: seg.clip.flatMap { legacyScenes[$0] }, bpm: tl.bpm(atPulse: seg.start))
        }
        // Cycle wie heute (`ArrangementLayout.cyclePulses`): eingeschaltet, nicht leer, beginnt im Stück.
        if let c = model.cycle, c.enabled, c.endBar > c.startBar, c.startBar < tl.totalBars {
            let lo = tl.pulse(ofBar: c.startBar), hi = min(tl.totalPulses, tl.pulse(ofBar: min(c.endBar, tl.totalBars)))
            cycle = hi > lo ? lo..<hi : nil
        } else {
            cycle = nil
        }
    }

    /// Strecke an Stückpuls `p` und Lage darin; nil außerhalb.
    func position(atPulse p: Int) -> (index: Int, offset: Int)? {
        guard p >= 0, p < totalPulses else { return nil }
        var lo = 0, hi = intervals.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if intervals[mid].start <= p { lo = mid } else { hi = mid - 1 }
        }
        return intervals.indices.contains(lo) ? (lo, p - intervals[lo].start) : nil
    }

    // MARK: Ableitung aus dem heutigen Song

    /// Ergebnis der Ableitung: nativer Plan oder Grund für den alten Pfad.
    enum Derived {
        case native(LivePlan)
        case legacy(LegacyReason)
    }

    /// Plan aus dem gespeicherten Song mit derselben Länge wie die heutige Wiedergabefassung (`Song.withTail`):
    /// `contentEnd` linearer Inhalt in Pulsen, `projectMeter` Taktart ohne Abschnitte.
    static func derive(song: Song, patterns: [Pattern], contentEnd: Double, projectMeter: TimeSignature) -> Derived {
        // Eignung (Codex 115 §2a.3).
        if song.scenes.contains(where: { !$0.rows.isEmpty }) { return .legacy(.rows) }
        if song.hasWindows { return .legacy(.windows) }
        if song.scenes.contains(where: { !patterns.indices.contains($0.pattern) }) { return .legacy(.invalidPattern) }
        if Set(song.scenes.map(\.id)).count != song.scenes.count
            || song.scenes.contains(where: { $0.id == SongScene.tailID }) { return .legacy(.duplicateSceneID) }
        // Gespielter Umfang wie heute: dieselbe Längenfunktion.
        let time = Timeline(song: song, patterns: patterns)
        // Gleiches Pattern, gleiche wirksame Taktart, aber eigene gegen geerbte Abschnittstaktart (Codex 119-7): heute ein
        // neuer Lauf mit weiterlaufenden Spuren — das Modell kennt nur verbunden (ein Lauf) oder eigenständig (Neustart).
        for i in song.scenes.indices.dropFirst()
        where song.scenes[i].pattern == song.scenes[i - 1].pattern && song.scenes[i].meter != song.scenes[i - 1].meter
            && time.meters[i].meter == time.meters[i - 1].meter { return .legacy(.unrepresentable) }
        let played = song.withTail(contentEnd: contentEnd, scenesEnd: time.totalPulses,
                                   meter: time.meters.last?.meter ?? projectMeter)
        let playedBars = Timeline(song: played, patterns: patterns).totalBars
        var (model, report) = ArrangementModel.migrate(song: song, patterns: patterns, projectMeter: projectMeter,
                                                       playedBars: playedBars) { i, _ in "\(i)" }
        guard report.rowLosses.isEmpty, report.bindingLosses.isEmpty, report.invalidScenes.isEmpty else {
            return .legacy(.rows)
        }
        // Stabile Identitäten (Codex 115 §2a): Clip = Szene, Marker abgeleitet; frische Zufallswerte würden jede
        // Neuableitung zu einer neuen Linie machen.
        var legacy: [UUID: Int] = [:]
        var c = 0
        for (i, scene) in song.scenes.enumerated() {
            model.markers[i].id = Self.markerID(scene.id)
            if c < model.clips.count, model.clips[c].startBar == model.markers[i].bar {
                model.clips[c].id = scene.id
                legacy[scene.id] = i
                c += 1
            }
        }
        do { try model.validate(patternCount: patterns.count) } catch { return .legacy(.unrepresentable) }
        return .native(LivePlan(model: model, patterns: patterns, contentBars: playedBars, legacyScenes: legacy))
    }

    // MARK: Zeitstrahl aus dem Plan (Z2a-2d, Codex 118 .399)

    /// Zeitstrahl für Anzeige und Wiedergabe aus dem Plan: Abschnitt = Strecke (gleicher Index wie `playbackSong`),
    /// Vorlauf, Phase und Ursprung aus den Planzellen und Läufen (eigene Phase je Clip, Lage über Taktartpunkte im Clip).
    func layout(patterns: [Pattern]) -> ArrangementLayout {
        var l = ArrangementLayout()
        for iv in intervals {
            let ppb = max(1, iv.meter.pulsesPerBar)
            l.sections.append(.init(scene: iv.index, pattern: iv.base, startPulse: iv.start, pulses: iv.end - iv.start,
                                    startBar: iv.startBar, bars: (iv.end - iv.start) / ppb, pulsesPerBar: ppb, meter: iv.meter))
        }
        l.totalPulses = totalPulses
        l.totalBars = totalBars
        var tracks: [UUID: (pattern: Int, track: TrackData)] = [:]
        for p in patterns.indices { for t in patterns[p].tracks { tracks[t.id] = (p, t) } }
        // Erste Zelle je Zeile in einem Durchlauf (Codex 127), nicht je Zeile ab dem Anfang gesucht.
        var firstTrack: [UUID: UUID] = [:]
        for seg in plan.segments { for c in seg.cells where firstTrack[c.row] == nil { firstTrack[c.row] = c.trackID } }
        var seen = Set<UUID>()
        for row in plan.rows {
            guard seen.insert(row).inserted, let t = firstTrack[row].flatMap({ tracks[$0]?.track }) else { continue }
            l.rows.append(.init(id: row, name: t.name, colorIndex: t.colorIndex, customColor: t.customColor,
                                kind: t.lane.kind, isAudioLoop: t.isAudioLoop))
        }
        l.cells = plan.segments.map { seg in
            seg.cells.map { ArrangementLayout.Cell(row: $0.row, pattern: $0.pattern, trackID: $0.trackID, lead: $0.lead) }
        }
        var rasterAt: [Int: [UUID: TimeSignature]] = [:]
        for r in plan.runs {
            guard let t = tracks[r.trackID] else { continue }
            let k = position(atPulse: r.start)?.index ?? 0
            if rasterAt[k] == nil {
                var d: [UUID: TimeSignature] = [:]
                for c in plan.segments[k].cells where d[c.trackID] == nil { d[c.trackID] = c.raster }
                rasterAt[k] = d
            }
            let raster = rasterAt[k]?[r.trackID] ?? r.meter
            l.clips.append(.init(row: r.row, scene: k, pattern: r.pattern, trackID: r.trackID, startPulse: r.start,
                                 pulses: r.end - r.start, cyclePulses: ArrangementLayout.cyclePulses(t.track, meter: raster),
                                 phase: r.phase, phaseOrigin: r.phaseOrigin, overridden: false))
        }
        return l
    }

    // MARK: Wiedergabefassung (Z2a-2b)

    /// Abschnittsfolge, die die bewährte Wiedergabe spielt: je Strecke ein Abschnitt (Pattern −1 = still), Neueinstieg
    /// eigenständiger Clips als `restart`, umgewandelte Endlosschleife als `loops` (die Naht entscheidet wie bisher die
    /// Wiedergabe samt Sitzungstempi), sonst der Cycle. `legacy`: Song, aus dem der Plan abgeleitet wurde — Abschnitte
    /// behalten dessen Kennung, Taktartangabe und Tempo, damit die Fassung genau der bisherigen entspricht.
    func playbackSong(legacy: Song? = nil) -> Song {
        var s = Song()
        s.enabled = legacy?.enabled ?? true                 // Codex 116-9
        s.phase = model.phase
        var seenClip = Set<UUID>()
        var used = Set<UUID>()
        // Kennungen eindeutig (Codex 116-8): Sitzungstempi hängen an ihnen; der Nachlauf hat seine feste.
        func unique(_ id: UUID, _ index: Int) -> UUID {
            var u = id, salt = 0
            while used.contains(u) || (u == SongScene.tailID && !(index == intervals.count - 1)) {
                salt += 1; u = Self.intervalID(id, index &* 65_537 &+ salt)
            }
            used.insert(u)
            return u
        }
        s.scenes = intervals.map { iv in
            let ppb = max(1, iv.meter.pulsesPerBar)
            var sc = SongScene(pattern: iv.base, bars: max(1, (iv.end - iv.start) / ppb))
            if let i = iv.legacyScene, let l = legacy, l.scenes.indices.contains(i) {
                sc.id = l.scenes[i].id; sc.bpm = l.scenes[i].bpm; sc.meter = l.scenes[i].meter
            } else {
                // Eigene Kennung je Strecke (Codex 112-3: Sitzungstempi hängen an der Kennung).
                let first = iv.clip.map { seenClip.insert($0).inserted } ?? false
                let tail = iv.clip == nil && iv.end == totalPulses
                sc.id = tail ? SongScene.tailID : first ? iv.clip! : Self.intervalID(iv.clip ?? SongScene.tailID, iv.index)
                sc.meter = iv.meter
                sc.bpm = model.tempi.first { $0.pulse == iv.start }?.bpm
            }
            // Nur wo die Wiedergabe sonst verschmelzen würde (gleiche Taktart des Vorgängers); bei anderer Taktart trennt
            // sie ohnehin.
            sc.restart = timeline.restarts.contains(iv.start) && iv.index > 0 && intervals[iv.index - 1].meter == iv.meter
            // Nur innerhalb desselben Clips (Codex 118 .399): ein verbundener Altclip wechselt wie bisher musikalisch.
            sc.technicalJoin = iv.index > 0 && iv.clip != nil && intervals[iv.index - 1].clip == iv.clip
            sc.id = unique(sc.id, iv.index)
            return sc
        }
        if let l = legacy {
            s.loops = l.loops; s.cycle = l.cycle
            if l.scenes.isEmpty, !s.scenes.isEmpty { s.loops = false }    // wie `Song.withTail`
        } else {
            s.loops = model.loopsWholePiece; s.cycle = model.cycle
            // Naht ohne Weiterlauf (Codex 116-4): der Anfang steigt bei jedem Umlauf neu ein. Das Nahtrecht gilt nur, wenn
            // kein Nachlauf (linearer Inhalt hinter dem letzten Clip) dazwischen liegt (Codex 126): gespeichert bleibt es,
            // wirksam ist es nur ohne Schlussstille — kein Widerspruch zwischen Datei, Inhalt und Taktgeber.
            let tail = intervals.last.map { $0.clip == nil } ?? false
            if model.loopsWholePiece, !model.cycleContinuesAtSeam || tail, !s.scenes.isEmpty { s.scenes[0].restart = true }
        }
        return s
    }

    /// Kennung einer Strecke aus Clip- bzw. Nachlaufkennung und Index.
    static func intervalID(_ base: UUID, _ index: Int) -> UUID {
        var u = base.uuid
        let x = UInt64(bitPattern: Int64(index &+ 1)) &* 0x9E37_79B9_7F4A_7C15
        withUnsafeMutableBytes(of: &u) { b in
            for k in 0..<8 { b[8 + k] ^= UInt8(truncatingIfNeeded: x >> (8 * UInt64(k))) }
        }
        return UUID(uuid: u)
    }

    /// Markerkennung aus der Szenenkennung (eindeutig neben der Clipkennung).
    static func markerID(_ id: UUID) -> UUID {
        var u = id.uuid
        u.0 ^= 0xFF
        return UUID(uuid: u)
    }
}
