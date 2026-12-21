import Testing
import Foundation
@testable import VintageSequencer

// Plan B2 (v1.20.377): Automation steht unter der Spur, die ihren Kanal eindeutig spielt; sonst im Restblock (Codex 102).

@MainActor @Suite(.serialized) struct AutomationPlacementTests {
    private func setup() throws -> (SequencerEngine, UUID, UUID) {
        let e = SequencerEngine()
        let a = try #require(e.rack.addChannel(name: "A"))
        let b = try #require(e.rack.addChannel(name: "B"))
        for p in e.patterns { for t in p.tracks { t.output = .midi } }
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 1, bars: 1)], enabled: true))
        return (e, a, b)
    }

    @Test func uniqueChannelSitsUnderItsRow() throws {
        let (e, a, b) = try setup()
        let r = e.patterns[0].tracks[0].row
        e.patterns[0].tracks[0].output = .instrument(a)
        try #require(e.patterns[1].tracks.first { $0.row == r }).output = .instrument(a)
        let o = e.automationOwners()
        #expect(o.byRow[r] == a)
        #expect(!o.rest.contains(a) && o.rest.contains(b))
    }

    @Test func differentChannelsOrExternalGoToRest() throws {
        let (e, a, b) = try setup()
        let r = e.patterns[0].tracks[0].row
        e.patterns[0].tracks[0].output = .instrument(a)
        let second = try #require(e.patterns[1].tracks.first { $0.row == r })
        second.output = .instrument(b)
        #expect(e.automationOwners().byRow[r] == nil, "A/B")
        second.output = .midi
        #expect(e.automationOwners().byRow[r] == nil, "A/extern")
        second.output = .instrument(UUID())
        #expect(e.automationOwners().byRow[r] == nil, "fehlender Kanal")
    }

    @Test func sharedChannelGoesToRest() throws {
        let (e, a, _) = try setup()
        let r0 = e.patterns[0].tracks[0].row, r1 = e.patterns[0].tracks[1].row
        for p in e.patterns { for t in p.tracks where t.row == r0 || t.row == r1 { t.output = .instrument(a) } }
        let o = e.automationOwners()
        #expect(o.byRow[r0] == nil && o.byRow[r1] == nil && o.rest.contains(a))
    }

    @Test func emptySongPlacesNothingUnderRows() throws {
        let (e, a, _) = try setup()
        e.patterns[0].tracks[0].output = .instrument(a)
        e.replaceSong(Song())
        let o = e.automationOwners()
        #expect(o.byRow.isEmpty && o.rest.contains(a))
    }

    /// Codex 103-1/2: die beobachtete Zuordnung folgt Ausgangswechsel, Undo und neuem Bus ohne weiteren Anstoß.
    @Test func observedPlacementFollowsChanges() async throws {
        let (e, a, b) = try setup()
        let um = e.documentUndo
        um.groupsByEvent = false
        e.undoManager = um
        let r = e.patterns[0].tracks[0].row
        for p in e.patterns { for t in p.tracks where t.row == r { t.output = .instrument(a) } }
        e.automationPlacement.refresh()
        #expect(e.automationPlacement.owners.byRow[r] == a)
        um.beginUndoGrouping()
        e.setOutput(of: e.patterns[0].tracks[0], to: b)
        um.endUndoGrouping()
        try await waitUntil(2) { e.automationPlacement.owners.byRow[r] == b }
        #expect(e.automationPlacement.owners.byRow[r] == b)
        um.undo()
        try await waitUntil(2) { e.automationPlacement.owners.byRow[r] == a }
        #expect(e.automationPlacement.owners.byRow[r] == a)
        let bus = try #require(e.rack.addBusChannel(name: "Hall"))
        try await waitUntil(2) { e.automationPlacement.owners.rest.contains(bus) }
        #expect(e.automationPlacement.owners.rest.contains(bus))
    }

    /// Codex 104-1: der Loop-Kopf bedient die Spur, die im Song tatsächlich spielt; bei mehreren keine.
    @Test func loopHeaderTrackIsTheSoundingOne() throws {
        let e = SequencerEngine()
        let ch = try #require(e.rack.addChannel(name: "Loop"))
        let r = e.patterns[0].tracks[0].row
        for p in [0, 1] { try #require(e.patterns[p].tracks.first { $0.row == r }).output = .audioLoop(ch) }
        let a = try #require(e.patterns[0].tracks.first { $0.row == r })
        let b = try #require(e.patterns[1].tracks.first { $0.row == r })
        // Basis A, die ganze Zeile R kommt aus B.
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1, rows: [SongRowCell(row: r, pattern: 1)])], enabled: true))
        #expect(e.loopTrack(forRow: r) === b)
        #expect(e.loopTrack(forRow: r) !== a)
        // Zwei Abschnitte mit verschiedenen Spuren: mehrdeutig.
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 1, bars: 1)], enabled: true))
        #expect(e.loopTrack(forRow: r) == nil)
    }

    /// v1.20.381: lineare Spuren tragen die Automation ihres Kanals selbst, solange nichts anderes ihn beansprucht.
    @Test func linearTracksOwnTheirChannel() throws {
        let (e, a, _) = try setup()
        let audio = try #require(e.rack.addLinearChannel(name: "Audio"))
        let midi = try #require(e.addLinearMIDITrackUndoable(actionName: "T"))
        e.setLinearMIDIOutput(midi.id, .instrument(a), actionName: "T")
        var o = e.automationOwners()
        #expect(o.channel(forKey: audio) == audio && !o.rest.contains(audio))
        #expect(o.channel(forKey: midi.id) == a && !o.rest.contains(a))
        // Spielt zusätzlich eine Pattern-Zeile denselben Kanal: geteilt, beide in den Rest.
        let r = e.patterns[0].tracks[0].row
        for p in e.patterns { for t in p.tracks where t.row == r { t.output = .instrument(a) } }
        o = e.automationOwners()
        #expect(o.channel(forKey: midi.id) == nil && o.byRow[r] == nil && o.rest.contains(a))
    }

    /// v1.20.381: der Aufklappzustand wird mit dem Projekt gespeichert; verwaiste Schlüssel fallen weg.
    @Test func openStateRoundTrips() throws {
        let (e, a, _) = try setup()
        let r = e.patterns[0].tracks[0].row
        for p in e.patterns { for t in p.tracks where t.row == r { t.output = .instrument(a) } }
        let audio = try #require(e.rack.addLinearChannel(name: "Audio"))
        e.workspaceState.automationOpen = [r, audio, UUID()]
        let data = try #require(e.saveData())
        let other = SequencerEngine()
        #expect(other.loadData(data))
        #expect(other.workspaceState.automationOpen == [r, audio])
        // Neu: alles zu.
        #expect(other.resetToNewProject())
        #expect(other.workspaceState.automationOpen.isEmpty)
    }
}
