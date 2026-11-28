import Foundation

// MARK: - Ohne Sandbox (v1.20.26)
//
// Stephan: „diese Meldung bitte endgültig deaktivieren" (Systemdialog „Für die gewünschte(n)
// Audiounit(s) müssen die Sicherheitseinstellungen für FIRSTofFIFTH gesenkt werden"). Der Dialog
// gehört zur Sandbox-Ausnahme `temporary-exception.audio-unit-host`; macOS merkt sich die
// Zustimmung je Code-Hash, also nach jeder neuen Version erneut. Ohne die Ausnahme lädt ein nicht
// sandbox-sicheres Plug-in wie Odin2 gar nicht (gemessen: `userCanceledErr`). FoF läuft deshalb
// ab v1.20.26 ohne Sandbox, wie Logic. Plug-ins laden weiter out-of-process.

/// Lesezeichen, die mit und ohne Sandbox gelten: zuerst mit Sicherheitsbereich (ältere, in der
/// Sandbox angelegte Lesezeichen), sonst einfach.
enum Bookmarks {
    static func resolve(_ data: Data, stale: inout Bool) -> URL? {
        if let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope,
                              relativeTo: nil, bookmarkDataIsStale: &stale) { return url }
        return try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
    }

    static func make(_ url: URL, readOnly: Bool = false) -> Data? {
        let scope: URL.BookmarkCreationOptions = readOnly ? [.withSecurityScope, .securityScopeAllowOnlyReadAccess]
                                                          : .withSecurityScope
        if let d = try? url.bookmarkData(options: scope, includingResourceValuesForKeys: nil, relativeTo: nil) { return d }
        return try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }
}

/// Übernimmt beim ersten Start ohne Sandbox Einstellungen und Notizen aus dem früheren
/// Sandbox-Ordner (`~/Library/Containers/<Kennung>/Data`). Einmalig; Werte des Containers haben
/// Vorrang vor einer älteren Einstellungsdatei aus der Zeit vor der Sandbox.
enum SandboxMigration {
    static let doneKey = "migratedFromSandbox"

    static var isSandboxed: Bool { ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil }

    static func run(defaults: UserDefaults = .standard,
                    bundleID: String = Bundle.main.bundleIdentifier ?? "com.firstoffifth.sequencer",
                    home: URL = FileManager.default.homeDirectoryForCurrentUser,
                    appSupport: URL? = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first) {
        guard !isSandboxed, !defaults.bool(forKey: doneKey) else { return }
        let data = home.appendingPathComponent("Library/Containers/\(bundleID)/Data")
        let prefs = data.appendingPathComponent("Library/Preferences/\(bundleID).plist")
        if let old = NSDictionary(contentsOf: prefs) as? [String: Any] {
            for (k, v) in old where !k.hasPrefix("NS") && !k.hasPrefix("com.apple") { defaults.set(v, forKey: k) }
        }
        if let appSupport {
            let from = data.appendingPathComponent("Library/Application Support/FIRSTofFIFTH/notes.json")
            let dir = appSupport.appendingPathComponent("FIRSTofFIFTH", isDirectory: true)
            let to = dir.appendingPathComponent("notes.json")
            if FileManager.default.fileExists(atPath: from.path), !FileManager.default.fileExists(atPath: to.path) {
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try? FileManager.default.copyItem(at: from, to: to)
            }
        }
        defaults.set(true, forKey: doneKey)
    }
}
