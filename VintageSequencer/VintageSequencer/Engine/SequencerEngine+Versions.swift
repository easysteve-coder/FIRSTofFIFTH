import Foundation

// MARK: - Versionen sichern und wiederherstellen (v1.20.78, Total Recall)

extension SequencerEngine {
    /// Name des Projekts für die Versionsliste.
    var versionProjectName: String {
        currentPresetURL?.deletingPathExtension().lastPathComponent ?? strings.versionUntitled
    }

    /// Ganzen Stand als Version ablegen (dieselben Bytes wie Speichern). `done` auf Main.
    func saveVersion(title: String, done: ((Bool) -> Void)? = nil) {
        let project = versionProjectName, path = currentPresetURL?.path
        flushAutomationSessions(keepOpen: true)            // laufender Automationsdurchgang gehört dazu (R21-06)
        saveDataAsync { [weak self] data in
            guard let self, let data else { done?(false); return }
            self.projectVersions.add(data, title: title, project: project, path: path, done: done)
        }
    }

    /// Stand wiederherstellen: erst den jetzigen als Version sichern (Rückweg), dann laden wie eine
    /// Datei. Danach gilt das Projekt als geändert; die Datei der Version bleibt zugeordnet, wenn es
    /// sie noch gibt. `done(false)`: Sicherung oder Laden gescheitert, nichts ersetzt.
    func restoreVersion(_ v: ProjectVersion, done: ((Bool) -> Void)? = nil) {
        // Eine laufende Aufnahme der linearen Spuren erst abschließen (R9f-01). Der Auftrag gilt für das Dokument,
        // in dem er begann — auch über die Wartezeit (R9i-06).
        let document = documentEpoch
        guard !rack.linear.isRecording else {
            let started = rack.linear.settle { [weak self] ok in
                guard let self, self.documentEpoch == document, ok || self.confirmUnsettledRecording() else {
                    done?(false); return
                }
                self.restoreVersionNow(v, document: document, done: done)
            }
            if !started { done?(false) }                         // Abschluss läuft schon: genau eine Antwort (R9g-01)
            return
        }
        restoreVersionNow(v, document: document, done: done)
    }

    private func restoreVersionNow(_ v: ProjectVersion, document: Int, done: ((Bool) -> Void)?) {
        guard !performanceBlocksReplacement() else { done?(false); return }   // vor der Rückwegsicherung (R36-04)
        guard settleMIDIRecordingForReplacement() else { done?(false); return }
        guard let data = projectVersions.data(of: v) else {
            lastErrorMessage = strings.versionMissing; done?(false); return
        }
        // Vor der Rückwegsicherung lesbar prüfen (Codex 92-3): sonst verdrängte die Sicherung den gewählten Stand aus dem
        // Index, bevor das Laden ihn ablehnt.
        // Vollständig vorbereitet (Codex 125-4): auch Arrangement, Spurplätze und Naht, nicht nur lesbar.
        guard let prepared = prepareProject(data) else { done?(false); return }
        // Ersetzt wird nur genau der gesicherte Stand: dasselbe Dokument, keine Änderung seither (auch kein
        // inzwischen eingesetzter Take, R9h-02) und keine danach begonnene Aufnahme (R9g-01, R9h-06).
        flushAutomationSessions(keepOpen: true)            // vor dem Epochenstand, die Rückwegsicherung ändert nichts mehr
        let epoch = presetEditorState.changeEpoch
        guard documentEpoch == document else { done?(false); return }
        saveVersion(title: strings.versionBeforeRestore(v.title)) { [weak self] ok in
            guard let self, ok else { done?(false); return }
            guard self.documentEpoch == document, self.presetEditorState.changeEpoch == epoch,
                  !self.rack.linear.busyBeyondAccepted else {
                self.lastErrorMessage = self.strings.versionChangedMeanwhile; done?(false); return
            }
            guard self.installPreparedProject(prepared) else { done?(false); return }
            let url = v.path.map { URL(fileURLWithPath: $0) }
            self.currentPresetURL = url.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
            self.hasUnsavedChanges = true
            done?(true)
        }
    }
}
