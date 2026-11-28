import Foundation
import Combine

// MARK: - Projektversionen / Total Recall (v1.20.78)
//
// Vollständige Stände des Projekts (dieselben Bytes wie beim Speichern: Patterns, Song, Rack mit
// Klangzustand der Plug-ins, Effekte, Mixer, Loops), automatisch vor jeder Übernahme durch den
// KI-Assistenten und vor jedem Wiederherstellen, dazu von Hand. Ein Verzeichnis für alle Projekte
// (`~/Library/Application Support/FIRSTofFIFTH/Versionen`), Liste in `index.json`, die ältesten
// fallen nach `limit` weg. Schreiben im Hintergrund, Liste auf Main.

struct ProjectVersion: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let date: Date
    /// Anlass, z. B. „vor KI: dunkler Bass in Pattern B“.
    let title: String
    /// Projektname bzw. Datei zur Zeit der Sicherung (nil = ungesichertes Projekt).
    let project: String
    let path: String?
    let file: String
    let bytes: Int
}

final class ProjectVersions: ObservableObject {
    /// Unter Tests ein eigener Ordner auf Zeit: Tests schreiben nie in die echten Versionen.
    static let shared = ProjectVersions(folder: isTesting
        ? FileManager.default.temporaryDirectory.appendingPathComponent("fof-versions-tests-\(ProcessInfo.processInfo.processIdentifier)")
        : defaultFolder)
    static var isTesting: Bool { ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || NSClassFromString("XCTestCase") != nil }
    static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FIRSTofFIFTH/Versionen", isDirectory: true)
    }
    static let defaultLimit = 100

    @Published private(set) var versions: [ProjectVersion] = []
    let folder: URL
    let limit: Int
    private let io = DispatchQueue(label: "com.firstoffifth.versions", qos: .utility)

    init(folder: URL = ProjectVersions.defaultFolder, limit: Int = ProjectVersions.defaultLimit) {
        self.folder = folder; self.limit = max(1, limit)
        versions = Self.readIndex(folder)
    }

    private static func readIndex(_ folder: URL) -> [ProjectVersion] {
        guard let d = try? Data(contentsOf: folder.appendingPathComponent("index.json")) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return ((try? dec.decode([ProjectVersion].self, from: d)) ?? [])
            .filter { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0.file).path) }
            .sorted { $0.date > $1.date }
    }

    /// Main: legt einen Stand ab. `done(true)` auf Main, wenn Datei und Liste geschrieben sind.
    func add(_ data: Data, title: String, project: String, path: String?, done: ((Bool) -> Void)? = nil) {
        let id = UUID(), date = Date()
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
        let file = "\(f.string(from: date))-\(id.uuidString.prefix(8)).fof"
        let v = ProjectVersion(id: id, date: date, title: String(title.prefix(120)), project: project, path: path,
                               file: file, bytes: data.count)
        var list = [v] + versions
        let dropped = list.count > limit ? Array(list[limit...]) : []
        list = Array(list.prefix(limit))
        versions = list
        let folder = folder
        io.async {
            var ok = true
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: folder.appendingPathComponent(file), options: .atomic)
                let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted]
                try enc.encode(list).write(to: folder.appendingPathComponent("index.json"), options: .atomic)
                for d in dropped { try? FileManager.default.removeItem(at: folder.appendingPathComponent(d.file)) }
            } catch { ok = false }
            DispatchQueue.main.async {
                if !ok { self.versions.removeAll { $0.id == id } }
                done?(ok)
            }
        }
    }

    /// Main: Daten eines Stands (klein genug für Main: eine Projektdatei).
    func data(of v: ProjectVersion) -> Data? {
        try? Data(contentsOf: folder.appendingPathComponent(v.file))
    }

    /// Main: einen Stand löschen.
    func remove(_ v: ProjectVersion) {
        versions.removeAll { $0.id == v.id }
        let list = versions, folder = folder
        io.async {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(v.file))
            let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.prettyPrinted]
            try? enc.encode(list).write(to: folder.appendingPathComponent("index.json"), options: .atomic)
        }
    }

    #if DEBUG
    /// Tests: warten, bis alle Schreibaufträge erledigt sind.
    func _drain() { io.sync {} }
    #endif
}
