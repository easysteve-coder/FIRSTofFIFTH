@testable import VintageSequencer

// MARK: - KernelAdvance

/// Prüfzugang zur echten Fortschreibung `TickKernel.advance` (v1.20.331): bis dahin bildete ein
/// Test-Double die Richtungslogik nach und wich beim Zufall ab; jetzt prüfen die Tests den Produktionscode,
/// ohne Engine, Audio oder MIDI. Eigener PRNG mit festem Startwert, damit Zufallsfolgen wiederholbar sind.
final class KernelAdvance: AdvanceRuntimeSource {
    private var rng = RTRandom(seed: 0x5EED_F0F)

    func advanceRuntime(_ runtime: inout TrackRuntime, snap: TrackSnapshot) -> Int {
        TickKernel.advance(&runtime, snap: snap, rng: &rng)
    }
}

// MARK: - TrackSnapshot Test-Convenience

extension TrackSnapshot {

    /// Minimaler Snapshot für Tests: nur `direction` und `stepCount` relevant.
    /// Alle anderen Felder auf sichere Defaults gesetzt.
    static func forTest(direction: PlayDirection, stepCount: Int) -> TrackSnapshot {
        let count = max(1, stepCount)
        let steps = Array(repeating: StepSnapshot.testDefault, count: count)
        let lane = LaneSnapshot(
            kind:          .step,
            stepCount:     count,
            direction:     direction,
            pulsesPerStep: 6.0,
            payload:       .step(steps: steps)
        )
        return TrackSnapshot(
            lane:          lane,
            midiChannel:   1,
            isMuted:       false,
            isSolo:        false,
            timingOffset:  0.0
        )
    }
}

// MARK: - StepSnapshot Test-Convenience

extension StepSnapshot {

    /// Inaktiver Default-Step für Tests — `isActive: false` verhindert ungewolltes
    /// Note-Firing wenn der Snapshot versehentlich in advanceSteps landet.
    static var testDefault: StepSnapshot {
        StepSnapshot(
            isActive:    false,
            notes:       [60],
            velocity:    100,
            gate:        0.5,
            probability: 1.0,
            ratchet:     .x1
        )
    }
}

// MARK: - TrackRuntime Test-Convenience

extension TrackRuntime {

    /// Frischer Runtime-State wie nach `play()` — currentStep = -1.
    static var fresh: TrackRuntime { TrackRuntime() }

    /// Runtime mit voreingestelltem Step (für Tests, die mitten in einer Sequenz starten).
    static func at(_ step: Int, pingPongForward: Bool = true) -> TrackRuntime {
        TrackRuntime(currentStep: step,
                     pulseAccumulator: 0.0,
                     pingPongForward: pingPongForward)
    }
}
