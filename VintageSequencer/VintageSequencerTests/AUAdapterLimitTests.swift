import CoreAudio
import AudioToolbox
import Atomics
import Testing
@testable import VintageSequencer

/// Adaptergrenze der Plug-in-Zustellung (v1.20.52, Codex R6-08).
struct AUAdapterLimitTests {
    @Test func immediateOffsetStaysBelow4096() {
        let q = AUEventQueue()
        #expect(q.immediateOffset(0) == AUEventSampleTimeImmediate)
        #expect(q.immediateOffset(4095) == AUEventSampleTimeImmediate + 4095)
        #expect(q.immediateOffset(5000) == AUEventSampleTimeImmediate + 4095)
        #expect(q.immediateOffset(-3) == AUEventSampleTimeImmediate)
        #expect(q.offsetClamped.load(ordering: .relaxed) == 1)
    }
}
