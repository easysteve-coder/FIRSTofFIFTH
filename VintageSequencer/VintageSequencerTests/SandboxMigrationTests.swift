import Foundation
import Testing
@testable import VintageSequencer

/// Ohne Sandbox (v1.20.26): Einstellungen und Notizen aus dem früheren Container übernehmen.
struct SandboxMigrationTests {

    @Test func copiesContainerSettingsAndNotesOnce() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("mig-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let id = "test.fof.migration"
        let data = root.appendingPathComponent("home/Library/Containers/\(id)/Data")
        let prefsDir = data.appendingPathComponent("Library/Preferences")
        let notesDir = data.appendingPathComponent("Library/Application Support/FIRSTofFIFTH")
        try fm.createDirectory(at: prefsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: notesDir, withIntermediateDirectories: true)
        let old: NSDictionary = ["appLanguage": "de", "recentFiles": [Data([1, 2])], "NSWindow Frame x": "skip"]
        try #require(old.write(to: prefsDir.appendingPathComponent("\(id).plist"), atomically: true))
        try Data("[]".utf8).write(to: notesDir.appendingPathComponent("notes.json"))

        let suite = "mig-\(UUID().uuidString)"
        let d = try #require(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }
        d.set("en", forKey: "appLanguage")                       // ältere Datei vor der Sandbox
        let support = root.appendingPathComponent("support")
        SandboxMigration.run(defaults: d, bundleID: id, home: root.appendingPathComponent("home"), appSupport: support)

        if SandboxMigration.isSandboxed { return }                // Testhost in der Sandbox: nichts zu tun
        #expect(d.string(forKey: "appLanguage") == "de")          // Container hat Vorrang
        #expect((d.array(forKey: "recentFiles") as? [Data]) == [Data([1, 2])])
        #expect(d.object(forKey: "NSWindow Frame x") == nil)
        #expect(fm.fileExists(atPath: support.appendingPathComponent("FIRSTofFIFTH/notes.json").path))
        #expect(d.bool(forKey: SandboxMigration.doneKey))
        d.set("fr", forKey: "appLanguage")
        SandboxMigration.run(defaults: d, bundleID: id, home: root.appendingPathComponent("home"), appSupport: support)
        #expect(d.string(forKey: "appLanguage") == "fr")          // nur einmal
    }

    @Test func bookmarksWorkWithoutSandbox() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bm-\(UUID().uuidString).fof")
        try Data("{}".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let data = try #require(Bookmarks.make(url))
        var stale = false
        #expect(Bookmarks.resolve(data, stale: &stale)?.standardizedFileURL.path == url.standardizedFileURL.path)
    }
}
