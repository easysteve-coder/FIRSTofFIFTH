import Foundation
import Testing
@testable import VintageSequencer

/// v1.20.474: alte Diagnose-Dateien verschwinden nach 7 Tagen, andere Dateien und die laufende bleiben.
struct AudioDiagnosticsPruneTests {
    @Test func removesOnlyOldJSONL() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("fof-prune-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let now = Date()
        func file(_ name: String, daysOld: Double) throws -> URL {
            let u = dir.appendingPathComponent(name)
            try Data("x".utf8).write(to: u)
            try fm.setAttributes([.modificationDate: now.addingTimeInterval(-daysOld * 86_400)], ofItemAtPath: u.path)
            return u
        }
        let old = try file("audio-old.jsonl", daysOld: 8)
        let fresh = try file("audio-fresh.jsonl", daysOld: 1)
        let other = try file("notes.txt", daysOld: 8)
        let current = try file("audio-current.jsonl", daysOld: 9)
        let removed = AudioDiagnostics.pruneOld(in: dir, olderThan: 7 * 86_400, now: now, keep: current)
        #expect(removed.map(\.lastPathComponent) == [old.lastPathComponent])
        #expect(!fm.fileExists(atPath: old.path))
        #expect(fm.fileExists(atPath: fresh.path) && fm.fileExists(atPath: other.path) && fm.fileExists(atPath: current.path))
    }
}
