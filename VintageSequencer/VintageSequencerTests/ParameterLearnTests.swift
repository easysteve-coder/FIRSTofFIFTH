import Testing
import Foundation
import AVFoundation
@testable import VintageSequencer

// v1.20.108 — Learn für CC-Ziele: der erste nach der Anfangsruhe bewegte Parameter wird das Ziel;
// was sich in der Ruhe von selbst bewegt oder FoF selbst schreibt, zählt nicht; Abbruch ohne Ziel.
@MainActor @Suite(.serialized) struct ParameterLearnTests {

    private func param(_ id: String, _ address: UInt64) -> AUParameter {
        AUParameterTree.createParameter(withIdentifier: id, name: id.capitalized, address: address, min: 0, max: 1,
                                        unit: .generic, unitName: nil, flags: [.flag_IsReadable, .flag_IsWritable],
                                        valueStrings: nil, dependentParameters: nil)
    }

    private struct Fixture {
        let tree: AUParameterTree
        let cutoff: AUParameter, lfo: AUParameter, drive: AUParameter
        let source: ParameterLearn.Source
    }

    private func fixture() -> Fixture {
        let cutoff = param("cutoff", 1), lfo = param("lfo", 2), drive = param("drive", 3)
        let tree = AUParameterTree.createTree(withChildren: [cutoff, lfo, drive])
        let src = ParameterCatalog.Source(effectIndex: nil, ordinal: nil, name: "Synth", component: "1-2-3", ready: true)
        let infos = [cutoff, lfo, drive].map { ParameterCatalog.Info(address: $0.address, name: $0.displayName, group: "",
                                                                     min: 0, max: 1) }
        return Fixture(tree: tree, cutoff: cutoff, lfo: lfo, drive: drive,
                       source: ParameterLearn.Source(source: src, tree: tree, parameters: infos))
    }

    private func settle() async throws { try await Task.sleep(nanoseconds: 300_000_000) }
    /// Wartet, bis `n` Meldungen des Baums auf Main angekommen sind (höchstens 5 s).
    private func reports(_ learn: ParameterLearn, _ n: Int) async throws {
        var waited = 0
        while learn._reports < n, waited < 5_000 { try await Task.sleep(nanoseconds: 10_000_000); waited += 10 }
    }

    @Test func firstMovedParameterAfterTheBaselineIsLearned() async throws {
        let f = fixture()
        let learn = ParameterLearn()
        var clock = Date()
        learn._now = { clock }
        learn._limit = 3600
        var learned: [ParameterRef] = [], ends: [Bool] = []
        let track = UUID()
        learn.start(track: track, channel: UUID(), sources: [f.source], exclude: [("inst", 3)],
                    learned: { _, r in learned.append(r) }, ended: { ends.append($0) })
        #expect(learn.trackID == track)
        f.lfo.setValue(0.3, originator: nil)                          // bewegt sich von selbst
        try await reports(learn, 1)
        clock = clock.addingTimeInterval(ParameterLearn.baseline + 0.1)
        f.lfo.setValue(0.6, originator: nil)                          // weiter von selbst: zählt nicht
        f.drive.setValue(0.9, originator: nil)                        // schreibt eine CC-Spur: zählt nicht
        try await reports(learn, 3)
        #expect(learned.isEmpty && learn.trackID == track, "\(learned.map(\.name))")
        f.cutoff.setValue(0.7, originator: nil)                       // der Nutzer dreht
        try await reports(learn, 4)
        #expect(learned.map(\.address) == [1] && learned.first?.name == "Cutoff" && learned.first?.component == "1-2-3")
        #expect(ends == [true] && learn.trackID == nil)
        f.drive.setValue(0.1, originator: nil)                        // nach dem Lernen: nichts mehr
        try await settle()
        #expect(learned.count == 1)
    }

    @Test func cancelLeavesTheTargetAlone() async throws {
        let f = fixture()
        let learn = ParameterLearn()
        var clock = Date()
        learn._now = { clock }
        learn._limit = 3600
        var learned = 0, ends: [Bool] = []
        learn.start(track: UUID(), channel: UUID(), sources: [f.source], exclude: [],
                    learned: { _, _ in learned += 1 }, ended: { ends.append($0) })
        clock = clock.addingTimeInterval(1)
        learn.cancel()
        f.cutoff.setValue(0.4, originator: nil)
        try await settle()
        #expect(learned == 0 && ends == [false] && learn.trackID == nil)
    }

    /// Engine: gelerntes Ziel landet in der Spur als ein Undo-Schritt; ohne Plug-ins kein Learn.
    @Test func learnedTargetIsOneUndoStep() throws {
        let engine = SequencerEngine()
        let um = engine.documentUndo
        um.groupsByEvent = false
        let td = try #require(engine.addTrack(kind: .cc).first { $0.pattern === engine.patterns[0] }?.track)
        let ref = ParameterRef(address: 7, name: "Cutoff", component: "1-2-3")
        um.beginUndoGrouping(); engine.applyLearnedParameter(ref, to: td.id); um.endUndoGrouping()
        #expect(td.lane.ccParameter == ref)
        um.undo()
        #expect(td.lane.ccParameter == nil)
        engine.toggleParameterLearn(trackID: td.id)                  // Spur ohne Instrumentenkanal
        #expect(engine.parameterLearn.trackID == nil)
    }
}
