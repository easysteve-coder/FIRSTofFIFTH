import Testing
import Foundation
@testable import VintageSequencer

// MARK: - Pattern erweitern und Versionen (v1.20.78)

@MainActor @Suite(.serialized) struct AssistantExtendTests {
    static let base = #"{"version":1,"patterns":[{"tracks":[{"name":"Kick","type":"drums","output":"midi","steps":4,"hits":"x..."},{"name":"Bass","type":"notes","output":"midi","steps":4,"note":"A1","hits":"x.x."}]}]}"#

    /// Pattern B mit Kick und Bass (über den gewöhnlichen Ersetzen-Weg).
    func engineWithBase() throws -> SequencerEngine {
        let engine = SequencerEngine()
        guard case .proposal(let p) = ProjectAssistant.check(answer: Self.base, context: engine.assistantContext(), target: .pattern(1)) else {
            throw CancellationError()
        }
        #expect(engine.adoptAssistantPattern(p.data, at: 1, fingerprint: p.fingerprint) == .adopted)
        return engine
    }

    func context(_ engine: SequencerEngine) -> AssistantContext {
        var c = engine.assistantContext()
        c.existing = engine.assistantExistingPattern(1)
        return c
    }

    @Test func existingTracksAreShownInRecipeForm() throws {
        let engine = try engineWithBase()
        let e = try #require(engine.assistantExistingPattern(1))
        #expect(e.trackNames == ["Kick", "Bass"])
        #expect(e.recipe.contains(#""hits":"x...""#) && e.recipe.contains(#""note":"A1""#) && e.recipe.contains(#""type":"drums""#))
        // Was die KI liest, ist selbst ein gültiges Rezept.
        let json = #"{"version":1,"patterns":[{"tracks":"# + e.recipe + "}]}"
        guard case .success(let c) = RecipeCompiler.compile(Data(json.utf8), context: AssistantContext(), target: .pattern(0)) else {
            Issue.record("Rezeptform nicht lesbar"); return
        }
        #expect(c.patterns[0].tracks.map(\.name) == ["Kick", "Bass"])
        #expect(c.patterns[0].tracks[1].lane.steps[2].isActive && c.patterns[0].tracks[1].lane.steps[0].notes == [33])
        let request = try #require(try? ProjectAssistant.request(wish: "Hihat dazu", context: context(engine), target: .extendPattern(1)).get())
        #expect(request.contains("EXTEND pattern B") && request.contains(e.recipe))
    }

    @Test func extendAddsReplacesAndRemovesByName() throws {
        let engine = try engineWithBase()
        let um = engine.documentUndo; um.groupsByEvent = false
        engine.undoManager = um
        let old = engine.patterns[1]
        let bassRow = old.tracks[1].row
        let json = #"{"version":1,"remove":["Kick"],"patterns":[{"tracks":[{"name":"Bass","type":"notes","output":"midi","steps":8,"note":"C2","hits":"x.x.x.x."},{"name":"Hat","type":"drums","output":"midi","steps":4,"note":42,"hits":"xxxx"}]}]}"#
        guard case .proposal(let p) = ProjectAssistant.check(answer: json, context: context(engine), target: .extendPattern(1)) else {
            Issue.record("kein Vorschlag"); return
        }
        #expect(p.removeTracks == ["Kick"])
        um.beginUndoGrouping()
        #expect(engine.adoptAssistantExtension(p.data, at: 1, fingerprint: p.fingerprint, remove: p.removeTracks) == .adopted)
        um.endUndoGrouping()
        let new = engine.patterns[1]
        #expect(new.tracks.map(\.name) == ["Bass", "Hat"])
        #expect(new.tracks[0].row == bassRow && new.tracks[0].lane.stepCount == 8)
        #expect(Set(new.tracks.map(\.row)).count == 2)
        um.undo()
        #expect(engine.patterns[1] === old)
    }

    @Test func untouchedTracksStayAsTheyAre() throws {
        let engine = try engineWithBase()
        let kick = engine.patterns[1].tracks[0]
        kick.lane.steps[3].isActive = true                   // Nutzer hat die Kick geändert …
        kick.lane.steps[3].velocity = 77
        let json = #"{"version":1,"patterns":[{"tracks":[{"name":"Hat","type":"drums","output":"midi","steps":4,"note":42,"hits":"xxxx"}]}]}"#
        guard case .proposal(let p) = ProjectAssistant.check(answer: json, context: context(engine), target: .extendPattern(1)) else {
            Issue.record("kein Vorschlag"); return
        }
        #expect(engine.adoptAssistantExtension(p.data, at: 1, fingerprint: p.fingerprint) == .adopted)
        let k = engine.patterns[1].tracks[0]                // … und das bleibt genau so
        #expect(k.name == "Kick" && k.row == kick.row && k.lane.steps[3].isActive && k.lane.steps[3].velocity == 77)
        #expect(engine.patterns[1].tracks.map(\.name) == ["Kick", "Bass", "Hat"])
    }

    @Test func aChangedPatternRefusesTheExtension() throws {
        let engine = try engineWithBase()
        let json = #"{"version":1,"patterns":[{"tracks":[{"name":"Hat","type":"drums","output":"midi","steps":4,"hits":"xxxx"}]}]}"#
        guard case .proposal(let p) = ProjectAssistant.check(answer: json, context: context(engine), target: .extendPattern(1)) else {
            Issue.record("kein Vorschlag"); return
        }
        engine.patterns[1].tracks[0].name = "Kick 2"            // inzwischen geändert
        let before = engine.patterns[1]
        #expect(engine.adoptAssistantExtension(p.data, at: 1, fingerprint: p.fingerprint) == .changed)
        #expect(engine.patterns[1] === before)
    }

    @Test func extensionRulesAreChecked() throws {
        let engine = try engineWithBase()
        func problems(_ json: String) -> String {
            if case .failure(let p) = RecipeCompiler.compile(Data(json.utf8), context: context(engine), target: .extendPattern(1)) {
                return p.lines.joined(separator: "\n")
            }
            return ""
        }
        let hat = #"{"name":"Hat","type":"drums","output":"midi","steps":4,"hits":"xxxx"}"#
        #expect(problems(#"{"version":1,"patterns":[{"timeSignature":"7/8","tracks":["# + hat + "]}]}").contains("keeps its meter"))
        #expect(problems(#"{"version":1,"remove":["Snare"],"patterns":[{"tracks":["# + hat + "]}]}").contains("\"Snare\" is not an existing track"))
        #expect(problems(#"{"version":1,"remove":["Kick"],"patterns":[{"tracks":[{"name":"Kick","type":"drums","output":"midi","steps":4,"hits":"x..."}]}]}"#)
            .contains("also listed in \"remove\""))
        #expect(problems(#"{"version":1,"patterns":[{"tracks":["# + hat + "," + hat + "]}]}").contains("only once"))
        // "remove" gibt es nur beim Erweitern.
        if case .failure(let p) = RecipeCompiler.compile(Data(#"{"version":1,"remove":["Kick"],"patterns":[{"tracks":["#.utf8) + Data(hat.utf8) + Data("]}]}".utf8),
                                                         context: AssistantContext(), target: .pattern(1)) {
            #expect(p.lines.contains { $0.contains("only when extending") })
        } else { Issue.record("remove beim Ersetzen angenommen") }
    }
}

private func tempVersions(limit: Int = 100) -> ProjectVersions {
    ProjectVersions(folder: FileManager.default.temporaryDirectory.appendingPathComponent("fof-versions-\(UUID().uuidString)"), limit: limit)
}

/// Wartet auf Main (gezählte Durchläufe), bis `done` wahr ist.
@MainActor private func wait(_ done: () -> Bool) async {
    for _ in 0..<500 where !done() { try? await Task.sleep(nanoseconds: 10_000_000) }
}

@MainActor @Suite(.serialized) struct ProjectVersionTests {
    @Test func versionsAreListedNewestFirstAndPruned() async throws {
        let store = tempVersions(limit: 2)
        defer { try? FileManager.default.removeItem(at: store.folder) }
        var finished = 0
        store.add(Data("eins".utf8), title: "1", project: "P", path: nil) { _ in finished += 1 }
        store.add(Data("zwei".utf8), title: "2", project: "P", path: nil) { _ in finished += 1 }
        store.add(Data("drei".utf8), title: "3", project: "P", path: "/x.fof") { _ in finished += 1 }
        await wait { finished == 3 }
        #expect(store.versions.map(\.title) == ["3", "2"])
        #expect(store.data(of: store.versions[0]) == Data("drei".utf8))
        let files = try FileManager.default.contentsOfDirectory(atPath: store.folder.path).filter { $0.hasSuffix(".fof") }
        #expect(files.count == 2)
        // Neu gelesen aus der Liste auf der Platte.
        #expect(ProjectVersions(folder: store.folder).versions.map(\.title) == ["3", "2"])
        store.remove(store.versions[1])
        store._drain()
        #expect(ProjectVersions(folder: store.folder).versions.map(\.title) == ["3"])
    }

    /// Architektur 12/2026 D7: ein gescheiterter Auftrag an der Grenze verliert keinen bestätigten Stand; die Liste auf
    /// Main ist danach gleich der auf der Platte.
    @Test func failedAddKeepsTheConfirmedList() async throws {
        let store = tempVersions(limit: 2)
        defer { try? FileManager.default.removeItem(at: store.folder) }
        var results: [Bool] = []
        store.add(Data("eins".utf8), title: "1", project: "P", path: nil) { results.append($0) }
        store.add(Data("zwei".utf8), title: "2", project: "P", path: nil) { results.append($0) }
        await wait { results.count == 2 }
        // Liste nicht mehr schreibbar: index.json durch einen Ordner ersetzen.
        let index = store.folder.appendingPathComponent("index.json")
        try FileManager.default.removeItem(at: index)
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: false)
        store.add(Data("drei".utf8), title: "3", project: "P", path: nil) { results.append($0) }
        await wait { results.count == 3 }
        #expect(results == [true, true, false])
        #expect(store.versions.map(\.title) == ["2", "1"], "verdrängter Stand bleibt gelistet")
        let files = try FileManager.default.contentsOfDirectory(atPath: store.folder.path).filter { $0.hasSuffix(".fof") }
        #expect(files.count == 2, "neue Datei entfernt, alte erhalten")
    }

    /// Codex 106-3: Fehler bei intakter alter Liste (Ordner schreibgeschützt). Add und Remove scheitern ohne Spuren;
    /// Anzeige, Liste auf der Platte und Neuöffnung stimmen in IDs überein.
    @Test func readOnlyFolderKeepsListAndDisplayEqual() async throws {
        let store = tempVersions(limit: 3)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.folder.path)
            try? FileManager.default.removeItem(at: store.folder)
        }
        var results: [Bool] = []
        store.add(Data("eins".utf8), title: "1", project: "P", path: nil) { results.append($0) }
        store.add(Data("zwei".utf8), title: "2", project: "P", path: nil) { results.append($0) }
        await wait { results.count == 2 }
        let ids = store.versions.map(\.id)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: store.folder.path)
        store.add(Data("drei".utf8), title: "3", project: "P", path: nil) { results.append($0) }
        store.remove(store.versions[0])
        #expect(store.versions.map(\.id) == [ids[1]], "Löschen sofort aus der Anzeige")
        await wait { results.count == 3 }
        store._drain()
        await wait { store.versions.count == 2 }
        #expect(results == [true, true, false])
        #expect(store.versions.map(\.id) == ids, "gescheitertes Löschen stellt den Stand wieder her")
        #expect(ProjectVersions(folder: store.folder).versions.map(\.id) == ids, "Platte gleich Anzeige")
    }

    @Test func restoreBringsTheWholeStateBackAndKeepsAWayBack() async throws {
        let engine = SequencerEngine()
        engine.projectVersions = tempVersions()
        defer { try? FileManager.default.removeItem(at: engine.projectVersions.folder) }
        engine.bpm = 101
        engine.patterns[0].tracks[0].name = "Vorher"
        var saved: Bool?
        engine.saveVersion(title: "Stand A") { saved = $0 }
        await wait { saved != nil }
        #expect(saved == true)
        engine.bpm = 140
        engine.patterns[0].tracks[0].name = "Nachher"
        let v = try #require(engine.projectVersions.versions.first)
        var restored: Bool?
        engine.restoreVersion(v) { restored = $0 }
        await wait { restored != nil }
        #expect(restored == true)
        #expect(engine.bpm == 101 && engine.patterns[0].tracks[0].name == "Vorher")
        #expect(engine.hasUnsavedChanges)
        // Der Stand vor dem Wiederherstellen ist selbst eine Version.
        let back = try #require(engine.projectVersions.versions.first)
        #expect(back.title.contains("Stand A") && engine.projectVersions.versions.count == 2)
    }

    @Test func assistantAdoptSavesAVersionFirst() async throws {
        let engine = SequencerEngine()
        engine.projectVersions = tempVersions()
        defer { try? FileManager.default.removeItem(at: engine.projectVersions.folder) }
        let name = "fof-versions-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        d.set(AssistantModel.Route.claudeCode.rawValue, forKey: AssistantModel.routeKey)
        d.set("de", forKey: "appLanguage")
        let answer = #"{"version":1,"patterns":[{"tracks":[{"name":"Kick","type":"drums","output":"midi","steps":4,"hits":"x..."}]}]}"#
        let model = AssistantModel(engine: engine, defaults: d, sender: { _, _ in answer }, statusChecker: { _ in .ready }, copy: { _ in })
        model.target = .pattern(2)
        model.wish = "Kick in C"
        model.submit()
        await wait { model.state == .proposal }
        #expect(model.canAdopt)
        let before = engine.patterns[2]
        model.adopt()
        await wait { model.state != .adopting }
        #expect(engine.patterns[2] !== before && engine.patterns[2].tracks.map(\.name) == ["Kick"])
        let v = try #require(engine.projectVersions.versions.first)
        #expect(v.title == "vor KI (Pattern C): Kick in C")
        // Die Version enthält den Stand VOR der Übernahme.
        let restoredEngine = SequencerEngine()
        #expect(restoredEngine.loadData(try #require(engine.projectVersions.data(of: v))))
        #expect(restoredEngine.patterns[2].tracks.map(\.name) == before.tracks.map(\.name))
    }
}
