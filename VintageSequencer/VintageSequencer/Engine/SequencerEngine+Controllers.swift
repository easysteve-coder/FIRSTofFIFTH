import Atomics
import AppKit
import AudioToolbox
import Combine
import CoreMIDI
import Foundation

// MARK: - Controller-Zuweisung (v1.20.453, Auftrag CC-Zuweisung 19.12.2026)
//
// Stephan: das Sustainpedal soll live den Kick des Federhalls und die Rotordrehzahl eines Leslie-Effekts schalten.
// Effekte bekommen kein MIDI; FoF legt eingehende Regler selbst auf Plug-in-Parameter.
//
// Schreibweg: Zuweisungen gehören dem Kanal im Rack (`InstrumentChannelData.controls`); jede Änderung ist ein
// Undo-Schritt mit der ganzen Liste vorher/nachher (wie die Hüllkurven). Echtzeit: `publishControllerTable` löst alle
// Zuweisungen auf (Warteschlange, Belegung, Bereich) und veröffentlicht sie an `LiveKeys.controls`; der
// Empfangsthread setzt die Werte über den Live-Ring der Warteschlange (`pushLiveParameter`, Offset 0). Die
// Plug-in-Oberfläche sieht Umschalter, Halten und Stetig über `AUParameter.setValue` auf Main (30 Hz, nur bei neuen
// Werten); den Taster nicht (ein Momentparameter wie „Kick“ setzt sich selbst zurück, ein nachgereichter Wert löste
// ihn erneut aus). Lernen: erst den Parameter im Plug-in bewegen (`ParameterLearn` über alle Kanäle mit offenem
// Plug-in-Fenster), dann den Regler betätigen.

/// Main-Zustand der Controller-Zuweisungen: Lernphase für die Oberfläche, Platzvergabe und Anzeige-Rückmeldung.
final class ControllerHub: ObservableObject {
    enum Phase: Equatable { case idle, parameter, controller(String) }
    @Published fileprivate(set) var phase: Phase = .idle
    /// Zuweisungen (Kanal + ID), deren Ziel gerade aufgelöst ist (die anderen zeigt die Liste als „ohne Ziel“).
    @Published fileprivate(set) var resolved: Set<ControlKey> = []

    /// Platz je Zuweisung, gebunden an Kanal und ID (Codex 166-2: auch kopierte Kanäle mit gleicher ID). `signature`:
    /// Eingang, Verhalten, Werte und Zielbelegung; ändert sie sich, beginnt der Zustand neu (neuer Stempel, Codex 166-5).
    fileprivate var slots: [ControlKey: ControlSlot] = [:]
    fileprivate var freeSlots: [Int32] = Array((0..<Int32(ControllerTable.capacity)).reversed())
    fileprivate var nextStamp: UInt32 = 0
    fileprivate var published: [ControllerEntry] = []
    fileprivate var mirrors: [(state: Int, stamp: UInt32, channel: UUID, ref: ParameterRef)] = []
    fileprivate var mirrorSeen: [Int: UInt32] = [:]
    fileprivate var mirrorTimer: DispatchSourceTimer?
    // Lernen, zweite Phase: gelerntes Ziel und die Plug-in-Instanz, zu der es gehört (Codex 166-6).
    fileprivate var pending: (ref: ParameterRef, channel: UUID, document: Int, unit: ObjectIdentifier?)?
    fileprivate var captureTimer: DispatchSourceTimer?
    fileprivate var escape: Any?
    fileprivate var timeout: DispatchWorkItem?
    fileprivate(set) var learnSession = 0
    /// Looper-Pedale: Loop-Slot → Kanal (aus der letzten Veröffentlichung) und das Lernen eines Pedals.
    var looperSlots: [Int: (channel: UUID, input: UInt32)] = [:]
    // Ein physischer Eingang pro Projekt. Der Eingangsplatz bleibt beim Zielwechsel erhalten.
    fileprivate let pedalKey = ControlKey(channel: UUID(), id: UUID())
    @Published fileprivate(set) var projectPedal: LooperPedal?
    @Published fileprivate(set) var pedalTarget: UUID?
    @Published var pedalMode: PedalMode = .unavailable
    /// Laufende freie Aufnahme (v1.20.474, Stephan: kein optisches Feedback): Kanal und Beginn, für die Anzeige der Spur.
    struct FreeRecording: Equatable { let channel: UUID; let since: Date }
    @Published var freeRecording: FreeRecording?
    enum PedalMode: Equatable { case unavailable, free, closing, play, tempo(Int, Int), meter(String), ending }
    @Published fileprivate(set) var learnedPedal: LooperPedal?
    fileprivate var learnedGeneration: UInt32 = 0
    fileprivate var pedalGeneration: UInt64 = 0
    var droppedPedalEdges = 0
    fileprivate var looperLearn: (channel: UUID, document: Int)?
    /// Gestenerkennung je Loop-Kanal (Main).
    var looperGesture: [UUID: LooperGesture] = [:]

    static let captureLimit: TimeInterval = 30
}

/// Platz einer Zuweisung (Main). `input`/`value`: Signaturen von Eingang bzw. Verhalten, Werten und Ziel; `held`: Ziel
/// und B eines Tasters/Haltens, um ein beim Umstellen oder Löschen gehaltenes Pedal zurückzunehmen (Codex 167).
struct ControlSlot {
    var state: Int32
    var stamp: UInt32
    var inputStamp: UInt32
    var startsAtA: Bool
    var input: [UInt64]
    var value: [UInt64]
    var held: (ref: ParameterRef, channel: UUID, a: Float, b: Float)?
}

/// Zuweisung eindeutig: Kanal und ID.
struct ControlKey: Hashable {
    let channel: UUID
    let id: UUID
}

extension SequencerEngine {

    // MARK: Schreibweg

    /// Zuweisungen eines Kanals setzen, ein Undo-Schritt. false = nichts geändert.
    @discardableResult
    func setChannelControls(_ id: UUID, _ list: [ControllerMapping], actionName: String) -> Bool {
        guard let old = rack.channel(id)?.controls else { return false }
        let new = Array(list.prefix(ControllerMapping.maxPerChannel))
        guard old != new, new.allSatisfy(\.isValid) else { return false }
        rack.setControls(new, for: id)
        guard rack.channel(id)?.controls == new else { return false }
        if let um = undoManager {
            registerReversibleUndo(um: um, target: self, actionName: actionName,
                                   forward: { e in e.rack.setControls(new, for: id); e.controlsDidChange() },
                                   backward: { e in e.rack.setControls(old, for: id); e.controlsDidChange() })
        }
        controlsDidChange()
        return true
    }

    /// Eine Zuweisung ändern (gleiche ID, gleicher Kanal).
    @discardableResult
    func updateControl(_ m: ControllerMapping, in channel: UUID) -> Bool {
        guard var list = rack.channel(channel)?.controls, let i = list.firstIndex(where: { $0.id == m.id }) else { return false }
        list[i] = m
        return setChannelControls(channel, list, actionName: strings.undoControllerEdit)
    }

    @discardableResult
    func removeControl(_ id: UUID, in channel: UUID) -> Bool {
        guard var list = rack.channel(channel)?.controls else { return false }
        list.removeAll { $0.id == id }
        return setChannelControls(channel, list, actionName: strings.undoControllerRemove)
    }

    fileprivate func controlsDidChange() {
        // Selbst geschriebene Ziele haben sich geändert: eine laufende Parameter-Lernphase kennt sie nicht (Codex 166-7).
        if controllers.phase == .parameter { cancelControllerLearn(announce: true) }
        publishControllerTable()
        rack.updateSleep(wakeOnly: true)
        objectWillChange.send()
    }

    /// Auch Zuweisungen ohne Quellenfilter dürfen keine gehaltene Lage über eine Trennung tragen.
    func pedalSourcesChanged() {
        let hub = controllers
        guard let entry = hub.published.first(where: { $0.looper }) else { return }
        // Fremde Geräte dürfen einen gehaltenen Tritt nicht abbrechen. Bei Altzuweisungen
        // ohne Quellenfilter zählt nur eine tatsächlich vom Empfangsthread gemeldete Lage.
        if entry.source == 0 {
            guard liveKeys.controls.isDown(Int(entry.state), input: entry.inputStamp) else { return }
        } else if midi.keySources.contains(entry.source) { return }
        resetPedalInputs()
    }

    func resetPedalInputs() {
        controllers.learnedGeneration = 0
        controllers.pedalGeneration &+= 1
        publishControllerTable()
    }

    // MARK: Auflösung und Veröffentlichung

    /// Alle Zuweisungen auflösen und an den Empfangsthread geben (nur bei Änderung). Main; billig, läuft mit jeder
    /// Veröffentlichung des Snapshots, bei Änderungen der Keyboard-Quellen und der Zuweisungen.
    func publishControllerTable() {
        let hub = controllers
        // Plätze verschwundener Zuweisungen zuerst freigeben (Codex 166-9), dann vergeben.
        var all: Set<ControlKey> = []
        if hub.projectPedal != nil { all.insert(hub.pedalKey) }
        for c in rack.channels {
            for m in c.controls { all.insert(ControlKey(channel: c.id, id: m.id)) }
        }
        for (k, s) in hub.slots where !all.contains(k) {
            releaseHeld(s)
            hub.slots[k] = nil; hub.freeSlots.append(s.state); hub.mirrorSeen[Int(s.state)] = nil
        }
        var list: [ControllerEntry] = []
        var mirrors: [(state: Int, stamp: UInt32, channel: UUID, ref: ParameterRef)] = []
        var resolved: Set<ControlKey> = []
        var sourceRefs: [Int32: MIDIEndpointRef]? = nil
        for c in rack.channels {
            for m in c.controls {
                let key = ControlKey(channel: c.id, id: m.id)
                guard let t = rack.resolveParameter(m.target, in: c.id) else { continue }
                let effect = t.queue >= 0
                let queue = effect ? t.queue : rack.route(for: c.id)
                // Eingefrorenes Instrument spielt nicht live (v1.20.113); seine Effekte schon.
                guard queue >= 0, effect || !rack.isFrozen(c.id) else { continue }
                let epoch = effect ? t.epoch : rack.routeEpoch(for: c.id)
                var source: UInt32 = 0
                if let u = m.source {
                    if sourceRefs == nil { sourceRefs = Self.uniqueIDs(midi.inputs.map(\.ref)) }
                    guard let ep = sourceRefs?[u] else { continue }          // Gerät nicht angeschlossen
                    source = UInt32(ep)
                }
                let lo = Swift.min(t.min, t.max), hi = Swift.max(t.min, t.max)
                func clamp(_ v: Float) -> Float { Swift.min(hi, Swift.max(lo, v)) }
                let button = m.mode == .button
                let a = button ? t.max : clamp(m.a), b = button ? t.min : clamp(m.b)
                let modeCode: UInt64 = button ? 0 : m.mode == .toggle ? 1 : m.mode == .hold ? 2 : 3
                let input: [UInt64] = [UInt64(m.cc), UInt64(bitPattern: Int64(m.midiChannel ?? -1)), UInt64(source)]
                let value: [UInt64] = [modeCode, UInt64(a.bitPattern), UInt64(b.bitPattern), effect ? 1 : 0,
                                       UInt64(queue), UInt64(epoch), t.address]
                let held = button || m.mode == .hold ? (m.target, c.id, a, b) : nil
                guard let slot = controllerSlot(for: key, mapping: m, input: input, value: value, held: held) else { continue }
                list.append(ControllerEntry(cc: UInt8(m.cc), channel: Int8(m.midiChannel.map { $0 - 1 } ?? -1),
                                            source: source, mode: m.mode, pass: m.passThrough, effect: effect,
                                            queue: Int32(queue), epoch: epoch, address: t.address, a: a, b: b,
                                            state: slot.state, stamp: slot.stamp, inputStamp: slot.inputStamp,
                                            startsAtA: slot.startsAtA, mirror: !button))
                resolved.insert(key)
                if !button { mirrors.append((Int(slot.state), slot.stamp, c.id, m.target)) }
            }
        }
        // Eine Route. Bei Fokuswechsel ändert sich nur der Zielstempel, nicht die physische Pedallage.
        var looperSlots: [Int: (channel: UUID, input: UInt32)] = [:]
        func appendPedal() {
            guard let p = hub.projectPedal, let id = hub.pedalTarget, rack.channel(id)?.audioLoop != nil else { return }
            let slotIndex = rack.route(for: id)
            guard slotIndex >= 0 else { return }
            var source: UInt32 = 0
            if let u = p.source {
                if sourceRefs == nil { sourceRefs = Self.uniqueIDs(midi.inputs.map(\.ref)) }
                guard let ep = sourceRefs?[u], midi.keySources.contains(ep) else { return }
                source = UInt32(ep)
            }
            let input = [UInt64(p.cc), UInt64(p.midiChannel ?? 0), UInt64(source), hub.pedalGeneration]
            let value: [UInt64] = [9, UInt64(slotIndex), UInt64(rack.routeEpoch(for: .audioLoop(id)))]
            let pseudo = ControllerMapping(cc: p.cc, target: ParameterRef(address: 0, name: "Looper"), mode: .button, a: 0, b: 0)
            guard let slot = controllerSlot(for: hub.pedalKey, mapping: pseudo, input: input, value: value, held: nil) else { return }
            list.append(ControllerEntry(cc: UInt8(p.cc), channel: Int8(p.midiChannel.map { $0 - 1 } ?? -1), source: source,
                                        mode: .button, pass: false, effect: false, queue: Int32(slotIndex), epoch: hub.learnedGeneration,
                                        address: 0, a: 0, b: 0, state: slot.state, stamp: slot.stamp,
                                        inputStamp: slot.inputStamp, startsAtA: false, looper: true, learning: hub.looperLearn != nil, mirror: false))
            if hub.looperLearn == nil { looperSlots[slotIndex] = (id, slot.stamp) }
        }
        appendPedal()
        for (index, route) in hub.looperSlots where looperSlots[index]?.input != route.input {
            hub.looperGesture[route.channel]?.hold?.cancel()
            hub.looperGesture[route.channel] = nil
        }
        hub.looperSlots = looperSlots
        looperPedalsDidChange()
        refreshLooperFreeCapture()
        if list != hub.published { liveKeys.controls.publish(list); hub.published = list }
        hub.mirrors = mirrors
        if hub.resolved != resolved { hub.resolved = resolved }
        updateMirrorTimer()
    }

    /// Zustandsplatz einer Zuweisung. Neuer `stamp` bei neuer Vergabe oder geänderten Werten/Verhalten/Ziel, neuer
    /// `inputStamp` bei neuer Vergabe oder anderem Eingang. Der Umschalter beginnt beim gerade gültigen Wert: steht das
    /// Ziel auf A, wechselt der erste Tritt auf B. Ändert sich ein Taster/Halten, während sein Pedal unten ist, geht das
    /// alte Ziel auf B zurück.
    private func controllerSlot(for key: ControlKey, mapping m: ControllerMapping, input: [UInt64], value: [UInt64],
                                held: (ref: ParameterRef, channel: UUID, a: Float, b: Float)?) -> ControlSlot? {
        let hub = controllers
        let old = hub.slots[key]
        if let o = old, o.input == input, o.value == value { return o }
        if let o = old {
            // Nur Werte geändert, Pedal weiter unten, gleiches Ziel (Codex 169): gleich das neue A setzen statt auf B
            // zurück – ein reines Schaltpedal sendet bis zum Loslassen nichts mehr.
            if o.input == input, let h = o.held, let n = held, h.ref == n.ref, h.channel == n.channel,
               liveKeys.controls.isDown(Int(o.state), input: o.inputStamp) {
                if let p = controllerParameter(n.ref, in: n.channel), p.value != n.a { p.setValue(n.a, originator: nil) }
            } else {
                releaseHeld(o)
            }
        }
        let state: Int32
        if let o = old { state = o.state } else {
            guard let f = hub.freeSlots.popLast() else { return nil }
            state = f
        }
        func next() -> UInt32 { hub.nextStamp &+= 1; if hub.nextStamp == 0 { hub.nextStamp = 1 }; return hub.nextStamp }
        // Taster/Halten mit neuem Eingang: auch neuer Wertstempel, damit ein noch ungelesener Spiegelwert des alten
        // Eingangs das zurückgesetzte Ziel nicht wieder einschaltet (Codex 168).
        let stamp = old?.value == value && (old?.input == input || m.mode == .toggle || m.mode == .continuous)
            ? old!.stamp : next()
        let inputStamp = old?.input == input ? old!.inputStamp : next()
        var atA = old?.startsAtA ?? false
        if stamp != old?.stamp, m.mode == .toggle, let p = controllerParameter(m.target, in: key.channel) {
            atA = abs(p.value - m.a) < 1e-4
        }
        let s = ControlSlot(state: state, stamp: stamp, inputStamp: inputStamp, startsAtA: atA, input: input, value: value,
                            held: held)
        hub.slots[key] = s
        if stamp != old?.stamp { hub.mirrorSeen[Int(state)] = nil }
        return s
    }

    /// Taster/Halten, dessen Pedal unter der bisherigen Belegung unten steht: Ziel auf B zurück (Main, über den
    /// Parameterbaum; der Empfangsthread kennt die alte Zuweisung nicht mehr).
    /// Ein bereits angenommenes Einschalten kann noch in der Warteschlange stehen oder ein Leser der alten Tabelle es
    /// gerade einreihen (Codex 168): nach zwei Renderdurchläufen noch einmal auf B setzen, wenn das Ziel dann auf A steht.
    private func releaseHeld(_ s: ControlSlot) {
        guard let h = s.held, liveKeys.controls.isDown(Int(s.state), input: s.inputStamp) else { return }
        if let p = controllerParameter(h.ref, in: h.channel), p.value != h.b { p.setValue(h.b, originator: nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            // Nur ein nachgereichtes altes A zurücknehmen, keinen inzwischen gültigen anderen Wert (Codex 169).
            guard let p = self?.controllerParameter(h.ref, in: h.channel), p.value == h.a, h.a != h.b else { return }
            p.setValue(h.b, originator: nil)
        }
    }

    /// CoreMIDI-`uniqueID` je Endpunkt.
    static func uniqueIDs(_ refs: [MIDIEndpointRef]) -> [Int32: MIDIEndpointRef] {
        var out: [Int32: MIDIEndpointRef] = [:]
        for r in refs {
            var u: Int32 = 0
            if MIDIObjectGetIntegerProperty(r, kMIDIPropertyUniqueID, &u) == noErr { out[u] = r }
        }
        return out
    }

    /// Parameterobjekt eines Ziels (Main), für Anzeige, Wertenamen und Rückmeldung.
    func controllerParameter(_ ref: ParameterRef, in channel: UUID) -> AUParameter? {
        guard let src = rack.parameterSource(of: ref, in: channel),
              let l = rack.learnSources(channel).first(where: { $0.source.id == src.id }) else { return nil }
        return l.tree?.parameter(withAddress: ref.address)
    }

    // MARK: Anzeige im Plug-in

    private func updateMirrorTimer() {
        let hub = controllers
        if hub.mirrors.isEmpty { hub.mirrorTimer?.cancel(); hub.mirrorTimer = nil; return }
        guard hub.mirrorTimer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + .milliseconds(33), repeating: .milliseconds(33), leeway: .milliseconds(10))
        t.setEventHandler { [weak self] in self?.mirrorControllerValues() }
        t.resume()
        hub.mirrorTimer = t
    }

    /// Neue Werte der Zuweisungen in den Parameterbaum (die Oberfläche des Plug-ins zeigt sie, gespeicherte
    /// Plug-in-Zustände enthalten sie).
    func mirrorControllerValues() {
        let hub = controllers
        for m in hub.mirrors {
            let (seq, stamp, v) = liveKeys.controls.mirror(m.state)
            // Nur Werte der aktuellen Vergabe (Codex 166-1): ein Wert des Vorgängers auf diesem Platz zählt nicht.
            guard seq != 0, stamp == m.stamp, hub.mirrorSeen[m.state] != seq else { continue }
            hub.mirrorSeen[m.state] = seq
            if let p = controllerParameter(m.ref, in: m.channel), p.value != v { p.setValue(v, originator: nil) }
        }
    }

    // MARK: Ziele, die FoF selbst schreibt (vom Lernen ausgenommen)

    /// Quelle und Adresse aller Ziele eines Kanals, die FoF selbst bewegt: CC-Spuren, Plug-in-Hüllkurven, Zuweisungen.
    func selfWrittenParameters(in channel: UUID) -> [(String, UInt64)] {
        var refs: [ParameterRef] = []
        for p in patterns {
            for t in p.tracks where t.lane.kind == .cc && t.instrumentID == channel { if let r = t.lane.ccParameter { refs.append(r) } }
        }
        for lane in rack.channel(channel)?.automation ?? [] { if case .parameter(let r) = lane.target { refs.append(r) } }
        refs += (rack.channel(channel)?.controls ?? []).map(\.target)
        return rack.returningParameters(channel) + refs.compactMap { r in
            rack.parameterSource(of: r, in: channel).map { ($0.id, r.address) }
        }
    }

    // MARK: Lernen

    /// Lernen starten (oder abbrechen, wenn es läuft): Parameter im Plug-in bewegen, dann Regler betätigen. `channel`:
    /// nur dieser Kanal (sein Plug-in-Fenster öffnet sich bei Bedarf); nil = alle Kanäle mit offenem Plug-in-Fenster.
    func toggleControllerLearn(channel: UUID? = nil) {
        if controllers.phase != .idle { cancelControllerLearn(announce: true); return }
        if let ch = channel, !rack.anyEditorOpen(ch) { rack.openInstrumentEditor(ch) }
        let channels = channel.map { [$0] } ?? rack.channels.map(\.id).filter { rack.anyEditorOpen($0) }
        guard !channels.isEmpty else { showTransportHint(strings.controllerLearnOpenPlugin); return }
        var sources: [ParameterLearn.Source] = []
        var exclude: [(UUID, String, UInt64)] = []
        for ch in channels {
            for var s in rack.learnSources(ch) { s.channel = ch; sources.append(s) }
            exclude += selfWrittenParameters(in: ch).map { (ch, $0.0, $0.1) }
        }
        guard !sources.isEmpty else { showTransportHint(strings.ccLearnNoPlugins); return }
        let document = documentEpoch
        controllers.learnSession &+= 1
        parameterLearn.startAcrossChannels(
            key: UUID(), sources: sources, exclude: exclude,
            units: { [weak self] in channels.flatMap { self?.rack.learnSources($0).map(\.unit) ?? [] } },
            learned: { [weak self] ref, ch in
                guard let self, self.documentEpoch == document, self.rack.channel(ch) != nil else {
                    self?.cancelControllerLearn(announce: true); return
                }
                self.awaitController(ref, channel: ch, document: document)
            },
            ended: { [weak self] ok in
                guard let self, !ok, self.controllers.phase == .parameter else { return }
                self.controllers.phase = .idle
                self.showTransportHint(self.strings.ccLearnCancelled, beep: false)
            })
        controllers.phase = .parameter
        showTransportHint(strings.controllerLearnMoveParameter, beep: false)
    }

    /// Looper-Pedal lernen (v1.20.458): nächsten Regler vom Keyboard als Pedal der Loop-Spur `channel` übernehmen.
    func learnLooperPedal(channel: UUID) {
        if controllers.phase != .idle { cancelControllerLearn(announce: false) }
        guard rack.channel(channel)?.audioLoop != nil else { return }
        controllers.learnSession &+= 1
        guard !controllers.looperGesture.values.contains(where: { $0.freeStart != nil }) else {
            showTransportHint(strings.looperFreeRecording)
            return
        }
        selectLoopTarget(channel)
        guard controllers.pedalTarget == channel else { return }
        controllers.learnedPedal = nil
        controllers.pedalGeneration &+= 1
        controllers.looperLearn = (channel, documentEpoch)
        publishControllerTable()
        startCapture(name: strings.looperPedalName)
    }

    /// Zweite Phase: auf den ersten Regler vom Keyboard warten.
    private func awaitController(_ ref: ParameterRef, channel: UUID, document: Int) {
        controllers.pending = (ref, channel, document, learnedUnit(ref, in: channel))
        startCapture(name: ref.name)
    }

    private func startCapture(name: String) {
        let hub = controllers
        hub.phase = .controller(name)
        let session = hub.learnSession
        midi.armControllerCapture(true, pedal: hub.looperLearn != nil)
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + .milliseconds(20), repeating: .milliseconds(20))
        t.setEventHandler { [weak self] in
            guard let self, self.controllers.learnSession == session, let cap = self.midi.takeControllerCapture() else { return }
            self.finishControllerLearn(cap)
        }
        t.resume()
        hub.captureTimer = t
        hub.escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53, let self, self.controllers.phase != .idle else { return event }
            self.cancelControllerLearn(announce: true); return nil
        }
        let w = DispatchWorkItem { [weak self] in
            if self?.controllers.learnSession == session { self?.cancelControllerLearn(announce: true) }
        }
        hub.timeout = w
        DispatchQueue.main.asyncAfter(deadline: .now() + ControllerHub.captureLimit, execute: w)
        showTransportHint(strings.controllerLearnPress(name), beep: false)
    }

    func selectLoopTarget(_ id: UUID) {
        guard rack.channel(id)?.audioLoop != nil, controllers.pedalTarget != id else { return }
        if let session = controllers.looperLearn, session.channel != id {
            cancelControllerLearn(announce: true)
        }
        if controllers.looperGesture.values.contains(where: { $0.freeStart != nil }) {
            showTransportHint(strings.looperFreeRecording)
            return
        }
        controllers.pedalTarget = id
        lastAudioLoopTrack = looperTrack(id)?.id
        publishControllerTable()
    }

    func resetProjectPedal() {
        cancelControllerLearn(announce: false)
        controllers.pedalGeneration &+= 1
        controllers.learnedGeneration = 0
        controllers.pedalTarget = nil
        controllers.projectPedal = nil
        lastAudioLoopTrack = nil
        publishControllerTable()
    }

    func installProjectPedal(_ pedal: LooperPedal?, target: UUID?) {
        controllers.projectPedal = pedal
        controllers.pedalTarget = target
        lastAudioLoopTrack = target.flatMap { looperTrack($0)?.id }
        publishControllerTable()
    }

    private func applyProjectPedal(_ pedal: LooperPedal?) {
        controllers.projectPedal = pedal
        hasUnsavedChanges = true
        controlsDidChange()
    }

    /// Die Auswahl ist Bedienzustand. Undo ändert nur die Projektzuweisung.
    @discardableResult
    func setLooperPedalUndoable(_ id: UUID?, _ p: LooperPedal?, actionName: String) -> Bool {
        guard p?.isValid != false else { return false }
        if p != nil {
            guard let id, rack.channel(id)?.audioLoop != nil else { return false }
            selectLoopTarget(id)
            guard controllers.pedalTarget == id else { return false }
        }
        let old = controllers.projectPedal
        guard old != p else { return false }
        applyProjectPedal(p)
        if let um = undoManager {
            registerReversibleUndo(um: um, target: self, actionName: actionName,
                                   forward: { $0.applyProjectPedal(p) },
                                   backward: { $0.applyProjectPedal(old) })
        }
        return true
    }

    /// Regler erfasst: Zuweisung mit passender Grundeinstellung anlegen (ein Undo-Schritt).
    func finishControllerLearn(_ cap: (source: UInt32, channel: Int, cc: Int)) {
        if let l = controllers.looperLearn {
            defer { endControllerLearn() }
            guard documentEpoch == l.document, rack.channel(l.channel)?.audioLoop != nil else { return }
            // Kanal und Quelle mit lernen (Codex 170-1): das Sustain eines zweiten Keyboards bleibt beim Klavier.
            let src = Self.uniqueIDs(midi.inputs.map(\.ref)).first { UInt32($0.value) == cap.source }
            let name = src.flatMap { s in midi.inputs.first { $0.ref == s.value }?.name }
            let pedal = LooperPedal(cc: cap.cc, midiChannel: cap.channel + 1, source: src?.key, sourceName: name)
            guard cap.source == 0 || (src != nil && midi.keySources.contains(cap.source)) else {
                showTransportHint(strings.ccLearnCancelled)
                return
            }
            controllers.learnedGeneration = UInt32(midi.controllerCaptureArmed.load(ordering: .acquiring))
            if controllers.projectPedal == pedal ||
                setLooperPedalUndoable(l.channel, pedal, actionName: strings.undoLooperPedal) {
                controllers.learnedPedal = pedal
                showTransportHint(strings.looperPedalAssigned(cap.cc), beep: false)
            }
            return
        }
        guard let p = controllers.pending else { return }
        guard controllerLearnTargetAlive() else { cancelControllerLearn(announce: true); return }
        endControllerLearn()
        guard documentEpoch == p.document, let list = rack.channel(p.channel)?.controls else { return }
        guard list.count < ControllerMapping.maxPerChannel else { showTransportHint(strings.controllerFull); return }
        let m = defaultMapping(cc: cap.cc, target: p.ref, channel: p.channel)
        if setChannelControls(p.channel, list + [m], actionName: strings.undoControllerAssign) {
            showTransportHint(strings.controllerAssigned(cap.cc, p.ref.name), beep: false)
        }
    }

    /// Grundeinstellung (Auftrag): Auswahl mit mehr als zwei Werten → Umschalter erster ↔ letzter Wert (Rotor
    /// Slow ↔ Fast); zwei Werte (Schalter, Auslöser) → Taster (Kick); stetiger Parameter → Stetig, an einem
    /// Pedal (CC 64 … 69) Taster.
    func defaultMapping(cc: Int, target: ParameterRef, channel: UUID) -> ControllerMapping {
        let range = rack.resolveParameter(target, in: channel)
        let lo = range.map { Swift.min($0.min, $0.max) } ?? 0, hi = range.map { Swift.max($0.min, $0.max) } ?? 1
        let names = controllerParameter(target, in: channel)?.valueStrings ?? []
        let mode: ControllerMode
        if names.count > 2 { mode = .toggle }
        else if names.count == 2 || hi - lo == 1 && lo == 0 && controllerParameter(target, in: channel)?.unit == .boolean { mode = .button }
        else { mode = (64...69).contains(cc) ? .button : .continuous }
        return ControllerMapping(cc: cc, target: target, mode: mode, a: lo, b: hi)
    }

    /// Plug-in-Instanz eines Ziels (Prüfung, dass die zweite Lernphase noch dieselbe meint).
    private func learnedUnit(_ ref: ParameterRef, in channel: UUID) -> ObjectIdentifier? {
        guard let src = rack.parameterSource(of: ref, in: channel) else { return nil }
        return rack.learnSources(channel).first { $0.source.id == src.id }?.unit
    }

    func cancelParameterAssignmentIfNeeded(_ channel: UUID) {
        if controllers.phase == .parameter || controllers.pending?.channel == channel {
            cancelControllerLearn(announce: true)
        }
    }

    /// Gibt es Kanal, Dokument und die gelernte Plug-in-Instanz noch?
    private func controllerLearnTargetAlive() -> Bool {
        if let l = controllers.looperLearn {
            return documentEpoch == l.document && rack.channel(l.channel)?.audioLoop != nil
        }
        guard let p = controllers.pending else { return false }
        return documentEpoch == p.document && rack.channel(p.channel) != nil && rack.resolveParameter(p.ref, in: p.channel) != nil
            && learnedUnit(p.ref, in: p.channel) == p.unit
    }

    /// Struktur des Racks geändert (Kanal weg, Plug-in getauscht): die zweite Lernphase endet sofort (Codex 166-6).
    func controllerLearnStructureDidChange() {
        guard case .controller = controllers.phase, !controllerLearnTargetAlive() else { return }
        cancelControllerLearn(announce: true)
    }

    /// Lernen beenden (beide Phasen).
    func cancelControllerLearn(announce: Bool) {
        let was = controllers.phase
        if was == .parameter { parameterLearn.cancel() }
        endControllerLearn()
        if announce, was != .idle { showTransportHint(strings.ccLearnCancelled, beep: false) }
    }

    private func endControllerLearn() {
        let hub = controllers
        hub.learnSession &+= 1
        midi.armControllerCapture(false)
        hub.captureTimer?.cancel(); hub.captureTimer = nil
        if let e = hub.escape { NSEvent.removeMonitor(e) }
        hub.escape = nil
        hub.timeout?.cancel(); hub.timeout = nil
        hub.pending = nil
        let wasPedal = hub.looperLearn != nil
        hub.looperLearn = nil
        hub.phase = .idle
        if wasPedal { publishControllerTable() }
    }

    // MARK: Anzeige

    /// „Kanal · Plug-in · Parameter“; ohne aufgelöstes Ziel kein (womöglich falscher) Plug-in-Name (Codex 166-10).
    func controlTargetText(_ m: ControllerMapping, channel: InstrumentChannelData) -> String {
        let plugin = rack.resolveParameter(m.target, in: channel.id) != nil
            ? rack.parameterSource(of: m.target, in: channel.id)?.name ?? "–" : "–"
        return "\(channel.name) · \(plugin) · \(m.target.name)"
    }

    /// Wertebereich und Wertenamen eines Ziels (nil ohne Ziel).
    func controlRange(_ m: ControllerMapping, channel: UUID) -> (min: Float, max: Float, names: [String])? {
        guard let t = rack.resolveParameter(m.target, in: channel) else { return nil }
        return (Swift.min(t.min, t.max), Swift.max(t.min, t.max), controllerParameter(m.target, in: channel)?.valueStrings ?? [])
    }

    /// Wird ein Plug-in des Kanals live gesteuert (Hinweis am Rack-Platz)? Instrument (nil) oder Effekt-Instanz; nur
    /// aufgelöste Ziele zählen, ein getauschtes Plug-in trägt kein ◆ (Codex 166-10).
    func isLiveControlled(channel: UUID, effectInstance: UUID?) -> Bool {
        (rack.channel(channel)?.controls ?? []).contains { m in
            let slot = effectInstance == nil ? m.target.effect == nil && m.target.effectInstance == nil
                                             : m.target.effectInstance == effectInstance
            return slot && rack.resolveParameter(m.target, in: channel) != nil
        }
    }
}
