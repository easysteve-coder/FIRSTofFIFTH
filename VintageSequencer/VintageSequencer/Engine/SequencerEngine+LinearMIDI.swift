import Foundation
import Combine

// MARK: - Lineare MIDI-Spuren (Etappe 5, v1.20.220) — Engine-Seite
//
// Schreibwege (ENGINEERING „Schreibwege und Undo-Vertrag“): Anlegen und Entfernen über die Engine mit Dokument-Undo
// (dieselbe Instanz kehrt zurück); Regionen und Noten über `ModelCommand.setRegions` (Undo je Geste, wie MIDI-Spuren);
// Ausgang und Name mit Undo; Stumm/Solo ohne Undo (wie im Spurkopf). Laden/Neu ersetzen die Liste ohne Undo.

extension SequencerEngine {

    /// Ausgang vorhanden und (mit `freezeAware`) Ziel nicht eingefroren.
    private func linearAudible(_ t: TrackData, freezeAware: Bool) -> Bool {
        guard rack.resolve(t.output) != .missing else { return false }
        if freezeAware, let ch = t.instrumentID, freezeRecords[ch] != nil { return false }
        return true
    }

    /// Snapshots der linearen Spuren für den Tick (Main). Ereignisse aus dem Zwischenspeicher der Lane
    /// (`midiEventsBudgeted`, neu nur nach Änderung der Regionen). `freezeAware: false` (Export): eingefrorene Ziele
    /// spielen wie aufgetaut (R11a-08).
    func linearMIDISnapshots(freezeAware: Bool = true) -> [LinearMIDISnapshot] {
        linearMIDI.tracks.compactMap { t in
            let lane = t.lane
            guard lane.kind == .midi, lane.isLinear else { return nil }
            let midi = lane.midiEventsBudgeted()
            if freezeAware {                                // Meldung wie bei MIDI-Spuren (R11a-14)
                midiBudgetDropped[t.id] = midi.dropped > 0 ? midi.dropped : nil
                if midi.scanCapped { midiScanCapped.insert(t.id) } else { midiScanCapped.remove(t.id) }
            }
            let route = rack.route(for: t.output)
            let audible = linearAudible(t, freezeAware: freezeAware)
            let ident = MIDIRecordLink.ident(of: t.id)
            return LinearMIDISnapshot(events: midi.events, route: route, routeEpoch: rack.routeEpoch(for: t.output),
                                      midiChannel: t.outputChannel(route: route),
                                      isMuted: t.isMuted || !audible, isSolo: t.isSolo && audible,
                                      recordHi: ident.hi, recordLo: ident.lo)
        }
    }

    /// Kanal, den eine lineare Spur speist (Freeze lehnt ihn ab).
    func linearMIDIFeeds(channel id: UUID) -> Bool {
        linearMIDI.tracks.contains { $0.instrumentID == id && $0.lane.hasMIDINotes }
    }

    // MARK: Liste

    /// Liste ersetzen (Laden, Neu) — ohne Undo; Beobachtung neu.
    func replaceLinearMIDI(_ tracks: [TrackData]) {
        linearMIDI.tracks = Array(tracks.filter { $0.lane.kind == .midi && $0.lane.isLinear }.prefix(LinearMIDIState.maxTracks))
        rebuildLinearMIDISubs()
    }

    /// Änderungen an Spur oder Regionen: Projekt geändert, im Lauf neu veröffentlichen (wie Pattern-Spuren).
    func rebuildLinearMIDISubs() {
        linearMIDISubs.removeAll()
        for t in linearMIDI.tracks {
            t.changed.sink { [weak self] in self?.linearMIDIChanged() }.store(in: &linearMIDISubs)
            t.lane.changed.sink { [weak self] in self?.linearMIDIChanged() }.store(in: &linearMIDISubs)
        }
    }

    func linearMIDIChanged() {
        hasUnsavedChanges = true
        automationPlacement.schedule()
        if linearChangeRunning { linearChangeAgain = true; return }
        linearChangeRunning = true
        defer { linearChangeRunning = false }
        repeat {
            linearChangeAgain = false
            linearMIDIChangedOnce()
        } while linearChangeAgain
    }

    private func linearMIDIChangedOnce() {
        linearMIDI.objectWillChange.send()
        contentEndCache = nil                      // Inhaltsende der Zeitachse (Z1a)
        if !isPlaying { timelinePinned = nil }
        // Im Stillstand die vorbereitete EXT-Sitzung neu bauen (R11a-02): schon Puls 0 eines Master-Starts spielt den
        // neuen Stand. INT baut beim Start ohnehin neu.
        guard isPlaying else {
            // Kam ein Master-Start der Vorbereitung zuvor, reicht die Übernahme den Stand nach (R11b-01, R11c-01).
            republishOnTakeOver = true
            armExternalStart()
            return
        }
        publishSnapshot()
    }

    private func linearMIDIName() -> String {
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        let taken = Set(linearMIDI.tracks.map(\.name))
        var n = 1
        while taken.contains(s.linearMIDITrackName(n)) { n += 1 }
        return s.linearMIDITrackName(n)
    }

    /// Neue lineare MIDI-Spur mit Undo. Ausgang: erster Instrumentkanal, sonst externes MIDI.
    @discardableResult
    func addLinearMIDITrackUndoable(actionName: String, output: TrackOutput? = nil, channel: Int = 1,
                                    ownsInstrument: Bool = false) -> TrackData? {
        guard linearMIDI.tracks.count < LinearMIDIState.maxTracks else { return nil }
        let t = LinearMIDIState.makeTrack(name: linearMIDIName())
        t.midiChannel = max(1, min(16, channel))
        t.isDrum = channel == 10
        if let output { t.output = output }
        else if let ch = rack.channels.first(where: { if case .instrument = $0.source { return true } else { return false } }) {
            t.output = .instrument(ch.id)
        }
        let index = linearMIDI.tracks.count
        putLinearMIDITrack(t, at: index)
        if let um = undoManager {
            let removal = ownsInstrument ? InstrumentRemoval() : nil
            removal?.createdChannel = t.instrumentID
            registerReversibleUndo(um: um, target: self, actionName: actionName,
                                   forward: { e in
                                       if removal?.restore(e) != false { e.putLinearMIDITrack(t, at: index) }
                                   },
                                   backward: { e in _ = e.takeLinearMIDITrack(t.id, removal: removal) })
        }
        return t
    }

    /// Lineare MIDI-Spur entfernen mit Undo (dieselbe Instanz kehrt an ihren Platz zurück).
    func removeLinearMIDITrackUndoable(_ id: UUID, actionName: String) {
        let removal = InstrumentRemoval()
        guard let (t, index) = takeLinearMIDITrack(id, removal: removal) else { return }
        if let um = undoManager {
            registerReversibleUndo(um: um, target: self, actionName: actionName,
                                   forward: { e in _ = e.takeLinearMIDITrack(id, removal: removal) },
                                   backward: { e in
                                       if removal.restore(e) { e.putLinearMIDITrack(t, at: index) }
                                   })
        }
    }

    private func putLinearMIDITrack(_ t: TrackData, at index: Int) {
        guard !linearMIDI.tracks.contains(where: { $0.id == t.id }) else { return }
        var list = linearMIDI.tracks
        list.insert(t, at: max(0, min(index, list.count)))
        linearMIDI.tracks = list
        rebuildLinearMIDISubs()
        linearMIDIChanged()
    }

    private func takeLinearMIDITrack(_ id: UUID, removal: InstrumentRemoval? = nil) -> (TrackData, Int)? {
        guard let i = linearMIDI.tracks.firstIndex(where: { $0.id == id }) else { return nil }
        var list = linearMIDI.tracks
        let t = list.remove(at: i)
        removal?.prepare(self, tracks: [t])
        linearMIDI.tracks = list
        PianoRollWindow.shared.closeIfEditing(t)          // keine Bearbeitung einer abgelösten Spur (R11a-10)
        _midiRecorder?.structureDidChange()               // Aufnahme auf dieser Spur endet (Etappe 5b)
        rebuildLinearMIDISubs()
        removal?.take(self)
        linearMIDIChanged()
        return (t, i)
    }

    func linearMIDITrack(_ id: UUID) -> TrackData? { linearMIDI.tracks.first { $0.id == id } }

    // MARK: Eigenschaften

    /// Ausgang mit Undo (`.midi` mit Kanal oder Instrumentkanal).
    func setLinearMIDIOutput(_ id: UUID, _ output: TrackOutput, midiChannel: Int? = nil, actionName: String) {
        guard let t = linearMIDITrack(id) else { return }
        let old = (t.output, t.midiChannel)
        let new = (output, midiChannel.map { max(1, min(16, $0)) } ?? t.midiChannel)
        guard old.0 != new.0 || old.1 != new.1 else { return }
        // Eingefrorenes Ziel: die Spur bliebe dort stumm — Hinweis, der Kanal bleibt eingefroren.
        if case .instrument(let ch) = output, freezeRecords[ch] != nil {
            showTransportHint(strings.linearMIDIFrozenTarget)
        }
        func apply(_ v: (TrackOutput, Int)) { t.output = v.0; t.midiChannel = v.1; t.changed.send() }
        apply(new)
        if let um = undoManager {
            registerReversibleUndo(um: um, target: t, actionName: actionName,
                                   forward: { _ in apply(new) }, backward: { _ in apply(old) })
        }
    }

    func renameLinearMIDITrack(_ id: UUID, _ name: String, actionName: String) {
        guard let t = linearMIDITrack(id) else { return }
        let new = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !new.isEmpty, new != t.name else { return }
        _ = actionName
        ModelWriter().apply(.setName(trackID: t.id, old: t.name, new: new), to: t, undoManager: undoManager)
    }

    func toggleLinearMIDIMute(_ id: UUID) {
        guard let t = linearMIDITrack(id) else { return }
        t.isMuted.toggle(); t.changed.send()
    }

    func toggleLinearMIDISolo(_ id: UUID) {
        guard let t = linearMIDITrack(id) else { return }
        t.isSolo.toggle(); t.changed.send()
    }

    // MARK: Regionen

    /// Neue leere Region (vier Takte der Taktart dort) an der Lage `tick` mit Undo; liefert ihre Kennung.
    @discardableResult
    func addLinearMIDIRegion(_ id: UUID, atTick tick: Int, lengthTicks: Int, actionName: String) -> UUID? {
        guard let t = linearMIDITrack(id), t.lane.regionsFree(for: self) else { return nil }
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        guard t.lane.regions.count < MIDITime.maxRegionsPerLane else { showTransportHint(s.midiLimitReached); return nil }
        let r = MIDIRegion(name: t.name, start: max(0, min(MIDITime.maxLinearTicks - lengthTicks, tick)),
                           length: max(MIDITime.ticksPerSixteenth, lengthTicks))
        ModelWriter().apply(.setRegions(trackID: t.id, old: t.lane.regions, new: t.lane.regions + [r], actionName: actionName),
                            to: t, undoManager: undoManager)
        return r.id
    }

    /// Lage und Länge einer Region (Ticks) gegen den aktuellen Stand mit einem Undo-Schritt; Noten bleiben relativ.
    @discardableResult
    func editLinearMIDIRegion(_ id: UUID, region: UUID, start: Int? = nil, length: Int? = nil, actionName: String,
                              owner: AnyObject? = nil) -> Bool {
        guard let t = linearMIDITrack(id), t.lane.regionsFree(for: owner ?? self),
              let i = t.lane.regions.firstIndex(where: { $0.id == region }) else { return false }
        var regions = t.lane.regions
        if let v = start { regions[i].start = max(0, min(MIDITime.maxLinearTicks - regions[i].length, v)) }
        if let v = length { regions[i].length = max(MIDITime.ticksPerSixteenth, min(MIDITime.maxLinearTicks - regions[i].start, v)) }
        guard regions != t.lane.regions else { return false }
        ModelWriter().apply(.setRegions(trackID: t.id, old: t.lane.regions, new: regions, actionName: actionName),
                            to: t, undoManager: undoManager)
        return true
    }

    /// Neue Region am Takt `bar` über vier Takte der Taktarten dort (Kopfmenü und Doppelklick gleich, R11a-12).
    @discardableResult
    func addLinearMIDIRegion(_ id: UUID, atBar bar: Int, actionName: String) -> UUID? {
        // Arrangement (Codex 140): beide Richtungen über die vollständige Karte des Modells, auch ohne Inhalt.
        // Ein Intervall, das die MIDI-Grenze überschreitet, wird abgelehnt statt verschoben (Codex 141).
        if let a = arrangementModel {
            guard let start = a.pulse(ofBar: max(0, bar)), let end = a.pulse(ofBar: max(0, bar) + 4),
                  end <= MIDITime.maxLinearTicks / MIDITime.ticksPerPulse else {
                showTransportHint(Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en").linearMIDIBeyondEnd)
                return nil
            }
            return addLinearMIDIRegion(id, atTick: start * MIDITime.ticksPerPulse,
                                       lengthTicks: (end - start) * MIDITime.ticksPerPulse, actionName: actionName)
        }
        let layout = arrangementLayout()
        let start = layout.pulse(ofBar: bar)
        var end = start
        for b in bar..<(bar + 4) {
            let a = layout.pulse(ofBar: b), z = layout.pulse(ofBar: b + 1)
            end += z > a ? z - a : (layout.sections.last?.pulsesPerBar ?? Song.pulsesPerBar)
        }
        return addLinearMIDIRegion(id, atTick: start * MIDITime.ticksPerPulse, lengthTicks: (end - start) * MIDITime.ticksPerPulse,
                                   actionName: actionName)
    }

    func removeLinearMIDIRegion(_ id: UUID, region: UUID, actionName: String) {
        guard let t = linearMIDITrack(id), t.lane.regionsFree(for: self),
              t.lane.regions.contains(where: { $0.id == region }) else { return }
        ModelWriter().apply(.setRegions(trackID: t.id, old: t.lane.regions,
                                        new: t.lane.regions.filter { $0.id != region }, actionName: actionName),
                            to: t, undoManager: undoManager)
    }

    // MARK: Clip ausrollen (Etappe 5)

    /// Clip einer Zeile im Abschnitt `scene` als Region einer linearen MIDI-Spur festschreiben: genau die Noten, die der
    /// Song dort spielt (Zufall, Wahrscheinlichkeit, Ratchets, Humanize einmal gewürfelt, wie im Export), an derselben
    /// Lage und auf demselben Ausgang. Die Zeile ist danach in diesem Abschnitt leer. Ein Undo-Schritt.
    /// Rechnet den Song bis zum Ende dieses Abschnitts (Würfelfolge und durchlaufende Zyklen wie im Export).
    @discardableResult
    func rollOutClip(row: UUID, scene: Int, actionName: String) -> TrackData? {
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        guard arrangementModel == nil else { showTransportHint(s.arrangementLinearOnly); return nil }   // Z2a-3a
        guard song.scenes.indices.contains(scene) else { showTransportHint(s.rollOutNeedsSong); return nil }   // Fokus sperrt nicht (A3)
        // Song mit Bereichen (L3b, Codex 83-7): das Leeren der Zelle ist eine Stillstandsänderung — vor jeder Änderung
        // prüfen, damit nie die Region geschrieben und die Zelle stehen gelassen wird.
        guard !song.hasWindows || canChangeMeter else { showTransportHint(s.songWindowsStopped); return nil }
        // Mehrere Quellen in der Zeile (R1c, Codex 91-7): das Ausrollen leert die ganze Zelle und schreibt unter einem
        // Ausgang — bis zu Befehlen je Region abgelehnt, statt eine zweite Quelle mitzulöschen.
        guard (song.scenes[scene].cell(for: row)?.sources.count ?? 1) <= 1 else { showTransportHint(s.rollOutNotPossible); return nil }
        let layout = arrangementLayout()
        guard let si = layout.sections.firstIndex(where: { $0.scene == scene }),
              let cell = layout.cells[si].first(where: { $0.row == row }),
              let src = track(withID: cell.trackID), src.lane.kind != .cc, !src.isAudioLoop else {
            showTransportHint(s.rollOutNotPossible); return nil
        }
        // Lage der übrigen Clips (Codex 94-2): ohne diese Zelle darf sich kein anderer Abschnitt ändern — läuft der Clip
        // in den folgenden Abschnitt weiter, begänne er dort sonst neu und verschöbe seine Noten.
        let rest = ArrangementLayout.build(song: rolledOutSong(row: row, scene: scene), patterns: patterns,
                                           fallbackPattern: currentPatternIndex)
        guard rest.cells.count == layout.cells.count,
              rest.cells.indices.allSatisfy({ $0 == si || rest.cells[$0] == layout.cells[$0] }) else {
            showTransportHint(s.rollOutWouldShift); return nil
        }
        let sec = layout.sections[si]
        // Über das Abschnittsende hinaus rechnen (Codex 95-2): ein verspäteter Anschlag mit Ausgabepuls im Abschnitt klingt
        // erst danach. Folgt ein Abschnitt, wird er mitgerechnet (Notenbuch wie live), sonst ein stiller Nachlauf.
        let last = si + 1 >= layout.sections.count
        let x = logicRenderJob(focusRow: row, through: last ? si : si + 1, tail: last ? sec.pulses : 0)()
        let from = sec.startPulse * MIDITime.ticksPerPulse, to = from + sec.pulses * MIDITime.ticksPerPulse
        // Zuordnung über den Ausgabepuls (Codex 94-3): eine vorgezogene Note des Abschnitts gehört dazu, eine verspätete
        // des vorigen nicht. Die Region reicht bis an die tatsächlich klingenden Noten (lineare Spuren spielen ohne Versatz).
        let own = x.lanes.filter { $0.row == row }.flatMap(\.notes)
            .filter { $0.emit >= sec.startPulse && $0.emit < sec.startPulse + sec.pulses }
        let start = min(from, own.map(\.tick).min() ?? from)
        let end = max(to, (own.map(\.tick).max() ?? 0) + 1)
        let notes = own
            .map { MIDINote(start: $0.tick - start, length: max(1, min($0.length, end - $0.tick)), pitch: $0.pitch,
                            velocity: max(1, min(127, $0.velocity))) }
            .sorted { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
        guard notes.count <= MIDITime.maxNotesPerRegion else { showTransportHint(s.midiLimitReached); return nil }
        let region = MIDIRegion(name: src.name, start: start, length: end - start, notes: notes)
        // Song mit Bereichen (L3b, Codex 83-7/85-1): Region schreiben und Zelle leeren gehören unter einen ruhenden
        // Transport — ein EXT-Start zwischen Prüfung und Schreiben ließe sonst Quelle und Kopie spielen.
        guard song.hasWindows else { return writeRollOut(region, src: src, row: row, scene: scene, actionName: actionName) }
        var result: TrackData?
        guard withQuiescentTransport(rearmExternal: true, {
            result = writeRollOut(region, src: src, row: row, scene: scene, actionName: actionName)
        }) else { showTransportHint(s.songWindowsStopped); return nil }
        return result
    }

    private func writeRollOut(_ region: MIDIRegion, src: TrackData, row: UUID, scene: Int, actionName: String) -> TrackData? {
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        guard arrangementModel == nil else { showTransportHint(s.arrangementLinearOnly); return nil }
        let from = region.start, to = region.start + region.length
        // Ziel: eine lineare Spur gleichen Namens und Ausgangs, die dort frei ist; sonst eine neue.
        let um = undoManager
        um?.beginUndoGrouping()
        defer { um?.setActionName(actionName); um?.endUndoGrouping() }
        var target = linearMIDI.tracks.first { t in
            t.name == src.name && t.output == src.output && t.midiChannel == src.midiChannel
                && !t.lane.regions.contains { $0.start < to && from < $0.end }
                && t.lane.regions.count < MIDITime.maxRegionsPerLane
        }
        if target == nil {
            guard let t = addLinearMIDITrackUndoable(actionName: actionName) else { showTransportHint(s.midiLimitReached); return nil }
            t.name = src.name
            t.output = src.output
            t.midiChannel = src.midiChannel
            t.colorIndex = src.colorIndex
            target = t
        }
        guard let t = target else { return nil }
        ModelWriter().apply(.setRegions(trackID: t.id, old: t.lane.regions, new: t.lane.regions + [region], actionName: actionName),
                            to: t, undoManager: um)
        setSongUndoable(rolledOutSong(row: row, scene: scene), actionName: actionName)
        return t
    }

    /// Song nach dem Ausrollen: Zeile im Abschnitt leer (wie „Leer“ im Zelleditor), Phase bleibt.
    private func rolledOutSong(row: UUID, scene: Int) -> Song {
        var new = song
        let old = new.scenes[scene].cell(for: row)
        new.scenes[scene].rows.removeAll { $0.row == row }
        new.scenes[scene].rows.append(SongRowCell(row: row, pattern: -1, phase: old?.phase))
        return new
    }

    // MARK: Region als Zyklus (v1.20.231, Etappe 5)

    /// Gegenstück zum Ausrollen: eine Region der linearen Spur wird Inhalt einer neuen Pattern-MIDI-Spur und spielt als
    /// Clip im Abschnitt, an dessen Anfang sie liegt, als Schleife ihrer Länge. Die neue Zeile übernimmt Name, Ausgang,
    /// Kanal und Farbe; sie spielt nur in diesem Abschnitt (in den übrigen Szenen leer). Die Region verlässt die lineare
    /// Spur. Ein Undo-Schritt. Rückgabe: die neue Zeile.
    @discardableResult
    func regionToCycle(track trackID: UUID, region regionID: UUID, actionName: String) -> UUID? {
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        guard arrangementModel == nil else { showTransportHint(s.arrangementLinearOnly); return nil }
        guard let t = linearMIDI.tracks.first(where: { $0.id == trackID }),
              let region = t.lane.regions.first(where: { $0.id == regionID }) else { return nil }
        guard !song.scenes.isEmpty else { showTransportHint(s.rollOutNeedsSong); return nil }   // Fokus sperrt nicht (A3)
        // Eine laufende Aufnahme besitzt die Regionen der Spur (Codex R15-03).
        guard t.lane.regionsFree(for: self) else { showTransportHint(s.midiTrackRecording); return nil }
        let layout = arrangementLayout()
        guard let sec = layout.sections.first(where: { $0.startPulse * MIDITime.ticksPerPulse == region.start }),
              song.scenes.indices.contains(sec.scene) else {
            showTransportHint(s.regionToCycleNeedsSectionStart); return nil
        }
        let sixteenths = (region.length + MIDITime.ticksPerSixteenth - 1) / MIDITime.ticksPerSixteenth
        guard sixteenths <= MIDITime.maxLoopSixteenths else { showTransportHint(s.regionToCycleTooLong); return nil }
        // Ragt die Region über ihren Abschnitt hinaus, fielen die Töne dahinter weg (Codex R15-06): abgewiesen.
        guard region.end <= (sec.startPulse + sec.pulses) * MIDITime.ticksPerPulse else {
            showTransportHint(s.regionToCycleBeyondSection); return nil
        }
        let pattern = song.scenes[sec.scene].pattern
        guard patterns.indices.contains(pattern) else { showTransportHint(s.rollOutNotPossible); return nil }
        let target = patterns[pattern]
        var cycle = region
        cycle.id = UUID()
        cycle.start = 0
        // Nur im Stillstand (Codex R15-02): Struktur, Song und Regionen ändern sich in mehreren Schritten; ein Tick
        // dazwischen spielte dieselbe Note linear und aus dem Zyklus. Undo/Redo der Gruppe ebenso (Transportvertrag).
        var row: UUID?
        let ran = withQuiescentTransport(rearmExternal: true) {
            let um = undoManager
            um?.beginUndoGrouping()
            (um as? DocumentUndoManager)?.noteNeedsQuiet()
            defer { um?.setActionName(actionName); um?.endUndoGrouping() }
            guard let r = addTrackUndoable(kind: .midi, actionName: actionName, configure: { p, n in
                n.name = t.name
                n.output = t.output
                n.midiChannel = t.midiChannel
                n.colorIndex = t.colorIndex
                // Hörzustand der Spur (Codex R15-07): stumm bleibt stumm, Solo bleibt Solo.
                n.isMuted = t.isMuted
                n.isSolo = t.isSolo
                if p === target {
                    n.lane.stepLengthNumerator = max(1, sixteenths)
                    n.lane.stepLengthDenominator = 1
                    n.lane.regions = [cycle]
                }
            }) else { showTransportHint(s.midiLimitReached); return }
            // Die neue Zeile spielt nur im Ziel-Abschnitt, dort „Ab Clip“ (der Zyklus beginnt am Abschnittsanfang,
            // auch wenn der Song „Durchlaufend“ vorgibt, Codex R15-05); in allen anderen Szenen leer.
            var new = song
            for i in new.scenes.indices {
                new.scenes[i].rows.removeAll { $0.row == r }
                new.scenes[i].rows.append(SongRowCell(row: r, pattern: i == sec.scene ? pattern : -1,
                                                      phase: i == sec.scene ? .clip : nil))
            }
            setSongUndoable(new, actionName: actionName)
            ModelWriter().apply(.setRegions(trackID: t.id, old: t.lane.regions,
                                            new: t.lane.regions.filter { $0.id != regionID }, actionName: actionName),
                                to: t, undoManager: um)
            row = r
        }
        guard ran else { showTransportHint(s.regionToCycleStopFirst); return nil }
        return row
    }
}
