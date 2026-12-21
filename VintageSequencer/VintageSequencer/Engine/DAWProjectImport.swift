import Foundation

// MARK: - Import aus DAWproject (v1.20.235)
//
// Abstimmung 12: erste Fassung für beatbasierte MIDI-Arrangements bei festem Tempo. Referenz: Bitwig DAWproject
// (`Project.xsd`, `Reference.html`). Gelesen wird im Hintergrund:
//   - Tempo (`Transport/Tempo`; eine Tempo-Automation mit mehr als einem Wert wird abgelehnt, sonst verschöbe sich
//     jeder Ton nach dem ersten Wechsel);
//   - Taktart (`Transport/TimeSignature`, Wechsel aus `TimeSignatureAutomation` als Song-Abschnitte; ein Wechsel, der
//     nicht auf einem Taktstrich liegt, wird abgelehnt);
//   - je Notenspur (`Track` mit `contentType` „notes“, auch in Ordnern) Name, Farbe, Stumm, Solo;
//   - die Noten aller Clips der Spur, auch verschachtelter Clips, mit `playStart`, Schleife (`loopStart`/`loopEnd`),
//     Clipende und `timeUnit`/`contentTimeUnit` (Sekunden über das feste Tempo in Schläge).
// Das Ergebnis ist ein FoF-Projekt (`PresetManager.PresetFile`) mit linearen MIDI-Spuren: je Clip eine Region an ihrer
// Lage. Es wird wie eine geöffnete Datei übernommen (derselbe Ladeweg, ein Schritt, Undo-Verlauf leer). Geräte,
// Audiospuren, Automation und Controller-Kurven kommen in dieser Fassung nicht mit; das meldet der Import als Hinweis.

struct DAWProjectImport {

    struct Failure: Error, LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Ergebnis: das Projekt und Hinweise auf nicht übernommene Teile.
    struct Result {
        var file: PresetManager.PresetFile
        var tracks: Int
        var notes: Int
        var skipped: [Skipped]
    }

    enum Skipped: Hashable {
        case devices, audioTracks, automation, controllers, extraTracks, otherChannels, innerTracks
        /// Noten, die durch die Rundung auf Ticks an oder hinter das Clipende fallen (Codex 128-7); Kanäle außerhalb 1–16.
        case roundedNotes, invalidChannels
    }

    enum Problem: Equatable {
        case notAProject, noTempo, tempoChanges, meterOffBar(beat: Double), tooManyMeters, tooLong, tooManyNotes(String)
        case nothing, unsupportedMeter(String, beat: Double), clipWithoutLength(String), unresolvedReference(String)
        /// Arrangement (Codex 128-6): zu viele Taktartpunkte, zwei Taktarten am selben Taktstrich, Zeitachse zu lang.
        case tooManyMeterPoints(Int), meterConflict(beat: Double), timelineTooLong
    }

    // MARK: XML-Baum

    final class Node {
        let name: String
        let attrs: [String: String]
        var children: [Node] = []
        init(name: String, attrs: [String: String]) { self.name = name; self.attrs = attrs }
        func all(_ n: String) -> [Node] { children.filter { $0.name == n } }
        func first(_ n: String) -> Node? { children.first { $0.name == n } }
        func double(_ k: String) -> Double? { attrs[k].flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } }
    }

    private final class TreeBuilder: NSObject, XMLParserDelegate {
        var stack: [Node] = []
        var root: Node?
        var count = 0
        static let maxElements = 4_000_000
        func parser(_ p: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            count += 1
            if count > Self.maxElements { p.abortParsing(); return }
            let n = Node(name: name, attrs: attributes)
            if let top = stack.last { top.children.append(n) } else { root = n }
            stack.append(n)
        }
        func parser(_ p: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            _ = stack.popLast()
        }
    }

    static func parse(_ data: Data) -> Node? {
        let p = XMLParser(data: data)
        p.shouldResolveExternalEntities = false
        let b = TreeBuilder()
        p.delegate = b
        guard p.parse(), b.count <= TreeBuilder.maxElements else { return nil }
        return b.root
    }

    // MARK: Lesen

    /// Eine Note in Schlägen (Viertel) auf der Zeitachse ihres Behälters.
    struct RawNote: Equatable { var time: Double; var duration: Double; var key: Int; var vel: Double; var channel: Int }
    /// Ein Clip der obersten Ebene einer Spur: Lage, Länge und Noten auf der Arrangement-Achse (Schläge).
    struct Placed { var time: Double; var duration: Double; var name: String?; var notes: [RawNote] }

    /// Arbeitsgrenzen beim Ausrollen (Codex R16-04): je Clip so viele Noten wie eine Region fassen darf, insgesamt
    /// höchstens so viele, wie 64 Spuren zu je einer vollen Region hätten.
    static let maxNotesTotal = LinearMIDIState.maxTracks * MIDITime.maxNotesPerRegion

    private struct Context {
        var bpm: Double
        var skipped: Set<Skipped> = []
        /// Elemente mit Kennung (Clip-Verweise `reference`, R16-02).
        var byID: [String: Node] = [:]
        var total = 0
        var problem: Problem?
        /// Verweistiefe (ein Verweis auf sich selbst endet hier).
        var depth = 0
        func beats(_ v: Double, unit: String) -> Double { unit == "seconds" ? v * bpm / 60 : v }
    }

    /// Noten eines Inhaltsknotens (Notes, Lanes, Clips, Clip-Inhalt) in Schlägen seiner eigenen Zeitachse.
    /// `track`: die Spur, deren Inhalt gelesen wird; innere Lanes einer anderen Spur werden nicht ihr zugeschlagen.
    private static func notes(in node: Node, unit: String, track: String?, ctx: inout Context) -> [RawNote] {
        guard ctx.problem == nil else { return [] }
        let unit = node.attrs["timeUnit"] ?? unit
        if let t = node.attrs["track"], let track, t != track {
            ctx.skipped.insert(.innerTracks)                       // R16-05: fremde Spur im Clip
            return []
        }
        switch node.name {
        case "Notes":
            let out: [RawNote] = node.all("Note").compactMap { n in
                guard let t = n.double("time"), let d = n.double("duration"), let k = n.attrs["key"].flatMap(Int.init),
                      (0...127).contains(k) else { return nil }
                // Kanal 0…15 vor jeder Rechnung (Codex 128-3); anderes wird Kanal 1 und gemeldet.
                var channel = n.attrs["channel"].flatMap(Int.init) ?? 0
                if !(0...15).contains(channel) { channel = 0; ctx.skipped.insert(.invalidChannels) }
                return RawNote(time: ctx.beats(t, unit: unit), duration: max(0, ctx.beats(d, unit: unit)), key: k,
                               vel: n.double("vel") ?? 0.8, channel: channel)
            }
            return out
        case "Clips":
            return node.all("Clip").flatMap { clipNotes($0, unit: unit, track: track, ctx: &ctx)?.notes ?? [] }
        case "Points":
            if node.first("Target")?.attrs["expression"] != nil { ctx.skipped.insert(.controllers) }
            return []
        case "Audio", "Warps", "Video":
            return []
        default:
            return node.children.flatMap { notes(in: $0, unit: unit, track: track, ctx: &ctx) }
        }
    }

    /// Ein Clip auf der Achse seines Behälters: Lage, Länge und Noten nach `playStart`/`playStop`, Schleife und Clipende.
    /// nil: ausgeschaltet (`enable="false"`) oder nicht lesbar (dann `ctx.problem`).
    private static func clipNotes(_ clip: Node, unit: String, track: String?, ctx: inout Context) -> Placed? {
        guard ctx.problem == nil else { return nil }
        if clip.attrs["enable"] == "false" { return nil }          // R16-02: stummer Clip klingt nicht
        let cu = clip.attrs["contentTimeUnit"] ?? unit
        let time = ctx.beats(clip.double("time") ?? 0, unit: unit)
        let playStart = ctx.beats(clip.double("playStart") ?? 0, unit: cu)
        let playStop = clip.double("playStop").map { ctx.beats($0, unit: cu) }
        let loopStart = clip.double("loopStart").map { ctx.beats($0, unit: cu) }
        let loopEnd = clip.double("loopEnd").map { ctx.beats($0, unit: cu) }
        let looped = loopStart != nil && loopEnd != nil && (loopEnd! - loopStart!) > 1e-6
        // Dauer: angegeben, sonst ohne Schleife aus playStart…playStop (R16-02). Die Inhaltsachse ist in Schlägen
        // umgerechnet, die Dauer gilt auf der Achse des Behälters — beide in Schlägen.
        let duration: Double
        if let d = clip.double("duration") {
            duration = max(0, ctx.beats(d, unit: unit))
        } else if let ps = playStop, !looped {
            duration = max(0, ps - playStart)
        } else {
            ctx.problem = .clipWithoutLength(clip.attrs["name"] ?? "Clip"); return nil
        }
        // Inhalt: Kinder oder Verweis auf eine Zeitleiste mit Kennung (R16-02).
        var inner: [RawNote]
        if let ref = clip.attrs["reference"] {
            guard let target = ctx.byID[ref], ctx.depth < 16 else {
                ctx.problem = .unresolvedReference(clip.attrs["name"] ?? ref); return nil
            }
            ctx.depth += 1
            inner = notes(in: target, unit: cu, track: track, ctx: &ctx)
            ctx.depth -= 1
        } else {
            inner = clip.children.flatMap { notes(in: $0, unit: cu, track: track, ctx: &ctx) }
        }
        if let ps = playStop, !looped { inner = inner.filter { $0.time < ps - 1e-9 } }
        let end = time + duration
        var out: [RawNote] = []
        var overflow = false
        func put(_ n: RawNote, at t: Double) {
            guard t >= time - 1e-9, t < end - 1e-9 else { return }
            guard out.count < MIDITime.maxNotesPerRegion else { overflow = true; return }
            var m = n
            m.time = t
            m.duration = min(n.duration, end - t)
            out.append(m)
        }
        if looped, let ls = loopStart, let le = loopEnd {
            let span = le - ls
            for n in inner where !overflow {
                // Erster Durchlauf ab playStart bis zum Schleifenende, danach die Schleife.
                if n.time >= playStart - 1e-9, n.time < le - 1e-9 { put(n, at: time + n.time - playStart) }
                guard n.time >= ls - 1e-9, n.time < le - 1e-9 else { continue }
                var t = time + max(0, le - playStart) + (n.time - ls)
                while t < end - 1e-9, !overflow { put(n, at: t); t += span }
            }
        } else {
            for n in inner where n.time >= playStart - 1e-9 && !overflow { put(n, at: time + n.time - playStart) }
        }
        ctx.total += out.count
        if overflow || ctx.total > maxNotesTotal {
            ctx.problem = .tooManyNotes(clip.attrs["name"] ?? "Clip"); return nil
        }
        return Placed(time: time, duration: duration, name: clip.attrs["name"], notes: out)
    }

    // MARK: Projekt bauen

    /// Liest `project.xml` und baut das FoF-Projekt. `Problem` bei Inhalt, der sich nicht ohne Zeitverlust abbilden lässt.
    static func build(projectXML data: Data, arrangementMode: Bool = ArrangementSwitch.isOn) -> Swift.Result<Result, ProblemError> {
        guard let root = parse(data), root.name == "Project" else { return .failure(.init(.notAProject)) }
        // Tempo: wirksamer Wert ab Schlag 0 (R16-06). Ein Punkt vor allen anderen bei 0 ersetzt den Transportwert;
        // jede Abweichung danach ist ein Tempowechsel.
        let transport = root.first("Transport")
        let arrangement = root.first("Arrangement")
        var bpmRaw = transport?.first("Tempo")?.double("value")
        if let ta = arrangement?.first("TempoAutomation") {
            let unit = ta.attrs["timeUnit"] ?? "beats"
            let pts = ta.all("RealPoint").compactMap { p -> (Double, Double)? in
                guard let t = p.double("time"), let v = p.double("value") else { return nil }
                return (t, v)
            }.sorted { $0.0 < $1.0 }
            if let first = pts.first {
                _ = unit                                           // Lage zählt nur als „bei 0 oder später“
                if first.0 <= 1e-9 { bpmRaw = first.1 }
                let base = bpmRaw ?? first.1
                if pts.contains(where: { abs($0.1 - base) > 1e-6 }) { return .failure(.init(.tempoChanges)) }
            }
        }
        guard let bpmRaw, bpmRaw > 0 else { return .failure(.init(.noTempo)) }
        let bpm = PresetManager.validTempo(bpm: bpmRaw, swing: 50).bpm
        guard abs(bpm - bpmRaw) < 1e-9 else { return .failure(.init(.tempoChanges)) }
        var ctx = Context(bpm: bpm)
        func index(_ n: Node) { if let id = n.attrs["id"] { ctx.byID[id] = n }; n.children.forEach(index) }
        if let a = arrangement { index(a) }
        if let sc = root.first("Scenes") { index(sc) }

        // Taktart und Wechsel (Schläge = Viertel). Nicht darstellbare Taktarten mit Lage abgelehnt (R16-03).
        func meter(_ n: Node?, at beat: Double) -> Swift.Result<TimeSignature?, ProblemError> {
            guard let n else { return .success(nil) }
            guard let a = n.attrs["numerator"].flatMap(Int.init), let b = n.attrs["denominator"].flatMap(Int.init) else {
                return .success(nil)
            }
            let m = TimeSignature(numerator: a, denominator: b)
            return m.isValid ? .success(m) : .failure(.init(.unsupportedMeter("\(a)/\(b)", beat: beat)))
        }
        var meters: [(beat: Double, meter: TimeSignature)]
        switch meter(transport?.first("TimeSignature"), at: 0) {
        case .failure(let e): return .failure(e)
        case .success(let m): meters = [(0, m ?? .common)]
        }
        if let tsa = arrangement?.first("TimeSignatureAutomation") {
            let unit = tsa.attrs["timeUnit"] ?? "beats"
            for p in tsa.all("TimeSignaturePoint") {
                guard let t = p.double("time") else { continue }
                let beat = ctx.beats(t, unit: unit)
                switch meter(p, at: beat) {
                case .failure(let e): return .failure(e)
                case .success(nil): continue
                case .success(let m?):
                    if beat <= 1e-9 { meters[0].meter = m } else { meters.append((beat, m)) }
                }
            }
        }
        meters.sort { $0.beat < $1.beat }
        // Gleiche Taktart hintereinander: ein Segment (R16-06).
        var merged: [(beat: Double, meter: TimeSignature)] = []
        for m in meters where merged.last?.meter != m.meter { merged.append(m) }
        meters = merged

        // Spuren (auch in Ordnern). Stumm und Solo eines Ordners gelten für seine Spuren (R16-05).
        struct TrackInfo { var id: String; var name: String; var color: String?; var muted: Bool; var solo: Bool }
        var infos: [String: TrackInfo] = [:]
        var order: [String] = []
        func walk(_ n: Node, muted: Bool, solo: Bool) {
            for t in n.all("Track") {
                let ct = t.attrs["contentType"]
                let types = (ct ?? "").split(separator: " ")
                let ch = t.first("Channel")
                let isMaster = ch?.attrs["role"] == "master"
                let m = muted || ch?.first("Mute")?.attrs["value"] == "true"
                let so = solo || ch?.attrs["solo"] == "true"
                // Ohne `contentType` (optional): als mögliche Notenspur aufnehmen; zählt nur mit Noten.
                if let id = t.attrs["id"], !isMaster, ct == nil || types.contains("notes") {
                    if !(ch?.first("Devices")?.children.isEmpty ?? true) { ctx.skipped.insert(.devices) }
                    // Alle Kandidaten (Codex 128-4): die Grenze gilt für Spuren mit Noten (`admit`), nicht für die Struktur.
                    if infos[id] == nil {
                        infos[id] = TrackInfo(id: id, name: t.attrs["name"] ?? "Track", color: t.attrs["color"], muted: m, solo: so)
                        order.append(id)
                    }
                }
                if types.contains("audio"), !isMaster { ctx.skipped.insert(.audioTracks) }
                walk(t, muted: m, solo: so)
            }
        }
        if let s = root.first("Structure") { walk(s, muted: false, solo: false) }

        // Noten je Spur aus dem Arrangement; die wirksame Spurkennung wandert mit (R16-05).
        var placed: [String: [Placed]] = [:]
        var tracksWithNotes = Set<String>()
        func collect(_ n: Node, unit: String, track: String?) {
            guard ctx.problem == nil else { return }
            let unit = n.attrs["timeUnit"] ?? unit
            let track = n.attrs["track"] ?? track
            func admit(_ tr: String) -> Bool {
                guard infos[tr] != nil else { return false }
                if tracksWithNotes.contains(tr) { return true }
                guard tracksWithNotes.count < LinearMIDIState.maxTracks else { ctx.skipped.insert(.extraTracks); return false }
                return true
            }
            switch n.name {
            case "Clips":
                guard let tr = track else { for c in n.children { collect(c, unit: unit, track: nil) }; return }
                guard admit(tr) else { return }
                for c in n.all("Clip") {
                    if let p = clipNotes(c, unit: unit, track: tr, ctx: &ctx), !p.notes.isEmpty || p.duration > 0 {
                        placed[tr, default: []].append(p)
                        if !p.notes.isEmpty { tracksWithNotes.insert(tr) }
                    }
                }
            case "Notes":
                guard let tr = track, admit(tr) else { return }
                let ns = notes(in: n, unit: unit, track: tr, ctx: &ctx)
                ctx.total += ns.count
                if ns.count > MIDITime.maxNotesPerRegion || ctx.total > maxNotesTotal {
                    ctx.problem = .tooManyNotes(infos[tr]?.name ?? tr); return
                }
                if let a = ns.map(\.time).min(), let z = ns.map({ $0.time + $0.duration }).max() {
                    placed[tr, default: []].append(Placed(time: a, duration: max(z - a, 0.25), name: nil, notes: ns))
                    tracksWithNotes.insert(tr)
                }
            case "Points":
                ctx.skipped.insert(.automation)
            case "Markers", "TempoAutomation", "TimeSignatureAutomation":
                break
            default:
                for c in n.children { collect(c, unit: unit, track: track) }
            }
        }
        if let a = arrangement { collect(a, unit: "beats", track: nil) }
        if let p = ctx.problem { return .failure(.init(p)) }

        // Lineare MIDI-Spuren: je Clip eine Region; überlappende Clips einer Spur werden zu einer Region.
        // Anfang und Ende jeweils einmal als absolute Ticks gerundet, Längen als Differenz (R16-07).
        let tpb = Double(MIDITime.ticksPerQuarter)
        // Sicher für jede Eingabe (Codex 128-3): nicht endlich oder außerhalb jedes darstellbaren Bereichs wird ein Wert
        // jenseits der Grenzen, an dem `.tooLong` bzw. das Verwerfen greift — nie eine abstürzende Umwandlung.
        func tick(_ beats: Double) -> Int {
            let v = (beats * tpb).rounded()
            guard v.isFinite else { return Int(Int32.max) * 8 }
            return Int(max(-1e15, min(1e15, v)))
        }
        var tracks: [TrackData] = []
        var noteCount = 0
        var endBeat = 0.0
        for id in order {
            guard let info = infos[id], tracksWithNotes.contains(id), let clips = placed[id] else { continue }
            var groups: [Placed] = []
            for c in clips.sorted(by: { $0.time < $1.time }) where c.duration > 1e-9 {
                if var last = groups.last, tick(c.time) < tick(last.time + last.duration) {
                    last.duration = max(last.duration, c.time + c.duration - last.time)
                    last.notes += c.notes
                    groups[groups.count - 1] = last
                } else {
                    groups.append(c)
                }
            }
            var regions: [MIDIRegion] = []
            var channels: [Int: Int] = [:]
            for g in groups {
                let start = tick(g.time), stop = tick(g.time + g.duration)
                // Lineare Grenze: im Arrangement eine Grenze der Zeitachse, nicht der Abschnitte (Codex 129).
                guard start >= 0, stop <= MIDITime.maxLinearTicks else {
                    return .failure(.init(arrangementMode ? .timelineTooLong : .tooLong))
                }
                guard stop > start else {                          // auf einen Tick geschrumpft: nichts hörbar
                    if !g.notes.isEmpty { ctx.skipped.insert(.roundedNotes) }      // Codex 129: gemeldet
                    continue
                }
                let notes = g.notes.compactMap { n -> MIDINote? in
                    let a = tick(n.time), z = max(a + 1, tick(n.time + n.duration))
                    guard a >= start, a < stop else {
                        // Im Clip, aber durch die Rundung an seinem Ende (Codex 128-7): gemeldet statt still verloren.
                        if n.time >= g.time && n.time < g.time + g.duration { ctx.skipped.insert(.roundedNotes) }
                        return nil
                    }
                    channels[n.channel, default: 0] += 1
                    let vel = n.vel.isFinite ? max(0, min(1, n.vel)) : 0.8          // vor der Ganzzahl begrenzt
                    return MIDINote(start: a - start, length: min(z, stop) - a, pitch: n.key,
                                    velocity: max(1, min(127, Int((vel * 127).rounded()))))
                }.sorted { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
                guard notes.count <= MIDITime.maxNotesPerRegion else { return .failure(.init(.tooManyNotes(info.name))) }
                noteCount += notes.count
                regions.append(MIDIRegion(name: g.name ?? info.name, start: start, length: stop - start, notes: notes))
                endBeat = max(endBeat, g.time + g.duration)
            }
            guard regions.count <= MIDITime.maxRegionsPerLane, MIDIRegion.fitsLimits(regions) else {
                return .failure(.init(.tooManyNotes(info.name)))
            }
            guard !regions.isEmpty else { continue }
            if channels.count > 1 { ctx.skipped.insert(.otherChannels) }
            let t = LinearMIDIState.makeTrack(name: info.name)
            t.lane.regions = regions
            t.midiChannel = (channels.max { $0.value < $1.value }?.key ?? 0) + 1
            t.customColor = info.color.flatMap { VintageThemeHex.valid($0) }
            t.isMuted = info.muted
            t.isSolo = info.solo
            tracks.append(t)
        }
        guard !tracks.isEmpty, noteCount > 0 else { return .failure(.init(.nothing)) }   // Codex 128-7

        // Arrangement (Umschaltung, Codex 118 §.402): Taktartkarte aus den geprüften Schlagabständen, keine Clips, keine
        // Marker, keine Patternplätze für Taktarten; die Länge kommt aus den linearen Regionen.
        if arrangementMode {
            var points: [MeterPoint] = []
            var bar = 0
            for (i, m) in meters.enumerated() {
                points.append(MeterPoint(bar: bar, meter: m.meter))
                guard i + 1 < meters.count else { break }
                let barBeats = Double(m.meter.pulsesPerBar) / 24
                let bars = (meters[i + 1].beat - m.beat) / barBeats
                guard abs(bars - bars.rounded()) < 1e-6 else { return .failure(.init(.meterOffBar(beat: meters[i + 1].beat))) }
                guard bars.rounded() >= 1 else { return .failure(.init(.meterConflict(beat: meters[i + 1].beat))) }
                guard bars.rounded() < 1_000_000 else { return .failure(.init(.timelineTooLong)) }
                bar += Int(bars.rounded())
            }
            guard points.count <= ArrangementModel.maxMeterPoints else {
                return .failure(.init(.tooManyMeterPoints(ArrangementModel.maxMeterPoints)))
            }
            var model = ArrangementModel()
            model.meters = points
            let patterns = Pattern.defaultSlots()
            for p in patterns { p.timeSignature = points[0].meter }
            guard (try? model.validate(patternCount: patterns.count)) != nil else { return .failure(.init(.timelineTooLong)) }
            let file = PresetManager.PresetFile(bpm: bpm, swing: 50, patterns: patterns, song: Song(enabled: true),
                                                timeSignature: points[0].meter == .common ? nil : points[0].meter,
                                                patternSwitch: "bar", view: WorkspaceState.arrangementKey,
                                                linearMIDI: tracks, arrangement: model)
            return .success(Result(file: file, tracks: tracks.count, notes: noteCount, skipped: Array(ctx.skipped)))
        }

        // Song: Abschnitte je Taktart bis hinter die letzte Region, höchstens 64 Takte je Abschnitt.
        var distinct: [TimeSignature] = []
        for m in meters where !distinct.contains(m.meter) { distinct.append(m.meter) }
        guard distinct.count <= 16 else { return .failure(.init(.tooManyMeters)) }
        var scenes: [SongScene] = []
        var beat = 0.0
        for (i, m) in meters.enumerated() {
            let barBeats = Double(m.meter.pulsesPerBar) / 24
            let last = i + 1 == meters.count
            let next = last ? max(endBeat, beat + barBeats) : meters[i + 1].beat
            let bars = (next - beat) / barBeats
            guard last || abs(bars - bars.rounded()) < 1e-6 else {
                return .failure(.init(.meterOffBar(beat: meters[i + 1].beat)))
            }
            // Restkapazität vor jeder Ganzzahl (Codex 129): mehr Takte, als die übrigen Abschnitte fassen, ist zu lang.
            let room = Double((Song.maxScenes - scenes.count) * 64)
            guard bars.isFinite, bars <= room else { return .failure(.init(.tooLong)) }
            // Letzter Abschnitt: bis hinter die letzte Region (angebrochener Takt zählt ganz).
            var left = last ? max(1, Int((bars - 1e-6).rounded(.up))) : Int(bars.rounded())
            let pattern = distinct.firstIndex(of: m.meter) ?? 0
            while left > 0 {
                let b = min(64, left)
                scenes.append(SongScene(pattern: pattern, bars: b))
                left -= b
            }
            beat = next
        }
        guard scenes.count <= Song.maxScenes else { return .failure(.init(.tooLong)) }
        let patterns = Pattern.defaultSlots()
        for (i, m) in distinct.enumerated() where patterns.indices.contains(i) { patterns[i].timeSignature = m }
        let file = PresetManager.PresetFile(bpm: bpm, swing: 50, patterns: patterns, instruments: nil, masterVolume: nil,
                                            song: Song(scenes: scenes, enabled: true, loops: false), audioLoops: nil,
                                            linearChannels: nil, timeSignature: distinct[0] == .common ? nil : distinct[0],
                                            patternSwitch: "bar", view: WorkspaceState.arrangementKey, linearMIDI: tracks)
        return .success(Result(file: file, tracks: tracks.count, notes: noteCount, skipped: Array(ctx.skipped)))
    }

    struct ProblemError: Error { let problem: Problem; init(_ p: Problem) { problem = p } }

    // MARK: Datei

    /// Entpackt das Zip (Hintergrund) und liest `project.xml`. Größen begrenzt.
    static func read(url: URL) -> Swift.Result<Result, ProblemError> {
        let fm = FileManager.default
        let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        guard size > 0, size < 2_000_000_000 else { return .failure(.init(.notAProject)) }
        let tmp = fm.temporaryDirectory.appendingPathComponent("fof-dawimport-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }
        do { try fm.createDirectory(at: tmp, withIntermediateDirectories: true) } catch { return .failure(.init(.notAProject)) }
        // Nur project.xml auspacken (Plug-in-Zustände und Audio braucht diese Fassung nicht).
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-qq", "-o", url.path, "project.xml", "-d", tmp.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return .failure(.init(.notAProject)) }
        p.waitUntilExit()
        let xml = tmp.appendingPathComponent("project.xml")
        guard p.terminationStatus == 0,
              let attrs = try? fm.attributesOfItem(atPath: xml.path), let n = (attrs[.size] as? NSNumber)?.intValue,
              n > 0, n < 512_000_000, let data = try? Data(contentsOf: xml) else { return .failure(.init(.notAProject)) }
        return build(projectXML: data)
    }
}

/// Prüfung einer Farbangabe „#RRGGBB“ (DAWproject-Farbe → `TrackData.customColor`).
enum VintageThemeHex {
    static func valid(_ s: String) -> String? {
        var h = s.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6, UInt32(h, radix: 16) != nil else { return nil }
        return "#" + h.uppercased()
    }
}
