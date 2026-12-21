import Foundation
import Testing
import Atomics
import AVFoundation
@testable import VintageSequencer

/// Controller-Zuweisung (v1.20.453): Regler vom Keyboard steuern Plug-in-Parameter live.
@MainActor
struct ControllerMappingTests {

    /// Instrument- und Effekt-Warteschlangen (je zwei, aktiv) und ein Keyboard-Empfänger.
    private final class Rig {
        let queues: UnsafeMutablePointer<Unmanaged<AUEventQueue>>
        let fx: UnsafeMutablePointer<Unmanaged<AUEventQueue>>
        let keys: LiveKeys
        init() {
            queues = .allocate(capacity: 2); fx = .allocate(capacity: 2)
            for i in 0..<2 {
                let q = AUEventQueue(); q.setActive(true); queues[i] = Unmanaged.passRetained(q)
                let f = AUEventQueue(); f.setActive(true); fx[i] = Unmanaged.passRetained(f)
            }
            keys = LiveKeys(queues: queues, count: 2, owner: NSObject(), effectQueues: fx, effectCount: 2)
        }
        deinit {
            for i in 0..<2 { queues[i].release(); fx[i].release() }
            queues.deallocate(); fx.deallocate()
        }
        func epoch(effect: Bool, _ i: Int) -> UInt32 { (effect ? fx : queues)[i].takeUnretainedValue().currentEpoch }

        /// Was der nächste Render-Durchlauf ausgäbe: MIDI-Bytes und Parameter (Adresse, Wert).
        func drain(effect: Bool, _ i: Int) -> (midi: [[UInt8]], params: [(UInt64, Float)]) {
            var midi: [[UInt8]] = [], params: [(UInt64, Float)] = []
            (effect ? fx : queues)[i].takeUnretainedValue().render(
                hostStart: 1_000, hostValid: true, frames: 512, ticksPerFrame: 1,
                emit: { _, p in midi.append([UInt8(truncatingIfNeeded: p), UInt8(truncatingIfNeeded: p >> 8), UInt8(truncatingIfNeeded: p >> 16)]) },
                emitParameter: { _, a, v in params.append((a, v)) })
            return (midi, params)
        }

        func entry(cc: UInt8 = 64, mode: ControllerMode, a: Float, b: Float, effect: Bool = true, queue: Int32 = 0,
                   address: UInt64 = 7, pass: Bool = false, channel: Int8 = -1, source: UInt32 = 0, state: Int32 = 0,
                   stamp: UInt32 = 1, startsAtA: Bool = false) -> ControllerEntry {
            ControllerEntry(cc: cc, channel: channel, source: source, mode: mode, pass: pass, effect: effect, queue: queue,
                            epoch: epoch(effect: effect, Int(queue)), address: address, a: a, b: b, state: state,
                            stamp: stamp, startsAtA: startsAtA, mirror: mode != .button)
        }
    }

    private func values(_ p: [(UInt64, Float)]) -> [Float] { p.map(\.1) }

    /// Taster (Kick): Pedal runter → Maximum, hoch → Minimum; wiederholte Werte derselben Lage lösen nichts aus.
    @Test func buttonFollowsPedalEdges() {
        let r = Rig()
        r.keys.controls.publish([r.entry(mode: .button, a: 1, b: 0)])
        r.keys.receive(0xB0, 64, 127)
        r.keys.receive(0xB0, 64, 100)          // Halbpedal: immer noch unten, kein zweiter Kick
        #expect(values(r.drain(effect: true, 0).params) == [1])
        r.keys.receive(0xB0, 64, 0)
        r.keys.receive(0xB0, 64, 10)
        #expect(values(r.drain(effect: true, 0).params) == [0])
        r.keys.receive(0xB0, 64, 127)
        #expect(values(r.drain(effect: true, 0).params) == [1], "neuer Tritt, neuer Kick")
    }

    /// Umschalter (Rotor): jeder Tritt wechselt; Loslassen ändert nichts. Steht das Ziel auf A, geht der erste Tritt auf B.
    @Test func toggleSwitchesOnEveryPress() {
        let r = Rig()
        r.keys.controls.publish([r.entry(mode: .toggle, a: 0, b: 2, startsAtA: true)])
        var out: [Float] = []
        for _ in 0..<3 { r.keys.receive(0xB0, 64, 127); r.keys.receive(0xB0, 64, 0) }
        out = values(r.drain(effect: true, 0).params)
        #expect(out == [2, 0, 2])
        // Neue Vergabe (anderer Stempel), Ziel nicht auf A: erster Tritt auf A.
        r.keys.controls.publish([r.entry(mode: .toggle, a: 0, b: 2, stamp: 2, startsAtA: false)])
        r.keys.receive(0xB0, 64, 127)
        #expect(values(r.drain(effect: true, 0).params) == [0])
    }

    @Test func holdAndContinuous() {
        let r = Rig()
        r.keys.controls.publish([r.entry(mode: .hold, a: 2, b: 0),
                                 r.entry(cc: 11, mode: .continuous, a: 10, b: 20, address: 9, state: 1)])
        r.keys.receive(0xB0, 64, 127); r.keys.receive(0xB0, 64, 0)
        r.keys.receive(0xB0, 11, 0); r.keys.receive(0xB0, 11, 127); r.keys.receive(0xB0, 11, 127)
        let p = r.drain(effect: true, 0).params
        #expect(p.filter { $0.0 == 7 }.map(\.1) == [2, 0])
        #expect(p.filter { $0.0 == 9 }.map(\.1) == [10, 20], "gleicher Wert zweimal: einmal gesendet")
    }

    /// Ein Regler, zwei Ziele (Kick und Rotor); Kanal- und Quellenfilter.
    @Test func oneControllerManyTargetsAndFilters() {
        let r = Rig()
        r.keys.controls.publish([
            r.entry(mode: .button, a: 1, b: 0, queue: 0, address: 1, state: 0),
            r.entry(mode: .toggle, a: 0, b: 2, queue: 1, address: 2, state: 1),
            r.entry(mode: .button, a: 1, b: 0, queue: 0, address: 3, channel: 5, state: 2),
            r.entry(mode: .button, a: 1, b: 0, queue: 0, address: 4, source: 42, state: 3)])
        r.keys.receive(0xB0, 64, 127, source: 7)
        #expect(r.drain(effect: true, 0).params.map(\.0) == [1])
        #expect(values(r.drain(effect: true, 1).params) == [0])
        r.keys.receive(0xB5, 64, 127, source: 42)       // Kanal 6, Quelle 42
        #expect(r.drain(effect: true, 0).params.map(\.0) == [3, 4], "Kanal-6-Ziel und Quelle-42-Ziel; das allgemeine ist schon unten")
    }

    /// „Nur steuern“: der Regler erreicht das Instrument nicht; „auch ans Instrument“: wie bisher.
    @Test func passThroughDecidesWhatTheInstrumentGets() {
        let r = Rig()
        r.keys.setTarget(0)
        r.keys.controls.publish([r.entry(mode: .button, a: 1, b: 0)])
        r.keys.receive(0xB0, 64, 127); r.keys.receive(0xB0, 64, 0)
        #expect(r.drain(effect: false, 0).midi.isEmpty, "kein Sustain beim Instrument")
        #expect(values(r.drain(effect: true, 0).params) == [1, 0])
        r.keys.controls.publish([r.entry(mode: .button, a: 1, b: 0, pass: true, stamp: 2)])
        r.keys.receive(0xB0, 64, 127)
        #expect(r.drain(effect: false, 0).midi == [[0xB0, 64, 127]])
        // Pedal am Instrument gehalten, dann „nur steuern“: das Loslassen gibt es trotzdem frei.
        r.keys.controls.publish([r.entry(mode: .button, a: 1, b: 0, stamp: 3)])
        r.keys.receive(0xB0, 64, 0)
        #expect(r.drain(effect: false, 0).midi == [[0xB0, 64, 0]])
    }

    /// Ziel auf dem Instrument des Kanals; eine abgelöste Belegung bekommt nichts.
    @Test func instrumentTargetAndStaleEpoch() {
        let r = Rig()
        var e = r.entry(mode: .button, a: 1, b: 0, effect: false, queue: 1)
        r.keys.controls.publish([e])
        r.keys.receive(0xB0, 64, 127)
        #expect(values(r.drain(effect: false, 1).params) == [1])
        e.epoch &+= 1; e.stamp = 2
        r.keys.controls.publish([e])
        r.keys.receive(0xB0, 64, 0)
        #expect(r.drain(effect: false, 1).params.isEmpty)
    }

    /// Codex 166-1: der Rückkanal trägt den Stempel der Vergabe; ein Wert des Vorgängers auf demselben Platz ist erkennbar.
    @Test func mirrorCarriesItsStamp() {
        let r = Rig()
        r.keys.controls.publish([r.entry(cc: 11, mode: .continuous, a: 0, b: 1, stamp: 5)])
        r.keys.receive(0xB0, 11, 127)
        var m = r.keys.controls.mirror(0)
        #expect(m.stamp == 5 && m.value == 1 && m.seq == 1)
        r.keys.controls.publish([r.entry(mode: .hold, a: 1, b: 0, stamp: 6)])
        m = r.keys.controls.mirror(0)
        #expect(m.stamp == 5, "noch der alte Wert, Main verwirft ihn am Stempel")
    }

    /// Codex 166-4: eine abgelehnte Zustellung ändert den Zustand nicht; das Loslassen kommt danach noch an.
    @Test func rejectedPushIsNotCommitted() {
        let r = Rig()
        r.keys.controls.publish([r.entry(mode: .button, a: 1, b: 0)])
        r.fx[0].takeUnretainedValue().setActive(false)
        r.keys.receive(0xB0, 64, 127)                       // abgelehnt
        #expect(r.keys.controls.rejected.load(ordering: .relaxed) == 1)
        r.fx[0].takeUnretainedValue().setActive(true)
        r.keys.receive(0xB0, 64, 0)
        #expect(r.drain(effect: true, 0).params.isEmpty, "nie unten gewesen: kein Aus (Codex 168)")
        r.keys.receive(0xB0, 64, 127)
        r.keys.receive(0xB0, 64, 0)
        #expect(values(r.drain(effect: true, 0).params) == [1, 0])
    }

    /// Codex 166-3: ein Sostenuto, das vor der Zuweisung ans Instrument ging, wird beim Loslassen dort freigegeben.
    @Test func forwardedSostenutoIsReleasedWhenNowControlled() {
        let r = Rig()
        r.keys.setTarget(0)
        r.keys.receive(0xB0, 66, 127)
        #expect(r.drain(effect: false, 0).midi == [[0xB0, 66, 127]])
        r.keys.controls.publish([r.entry(cc: 66, mode: .button, a: 1, b: 0)])
        r.keys.receive(0xB0, 66, 0)
        #expect(r.drain(effect: false, 0).midi == [[0xB0, 66, 0]])
    }

    /// Codex 167/168: eine Flut von Zuweisungswerten belegt nie den Vorrat der Note-Offs.
    @Test func controllerFloodLeavesNotesAlone() {
        let r = Rig()
        r.keys.setTarget(0)
        r.keys.controls.publish([r.entry(cc: 11, mode: .continuous, a: 0, b: 1, effect: false, queue: 0)])
        r.keys.receive(0x90, 60, 100)
        for i in 0..<600 { r.keys.receive(0xB0, 11, UInt8(i % 2 == 0 ? 10 : 20)) }
        #expect(r.keys.controls.rejected.load(ordering: .relaxed) > 0, "Normalplatz voll")
        r.keys.receive(0x80, 60, 0)
        let midi = r.drain(effect: false, 0).midi
        #expect(midi.first == [0x90, 60, 100] && midi.last == [0x80, 60, 0], "das Note-Off kommt trotz Flut an")
    }

    /// Codex 167: Werte bei gehaltenem Pedal ändern ist keine neue Flanke (Umschalter schaltet nicht erneut).
    @Test func valueEditWhileHeldIsNoNewPress() {
        let r = Rig()
        r.keys.controls.publish([r.entry(mode: .toggle, a: 0, b: 1, stamp: 1)])
        r.keys.receive(0xB0, 64, 127)
        #expect(values(r.drain(effect: true, 0).params) == [0])
        let e = r.entry(mode: .toggle, a: 0, b: 0.5, stamp: 2)
        r.keys.controls.publish([e])
        r.keys.receive(0xB0, 64, 100)
        #expect(r.drain(effect: true, 0).params.isEmpty)
        #expect(r.keys.controls.isDown(0, input: 0))
        r.keys.receive(0xB0, 64, 0)
        #expect(!r.keys.controls.isDown(0, input: 0))
    }

    /// Codex 168: Parameter und Anschlag bleiben in Eingangsreihenfolge.
    @Test func parameterAndNoteKeepOrder() {
        let r = Rig()
        r.keys.setTarget(0)
        r.keys.controls.publish([r.entry(cc: 11, mode: .continuous, a: 0, b: 1, effect: false, queue: 0)])
        r.keys.receive(0xB0, 11, 127)
        r.keys.receive(0x90, 60, 100)
        var order: [String] = []
        r.queues[0].takeUnretainedValue().render(hostStart: 1_000, hostValid: true, frames: 512, ticksPerFrame: 1,
                                                 emit: { _, _ in order.append("note") }, emitParameter: { _, _, _ in order.append("param") })
        #expect(order == ["param", "note"])
    }

    /// Codex 168: Taster-Rückkehr nutzt nur ihren eigenen Vorrat; Note-Offs behalten ihren.
    @Test func controlReleasesNeverTakeNoteOffReserve() {
        let r = Rig()
        r.keys.setTarget(0)
        r.keys.controls.publish([r.entry(mode: .button, a: 1, b: 0, effect: false, queue: 0)])
        for k in 0..<128 { r.keys.receive(0x90, UInt8(k), 100) }        // Platz bis zum Normalabstand füllen
        _ = r.drain(effect: false, 0)
        for k in 0..<128 { r.keys.receive(0x90, UInt8(k), 100) }
        r.keys.receive(0xB0, 64, 127)
        for _ in 0..<400 { r.keys.receive(0xB0, 1, 3); r.keys.receive(0xB0, 1, 4) }   // unzugewiesen, füllt bis zum Abstand
        r.keys.receive(0xB0, 64, 0)
        for k in 0..<128 { r.keys.receive(0x80, UInt8(k), 0) }
        let out = r.drain(effect: false, 0)
        #expect(out.midi.filter { $0[0] == 0x80 }.count == 128, "alle Note-Offs")
    }

    /// Codex 166-9: Platz für alle Zuweisungen aller Kanäle.
    @Test func tableHoldsEveryMapping() {
        #expect(ControllerTable.capacity >= ControllerMapping.maxPerChannel * InstrumentRack.maxChannels)
    }

    /// Codex 166-2: ein kopierter Kanal bekommt eigene Zuweisungs-IDs.
    @Test func duplicatedChannelGetsOwnMappingIDs() throws {
        let e = SequencerEngine()
        e.undoManager = nil
        let ch = try #require(e.rack.addChannel(name: "A"))
        let m = ControllerMapping(cc: 64, target: ParameterRef(address: 1, name: "Kick"), mode: .button, a: 1, b: 0)
        #expect(e.setChannelControls(ch, [m], actionName: "a"))
        let copy = try #require(e.rack.duplicateChannel(ch, name: "B"))
        let c = try #require(e.rack.channel(copy)?.controls.first)
        #expect(c.id != m.id && c.cc == 64 && c.target == m.target)
    }

    // MARK: Projekt

    private func channelWith(_ m: [ControllerMapping]) -> InstrumentChannelData {
        var c = InstrumentChannelData(name: "Gitarre")
        c.controls = m
        return c
    }

    @Test func roundTripAndStrictDecode() throws {
        let ref = ParameterRef(address: 12, name: "Kick", component: "aufx-sprg-fxch", effect: 0, effectInstance: UUID())
        var m = ControllerMapping(cc: 64, target: ref, mode: .toggle, a: 0, b: 2)
        m.midiChannel = 3; m.source = 1234; m.sourceName = "Keys"; m.passThrough = true
        let c = channelWith([m])
        let data = try JSONEncoder().encode(c)
        #expect(try JSONDecoder().decode(InstrumentChannelData.self, from: data) == c)
        // Ohne Zuweisungen kein Schlüssel.
        let plain = try JSONEncoder().encode(InstrumentChannelData(name: "x"))
        #expect(!String(decoding: plain, as: UTF8.self).contains("controls"))
        // Ungültige Nummer: Datei abgelehnt.
        var bad = m; bad.cc = 200
        let badData = try JSONEncoder().encode(channelWith([bad]))
        #expect(throws: (any Error).self) { try JSONDecoder().decode(InstrumentChannelData.self, from: badData) }
    }

    /// Undo setzt die ganze Liste zurück; ein Ziel ohne Plug-in bleibt erhalten und gilt als „ohne Ziel“.
    @Test func undoAndUnresolvedTarget() throws {
        let e = SequencerEngine()
        let um = e.documentUndo; um.groupsByEvent = false
        e.undoManager = um
        let ch = try #require(e.rack.addChannel(name: "Gitarre"))
        let ref = ParameterRef(address: 1, name: "Rotor Speed", component: "aufx-lazy-test", effect: 0, effectInstance: UUID())
        let m = ControllerMapping(cc: 64, target: ref, mode: .toggle, a: 0, b: 2)
        um.beginUndoGrouping()
        #expect(e.setChannelControls(ch, [m], actionName: "a"))
        um.endUndoGrouping()
        #expect(e.rack.channel(ch)?.controls == [m])
        #expect(!e.controllers.resolved.contains(ControlKey(channel: ch, id: m.id)), "Plug-in fehlt: ohne Ziel")
        um.undo()
        #expect(e.rack.channel(ch)?.controls.isEmpty == true)
        um.redo()
        #expect(e.rack.channel(ch)?.controls == [m])
    }

    /// Grundeinstellung beim Lernen: Pedal auf stetigen Parameter → Taster, sonst Stetig.
    @Test func learnedDefaults() throws {
        let e = SequencerEngine()
        let ch = try #require(e.rack.addChannel(name: "A"))
        let ref = ParameterRef(address: 1, name: "Mix")
        #expect(e.defaultMapping(cc: 64, target: ref, channel: ch).mode == .button)
        #expect(e.defaultMapping(cc: 11, target: ref, channel: ch).mode == .continuous)
    }
}

/// Ende-zu-Ende mit einem echten Effekt (AUDelay): Pedal runter → das Ziel springt, der Wert steht im Parameterbaum.
@Suite(.serialized) struct ControllerMappingRealEffectTests {
    @MainActor @Test func pedalMovesEffectParameter() async throws {
        let e = SequencerEngine()
        let ch = try #require(e.rack.addChannel(name: "Hall")); e.rack.setMuted(ch, true)
        e.rack.addEffect(PluginRef(description: AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_Delay,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0),
            name: "AUDelay"), to: ch)
        try await waitUntil(150) { e.rack.effectStatus[ch]?.first != .loading }
        try #require(e.rack.effectStatus[ch]?.first == .ready, "AUDelay nicht ladbar")
        let src = try #require(e.rack.learnSources(ch).first { $0.source.effectIndex == 0 })
        let p = try #require(src.parameters.first { $0.address == 0 })          // Wet/Dry Mix 0 … 100
        let ref = InstrumentRack.parameterRef(p, of: src.source)
        let m = ControllerMapping(cc: 64, target: ref, mode: .hold, a: p.max, b: p.min)
        #expect(e.setChannelControls(ch, [m], actionName: "a"))
        #expect(e.controllers.resolved.contains(ControlKey(channel: ch, id: m.id)))
        let before = e.liveKeys.controls.delivered.load(ordering: .relaxed)
        e.liveKeys.receive(0xB0, 64, 127)
        #expect(e.liveKeys.controls.delivered.load(ordering: .relaxed) == before + 1)
        try await waitUntil(30) { e.controllerParameter(ref, in: ch)?.value == p.max }
        #expect(e.controllerParameter(ref, in: ch)?.value == p.max)
        // Codex 169: A bei gehaltenem Pedal ändern – das neue A gilt sofort und bleibt.
        var edited = m; edited.a = 50
        #expect(e.updateControl(edited, in: ch))
        #expect(e.controllerParameter(ref, in: ch)?.value == 50)
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(e.controllerParameter(ref, in: ch)?.value == 50)
        e.liveKeys.receive(0xB0, 64, 0)
        try await waitUntil(30) { e.controllerParameter(ref, in: ch)?.value == p.min }
        #expect(e.controllerParameter(ref, in: ch)?.value == p.min)
    }
}

/// Codex 168: Halten bekommt bei weiter gedrücktem Pedal das neue A; ein neuer Eingang beginnt den Stetigwert neu.
@MainActor
struct ControllerStampTests {
    @Test func holdResendsAndContinuousRestarts() {
        let q = AUEventQueue(); q.setActive(true)
        let qs = UnsafeMutablePointer<Unmanaged<AUEventQueue>>.allocate(capacity: 1); qs[0] = Unmanaged.passRetained(q)
        defer { qs[0].release(); qs.deallocate() }
        let keys = LiveKeys(queues: qs, count: 1, owner: NSObject(), effectQueues: qs, effectCount: 1)
        func entry(_ cc: UInt8, _ mode: ControllerMode, a: Float, b: Float, stamp: UInt32, input: UInt32, state: Int32 = 0) -> ControllerEntry {
            ControllerEntry(cc: cc, channel: -1, source: 0, mode: mode, pass: false, effect: true, queue: 0, epoch: q.currentEpoch,
                            address: 1, a: a, b: b, state: state, stamp: stamp, inputStamp: input, startsAtA: false, mirror: true)
        }
        func params() -> [Float] {
            var v: [Float] = []
            q.render(hostStart: 1_000, hostValid: true, frames: 512, ticksPerFrame: 1, emit: { _, _ in }, emitParameter: { _, _, x in v.append(x) })
            return v
        }
        keys.controls.publish([entry(64, .hold, a: 1, b: 0, stamp: 1, input: 1)])
        keys.receive(0xB0, 64, 127)
        #expect(params() == [1])
        keys.controls.publish([entry(64, .hold, a: 0.5, b: 0, stamp: 2, input: 1)])
        keys.receive(0xB0, 64, 100)
        #expect(params() == [0.5])
        keys.controls.publish([entry(11, .continuous, a: 0, b: 1, stamp: 3, input: 2)])
        keys.receive(0xB0, 11, 127)
        #expect(params() == [1])
        keys.controls.publish([entry(12, .continuous, a: 0, b: 1, stamp: 3, input: 3)])
        keys.receive(0xB0, 12, 127)
        #expect(params() == [1], "neuer Eingang: derselbe Wert geht wieder hinaus")
    }
}
