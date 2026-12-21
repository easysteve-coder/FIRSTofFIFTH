import Testing
import Foundation
@testable import VintageSequencer

// v1.20.157 — FoF-Ordner: Dialoge starten im Unterordner der Art; ein offenes Projekt im Ordner bleibt
// Startpunkt; Unterordner in der anderen Sprache gelten weiter; Standard ohne gespeicherten Pfad.

@Suite struct FoFFoldersTests {
    private func sandbox() throws -> (UserDefaults, URL) {
        let name = "fof-folders-\(UUID().uuidString)"
        let d = try #require(UserDefaults(suiteName: name))
        d.removePersistentDomain(forName: name)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        FoFFolders.setRoot(dir, d)
        return (d, dir)
    }

    @Test func subfoldersAreCreatedOnDemand() throws {
        let (d, dir) = try sandbox()
        defer { try? FileManager.default.removeItem(at: dir) }
        let p = try #require(FoFFolders.folder(.projects, german: true, defaults: d))
        #expect(p.lastPathComponent == "Projekte" && p.deletingLastPathComponent().standardizedFileURL.path == dir.standardizedFileURL.path)
        #expect(FileManager.default.fileExists(atPath: p.path))
        // Sprache gewechselt: der vorhandene Ordner gilt weiter, kein zweiter.
        #expect(FoFFolders.folder(.projects, german: false, defaults: d)?.lastPathComponent == "Projekte")
        #expect(FoFFolders.folder(.logic, german: false, defaults: d)?.lastPathComponent == "Logic Export")
    }

    @Test func openProjectInsideTheFolderStaysTheStart() throws {
        let (d, dir) = try sandbox()
        defer { try? FileManager.default.removeItem(at: dir) }
        let song = dir.appendingPathComponent("Songs/Live/a.fof")
        #expect(FoFFolders.start(.projects, near: song, german: true, defaults: d)?.path == song.deletingLastPathComponent().path)
        let outside = URL(fileURLWithPath: "/tmp/elsewhere/b.fof")
        #expect(FoFFolders.start(.projects, near: outside, german: true, defaults: d)?.lastPathComponent == "Projekte")
        // Präfix allein reicht nicht: „FIRSTofFIFTH-alt“ liegt nicht im Ordner.
        let sibling = URL(fileURLWithPath: dir.path + "-alt/c.fof")
        #expect(!FoFFolders.contains(sibling, d))
    }

    @Test func defaultRootIsStoredAsNothing() throws {
        let (d, dir) = try sandbox()
        defer { try? FileManager.default.removeItem(at: dir) }
        FoFFolders.setRoot(FoFFolders.defaultRoot, d)
        #expect(d.string(forKey: FoFFolders.rootKey) == nil)
        #expect(FoFFolders.root(d).lastPathComponent == "FIRSTofFIFTH")
    }
}
