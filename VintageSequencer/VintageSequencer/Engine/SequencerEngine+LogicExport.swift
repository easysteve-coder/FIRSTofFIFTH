import Foundation
import AppKit

// MARK: - Export für Logic (v1.20.112) — Engine-Seite
//
// Main: Klangzustand zurücklesen, Snapshots je Pattern bauen, Abschnittsfolge bestimmen, Dateien
// schreiben. Liest nur das Modell, ändert nichts (kein Undo-Eintrag).

extension SequencerEngine {

    struct LogicExportResult { let folder: URL; let tracks: Int; let presets: Int; let loops: Int }

    /// Abschnittsfolge: Song-Szenen oder (ohne Song) jedes Pattern mit Inhalt, bis alle Spuren
    /// einmal durch sind (1…16 Takte).
    func logicExportOrder() -> [(pattern: Int, pulses: Int)] {
        // Export immer der Song, wenn es Abschnitte gibt — unabhängig vom Fokus (Entscheidung Stephan, Plan A3).
        if !song.scenes.isEmpty {
            // Längen aus der Zeitkarte (L2b: eigene Abschnittstaktart).
            let layout = arrangementLayout()
            return layout.sections.compactMap { s in
                patterns.indices.contains(s.pattern) ? (s.pattern, s.pulses) : nil
            }
        }
        var out: [(Int, Int)] = []
        for (i, p) in patterns.enumerated() {
            let snap = buildPatternSnapshot(for: p, index: i, bindRuntime: false, freezeAware: false)
            var longest = 0.0, content = false
            for (k, t) in snap.tracks.enumerated() where !t.isMuted {
                let td = p.tracks[k]
                switch td.lane.kind {
                case .step: if td.lane.steps.contains(where: \.isActive) { content = true }
                case .midi: if !td.lane.regions.isEmpty { content = true }
                case .cc: if !td.lane.ccIsMuted, td.lane.stepCount > 0, !td.lane.ccValues.isEmpty { content = true }   // reine CC-Patterns (10b-01)
                }
                if case let .midi(_, loop) = t.lane.payload { longest = max(longest, Double(loop)) }
                else { longest = max(longest, t.lane.cyclePulses()) }
            }
            guard content else { continue }
            let ppb = Double(p.timeSignature.pulsesPerBar)
            let bars = max(1, min(LogicExport.maxFreeBars, Int((longest / ppb).rounded(.up))))
            out.append((i, bars * p.timeSignature.pulsesPerBar))
        }
        return out
    }

    func renderForLogic() -> LogicExport { logicRenderJob()() }

    /// Tempo eines Abschnitts im Export (Etappe 8a): das geschriebene Szenentempo, sobald Szenentempi freigeschaltet
    /// sind, unabhängig von der Clock-Quelle (der Export beschreibt das Stück, nicht den Master); 0 = Projekttempo.
    func exportTempo(_ scene: Int) -> Double {
        sceneTemposEnabled ? song.tempo(at: scene) : 0
    }

    /// Main erfasst die Snapshots, das Ausrechnen läuft wo der Aufrufer will (DAWproject im Hintergrund, 10a-04).
    /// `focusRow`/`through` (Clip ausrollen): nur diese Zeile, Abschnitte bis einschließlich `through`.
    /// `tail`: stiller Nachlauf in Pulsen hinter dem letzten Abschnitt, damit verspätete Anschläge nicht am Ende verfallen
    /// (Ausrollen, Codex 95-2).
    func logicRenderJob(focusRow: UUID? = nil, through: Int? = nil, tail: Int = 0) -> () -> LogicExport {
        if let model = arrangementModel, let job = arrangementRenderJob(model, focusRow: focusRow, through: through, tail: tail) {
            return job
        }
        // Arrangement (v1.20.200, R9x-01): je Abschnitt die klingenden Zeilen aus ihrer Quelle mit Clip-Phase, wie der
        // Song-Planer sie dem Tick übergibt.
        // Export immer der Song, wenn es Abschnitte gibt — unabhängig vom Fokus (Entscheidung Stephan, Plan A3).
        if !song.scenes.isEmpty {
            let layout = arrangementLayout()
            var parts: [LogicExport.Part] = []
            for (i, sec) in layout.sections.enumerated() {
                if let through, i > through { break }
                guard let (comp, base) = compositePattern(i, layout: layout) else {
                    parts.append(.init(snapshot: nil, pulses: sec.pulses, bpm: exportTempo(sec.scene))); continue
                }
                // Je Spur (R1c, Codex 91-7): eine Zeile kann im Abschnitt mehrere Quellen spielen.
                let leads = Dictionary(layout.cells[i].map { ($0.trackID, $0.lead) }, uniquingKeysWith: { a, _ in a })
                let cuts = Set(layout.cells[i].filter(\.cut).map(\.trackID))
                // Bereiche je Spur (L3b), wie der Tick sie spielt.
                var spans: [UUID: [SectionWindow.Span]] = [:]
                for c in layout.cells[i] where spans[c.trackID] == nil {
                    spans[c.trackID] = c.spans.map { SectionWindow.Span(from: $0.range.lowerBound, to: $0.range.upperBound, lead: $0.lead) }
                }
                let trackSpans: [[SectionWindow.Span]] = comp.tracks.map { spans[$0.id] ?? [] }
                let trackLeads: [Int] = comp.tracks.map { leads[$0.id] ?? 0 }
                let trackCuts: [Bool] = comp.tracks.map { cuts.contains($0.id) }
                parts.append(.init(snapshot: buildPatternSnapshot(for: comp, index: base, bindRuntime: false, freezeAware: false,
                                                                  rasters: sectionRasters(i, layout: layout)),
                                   names: comp.tracks.map(\.name), rows: comp.tracks.map(\.row),
                                   leads: trackLeads, trackIDs: comp.tracks.map(\.id),
                                   rasters: comp.tracks.map { t in
                                       layout.cells[i].first { $0.trackID == t.id }.map { cellRaster(i, $0, layout: layout) }
                                           ?? sec.meter },
                                   spans: trackSpans, cuts: trackCuts,
                                   pulses: sec.pulses, name: patterns[base].name, bpm: exportTempo(sec.scene)))
            }
            if tail > 0, let last = parts.last {
                parts.append(.init(snapshot: nil, pulses: tail, bpm: last.bpm))
            }
            let bpm = projectBPM, swing = swing
            // Lineare MIDI-Spuren (Etappe 5): nur mit Song, wie im Tick.
            let linear: [LogicExport.LinearPart] = focusRow != nil ? [] : zip(linearMIDI.tracks, linearMIDISnapshots(freezeAware: false)).map { t, s in
                .init(name: t.name, row: t.row, route: s.route, channel: s.midiChannel, events: s.events,
                      muted: s.isMuted, solo: s.isSolo)
            }
            return { LogicExport.render(parts: parts, bpm: bpm, swing: swing, linear: linear, focusRow: focusRow) }   // Solo-Menge: R11b-04
        }
        var snaps: [Int: PatternSnapshot] = [:], names: [Int: [String]] = [:], rows: [Int: [UUID]] = [:]
        var pnames: [Int: String] = [:]
        for (i, p) in patterns.enumerated() {
            snaps[i] = buildPatternSnapshot(for: p, index: i, bindRuntime: false, freezeAware: false)
            names[i] = p.tracks.map(\.name)
            rows[i] = p.tracks.map(\.row)
            pnames[i] = p.name
        }
        let order = logicExportOrder(), bpm = projectBPM, swing = swing
        return { LogicExport.render(patterns: snaps, names: names, rows: rows, patternNames: pnames,
                                    order: order, bpm: bpm, swing: swing) }
    }

    /// Ende des Arrangementexports ohne Aufnahme- und EXT-Reserve; nil = weder Clips noch linearer Inhalt (freier
    /// Pattern-Export). Eine Entscheidung für Noten und Hüllkurven (Codex 131).
    func arrangementExportEnd(_ model: ArrangementModel) -> Double? {
        var t = timelineInputs(); t.recordOpen = false
        let end = contentEnd(t, song, candidate: model, internalTempo: true)
        return !model.clips.isEmpty || end > 0 ? end : nil
    }

    /// Export eines Arrangements (Z2a-4, Codex 118 §.403): genau ein Durchgang [0, Ende) aus einer auf Main eingefrorenen
    /// Fassung — unabhängig von Fokus, Schleife, Cycle, Taktgeber, offener Aufnahme und Abspielposition. Ein Teil je
    /// Strecke (auch still), Weiterlauf und Raster aus dem Plan, Marker/Taktarten/Tempi als eigene Listen. nil: weder Clips
    /// noch linearer Inhalt — dann der freie Pattern-Export.
    func arrangementRenderJob(_ model: ArrangementModel, focusRow: UUID? = nil, through: Int? = nil,
                              tail: Int = 0) -> (() -> LogicExport)? {
        guard let end = arrangementExportEnd(model) else { return nil }
        let (exportSong, planOrNil) = arrangementPlayback(model, contentEnd: end)
        guard let plan = planOrNil else { return nil }
        let layout = plan.layout(patterns: patterns)
        let tpp = Int(LogicExport.tpp)
        // Tempo je Strecke: geschriebener Punkt am Streckenanfang, sonst weiter das vorige; ab 0 das Projekttempo.
        var tempo = projectBPM
        var tempos: [LogicExport.Tempo] = []
        var parts: [LogicExport.Part] = []
        for (i, iv) in plan.intervals.enumerated() {
            if let b = model.tempi.first(where: { $0.pulse == iv.start })?.bpm { tempo = b }
            if tempos.last?.bpm != tempo { tempos.append(.init(tick: iv.start * tpp, bpm: tempo)) }
            if let through, i > through { continue }
            let pulses = iv.end - iv.start
            guard layout.sections.indices.contains(i),
                  let (comp, base) = compositePattern(i, layout: layout, song: exportSong) else {
                parts.append(.init(snapshot: nil, pulses: pulses, bpm: tempo)); continue
            }
            let cells = layout.cells[i]
            let leads = Dictionary(cells.map { ($0.trackID, $0.lead) }, uniquingKeysWith: { a, _ in a })
            let cuts = Set(cells.filter(\.cut).map(\.trackID))
            var spans: [UUID: [SectionWindow.Span]] = [:]
            for c in cells where spans[c.trackID] == nil {
                spans[c.trackID] = c.spans.map { SectionWindow.Span(from: $0.range.lowerBound, to: $0.range.upperBound, lead: $0.lead) }
            }
            let planCells = plan.plan.segments.indices.contains(i) ? plan.plan.segments[i].cells : []
            let cont = Dictionary(planCells.map { ($0.trackID, $0.continues) }, uniquingKeysWith: { a, _ in a })
            parts.append(.init(snapshot: buildPatternSnapshot(for: comp, index: base, bindRuntime: false, freezeAware: false,
                                                              rasters: sectionRasters(i, layout: layout, song: exportSong)),
                               names: comp.tracks.map(\.name), rows: comp.tracks.map(\.row),
                               leads: comp.tracks.map { leads[$0.id] ?? 0 }, trackIDs: comp.tracks.map(\.id),
                               rasters: comp.tracks.map { tr in
                                   cells.first { $0.trackID == tr.id }.map { cellRaster(i, $0, layout: layout, song: exportSong) }
                                       ?? iv.meter },
                               spans: comp.tracks.map { spans[$0.id] ?? [] },
                               cuts: comp.tracks.map { cuts.contains($0.id) },
                               pulses: pulses, name: patterns[base].name, bpm: tempo,
                               continues: comp.tracks.map { cont[$0.id] ?? false }))
        }
        if tail > 0 { parts.append(.init(snapshot: nil, pulses: tail, bpm: tempo)) }
        // Taktarten ab 0 samt Wechseln, Marker aus dem Modell im Exportbereich (gleichzeitige stabil in Modellfolge).
        let endPulse = parts.reduce(0) { $0 + $1.pulses }
        var meters: [LogicExport.MeterChange] = []
        for iv in plan.intervals where iv.start < endPulse && meters.last?.meter != iv.meter {
            meters.append(.init(tick: iv.start * tpp, meter: iv.meter))
        }
        let markers: [LogicExport.Marker] = model.markers.enumerated()
            .compactMap { k, m in model.pulse(ofBar: m.bar).flatMap { $0 < endPulse ? (k, $0, m.name) : nil } }   // [0, Ende)
            .sorted { ($0.1, $0.0) < ($1.1, $1.0) }
            .map { .init(tick: $0.1 * tpp, name: $0.2) }
        let timeline = LogicExport.Timeline(markers: markers, meters: meters,
                                            tempos: tempos.isEmpty ? [.init(tick: 0, bpm: projectBPM)] : tempos)
        let bpm = projectBPM, swing = swing
        let linear: [LogicExport.LinearPart] = focusRow != nil ? [] : zip(linearMIDI.tracks, linearMIDISnapshots(freezeAware: false)).map { t, s in
            .init(name: t.name, row: t.row, route: s.route, channel: s.midiChannel, events: s.events,
                  muted: s.isMuted, solo: s.isSolo)
        }
        return { LogicExport.render(parts: parts, bpm: bpm, swing: swing, linear: linear, focusRow: focusRow, timeline: timeline) }
    }

    /// Schreibt den Export in einen neuen Ordner unter `parent`.
    func exportForLogic(into parent: URL, name: String) throws -> LogicExportResult {
        rack.captureStates()
        let fm = FileManager.default
        var folder = parent.appendingPathComponent(LogicExport.safe(name + " – Logic"), isDirectory: true)
        var n = 2
        while fm.fileExists(atPath: folder.path) {
            folder = parent.appendingPathComponent(LogicExport.safe("\(name) – Logic \(n)"), isDirectory: true); n += 1
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let export = renderForLogic()
        try export.midiFile().write(to: folder.appendingPathComponent(LogicExport.safe(name) + ".mid"))

        let s = strings
        var lines: [String] = [s.logicExportOverviewTitle(name), "", s.logicExportTempo(export.bpm, swing)]
        if export.tempos.count > 1 {
            // Takt je Wechsel aus dem Zeitstrahl (die Tempokarte des Exports liegt auf Abschnittsanfängen).
            let layout = arrangementLayout()
            let changes = export.tempos.dropFirst().map { t -> (bar: Int, bpm: Double) in
                let pulse = t.tick / Int(LogicExport.tpp)
                if let a = arrangementModel { return ((a.bar(atBarStartPulse: pulse) ?? 0) + 1, t.bpm) }
                return ((layout.sections.first { $0.startPulse == pulse }?.startBar ?? 0) + 1, t.bpm)
            }
            lines.append(s.logicExportTempoChanges(changes))
        }
        lines.append("")
        var presets = 0
        let presetDir = folder.appendingPathComponent("Presets", isDirectory: true)
        for (ci, ch) in rack.channels.enumerated() {
            let prefix = String(format: "%02d %@", ci + 1, LogicExport.safe(ch.name))
            lines.append(String(format: "%02d  %@", ci + 1, ch.name))
            if let inst = ch.instrument {
                var file = ""
                if let d = LogicExport.aupreset(inst.state) {
                    try fm.createDirectory(at: presetDir, withIntermediateDirectories: true)
                    file = "\(prefix) – \(LogicExport.safe(inst.name)).aupreset"
                    try d.write(to: presetDir.appendingPathComponent(file)); presets += 1
                }
                lines.append("    \(s.logicExportInstrument): \(inst.name)" + (file.isEmpty ? "" : "  → Presets/\(file)"))
            }
            for (ei, fx) in ch.effects.enumerated() {
                var file = ""
                if let d = LogicExport.aupreset(fx.state) {
                    try fm.createDirectory(at: presetDir, withIntermediateDirectories: true)
                    file = "\(prefix) – FX\(ei + 1) \(LogicExport.safe(fx.name)).aupreset"
                    try d.write(to: presetDir.appendingPathComponent(file)); presets += 1
                }
                lines.append("    \(s.logicExportEffect(ei + 1)): \(fx.name)" + (fx.bypassed ? " (\(s.logicExportBypassed))" : "")
                             + (file.isEmpty ? "" : "  → Presets/\(file)"))
            }
            let db = ch.volume > 0 ? 20 * log10(Double(ch.volume)) : -96
            lines.append("    " + s.logicExportMix(db, Double(ch.pan)) + (ch.isMuted ? " · \(s.logicExportMuted)" : ""))
            // Busse und Sends (v1.20.158): in Logic ein Aux mit Bus-Eingang, die Sends darauf.
            if ch.source.isBus { lines.append("    " + s.logicExportBus) }
            if let id = ch.out, let bus = rack.channel(id) { lines.append("    " + s.channelOutput + " → " + bus.name) }
            for snd in ch.sends {
                let sdb = snd.level > 0 ? 20 * log10(Double(snd.level)) : -96
                lines.append("    " + s.logicExportSend(rack.channel(snd.bus)?.name ?? "?", sdb, pre: snd.pre))
            }
            // Spuren und CC-Ziele dieses Kanals (über alle Patterns, je Zeile einmal).
            var seen: Set<UUID> = []
            for p in patterns {
                for t in p.tracks where !seen.contains(t.row) {
                    guard case .instrument(let id) = t.output, id == ch.id else { continue }
                    seen.insert(t.row)
                    if t.lane.kind == .cc {
                        let target = t.lane.ccParameter.map { "\(rack.parameterSource(of: $0, in: ch.id)?.name ?? "?") · \($0.name)" }
                        lines.append("    " + s.logicExportCCLane(t.name, t.lane.ccNumber, target))
                    } else {
                        lines.append("    " + s.logicExportTrack(t.name))
                    }
                }
            }
            lines.append("")
        }
        var loops = 0
        if let files = rack.loopFiles(), !files.isEmpty {
            let dir = folder.appendingPathComponent("Loops", isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            var used = Set<String>()
            for f in files {
                let ch = rack.channel(f.channel)?.name ?? "Loop"
                // Eindeutiger Dateiname (R29-06): gleiche oder gleich bereinigte Namen bekommen eine Nummer.
                let file = LogicExport.uniqueName(LogicExport.safe(ch), ext: "caf", used: &used)
                try f.audio.write(to: dir.appendingPathComponent(file)); loops += 1
                lines.append(s.logicExportLoop(ch, f.bars, f.recordedBPM, meter: f.meter) + " — Loops/\(file)")
            }
            lines.append("")
        }
        lines.append(s.logicExportHowTo)
        try (lines.joined(separator: "\n") + "\n").write(to: folder.appendingPathComponent(s.logicExportOverviewFile),
                                                         atomically: true, encoding: .utf8)
        return LogicExportResult(folder: folder, tracks: export.lanes.count, presets: presets, loops: loops)
    }

    /// Menü: Ordner wählen, exportieren, im Finder zeigen.
    func exportForLogicInteractive() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.prompt = strings.logicExportChoose
        panel.message = strings.logicExportMessage + ccExportNote() + parameterExportNote(logic: true)
        panel.directoryURL = FoFFolders.folder(.logic, german: FoFFolders.german)   // v1.20.157
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        let name = presetEditorState.currentPresetURL?.deletingPathExtension().lastPathComponent ?? "FIRSTofFIFTH"
        do {
            let r = try exportForLogic(into: parent, name: name)
            NSWorkspace.shared.activateFileViewerSelecting([r.folder])
            showTransportHint(strings.logicExportDone(r.tracks, r.presets), beep: false)
        } catch {
            lastErrorMessage = strings.logicExportFailed("\(error.localizedDescription)")
        }
    }

    // MARK: DAWproject (v1.20.217)

    /// Main: Kanäle und Snapshots erfassen; zurück kommt die Arbeit, die ohne Main läuft (10a-04): Noten ausrechnen,
    /// Spuren zusammenstellen. Je Instrumentenkanal eine Spur mit Geräten und Mischung (10a-08: nur Instrumentkanäle),
    /// Zeilen auf externes MIDI je Ausgang eine Spur; Zeilen auf andere Kanäle (Loop-Slices, Aux) fallen weg.
    func dawProjectJob(title: String) -> () -> DAWProjectExport {
        rack.captureStates()
        let render = logicRenderJob()
        var tracks: [DAWProjectExport.TrackOut] = []
        var routeTrack: [Int: Int] = [:]
        let outputs = Set(rack.channels.filter { $0.source.isInstrument }.compactMap(\.out))
        let foreignSolo = rack.channels.contains { c in
            guard c.isSoloed else { return false }
            if case .instrument = c.source { return false }
            return true
        }
        for ch in rack.channels {
            guard ch.source.isInstrument || outputs.contains(ch.id) else { continue }
            var t = DAWProjectExport.TrackOut(name: ch.name)
            t.busID = ch.source.isBus ? ch.id : nil
            t.outputBus = ch.out
            if let inst = ch.instrument { t.devices.append(.init(name: inst.name, ref: inst, role: "instrument")) }
            for fx in ch.effects { t.devices.append(.init(name: fx.name, ref: fx, role: "audioFX")) }
            // Hörbarkeit wie im Rack (10b-04): Solo auf einem nicht exportierten Kanal (Bus, lineare Spur) wirkt als Stumm.
            t.volume = Double(ch.volume); t.pan = Double(ch.pan)
            t.envelopes = dawEnvelopes(ch)
            t.muted = !rack.isAudible(ch)
            t.solo = ch.isSoloed && !foreignSolo
            let r = rack.route(for: ch.id)
            if r >= 0 { routeTrack[r] = tracks.count }
            tracks.append(t)
        }
        let master = Double(rack.masterVolume)
        let fallback = patterns.indices.contains(currentPatternIndex) ? patterns[currentPatternIndex].timeSignature : .common
        let bpm = projectBPM, version = VintageTheme.appVersion
        return {
            let export = render()
            var tracks = tracks
            for lane in export.lanes {
                // Plug-in-Parameter als Ziel: kein MIDI-Controller (10a-03), bleibt im ersten Schritt weg.
                let controls = lane.parameterBound ? [] : lane.controls
                if lane.route >= 0 {
                    guard let k = routeTrack[lane.route] else { continue }
                    tracks[k].notes += lane.notes; tracks[k].controls += controls
                } else if !lane.notes.isEmpty || !controls.isEmpty {
                    var t = DAWProjectExport.TrackOut(name: lane.name)
                    t.notes = lane.notes; t.controls = controls
                    tracks.append(t)
                }
            }
            return DAWProjectExport(title: title, appVersion: version, bpm: bpm, meter: fallback, masterVolume: master,
                                    sections: export.sections, endTick: export.endTick, tracks: tracks,
                                    tempos: export.tempos, markers: export.markers, meterChanges: export.meterChanges)
        }
    }

    func dawProject(title: String) -> DAWProjectExport { dawProjectJob(title: title)() }

    static let dawExportQueue = DispatchQueue(label: "FoF.dawExport", qos: .userInitiated)

    /// Menü: Datei wählen, im Hintergrund exportieren, im Finder zeigen.
    /// Hinweis vor dem Export (Codex 107-6): Kanäle mit MIDI-CC-Kurven, die der Export noch nicht übernimmt.
    private func parameterExportNote(logic: Bool) -> String {
        let names = rack.channels.filter { ch in
            ch.automation.contains { lane in
                lane.target.isParameter && lane.enabled && !lane.points.isEmpty
                    && (logic || rack.paramAutomationStates[ch.id]?[lane.target.key] != .active)
            }
        }.map(\.name)
        return names.isEmpty ? "" : "\n" + strings.paramExportMissing + names.joined(separator: ", ")
    }

    func ccExportNote() -> String {
        let names = rack.channels.filter { $0.automation.contains { $0.target.isCC && $0.enabled && !$0.points.isEmpty } }
            .map(\.name)
        return names.isEmpty ? "" : "\n" + strings.ccAutomationExportMissing + names.joined(separator: ", ")
    }

    func exportDAWprojectInteractive() {
        let name = presetEditorState.currentPresetURL?.deletingPathExtension().lastPathComponent ?? "FIRSTofFIFTH"
        let panel = NSSavePanel()
        panel.nameFieldStringValue = LogicExport.safe(name) + ".dawproject"
        panel.message = strings.dawExportMessage + ccExportNote() + parameterExportNote(logic: false)
        panel.directoryURL = FoFFolders.folder(.logic, german: FoFFolders.german)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let job = dawProjectJob(title: name)
        let s = strings
        showTransportHint(s.dawExportRunning, beep: false)
        // Ein Export nach dem anderen in Bestätigungsreihenfolge (10b-02): der zuletzt bestätigte schreibt zuletzt.
        Self.dawExportQueue.async {
            let result: Result<Int, Error> = Result { let p = job(); try p.write(to: url); return p.tracks.count }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                switch result {
                case .success(let n):
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                    self.showTransportHint(s.dawExportDone(n), beep: false)
                case .failure(let error):
                    self.lastErrorMessage = s.logicExportFailed("\(error.localizedDescription)")
                }
            }
        }
    }
}

// MARK: - Hüllkurven im DAWproject (v1.20.255)

extension SequencerEngine {
    /// Eingeschaltete Hüllkurven eines Instrumentenkanals für den Export: Lautstärke, Panorama und Plug-in-Regler
    /// (Gerät über Instrument bzw. Position in der Effektkette). Sends fehlen mit den Bussen; ein Regler eines nicht
    /// zuordenbaren Effekts fällt weg.
    /// Nur mit aktivem Song: die Hüllkurven liegen auf der Song-Achse, ohne Song folgt der Notenexport einer anderen
    /// Abfolge (R30). Je Gerät und Adresse eine Kurve (die erste eingeschaltete gewinnt), nicht für Regler, die eine
    /// CC-Spur schreibt, und nur für das Instrument, an dessen Komponente die Kurve gebunden ist (R30-06).
    func dawEnvelopes(_ ch: InstrumentChannelData) -> [DAWProjectExport.Envelope] {
        // Wie der Export (Plan A3); im Arrangement auch ohne Pattern-Clip (Z2a-4).
        guard !songState.song.scenes.isEmpty || arrangementModel.flatMap(arrangementExportEnd) != nil else { return [] }
        let pulsesPerBeat = Double(MIDITime.pulsesPerQuarter)
        let blocked = ccParameterTargets()
        var seen = Set<String>()
        var out: [DAWProjectExport.Envelope] = []
        for lane in ch.automation where lane.enabled && !lane.points.isEmpty {
            let target: DAWProjectExport.Envelope.Target
            var rest: Double? = nil
            switch lane.target {
            case .volume: target = .volume
            case .pan: target = .pan
            case .send, .midiCC: continue     // MIDI-CC: Export folgt mit der Wiedergabe (B3)
            case .parameter(let ref):
                guard rack.paramAutomationStates[ch.id]?[lane.target.key] == .active else { continue }
                let device: Int
                if ref.effect == nil && ref.effectInstance == nil {
                    guard let inst = ch.instrument, ref.component == nil || ref.component == inst.componentKey else { continue }
                    device = 0
                } else {
                    guard let i = rack.parameterSource(of: ref, in: ch.id)?.effectIndex, ch.effects.indices.contains(i),
                          ref.component == nil || ref.component == ch.effects[i].componentKey else { continue }
                    device = i + (ch.instrument != nil ? 1 : 0)
                }
                if let t = rack.resolveParameter(ref, in: ch.id), blocked.contains(InstrumentRack.paramConflictKey(ch.id, t)) {
                    continue
                }
                guard seen.insert("\(device)-\(ref.address)").inserted else { continue }
                target = .parameter(device: device, address: ref.address, name: ref.name)
                rest = rack.parameterValue(ref, in: ch.id) ?? lane.hand
            }
            out.append(DAWProjectExport.Envelope(
                target: target,
                points: lane.points.map { (beat: $0.pulse / pulsesPerBeat, value: $0.value, hold: $0.curve == .hold) },
                rest: rest))
        }
        return out
    }
}
