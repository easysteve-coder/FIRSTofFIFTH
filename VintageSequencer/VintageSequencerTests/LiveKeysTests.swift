import Foundation
import Testing
import Atomics
@testable import VintageSequencer

/// Live-Spiel über MIDI-Keyboards (v1.20.23): Instrument der Spur im Fokus.
@MainActor
struct LiveKeysTests {

    /// Zwei aktive Warteschlangen; `drain(slot)` liefert, was ihr Render-Durchlauf ausgäbe.
    private final class Rig {
        let queues: UnsafeMutablePointer<Unmanaged<AUEventQueue>>
        let keys: LiveKeys
        init() {
            queues = .allocate(capacity: 2)
            for i in 0..<2 {
                let q = AUEventQueue()
                q.setActive(true)
                queues[i] = Unmanaged.passRetained(q)
            }
            keys = LiveKeys(queues: queues, count: 2, owner: NSObject())
        }
        deinit { for i in 0..<2 { queues[i].release() }; queues.deallocate() }
        func queue(_ i: Int) -> AUEventQueue { queues[i].takeUnretainedValue() }

        func drain(_ slot: Int) -> [[UInt8]] {
            var out: [[UInt8]] = []
            queues[slot].takeUnretainedValue().render(hostStart: 1_000, hostValid: true, frames: 512,
                                                      ticksPerFrame: 1) { _, p in
                out.append([UInt8(truncatingIfNeeded: p), UInt8(truncatingIfNeeded: p >> 8),
                            UInt8(truncatingIfNeeded: p >> 16)])
            }
            return out
        }
    }

    @Test func notesGoToFocusOnChannelOne() {
        let r = Rig()
        r.keys.setTarget(1)
        r.keys.receive(0x93, 60, 100)            // Kanal 4 am Keyboard
        r.keys.receive(0x83, 60, 0)
        #expect(r.drain(1) == [[0x90, 60, 100], [0x80, 60, 0]])
        #expect(r.drain(0).isEmpty)
    }

    @Test func noTargetPlaysNothing() {
        let r = Rig()
        r.keys.receive(0x90, 60, 100)
        r.keys.receive(0xB0, 1, 20)
        #expect(r.drain(0).isEmpty && r.drain(1).isEmpty)
        #expect(r.keys._held(60) == -1)
    }

    /// Fokuswechsel bei gehaltener Taste: das Off geht an den Kanal des Ons.
    @Test func noteOffFollowsItsNoteOn() {
        let r = Rig()
        r.keys.setTarget(0)
        r.keys.receive(0x90, 64, 90)
        r.keys.setTarget(1)
        r.keys.receive(0x90, 64, 0)              // Velocity 0 = Off
        #expect(r.drain(0) == [[0x90, 64, 90], [0x80, 64, 0]])
        #expect(r.drain(1).isEmpty)
    }

    /// Gehaltenes Pedal und Tonhöhenrad werden am alten Kanal freigegeben.
    @Test func sustainAndBendReleasedOnRetarget() {
        let r = Rig()
        r.keys.setTarget(0)
        r.keys.receive(0xB0, 64, 127)
        r.keys.receive(0xE0, 0, 100)
        r.keys.setTarget(1)
        r.keys.receive(0x90, 48, 80)
        // Pedal-Aus ist eine Barriere: das Tonhöhenrad wird nicht darüber hinweg ausgedünnt (v1.20.46).
        #expect(r.drain(0) == [[0xB0, 64, 127], [0xE0, 0, 100], [0xB0, 64, 0], [0xE0, 0, 64]])
        #expect(r.drain(1) == [[0x90, 48, 80]])
    }

    /// Engine: Ziel ist der Instrumentkanal der Spur im Fokus, sonst keins.
    @Test func engineTargetsFocusedInstrumentTrack() async {
        let engine = SequencerEngine()
        let track = engine.currentPattern.tracks[0]
        #expect(engine.liveKeysSlot(focus: track.id) == -1)            // externe MIDI-Ausgabe
        #expect(engine.liveKeysSlot(focus: nil) == -1)
        guard let ch = engine.rack.addChannel(name: "Live") else { Issue.record("kein Kanal"); return }
        track.output = .instrument(ch)
        let slot = engine.rack.route(for: ch)
        #expect(slot >= 0)
        #expect(engine.liveKeysSlot(focus: track.id) == slot)
        engine.stepSelection.laneFocus.set(track.id)
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(engine.liveKeys.currentTarget == slot)
        engine.stepSelection.laneFocus.set(nil)
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(engine.liveKeys.currentTarget == -1)
    }

    /// Voller Live-Ring: Anschläge und Regler finden keinen Platz mehr, Abschlüsse schon — in
    /// Reihenfolge hinter ihrem Anschlag (v1.20.48, Codex R8-01…03).
    @Test func releasesUseTheReserveInOrder() {
        let r = Rig()
        r.keys.setTarget(0)
        r.keys.receive(0x90, 60, 100)
        r.keys.receive(0xB0, 64, 127)                      // Pedal an
        let q = r.queue(0)
        var filled = 0
        while q.pushLive(0x90, 61, 1) { filled += 1 }       // bis zum Vorrat füllen
        #expect(filled == AUEventQueue.liveRingCapacity - AUEventQueue.liveReleaseReserve - 2)
        r.keys.receive(0x80, 60, 0)                        // Off → Vorrat
        r.keys.receive(0xB0, 64, 0)                        // physisches Pedal aus → Vorrat
        #expect(r.keys.releaseRejected.load(ordering: .relaxed) == 0)
        var out: [UInt32] = []
        for _ in 0..<3 {
            q.render(hostStart: 0, hostValid: false, frames: 512, ticksPerFrame: 1) { _, p in out.append(p) }
        }
        let on = out.firstIndex(of: AUEvent.pack(0x90, 60, 100)), off = out.firstIndex(of: AUEvent.pack(0x80, 60, 0))
        #expect(on != nil && off != nil && on! < off!, "Off nach seinem On")
        #expect(out.last == AUEvent.pack(0xB0, 64, 0), "Pedal aus kommt an")
    }

    /// Neue Belegung des Slots: der Abschluss der alten trifft die neue Instanz nicht.
    @Test func releaseDoesNotReachANewOccupant() {
        let r = Rig()
        r.keys.setTarget(0)
        r.keys.receive(0x90, 60, 100)
        let q = r.queue(0)
        _ = r.drain(0)
        _ = q.beginOccupancy()
        r.keys.receive(0x80, 60, 0)
        #expect(r.drain(0).isEmpty)
    }

    /// Abgeschaltetes Instrument nimmt nichts an: es entsteht kein Scheinbesitz, nach dem
    /// Einschalten folgt kein überflüssiges Off (v1.20.50, Codex R9-01).
    @Test func inactiveQueueCreatesNoOwnership() {
        let r = Rig()
        r.keys.setTarget(0)
        r.queue(0).setActive(false)
        for k in 0..<128 { r.keys.receive(0x90, UInt8(k), 100) }
        r.keys.receive(0xB0, 64, 127)
        r.queue(0).setActive(true)
        for k in 0..<128 { r.keys.receive(0x80, UInt8(k), 0) }
        r.keys.receive(0xB0, 64, 0)
        let out = r.drain(0)
        #expect(!out.contains { $0[0] == 0x80 }, "kein Off ohne angenommenes On")
        #expect(r.keys.releaseRejected.load(ordering: .relaxed) == 0)
    }

    /// Ausschalten mitten im Anschlag: der Produzent hat die Generation schon gelesen, dann
    /// schaltet Main ab (sperren, entwerten, alle Noten aus). Der Anschlag erklingt nicht,
    /// das Alle-Noten-aus kommt an (v1.20.53, Codex R10-01).
    @Test func noteDuringDisableDoesNotSoundAfterPanic() {
        let r = Rig()
        r.keys.setTarget(0)
        let q = r.queue(0)
        q._afterLiveGenerationLoaded = {
            q._afterLiveGenerationLoaded = nil
            q.setActive(false); q.invalidate()
            q.requestAllNotesOff()                                 // Produktionspfad (v1.20.136)
        }
        r.keys.receive(0x90, 60, 100)
        let out = r.drain(0)
        #expect(!out.contains { $0[0] == 0x90 }, "kein Anschlag nach dem Ausschalten")
        #expect(out.filter { $0[0] & 0xF0 == 0xB0 && $0[1] == 123 }.count == 16)
        q.setActive(true)
        r.keys.receive(0x80, 60, 0)
        #expect(!r.drain(0).contains { $0[0] == 0x80 }, "kein Off ohne angenommenes On")
    }
}
