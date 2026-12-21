import Foundation

// MARK: - Play folgt dem Fokus (Plan A3, v1.20.368)
//
// Ob Play den Song oder die Pattern-Schleife spielt, folgt dem Bereich, in den zuletzt geklickt wurde: Arrangement →
// Song, Pattern-Editor → Schleife des gezeigten Patterns. Gespeichert bleibt es als `Song.enabled` (letzter Fokus),
// damit Datei, Planer, Snapshot und Tick unverändert einen Wert lesen. Der Fokus erzeugt keinen Song-Befehl und keinen
// Undo-Schritt (Codex A-1); Inhaltsänderungen, Undo/Redo und Performance-Übernahmen behalten den gültigen Modus.
// Gewechselt wird nur im Stillstand unter Besitz des ruhenden Transports samt EXT-Neuvorbereitung (Codex A-2). Im Lauf
// bleibt der Wunsch stehen und gilt ab dem Stoppabschluss, unter dessen Besitz vor der Vorbereitung des Folgestarts.

extension SequencerEngine {

    /// Vom `WorkspaceState` gemeldeter Fokuswechsel.
    func focusDidChange(to area: WorkspaceState.Area) {
        let wantsSong = area == .arrangement || hasLinearContent
        // Editor-Fokus zeigt, was dort zu sehen ist: die Schleife spielt das gezeigte Pattern.
        pendingFocusSong = wantsSong
        applyPendingFocusMode()
    }

    /// Lineares Audio oder MIDI liegt auf der Zeitachse (v1.20.476, Stephan): dann spielt Play immer das Stück von vorn
    /// bis zum Ende (Begleitspur zum Üben), unabhängig vom Fokus; Patterns laufen nur dort, wo sie arrangiert sind.
    var hasLinearContent: Bool { linearContentEnd(song) > 0 }

    /// Nach einer Änderung der Zeitachse den Modus neu bestimmen (Inhalt kam hinzu oder ist weg). Main, außerhalb eines
    /// Besitzes (eigener Durchlauf, weil `timelineInputsChanged` auch unter Besitz gerufen wird).
    func refreshFocusModeForTimeline() {
        guard !isPlaying, bouncePlan == nil else { return }
        let wantsSong = workspaceState.focus == .arrangement || hasLinearContent
        guard wantsSong != song.enabled else { return }
        pendingFocusSong = wantsSong
        applyPendingFocusMode()
    }

    /// Wunsch im Stillstand übernehmen; im Lauf oder ohne Besitz stehen lassen (Stoppabschluss übernimmt ihn).
    func applyPendingFocusMode() {
        guard let wantsSong = pendingFocusSong else { return }
        let patternTarget = wantsSong ? nil : editedPatternIndex
        guard song.enabled != wantsSong || (patternTarget.map { $0 != currentPatternIndex } ?? false) else {
            pendingFocusSong = nil; return
        }
        guard !isPlaying else { return }
        // Besitz kann kurz abgewiesen werden (eine überlappende, abgewiesene Eintrittsprobe hält `activeTick` für
        // Mikrosekunden). Gleich hier erneut versuchen, ohne Wartezeit, in der ein EXT-Start die alte Vorbereitung
        // spielen könnte (Codex 98-2/99).
        for _ in 0..<64 {
            if withQuiescentTransport(rearmExternal: true, { applyFocusModeOwned(wantsSong) }) { pendingFocusSong = nil; return }
            if isPlaying { return }                      // ein Start hat gewonnen: der Stoppabschluss übernimmt
            sched_yield()
        }
        // Nicht zu bekommen: Fokuswahl sichtbar zurücknehmen statt einen veralteten Start stehen zu lassen.
        pendingFocusSong = nil
        workspaceState.setFocusQuietly(song.enabled ? .arrangement : .editor)
        showTransportHint(strings.focusNotTaken)
    }

    /// Unter bestehendem Besitz des ruhenden Transports (Stillstand oder Stoppabschluss): Modus und, bei Editor-Fokus,
    /// das spielende Pattern auf das gezeigte setzen. Kein Undo, keine ungesicherte Änderung (nur Bedienzustand).
    func applyFocusModeOwned(_ wantsSong: Bool) {
        let meterBefore = timeSignature, patternBefore = currentPatternIndex, activeBefore = playSong.isActive
        if !wantsSong, editedPatternIndex != currentPatternIndex { applyPatternSwitchForFocus(editedPatternIndex) }
        if song.enabled != wantsSong {
            var s = song
            s.enabled = wantsSong
            songState.song = s
        }
        syncMeter()
        // Scharfe Loop-Spur (Codex 98-1): sie ist an Taktlänge und Kanal des bisher Spielenden gebunden. Wechselt, was
        // spielt, wird sie entschärft (wie bei einer Taktartänderung).
        // Im Arrangement zählt, was spielt (Codex 128-2): `playSong`, dazu Kanal und Taktarten des neuen Ziels.
        if loopRecordingBusy, playSong.isActive != activeBefore || currentPatternIndex != patternBefore
            || timeSignature != meterBefore || !loopTargetsPlay || !loopRecordingFitsPlayback {
            disarmLoopRecordingForFocus(hint: strings.loopDisarmedPlayTarget)
        }
        // Scharfe MIDI-Spur (Codex 98-5): nur, wenn sie im neuen Modus spielt.
        _midiRecorder?.structureDidChange()
        publishSnapshot()
    }

    /// Im Stoppabschluss vor der Vorbereitung des Folgestarts (Main besitzt den Transport bereits).
    func takePendingFocusModeAtStop() {
        guard let wantsSong = pendingFocusSong else { return }
        pendingFocusSong = nil
        applyFocusModeOwned(wantsSong)
    }

    /// Song für die Datei (Codex 98-7): ein im Lauf gewählter, noch nicht übernommener Fokus ist der zuletzt gewählte Modus.
    var songForSaving: Song {
        guard let wantsSong = pendingFocusSong, song.enabled != wantsSong else { return song }
        var s = song
        s.enabled = wantsSong
        return s
    }

    /// Play im Arrangement ohne Abschnitt und ohne lineare Spur: Pattern-Schleife mit Hinweis (Entscheidung Stephan
    /// 14.12.2026). Mit linearem Inhalt spielt die Zeitachse (Z1a).
    func hintIfSongHasNoSection() {
        if workspaceState.focus == .arrangement, workspaceState.showsArrangement, song.scenes.isEmpty, !playSong.isActive {
            showTransportHint(strings.songHasNoSection, beep: false)
        }
    }

    // MARK: Mitlauf (Plan A5)

    static let catchKey = "editorCatch"

    /// Mitlauf eingeschaltet (je Rechner, Vorgabe an).
    var catchEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.catchKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.catchKey) }
    }

    /// Der Editor folgt dem Song, auch wenn er ein anderes Pattern zeigt: Mitlauf an, Song läuft, Fokus im Arrangement.
    var catchesPlayback: Bool {
        catchEnabled && isPlaying && workspaceState.focus == .arrangement && playSong.isActive
    }

    /// Ein Wechsel des spielenden Patterns nimmt den Editor mit (Setter und Gestenabbruch aus derselben Regel, Codex 98-4):
    /// beim Mitlauf; sonst nur, wenn er das spielende Pattern zeigt — aber nie im Song mit Fokus im Editor (dort bleibt
    /// die Bearbeitung stehen, auch über Abschnittsgrenzen und den Stopp hinweg).
    var editorTakesPlaybackSwitch: Bool {
        if catchesPlayback { return true }
        if workspaceState.focus == .editor, playSong.isActive { return false }
        return editedPatternIndex == currentPatternIndex
    }
}
