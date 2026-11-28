import Testing
import Foundation
@testable import VintageSequencer

// MARK: - MIDIManagerRTSafeTests
//
// RT-4c: sendRTSafe() liest den aktuell gewählten Output-Endpoint jetzt über
// einen atomaren Snapshot (rtOutputAtomic) statt über os_unfair_lock_trylock.
// Der frühere Trylock konnte bei Kontention (Main-Thread schreibt gerade
// selectedOutput) `out == 0` liefern und das Event still überspringen — auch
// wenn tatsächlich ein Output gewählt war. Diese Tests laufen ohne echtes
// CoreMIDI-Setup (MIDIManager() hat vor setup() keine Seiteneffekte) und
// prüfen ausschließlich den Atomic-Mirror-Mechanismus selbst.

struct MIDIManagerRTSafeTests {

    @Test func atomicMirrorReflectsSelectedOutputSynchronously() {
        let midi = MIDIManager()

        midi.selectedOutput = 42
        #expect(midi._rt4cReadOutputAtomic() == 42)

        midi.selectedOutput = 7
        #expect(midi._rt4cReadOutputAtomic() == 7)

        midi.selectedOutput = 0
        #expect(midi._rt4cReadOutputAtomic() == 0)
    }

    @Test func zeroIsPreservedWhenNoOutputSelected() {
        let midi = MIDIManager()
        #expect(midi._rt4cReadOutputAtomic() == 0, "Frisch konstruiert: kein Output gewählt")

        midi.selectedOutput = 0
        #expect(midi._rt4cReadOutputAtomic() == 0)
    }

    /// Regressionstest gegen den behobenen Bug: selectedOutput ist während
    /// der gesamten Stress-Phase nie 0 (nur 42/99) — der atomare Read darf
    /// unter paralleler Main-seitiger Schreiblast trotzdem NIE 0 liefern.
    /// Der frühere Trylock-Drop konnte genau das (mit geringer
    /// Wahrscheinlichkeit) tun, wenn der Lock kurz contended war.
    @Test func atomicReadNeverFalsePositiveZeroUnderContention() {
        let midi = MIDIManager()
        midi.selectedOutput = 42

        let iterations = 5000
        var observedZero = false
        let lock = NSLock()

        let readerThread = Thread {
            for _ in 0..<iterations {
                let v = midi._rt4cReadOutputAtomic()
                if v == 0 {
                    lock.lock(); observedZero = true; lock.unlock()
                }
            }
        }
        readerThread.start()

        for i in 0..<iterations {
            midi.selectedOutput = (i % 2 == 0) ? 42 : 99
        }

        while !readerThread.isFinished { Thread.sleep(forTimeInterval: 0.001) }

        #expect(!observedZero,
                "Atomarer Read darf unter Kontention nie fälschlich 0 liefern — selectedOutput war nie 0")
    }
}

/// R21-01 / v1.20.65: Abbau außerhalb von Main verklemmt nicht, zweiter Abbau ist wirkungslos,
/// der Sendepfad sendet danach nichts mehr.
@Suite(.serialized) struct MIDIManagerShutdownTests {
    @MainActor @Test func cleanupOffMainIsDeferredAndIdempotent() async throws {
        let midi = MIDIManager()
        midi.setup()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { midi.cleanup(); midi.cleanup(); c.resume() }
        }
        try await Task.sleep(nanoseconds: 50_000_000)       // Main baut die Anschlüsse ab
        midi.cleanup()
        #expect(midi._rt4cReadOutputAtomic() == 0, "Sendepfad abgeklemmt")
        midi.selectedOutput = 42                                  // Auswahl nach dem Abbau
        #expect(midi._rt4cReadOutputAtomic() == 0, "bleibt abgeklemmt")
        midi.refreshPorts(); midi.connectInput(0)                 // eingereihte Aufträge tun nichts
    }

    /// R22-01/R23: Beenden hält an, beansprucht den Transport dauerhaft und baut dann ab; danach
    /// startet weder lokales Play noch ein Master.
    @MainActor @Test func shutdownClaimsTheTransportAndBlocksEveryStart() async throws {
        let engine = SequencerEngine()
        engine.play()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in engine.shutdownMIDI { c.resume() } }
        #expect(engine._midiClosed)
        engine.play()
        #expect(!engine.isPlaying && !engine._isPlayingRT)
    }

    /// R23-01: EXT — ein Masterstart vor dem Abbau wird angehalten, einer danach startet nichts.
    @MainActor @Test func shutdownInExternalModeStopsARestartedMaster() async throws {
        let engine = SequencerEngine()
        engine.setClockMode(.external)
        engine._receiveRT(.start)
        #expect(engine._isPlayingRT)
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in engine.shutdownMIDI { c.resume() } }
        #expect(engine._midiClosed && !engine._isPlayingRT)
        engine._receiveRT(.start)
        engine._receiveRT(.cont)
        #expect(!engine._isPlayingRT, "kein Start nach dem beanspruchten Abbau")
    }

    /// R24-02: Eine externe Vorhörnote im Stillstand wird vor dem Abbau abgeschlossen; danach
    /// spielt kein Vorhören mehr.
    @MainActor @Test func shutdownClosesExternalPreviewNotes() async throws {
        let engine = SequencerEngine()
        let td = engine.currentPattern.tracks[0]
        engine.previewNote(60, on: td, duration: 10)
        #expect(engine.pendingPreviewOffs.count == 1)
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in engine.shutdownMIDI { c.resume() } }
        #expect(engine._midiClosed && engine.pendingPreviewOffs.isEmpty, "Off vor dem Abbau gesendet")
        engine.previewNote(62, on: td)
        engine.previewPlay(notes: [64], channel: 1)
        #expect(engine.pendingPreviewOffs.isEmpty && engine.previewNotes.isEmpty, "kein Vorhören nach dem Abbau")
    }

    /// R25-01: Das Vorhör-Off geht an den Ausgang des Ons, auch nach einem Gerätewechsel —
    /// beim regulären Off wie beim Abschluss durch das Beenden, für beide Vorhörwege.
    @MainActor @Test func previewOffFollowsTheOutputOfItsOn() async throws {
        let engine = SequencerEngine()
        var seen: [(UInt8, UInt8, UInt32)] = []
        engine.midi._testPreviewObserver = { b0, b1, out in seen.append((b0 & 0xF0, b1, out)) }
        let td = engine.currentPattern.tracks[0]
        engine.midi.selectedOutput = 42
        engine.previewNote(60, on: td, duration: 0.05)
        engine.previewPlay(notes: [64], channel: 1)
        engine.midi.selectedOutput = 99
        try await Task.sleep(nanoseconds: 150_000_000)        // reguläres Off des Klaviatur-Vorhörens
        engine.midi.selectedOutput = 99                        // Portabgleich kann ein erfundenes Ziel leeren
        engine.previewNote(62, on: td, duration: 10)           // an 99
        engine.midi.selectedOutput = 0                         // „Kein Gerät“
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in engine.shutdownMIDI { c.resume() } }
        let offs = seen.filter { $0.0 == 0x80 }
        #expect(offs.contains { $0.1 == 60 && $0.2 == 42 }, "Off 60 an A")
        #expect(offs.contains { $0.1 == 64 && $0.2 == 42 }, "Drag-Vorhören: Off 64 an A")
        #expect(offs.contains { $0.1 == 62 && $0.2 == 99 }, "Beenden: Off 62 an B")
        #expect(!offs.contains { ($0.1 == 60 || $0.1 == 64) && $0.2 != 42 }, "kein Off an ein anderes Ziel")
    }
}
