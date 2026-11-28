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
        saveDataAsync { [weak self] data in
            guard let self, let data else { done?(false); return }
            self.projectVersions.add(data, title: title, project: project, path: path, done: done)
        }
    }

    /// Stand wiederherstellen: erst den jetzigen als Version sichern (Rückweg), dann laden wie eine
    /// Datei. Danach gilt das Projekt als geändert; die Datei der Version bleibt zugeordnet, wenn es
    /// sie noch gibt. `done(false)`: Sicherung oder Laden gescheitert, nichts ersetzt.
    func restoreVersion(_ v: ProjectVersion, done: ((Bool) -> Void)? = nil) {
        guard let data = projectVersions.data(of: v) else {
            lastErrorMessage = strings.versionMissing; done?(false); return
        }
        saveVersion(title: strings.versionBeforeRestore(v.title)) { [weak self] ok in
            guard let self, ok else { done?(false); return }
            guard self.loadData(data) else { done?(false); return }
            let url = v.path.map { URL(fileURLWithPath: $0) }
            self.currentPresetURL = url.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
            self.hasUnsavedChanges = true
            done?(true)
        }
    }
}
