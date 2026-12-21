import Atomics
import Foundation

// MARK: - Live-Spiel über MIDI-Keyboards (v1.20.23)
//
// Stephan: „Das Instrument des markierten Tracks müsste man mit einem angeschlossenen MIDI
// Keyboard spielen können." Alle angeschlossenen MIDI-Quellen spielen das Instrument der Spur
// mit dem blauen Rahmen (`LaneFocus`).
//
// Threads:
//   - `receive`: CoreMIDI-Empfangsthread des Keyboard-Eingangs (ein Thread je Client) —
//     einziger Produzent der Live-Ringe (`AUEventQueue.pushLive`) und einziger Besitzer der
//     Notentabelle. Kein Heap, kein Lock.
//   - `setTarget`: Main, bei Fokus- oder Routingänderung — nur ein Atomic.
//
// Ein Note-Off geht immer an den Kanal, der das Note-On bekam (Fokuswechsel bei gehaltener
// Taste lässt nichts hängen). Gehaltenes Pedal und verbogene Tonhöhe werden am alten Kanal
// zurückgesetzt, sobald das nächste Ereignis einen neuen Kanal sieht. Instrumente spielen
// immer Kanal 1 (v1.18.33).
final class LiveKeys {
    private let queues: UnsafeMutablePointer<Unmanaged<AUEventQueue>>
    private let count: Int
    /// Effekt-Warteschlangen (Controller-Zuweisung auf Effekt-Parameter, v1.20.453).
    private let effectQueues: UnsafeMutablePointer<Unmanaged<AUEventQueue>>?
    private let effectCount: Int
    /// Controller-Zuweisungen (v1.20.453): Main veröffentlicht, dieser Empfänger liest.
    let controls = ControllerTable()
    /// Besitzer der Warteschlangen (Rack): lebt mindestens so lange wie dieser Empfänger. Der
    /// Empfangsthread kann noch liefern, während die Engine abgebaut wird (Testvolllauf: Zugriff
    /// auf freigegebene Warteschlangen, v1.20.27).
    private let owner: AnyObject
    /// Slot des Ziels, −1 = keins (Main schreibt).
    private let target = ManagedAtomic<Int>(-1)

    // Nur Empfangsthread:
    /// Je Taste: Slot + 1, der das Note-On bekam (0 = keine gehaltene Note), und die Belegung
    /// des Slots beim Anschlag — ein späteres Off trifft nie eine neue Instanz (Codex R7-03).
    private let held: UnsafeMutablePointer<Int16>
    private let heldEpoch: UnsafeMutablePointer<UInt32>
    private var lastSlot = -1
    /// Je Schaltpedal CC 64 … 69 (Sustain, Portamento, Sostenuto, Soft, Legato, Hold 2): Slot + Belegung, an dem es
    /// unten angenommen wurde (−1 = keiner). Ein Loslassen geht dorthin, auch wenn der Regler inzwischen nur steuert
    /// (Codex 166-3) oder das Ziel gewechselt hat.
    private let pedalSlot: UnsafeMutablePointer<Int>
    private let pedalEpoch: UnsafeMutablePointer<UInt32>
    private var bendSlot = -1, bendEpoch: UInt32 = 0

    init(queues: UnsafeMutablePointer<Unmanaged<AUEventQueue>>, count: Int, owner: AnyObject,
         effectQueues: UnsafeMutablePointer<Unmanaged<AUEventQueue>>? = nil, effectCount: Int = 0) {
        self.queues = queues
        self.count = count
        self.effectQueues = effectQueues
        self.effectCount = effectQueues == nil ? 0 : effectCount
        self.owner = owner
        held = .allocate(capacity: 128)
        held.initialize(repeating: 0, count: 128)
        heldEpoch = .allocate(capacity: 128)
        heldEpoch.initialize(repeating: 0, count: 128)
        pedalSlot = .allocate(capacity: 6); pedalSlot.initialize(repeating: -1, count: 6)
        pedalEpoch = .allocate(capacity: 6); pedalEpoch.initialize(repeating: 0, count: 6)
    }
    deinit {
        held.deinitialize(count: 128); held.deallocate()
        heldEpoch.deinitialize(count: 128); heldEpoch.deallocate()
        pedalSlot.deallocate(); pedalEpoch.deallocate()
    }

    // MARK: Main

    func setTarget(_ slot: Int) { target.store(slot >= 0 && slot < count ? slot : -1, ordering: .releasing) }
    var currentTarget: Int { target.load(ordering: .acquiring) }

    // MARK: Empfangsthread

    @inline(__always) @discardableResult
    private func push(_ slot: Int, _ b0: UInt8, _ b1: UInt8, _ b2: UInt8, epoch: UInt32? = nil,
                      release: Bool = false) -> Bool {
        queues[slot]._withUnsafeGuaranteedRef { $0.pushLive(b0, b1, b2, epoch: epoch, release: release) }
    }
    @inline(__always)
    private func epoch(_ slot: Int) -> UInt32 { queues[slot]._withUnsafeGuaranteedRef { $0.currentEpoch } }

    /// Abschlüsse (Note-Off, Pedal aus, Tonhöhe Mitte) nutzen den Vorrat des Live-Rings
    /// (`AUEventQueue.liveReleaseReserve`, v1.20.48): sie finden immer Platz, stehen hinter
    /// ihrem Anschlag und tragen dessen Belegung — eine neue Instanz erreichen sie nie.
    /// Gezählt wird nur ein unmöglicher Rest (`releaseRejected`).
    let releaseRejected = ManagedAtomic<Int>(0)
    private func release(_ s: Int, _ b0: UInt8, _ b1: UInt8, _ b2: UInt8, _ e: UInt32) {
        let r = queues[s]._withUnsafeGuaranteedRef { $0.pushLiveResult(b0, b1, b2, epoch: e, release: true) }
        if r == .full { releaseRejected.wrappingIncrement(ordering: .relaxed) }
    }
    /// Normaler Push; true nur, wenn wirklich übernommen (Besitz entsteht nur dann, R9-01).
    @inline(__always)
    private func accept(_ slot: Int, _ b0: UInt8, _ b1: UInt8, _ b2: UInt8, epoch e: UInt32) -> Bool {
        queues[slot]._withUnsafeGuaranteedRef { $0.pushLiveResult(b0, b1, b2, epoch: e) } == .accepted
    }

    /// Mitschnitt für die MIDI-Aufnahme (v1.20.93): Noten mit Empfangszeit, nur solange Main
    /// aufnimmt. Unabhängig vom Ziel — auch ohne Instrument wird aufgenommen.
    let recordRing = MIDIRecordRing()
    #if DEBUG
    /// Tests: Pause des Produzenten zwischen Token und Empfangszeit.
    var _afterRecordToken: (() -> Void)?
    #endif

    /// Ziel einer Controller-Zuweisung beliefern (Live-Ring der Warteschlange, Offset 0).
    @inline(__always)
    private func pushControl(_ effect: Bool, _ q: Int, _ address: UInt64, _ value: Float, _ epoch: UInt32,
                             _ release: Bool) -> Bool {
        if effect {
            guard let fx = effectQueues, q >= 0, q < effectCount else { return false }
            return fx[q]._withUnsafeGuaranteedRef {
                $0.pushLiveParameter(address: address, value: value, epoch: epoch, release: release)
            }
        }
        guard q >= 0, q < count else { return false }
        return queues[q]._withUnsafeGuaranteedRef {
            $0.pushLiveParameter(address: address, value: value, epoch: epoch, release: release)
        }
    }

    /// Eine Kanalnachricht des Keyboards (Status mit beliebigem Kanal). `source`: Endpunkt der Quelle (0 = unbekannt).
    func receive(_ status: UInt8, _ d1: UInt8, _ d2: UInt8, source: UInt32 = 0, time: UInt64 = 0) {
        let kind = status & 0xF0
        if kind == 0x90 || kind == 0x80 {
            // Offen und Generation vor der Empfangszeit erfassen (R28f-05).
            let token = recordRing.token()
            if token.open {
                #if DEBUG
                _afterRecordToken?()
                #endif
                recordRing.push(on: kind == 0x90 && d2 > 0, note: d1 & 0x7F, velocity: d2 & 0x7F,
                                host: mach_absolute_time(), generation: token.generation)
            }
        }
        let t = target.load(ordering: .acquiring)
        if t != lastSlot {
            // Neuer Kanal: Pedal und Tonhöhenrad am alten freigeben.
            for i in 0..<6 where pedalSlot[i] >= 0 && pedalSlot[i] != t {
                release(pedalSlot[i], 0xB0, UInt8(64 + i), 0, pedalEpoch[i]); pedalSlot[i] = -1
            }
            if bendSlot >= 0, bendSlot != t { release(bendSlot, 0xE0, 0, 64, bendEpoch); bendSlot = -1 }
            lastSlot = t
        }
        let key = Int(d1 & 0x7F)
        // Controller-Zuweisung (v1.20.453): ein „nur steuernder“ Regler erreicht das Instrument nicht. Ein Pedal, das vor
        // der Zuweisung schon am Instrument hielt, wird trotzdem freigegeben.
        if kind == 0xB0, controls.handle(source: source, channel: status & 0x0F, cc: d1 & 0x7F, value: d2 & 0x7F,
                                         time: time, push: pushControl) {
            if (64...69).contains(d1), d2 < 64, pedalSlot[Int(d1) - 64] >= 0 {
                let i = Int(d1) - 64
                release(pedalSlot[i], 0xB0, d1, d2, pedalEpoch[i]); pedalSlot[i] = -1
            }
            return
        }
        switch kind {
        case 0x90 where d2 > 0:
            guard t >= 0 else { return }
            let prev = Int(held[key]) - 1
            if prev >= 0, prev != t { release(prev, 0x80, d1, 0, heldEpoch[key]); held[key] = 0 }   // dieselbe Taste woanders noch an
            let e = epoch(t)
            if accept(t, 0x90, d1, d2, epoch: e) { held[key] = Int16(t + 1); heldEpoch[key] = e }
        case 0x80, 0x90:
            let s = Int(held[key]) - 1
            guard s >= 0 else { return }
            release(s, 0x80, d1, 0, heldEpoch[key])
            held[key] = 0
        case 0xB0 where (64...69).contains(d1) && d2 < 64:
            // Pedal aus: als Abschluss an die Belegung, an der es gedrückt wurde (oder das Ziel).
            let i = Int(d1) - 64
            if pedalSlot[i] >= 0 { release(pedalSlot[i], 0xB0, d1, d2, pedalEpoch[i]); pedalSlot[i] = -1 }
            else if t >= 0 { push(t, 0xB0, d1, d2, epoch: epoch(t)) }
        case 0xE0 where d1 == 0 && d2 == 64:
            // Tonhöhe Mitte: ebenso ein Abschluss.
            if bendSlot >= 0 { release(bendSlot, 0xE0, 0, 64, bendEpoch); bendSlot = -1 }
            else if t >= 0 { push(t, 0xE0, 0, 64, epoch: epoch(t)) }
        case 0xB0, 0xA0, 0xD0, 0xE0:
            guard t >= 0 else { return }
            let e = epoch(t)
            let ok = accept(t, kind, d1, d2, epoch: e)
            if ok, kind == 0xB0, (64...69).contains(d1) { pedalSlot[Int(d1) - 64] = t; pedalEpoch[Int(d1) - 64] = e }
            if ok, kind == 0xE0 { bendSlot = t; bendEpoch = e }
        default:
            break                                                     // Programmwechsel u. a.
        }
    }

    #if DEBUG
    func _held(_ key: Int) -> Int { Int(held[key]) - 1 }
    #endif
}
