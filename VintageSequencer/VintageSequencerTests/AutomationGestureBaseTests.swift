import Foundation
import Testing
@testable import VintageSequencer

// Architektur 12/2026 C1: eine Bearbeitung gilt nur auf dem Stand, auf dem sie begann.
@MainActor @Suite(.serialized) struct AutomationGestureBaseTests {
    @Test func staleEditIsRefusedWithoutUndo() throws {
        let e = SequencerEngine()
        let id = try #require(e.rack.addChannel(name: "A"))
        e.useDocumentUndo()
        let um = e.documentUndo
        um.groupsByEvent = false
        let a = AutomationLane(target: .volume, points: [.init(pulse: 0, value: 0.5)])
        um.beginUndoGrouping()
        #expect(e.setChannelAutomation(id, target: .volume, lane: a, ifCurrent: .some(nil), actionName: "T"))
        um.endUndoGrouping()
        // Inzwischen geändert (z. B. Schreibdurchgang): neuere Kurve b.
        var b = a; b.set(.init(pulse: 96, value: 0.9))
        um.beginUndoGrouping()
        #expect(e.setChannelAutomation(id, target: .volume, lane: b, actionName: "T"))
        um.endUndoGrouping()
        // Alte Geste auf Stand a will c übernehmen: abgelehnt, b bleibt, kein Undo-Schritt.
        var c = a; c.set(.init(pulse: 48, value: 0.1))
        // Ohne offene Gruppe: eine Registrierung würfe eine ObjC-Ausnahme — die Ablehnung registriert nichts.
        #expect(!e.setChannelAutomation(id, target: .volume, lane: c, ifCurrent: .some(a), actionName: "T"))
        #expect(e.rack.channel(id)?.automationLane(.volume) == b)
        #expect(um.canUndo, "Undo möglich: \(um.undoActionName)")
        um.undo()
        #expect(e.rack.channel(id)?.automationLane(.volume) == a, "ein Undo nimmt b zurück, nicht die abgelehnte Geste")
        // Anlegen, wenn schon eine Kurve existiert: abgelehnt.
        #expect(!e.setChannelAutomation(id, target: .volume, lane: c, ifCurrent: .some(nil), actionName: "T"))
        #expect(e.rack.channel(id)?.automationLane(.volume) == a)
    }
}
