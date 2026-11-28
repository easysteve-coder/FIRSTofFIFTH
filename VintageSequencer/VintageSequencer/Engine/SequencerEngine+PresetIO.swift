import Foundation
import Combine
import AppKit
import UniformTypeIdentifiers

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
        guard let data = presetManager.encode(bpm: bpm, swing: swing, patterns: toSave,
                                              instruments: rack.channels,
                                              masterVolume: rack.masterVolume,
                                              song: song,
                                              audioLoops: loops, timeSignature: timeSignature,
                                              switchOnBar: switchOnBar) else {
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
            let data = presetManager.encode(bpm: bpm, swing: swing, patterns: toSave,
                                            instruments: rack.channels, masterVolume: rack.masterVolume,
                                            song: song, audioLoops: ready, timeSignature: timeSignature,
                                            switchOnBar: switchOnBar)
            if data == nil { lastErrorMessage = strings.errPresetEncode }
            done(data); return
        }
        // Modellstand jetzt (Main) — ohne Loops; die kommen im Hintergrund dazu.
        guard let base = presetManager.encode(bpm: bpm, swing: swing, patterns: toSave,
                                              instruments: rack.channels, masterVolume: rack.masterVolume,
                                              song: song, audioLoops: [], timeSignature: timeSignature,
                                              switchOnBar: switchOnBar) else {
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
    static func rackViolation(instruments: [InstrumentChannelData],
                              patterns: [Pattern]) -> ((Str) -> String)? {
        if instruments.count > InstrumentRack.maxChannels {
            let n = instruments.count
            return { $0.errPresetTooManyChannels(n, max: InstrumentRack.maxChannels) }
        }
        let aux = Set(instruments.filter { $0.source.isAux }.map(\.id))
        guard !aux.isEmpty else { return nil }
        for p in patterns {
            for t in p.tracks {
                if let id = t.output.channelID, aux.contains(id) {
                    let name = t.name
                    return { $0.errPresetTrackOnAux(name) }
                }
            }
        }
        return nil
    }

    /// Loads a preset from raw JSON data.
    /// Returns true on success, false on decode failure (lastErrorMessage set).
    /// Invalid field values are clamped (B4) — no crash on manipulated presets.
    /// `startPattern`: danach dieser Platz (sonst bleibt der Index, falls gültig).
    @discardableResult
    func loadData(_ data: Data, startPattern: Int? = nil) -> Bool {
        let loaded: [Pattern]
        var fileTempo: (bpm: Double, swing: Double)?
        var fileInstruments: [InstrumentChannelData] = []
        var fileMaster: Float = 1
        var fileSong = Song()
        var fileLoops: [AudioLoopFile] = []
        var fileMeter = TimeSignature.common
        var fileSwitchOnBar = false              // ältere Dateien: Ende Spur 1 (E3)
        switch presetManager.decode(data) {
        case .success(.modern(let file)):
            loaded    = file.patterns
            fileTempo = PresetManager.validTempo(bpm: file.bpm, swing: file.swing)
            fileInstruments = file.instruments ?? []
            fileMaster = file.masterVolume ?? 1
            fileSong = file.song ?? Song()
            fileLoops = file.audioLoops ?? []
            fileMeter = (file.timeSignature ?? .common).clamped
            fileSwitchOnBar = file.patternSwitch == "bar"
        case .success(.legacy(let legacy)):
            // Legacy format: bpm and swing are not serialized — preserve current values.
            loaded = legacy
        case .failure(let error):
            lastErrorMessage = strings.errPresetLoad(PresetManager.describe(error))
            return false
        }
        // Die App arbeitet mit 16 Pattern-Slots (A–P; bis v1.13.19 A–D). Eine Datei ohne Pattern
        // ist kein gültiges Preset; fehlende Slots werden mit leeren Patterns aufgefüllt,
        // damit kein Pattern-Index ins Leere zeigt.
        guard !loaded.isEmpty else {
            lastErrorMessage = strings.errPresetLoad(strings.errPresetNoPatterns)
            return false
        }
        // Rack-Vertrag (v1.19.0): höchstens `maxChannels` Kanäle — vor jeder Änderung abgelehnt
        // statt still gekürzt (Aux belegen Plätze); keine Spur zeigt auf einen Aux.
        if let reason = Self.rackViolation(instruments: fileInstruments, patterns: loaded) {
            lastErrorMessage = strings.errPresetLoad(reason(strings))
            return false
        }
        var slots = loaded
        let slotNames = Pattern.slotNames
        if slots.count > slotNames.count { slots.removeLast(slots.count - slotNames.count) }
        while slots.count < slotNames.count { slots.append(Pattern(name: slotNames[slots.count])) }
        // Zeilen (v1.18.6): ältere Dateien und aufgefüllte Plätze bekommen sie nach Zeilennummer.
        Pattern.assignMissingRows(slots)

        stop()
        // Projektwechsel nur unter dem Besitz des ruhenden Transports (Codex R12-05/R13-01):
        // Zwischenstände (Song, Rack, Startpattern) bereiten keine EXT-Sitzung vor; erst der fertige
        // Stand wird vorbereitet. Ist der Transport nicht ruhend zu bekommen (Abschluss wartet noch
        // auf einen Tick, der Master hat im selben Moment neu gestartet), wird der Wechsel
        // abgelehnt — das offene Projekt bleibt unverändert, nichts wird ohne Besitz ersetzt.
        let done = withQuiescentTransport(rearmExternal: true) {
            replaceProject(slots: slots, tempo: fileTempo, meter: fileMeter, switchOnBar: fileSwitchOnBar,
                           song: fileSong, instruments: fileInstruments, master: fileMaster, loops: fileLoops,
                           startPattern: startPattern)
        }
        guard done else {
            lastErrorMessage = strings.errPresetLoad(strings.errTransportBusy)
            return false
        }
        return true
    }

    private func replaceProject(slots: [Pattern], tempo fileTempo: (bpm: Double, swing: Double)?, meter fileMeter: TimeSignature,
                                switchOnBar fileSwitchOnBar: Bool, song fileSong: Song, instruments fileInstruments: [InstrumentChannelData],
                                master fileMaster: Float, loops fileLoops: [AudioLoopFile], startPattern: Int?) {
        cancelInteractionSession()
        // Undo-Einträge und Learn-Ziel gehören zum abgelösten Projekt.
        undoManager?.removeAllActions()
        learnTarget = nil
        if let sp = startPattern, slots.indices.contains(sp) { currentPatternIndex = sp }
        if !slots.indices.contains(currentPatternIndex) { currentPatternIndex = 0 }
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
        pendingMetersReset()
        replaceSwitchOnBar(fileSwitchOnBar)
        replaceSong(fileSong)
        // Das Rack gehört zum Projekt: Kanäle ersetzen, Plug-ins laden (asynchron).
        rack.replaceAll(fileInstruments, masterVolume: fileMaster)
        bindLegacyEffectTargets()
        let lostLoops = rack.restoreLoops(fileLoops)
        loadWarning = lostLoops > 0 ? strings.errLoopRestore(lostLoops) : nil
        // $patterns fired when patterns was replaced above → rebuildAllTrackSubs.
        hasUnsavedChanges = false
        // Slice G: alle ViewModels verwerfen — die geladenen Tracks sind neue Instanzen
        // (auch bei gleicher UUID, z. B. beim erneuten Öffnen derselben Datei).
        resetVMCache()
        documentEpoch &+= 1          // anderes Dokument: offene Speicherrückrufe gelten nicht mehr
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
        guard let url = presetManager.chooseSaveURL(
            title: s.saveDialogTitle,
            suggestedName: currentPresetURL?.lastPathComponent ?? s.defaultPreset
        ) else { done?(false); return }   // user cancelled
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
    private func confirmDiscardOrSave(message: String, then proceed: @escaping () -> Void) {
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
                guard let self, ok, self.documentEpoch == document, !self.hasUnsavedChanges else { return }
                proceed()
            }
        case .alertSecondButtonReturn: proceed()   // discard
        default: return                            // cancel
        }
    }

    func loadPreset() {
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        confirmDiscardOrSave(message: s.unsavedMessage) { [weak self] in
            guard let self else { return }
            do {
                guard let result = try self.presetManager.runOpenPanel(title: s.loadDialogTitle)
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

    /// „Neu“ wie Laden nur unter dem Besitz des ruhenden Transports (Codex R14-03); sonst nichts
    /// ersetzt (false). Der vorausgehende Stopp kann den alten Transport schon angehalten haben.
    @discardableResult
    func resetToNewProject() -> Bool {
        stop()
        return withQuiescentTransport(rearmExternal: true) { replaceWithNewProject() }
    }

    private func replaceWithNewProject() {
        cancelInteractionSession()
        undoManager?.removeAllActions()
        learnTarget = nil
        bpm      = 120.0
        swing    = 50.0
        patterns = Pattern.defaultSlots()
        replaceTimeSignature(.common)
        replaceSwitchOnBar(true)                 // neue Projekte: nächster Taktstrich (E3)
        replaceSong(Song())
        rack.replaceAll([])
        currentPatternIndex = 0
        currentPresetURL    = nil
        hasUnsavedChanges   = false
        documentEpoch &+= 1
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
            clipboard = try JSONDecoder().decode(Pattern.self, from: try JSONEncoder().encode(currentPattern))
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
        copy.name = currentPattern.name   // Namen A/B/C/D behalten
        // Frische Track-/Lane-Identitäten: der JSON-Roundtrip behält die UUIDs der Quelle.
        // Ohne neue IDs teilten sich Quell- und Ziel-Pattern ViewModels und ForEach-IDs.
        copy.tracks = copy.tracks.map { $0.freshCopy() }
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        if !replacePatternUndoable(at: currentPatternIndex, with: copy, actionName: s.pastePattern) {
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
            return ch
        }
        c.installed = rack.installedInstruments().map {
            AssistantContext.Installed(label: "\($0.manufacturer): \($0.ref.name)", ref: $0.ref)
        }
        c.installedEffects = rack.installedEffects().map {
            AssistantContext.Installed(label: "\($0.manufacturer): \($0.ref.name)", ref: $0.ref)
        }
        c.freeChannels = max(0, InstrumentRack.maxChannels - rack.channels.count)
        c.document = documentEpoch
        c.tempo = bpm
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
                               keep: Set<UUID>? = nil,
                               isWanted: @escaping () -> Bool,
                               done: @escaping (AssistantAdoptOutcome) -> Void) {
        let document = documentEpoch
        let proceed: () -> Void = { [weak self] in
            guard let self else { done(.cancelled); return }
            guard isWanted() else { done(.cancelled); return }
            guard self.documentEpoch == document,
                  self.assistantContext().keepingChannels(keep).fingerprint(for: .newProject) == fingerprint else { done(.changed); return }
            if self.loadAssistantProject(data, instruments: instruments, keep: keep) { done(.adopted) }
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
    func loadAssistantProject(_ data: Data, instruments plans: [AssistantInstrumentPlan] = [], keep: Set<UUID>? = nil) -> Bool {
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
            return false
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
                               instruments plans: [AssistantInstrumentPlan] = []) -> AssistantAdoptOutcome {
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
        let old = patterns[slot]
        // Kanäle vorab prüfen (R26-01): alle bestehenden da, Platz für alle neuen — sonst nichts ändern.
        guard canApplyAssistantInstruments(plans) else { return .changed }
        // Vorher/Nachher als beabsichtigte Taktart, auch wenn sie noch vorgemerkt ist (R12-06).
        // Ganzes Pattern nur im Stillstand (v1.20.65). Rack-Belegung, Pattern und Snapshot unter
        // demselben Transportbesitz (R26-01). Rack-Änderungen haben kein Undo (Schreibwege-Vertrag).
        guard installPattern(decoded, at: slot, select: true, prepare: { [plans] in self.applyAssistantInstruments(plans) }) else {
            return isPlaying ? .meterWhilePlaying : .busy
        }
        if let um = undoManager {
            registerReversibleUndo(um: um, target: self, actionName: strings.assistantUndoPattern,
                                   tag: .quiet,
                                   forward: { $0.installPattern(decoded, at: slot) },
                                   backward: { $0.installPattern(old, at: slot) })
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
                                 instruments plans: [AssistantInstrumentPlan] = []) -> AssistantAdoptOutcome {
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
        guard canApplyAssistantInstruments(plans) else { return .changed }
        guard installPattern(merged, at: slot, select: true, prepare: { [plans] in self.applyAssistantInstruments(plans) }) else {
            return isPlaying ? .meterWhilePlaying : .busy
        }
        if let um = undoManager {
            registerReversibleUndo(um: um, target: self, actionName: strings.assistantUndoPattern,
                                   tag: .quiet,
                                   forward: { $0.installPattern(merged, at: slot) },
                                   backward: { $0.installPattern(old, at: slot) })
        }
        return .adopted
    }

    /// Alle Belegungen lassen sich einsetzen: bestehende Kanäle gibt es (als Instrumentenkanal),
    /// neue Kennungen sind frei und passen ins Rack, Effektketten passen in die Plätze.
    func canApplyAssistantInstruments(_ plans: [AssistantInstrumentPlan]) -> Bool {
        let new = plans.filter(\.isNew)
        guard rack.channels.count + new.count <= InstrumentRack.maxChannels,
              new.allSatisfy({ rack.channel($0.channelID) == nil }),
              plans.allSatisfy({ ($0.effects?.count ?? 0) <= InstrumentRack.maxEffectsPerChannel }) else { return false }
        return plans.filter { !$0.isNew }.allSatisfy { rack.channel($0.channelID)?.source.isInstrument == true }
    }

    /// Kanäle anlegen bzw. umbelegen und den Klang einstellen (Pattern-Ziel), innerhalb von
    /// `installPattern` unter Transportbesitz. Vorher mit `canApplyAssistantInstruments` geprüft.
    func applyAssistantInstruments(_ plans: [AssistantInstrumentPlan]) {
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
