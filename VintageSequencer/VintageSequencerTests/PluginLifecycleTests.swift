import Testing
import Foundation
import AVFoundation
import AppKit
@testable import VintageSequencer

// v1.18.5 — PluginLifecycle (Zerlegung des Racks, Schritt 5): Editorfenster gehören dem
// Lebenszyklus. Ein Editor, der vor dem Eintreffen seines Fensters geschlossen wird, darf
// nicht verwaist auftauchen; ein zweiter Aufruf während des Anforderns öffnet kein zweites.

@MainActor @Suite(.serialized) struct PluginLifecycleTests {

    private func delayUnit() -> AVAudioUnit { AVAudioUnitDelay() }

    private func settle(_ ms: UInt64 = 600) async throws {
        try await Task.sleep(nanoseconds: ms * 1_000_000)
    }

    private func windows(titled title: String) -> [NSWindow] {
        NSApp.windows.filter { $0.title == title && $0.isVisible }
    }

    /// v1.20.151: Plug-ins im Hilfsprozess laden der Reihe nach. Der nächste Auftrag beginnt erst,
    /// wenn der Abschluss des vorigen (dort setzt das Rack den Klangzustand) gelaufen ist.
    @Test func helperProcessLoadsOneAfterAnother() async throws {
        let life = PluginLifecycle(hostSync: HostSync(), recorder: AudioDiagnostics())
        var started = 0
        var pending: [(AVAudioUnit?) -> Void] = []
        life._instantiateBackend = { _, done in started += 1; pending.append(done) }
        let ref = PluginRef(description: AVAudioUnitDelay().audioComponentDescription, name: "Delay")
        var finished: [Int] = []
        var startedWhenFinished: [Int] = []
        for i in 0..<3 {
            life.instantiate(ref) { _ in finished.append(i); startedWhenFinished.append(started) }
        }
        #expect(started == 1 && life.waitingHelperLoads == 2, "nur ein Auftrag zur Zeit")
        pending.removeFirst()(AVAudioUnitDelay())
        try await waitUntil(10) { finished == [0] && started == 2 }
        #expect(finished == [0] && startedWhenFinished == [1], "Abschluss lief, bevor der nächste begann")
        #expect(started == 2 && life.waitingHelperLoads == 1)
        pending.removeFirst()(nil)                                   // gescheitert: geht trotzdem weiter
        try await waitUntil(10) { started == 3 }
        #expect(started == 3 && life.waitingHelperLoads == 0)
        pending.removeFirst()(AVAudioUnitDelay())
        try await waitUntil(10) { finished == [0, 1, 2] }
        #expect(finished == [0, 1, 2])
    }

    @Test func unansweredHelperLoadDoesNotBlockTheRest() async throws {
        let saved = PluginLifecycle.helperLoadTimeout
        PluginLifecycle.helperLoadTimeout = 0.05
        defer { PluginLifecycle.helperLoadTimeout = saved }
        let life = PluginLifecycle(hostSync: HostSync(), recorder: AudioDiagnostics())
        var started = 0
        life._instantiateBackend = { _, _ in started += 1 }           // antwortet nie
        let ref = PluginRef(description: AVAudioUnitDelay().audioComponentDescription, name: "Delay")
        life.instantiate(ref) { _ in }
        life.instantiate(ref) { _ in }
        #expect(started == 1)
        try await settle(300)
        #expect(started == 2, "nach der Zeitgrenze beginnt der nächste")
    }

    @Test func editorClosedBeforeArrivalStaysClosed() async throws {
        let life = PluginLifecycle(hostSync: HostSync(), recorder: AudioDiagnostics())
        let key = PluginLifecycle.Editor.effect(UUID())
        let title = "PLT-close-\(UUID().uuidString.prefix(6))"
        life.openEditor(key, unit: delayUnit(), title: title)
        life.closeEditor(key)
        try await settle()
        #expect(life.window(key) == nil)
        #expect(windows(titled: title).isEmpty)
    }

    @Test func secondOpenWhilePendingOpensOneWindow() async throws {
        let life = PluginLifecycle(hostSync: HostSync(), recorder: AudioDiagnostics())
        let key = PluginLifecycle.Editor.effect(UUID())
        let title = "PLT-once-\(UUID().uuidString.prefix(6))"
        let unit = delayUnit()
        life.openEditor(key, unit: unit, title: title)
        life.openEditor(key, unit: unit, title: title)
        try await settle()
        let w = try #require(life.window(key))
        #expect(windows(titled: title).count == 1)
        life.closeEditor(key)
        #expect(!w.isVisible)
        #expect(life.window(key) == nil)
    }

    /// Nicht installiertes Plug-in (v1.20.106, iMac mit fehlendem UADx Lion 68): Abschluss sofort
    /// mit nil, ohne Auftrag an den Hilfsprozess; ein installiertes gilt als vorhanden.
    @Test func missingPluginFailsAtOnceWithoutLoading() async throws {
        var bogus = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: 0x5A5A5A5A,
                                              componentManufacturer: 0x5A5A5A5A, componentFlags: 0, componentFlagsMask: 0)
        #expect(!PluginLifecycle.isInstalled(&bogus))
        var reverb = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: 0x72766232,
                                               componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        #expect(PluginLifecycle.isInstalled(&reverb), "AUReverb2 gehört zum System")
        let life = PluginLifecycle(hostSync: HostSync(), recorder: AudioDiagnostics())
        var result: AVAudioUnit?? = .none
        life.instantiate(PluginRef(description: bogus, name: "Fehlt")) { result = .some($0) }
        var waited = 0
        while result == nil, waited < 1_000 { try await Task.sleep(nanoseconds: 5_000_000); waited += 5 }
        #expect(waited < 200, "sofort, nicht nach einer Wartezeit")
        #expect(result.map { $0 == nil } == true)
    }

    @Test func stateRoundTrip() throws {
        let a = AVAudioUnitDelay(); a.delayTime = 0.42
        let data = try #require(PluginLifecycle.stateData(of: a))
        let b = AVAudioUnitDelay()
        PluginLifecycle.restoreState(data, into: b)
        #expect(abs(b.delayTime - 0.42) < 0.0001)
    }
}

// v1.20.107 — Effektplatz zieht über AppKit (Stephan: Tauschen geht auf dem iMac nicht, das
// Ziehen begann unter macOS 12 nie): mit Nutzlast fängt die Ansicht linkes Feld und Mitte ab,
// das rechte Feld bleibt dem Menü; ein Klick ohne Ziehen löst die Taste seines Feldes aus.
@MainActor @Suite struct MixerSlotDragTests {
    private func event(_ type: NSEvent.EventType, x: CGFloat) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 10), modifierFlags: [], timestamp: 0,
                           windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    @Test func slotWithPayloadTakesClicksExceptTheMenuField() {
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 120, height: 24))
        let v = HoverTracker.View(frame: host.bounds)
        host.addSubview(v)
        #expect(v.hitTest(NSPoint(x: 60, y: 10)) == nil, "ohne Nutzlast durchlässig wie bisher")
        var clicked: [Int] = []
        v.dragPayload = { "fofx|x" }
        v.click = { clicked.append($0) }
        #expect(v.hitTest(NSPoint(x: 10, y: 10)) === v)
        #expect(v.hitTest(NSPoint(x: 60, y: 10)) === v)
        #expect(v.hitTest(NSPoint(x: 110, y: 10)) == nil, "rechtes Feld bleibt dem Menü")
        v.mouseDown(with: event(.leftMouseDown, x: 10)); v.mouseUp(with: event(.leftMouseUp, x: 10))
        v.mouseDown(with: event(.leftMouseDown, x: 60)); v.mouseUp(with: event(.leftMouseUp, x: 61))
        #expect(clicked == [0, 1])
    }
}

// v1.20.110 — Plug-ins im eigenen Prozess (Einstellung je Rechner und Plug-in).
@MainActor @Suite(.serialized) struct InProcessPluginTests {
    private static let reverb = PluginRef(description: AudioComponentDescription(
        componentType: kAudioUnitType_Effect, componentSubType: 0x72766232, componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0, componentFlagsMask: 0), name: "AUReverb2")
    /// Surge XT (Instrument), falls installiert: prüft die Signatur-Erlaubnis für fremde Plug-ins.
    nonisolated private static let surge = PluginRef(description: AudioComponentDescription(
        componentType: kAudioUnitType_MusicDevice, componentSubType: 0x53675854, componentManufacturer: 0x566D6241,
        componentFlags: 0, componentFlagsMask: 0), name: "Surge XT")
    nonisolated private static var surgeInstalled: Bool { var d = surge.componentDescription; return PluginLifecycle.isInstalled(&d) }

    private func load(_ ref: PluginRef) async -> AVAudioUnit? {
        let life = PluginLifecycle(hostSync: HostSync(), recorder: AudioDiagnostics())
        return await withCheckedContinuation { c in life.instantiate(ref) { c.resume(returning: $0) } }
    }

    @Test func settingIsPerComponentAndLoadsInProcess() async throws {
        let saved = UserDefaults.standard.stringArray(forKey: PluginLifecycle.inProcessKey)
        defer { UserDefaults.standard.set(saved, forKey: PluginLifecycle.inProcessKey) }
        UserDefaults.standard.removeObject(forKey: PluginLifecycle.inProcessKey)
        #expect(!PluginLifecycle.runsInProcess(Self.reverb))
        PluginLifecycle.setRunsInProcess(true, Self.reverb)
        #expect(PluginLifecycle.runsInProcess(Self.reverb) && !PluginLifecycle.runsInProcess(Self.surge))
        let unit = try #require(await load(Self.reverb))
        #expect(unit.auAudioUnit.parameterTree != nil)
        PluginLifecycle.setRunsInProcess(false, Self.reverb)
        #expect(!PluginLifecycle.runsInProcess(Self.reverb))
    }

    @Test(.enabled(if: InProcessPluginTests.surgeInstalled)) func thirdPartyPluginLoadsInProcess() async throws {
        let saved = UserDefaults.standard.stringArray(forKey: PluginLifecycle.inProcessKey)
        defer { UserDefaults.standard.set(saved, forKey: PluginLifecycle.inProcessKey) }
        PluginLifecycle.setRunsInProcess(true, Self.surge)
        let unit = await load(Self.surge)
        #expect(unit != nil, "fremdes Plug-in im eigenen Prozess (Bibliotheksprüfung aus)")
    }
}
