import Testing
import Foundation
@testable import VintageSequencer

// v1.18.39 — Stephan: „ich bekomme feedbacks vom Mikrofon. Bist du das mit FoF?" Der Volllauf
// öffnete über mithörende Loop-Spuren das Mikrofon. Im Testprozess bleibt der Eingang zu.

@Suite struct InputHardwareGateTests {
    @Test func testProcessNeverOpensTheInputDevice() async {
        #expect(AudioInputEngine.isTestProcess)
        #expect(!AudioInputEngine.hardwareAllowed)
        let core = AudioLoopCore(barClock: BarClock())
        let cores = UnsafeMutablePointer<Unmanaged<AudioLoopCore>>.allocate(capacity: 1)
        cores.initialize(to: .passRetained(core))
        defer { cores.pointee.release(); cores.deallocate() }
        let input = AudioInputEngine(cores: cores, count: 1)
        let ok = await withCheckedContinuation { c in input.start { c.resume(returning: $0) } }
        #expect(!ok && !input.isRunning)
        #expect(input.lastError == "testProcess")
    }
}
