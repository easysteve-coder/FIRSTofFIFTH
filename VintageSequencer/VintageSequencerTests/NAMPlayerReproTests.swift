import Testing
import Foundation
import AVFoundation
@testable import VintageSequencer

/// Nachstellung des iMac-Hängers (v1.20.316): NAM Player auf einer linearen Spur, Editor offen, Aufnahme scharf,
/// Transport, Editor schließen und Effekt entfernen in wechselnder Reihenfolge. Jeder Schritt muss Main in unter 2 s
/// zurückgeben; hängt einer, nennen Testmeldung und Hängerwächter (Systemprotokoll, Kategorie „hang“) den Schritt.
///
/// Öffnet das echte Audiogerät samt Eingang und braucht NAM Player — läuft daher nur auf Anforderung:
/// `TEST_RUNNER_FOF_NAM_REPRO=1 xcodebuild … -only-testing:VintageSequencerTests/NAMPlayerReproTests test`
private enum NAMRepro {
    static let nam = PluginRef(description: AudioComponentDescription(
        componentType: kAudioUnitType_MusicEffect, componentSubType: fourCC("NmPl"),
        componentManufacturer: fourCC("StSc"), componentFlags: 0, componentFlagsMask: 0), name: "NAM Player")
    static var enabled: Bool {
        ProcessInfo.processInfo.environment["FOF_NAM_REPRO"] == "1"
            && AVAudioUnitComponentManager.shared().components(matching: nam.componentDescription).first != nil
    }
    static func fourCC(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
}

@MainActor @Suite(.serialized, .enabled(if: NAMRepro.enabled)) struct NAMPlayerReproTests {
    private struct Rng: RandomNumberGenerator {
        var x: UInt64
        mutating func next() -> UInt64 { x ^= x << 13; x ^= x >> 7; x ^= x << 17; return x }
    }

    @Test func closingNAMPlayerWhileRecordingKeepsMainResponsive() async throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        rack.setMasterVolume(0)                                  // Eingang offen: keine Rückkopplung
        let id = try #require(rack.addLinearChannel(name: "NAM"))
        var slow: [String] = []
        var log: [String] = []

        func timed(_ name: String, _ body: () -> Void) {
            let t0 = Date()
            body()
            let dt = Date().timeIntervalSince(t0)
            log.append(String(format: "%@ %.2f s", name, dt))
            if dt > 2 { slow.append(String(format: "%@ %.1f s", name, dt)) }
        }
        func addNAM() async throws {
            timed("Effekt einsetzen") { rack.addEffect(NAMRepro.nam, to: id) }
            let deadline = Date().addingTimeInterval(20)
            while rack.effectStatus[id] != [.ready], Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
            try #require(rack.effectStatus[id] == [.ready], "NAM Player nicht geladen: \(String(describing: rack.effectStatus[id]))")
        }
        /// Main-Lücke messen: ein Sprung über 2 s zwischen zwei kurzen Schlafphasen ist ein Hänger.
        func pause(_ seconds: Double) async throws {
            let end = Date().addingTimeInterval(seconds)
            var last = Date()
            while Date() < end {
                try await Task.sleep(nanoseconds: 20_000_000)
                let gap = Date().timeIntervalSince(last)
                if gap > 2 { slow.append(String(format: "Main-Lücke %.1f s nach %@", gap, log.last ?? "-")) }
                last = Date()
            }
        }

        try await addNAM()
        var rng = Rng(x: 0x9E37_79B9_7F4A_7C15)
        enum Op: CaseIterable { case editor, arm, play, closeEditor, disarm, stop, remove }
        for round in 0..<24 {
            log.append("Runde \(round)")
            if rack.effectStatus[id]?.isEmpty ?? true { try await addNAM() }
            var ops = Op.allCases.shuffled(using: &rng)
            // Der iMac-Fall zuerst und dann in jeder vierten Runde: Aufnahme läuft, Editor zu, Effekt weg.
            if round % 4 == 0 { ops = [.editor, .arm, .play, .closeEditor, .remove, .stop, .disarm] }
            for op in ops {
                switch op {
                case .editor: timed("Editor öffnen") { rack.openEffectEditor(id, index: 0) }
                case .arm: timed("Scharf") { if !rack.linear.isArmed(id) { engine.toggleLinearArm(id) } }
                case .play: timed("Start") { engine.play() }
                case .closeEditor: timed("Editor schließen") { rack.closeEditors(id) }
                case .disarm: timed("Entschärfen") { if rack.linear.isArmed(id) { engine.toggleLinearArm(id) } }
                case .stop: timed("Stopp") { engine.stop() }
                case .remove: timed("Effekt entfernen") { if !(rack.effectStatus[id]?.isEmpty ?? true) { rack.removeEffect(at: 0, from: id) } }
                }
                try await pause(Double(rng.next() % 600) / 1000 + 0.1)
            }
        }
        timed("Stopp") { engine.stop() }
        timed("Entschärfen") { if rack.linear.isArmed(id) { engine.toggleLinearArm(id) } }
        timed("Editor schließen") { rack.closeEditors(id) }
        let settled = await rack.linear.finishAllRecordings(timeout: 10)
        #expect(settled, "Aufnahme nicht abgeschlossen")
        #expect(slow.isEmpty, "Langsame Schritte: \(slow) — Verlauf: \(log.suffix(30))")
        try? "\(log.joined(separator: "\n"))\n".write(toFile: NSTemporaryDirectory() + "nam-repro.txt", atomically: true, encoding: .utf8)
    }
}
