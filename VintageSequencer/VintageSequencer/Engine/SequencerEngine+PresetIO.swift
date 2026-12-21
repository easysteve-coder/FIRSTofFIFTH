import Foundation
import Combine
import AppKit
import UniformTypeIdentifiers

/// Beleg des vollständigen Dokumenttauschs (Codex 125-9): nur dieser Dateiteil kann ihn erzeugen.
struct DocumentReplaceToken { fileprivate init() {} }

// MARK: - Preset I/O

extension SequencerEngine {

    // MARK: - Error Feedback

    /// Sets lastErrorMessage and shows a modal NSAlert (B3).
    /// Only for Preset I/O — always runs on the Main Thread.
    /// Strings in der aktuell gewählten Sprache (Nicht-View-Code).
    var strings: Str { Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en") }

    func showError(_ message: String) {
        lastErrorMessage = message
        let alert = NSAlert()
        alert.alertStyle      = .warning
        alert.messageText     = strings.errorTitle
        alert.informativeText = message
        alert.addButton(withTitle: strings.ok)
        alert.runModal()
    }

    // MARK: - Recent Files

    func loadRecentFiles() {
        recentFiles = presetManager.loadBookmarks()
    }

    private func addToRecent(_ url: URL) {
        presetManager.addToBookmarks(url)
        recentFiles = presetManager.loadBookmarks()   // rebuild UI list
    }

    func clearRecentFiles() {
        presetManager.clearBookmarks()
        recentFiles = []
    }

    /// Projekt aus dem Finder öffnen (Doppelklick auf `.fof`, v1.20.20): bei ungesicherten
    /// Änderungen fragen wie ⌘O, dann laden.
    func openProject(at url: URL) {
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        confirmDiscardOrSave(message: s.unsavedMessage) { [weak self] in self?.loadPreset(from: url) }
    }

    /// DAWproject importieren (v1.20.235): Datei wählen, bei ungesicherten Änderungen fragen, im Hintergrund lesen und
    /// prüfen, dann über den gewöhnlichen Ladeweg als neues, ungesichertes Projekt übernehmen.
    func importDAWprojectInteractive() {
        let s = strings
        let panel = NSOpenPanel()
        panel.message = s.dawImportMessage
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedFileTypes = ["dawproject"]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Erst lesen und prüfen (Hintergrund, auch das Kodieren), dann — mit dem dann aktuellen Stand — nach dem
        // Speichern fragen und sofort übernehmen (Codex R16-01). Nur der zuletzt begonnene Import zählt.
        dawImportTicket &+= 1
        let ticket = dawImportTicket
        showTransportHint(s.dawImportRunning, beep: false)
        DispatchQueue.global(qos: .userInitiated).async {
            let accessing = url.startAccessingSecurityScopedResource()
            let result = DAWProjectImport.read(url: url)
            if accessing { url.stopAccessingSecurityScopedResource() }
            let encoded = result.map { r in (r, try? JSONEncoder().encode(r.file)) }
            DispatchQueue.main.async { [weak self] in
                guard let self, ticket == self.dawImportTicket else { return }
                let name = url.deletingPathExtension().lastPathComponent
                if case .success = encoded {
                    self.confirmDiscardOrSave(message: s.unsavedMessage) { [weak self] in
                        guard let self, ticket == self.dawImportTicket else { return }
                        self.finishDAWImport(encoded, name: name)
                    }
                } else {
                    self.finishDAWImport(encoded, name: name)
                }
            }
        }
    }

    /// Übernahme auf Main: ein Ladevorgang wie beim Öffnen einer Datei; danach ungesichert, ohne Dateipfad.
    func finishDAWImport(_ result: Result<(DAWProjectImport.Result, Data?), DAWProjectImport.ProblemError>, name: String) {
        let s = strings
        switch result {
        case .failure(let e):
            showError(s.dawImportProblem(e.problem))
        case .success(let (r, data)):
            guard let data else { showError(s.errPresetEncode); return }
            guard loadData(data) else { showError(lastErrorMessage ?? s.errTransportBusy); return }
            currentPresetURL = nil
            hasUnsavedChanges = true
            showTransportHint(s.dawImportDone(name, r.tracks, r.notes), beep: false)
            if !r.skipped.isEmpty { showError(s.dawImportSkipped(Set(r.skipped))) }
        }
    }

    /// Loads a preset directly from a URL (used by "Open Recent").
    func loadPreset(from url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            if loadData(data) {
                currentPresetURL = url
                addToRecent(url)
                if let w = loadWarning { showError(w) }
            } else if let msg = lastErrorMessage {
                showError(msg)
            }
        } catch {
            showError(strings.errPresetOpen(error.localizedDescription))
        }
    }

    // MARK: - Preset Data

    /// Synchrone Variante (Tests, Messungen): kodiert fehlendes Material auf dem Aufrufer.
    /// Die Bedienung speichert über `saveDataAsync`.
    func saveData() -> Data? {
        // Klangzustand der geladenen Plug-ins zurücklesen, bevor das Rack gespeichert wird.
        rack.captureStates()
        guard let loops = rack.loopFiles() else {
            lastErrorMessage = strings.errLoopEncode
            return nil
        }
        let toSave = patterns
        guard let data = presetManager.encode(bpm: projectBPM, swing: swing, patterns: toSave,
                                              instruments: rack.channels,
                                              masterVolume: rack.masterVolume,
                                              song: songForSaving,
                                              audioLoops: loops, timeSignature: timeSignature,
                                              switchOnBar: switchOnBar,
                                              showsArrangement: workspaceState.showsArrangement, layout: workspaceState.layout.rawValue, linearMIDI: linearMIDI.tracks,
                                              automationOpen: automationOpenForSaving, arrangement: arrangementModel,
                                              looperPedal: controllers.projectPedal) else {
            lastErrorMessage = strings.errPresetEncode
            return nil
        }
        return data
    }

    /// Speichern ohne Kodieren auf Main (v1.16.1, Codex V16-2). Main hält Modell, Rack und
    /// Loop-Speicher (je Version unveränderlich) im Moment des Aufrufs fest; fehlt für einen
    /// Loop der vorkodierte Stand, wird er im Hintergrund kodiert und dort mit dem schon
    /// kodierten Rest zusammengesetzt. `done` läuft auf Main; nil = Fehler
    /// (`lastErrorMessage` gesetzt). Ohne fehlende Kodierung bleibt alles synchron.
    func saveDataAsync(_ done: @escaping (Data?) -> Void) {
        let toSave = patterns
        rack.captureStates()
        let jobs = rack.loopSaveJobs()
        var ready: [AudioLoopFile] = []
        var pending: [(index: Int, id: UUID, storage: AudioLoopStorage, version: Int)] = []
        var order: [UUID] = []
        for (id, job) in jobs {
            switch job {
            case .file(let f): ready.append(f); order.append(id)
            case .encode(let st, let v): pending.append((order.count, id, st, v)); order.append(id)
            case .none: continue
            }
        }
        guard !pending.isEmpty else {
            let data = presetManager.encode(bpm: projectBPM, swing: swing, patterns: toSave,
                                            instruments: rack.channels, masterVolume: rack.masterVolume,
                                            song: songForSaving, audioLoops: ready, timeSignature: timeSignature,
                                            switchOnBar: switchOnBar,
                                              showsArrangement: workspaceState.showsArrangement, layout: workspaceState.layout.rawValue, linearMIDI: linearMIDI.tracks,
                                              automationOpen: automationOpenForSaving, arrangement: arrangementModel,
                                              looperPedal: controllers.projectPedal)
            if data == nil { lastErrorMessage = strings.errPresetEncode }
            done(data); return
        }
        // Modellstand jetzt (Main) — ohne Loops; die kommen im Hintergrund dazu.
        guard let base = presetManager.encode(bpm: projectBPM, swing: swing, patterns: toSave,
                                              instruments: rack.channels, masterVolume: rack.masterVolume,
                                              song: songForSaving, audioLoops: [], timeSignature: timeSignature,
                                              switchOnBar: switchOnBar,
                                              showsArrangement: workspaceState.showsArrangement, layout: workspaceState.layout.rawValue, linearMIDI: linearMIDI.tracks,
                                              automationOpen: automationOpenForSaving, arrangement: arrangementModel,
                                              looperPedal: controllers.projectPedal) else {
            lastErrorMessage = strings.errPresetEncode
            done(nil); return
        }
        let readyByID = Dictionary(ready.map { ($0.channel, $0) }, uniquingKeysWith: { a, _ in a })
        let document = documentEpoch
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var encodedNow: [(UUID, AudioLoopStorage, Int, AudioLoopFile)] = []
            var failed = false
            for p in pending {
                guard let f = AudioLoopAssets.encodeForSave(p.storage, channel: p.id) else { failed = true; break }
                encodedNow.append((p.id, p.storage, p.version, f))
            }
            let byID = readyByID.merging(encodedNow.map { ($0.0, $0.3) }, uniquingKeysWith: { a, _ in a })
            let files = order.compactMap { byID[$0] }
            let data = failed ? nil : PresetManager.merge(base, audioLoops: files)
            DispatchQueue.main.async {
                guard let self else { return }
                // Anderes Dokument offen (Codex R14-06): weder Loop-Cache noch Fehlertext anfassen;
                // der Speicherauftrag endet über `finishWrite` ohne Folgen.
                guard self.documentEpoch == document else { done(nil); return }
                for e in encodedNow { self.rack.adoptEncodedLoop(e.3, storage: e.1, version: e.2, for: e.0) }
                if data == nil { self.lastErrorMessage = failed ? self.strings.errLoopEncode : self.strings.errPresetEncode }
                done(data)
            }
        }
    }

    /// Verstoß einer Datei gegen den Rack-Vertrag (v1.19.0), sonst nil.
    /// Song mit Zellen in neuer Form (R1d, Codex R1d-5): seit dem Fall der Ladesperre die Eingangsprüfung, die sonst die
    /// Befehle leisten — Quellen auf vorhandene Slots mit einer Spur der Zeile, Regionen im Abschnitt, keine doppelten Zellen,
    /// Audio-Loops nur ganz, ohne Schnitt und in ihrer Taktart, Spurplätze je Abschnitt ungekürzt. Zellen in alter Form
    /// behalten ihren bisherigen Vertrag (begrenzen statt ablehnen).
    static func songRegionViolation(_ song: Song, patterns: [Pattern]) -> ((Str) -> String)? {
        guard song.scenes.contains(where: { $0.rows.contains { !$0.isLegacyShaped } }) else { return nil }
        // Grenzen, die `Song.clamp` beim Projektwechsel erzwingt (Codex 95-3): hier ablehnen statt Regionen still zu kürzen.
        guard song.scenes.count <= Song.maxScenes else { return { $0.errSongRegions(Song.maxScenes + 1) } }
        for (i, sc) in song.scenes.enumerated() {
            let bad: (Str) -> String = { $0.errSongRegions(i + 1) }
            guard SongScene.barRange.contains(sc.bars) else { return bad }
            guard sc.rows.contains(where: { !$0.isLegacyShaped }) else { continue }
            guard Set(sc.rows.map(\.row)).count == sc.rows.count else { return bad }
            guard patterns.indices.contains(sc.pattern) else { return bad }
            let meter = sc.meter ?? patterns[sc.pattern].timeSignature
            for c in sc.rows where !c.isLegacyShaped {
                for r in c.regions {
                    guard patterns.indices.contains(r.pattern), r.from < sc.bars, (r.to ?? sc.bars) <= sc.bars else { return bad }
                    // Ohne Spur der Zeile im Quell-Pattern (Codex 95-1: Spur gelöscht, Regionen bleiben für Undo stehen)
                    // spielt die Region still — wie Layout und Tick sie behandeln, kein Grund zur Ablehnung.
                    guard let t = patterns[r.pattern].tracks.first(where: { $0.row == c.row }) else { continue }
                    if t.isAudioLoop, r.from != 0 || r.to != nil || r.cut || patterns[r.pattern].timeSignature != meter {
                        return bad
                    }
                }
            }
        }
        let layout = ArrangementLayout.build(song: song, patterns: patterns, fallbackPattern: 0)
        for (i, cells) in layout.cells.enumerated() where Set(cells.map(\.trackID)).count > maxTracksPerPattern {
            return { $0.errSongRegions(i + 1) }
        }
        return nil
    }

    static func rackViolation(instruments: [InstrumentChannelData],
                              patterns: [Pattern]) -> ((Str) -> String)? {
        if instruments.count > InstrumentRack.maxChannels {
            let n = instruments.count
            return { $0.errPresetTooManyChannels(n, max: InstrumentRack.maxChannels) }
        }
        let aux = Set(instruments.filter { $0.source.isAux || $0.source.isBus }.map(\.id))   // Bus: v1.20.158
        let linear = Set(instruments.filter { $0.source.isAudioLinear }.map(\.id))           // v1.20.177
        guard !aux.isEmpty || !linear.isEmpty else { return nil }
        for p in patterns {
            for t in p.tracks {
                if let id = t.output.channelID, aux.contains(id) {
                    let name = t.name
                    return { $0.errPresetTrackOnAux(name) }
                }
                if let id = t.output.channelID, linear.contains(id) {
                    let name = t.name
                    return { $0.errPresetTrackOnLinear(name) }
                }
            }
        }
        return nil
    }

    /// Loads a preset from raw JSON data.
    /// Returns true on success, false on decode failure (lastErrorMessage set).
    /// Invalid field values are clamped (B4) — no crash on manipulated presets.
    /// `startPattern`: danach dieser Platz (sonst bleibt der Index, falls gültig).
    /// Vollständig geprüfter Stand einer Datei, noch nichts ersetzt (Codex 118 §.401, 125-4): Laden und Wiederherstellen
    /// prüfen damit vor jedem Nebeneffekt.
    struct PreparedProject {
        var slots: [Pattern]
        var tempo: (bpm: Double, swing: Double)?
        var instruments: [InstrumentChannelData]
        var master: Float
        var song: Song
        var loops: [AudioLoopFile]
        var pedal: LooperPedal?
        var meter: TimeSignature
        var switchOnBar: Bool
        var layout: WorkspaceState.Layout
        var linearMIDI: [TrackData]
        var automationOpen: Set<UUID>
        var arrangement: ArrangementModel?
        /// Verluste der Umwandlung eines Altsongs (nur mit Umschaltung), einmal nach der Übernahme gemeldet.
        var conversion: ArrangementMigrationReport?
        /// Platz, der nach der Übernahme spielt (aufgelöst wie in `replaceProject`, Codex 128-1).
        var startSlot: Int
    }

    /// Datei lesen und prüfen, ohne etwas zu ersetzen. nil = Fehler (`lastErrorMessage` gesetzt).
    func prepareProject(_ data: Data, startPattern: Int? = nil,
                        arrangementMode: Bool = ArrangementSwitch.isOn) -> PreparedProject? {
        let loaded: [Pattern]
        var fileTempo: (bpm: Double, swing: Double)?
        var fileInstruments: [InstrumentChannelData] = []
        var fileMaster: Float = 1
        var fileSong = Song()
        var fileLoops: [AudioLoopFile] = []
        var filePedal: LooperPedal?
        var fileMeter = TimeSignature.common
        var fileSwitchOnBar = false              // ältere Dateien: Ende Spur 1 (E3)
        var fileLayout = WorkspaceState.Layout.pattern   // ältere Dateien: Pattern-Ansicht
        var fileLinearMIDI: [TrackData] = []
        var fileAutomationOpen: Set<UUID> = []
        var fileArrangement: ArrangementModel?
        switch presetManager.decode(data) {
        case .success(.modern(let file)):
            loaded    = file.patterns
            fileTempo = PresetManager.validTempo(bpm: file.bpm, swing: file.swing)
            fileInstruments = (file.instruments ?? []).filter { !$0.source.isAudioLinear }
                + (file.linearChannels ?? []).filter { $0.source.isAudioLinear }
            fileMaster = file.masterVolume ?? 1
            fileSong = file.song ?? Song()
            fileLoops = file.audioLoops ?? []
            filePedal = file.looperPedal
            fileMeter = (file.timeSignature ?? .common).clamped
            fileSwitchOnBar = file.patternSwitch == "bar"
            fileLayout = file.layout.flatMap(WorkspaceState.Layout.init(rawValue:))
                ?? (file.view == WorkspaceState.arrangementKey ? .split : .pattern)
            fileLinearMIDI = file.linearMIDI ?? []
            fileAutomationOpen = Set(file.automationOpen ?? [])
            fileArrangement = file.arrangement
        case .success(.legacy(let legacy)):
            // Legacy format: bpm and swing are not serialized — preserve current values.
            loaded = legacy
        case .failure(let error):
            lastErrorMessage = strings.errPresetLoad(PresetManager.describe(error))
            return nil
        }
        // Die App arbeitet mit 16 Pattern-Slots (A–P; bis v1.13.19 A–D). Eine Datei ohne Pattern
        // ist kein gültiges Preset; fehlende Slots werden mit leeren Patterns aufgefüllt,
        // damit kein Pattern-Index ins Leere zeigt.
        guard !loaded.isEmpty else {
            lastErrorMessage = strings.errPresetLoad(strings.errPresetNoPatterns)
            return nil
        }
        // Rack-Vertrag (v1.19.0): höchstens `maxChannels` Kanäle — vor jeder Änderung abgelehnt
        // statt still gekürzt (Aux belegen Plätze); keine Spur zeigt auf einen Aux.
        if let reason = Self.rackViolation(instruments: fileInstruments, patterns: loaded) {
            lastErrorMessage = strings.errPresetLoad(reason(strings))
            return nil
        }
        var slots = loaded
        let slotNames = Pattern.slotNames
        if slots.count > slotNames.count { slots.removeLast(slots.count - slotNames.count) }
        while slots.count < slotNames.count { slots.append(Pattern(name: slotNames[slots.count])) }
        // Zeilen (v1.18.6): ältere Dateien und aufgefüllte Plätze bekommen sie nach Zeilennummer.
        Pattern.assignMissingRows(slots)
        // Frühere Versionen ließen beim Löschen den Kanal samt Material zurück.
        // Pro verwaistem Kanal eine stumme Zeile, bevorzugt in allen Patterns mit Platz.
        let owners = Set(slots.flatMap(\.tracks).filter(\.isAudioLoop).compactMap(\.instrumentID))
        for c in fileInstruments where c.audioLoop != nil && !owners.contains(c.id) {
            let row = UUID()
            let targets = slots.filter { $0.tracks.count < Self.maxTracksPerPattern }
            guard !targets.isEmpty else { lastErrorMessage = strings.loopRecoveryFull; return nil }
            for p in targets {
                let t = TrackData(name: c.name, midiChannel: 1, row: row, lane: LaneData())
                t.output = .audioLoop(c.id)
                t.isMuted = true
                p.tracks.append(t)
            }
        }
        // Regionen im Song (R1d): vor jeder Änderung prüfen, mit der Taktart, die die Patterns gleich bekommen.
        for p in slots where !p.timeSignatureFromFile { p.timeSignature = fileMeter }
        if let reason = Self.songRegionViolation(fileSong, patterns: slots) {
            lastErrorMessage = strings.errPresetLoad(reason(strings))
            return nil
        }
        // Arrangement der Datei (Z2a-3b, Codex 125): Modell und Spurplätze je Clip ungekürzt — vor jeder Ersetzung, kein
        // Rückfall, keine Kürzung. Das Nahtrecht wirkt erst in der Wiedergabe gegen den Nachlauf (Codex 126).
        if let a = fileArrangement {
            if let reason = arrangementViolation(a, slots: slots, linearMIDI: fileLinearMIDI, channels: fileInstruments,
                                                 projectBPM: fileTempo?.bpm ?? projectBPM) {
                lastErrorMessage = strings.errPresetLoad("arrangement: \(reason)")
                return nil
            }
        }
        // Altsong als Arrangement (Umschaltung, Codex 118 §.401): Länge wie bisher gespielt, Verluste gemeldet; nicht
        // darstellbar → Fehler vor der Ersetzung.
        var conversion: ArrangementMigrationReport?
        let startSlot = startPattern.flatMap { slots.indices.contains($0) ? $0 : nil }
            ?? (slots.indices.contains(currentPatternIndex) ? currentPatternIndex : 0)
        if arrangementMode, fileArrangement == nil {
            do {
                // Ohne Abschnitte spielte bisher die Taktart des Startplatzes (`syncMeter`), nicht die Dateivorgabe.
                let (model, report) = try ArrangementModel.convertLegacy(
                    song: fileSong, patterns: slots, projectMeter: slots[startSlot].timeSignature, projectBPM: fileTempo?.bpm ?? projectBPM,
                    linearMIDI: fileLinearMIDI, channels: fileInstruments)
                if let reason = arrangementViolation(model, slots: slots, linearMIDI: fileLinearMIDI,
                                                     channels: fileInstruments, projectBPM: fileTempo?.bpm ?? projectBPM) {
                    lastErrorMessage = strings.errPresetLoad("arrangement: \(reason)")
                    return nil
                }
                fileArrangement = model
                conversion = report
                fileSong = Song(enabled: fileSong.enabled)
            } catch {
                lastErrorMessage = strings.errPresetLoad("arrangement: \(error)")
                return nil
            }
        }
        return PreparedProject(slots: slots, tempo: fileTempo, instruments: fileInstruments, master: fileMaster,
                               song: fileSong, loops: fileLoops, pedal: filePedal, meter: fileMeter, switchOnBar: fileSwitchOnBar,
                               layout: fileLayout, linearMIDI: fileLinearMIDI, automationOpen: fileAutomationOpen,
                               arrangement: fileArrangement, conversion: conversion, startSlot: startSlot)
    }

    /// Prüfung eines Arrangements aus einer Datei gegen die eingehenden Patterns und linearen Daten; nil = gültig.
    func arrangementViolation(_ a: ArrangementModel, slots: [Pattern], linearMIDI: [TrackData],
                              channels: [InstrumentChannelData], projectBPM: Double) -> String? {
        do { try a.validate(patternCount: slots.count) } catch { return "\(error)" }
        for c in a.clips where slots[c.pattern].tracks.count > Self.maxTracksPerPattern {
            return "pattern \(Pattern.slotNames[c.pattern]) has more tracks than one pass can play"
        }
        return nil
    }

    /// Inhaltsende aus eingehenden Daten (nicht aus dem offenen Rack): MIDI-Regionen und Audio über die Tempokarte des
    /// Arrangements im Projekttempo, ohne EXT- oder Aufnahmereserve (Codex 125-6).
    static func preparedContentEnd(linearMIDI: [TrackData], channels: [InstrumentChannelData],
                                   arrangement a: ArrangementModel, projectBPM: Double) -> Double {
        var end = 0.0
        for t in linearMIDI where t.lane.isLinear {
            for r in t.lane.regions { end = max(end, Double(r.end) / Double(MIDITime.ticksPerPulse)) }
        }
        var pts = a.tempi.map { (pulse: $0.pulse, bpm: $0.bpm) }
        if let f = pts.first, f.pulse > 0 { pts.insert((0, projectBPM), at: 0) }
        let map = pts.isEmpty ? nil : TempoMap(version: 0, tempi: pts)
        for ch in channels {
            guard case .audioLinear(let st) = ch.source else { continue }
            for r in st.regions where r.sampleRate.isFinite && r.sampleRate >= 1 && r.start.isFinite && r.length > 0 {
                let seconds = Double(r.length) / r.sampleRate
                let e = map.map { $0.pulse(atSeconds: $0.seconds(atPulse: r.start) + seconds) }
                    ?? r.start + seconds / TempoMap.secondsPerPulse(bpm: max(1, projectBPM))
                if e.isFinite { end = max(end, e) }
            }
        }
        return end
    }

    /// Loads a preset from raw JSON data.
    /// Returns true on success, false on decode failure (lastErrorMessage set).
    /// Invalid field values are clamped (B4) — no crash on manipulated presets.
    /// `startPattern`: danach dieser Platz (sonst bleibt der Index, falls gültig).
    @discardableResult
    func loadData(_ data: Data, startPattern: Int? = nil, arrangementMode: Bool = ArrangementSwitch.isOn) -> Bool {
        // Grenze der Ersetzung (R9i-03): keine Aufnahme, die nicht ausdrücklich bestätigt ist.
        guard !rack.linear.busyBeyondAccepted else { lastErrorMessage = strings.linearBusyReplace; return false }
        guard !performanceBlocksReplacement() else { return false }   // Mitschrift entscheidet erst beim Stopp (R36-04)
        guard let prepared = prepareProject(data, startPattern: startPattern, arrangementMode: arrangementMode) else { return false }
        return installPreparedProject(prepared)
    }

    /// Einen vorbereiteten Stand einsetzen: erst jetzt anhalten, dann im Besitz des ruhenden Transports alles zusammen.
    func installPreparedProject(_ p: PreparedProject) -> Bool {
        // Unmittelbar vor dem Anhalten (Codex 126): eine seit der Vorbereitung begonnene Mitschrift entscheidet erst.
        guard !performanceBlocksReplacement() else { return false }
        guard !rack.linear.busyBeyondAccepted else { lastErrorMessage = strings.linearBusyReplace; return false }
        stop()
        // Projektwechsel nur unter dem Besitz des ruhenden Transports (Codex R12-05/R13-01):
        // Zwischenstände (Song, Rack, Startpattern) bereiten keine EXT-Sitzung vor; erst der fertige
        // Stand wird vorbereitet. Ist der Transport nicht ruhend zu bekommen (Abschluss wartet noch
        // auf einen Tick, der Master hat im selben Moment neu gestartet), wird der Wechsel
        // abgelehnt — das offene Projekt bleibt unverändert, nichts wird ohne Besitz ersetzt.
        let done = withQuiescentTransport(rearmExternal: true) {
            // Fokus aus dem gespeicherten Modus (Plan A3, Codex A-8): Song an → Arrangement, sonst Editor; der Bereich mit
            // Fokus wird sichtbar.
            let songFocus = p.song.enabled
            workspaceState.layout = songFocus ? (p.layout == .pattern ? .split : p.layout)
                                              : (p.layout == .arrangement ? .split : p.layout)
            workspaceState.setFocusQuietly(songFocus ? .arrangement : .editor)
            workspaceState.automationOpen = []
            pendingFocusSong = nil
            replaceProject(slots: p.slots, tempo: p.tempo, meter: p.meter, switchOnBar: p.switchOnBar,
                           song: p.song, instruments: p.instruments, master: p.master, loops: p.loops, pedal: p.pedal,
                           startPattern: p.startSlot, linearMIDI: p.linearMIDI, arrangement: p.arrangement)
            workspaceState.automationOpen = p.automationOpen
        }
        guard done else {
            lastErrorMessage = strings.errPresetLoad(strings.errTransportBusy)
            return false
        }
        // Einmal je Übernahme (Codex 118 §.401): verlorene Zeilenabweichungen und Bindungen getrennt.
        if let r = p.conversion, !r.rowLosses.isEmpty || !r.bindingLosses.isEmpty {
            showTransportHint(strings.arrangementConversionLosses(rows: Set(r.rowLosses.map(\.scene)).count,
                                                                  bindings: r.bindingLosses.count))
        }
        return true
    }

    private func replaceProject(slots: [Pattern], tempo fileTempo: (bpm: Double, swing: Double)?, meter fileMeter: TimeSignature,
                                switchOnBar fileSwitchOnBar: Bool, song fileSong: Song, instruments fileInstruments: [InstrumentChannelData],
                                master fileMaster: Float, loops fileLoops: [AudioLoopFile], pedal: LooperPedal?, startPattern: Int?,
                                linearMIDI fileLinearMIDI: [TrackData] = [], arrangement: ArrangementModel? = nil) {
        cancelInteractionSession()
        resetProjectPedal()
        // Undo-Einträge und Learn-Ziel gehören zum abgelösten Projekt.
        undoManager?.removeAllActions()
        learnTarget = nil
        if let sp = startPattern, slots.indices.contains(sp) { currentPatternIndex = sp }
        if !slots.indices.contains(currentPatternIndex) { currentPatternIndex = 0 }
        transportState.editedPatternIndex = currentPatternIndex   // neues Projekt: Editor zeigt, was spielt (Plan A1)
        if let t = fileTempo {
            bpm   = t.bpm
            swing = t.swing
        }
        // Taktart je Pattern (v1.18.24, E1): ohne eigenen Schlüssel einmalig die der Datei.
        for p in slots where !p.timeSignatureFromFile { p.timeSignature = fileMeter }
        // B4/R28-02: Werte klemmen, bevor Patterns, Layout oder Snapshot sie sehen (der Decoder
        // klemmt bereits; hier für Tracks, die nicht aus dem Decoder kommen).
        for pattern in slots {
            for track in pattern.tracks { track.clampToValidRanges() }
        }
        patterns = slots
        for t in fileLinearMIDI { t.clampToValidRanges() }
        replaceLinearMIDI(fileLinearMIDI)
        pendingMetersReset()
        replaceSwitchOnBar(fileSwitchOnBar)
        replaceSong(fileSong)
        // Das Rack gehört zum Projekt: Kanäle ersetzen, Plug-ins laden (asynchron).
        let legacy = fileInstruments.filter { $0.audioLoop != nil && $0.looperPedal != nil }
        let assignment = pedal ?? legacy.first?.looperPedal
        var channels = fileInstruments
        for i in channels.indices { channels[i].looperPedal = nil }
        rack.replaceAll(channels, masterVolume: fileMaster)
        bindLegacyEffectTargets()
        let lostLoops = rack.restoreLoops(fileLoops)
        let reset = fileInstruments.filter { $0.out != nil && rack.channel($0.id)?.out == nil }.map(\.name)
        var warnings: [String] = []
        let target = legacy.first?.id ?? currentPattern.tracks.first(where: { $0.isAudioLoop })?.instrumentID
        installProjectPedal(assignment, target: target)
        if legacy.contains(where: { $0.looperPedal != assignment }) { warnings.append(strings.pedalMigration) }
        if lostLoops > 0 { warnings.append(strings.errLoopRestore(lostLoops)) }
        if !reset.isEmpty { warnings.append(strings.outputReset(reset.joined(separator: ", "))) }
        loadWarning = warnings.isEmpty ? nil : warnings.joined(separator: "\n")
        // $patterns fired when patterns was replaced above → rebuildAllTrackSubs.
        hasUnsavedChanges = false
        // Slice G: alle ViewModels verwerfen — die geladenen Tracks sind neue Instanzen
        // (auch bei gleicher UUID, z. B. beim erneuten Öffnen derselben Datei).
        resetVMCache()
        replaceDocumentArrangement(arrangement, DocumentReplaceToken())   // Dateipaar (Z2a-3b); Altdatei: Songmodus
        songState.punch = false
        songState.startBar = 0       // keine Startlage aus dem vorigen Dokument (Codex 123-7)
        documentEpoch &+= 1          // anderes Dokument: offene Speicherrückrufe gelten nicht mehr
        regionSelection.clear()      // Kennungen gehören zum vorigen Dokument (Codex 162-5)
        dropAllFreezes()
        _midiRecorder?.structureDidChange()   // Take des alten Dokuments verwerfen (R28-03)
        syncMeter()
        publishSnapshot()
    }

    /// Speichern unter (⌘⇧S). `done(true)` nur, wenn die Datei tatsächlich geschrieben wurde
    /// (false bei Abbruch des Dialogs, Encode- oder Schreibfehler). Läuft asynchron
    /// (v1.16.1): der Dialog zuerst, dann Kodieren ohne Main-Blockade, dann Schreiben.
    func savePreset(_ done: ((Bool) -> Void)? = nil) {
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        var chosen: URL?
        #if DEBUG
        if let pick = _chooseSaveURL { chosen = pick() } else {
            chosen = presetManager.chooseSaveURL(title: s.saveDialogTitle,
                                                 suggestedName: currentPresetURL?.lastPathComponent ?? s.defaultPreset,
                                                 current: currentPresetURL)
        }
        #else
        chosen = presetManager.chooseSaveURL(title: s.saveDialogTitle,
                                             suggestedName: currentPresetURL?.lastPathComponent ?? s.defaultPreset,
                                             current: currentPresetURL)
        #endif
        guard let url = chosen else { done?(false); return }   // user cancelled
        write(to: url, scoped: false) { [weak self] ok in
            if ok, let self {
                self.currentPresetURL = url
                self.addToRecent(url)
            }
            done?(ok)
        }
    }

    /// Speichern (⌘S) an die aktuelle Datei, ohne Dialog; ohne Datei wie `savePreset`.
    func savePresetInPlace(_ done: ((Bool) -> Void)? = nil) {
        guard let url = currentPresetURL else { savePreset(done); return }
        write(to: url, scoped: true, done)
    }

    /// Ein Speichervorgang zur Zeit; ein weiterer Aufruf währenddessen meldet false.
    private func write(to url: URL, scoped: Bool, _ done: ((Bool) -> Void)?) {
        guard !saveInFlight else { done?(false); return }
        saveInFlight = true
        flushAutomationSessions(keepOpen: true)            // vor dem Stand der Änderungen (R20-01)
        let epoch = presetEditorState.changeEpoch
        let document = documentEpoch
        saveDataAsync { [weak self] encoded in
            #if DEBUG
            if let park = self?._parkSave {
                self?._parkSave = nil
                park { [weak self] in self?.finishWrite(encoded, to: url, scoped: scoped, epoch: epoch, document: document, done) }
                return
            }
            #endif
            guard let self else { done?(false); return }
            self.finishWrite(encoded, to: url, scoped: scoped, epoch: epoch, document: document, done)
        }
    }

    private func finishWrite(_ data: Data?, to url: URL, scoped: Bool, epoch: Int, document: Int, _ done: ((Bool) -> Void)?) {
        saveInFlight = false
        // Inzwischen ein anderes Dokument offen (Codex R12-02/R13-03): nichts schreiben (auch nicht
        // auf dieselbe Datei, die das neue Dokument vielleicht gerade aus ihr geladen hat), keinen
        // Fehler des alten Auftrags zeigen, keine Folgeschritte.
        guard documentEpoch == document else { done?(false); return }
        guard let data else {
            if let m = lastErrorMessage { showError(m) }
            done?(false); return
        }
        let accessing = scoped && url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            // Atomar: ein Abbruch mitten im Schreiben lässt die bisherige Datei intakt.
            try data.write(to: url, options: .atomic)
            // Änderungen während des Kodierens bleiben ungespeichert markiert.
            if presetEditorState.changeEpoch == epoch { hasUnsavedChanges = false }
            done?(true)
        } catch {
            showError(strings.errPresetSave(error.localizedDescription))
            done?(false)
        }
    }

    /// Ungespeicherte Änderungen: fragen, ggf. speichern, dann `proceed` (Main).
    private func confirmDiscardOrSave(message: String, settled: Bool = false, then proceedReplace: @escaping () -> Void) {
        guard !performanceBlocksReplacement() else { return }   // vor der Frage (R36-04)
        guard settleMIDIRecordingForReplacement() else { return }
        flushAutomationSessions(keepOpen: false)           // Automationsdurchgänge zählen für die Frage (R19-05)
        // Bleibt das Dokument (Abbruch, Dateiauswahl abgebrochen, Speichern gescheitert): Schreiben wieder frei (R21-04).
        let doc = documentEpoch
        let unblockIfKept: () -> Void = { [weak self] in
            guard let self, self.documentEpoch == doc else { return }
            self.automationWritingBlocked = false
        }
        // Nach Dialog und Speichern erneut: eine inzwischen begonnene Mitschrift hält den Wechsel an (R36-04).
        let proceed: () -> Void = { [weak self] in
            guard let self, !self.performanceBlocksReplacement() else { unblockIfKept(); return }
            proceedReplace(); unblockIfKept()
        }
        // Laufende Aufnahme der linearen Spuren zuerst abschließen: ihre Takes gehören in dieses Projekt und
        // zählen für die Frage nach dem Speichern (R9e-06).
        if !settled, rack.linear.isRecording {
            // Der Auftrag gilt für das Dokument, in dem er begann — auch über die Wartezeit (R9j-03).
            let document = documentEpoch
            rack.linear.settle { [weak self] ok in
                guard let self, self.documentEpoch == document else { return }
                guard ok || self.confirmUnsettledRecording() else { unblockIfKept(); return }
                self.confirmDiscardOrSave(message: message, settled: true, then: proceedReplace)
            }
            return
        }
        guard hasUnsavedChanges else { proceed(); return }
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        let alert = NSAlert()
        alert.messageText     = s.unsavedTitle
        alert.informativeText = message
        alert.addButton(withTitle: s.save)
        alert.addButton(withTitle: s.discard)
        alert.addButton(withTitle: s.cancel)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            // Nicht gespeichert (Abbruch/Fehler), anderes Dokument oder während des Kodierens
            // geändert → Projekt behalten (R13-03).
            let document = documentEpoch
            savePresetInPlace { [weak self] ok in
                guard let self, ok, self.documentEpoch == document, !self.hasUnsavedChanges else { unblockIfKept(); return }
                // Während des Speicherns wieder scharfgeschaltet: nicht ersetzen (R9f-02).
                guard !self.rack.linear.busyBeyondAccepted else { self.showTransportHint(self.strings.linearBusyReplace); return }
                proceed()
            }
        case .alertSecondButtonReturn: proceed()   // discard
        default: unblockIfKept(); return           // cancel
        }
    }

    func loadPreset() {
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        confirmDiscardOrSave(message: s.unsavedMessage) { [weak self] in
            guard let self else { return }
            do {
                guard let result = try self.presetManager.runOpenPanel(title: s.loadDialogTitle, current: self.currentPresetURL)
                else { return }   // user cancelled
                if self.loadData(result.data) {
                    self.currentPresetURL = result.url
                    self.addToRecent(result.url)
                    if let w = self.loadWarning { self.showError(w) }
                } else if let msg = self.lastErrorMessage {
                    self.showError(msg)
                }
            } catch {
                self.showError(self.strings.errPresetOpen(error.localizedDescription))
            }
        }
    }

    /// Reset to a default empty project.
    ///
    /// Prompts to save if there are unsaved changes (same flow as loadPreset).
    /// Stops playback, resets patterns to the default slots, clears currentPresetURL.
    func newProject() {
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        confirmDiscardOrSave(message: s.newProjectUnsavedMessage) { [weak self] in
            guard let self else { return }
            if !self.resetToNewProject() { self.showError(self.strings.errTransportBusy) }
        }
    }

    /// Programmstart (Codex 118 §.405): das leere Startdokument ist ein neues Projekt im Modus des Schalters.
    func prepareLaunchDocument() {
        guard ArrangementSwitch.isOn, arrangementModel == nil, currentPresetURL == nil, !hasUnsavedChanges else { return }
        _ = resetToNewProject()
    }

    /// „Neu“ wie Laden nur unter dem Besitz des ruhenden Transports (Codex R14-03); sonst nichts
    /// ersetzt (false). Der vorausgehende Stopp kann den alten Transport schon angehalten haben.
    @discardableResult
    func resetToNewProject() -> Bool {
        guard !rack.linear.busyBeyondAccepted else { lastErrorMessage = strings.linearBusyReplace; return false }
        guard !performanceBlocksReplacement() else { return false }
        stop()
        return withQuiescentTransport(rearmExternal: true) { replaceWithNewProject() }
    }

    private func replaceWithNewProject() {
        resetProjectPedal()
        cancelInteractionSession()
        undoManager?.removeAllActions()
        learnTarget = nil
        bpm      = 120.0
        swing    = 50.0
        patterns = Pattern.defaultSlots(trackCount: 0)   // leer wie Logic (v1.20.473, Stephan)
        replaceTimeSignature(.common)
        replaceSwitchOnBar(true)                 // neue Projekte: nächster Taktstrich (E3)
        workspaceState.layout = .split           // neue Projekte: Arrangement oben, Pattern unten (Plan A2)
        workspaceState.setFocusQuietly(.arrangement)   // passt zu `enabled` des neuen Songs (A3)
        workspaceState.automationOpen = []
        pendingFocusSong = nil
        var freshSong = Song()
        freshSong.enabled = true                 // Fokus im Arrangement: Play spielt den Song (Plan A3)
        replaceSong(freshSong)
        replaceLinearMIDI([])
        rack.replaceAll([])
        currentPatternIndex = 0
        transportState.editedPatternIndex = 0
        currentPresetURL    = nil
        hasUnsavedChanges   = false
        // Neues Dokument im Modus des Schalters (Codex 118 §.405): leeres Arrangement.
        replaceDocumentArrangement(ArrangementSwitch.isOn ? ArrangementModel() : nil, DocumentReplaceToken())
        songState.punch = false
        songState.startBar = 0
        documentEpoch &+= 1
        regionSelection.clear()
        dropAllFreezes()
        _midiRecorder?.structureDidChange()
        // $patterns fired when patterns was replaced above →
        // rebuildAllTrackSubs called automatically.
        // Slice G: release stale TrackViewModels from previous session.
        resetVMCache()
        syncMeter()
        publishSnapshot()        // die EXT-Sitzung bereitet `withQuiescentTransport` danach vor
    }
}

// MARK: - Clipboard

extension SequencerEngine {

    func copySteps(from td: TrackData, at indices: [Int]) {
        stepClipboard = indices.sorted().map { td.lane.steps[$0] }
    }

    func pasteSteps(to td: TrackData, at indices: [Int]) {
        guard !stepClipboard.isEmpty else { return }
        let old = td.lane.steps
        var steps = old
        for (offset, idx) in indices.sorted().enumerated() where steps.indices.contains(idx) {
            steps[idx] = stepClipboard[offset % stepClipboard.count]
        }
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        ModelWriter().apply(.setSteps(trackID: td.id, oldSteps: old, newSteps: steps,
                                      actionName: s.undoPasteSteps),
                            to: td, undoManager: undoManager)
    }

    func copyCurrentPattern() {
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        do {
            clipboard = try JSONDecoder().decode(Pattern.self, from: try JSONEncoder().encode(editedPattern))
        } catch {
            // Nicht still den alten Inhalt behalten (R28c-04): leeren und den Grund zeigen.
            clipboard = nil
            showTransportHint(s.patternCopyFailed(PresetManager.describe(error)))
        }
    }

    func pasteToCurrentPattern() {
        let s0 = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        guard let src = clipboard else { return }
        let copy: Pattern
        do {
            copy = try JSONDecoder().decode(Pattern.self, from: try JSONEncoder().encode(src))
        } catch {
            showTransportHint(s0.patternPasteFailed(PresetManager.describe(error)))
            return
        }
        copy.name = editedPattern.name   // Namen A/B/C/D behalten
        // Frische Track-/Lane-Identitäten: der JSON-Roundtrip behält die UUIDs der Quelle.
        // Ohne neue IDs teilten sich Quell- und Ziel-Pattern ViewModels und ForEach-IDs.
        copy.tracks = copy.tracks.map { $0.freshCopy() }
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        if !replacePatternUndoable(at: editedPatternIndex, with: copy, actionName: s.pastePattern) {
            // Nicht modal in der Statusleiste: die Wiedergabe läuft (Taktvertrag „nur im Stillstand“).
            showTransportHint(s.patternStopFirst)
        }
    }
}

// MARK: - KI-Assistent (v1.20.54, Übernahme als Transaktion ab v1.20.56)

/// Ausgang einer Übernahme; jede Übernahme meldet genau einen.
enum AssistantAdoptOutcome: Equatable {
    case adopted
    /// Benutzer hat abgebrochen, oder das Speichern hat nicht geklappt.
    case cancelled
    /// Projekt oder Kanäle haben sich seit der Prüfung bzw. während der Rückfrage geändert.
    case changed
    /// Transport war nicht ruhend zu bekommen (Master startete gerade); nichts ersetzt.
    case busy
    /// Pattern mit anderer Taktart während der Wiedergabe (nur im Stillstand möglich).
    case meterWhilePlaying
    case failed
}

extension SequencerEngine {
    /// Was der Assistent vom offenen Projekt weiß (Main): Instrumentenkanäle, Tempo, Taktarten,
    /// belegte Pattern-Plätze.
    func assistantContext() -> AssistantContext {
        var c = AssistantContext()
        c.channels = rack.channels.filter { $0.source.isInstrument }.map {
            var ch = AssistantContext.Channel(id: $0.id, name: $0.name, plugin: $0.instrument?.name,
                                              drumKit: $0.instrument?.drumMap?.hasGroups ?? false)
            ch.presets = rack.assistantPresetNames($0.id)
            if let key = rack.readyInstrumentKey($0.id) {
                ch.componentKey = key
                var seen = Set<String>()
                ch.parameters = rack.parameters(for: $0.id).filter { !$0.name.isEmpty && seen.insert($0.name).inserted }
                    .prefix(80).map { AssistantContext.Param(name: $0.name, address: $0.address) }
            }
            ch.effects = $0.effects.map(\.name)
            ch.sends = $0.sends.map { snd in
                AssistantContext.Send(bus: snd.bus, busName: rack.channel(snd.bus)?.name ?? "?",
                                      decibels: snd.level > 0 ? 20 * log10(Double(snd.level)) : -96, pre: snd.pre)
            }
            return ch
        }
        c.busses = rack.busChannels.map { AssistantContext.Bus(id: $0.id, name: $0.name, effects: $0.effects.map(\.name)) }
        c.installed = rack.installedInstruments().map {
            AssistantContext.Installed(label: "\($0.manufacturer): \($0.ref.name)", ref: $0.ref)
        }
        c.installedEffects = rack.installedEffects().map {
            AssistantContext.Installed(label: "\($0.manufacturer): \($0.ref.name)", ref: $0.ref)
        }
        c.freeChannels = max(0, InstrumentRack.maxChannels - rack.channels.count)
        c.document = documentEpoch
        c.tempo = projectBPM
        c.swing = (swing - 50) * 4
        c.meter = currentPattern.timeSignature
        c.patternMeters = patterns.indices.map { intendedMeter(at: $0) }
        c.patternNames = patterns.map(\.name)
        c.patternDigests = patterns.map(Self.assistantDigest)
        c.usedSlots = Set(patterns.indices.filter { i in
            patterns[i].tracks.contains { t in
                switch t.lane.kind {
                case .step: return t.lane.steps.prefix(t.lane.stepCount).contains { $0.isActive }
                case .cc:   return t.lane.ccValues.prefix(t.lane.stepCount).contains { $0 != 64 }
                case .midi: return t.lane.hasMIDINotes
                }
            }
        })
        return c
    }

    /// Vorschlag als neues Projekt (Codex R11-02): bei ungesicherten Änderungen fragen wie ⌘N.
    /// Direkt vor dem Ersetzen wird erneut geprüft: Fingerabdruck unverändert und nach dem
    /// Speichern keine neue Änderung (sonst bleibt das offene Projekt, Ausgang `changed`).
    /// `done` läuft genau einmal.
    /// `isWanted` (Absicht, R12-02): vor jedem zerstörenden Schritt gefragt; nimmt das Fenster den
    /// Vorschlag zurück, wird nichts ersetzt (`cancelled`). Gesichert muss genau das Dokument
    /// sein, das bei der Rückfrage offen war (`documentEpoch`).
    func adoptAssistantProject(_ data: Data, fingerprint: String, instruments: [AssistantInstrumentPlan] = [],
                               routing: AssistantRouting = .init(), keep: Set<UUID>? = nil,
                               isWanted: @escaping () -> Bool,
                               done: @escaping (AssistantAdoptOutcome) -> Void) {
        guard !performanceBlocksReplacement() else { done(.cancelled); return }
        flushAutomationSessions(keepOpen: false)           // Automationsdurchgänge zählen für die Frage (R20-04)
        let document = documentEpoch
        let outerDone = done
        let done: (AssistantAdoptOutcome) -> Void = { [weak self] outcome in
            if let self, self.documentEpoch == document { self.automationWritingBlocked = false }   // R21-04
            outerDone(outcome)
        }
        let proceed: () -> Void = { [weak self] in
            guard let self else { done(.cancelled); return }
            guard isWanted() else { done(.cancelled); return }
            guard self.documentEpoch == document,
                  self.assistantContext().keepingChannels(keep).fingerprint(for: .newProject) == fingerprint else { done(.changed); return }
            if self.loadAssistantProject(data, instruments: instruments, routing: routing, keep: keep) { done(.adopted) }
            else { done(self.lastErrorMessage == self.strings.errPresetLoad(self.strings.errTransportBusy) ? .busy : .failed) }
        }
        guard isWanted() else { done(.cancelled); return }
        guard hasUnsavedChanges else { proceed(); return }
        let s = strings
        let alert = NSAlert()
        alert.messageText     = s.unsavedTitle
        alert.informativeText = s.newProjectUnsavedMessage
        alert.addButton(withTitle: s.save)
        alert.addButton(withTitle: s.discard)
        alert.addButton(withTitle: s.cancel)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            savePresetInPlace { [weak self] ok in
                guard let self else { done(.cancelled); return }
                guard self.documentEpoch == document else { done(.changed); return }
                guard ok else { done(.cancelled); return }
                // Während des Kodierens geändert: gespeichert ist der alte Stand, das offene
                // Projekt hat neue Änderungen und wird nicht ersetzt.
                guard !self.hasUnsavedChanges else { done(.changed); return }
                proceed()
            }
        case .alertSecondButtonReturn: proceed()
        default: done(.cancelled)
        }
    }

    /// Ohne Rückfrage (Tests und `adoptAssistantProject`). Das neue Projekt behält die
    /// Instrumentenkanäle (samt zugehöriger Aux) mit ihrem aktuellen Klangzustand; Loop-Kanäle
    /// gehören zum alten Projekt. Danach ungesichert ohne Datei, Pattern A gewählt.
    @discardableResult
    func loadAssistantProject(_ data: Data, instruments plans: [AssistantInstrumentPlan] = [], routing: AssistantRouting = .init(),
                              keep: Set<UUID>? = nil) -> Bool {
        // Ersetzt das Dokument: nicht, solange eine Aufnahme der linearen Spuren läuft (R9f-01).
        guard !rack.linear.busyBeyondAccepted else { lastErrorMessage = strings.linearBusyReplace; return false }
        guard case .success(.modern(var file)) = presetManager.decode(data) else {
            lastErrorMessage = strings.errPresetEncode
            return false
        }
        rack.captureStates()
        // Eigene Kanäle (v1.20.91): nur die bewahrten Instrumentenkanäle samt ihrer Aux bleiben.
        let instruments = Set(rack.channels.filter { $0.source.isInstrument && (keep?.contains($0.id) ?? true) }.map(\.id))
        var kept = rack.channels.filter { ch in
            if ch.source.isInstrument { return instruments.contains(ch.id) }
            if let a = ch.auxInput { return instruments.contains(a.channel) }
            return ch.source.isBus                  // Busse (v1.20.158) bleiben: Hall und Delay gehören zum Mixer
        }
        // Belegungen des Assistenten (v1.20.70): anderes Instrument ersetzt den Klang, gleiches behält
        // ihn; neue Kanäle mit der im Rezept vergebenen Kennung. Der Klang folgt beim Laden.
        for plan in plans {
            if let i = kept.firstIndex(where: { $0.id == plan.channelID && $0.source.isInstrument }) {
                if kept[i].instrument.map({ !$0.isSameComponent(as: plan.plugin) }) ?? true { kept[i].instrument = plan.plugin }
                if let fx = plan.effects { kept[i].effects = fx }
            } else if plan.isNew, kept.count < InstrumentRack.maxChannels {
                var ch = InstrumentChannelData(name: plan.channel, source: .instrument(plan.plugin))
                ch.id = plan.channelID
                ch.effects = plan.effects ?? []
                kept.append(ch)
            }
        }
        // Busse und Sends (v1.20.160): neue Busse hinten, Sends je Kanal (gleicher Bus ersetzt).
        for bus in routing.busses {
            if let i = kept.firstIndex(where: { $0.id == bus.channelID && $0.source.isBus }) {
                if let fx = bus.effects { kept[i].effects = fx }
            } else if bus.isNew, kept.count < InstrumentRack.maxChannels {
                var ch = InstrumentChannelData(name: bus.name, source: .bus)
                ch.id = bus.channelID
                ch.effects = bus.effects ?? []
                kept.append(ch)
            }
        }
        let busIDs = Set(kept.filter { $0.source.isBus }.map(\.id))
        for i in kept.indices where !kept[i].source.isBus {
            guard let sends = routing.sends(for: kept[i].id, from: kept[i].sends) else { continue }
            kept[i].sends = sends.filter { busIDs.contains($0.bus) }
        }
        file.instruments = kept.isEmpty ? nil : kept
        file.masterVolume = kept.isEmpty ? nil : rack.masterVolume
        // Einstieg: erstes erzeugtes Pattern (R11-06), gewählt unter demselben Transportbesitz (R12-05).
        // Klänge gehen synchron mit dem Rack-Einsatz an die Ladeaufträge (R26-02), sonst verfallen sie.
        guard let merged = try? JSONEncoder().encode(file) else { return false }
        rack.soundsForNextReplace = Dictionary(plans.filter { !$0.sound.isEmpty }.map { ($0.channelID, $0.sound) },
                                               uniquingKeysWith: { a, _ in a })
        let loaded = loadData(merged, startPattern: 0)
        rack.soundsForNextReplace = [:]
        guard loaded else { return false }
        currentPresetURL = nil
        hasUnsavedChanges = true     // neues, ungesichertes Projekt
        return true
    }

    /// Vorschlag als Pattern auf Platz `slot`, ein Undo-Schritt. Spur n übernimmt die Zeile der
    /// Spur n des Ziels (sonst eines anderen Patterns, sonst eine neue); Identitäten sind frisch.
    /// Takt und EXT-Start wie bei jedem Patterntausch über `installPattern` (R11-03).
    func adoptAssistantPattern(_ data: Data, at slot: Int, fingerprint: String,
                               instruments plans: [AssistantInstrumentPlan] = [],
                               routing: AssistantRouting = .init()) -> AssistantAdoptOutcome {
        guard patterns.indices.contains(slot) else { return .failed }
        guard assistantContext().fingerprint(for: .pattern(slot)) == fingerprint else { return .changed }
        guard let decoded = try? JSONDecoder().decode(Pattern.self, from: data) else { return .failed }
        decoded.name = patterns[slot].name
        decoded.tracks = decoded.tracks.map { t in
            let copy = t.freshCopy()
            copy.clampToValidRanges()
            return copy
        }
        // Zeilen nach Namen (v1.20.85): „Kick“ übernimmt die Zeile der Kick der anderen Patterns.
        Pattern.assignRowsByName([decoded], known: Pattern.rowsByName([patterns[slot]] + patterns))
        decoded.nextTrackOrdinal = decoded.tracks.count + 1
        // Kanäle vorab prüfen (R26-01): alle bestehenden da, Platz für alle neuen — sonst nichts ändern.
        guard canApplyAssistantInstruments(plans, routing: routing) else { return .changed }
        // Vorher/Nachher als beabsichtigte Taktart, auch wenn sie noch vorgemerkt ist (R12-06).
        // Ganzes Pattern nur im Stillstand (v1.20.65). Rack-Belegung, Pattern und Snapshot unter
        // demselben Transportbesitz (R26-01). Neu angelegte KI-Kanäle bleiben bei Undo bestehen (Schreibwege-Vertrag).
        guard replacePatternUndoable(at: slot, with: decoded, actionName: strings.assistantUndoPattern,
                                     select: true, prepare: { self.applyAssistantInstruments(plans, routing: routing) }) else {
            return isPlaying ? .meterWhilePlaying : .busy
        }
        return .adopted
    }

    /// Kennwert des Inhalts eines Patterns (v1.20.78): gleich, solange sich nichts daran ändert
    /// (innerhalb eines App-Laufs; nur für den Abgleich Vorschlag ↔ offenes Projekt).
    static func assistantDigest(_ p: Pattern) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]               // sonst schwankt die Schlüsselfolge je Kodierung
        guard let d = try? enc.encode(p) else { return "-" }
        var h = Hasher()
        h.combine(d)
        return String(h.finalize(), radix: 36)
    }

    /// Das Pattern eines Platzes in Rezeptform für „erweitern“ (v1.20.78).
    func assistantExistingPattern(_ slot: Int) -> AssistantContext.ExistingPattern? {
        guard patterns.indices.contains(slot) else { return nil }
        let names = Dictionary(rack.channels.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let p = patterns[slot]
        return .init(slot: slot, recipe: AssistantPatternExport.tracks(of: p, channelNames: names), trackNames: p.tracks.map(\.name))
    }

    /// Vorschlag erweitert das Pattern auf `slot` (v1.20.78), ein Undo-Schritt: bestehende Spuren
    /// bleiben (als Kopien mit ihrer Zeile), gleichnamige werden an ihrer Stelle ersetzt, genannte
    /// entfallen, neue kommen hinten dazu. Gilt nur für den Inhalt, den die KI gesehen hat.
    func adoptAssistantExtension(_ data: Data, at slot: Int, fingerprint: String, remove: [String] = [],
                                 instruments plans: [AssistantInstrumentPlan] = [],
                                 routing: AssistantRouting = .init()) -> AssistantAdoptOutcome {
        guard patterns.indices.contains(slot) else { return .failed }
        guard assistantContext().fingerprint(for: .extendPattern(slot)) == fingerprint else { return .changed }
        guard let added = try? JSONDecoder().decode(Pattern.self, from: data),
              let base = try? JSONEncoder().encode(patterns[slot]),
              let merged = try? JSONDecoder().decode(Pattern.self, from: base) else { return .failed }
        let old = patterns[slot]
        merged.name = old.name
        merged.tracks = old.tracks.filter { !remove.contains($0.name) }.map { t in
            let copy = t.freshCopy(); copy.row = t.row; return copy
        }
        var usedRows = Set(merged.tracks.map(\.row))
        for t in added.tracks {
            let copy = t.freshCopy()
            copy.clampToValidRanges()
            let same = merged.tracks.indices.filter { merged.tracks[$0].name == t.name }
            if same.count == 1 {
                copy.row = merged.tracks[same[0]].row
                merged.tracks[same[0]] = copy
            } else {
                // Zeile nach Namen (v1.20.85): gleichnamige Spur eines anderen Patterns, sonst neu.
                let rows = Pattern.rowsByName(patterns)[Pattern.rowKey(copy)] ?? []
                copy.row = rows.first { !usedRows.contains($0) } ?? UUID()
                merged.tracks.append(copy)
            }
            usedRows.insert(copy.row)
        }
        guard merged.tracks.count <= RecipeCompiler.maxTracks else { return .failed }
        merged.nextTrackOrdinal = max(old.nextTrackOrdinal, merged.tracks.count + 1)
        guard canApplyAssistantInstruments(plans, routing: routing) else { return .changed }
        guard replacePatternUndoable(at: slot, with: merged, actionName: strings.assistantUndoPattern,
                                     select: true, prepare: { self.applyAssistantInstruments(plans, routing: routing) }) else {
            return isPlaying ? .meterWhilePlaying : .busy
        }
        return .adopted
    }

    /// Alle Belegungen lassen sich einsetzen: bestehende Kanäle gibt es (als Instrumentenkanal),
    /// neue Kennungen sind frei und passen ins Rack, Effektketten passen in die Plätze.
    func canApplyAssistantInstruments(_ plans: [AssistantInstrumentPlan], routing: AssistantRouting = .init()) -> Bool {
        let new = plans.filter(\.isNew)
        let newBusses = routing.busses.filter(\.isNew)
        guard rack.channels.count + new.count + newBusses.count <= InstrumentRack.maxChannels,
              new.allSatisfy({ rack.channel($0.channelID) == nil }),
              newBusses.allSatisfy({ rack.channel($0.channelID) == nil }),
              plans.allSatisfy({ ($0.effects?.count ?? 0) <= InstrumentRack.maxEffectsPerChannel }),
              routing.busses.allSatisfy({ ($0.effects?.count ?? 0) <= InstrumentRack.maxEffectsPerChannel }) else { return false }
        guard routing.busses.filter({ !$0.isNew }).allSatisfy({ rack.channel($0.channelID)?.source.isBus == true }) else { return false }
        // Sends (v1.20.160): Quelle ist ein Instrumentenkanal (bestehend oder neu), höchstens zwei je Kanal.
        let newIDs = Set(new.map(\.channelID))
        for id in Set(routing.sends.map(\.channelID)) {
            let existing = rack.channel(id)?.sends ?? []
            guard newIDs.contains(id) || rack.channel(id)?.source.isInstrument == true,
                  routing.sends(for: id, from: existing) != nil else { return false }
        }
        return plans.filter { !$0.isNew }.allSatisfy { rack.channel($0.channelID)?.source.isInstrument == true }
    }

    /// Kanäle anlegen bzw. umbelegen und den Klang einstellen (Pattern-Ziel), innerhalb von
    /// `installPattern` unter Transportbesitz. Vorher mit `canApplyAssistantInstruments` geprüft.
    func applyAssistantInstruments(_ plans: [AssistantInstrumentPlan], routing: AssistantRouting = .init()) {
        // Busse zuerst (v1.20.160): Sends brauchen ihr Ziel.
        for bus in routing.busses {
            if bus.isNew {
                guard rack.addBusChannel(name: bus.name, id: bus.channelID) != nil else { continue }
            } else {
                guard rack.channel(bus.channelID)?.source.isBus == true else { continue }
            }
            if let fx = bus.effects { rack.replaceEffects(fx, in: bus.channelID) }
        }
        for plan in plans {
            if plan.isNew {
                guard rack.addChannel(name: plan.channel, id: plan.channelID) != nil else { continue }
            } else {
                guard rack.channel(plan.channelID) != nil else { continue }
            }
            if let fx = plan.effects { rack.replaceEffects(fx, in: plan.channelID) }
            // Nach Komponente entschieden, nicht nach Ladezustand (R27-02).
            rack.assignAssistantInstrument(plan.plugin, sound: plan.sound, to: plan.channelID)
        }
        // Sends zuletzt: Quelle (auch ein neuer Kanal) und Ziel stehen jetzt.
        for id in Set(routing.sends.map(\.channelID)) {
            guard let ch = rack.channel(id), let sends = routing.sends(for: id, from: ch.sends) else { continue }
            rack.setSends(sends, for: id)
        }
    }
}

// MARK: - Effekt-Ziele (v1.17.8, Codex A17-04)

extension SequencerEngine {
    /// CC-Ziele auf Effekte, die nur eine laufende Nummer tragen (Dateien vor v1.17.8), einmal
    /// an die Instanz binden, die diese Nummer in der geladenen Kette bezeichnet. Läuft direkt
    /// nach dem Ersetzen des Racks — vor jeder Umordnung durch den Benutzer.
    func bindLegacyEffectTargets() {
        for pattern in patterns {
            for td in pattern.tracks where td.lane.kind == .cc {
                guard let ref = td.lane.ccParameter, ref.effectInstance == nil, ref.effect != nil,
                      let channel = td.instrumentID else { continue }
                let bound = rack.bindEffectInstance(ref, in: channel)
                if bound != ref { td.lane.ccParameter = bound }
            }
        }
    }
}
