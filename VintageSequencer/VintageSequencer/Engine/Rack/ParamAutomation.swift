import Foundation
import Atomics

// MARK: - Automation von Plug-in-Parametern (v1.20.251, Abstimmung 19; Vertrag nach Codex 26/27, v1.20.253)
//
// Eigener Eingang je Plug-in, getrennt von Noten und CC-Parametern (`AUEventQueue`): Automationswerte verdrängen keine
// Noten, ein Noten-Flush entwertet keine Rückgabe, und fällige Werte wirken in Zeitordnung je Regler.
//
// Zwei SPSC-Ringe, ein Verbraucher (Render-Observer des Plug-ins), alles vorallokiert:
// - Befehle von Main: Bindung eines Platzes (Generation, Belegung, Ziel, Handwert, Kante). Main legt den Befehl ab,
//   bevor es den Stand veröffentlicht, der die Generation trägt; der Render liest Befehle vor Werten und liest nach,
//   wenn ein Wert eine noch unbekannte neuere Generation trägt (sonst bleibt der Wert im Ring).
// - Werte vom Tick: Hostzeit (schon um den Routenvorlauf verschoben), Rampe mit Anfangswert, Generation, Sitzung.
// - Belegung: Der Verbraucher prüft im eigenen Ausschluss, dass seine Installationsbelegung die aktuelle ist. Befehle
//   und Werte einer neueren Belegung lässt er liegen (sie gehören dem Nachfolger), ältere verwirft er.
// - Bindungsverlauf je Platz (8 Einträge): Ein Wert gilt, wenn seine Generation im Verlauf steht, die Belegung stimmt
//   und seine Zeit im Gültigkeitsintervall [Beginn, Ende) dieser Bindung liegt. Eine Neubindung beendet die alte an
//   ihrer Kante: deren Plan ab dort weg, ihr Handwert auf die Kante.
// - Sitzungsende ohne Main: Das Transportwort sagt, ob die Sitzung eines Plans noch läuft; die Kante steht im
//   Sitzungsende-Beleg (lokaler Stopp: Befehlszeit; externer Stopp: Paketzeit + Vorlauf; Songende: Endpuls), der erst
//   von einer späteren Sitzung überschrieben wird. Ohne passenden Beleg gilt der Blockbeginn.
// - Rückgaben haben Vorrang: Ist die Liste voll, weicht der späteste gewöhnliche Eintrag (als Verlust gezählt), nie
//   eine andere Rückgabe. Ausgegeben wird erst nach dem Entleeren beider Ringe (kein Schnitt kommt zu spät).
// - Read-Durchgang: Sitzung und Durchgangsnummer des Ticks (Song aus → an ist ein neuer Durchgang).
// - Verlust: Der Tick sieht den Zähler je Platz und sendet mit Schnitt neu.

final class ParamAutomationInput {
    static let targets = 8
    static let ringCapacity = 256          // Zweierpotenz
    static let commandCapacity = 256       // Zweierpotenz
    static let perTarget = 64
    static let history = 8

    struct Flags: OptionSet { let rawValue: UInt8
        static let cut = Flags(rawValue: 1); static let release = Flags(rawValue: 2) }

    private struct Entry {
        var host: UInt64; var ramp: UInt64; var from: Float; var value: Float
        var slot: UInt8; var flags: UInt8; var session: UInt32; var epoch: UInt32; var gen: UInt32; var pass: UInt32
    }
    private struct Command {
        var slot: Int; var gen: UInt32; var epoch: UInt32; var bound: Bool; var address: UInt64; var hand: Float
        var at: UInt64; var applyNow: Bool
    }
    private struct Pending {
        var host: UInt64; var ramp: UInt64; var from: Float; var value: Float; var address: UInt64
        var session: UInt32; var gen: UInt32
        /// Rückgabe (Bindungsende, Stopp, Song aus, Handwert): verdrängt nie eine andere Rückgabe (R28-04).
        var priority: Bool
        /// Read-Durchgang, dem der Eintrag gehört (Sitzung << 32 | Durchgang): Kurvenwerte und die Rückgabe am Ende
        /// eines Durchgangs. 0 = Bindungswechsel. Ein vorgezogenes Ende schneidet nur Einträge dieses Durchgangs (R30-01).
        var owner: UInt64 = 0
    }
    private struct Bind {
        var gen: UInt32 = 0; var epoch: UInt32 = 0; var bound = false; var address: UInt64 = 0; var hand: Float = .nan
        var from: UInt64 = 0; var until: UInt64 = .max
    }
    private struct Slot {
        /// Zuletzt an das Plug-in gegebener Kurvenwert stammt aus diesem Durchgang (Sitzung << 32 | Durchgang), bis eine
        /// Rückgabe ausgegeben ist; 0 = keiner wirkt. Mit Adresse und Belegung des Ziels (für die Rückgabe am Ende).
        var emitted: UInt64 = 0
        var emittedAddress: UInt64 = 0
        var emittedGen: UInt32 = 0
    }
    @inline(__always) private static func session(of key: UInt64) -> UInt32 { UInt32(truncatingIfNeeded: key >> 32) }

    // Ring Tick → Render
    private let ring: UnsafeMutablePointer<Entry>
    private let head = ManagedAtomic<Int>(0)
    private let tail = ManagedAtomic<Int>(0)
    // Ring Main → Render
    private let commands: UnsafeMutablePointer<Command>
    private let cmdHead = ManagedAtomic<Int>(0)
    private let cmdTail = ManagedAtomic<Int>(0)
    /// Nächste Generation (nur Main).
    private var nextGen: UInt32 = 0

    // Render-eigen
    private let pending: UnsafeMutablePointer<Pending>
    private let counts: UnsafeMutablePointer<Int>
    private let slots: UnsafeMutablePointer<Slot>
    /// Sitzungen eines Platzes für die Endprüfung (vorbelegt, kein Heap im Render).
    private let scratch: UnsafeMutablePointer<UInt32>
    /// Bindungsverlauf je Platz, jüngste zuerst (`binds[s * history]` ist die aktuelle Bindung).
    private let binds: UnsafeMutablePointer<Bind>
    // Erst der nächste Render-Eintritt bestätigt die Verarbeitung der Rückgabe.
    private let completed = ManagedAtomic<UInt32>(0)
    private var drained: UInt32 = 0
    private var scheduled: UInt32 = 0
    func returned(through generation: UInt32) -> Bool {
        let last = completed.load(ordering: .acquiring)
        return last != 0 && Int32(bitPattern: last &- generation) >= 0
    }
    private var renderEpoch: UInt32 = 0
    private let busy = ManagedAtomic<Bool>(false)
    /// Verluste je Platz (Render zählt, Tick liest).
    private let lost: UnsafeMutablePointer<ManagedAtomic<UInt32>>
    // CCs aus dem alten Snapshot können noch auf ihre Ausgabe warten. Eine Adresse
    // ist nur in genau dieser AU-Belegung gesperrt. Auch Adresse null ist gültig.
    private let owned: UnsafeMutablePointer<ManagedAtomic<DoubleWord>>
    @inline(__always) func owns(address: UInt64, epoch: UInt32) -> Bool {
        for s in 0..<Self.targets {
            let item = owned[s].load(ordering: .acquiring)
            if item.second == UInt(epoch) + 1 && item.first == UInt(address) { return true }
        }
        return false
    }

    // Transport (einmal gesetzt, vor jedem Render): Sitzungsende ohne Main.
    private var transportRef: Unmanaged<ManagedAtomic<UInt64>>?
    private var endRef: Unmanaged<ManagedAtomic<DoubleWord>>?

    // Zähler (Diagnose, Tests)
    let dropped = ManagedAtomic<Int>(0)        // Ring oder Warteliste voll
    let coalesced = ManagedAtomic<Int>(0)      // überfällig, zum jüngsten je Regler zusammengefasst
    let applied = ManagedAtomic<Int>(0)        // an das Plug-in gegeben
    let foreign = ManagedAtomic<Int>(0)        // fremde Belegung, alte Generation oder außerhalb ihres Intervalls
    let thinned = ManagedAtomic<Int>(0)        // Stützpunkte über der Grenze je Puls (Tick)

    init() {
        ring = .allocate(capacity: Self.ringCapacity)
        ring.initialize(repeating: Entry(host: 0, ramp: 0, from: .nan, value: 0, slot: 0, flags: 0, session: 0, epoch: 0, gen: 0,
                                         pass: 0),
                        count: Self.ringCapacity)
        commands = .allocate(capacity: Self.commandCapacity)
        commands.initialize(repeating: Command(slot: 0, gen: 0, epoch: 0, bound: false, address: 0, hand: .nan, at: 0,
                                               applyNow: false), count: Self.commandCapacity)
        let t = Self.targets
        pending = .allocate(capacity: t * Self.perTarget)
        pending.initialize(repeating: Pending(host: 0, ramp: 0, from: .nan, value: 0, address: 0, session: 0, gen: 0,
                                              priority: false),
                           count: t * Self.perTarget)
        counts = .allocate(capacity: t); counts.initialize(repeating: 0, count: t)
        slots = .allocate(capacity: t); slots.initialize(repeating: Slot(), count: t)
        scratch = .allocate(capacity: Self.perTarget + 1); scratch.initialize(repeating: 0, count: Self.perTarget + 1)
        binds = .allocate(capacity: t * Self.history); binds.initialize(repeating: Bind(), count: t * Self.history)
        owned = .allocate(capacity: t)
        for i in 0..<t { (owned + i).initialize(to: ManagedAtomic(DoubleWord(first: 0, second: 0))) }
        lost = .allocate(capacity: t)
        for i in 0..<t { (lost + i).initialize(to: ManagedAtomic(0)) }
    }
    deinit {
        ring.deallocate(); commands.deallocate(); pending.deallocate(); counts.deallocate(); slots.deallocate()
        binds.deallocate(); scratch.deallocate()
        owned.deinitialize(count: Self.targets); owned.deallocate()
        lost.deinitialize(count: Self.targets); lost.deallocate()
        transportRef?.release(); endRef?.release()
    }

    /// Transportwort und Sitzungsende-Beleg (`TickKernel.sessionEndEdge`); einmal, vor dem ersten Render.
    func attachTransport(_ transport: ManagedAtomic<UInt64>, end: ManagedAtomic<DoubleWord>) {
        guard transportRef == nil else { return }
        transportRef = .passRetained(transport); endRef = .passRetained(end)
    }

    // MARK: Tick (ein Produzent)

    /// Wert für Platz `slot` zur (schon um den Routenvorlauf verschobenen) Hostzeit. `ramp` Host-Ticks (0 = Sprung),
    /// `from` Anfangswert der Rampe (nan = unbekannt). false: Ring voll (gezählt) — der Tick sendet mit Schnitt neu.
    @discardableResult
    func push(slot: Int, host: UInt64, value: Float, ramp: UInt64 = 0, from: Float = .nan, flags f: Flags = [],
              session: UInt32, epoch: UInt32, gen: UInt32, pass: UInt32 = 1) -> Bool {
        guard slot >= 0, slot < Self.targets, value.isFinite else { return false }
        let h = head.load(ordering: .relaxed), t = tail.load(ordering: .acquiring)
        guard h &- t < Self.ringCapacity else { dropped.wrappingIncrement(ordering: .relaxed); return false }
        ring[h & (Self.ringCapacity - 1)] = Entry(host: max(1, host), ramp: ramp, from: from, value: value,
                                                  slot: UInt8(slot), flags: f.rawValue, session: session, epoch: epoch, gen: gen,
                                                  pass: pass)
        head.store(h &+ 1, ordering: .releasing)
        return true
    }

    /// Verlustzähler eines Platzes (Tick vergleicht mit dem zuletzt gesehenen).
    @inline(__always) func lostCount(slot: Int) -> UInt32 { lost[slot].load(ordering: .acquiring) }

    var pendingInRing: Int { head.load(ordering: .relaxed) &- tail.load(ordering: .relaxed) }
    var commandsInRing: Int { cmdHead.load(ordering: .relaxed) &- cmdTail.load(ordering: .relaxed) }

    // MARK: Main (ein Produzent)

    /// Neue Generation für eine Bindung (Main).
    func makeGeneration() -> UInt32 { nextGen &+= 1; if nextGen == 0 { nextGen = 1 }; return nextGen }

    /// Platz binden (`address` nil = frei; jede Adresse einschließlich 0 ist ein Ziel). Ab `at` (schon verschoben) gilt
    /// die neue Bindung; der alte Plan endet dort, sein Handwert kommt auf die Kante. `applyNow`: Handwert der neuen
    /// Bindung sofort setzen (Stillstand, nach dem Laden). false: Befehlsring voll — Main wiederholt.
    @discardableResult
    func bind(slot: Int, gen: UInt32, epoch: UInt32, address: UInt64?, hand: Float?, at: UInt64, applyNow: Bool) -> Bool {
        guard slot >= 0, slot < Self.targets else { return false }
        let h = cmdHead.load(ordering: .relaxed), t = cmdTail.load(ordering: .acquiring)
        guard h &- t < Self.commandCapacity else { return false }
        commands[h & (Self.commandCapacity - 1)] = Command(slot: slot, gen: gen, epoch: epoch, bound: address != nil,
                                                           address: address ?? 0,
                                                           hand: hand.flatMap { $0.isFinite ? $0 : nil } ?? .nan,
                                                           at: max(1, at), applyNow: applyNow)
        cmdHead.store(h &+ 1, ordering: .releasing)
        return true
    }

    // MARK: Render (ein Verbraucher)

    typealias Schedule = (Int, Int, UInt64, Float) -> Void

    /// Ein Block. `epoch`: Belegung, an die der Observer bei seiner Installation gebunden wurde; `current` liest die
    /// aktuelle Belegung der Warteschlange (im Ausschluss geprüft). `advance`: Routenvorlauf der Warteschlange (verschiebt
    /// die Stoppkante in die Zeitachse der Einträge). `schedule(offset, rampFrames, address, value)`.
    func render(epoch: UInt32, current: () -> UInt32, advance: UInt64, hostStart: UInt64, hostValid: Bool, frames: Int,
                ticksPerFrame: Double, schedule: Schedule) {
        guard hostValid, frames > 0, ticksPerFrame > 0 else { return }
        guard busy.compareExchange(expected: false, desired: true, ordering: .acquiring).exchanged else { return }
        defer { busy.store(false, ordering: .releasing) }
        guard current() == epoch else { return }               // überholter Observer: nichts entnehmen (R27-01)
        // Neue Instanz: Pläne der alten gehören ihr, nie der neuen.
        if renderEpoch != epoch {
            renderEpoch = epoch
            scheduled = 0; drained = 0
            for s in 0..<Self.targets { counts[s] = 0; slots[s] = Slot() }
        }
        if scheduled != 0 { completed.store(scheduled, ordering: .releasing); scheduled = 0 }
        let span = UInt64(Double(frames) * ticksPerFrame)
        let ctx = Context(epoch: epoch, hostStart: hostStart, hostEnd: hostStart &+ span, frames: frames, tpf: ticksPerFrame,
                          advance: advance)
        var budget = Self.commandCapacity                       // ein gemeinsames Befehlsbudget je Block (R28)
        drainCommands(ctx, &budget)
        // Werte vom Tick.
        var n = 0
        var redrained = false
        while n < Self.ringCapacity {
            let t = tail.load(ordering: .relaxed), h = head.load(ordering: .acquiring)
            guard t != h else { break }
            let e = ring[t & (Self.ringCapacity - 1)]       // erst vollständig kopieren, dann freigeben (R26-01)
            if Int32(bitPattern: e.epoch &- epoch) > 0 { break }       // gehört dem Nachfolger (R27-01)
            let s = Int(e.slot)
            var b = Bind()
            var known = false
            if e.epoch == epoch {
                (b, known) = bind(of: s, gen: e.gen)
                if !known, Int32(bitPattern: e.gen &- binds[s * Self.history].gen) > 0 {
                    if !redrained { redrained = true; drainCommands(ctx, &budget); continue }
                    break                                   // Befehl noch nicht sichtbar: Wert wartet
                }
            }
            tail.store(t &+ 1, ordering: .releasing)
            n += 1
            // Eine Rückgabe hinter dem Intervall ihrer Generation gilt, wenn dasselbe Ziel dort neu gebunden ist (R32-01).
            guard known, b.epoch == epoch, b.bound,
                  (e.host >= b.from && e.host < b.until)
                    || (Flags(rawValue: e.flags).contains(.release) && e.host >= b.from
                        && bindAt(slot: s, e.host, gen: e.gen, address: b.address, ctx) != nil) else {
                foreign.wrappingIncrement(ordering: .relaxed); continue
            }
            if let end = endEdge(e.session, ctx), e.host >= end { continue }   // nach dem Ende seiner Sitzung
            let f = Flags(rawValue: e.flags)
            let key = UInt64(e.session) << 32 | UInt64(e.pass)
            if f.contains(.release) {
                // Song aus: Durchgang endet an `e.host`; Rückgabe nur, wenn er dort wirkt (R30-01, R31).
                endPass(slot: s, at: e.host, owners: key, mask: .max, ctx)
                continue
            }
            if f.contains(.cut) { cutFrom(slot: s, host: e.host, gen: e.gen, keepReturns: true) }
            add(slot: s, Pending(host: e.host, ramp: e.ramp, from: e.from, value: e.value, address: b.address,
                                 session: e.session, gen: e.gen, priority: false, owner: key))
        }
        // Sitzungsende (Stopp, Neustart, Songende) nach dem Entleeren, vor jeder Ausgabe: je beendeter Sitzung alle ihre
        // Einträge ab der Kante weg, genau eine Rückgabe für den Durchgang, der an der Kante wirkt (R31).
        for s in 0..<Self.targets { endSessions(slot: s, ctx) }
        emitDue(ctx, schedule)
        if drained != 0 {
            for s in 0..<Self.targets {
                let base = pending + s * Self.perTarget
                for j in 0..<counts[s] where base[j].priority && base[j].owner == 0 { return }
            }
            scheduled = drained; drained = 0
        }
    }

    private struct Context {
        let epoch: UInt32; let hostStart: UInt64; let hostEnd: UInt64; let frames: Int; let tpf: Double; let advance: UInt64
    }

    /// Ende der Sitzung `s` in der Zeitachse der Einträge, oder nil, solange sie läuft. Ein Lesen des Belegs je Prüfung
    /// (R29-02: Filter, Schnitt und Rückgabe nehmen dieselbe Kante). Beleg für `s` → seine Kante; neuere Sitzung im
    /// Transportwort oder dieselbe außerhalb von `running`/`armed` → beendet, ohne Beleg ab Blockbeginn.
    @inline(__always) private func endEdge(_ s: UInt32, _ ctx: Context) -> UInt64? {
        if let e = endRef {
            let d = e._withUnsafeGuaranteedRef { $0.load(ordering: .sequentiallyConsistent) }
            if d.second == UInt(s) | 1 << 32 {
                let raw = UInt64(d.first)
                return raw > ctx.advance ? raw - ctx.advance : 1
            }
        }
        guard let t = transportRef else { return nil }
        let w = TransportWord(packed: t._withUnsafeGuaranteedRef { $0.load(ordering: .sequentiallyConsistent) })
        if w.session != s { return Int32(bitPattern: w.session &- s) > 0 ? ctx.hostStart : nil }
        return w.phase != .running && w.phase != .armed ? ctx.hostStart : nil
    }
    /// Beendete Sitzungen des Platzes: aus dem Vorrat und dem zuletzt ausgegebenen Wert gesammelt.
    private func endSessions(slot s: Int, _ ctx: Context) {
        var n = 0
        let base = pending + s * Self.perTarget
        func note(_ x: UInt32) {
            guard x != 0 else { return }
            for i in 0..<n where scratch[i] == x { return }
            if n <= Self.perTarget { scratch[n] = x; n += 1 }
        }
        for j in 0..<counts[s] where base[j].owner != 0 { note(Self.session(of: base[j].owner)) }
        note(Self.session(of: slots[s].emitted))
        for i in 0..<n {
            let sess = scratch[i]
            guard let end = endEdge(sess, ctx) else { continue }
            endPass(slot: s, at: end, owners: UInt64(sess) << 32, mask: 0xFFFF_FFFF_0000_0000, ctx)
        }
    }
    /// Ende an `at` für alle Einträge, deren Durchgang `owner & mask == owners` erfüllt: ab der Kante weg, Rampen davor an
    /// der Kante begrenzt; wirkt an der Kante ein Kurvenwert (letzter Eintrag davor ist ein Wert, oder keiner und der
    /// zuletzt ausgegebene stammt daher), geht der Handwert der an der Kante gültigen Bindung desselben Ziels dorthin.
    private func endPass(slot s: Int, at: UInt64, owners: UInt64, mask: UInt64, _ ctx: Context) {
        let base = pending + s * Self.perTarget
        @inline(__always) func mine(_ o: UInt64) -> Bool { o != 0 && o & mask == owners }
        var keep = 0
        for j in 0..<counts[s] {
            let e = base[j]
            if mine(e.owner), e.host >= at { continue }
            base[keep] = e; keep += 1
        }
        counts[s] = keep
        var last = -1
        for j in 0..<counts[s] where mine(base[j].owner) {
            last = j
            let e = base[j]
            if e.host < at, e.ramp > at - e.host {
                let done = at - e.host
                if e.from.isFinite { base[j].value = e.from + (e.value - e.from) * Float(Double(done) / Double(e.ramp)) }
                base[j].ramp = done
            }
        }
        let owner: UInt64, address: UInt64, gen: UInt32
        if last >= 0 {
            let e = base[last]
            guard !e.priority else { return }                 // schon zurückgegeben
            owner = e.owner; address = e.address; gen = e.gen
        } else {
            guard mine(slots[s].emitted) else { return }
            owner = slots[s].emitted; address = slots[s].emittedAddress; gen = slots[s].emittedGen
        }
        // Eine Bindungsrückgabe am selben Regler zwischen dem wirksamen Wert und der Kante hat ihn schon geschlossen
        // (R33-08, R34-06) — gleich, ob der Wert noch wartet oder schon ausgegeben ist.
        let after = last >= 0 ? base[last].host : 0
        for j in 0..<counts[s] where base[j].owner == 0 && base[j].priority && base[j].address == address
            && base[j].host >= after && base[j].host <= at { return }
        guard let b = bindAt(slot: s, at, gen: gen, address: address, ctx), b.hand.isFinite else { return }
        add(slot: s, Pending(host: at, ramp: 0, from: .nan, value: b.hand, address: b.address, session: 0, gen: b.gen,
                             priority: true, owner: owner))
    }
    /// Bindung, die an `at` gilt: die der Generation, sonst eine spätere desselben Ziels (gleiche Adresse und Belegung,
    /// z. B. nach neuem Handwert). nil, wenn das Ziel an `at` nicht mehr gebunden ist (Bindungswechsel gab schon zurück).
    private func bindAt(slot s: Int, _ at: UInt64, gen: UInt32, address: UInt64, _ ctx: Context) -> Bind? {
        let base = binds + s * Self.history
        for i in 0..<Self.history {
            let b = base[i]
            guard b.gen != 0, b.bound, b.epoch == ctx.epoch, b.address == address, b.from <= at, at < b.until else { continue }
            return b
        }
        return nil
    }

    @inline(__always) private func bind(of s: Int, gen: UInt32) -> (Bind, Bool) {
        guard gen != 0 else { return (Bind(), false) }
        let base = binds + s * Self.history
        for i in 0..<Self.history where base[i].gen == gen { return (base[i], true) }
        return (Bind(), false)
    }

    private func drainCommands(_ ctx: Context, _ budget: inout Int) {
        while budget > 0 {
            let t = cmdTail.load(ordering: .relaxed), h = cmdHead.load(ordering: .acquiring)
            guard t != h else { return }
            let c = commands[t & (Self.commandCapacity - 1)]
            // Befehl erst bei Platz für alte Rückgabe und neuen Handwert bestätigen.
            if counts[c.slot] >= Self.perTarget - 1 {
                let base = pending + c.slot * Self.perTarget
                var reserved = 0
                for j in 0..<counts[c.slot] where base[j].priority { reserved += 1 }
                if reserved >= Self.perTarget - 1 { return }
            }
            if Int32(bitPattern: c.epoch &- ctx.epoch) > 0 { return }  // Bindung des Nachfolgers (R27-01)
            owned[c.slot].store(DoubleWord(first: UInt(c.address), second: c.bound ? UInt(c.epoch) + 1 : 0), ordering: .releasing)
            drained = c.gen
            cmdTail.store(t &+ 1, ordering: .releasing)
            budget -= 1
            let s = c.slot
            let base = binds + s * Self.history
            let old = base[0]
            let changes = !c.bound || c.address != old.address || c.epoch != old.epoch
            if changes {
                // Alte Bindung endet an der Kante: ihr Plan ab dort weg, ihr Handwert auf die Kante (nur diese Instanz).
                cutFrom(slot: s, host: c.at, gen: old.gen)
            } else {
                // Dasselbe Ziel neu gebunden (Handwert, Grenzen, R32-01/02): Kurvenwerte ab der Kante weg, vorgemerkte
                // Rückgaben bleiben und gehen an die neue Bindung; der zuletzt ausgegebene Wert gehört ihr ebenso.
                cutFrom(slot: s, host: c.at, gen: old.gen, keepReturns: true)
                // Die Rückgabe trägt den Handwert der an ihrer Kante gültigen Bindung; ist er unbekannt, wird sie nicht
                // ausgegeben (NaN), bis eine spätere Neubindung einen bekannten setzt — wie `endPass` für Rückgaben aus
                // dem Ring (R33-09, R34-07).
                let pb = pending + s * Self.perTarget
                for j in 0..<counts[s] where pb[j].gen == old.gen && pb[j].priority && pb[j].owner != 0 && pb[j].host >= c.at {
                    pb[j].gen = c.gen; pb[j].value = c.hand
                }
                if slots[s].emittedGen == old.gen { slots[s].emittedGen = c.gen }
            }
            if old.bound, old.epoch == ctx.epoch, old.hand.isFinite, changes {
                add(slot: s, Pending(host: c.at, ramp: 0, from: .nan, value: old.hand, address: old.address, session: 0,
                                     gen: old.gen, priority: true))
            }
            for i in stride(from: Self.history - 1, to: 0, by: -1) { base[i] = base[i - 1] }
            base[1].until = min(old.until, c.at)
            base[0] = Bind(gen: c.gen, epoch: c.epoch, bound: c.bound, address: c.address, hand: c.hand, from: c.at, until: .max)
            if c.applyNow, c.bound, c.epoch == ctx.epoch, c.hand.isFinite {
                add(slot: s, Pending(host: c.at, ramp: 0, from: .nan, value: c.hand, address: c.address, session: 0,
                                     gen: c.gen, priority: true))
            }
        }
    }

    /// Einreihen in Zeitordnung, ohne vorzeitige Ausgabe (R28-04: ein später gelesener Schnitt kann sonst nichts mehr
    /// zurücknehmen). Volle Liste: ein gewöhnlicher Wert geht verloren (gezählt); eine Rückgabe verdrängt den spätesten
    /// gewöhnlichen Eintrag, nie eine andere Rückgabe.
    private func add(slot s: Int, _ e: Pending) {
        let base = pending + s * Self.perTarget
        if counts[s] >= Self.perTarget {
            dropped.wrappingIncrement(ordering: .relaxed)
            lost[s].wrappingIncrement(ordering: .releasing)
            guard e.priority else { return }
            var v = counts[s] - 1
            while v >= 0, base[v].priority { v -= 1 }
            guard v >= 0 else { return }
            for j in v..<(counts[s] - 1) { base[j] = base[j + 1] }
            counts[s] -= 1
        }
        var j = counts[s]
        while j > 0, base[j - 1].host > e.host { base[j] = base[j - 1]; j -= 1 }
        base[j] = e
        counts[s] += 1
    }

    /// Zeitlich frühesten Kopf wählen. Nur bis Blockende planen, damit nachfolgende
    /// Schnitte die im Vorrat verbleibende Reststrecke noch begrenzen können.
    private func emitDue(_ ctx: Context, _ schedule: Schedule) {
        // Nach endSessions ist scratch frei für je einen Leseindex pro Platz.
        for s in 0..<Self.targets { scratch[s] = 0 }
        while true {
            var next = -1, time = UInt64.max
            for s in 0..<Self.targets where Int(scratch[s]) < counts[s] {
                let host = pending[s * Self.perTarget + Int(scratch[s])].host
                if host < time { next = s; time = host }
            }
            guard next >= 0, time < ctx.hostEnd else { break }
            let s = next, i = Int(scratch[s]), base = pending + s * Self.perTarget
            let e = base[i]
            scratch[s] &+= 1
            track(slot: s, e)
            guard e.value.isFinite else { continue }
            let start = max(ctx.hostStart, time)
            let off = min(ctx.frames - 1, Int(Double(start - ctx.hostStart) / ctx.tpf))
            var end = time &+ e.ramp
            var newer = false
            if time <= ctx.hostStart || e.ramp > 0 {
                for j in (i + 1)..<counts[s] where base[j].address == e.address && base[j].value.isFinite {
                    end = min(end, base[j].host)
                    newer = base[j].host <= ctx.hostStart
                    break
                }
            }
            if newer { coalesced.wrappingIncrement(ordering: .relaxed); continue }
            if end > start {
                let edge = min(end, ctx.hostEnd)
                let frames = edge == ctx.hostEnd ? ctx.frames : min(ctx.frames, Int(Double(edge - ctx.hostStart) / ctx.tpf))
                if e.from.isFinite {
                    let delta = e.value - e.from
                    schedule(off, 0, e.address, e.from + delta * Float(Double(start - time) / Double(e.ramp)))
                    schedule(off, max(0, frames - off), e.address, e.from + delta * Float(Double(edge - time) / Double(e.ramp)))
                    if end > ctx.hostEnd {
                        // Der Rest bleibt am Kopf bis zum nächsten Block.
                        base[i].from = e.from + delta * Float(Double(edge - time) / Double(e.ramp))
                        base[i].host = edge
                        base[i].ramp -= edge - time
                        scratch[s] -= 1
                    }
                } else {
                    schedule(off, max(0, frames - off), e.address, e.value)
                }
            } else {
                schedule(off, 0, e.address, e.value)
            }
            applied.wrappingIncrement(ordering: .relaxed)
        }
        for s in 0..<Self.targets where scratch[s] > 0 {
            let k = Int(scratch[s]), base = pending + s * Self.perTarget
            for j in k..<counts[s] { base[j - k] = base[j] }
            counts[s] -= k
        }
    }

    /// Was nach einem ausgegebenen (oder zusammengefassten) Eintrag am Regler wirkt.
    @inline(__always) private func track(slot s: Int, _ e: Pending) {
        if !e.priority {
            slots[s].emitted = e.owner; slots[s].emittedAddress = e.address; slots[s].emittedGen = e.gen
        } else if e.owner != 0 ? e.owner == slots[s].emitted
                    : e.address == slots[s].emittedAddress {    // Bindungsrückgabe am selben Regler (R33-08)
            slots[s].emitted = 0                               // Rückgabe ausgegeben
        }
    }

    /// Wartende Einträge des Platzes ab `host` verwerfen (Gültigkeitskante); mit `gen` nur die dieser Bindung, mit
    /// `session` nur die dieser Sitzung.
    private func cutFrom(slot s: Int, host: UInt64, gen: UInt32? = nil, session: UInt32? = nil, keepReturns: Bool = false) {
        let base = pending + s * Self.perTarget
        var keep = 0
        for j in 0..<counts[s] {
            let e = base[j]
            if e.host >= host, gen.map({ e.gen == $0 }) ?? true, !(keepReturns && e.priority), session.map({ e.session == $0 }) ?? true { continue }
            base[keep] = e; keep += 1
        }
        counts[s] = keep
    }

    #if DEBUG
    #endif
}
