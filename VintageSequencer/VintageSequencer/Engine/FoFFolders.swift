import Foundation

// MARK: - FoF-Ordner (v1.20.157)
//
// Stephan: „Standard-Ordner für FoF-Dateien, gerade ein riesiges Durcheinander“. Ein Ordner für
// alles, was FoF schreibt (voreingestellt `Dokumente/FIRSTofFIFTH`, in den Einstellungen wählbar),
// mit Unterordnern je Art. Dateidialoge starten dort statt im zuletzt benutzten Ordner. Unterordner
// entstehen erst, wenn sie gebraucht werden; nichts wird verschoben.

enum FoFFolders {
    static let rootKey = "fofFolderPath"

    enum Kind: CaseIterable {
        case projects, loops, logic, audio, strips
        /// Name des Unterordners je Sprache; ein vorhandener Ordner in der anderen Sprache gilt weiter.
        var names: (en: String, de: String) {
            switch self {
            case .strips:   return ("Channel Strips", "Kanalzüge")
            case .projects: return ("Projects", "Projekte")
            case .loops:    return ("Loops", "Loops")
            case .logic:    return ("Logic Export", "Logic-Export")
            case .audio:    return ("Audio Files", "Audiodateien")   // lineare Spuren (v1.20.175)
            }
        }
    }

    static var defaultRoot: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents")
        return docs.appendingPathComponent("FIRSTofFIFTH", isDirectory: true)
    }

    static func root(_ defaults: UserDefaults = .standard) -> URL {
        if let p = defaults.string(forKey: rootKey), !p.isEmpty { return URL(fileURLWithPath: p, isDirectory: true) }
        return defaultRoot
    }

    static func setRoot(_ url: URL?, _ defaults: UserDefaults = .standard) {
        if let url, url.standardizedFileURL.path != defaultRoot.standardizedFileURL.path {
            defaults.set(url.standardizedFileURL.path, forKey: rootKey)
        } else {
            defaults.removeObject(forKey: rootKey)
        }
    }

    /// Unterordner einer Art (angelegt, falls er fehlt). Scheitert das Anlegen, der FoF-Ordner selbst
    /// oder nil (Dialog dann wie bisher).
    static func folder(_ kind: Kind, german: Bool, defaults: UserDefaults = .standard,
                       fm: FileManager = .default) -> URL? {
        let base = root(defaults)
        for name in [kind.names.en, kind.names.de] {
            let u = base.appendingPathComponent(name, isDirectory: true)
            var dir: ObjCBool = false
            if fm.fileExists(atPath: u.path, isDirectory: &dir), dir.boolValue { return u }
        }
        let u = base.appendingPathComponent(german ? kind.names.de : kind.names.en, isDirectory: true)
        if (try? fm.createDirectory(at: u, withIntermediateDirectories: true)) != nil { return u }
        var dir: ObjCBool = false
        return fm.fileExists(atPath: base.path, isDirectory: &dir) && dir.boolValue ? base : nil
    }

    /// Startordner eines Dialogs: liegt `current` (z. B. das offene Projekt) im FoF-Ordner, dessen
    /// Ordner, sonst der Unterordner der Art.
    static func start(_ kind: Kind, near current: URL?, german: Bool, defaults: UserDefaults = .standard) -> URL? {
        if let current, contains(current, defaults) { return current.deletingLastPathComponent() }
        return folder(kind, german: german, defaults: defaults)
    }

    static func contains(_ url: URL, _ defaults: UserDefaults = .standard) -> Bool {
        let base = root(defaults).standardizedFileURL.resolvingSymlinksInPath().path
        let p = url.standardizedFileURL.resolvingSymlinksInPath().path
        return p.hasPrefix(base.hasSuffix("/") ? base : base + "/")
    }

    static var german: Bool { UserDefaults.standard.string(forKey: "appLanguage") == "de" }
}
