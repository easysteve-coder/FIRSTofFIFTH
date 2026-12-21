import Foundation
import Testing
@testable import VintageSequencer

/// Plan B3, Schritt 2 (v1.20.386): Wiedergabe der MIDI-CC-Kurven — Sendeentscheid je Puls, stabile Plätze, Konflikt mit
/// Pattern-CC-Spuren, Datei → Snapshot.
@Suite struct CCAutomationPlaybackTests {
    private func snap(_ pts: [(Int, Int16)], bind: UInt32 = 1, index: Int = 0) -> CCAutomationSnapshot {
        CCAutomationSnapshot(index: index, route: 0, epoch: 3, number: 74, bind: bind,
                             pulses: pts.map(\.0), values: pts.map(\.1))
    }

    /// Spielt Pulse ab und liefert (Puls, Wert) jeder angenommenen Sendung (Warteschlange stabil, Generation 1).
    private func play(_ a: CCAutomationSnapshot, pulses: [Int], cuts: Set<Int> = [], refuse: Set<Int> = [],
                      last: inout Int16, bind: inout UInt32) -> [String] {
        var sent: [String] = []
        var gen: UInt32 = 0
        for (i, p) in pulses.enumerated() {
            _ = TickKernel.ccStep(a, sp: p, cut: i == 0 || cuts.contains(i), last: &last, bind: &bind, gen: &gen,
                                  stamp: { 1 }) { v in
                guard !refuse.contains(i) else { return .full }
                sent.append("\(p):\(v)"); return .accepted(1)
            }
        }
        return sent
    }

    @Test func sendsOnlyOnChangeAndNothingBeforeTheFirstPoint() {
        let a = snap([(4, 10), (8, 20), (12, 20), (16, -1), (20, 30)])
        var last: Int16 = -1, bind: UInt32 = 0
        let sent = play(a, pulses: Array(0..<24), last: &last, bind: &bind)
        // 0–3 nichts, 4: 10, 8: 20, 12 gleich (nichts), 16 Ende (nichts, kein Zurücksetzen), 20: 30.
        #expect(sent == ["4:10", "8:20", "20:30"])
    }

    @Test func valueAfterAGapGoesOutEvenIfEqual() {
        let a = snap([(0, 50), (4, -1), (8, 50)])
        var last: Int16 = -1, bind: UInt32 = 0
        #expect(play(a, pulses: Array(0..<10), last: &last, bind: &bind) == ["0:50", "8:50"])
    }

    @Test func entryInsideTheSongSendsTheValidValueOnce() {
        let a = snap([(0, 10), (100, 90)])
        var last: Int16 = -1, bind: UInt32 = 0
        #expect(play(a, pulses: [50, 51, 52], last: &last, bind: &bind) == ["50:10"])
    }

    @Test func jumpRestoresTheValueEvenWhenUnchanged() {
        let a = snap([(0, 10)])
        var last: Int16 = -1, bind: UInt32 = 0
        // Cycle-Rücksprung von 7 auf 0 (Index 4 ist ein Schnitt): der gültige Wert geht erneut hinaus.
        #expect(play(a, pulses: [4, 5, 6, 7, 0, 1], cuts: [4], last: &last, bind: &bind) == ["4:10", "0:10"])
        // Ohne Schnitt nicht.
        var l2: Int16 = -1, b2: UInt32 = 0
        #expect(play(a, pulses: [4, 5, 6, 7, 0, 1], last: &l2, bind: &b2) == ["4:10"])
    }

    @Test func newBindingRestoresAndRefusalRetries() {
        var last: Int16 = -1, bind: UInt32 = 0
        _ = play(snap([(0, 10)], bind: 1), pulses: [0, 1], last: &last, bind: &bind)
        // Neue Bindung (anderer Inhalt oder Slot) mit gleichem Wert: einmal neu hergestellt, ohne Schnitt.
        var sent: [String] = []
        var gen: UInt32 = 1
        _ = TickKernel.ccStep(snap([(0, 10)], bind: 2), sp: 2, cut: false, last: &last, bind: &bind, gen: &gen,
                              stamp: { 1 }) { v in
            sent.append("2:\(v)"); return .accepted(1)
        }
        #expect(sent == ["2:10"])
        // Abgewiesen: im nächsten Puls erneut.
        var l2: Int16 = -1, b2: UInt32 = 0
        #expect(play(snap([(0, 10)]), pulses: [0, 1, 2], refuse: [0], last: &l2, bind: &b2) == ["1:10"])
    }

    private func slot(_ v: Int16, route: Int = 0) -> InstrumentRack.CCSlot {
        .init(index: -1, bind: 0, route: route, epoch: 1, pulses: [0], values: [v])
    }

    @Test func slotsStayStableAndBindChangesOnlyWithContent() {
        var counter: UInt32 = 0
        let first = InstrumentRack.assignCCSlots(old: [:], wanted: [("a", slot(1)), ("b", slot(2))], counter: &counter)
        #expect(first["a"]?.index == 0 && first["b"]?.index == 1)
        // A fällt weg, B behält Platz und Bindung; ein neuer C nimmt nicht B's Platz.
        let second = InstrumentRack.assignCCSlots(old: first, wanted: [("c", slot(3)), ("b", slot(2))], counter: &counter)
        #expect(second["b"] == first["b"])
        #expect(second["c"]?.index == 0 && second["c"]?.bind != first["a"]?.bind)
        // Inhalt oder Slot geändert: neue Bindung am selben Platz.
        let third = InstrumentRack.assignCCSlots(old: second, wanted: [("b", slot(2, route: 5)), ("c", slot(3))],
                                                 counter: &counter)
        #expect(third["b"]?.index == 1 && third["b"]?.bind != second["b"]?.bind)
        #expect(third["c"] == second["c"])
    }

    @Test func overLimitGetsNoSlot() {
        var counter: UInt32 = 0
        let wanted = (0...CCAutomationSnapshot.maxEntries).map { ("k\($0)", slot(Int16($0 % 100))) }
        let out = InstrumentRack.assignCCSlots(old: [:], wanted: wanted, counter: &counter)
        #expect(out.count == CCAutomationSnapshot.maxEntries)
        #expect(out["k\(CCAutomationSnapshot.maxEntries)"] == nil)
        #expect(Set(out.values.map(\.index)).count == CCAutomationSnapshot.maxEntries)
    }

    @MainActor @Test func bundleKeepsAtMostTheTableSize() {
        let many = (0..<(CCAutomationSnapshot.maxEntries + 5)).map { snap([(0, 1)], index: $0) }
        let b = PlaybackStateBundle(snapshot: SequencerEngine()._buildPatternSnapshot(0), bpm: 120, swing: 0,
                                    meter: .common, ccAutomation: many)
        #expect(b.ccAutomation.count == CCAutomationSnapshot.maxEntries)
    }

    @MainActor @Test func patternCCTrackBlocksTheSameNumberOnItsChannel() {
        let engine = SequencerEngine()
        let ch = UUID()
        let t = TrackData(name: "CC", lane: LaneData(kind: .cc))
        t.lane.ccNumber = 74
        t.output = .instrument(ch)
        t.isMuted = true                                   // auch stumm gewinnt das Pattern
        engine.patterns[engine.patterns.count - 1].tracks.append(t)   // auch in einem unbenutzten Pattern
        let blocked = engine.ccAutomationBlocked()
        #expect(blocked.contains(InstrumentRack.ccConflictKey(ch, 74)))
        #expect(!blocked.contains(InstrumentRack.ccConflictKey(ch, 1)))
        // Parametergebundene CC-Spur sendet kein MIDI-CC: kein Konflikt.
        t.lane.ccParameter = ParameterRef(address: 1, name: "x")
        #expect(!engine.ccAutomationBlocked().contains(InstrumentRack.ccConflictKey(ch, 74)))
    }

    // MARK: Zustellung an eine echte Warteschlange (Codex 107-1/107-2)

    private func liveQueue() -> AUEventQueue {
        let q = AUEventQueue()
        q.beginOccupancy(); q.setActive(true)
        return q
    }
    /// Ein Puls gegen die echte Warteschlange; liefert, ob gesendet wurde.
    private func step(_ q: AUEventQueue, _ a: CCAutomationSnapshot, sp: Int, cut: Bool = false,
                      last: inout Int16, bind: inout UInt32, gen: inout UInt32) -> Bool {
        var sent = false
        _ = TickKernel.ccStep(a, sp: sp, cut: cut, last: &last, bind: &bind, gen: &gen,
                              stamp: { q.ccStamp(epoch: a.epoch) }) { v in
            let r = q.pushCCFromTick(a.number, v, at: 1_000_000, epoch: a.epoch)
            if case .accepted = r { sent = true }
            return r
        }
        return sent
    }

    @Test func panicBetweenPushAndRenderSendsTheValueAgain() {
        let q = liveQueue()
        let a = CCAutomationSnapshot(index: 0, route: 0, epoch: q.occupancyEpoch, number: 74, bind: 1,
                                     pulses: [0], values: [90])
        var last: Int16 = -1, bind: UInt32 = 0, gen: UInt32 = 0
        #expect(step(q, a, sp: 0, cut: true, last: &last, bind: &bind, gen: &gen))
        #expect(!step(q, a, sp: 1, last: &last, bind: &bind, gen: &gen), "unverändert: nichts")
        q.requestAllNotesOff()                                  // wartender Eintrag verfällt
        #expect(step(q, a, sp: 2, last: &last, bind: &bind, gen: &gen), "nach Not-Aus genau einmal neu")
        #expect(!step(q, a, sp: 3, last: &last, bind: &bind, gen: &gen))
    }

    @Test func offOnBetweenPulsesRestoresTheCurrentValueOnce() {
        let q = liveQueue()
        let a = CCAutomationSnapshot(index: 0, route: 0, epoch: q.occupancyEpoch, number: 74, bind: 1,
                                     pulses: [0, 2], values: [10, 90])
        var last: Int16 = -1, bind: UInt32 = 0, gen: UInt32 = 0
        #expect(step(q, a, sp: 0, cut: true, last: &last, bind: &bind, gen: &gen))
        q.setActive(false); q.invalidate()                       // Instrument aus
        #expect(!step(q, a, sp: 2, last: &last, bind: &bind, gen: &gen), "aus: nicht als gesendet gemerkt")
        #expect(!step(q, a, sp: 3, last: &last, bind: &bind, gen: &gen))
        q.invalidate(); q.setActive(true)                        // wieder ein
        #expect(step(q, a, sp: 4, last: &last, bind: &bind, gen: &gen), "90 kommt an")
        #expect(!step(q, a, sp: 5, last: &last, bind: &bind, gen: &gen))
        // Neue Belegung derselben Slotnummer: alter Stand gilt nicht, die Kurve sendet erst mit neuer Bindung.
        q.beginOccupancy()
        #expect(!step(q, a, sp: 6, last: &last, bind: &bind, gen: &gen), "fremde Belegung: nichts")
    }

    @Test func ccLeaveRoomForNotesInTheTickRing() {
        let q = liveQueue()
        var accepted = 0
        while case .accepted = q.pushCCFromTick(1, UInt8(accepted & 0x7F), at: 1_000_000, epoch: q.occupancyEpoch) {
            accepted += 1
            if accepted > AUEventRing.capacity { break }
        }
        #expect(accepted == AUEventRing.capacity - AUEventQueue.ccRingReserve)
        #expect(q.pushFromTick(0x90, 60, 100, at: 1_000_000), "Noten finden weiter Platz")
    }
}
