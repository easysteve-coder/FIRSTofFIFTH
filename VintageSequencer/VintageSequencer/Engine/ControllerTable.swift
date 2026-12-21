import Atomics
import Foundation

// MARK: - Controller-Zuweisung im Empfangsthread (v1.20.453)
//
// Main löst die Zuweisungen aller Kanäle zu festen Einträgen auf (Warteschlange, Belegung, Adresse, Werte) und
// veröffentlicht sie in einer von zwei Hälften; der Keyboard-Empfangsthread (`LiveKeys.receive`, einziger Leser) liest
// die aktive Hälfte ohne Heap und ohne Lock. Main beschreibt eine Hälfte erst, wenn kein Leser mehr darin ist
// (Leserzähler je Hälfte; ein Leser, der nach dem Umschalten eintritt, prüft die aktive Hälfte erneut und tritt zurück).
// Main wartet dafür höchstens die Dauer eines Lesedurchgangs (wenige Mikrosekunden).
//
// Zustand je Zuweisung (Pedal unten, Umschalter auf A, letzter Stetigwert) gehört dem Empfangsthread und hängt an
// einem Platz, den Main je Zuweisungs-ID vergibt; eine neue Platzvergabe trägt einen neuen Stempel, der Leser setzt den
// Zustand dann zurück. Werte für die Anzeige im Plug-in (`mirror`) gibt der Leser über Atomics an Main zurück.

struct ControllerEntry: Equatable {
    var cc: UInt8
    /// MIDI-Kanal 0 … 15, −1 = alle.
    var channel: Int8
    /// Quellen-Endpunkt (CoreMIDI-Ref) wie am Keyboard-Eingang, 0 = alle.
    var source: UInt32
    var mode: ControllerMode
    var pass: Bool
    /// Ziel: Effekt-Warteschlange (`InstrumentRack.effectQueues`) oder Instrumentenkanal (`queues`).
    var effect: Bool
    var queue: Int32
    var epoch: UInt32
    var address: UInt64
    /// Taster: A = Maximum, B = Minimum des Parameters.
    var a: Float
    var b: Float
    /// Zustandsplatz und Stempel seiner Vergabe: `stamp` erneuert Umschalter und letzten Wert (Werte, Verhalten oder
    /// Ziel geändert), `inputStamp` die Pedallage (Regler, Kanal oder Quelle geändert). Eine reine Wertänderung bei
    /// gehaltenem Pedal ist so keine neue Flanke (Codex 167).
    var state: Int32
    var stamp: UInt32
    var inputStamp: UInt32 = 0
    /// Umschalter: das Ziel steht beim Veröffentlichen auf A (der erste Tritt wechselt auf B).
    var startsAtA: Bool
    /// Looper-Pedal (v1.20.458): keine Parameterwerte, sondern Tritt/Loslassen mit Zeit an Main (`looperEvents`);
    /// `queue` ist dann der Slot des Loop-Kanals.
    var looper: Bool = false
    var learning = false
    /// Wert an Main melden (Anzeige im Plug-in); beim Taster nicht (ein Momentparameter wie „Kick“ setzt sich selbst
    /// zurück, ein nachgereichter Wert löste ihn erneut aus).
    var mirror: Bool
}

final class ControllerTable: @unchecked Sendable {
    /// Alle Zuweisungen aller Kanäle (Codex 166-9): Höchstzahl je Kanal × Kanäle.
    static let capacity = ControllerMapping.maxPerChannel * InstrumentRack.maxChannels + 1

    private let entries: UnsafeMutablePointer<ControllerEntry>
    private let counts: UnsafeMutablePointer<Int>
    private let active = ManagedAtomic<Int>(0)
    private let readers = (ManagedAtomic<Int>(0), ManagedAtomic<Int>(0))
    /// Hat die aktive Hälfte Einträge? (Schneller Ausstieg ohne Lesezutritt.)
    private let any = ManagedAtomic<Bool>(false)

    // Nur Empfangsthread. Auch nach Ende der Lernphase gehören weitere Half-Damper-Werte
    // bis zum vollständigen Loslassen noch zum Lerntritt, selbst beim allerersten Lernen.
    private var learnedPress: (source: UInt32, channel: UInt8, cc: UInt8, generation: UInt32)?

    @inline(__always)
    func markLearnedPress(source: UInt32, channel: UInt8, cc: UInt8, generation: UInt32) {
        learnedPress = (source, channel, cc, generation)
    }

    private let downState: UnsafeMutablePointer<UInt8>       // 0 unbekannt, 1 oben, 2 unten, 3 unten (A neu senden)
    /// Looper-Pedal (v1.20.469): Hostzeit des letzten angenommenen Wechsels je Platz (Entprellen).
    private let lastEdge: UnsafeMutablePointer<UInt64>
    /// Erneuter Tritt innerhalb von 25 ms nach dem Loslassen gilt als Prellen.
    private let debounceTicks = HostTime.nanosToMachTime(25_000_000)
    private let atA: UnsafeMutablePointer<Bool>
    private let lastValue: UnsafeMutablePointer<UInt8>       // Stetig: letzter Reglerwert + 1 (0 = keiner)
    private let seenStamp: UnsafeMutablePointer<UInt32>
    private let seenInput: UnsafeMutablePointer<UInt32>
    /// Pedallage je Platz für Main: Eingangsstempel << 1 | unten.
    private let downWord: UnsafeMutablePointer<ManagedAtomic<UInt64>>

    /// Rückmeldung an Main je Zustandsplatz: Stempel der Vergabe (oben) und Wert (Bitmuster, unten) in einem Wort,
    /// dazu ein Zähler. Main übernimmt nur Werte mit dem Stempel der aktuellen Vergabe (Codex 166-1).
    private let mirrorValue: UnsafeMutablePointer<ManagedAtomic<UInt64>>
    private let mirrorSeq: UnsafeMutablePointer<ManagedAtomic<UInt32>>
    /// Abgelehnte Zustellungen (Ring voll); der Zustand bleibt dann beim alten Stand (Codex 166-4).
    let rejected = ManagedAtomic<Int>(0)
    /// Übernommene Pushes (Tests, Diagnose).
    let delivered = ManagedAtomic<Int>(0)
    /// Tritte der Looper-Pedale an Main (v1.20.458).
    let looperEvents = LooperEventRing()

    init() {
        let n = Self.capacity
        entries = .allocate(capacity: 2 * n)
        counts = .allocate(capacity: 2); counts.initialize(repeating: 0, count: 2)
        downState = .allocate(capacity: n); downState.initialize(repeating: 0, count: n)
        lastEdge = .allocate(capacity: n); lastEdge.initialize(repeating: 0, count: n)
        atA = .allocate(capacity: n); atA.initialize(repeating: false, count: n)
        lastValue = .allocate(capacity: n); lastValue.initialize(repeating: 0, count: n)
        seenStamp = .allocate(capacity: n); seenStamp.initialize(repeating: 0, count: n)
        seenInput = .allocate(capacity: n); seenInput.initialize(repeating: 0, count: n)
        downWord = .allocate(capacity: n)
        for i in 0..<n { (downWord + i).initialize(to: ManagedAtomic(0)) }
        mirrorValue = .allocate(capacity: n); mirrorSeq = .allocate(capacity: n)
        for i in 0..<n { (mirrorValue + i).initialize(to: ManagedAtomic(0)); (mirrorSeq + i).initialize(to: ManagedAtomic(0)) }
    }
    deinit {
        let n = Self.capacity
        entries.deallocate()
        counts.deallocate()
        downState.deallocate(); lastEdge.deallocate(); atA.deallocate(); lastValue.deallocate(); seenStamp.deallocate(); seenInput.deallocate()
        downWord.deinitialize(count: n); downWord.deallocate()
        mirrorValue.deinitialize(count: n); mirrorSeq.deinitialize(count: n)
        mirrorValue.deallocate(); mirrorSeq.deallocate()
    }

    private func readerCount(_ half: Int) -> ManagedAtomic<Int> { half == 0 ? readers.0 : readers.1 }

    // MARK: Main

    /// Veröffentlicht `list` (höchstens `capacity` Einträge). Main.
    func publish(_ list: [ControllerEntry]) {
        let next = 1 - active.load(ordering: .sequentiallyConsistent)
        // Kein Leser mehr in der freien Hälfte (ein noch nicht eingetretener tritt nach der Prüfung zurück).
        var spins = 0
        while readerCount(next).load(ordering: .sequentiallyConsistent) != 0 {
            spins += 1
            if spins > 64 { sched_yield() }
        }
        let n = min(list.count, Self.capacity)
        let base = entries + next * Self.capacity
        for i in 0..<n { (base + i).initialize(to: list[i]) }
        counts[next] = n
        active.store(next, ordering: .sequentiallyConsistent)
        any.store(n > 0, ordering: .sequentiallyConsistent)
    }

    /// Letzter gemeldeter Wert eines Zustandsplatzes, sein Zähler und der Stempel der Vergabe, unter der er kam. Main.
    func mirror(_ state: Int) -> (seq: UInt32, stamp: UInt32, value: Float) {
        guard (0..<Self.capacity).contains(state) else { return (0, 0, 0) }
        let s = mirrorSeq[state].load(ordering: .acquiring)
        let w = mirrorValue[state].load(ordering: .acquiring)
        return (s, UInt32(truncatingIfNeeded: w >> 32), Float(bitPattern: UInt32(truncatingIfNeeded: w)))
    }

    /// Steht das Pedal dieses Platzes unter dem Eingangsstempel `input` unten? Main.
    func isDown(_ state: Int, input: UInt32) -> Bool {
        guard (0..<Self.capacity).contains(state) else { return false }
        return downWord[state].load(ordering: .acquiring) == UInt64(input) << 1 | 1
    }

    // MARK: Empfangsthread

    /// Ein Regler vom Keyboard. Ruft `push(effect, queue, address, value, epoch, release)` je ausgelöstem Wert und
    /// liefert, ob eine passende Zuweisung „nur steuern“ ist (dann geht der Regler nicht ans Instrument). `release`:
    /// Rückkehr von Taster/Halten auf B, darf den Vorrat für Abschlüsse nutzen (Codex 166-4). Der Zustand (unten,
    /// Umschalter, letzter Wert) wechselt nur mit angenommener Zustellung. Ohne Heap und Lock.
    @inline(__always)
    func handle(source: UInt32, channel: UInt8, cc: UInt8, value: UInt8, time: UInt64 = 0,
                push: (Bool, Int, UInt64, Float, UInt32, Bool) -> Bool) -> Bool {
        var learningGeneration: UInt32 = 0
        if let press = learnedPress, press.source == source, press.channel == channel, press.cc == cc {
            learningGeneration = press.generation
            if value <= 31 { learnedPress = nil }
        }
        guard any.load(ordering: .relaxed) else { return false }
        var half = 0
        while true {
            half = active.load(ordering: .sequentiallyConsistent)
            readerCount(half).wrappingIncrement(ordering: .sequentiallyConsistent)
            if active.load(ordering: .sequentiallyConsistent) == half { break }
            readerCount(half).wrappingDecrement(ordering: .sequentiallyConsistent)
        }
        defer { readerCount(half).wrappingDecrement(ordering: .sequentiallyConsistent) }
        let base = entries + half * Self.capacity
        let down = ControllerMapping.isDown(value)
        var consumed = false
        for i in 0..<counts[half] {
            let e = base[i]
            guard e.cc == cc, e.channel < 0 || UInt8(e.channel) == channel, e.source == 0 || e.source == source else { continue }
            if !e.pass { consumed = true }
            let s = Int(e.state)
            guard (0..<Self.capacity).contains(s) else { continue }
            // Neue Werte/Verhalten: Umschalter und Stetigwert neu; Taster/Halten senden beim nächsten Wert ihre Lage neu
            // (Codex 168: ein weiter gehaltenes Pedal bekommt das neue A). Neuer Eingang: alles neu.
            if seenStamp[s] != e.stamp {
                seenStamp[s] = e.stamp; atA[s] = e.startsAtA; lastValue[s] = 0
                // Lage bleibt bekannt (3 = unten, A neu senden), damit das Loslassen weiter B sendet (Codex 169).
                if !e.looper, (e.mode == .button || e.mode == .hold), downState[s] == 2 { downState[s] = 3 }
            }
            if seenInput[s] != e.inputStamp { seenInput[s] = e.inputStamp; downState[s] = 0; lastValue[s] = 0; lastEdge[s] = 0 }
            if e.looper {
                // Looper-Pedal: jede Lageänderung mit ihrer Eingangszeit an Main; Main erkennt Tippen, Doppeltippen, Halten.
                // Hysterese (v1.20.469, Stephan: Aufnahme schaltete sich von selbst an und aus): unten erst ab 96, oben
                // erst bis 31 – ein Expression-Pedal, Regler oder zitterndes Pedal um 64 löst sonst Tritt-Stürme aus.
                let pressed = downState[s] == 2 ? value > 31 : value >= 96
                let now: UInt8 = pressed ? 2 : 1
                if e.learning || (learningGeneration != 0 && e.epoch == learningGeneration) {
                    setDown(s, now, e.inputStamp)
                    lastEdge[s] = 0
                    continue
                }
                if downState[s] == now { continue }
                // Loslassen beendet auch bei kurzem Kontakt den Lösch-Timer. Nur erneutes Drücken
                // entprellen und die ganze Prellflanke (4) bis zum Loslassen ignorieren.
                if downState[s] == 4 || (downState[s] == 0 && !pressed) {
                    if value <= 31 { setDown(s, 1, e.inputStamp) }
                    continue
                }
                if pressed, time != 0, lastEdge[s] != 0,
                   time <= lastEdge[s] || time - lastEdge[s] < debounceTicks {
                    setDown(s, 4, e.inputStamp)
                    continue
                }
                if looperEvents.push(slot: Int(e.queue), down: pressed, time: time, input: e.stamp) {
                    setDown(s, now, e.inputStamp); lastEdge[s] = time
                }
                continue
            }
            let now: UInt8 = down ? 2 : 1
            var out: Float? = nil
            var release = false
            switch e.mode {
            case .button, .hold:
                // Aus nur nach bekanntem Unten (Codex 168): eine Rückkehr folgt immer einem angenommenen Einschalten.
                if down, downState[s] != 2 { out = e.a }
                else if !down, downState[s] >= 2 { out = e.b; release = true }
            case .toggle:
                if down, downState[s] != 2 { out = atA[s] ? e.b : e.a }
            case .continuous:
                if lastValue[s] != value &+ 1 { out = e.a + (e.b - e.a) * Float(value) / 127 }
            }
            guard let v = out else { setDown(s, now, e.inputStamp); continue }
            guard push(e.effect, Int(e.queue), e.address, v, e.epoch, release) else {
                rejected.wrappingIncrement(ordering: .relaxed)       // Zustand unverändert: der nächste Wert versucht es neu
                continue
            }
            delivered.wrappingIncrement(ordering: .relaxed)
            setDown(s, now, e.inputStamp)
            if e.mode == .toggle { atA[s].toggle() }
            if e.mode == .continuous { lastValue[s] = value &+ 1 }
            if e.mirror {
                mirrorValue[s].store(UInt64(e.stamp) << 32 | UInt64(v.bitPattern), ordering: .relaxed)
                mirrorSeq[s].wrappingIncrement(ordering: .releasing)
            }
        }
        return consumed
    }

    @inline(__always)
    private func setDown(_ s: Int, _ now: UInt8, _ input: UInt32) {
        guard downState[s] != now else { return }
        downState[s] = now
        downWord[s].store(UInt64(input) << 1 | (now == 2 ? 1 : 0), ordering: .releasing)
    }
}

/// Tritte der Looper-Pedale (v1.20.458): ein Produzent (Keyboard-Empfangsthread), ein Leser (Main). Fester Ring ohne
/// Heap; voll = verworfen. Main wird über eine Dispatch-Quelle geweckt (wie das Lernen vom Keyboard).
final class LooperEventRing: @unchecked Sendable {
    static let capacity = 64
    private let words: UnsafeMutablePointer<UInt64>
    private let times: UnsafeMutablePointer<UInt64>
    private let head = ManagedAtomic<Int>(0)          // Produzent
    private let tail = ManagedAtomic<Int>(0)          // Leser
    let dropped = ManagedAtomic<Int>(0)
    private let wake: DispatchSourceUserDataOr
    /// Main: Leser der Tritte (Slot, unten, Hostzeit).
    var onEvents: (() -> Void)?

    init() {
        words = .allocate(capacity: Self.capacity); words.initialize(repeating: 0, count: Self.capacity)
        times = .allocate(capacity: Self.capacity); times.initialize(repeating: 0, count: Self.capacity)
        wake = DispatchSource.makeUserDataOrSource(queue: .main)
        wake.setEventHandler { [weak self] in self?.onEvents?() }
        wake.resume()
    }
    deinit { wake.cancel(); words.deallocate(); times.deallocate() }

    /// Empfangsthread.
    @inline(__always)
    func push(slot: Int, down: Bool, time: UInt64, input: UInt32 = 0) -> Bool {
        let h = head.load(ordering: .relaxed)
        guard h - tail.load(ordering: .acquiring) < Self.capacity else { dropped.wrappingIncrement(ordering: .relaxed); return false }
        let k = h & (Self.capacity - 1)
        words[k] = UInt64(input) << 32 | UInt64(slot) << 1 | (down ? 1 : 0)
        times[k] = time != 0 ? time : mach_absolute_time()
        head.store(h + 1, ordering: .releasing)
        wake.or(data: 1)
        return true
    }

    /// Main: alle wartenden Tritte in Reihenfolge.
    func drain(_ body: (Int, Bool, UInt64) -> Void) {
        drainStamped { slot, down, time, _ in body(slot, down, time) }
    }

    func drainStamped(_ body: (Int, Bool, UInt64, UInt32) -> Void) {
        var t = tail.load(ordering: .relaxed)
        let h = head.load(ordering: .acquiring)
        while t < h {
            let k = t & (Self.capacity - 1)
            body(Int(UInt32(truncatingIfNeeded: words[k]) >> 1), words[k] & 1 != 0, times[k], UInt32(words[k] >> 32))
            t += 1
        }
        tail.store(t, ordering: .releasing)
    }
}
