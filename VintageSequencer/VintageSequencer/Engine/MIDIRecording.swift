import Atomics
import Combine
import Foundation

// MARK: - MIDI-Aufnahme (v1.20.93, Pulseinträge ab v1.20.102, veröffentlichter Fortschritt ab v1.20.104, Abschluss v1.20.105)
//
// Stephan: „midi spuren sollen auch wie audio spuren aufgezeichnet werden können.“
//
// Wege:
//   - Keyboard-Empfangsthread (`LiveKeys.receive`): erfasst Offen und Generation des Rings in einem
//     Lesen (`MIDIRecordRing.token`), nimmt danach die Empfangszeit und schreibt Note-On/-Off mit
//     dieser Generation. Kein Heap, kein Lock.
//   - Tick-Thread: liest Schlüssel und volle Track-UUID (`MIDIRecordLink`, Sequenzschloss, ein Versuch)
//     und schreibt je Puls genau einen Eintrag (`MIDIPulseRecord`): Sitzung, Aktivierung,
//     Transportzeit, Klangzeit der Spur, Pulsdauer aus dem Tempo dieses Pulses, Lage — oder „spielt
//     nicht“ (anderes Pattern, kein Slot); am Songende einen Schlusseintrag auf T.
//   - Main (`MIDIRecorder`, 20 ms und an jeder Grenze): holt beides ab und ordnet ein.
//
// Vertrag (Codex R28-03/04, R28b-05, R28f, R28g, R28h):
//   - Veröffentlichter Fortschritt (R28i-01): ein Eingang wird erst eingeordnet, wenn der nächste
//     Pulseintrag da ist — sein Zeitraum ist dann bekannt, mit dem tatsächlichen Pulsabstand
//     (R28i-05). Ohne nächsten Puls nur an fester Kante: Transport ruht und alle Sitzungen sind
//     abgeschlossen, Schlüssel zurückgezogen und ein danach begonnener Tick beendet
//     (`tickStarted`/`tickDone`, Fortschritt vor dem Abholen gelesen, R28j-04), oder 500 ms ohne
//     Tick nach dem Ausschalten. Die Kante eines abgeschlossenen Schlüssels nimmt nur Eingänge
//     abgeschlossener Generationen (R28j-01). Die Uhr gilt nur für
//     Tasten (Empfangszeit = Veröffentlichung): ein Puls wird angewandt, wenn seine Klangzeit 30 ms
//     zurückliegt. Pulsnummern (`seq`) zeigen Verluste an der richtigen Stelle (R28i-04).
//   - Ein Eingang gehört zum Lauf, in dessen Puls seine Zeit fällt — gemessen an der Klangzeit der
//     Spur (Spurversatz, R28i-07). Länge über die fortlaufende Pulskoordinate. Ein Lauf =
//     ununterbrochene Pulse derselben Sitzung, Aktivierung und Schleifenlänge (R28i-06).
//   - Aufnahme ab dem hörbaren Beginn (Stephan): Anschläge bis 2 s vor dem ersten Puls einer
//     Sitzung werden gemeldet, nicht aufgenommen.
//   - Grenzen: Stoppbefehl/Songende/externer Stopp je Sitzung (Abschluss erst nach `completeStop`),
//     Empfangsgrenze je Schlüssel beim Ausschalten (spätere, schon geplante Pulse öffnen nichts;
//     der Lauf schließt auch ohne weiteren Puls). Gehaltene Tasten enden an der Grenze, ein Off
//     gehört zum jüngsten Anschlag derselben Taste.
//   - Undo-Schnitt (ausdrückliche Ausnahme): alles Veröffentlichte einordnen (letzter Puls mit
//     Nenndauer), laufenden Lauf an „jetzt“ schneiden und eintragen; Undo unterbleibt, solange ein
//     Stopp unterwegs ist — auch ein externer vor seiner Übernahme (R28i-03) — oder ein Take wartet.
//   - Abgeholt wird, bis Eingänge, Pulse und Läufe vollständig erledigt sind (R28i-02).
//   - Takes werden beim Öffnen des Laufs angelegt (Reihenfolge reserviert); je Lane schreibt nur
//     der älteste offene; ein Abschluss je Durchgang; höchstens 64 offene.
//   - Schreibautorität je Lane (`LaneData.regionsOwner`).
//   - Mengen: Eingang ≤ 4096, gehaltene Tasten ≤ 512, Noten je Take ≤ `maxNotesPerRegion`; keine
//     Pulshistorie je Lauf; Schlüssel und Sitzungen werden nach ihrem Abschluss aufgeräumt
//     (Stoppgrenze erst, wenn keine Pulse der Sitzung mehr warten, R28j-02).
//   - Grenzen: siehe ENGINEERING „MIDI-Aufnahme“ (Pulsverlust, 500-ms-Ausweg, Spurversatz).

/// Einweg-Ring Keyboard → Main (ein Produzent, ein Verbraucher).
final class MIDIRecordRing {
    static let capacity = 1024
    private let hosts: UnsafeMutablePointer<UInt64>
    private let messages: UnsafeMutablePointer<UInt32>
    private let gens: UnsafeMutablePointer<UInt32>
    private let head = ManagedAtomic<Int>(0)      // nur Produzent schreibt
    private let tail = ManagedAtomic<Int>(0)      // nur Verbraucher schreibt
    /// Offen (Bit 32) und Generation (Bits 0…31) in einem Wert; nur Main schreibt (R28f-05).
    private let state = ManagedAtomic<UInt64>(0)
    /// Volle Ringe verwerfen; gezählt für die Diagnose und als „Take unvollständig“.
    let dropped = ManagedAtomic<Int>(0)

    init() {
        hosts = .allocate(capacity: Self.capacity); hosts.initialize(repeating: 0, count: Self.capacity)
        messages = .allocate(capacity: Self.capacity); messages.initialize(repeating: 0, count: Self.capacity)
        gens = .allocate(capacity: Self.capacity); gens.initialize(repeating: 0, count: Self.capacity)
    }
    deinit {
        hosts.deinitialize(count: Self.capacity); hosts.deallocate()
        messages.deinitialize(count: Self.capacity); messages.deallocate()
        gens.deinitialize(count: Self.capacity); gens.deallocate()
    }

    struct Token { let open: Bool; let generation: UInt32 }
    /// Empfangsthread: vor der Empfangszeit lesen und bis zum Schreiben durchreichen.
    @inline(__always)
    func token() -> Token {
        let s = state.load(ordering: .acquiring)
        return Token(open: s >> 32 & 1 == 1, generation: UInt32(truncatingIfNeeded: s))
    }
    var isOpen: Bool { token().open }
    var currentGeneration: UInt32 { token().generation }
    /// Main: öffnen/schließen.
    func setOpen(_ on: Bool) {
        let s = state.load(ordering: .relaxed)
        state.store((on ? 1 << 32 : 0) | (s & 0xFFFF_FFFF), ordering: .releasing)
    }
    /// Main: neue Generation; Ereignisse mit einer älteren gelten nicht.
    @discardableResult
    func advanceGeneration() -> UInt32 {
        let s = state.load(ordering: .relaxed)
        let g = UInt32(truncatingIfNeeded: s) &+ 1
        state.store((s & (1 << 32)) | UInt64(g), ordering: .releasing)
        return g
    }

    /// Empfangsthread: mit der vorher erfassten Generation.
    @inline(__always)
    func push(on: Bool, note: UInt8, velocity: UInt8, host: UInt64, generation g: UInt32) {
        let h = head.load(ordering: .relaxed)
        let t = tail.load(ordering: .acquiring)
        guard h &- t < Self.capacity else { dropped.wrappingIncrement(ordering: .relaxed); return }
        let i = h & (Self.capacity - 1)
        hosts[i] = host
        gens[i] = g
        messages[i] = (on ? 1 << 16 : 0) | UInt32(note) << 8 | UInt32(velocity)
        head.store(h &+ 1, ordering: .releasing)
    }
    /// Empfangsthread, Kurzform: Generation jetzt erfassen (Tests, Werkzeuge).
    func push(on: Bool, note: UInt8, velocity: UInt8, host: UInt64) {
        push(on: on, note: note, velocity: velocity, host: host, generation: token().generation)
    }

    struct Event: Equatable { var on: Bool; var note: Int; var velocity: Int; var host: UInt64; var generation: UInt32 = 0 }

    /// Main: alles Wartende in Reihenfolge.
    func drain(_ body: (Event) -> Void) {
        let h = head.load(ordering: .acquiring)
        var t = tail.load(ordering: .relaxed)
        while t != h {
            let i = t & (Self.capacity - 1)
            let m = messages[i]
            body(Event(on: m >> 16 & 1 == 1, note: Int(m >> 8 & 0x7F), velocity: Int(m & 0x7F), host: hosts[i], generation: gens[i]))
            t &+= 1
        }
        tail.store(t, ordering: .releasing)
    }
}

/// Ein Puls der aufnehmenden Spur aus Sicht des Ticks (v1.20.102, Codex R28g-01/02/05).
/// `host` = gemeinsame Transportzeit des Pulses (`outTime`), `heard` = Klangzeit der Spur
/// (mit Spurversatz), `pulseMach` = Pulsdauer aus dem Tempo dieses Pulses. `pos` < 0: die Spur
/// spielt in diesem Puls nicht (anderes Pattern, kein Slot). `.end`: Songende auf `host`.
struct MIDIPulseRecord: Equatable {
    enum Kind: UInt8 { case pulse, end }
    /// Laufende Nummer jedes versuchten Eintrags (auch verworfener, R28i-04).
    var seq: UInt64 = 0
    var key: UInt64
    var session: UInt32
    var activation: UInt32
    var host: UInt64
    var heard: UInt64
    var pulseMach: UInt64
    var pos: Int32
    var loopPulses: Int32
    var kind: Kind
    /// Ursprung des Clips der Spur in Sitzungspulsen (R1c, Codex 91-6): ein Schnitt ohne Lücke startet die Spur neu, ohne
    /// dass ein Puls fehlt oder die Aktivierung wechselt — ein anderer Ursprung beginnt einen neuen Lauf.
    var origin: Int = 0
    /// Bereich der Spur im Abschnitt (`TrackRuntime.windowSpan`, −1 = ganzer Abschnitt; Codex 94-1): Bereiche im Abschnitt
    /// sind genau die Clips, ein anderer Bereich beginnt einen neuen Lauf — auch bei gleichem Ursprung („Fortsetzen“,
    /// „Durchlaufend“ nach einem Schnitt).
    var span: Int32 = -1
    var present: Bool { kind == .pulse && pos >= 0 && pulseMach > 0 }
    static let empty = MIDIPulseRecord(seq: 0, key: 0, session: 0, activation: 0, host: 0, heard: 0, pulseMach: 0,
                                       pos: -1, loopPulses: 0, kind: .pulse)
}

/// Einweg-Ring Tick → Main für Pulseinträge (ein Schreiber im Tick-Zutritt, ein Leser auf Main).
final class MIDIPulseRing {
    static let capacity = 4096
    private let slots: UnsafeMutablePointer<MIDIPulseRecord>
    private let head = ManagedAtomic<Int>(0)
    private let tail = ManagedAtomic<Int>(0)
    /// Volle Ringe verwerfen (Main hing länger als ~80 s bei 120 BPM); gemeldet als „unvollständig“.
    let dropped = ManagedAtomic<Int>(0)
    init() {
        slots = .allocate(capacity: Self.capacity)
        slots.initialize(repeating: .empty, count: Self.capacity)
    }
    deinit { slots.deinitialize(count: Self.capacity); slots.deallocate() }

    @inline(__always)
    func push(_ r: MIDIPulseRecord) {
        let h = head.load(ordering: .relaxed)
        let t = tail.load(ordering: .acquiring)
        guard h &- t < Self.capacity else { dropped.wrappingIncrement(ordering: .relaxed); return }
        slots[h & (Self.capacity - 1)] = r
        head.store(h &+ 1, ordering: .releasing)
    }
    func drain(_ body: (MIDIPulseRecord) -> Void) {
        let h = head.load(ordering: .acquiring)
        var t = tail.load(ordering: .relaxed)
        while t != h { body(slots[t & (Self.capacity - 1)]); t &+= 1 }
        tail.store(t, ordering: .releasing)
    }
}

/// Main ↔ Tick: welche Spurinstanz aufnimmt (Schlüssel + volle Track-UUID, Sequenzschloss mit
/// Main als einzigem Schreiber; der Tick versucht einmal und lässt den Puls sonst aus) und die
/// Pulseinträge zurück (`records`).
final class MIDIRecordLink {
    private let keySeq = ManagedAtomic<UInt64>(0)
    private let keyID = ManagedAtomic<UInt64>(0)
    private let keyHi = ManagedAtomic<UInt64>(0)
    private let keyLo = ManagedAtomic<UInt64>(0)
    /// Zeitversatz der aufnehmenden Spur beim Scharfschalten (Bits eines Double, L3b, Codex 85-3): Klangzeit der Einträge,
    /// solange die Spur im gespielten Abschnitt fehlt.
    private let keyOffset = ManagedAtomic<UInt64>(0)
    let records = MIDIPulseRing()
    /// Tick-Fortschritt (nur der Tick schreibt): Nummer des zuletzt begonnenen und des zuletzt
    /// vollständig beendeten Ticks. Ein Tick liest den Schlüssel erst nach seinem Beginn.
    let tickStarted = ManagedAtomic<UInt64>(0)
    let tickDone = ManagedAtomic<UInt64>(0)

    /// Volle Track-UUID als zwei 64-Bit-Hälften (R28h-08: kein verkürzter Vergleich).
    static func ident(of id: UUID) -> (hi: UInt64, lo: UInt64) {
        withUnsafeBytes(of: id.uuid) { p in
            (p.loadUnaligned(fromByteOffset: 0, as: UInt64.self), p.loadUnaligned(fromByteOffset: 8, as: UInt64.self))
        }
    }

    // MARK: Main

    func publish(key: UInt64, ident: (hi: UInt64, lo: UInt64), offset: Double = 0) {
        let s = keySeq.load(ordering: .relaxed)
        keySeq.store(s &+ 1, ordering: .relaxed)
        atomicMemoryFence(ordering: .releasing)
        keyID.store(key, ordering: .relaxed)
        keyHi.store(ident.hi, ordering: .relaxed)
        keyLo.store(ident.lo, ordering: .relaxed)
        keyOffset.store(offset.isFinite ? offset.bitPattern : 0, ordering: .relaxed)
        keySeq.store(s &+ 2, ordering: .releasing)
    }
    func withdraw() { publish(key: 0, ident: (0, 0)) }

    // MARK: Tick

    @inline(__always)
    func key() -> (key: UInt64, hi: UInt64, lo: UInt64, offset: Double)? {
        let s1 = keySeq.load(ordering: .acquiring)
        guard s1 & 1 == 0 else { return nil }
        let k = keyID.load(ordering: .relaxed)
        let hi = keyHi.load(ordering: .relaxed)
        let lo = keyLo.load(ordering: .relaxed)
        let off = Double(bitPattern: keyOffset.load(ordering: .relaxed))
        atomicMemoryFence(ordering: .acquiring)
        guard keySeq.load(ordering: .relaxed) == s1, k != 0 else { return nil }
        return (k, hi, lo, off)
    }
}

/// Anzeige der Aufnahme (isolierter Zustand, nicht auf der Engine).
final class MIDIRecordState: ObservableObject {
    /// Spur mit eingeschalteter Aufnahme; nil = keine.
    @Published fileprivate(set) var armedTrackID: UUID?
}

/// Aufnahme auf Main. Ordnet Eingänge allein über die Pulseinträge des Ticks zu (Vertrag oben);
/// Einfügen ist rein und statisch testbar.
///
/// Veröffentlichter Fortschritt (R28i-01): Ein Eingang wird erst eingeordnet, wenn der nächste
/// Pulseintrag da ist (der Tick schreibt je Puls genau einen, solange der Schlüssel gilt) — dann
/// ist sein Zeitraum bekannt, mit dem tatsächlichen Abstand der beiden Pulse (R28i-05). Ohne
/// nächsten Puls nur an einer festen Abbruchkante: Transport ruht und alle Sitzungen sind
/// abgeschlossen, oder der Schlüssel ist zurückgezogen und ein danach begonnener Tick beendet;
/// dann gilt die Nenndauer des letzten Pulses. Einzige Ausnahme: der Undo-Schnitt.
/// Für die Pulse zählt also der gemeldete Fortschritt, nicht die Uhr. Die Uhr gilt nur für die
/// Tasten: sie tragen ihre Empfangszeit und sind unmittelbar danach im Ring. Ein (vorab
/// veröffentlichter) Puls wird deshalb erst angewandt, wenn seine Klangzeit 30 ms zurückliegt —
/// bis dahin sind alle Tasten davor da; später eintreffende Anschläge melden „unvollständig“.
final class MIDIRecorder {
    let state = MIDIRecordState()
    private weak var engine: SequencerEngine?
    private let ring: MIDIRecordRing
    private let link: MIDIRecordLink
    private var timer: Timer?

    static let inboxLimit = 4096
    /// Höchstzahl offener Takes (laufend oder wartend), danach „unvollständig“ (R28g-06).
    static let maxTakes = 64
    /// Höchstzahl gehaltener Tasten über alle Läufe.
    static let maxHeld = 512
    /// Nachfrist vor dem Abschluss eines Laufs für spät veröffentlichte Offs (R28g-04): 30 ms.
    static let grace = HostTime.nanosToMachTime(30_000_000)
    /// Ausbleibende Ticks nach dem Ausschalten (externe Clock unterbrochen): nach 500 ms gilt der
    /// letzte Puls mit seiner Nenndauer als Abbruchkante (R28h-02, R28i-01: Frist als feste Kante).
    static let stallLimit = HostTime.nanosToMachTime(500_000_000)
    /// Fenster für den Hinweis „vor dem hörbaren Beginn“: 2 s vor dem ersten Puls.
    static let beforeStartWindow = HostTime.nanosToMachTime(2_000_000_000)

    /// Ein Aufnahmeschlüssel: eine Spurinstanz in einem Dokument, ab einer Ring-Generation, bis
    /// zur Empfangsgrenze `closedAt` (Ausschalten, Zielwechsel; R28h-02).
    fileprivate struct KeyInfo {
        let track: TrackData; let document: Int; let generation: UInt32
        let actionName: String; let regionName: String
        var closedAt: UInt64 = .max
        /// Nach dem Zurückziehen zuletzt begonnener Tick; ist ein späterer beendet, kommt nichts mehr.
        var withdrawnAfterTick: UInt64?
    }
    private var keyID: UInt64 = 0
    private var keys: [UInt64: KeyInfo] = [:]
    private var lastOf: [UInt64: MIDIPulseRecord] = [:]

    /// Ein Take: die Noten genau eines Laufs. Besitzt die Regionen seiner Spur
    /// (`LaneData.regionsOwner`), sobald er schreibt, bis zum Abschluss.
    final class Take {
        let track: TrackData
        let document: Int
        let barTicks: Int
        let loopTicks: Int
        let actionName: String
        let regionName: String
        var cycle: Range<Int>?
        var group: UUID?
        var completedPass = false
        var old: [MIDIRegion]?
        var region: UUID?
        var pending: [MIDINote] = []
        var sealed = false
        var full = false
        var fullReported = false
        fileprivate(set) var registered = false
        init(track: TrackData, document: Int, barTicks: Int, loopTicks: Int, actionName: String, regionName: String) {
            self.track = track; self.document = document; self.barTicks = barTicks; self.loopTicks = loopTicks
            self.actionName = actionName; self.regionName = regionName
        }
    }

    /// Ein Lauf: zusammenhängende Pulse der aufnehmenden Spur in einer Sitzung, Aktivierung und
    /// Schleifenlänge (R28i-06). Beginnt an der Klangzeit seines ersten Pulses (R28i-07). Hält nur
    /// den letzten Puls und dessen laufende Nummer (R28h-07).
    final class Run {
        let key: UInt64
        let session: UInt32
        let activation: UInt32
        let loopPulses: Int32
        let origin: Int
        let span: Int32
        fileprivate let info: KeyInfo
        let start: UInt64
        let loopTicks: Int
        var last: MIDIPulseRecord
        var ordinal: Int
        /// Klangzeit des Pulses nach `last`, sobald bekannt (sonst Nenndauer).
        var edge: UInt64?
        var end: UInt64?
        var byStop = false
        let take: Take?
        var finalized = false
        fileprivate init(start: UInt64, last: MIDIPulseRecord, ordinal: Int, info: KeyInfo, take: Take?) {
            key = last.key; session = last.session; activation = last.activation; loopPulses = last.loopPulses
            origin = last.origin; span = last.span
            self.info = info; self.start = start; self.last = last; self.ordinal = ordinal
            self.loopTicks = Int(last.loopPulses) * MIDITime.ticksPerPulse; self.take = take
        }
        func contains(_ r: MIDIPulseRecord) -> Bool {
            r.present && r.key == key && r.session == session && r.activation == activation && r.loopPulses == loopPulses
                && r.origin == origin && r.span == span
        }
        /// Dauer des letzten Pulses: tatsächlicher Abstand zum nächsten, sonst Nenndauer.
        var duration: UInt64 {
            guard let e = edge, e > last.heard else { return last.pulseMach }
            return e - last.heard
        }
        var coveredEnd: UInt64 { last.heard &+ duration }
        /// Fortlaufende Pulskoordinate zur Klangzeit `h` (höchstens bis zum Ende des letzten Pulses).
        func u(_ h: UInt64) -> Double {
            let hh = min(h, coveredEnd)
            return Double(ordinal) + Double(Int64(bitPattern: hh &- last.heard)) / Double(duration)
        }
        /// Lage in der Schleife in Ticks.
        func position(_ h: UInt64) -> Int {
            guard loopTicks > 0 else { return 0 }
            let t = Int(((u(h) - Double(ordinal) + Double(last.pos)) * Double(MIDITime.ticksPerPulse)).rounded())
            return ((t % loopTicks) + loopTicks) % loopTicks
        }
    }

    private struct Held { let run: Run; let pitch: Int; let tick: Int; let u: Double; let velocity: Int; let host: UInt64 }

    private var pendingRecords: [MIDIPulseRecord] = []     // in Eingangsfolge, noch nicht eingeordnet
    private var inbox: [MIDIRecordRing.Event] = []          // nach Zeit, noch nicht eingeordnet
    /// Bis hierhin sind Eingänge eingeordnet (später eintreffende davor: verspätet).
    private var processedUpTo: UInt64 = 0
    private var passGroup: (key: UInt64, session: UInt32, range: Range<Int>, id: UUID)?
    private var lastApplied: MIDIPulseRecord?
    private var orphanOns: [UInt64] = []
    private var inboxOverflow = false
    private var lost = false
    private var lostReported = false
    private var beforeStart = false
    private var recordsDropped = 0
    private var eventsDropped = 0
    private var stopAt: [UInt32: UInt64] = [:]
    private var stopDone: Set<UInt32> = []
    /// Sitzungen mit Pulseinträgen, deren Stopp noch nicht abgeschlossen ist.
    private var liveSessions: Set<UInt32> = []
    /// Tick-Fortschritt, gelesen vor dem letzten Abholen der Pulseinträge.
    private var tickDoneSeen: UInt64 = 0
    private(set) var current: Run?
    private var ending: [Run] = []
    private var held: [Held] = []
    /// Zeiträume abgeschlossener Läufe (für die Verlustmeldung später Eingänge).
    private var finished: [(start: UInt64, end: UInt64)] = []
    /// Offene Takes nach Laufbeginn geordnet (beim Öffnen des Laufs reserviert); je Lane schreibt
    /// nur der älteste (R28g-06, R28h-04).
    private(set) var takes: [Take] = []
    /// Zahl der als Undo-Schritt eingetragenen Takes (Transport-Undo erkennt einen neuen Schritt).
    private(set) var registeredTakes = 0

    init(engine: SequencerEngine, ring: MIDIRecordRing, link: MIDIRecordLink) {
        self.engine = engine
        self.ring = ring
        self.link = link
        self.recordsDropped = link.records.dropped.load(ordering: .relaxed)
        self.eventsDropped = ring.dropped.load(ordering: .relaxed)
    }

    var armedTrackID: UUID? { state.armedTrackID }
    var openTakes: Int { takes.count }
    private var strings: Str { Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en") }

    // MARK: Ein/Aus

    /// Aufnahme der Spur ein/aus (Taste im Spurkopf, R). Nur eine Spur nimmt auf.
    func toggle(_ trackID: UUID, actionName: String, regionName: String) {
        if state.armedTrackID == trackID { disarm(); return }
        // Ziel zuerst prüfen (Codex 96-1): eine Ablehnung lässt die laufende Aufnahme stehen.
        guard let engine, let td = engine.recordableTrack(trackID), td.lane.kind == .midi || td.lane.isLinear else {
            if engine?.track(withID: trackID) != nil { engine?.showTransportHint(strings.recordOnlyPlayingPattern) }
            return
        }
        disarm()
        keyID &+= 1
        keys[keyID] = KeyInfo(track: td, document: engine.documentEpoch, generation: ring.advanceGeneration(),
                              actionName: actionName, regionName: regionName)
        state.armedTrackID = trackID
        lostReported = false; lost = false; inboxOverflow = false; beforeStart = false
        eventsDropped = ring.dropped.load(ordering: .relaxed)
        // Lineare Spuren spielen ohne Versatz (Tick: `recordHeard(…, offset: 0)`).
        link.publish(key: keyID, ident: MIDIRecordLink.ident(of: td.id), offset: td.lane.isLinear ? 0 : td.timingOffset)
        ring.setOpen(true)
        ensureTimer()
        poll()
        engine.refreshMetronomeArm()             // „nur bei Aufnahme“ (v1.20.333)
        if td.lane.isLinear { engine.timelineInputsChanged() }   // offener Lauf (Z1a, Codex 109-1)
    }

    /// Aus: Empfangsgrenze jetzt. Bereits geplante Pulse danach öffnen keinen Lauf mehr; der
    /// laufende endet an der Grenze, auch ohne weiteren Puls (R28h-02). Abgeholt wird weiter, bis
    /// alles bis zur Grenze eingeordnet und geschrieben ist (R28i-02).
    func disarm() {
        guard state.armedTrackID != nil else { return }
        keys[keyID]?.closedAt = now()
        let wasLinear = keys[keyID]?.track.lane.isLinear == true
        state.armedTrackID = nil
        engine?.refreshMetronomeArm()
        if wasLinear { engine?.timelineInputsChanged() }
        ring.setOpen(false)
        link.withdraw()
        keys[keyID]?.withdrawnAfterTick = link.tickStarted.load(ordering: .sequentiallyConsistent)
        process()
        stopTimerIfIdle()
    }

    // MARK: Grenzen über die Engine

    /// Stoppbefehl bzw. Songende der Sitzung `session`: ab `host` gehört nichts mehr dazu.
    func transportWillStop(at host: UInt64, session: UInt32) {
        stopAt[session] = min(stopAt[session] ?? .max, host)
    }

    /// Ende von `completeStop` (nach Flush und Offs): die Grenze der Sitzung ist jetzt endgültig.
    func transportDidStop(session: UInt32, natural: UInt64?) {
        if let t = natural { stopAt[session] = min(stopAt[session] ?? .max, t) }
        if stopAt[session] == nil { stopAt[session] = now() }
        stopDone.insert(session)
        process()
    }

    /// Struktur, Patternwechsel, Laden/Neu: Läufe eines abgelösten Dokuments oder einer
    /// entfernten Spur verwerfen; ohne Ziel im aktiven Pattern endet die Bereitschaft.
    func structureDidChange() {
        guard let engine else { return }
        let dead = Set(keys.filter { $0.value.document != engine.documentEpoch || !isAlive($0.value.track) }.map(\.key))
        if !dead.isEmpty {
            if let c = current, dead.contains(c.key) { current = nil }
            ending.removeAll { dead.contains($0.key) }
            held.removeAll { dead.contains($0.run.key) }
            for t in takes where t.document != engine.documentEpoch || !isAlive(t.track) { t.track.lane.releaseRegions(t) }
            takes.removeAll { $0.document != engine.documentEpoch || !isAlive($0.track) }
            pendingRecords.removeAll { dead.contains($0.key) }
            for k in dead where k != keyID { keys.removeValue(forKey: k); lastOf.removeValue(forKey: k) }
        }
        if state.armedTrackID != nil, armedTrack() == nil || dead.contains(keyID) { disarm() }
        flushTakes(force: false)
        stopTimerIfIdle()
    }

    /// Vor Undo/Redo des Projekts (R28h-01). Ausdrücklich definierte Ausnahme: alles bis jetzt
    /// Veröffentlichte wird eingeordnet (der letzte Puls mit seiner Nenndauer), der laufende Lauf
    /// an „jetzt“ geschnitten und als eigener Schritt abgeschlossen; die Aufnahme läuft in einem
    /// neuen Lauf weiter. Ein Eingang vor dem Schnitt, der erst danach eintrifft, meldet „unvollständig“.
    /// false (Undo unterbleibt), solange ein Stopp unterwegs ist — auch ein externer, den Main
    /// noch nicht übernommen hat (R28i-03) — oder ein abgeschlossener Take auf seine Lane wartet.
    @discardableResult
    func settle() -> Bool {
        guard let engine else { return true }
        if engine.transportStopping || stopAt.keys.contains(where: { !stopDone.contains($0) }) {
            process()
            return false
        }
        process(force: true)
        return ending.isEmpty && !takes.contains { $0.sealed }
    }

    // MARK: Abholen

    /// Alle 20 ms und an jeder Grenze.
    func poll() {
        if state.armedTrackID != nil, armedTrack() == nil { structureDidChange() }
        process()
        stopTimerIfIdle()
    }

    private func process(force: Bool = false) {
        guard let engine else { return }
        let t = now()
        // Fortschritt vor dem Abholen lesen (R28j-04): jeder Tick bis hierhin hat seine Pulse
        // schon veröffentlicht, das folgende Abholen sieht sie also vollständig.
        tickDoneSeen = link.tickDone.load(ordering: .acquiring)
        link.records.drain { r in
            guard keys[r.key] != nil else { return }
            pendingRecords.append(r)
            // Transportgrenze vor jeder Eingangszuordnung (Codex 85-4): das Ende gilt ab seinem Puls, auch wenn seine
            // Klangzeit (Versatz der Spur) später liegt als Eingänge dahinter.
            if r.kind == .end { stopAt[r.session] = min(stopAt[r.session] ?? .max, r.host) }
        }
        let d = link.records.dropped.load(ordering: .relaxed)
        if d != recordsDropped { recordsDropped = d; lost = true }      // Stelle zeigt die Nummernlücke
        let ed = ring.dropped.load(ordering: .relaxed)
        if ed != eventsDropped { eventsDropped = ed; lost = true }
        let live = Set(keys.values.map(\.generation))
        ring.drain { e in
            guard live.contains(e.generation) else { return }
            if e.host < processedUpTo { late(e); return }
            guard inbox.count < Self.inboxLimit else { inboxOverflow = true; return }
            Self.insertSorted(e, into: &inbox) { $0.host }
        }
        // Pulse in Eingangsfolge, sobald ihre Klangzeit die Nachfrist hinter sich hat; vor jedem
        // Puls alle Eingänge, die vor seiner Klangzeit liegen.
        let horizon = force ? t : (t > Self.grace ? t - Self.grace : 0)
        var ri = 0, ei = 0
        var window: LinearPunch?
        while ri < pendingRecords.count, pendingRecords[ri].heard < horizon {
            let r = pendingRecords[ri]
            while ei < inbox.count, inbox[ei].host < r.heard {
                step(inbox[ei], next: r); ei += 1
            }
            closeCurrent(upTo: r.host)
            if window == nil, keys[r.key]?.track.lane.isLinear == true { window = engine.linearPunch() }
            apply(r, window: window ?? LinearPunch(bits: 0))
            ri += 1
        }
        pendingRecords.removeFirst(ri)
        // Ohne nächsten Puls nur an einer festen Abbruchkante (bzw. beim Undo-Schnitt bis jetzt).
        if force || (pendingRecords.isEmpty && allFinal(engine)) {
            while ei < inbox.count, !force || inbox[ei].host < t { step(inbox[ei], next: nil); ei += 1 }
            if force, let c = current {
                endRun(c, at: max(c.start, t), byStop: false)
                if state.armedTrackID != nil {
                    let next = makeTake(info: c.info, loopTicks: c.loopTicks)
                    next?.cycle = c.take?.cycle
                    next?.group = c.take?.group
                    current = Run(start: max(c.start, t), last: c.last, ordinal: c.ordinal, info: c.info, take: next)
                }
            } else if !force {
                closeCurrent(upTo: .max)
                if let c = current { endRun(c, at: max(c.start, c.coveredEnd), byStop: false) }
            }
        } else if let c = current, keyFinal(c.key) {
            stepFinished(from: ei)
            closeCurrent(upTo: .max)
            if let c = current { endRun(c, at: max(c.start, c.coveredEnd), byStop: false) }
        } else if current == nil, let last = lastApplied, keyFinal(last.key) {
            stepFinished(from: ei)
        }
        inbox.removeFirst(ei)
        finalize(now: t, force: force)
        flushTakes(force: force)
        prune()
        report()
    }

    /// Feste Kante eines abgeschlossenen Schlüssels (R28j-01): nur Eingänge der Generationen
    /// abgeschlossener Schlüssel; die einer neu scharf geschalteten Spur warten auf deren Pulse.
    private func stepFinished(from ei: Int) {
        let open = Set(keys.filter { $0.value.closedAt == .max || !keyFinal($0.key) }.map(\.value.generation))
        var kept: [MIDIRecordRing.Event] = []
        for e in inbox[ei...] {
            if open.contains(e.generation) { kept.append(e) } else { step(e, next: nil) }
        }
        inbox.replaceSubrange(ei..., with: kept)
    }

    /// Transport ruht und alle Sitzungen mit Pulsen sind abgeschlossen: es kommt kein Puls mehr.
    private func allFinal(_ engine: SequencerEngine) -> Bool {
        engine.transportIdle && liveSessions.isEmpty
    }

    /// Schlüssel zurückgezogen und ein danach begonnener Tick beendet: kein Puls dieses Schlüssels mehr.
    private func keyFinal(_ k: UInt64) -> Bool {
        guard !pendingRecords.contains(where: { $0.key == k }) else { return false }
        guard let info = keys[k], let w = info.withdrawnAfterTick else { return keys[k] == nil }
        return tickDoneSeen > w || (engine?.transportIdle ?? true)
            || now() &- info.closedAt > Self.stallLimit
    }

    /// Ein Eingang mit bekanntem Zeitraum (nächster Puls `next`, sonst Abbruchkante).
    private func step(_ e: MIDIRecordRing.Event, next: MIDIPulseRecord?) {
        closeCurrent(upTo: e.host)
        if let c = current, let n = next, c.edge == nil {
            // Tatsächlicher Abstand nur zum zusammenhängenden Folgepuls; sonst höchstens Nenndauer.
            c.edge = c.contains(n) ? n.heard : min(n.heard, c.last.heard &+ c.last.pulseMach)
        }
        apply(e)
        processedUpTo = max(processedUpTo, e.host)
    }

    /// Grenze des laufenden Laufs: Stopp seiner Sitzung oder Empfangsgrenze seines Schlüssels.
    private func boundary(of run: Run) -> (at: UInt64, byStop: Bool)? {
        let stop = stopAt[run.session] ?? .max
        let closed = keys[run.key]?.closedAt ?? .max
        let b = min(stop, closed)
        return b == .max ? nil : (b, stop <= closed)
    }

    private func closeCurrent(upTo x: UInt64) {
        guard let c = current, let b = boundary(of: c), b.at <= x else { return }
        endRun(c, at: max(c.start, b.at), byStop: b.byStop)
    }

    private func endRun(_ c: Run, at b: UInt64, byStop: Bool) {
        if let cycle = c.take?.cycle, Int(c.last.pos) + 1 == cycle.upperBound, c.ordinal + 1 == cycle.count {
            c.take?.completedPass = true
        }
        c.end = b
        c.byStop = byStop
        ending.append(c)
        if current === c { current = nil }
    }

    /// Take beim Öffnen des Laufs anlegen: seine Stelle in der Schreibfolge ist damit reserviert.
    private func makeTake(info: KeyInfo, loopTicks: Int) -> Take? {
        guard let engine else { return nil }
        guard takes.count < Self.maxTakes else { lost = true; return nil }
        // Lineare Spur: Taktart des ersten Abschnitts (Taktraster gemischter Taktarten offen, ENGINEERING).
        let meter = engine.patterns.first { $0.tracks.contains { $0 === info.track } }?.timeSignature
            ?? (info.track.lane.isLinear ? engine.playbackLayout().sections.first?.meter : nil)      // Zeitkarte (R76-07)
            ?? engine.timeSignature
        let t = Take(track: info.track, document: info.document, barTicks: MIDITime.ticksPerBar(meter),
                     loopTicks: loopTicks, actionName: info.actionName, regionName: info.regionName)
        takes.append(t)
        return t
    }

    private func apply(_ r: MIDIPulseRecord, window: LinearPunch) {
        defer { lastApplied = r; processedUpTo = max(processedUpTo, r.heard) }
        if r.kind == .pulse || r.kind == .end { liveSessions.insert(r.session) }
        if stopDone.contains(r.session) { liveSessions.remove(r.session) }
        // Lücke (Nummernsprung) oder rückläufige Zeit: nicht über die Lücke zuordnen (R28i-04).
        if let p = lastOf[r.key], r.seq != p.seq &+ 1 || r.heard <= p.heard {
            lost = true
            if let c = current, c.key == r.key { endRun(c, at: max(c.start, c.coveredEnd), byStop: false) }
        }
        lastOf[r.key] = r
        if let c = current, c.edge == nil { c.edge = c.contains(r) ? r.heard : min(r.heard, c.last.heard &+ c.last.pulseMach) }
        if r.kind == .end {
            stopAt[r.session] = min(stopAt[r.session] ?? .max, r.host)
            if let c = current, c.session == r.session { endRun(c, at: max(c.start, min(r.host, c.coveredEnd)), byStop: true) }
            return
        }
        let info = keys[r.key]
        let linear = info?.track.lane.isLinear == true
        let cycle = linear && window.inside(Int(r.pos)) ? window.lower..<window.upper : nil
        let usable = (!linear || window.allows(Int(r.pos))) && r.present && info != nil && r.host < (stopAt[r.session] ?? .max) && r.host < (info?.closedAt ?? .max)
        if let c = current {
            if usable, c.contains(r), c.take?.cycle == cycle { c.ordinal += 1; c.last = r; c.edge = nil; return }
            endRun(c, at: max(c.start, c.coveredEnd), byStop: false)
        }
        guard usable, let info else { return }
        let fresh = lastApplied.map { $0.session != r.session || $0.kind == .end } ?? true
        if fresh, orphanOns.contains(where: { $0 < r.heard && $0 &+ Self.beforeStartWindow >= r.heard }) {
            beforeStart = true                          // Anschlag vor dem hörbaren Beginn (R28h-05)
        }
        orphanOns.removeAll()
        let take = makeTake(info: info, loopTicks: Int(r.loopPulses) * MIDITime.ticksPerPulse)
        if let cycle, let take {
            if passGroup?.key != r.key || passGroup?.session != r.session || passGroup?.range != cycle {
                passGroup = (r.key, r.session, cycle, UUID())
            }
            take.cycle = cycle
            take.group = passGroup?.id
        } else { passGroup = nil }
        current = Run(start: r.heard, last: r, ordinal: 0, info: info, take: take)
    }

    private func apply(_ e: MIDIRecordRing.Event) {
        if e.on {
            guard let c = current, c.info.generation == e.generation, e.host >= c.start, e.host < c.coveredEnd else {
                orphanOns.append(e.host)
                if orphanOns.count > 16 { orphanOns.removeFirst() }
                return
            }
            guard held.count < Self.maxHeld else { lost = true; return }
            held.append(Held(run: c, pitch: e.note, tick: c.position(e.host), u: c.u(e.host), velocity: e.velocity, host: e.host))
            return
        }
        offs(e)
    }

    /// Off: gehört zum jüngsten Anschlag derselben Taste dieser Generation (R28h-04).
    private func offs(_ e: MIDIRecordRing.Event) {
        guard let i = held.lastIndex(where: { $0.pitch == e.note && $0.run.info.generation == e.generation && $0.host <= e.host })
        else { return }
        let h = held.remove(at: i)
        add(h, until: min(e.host, h.run.end ?? .max))
    }

    /// Ein Eingang vor schon Eingeordnetem: ein Off zählt noch, solange sein Lauf nicht
    /// abgeschlossen ist (Nachfrist); ein Anschlag in aufgenommener Zeit ist verloren.
    private func late(_ e: MIDIRecordRing.Event) {
        if !e.on, held.contains(where: { $0.pitch == e.note && $0.run.info.generation == e.generation && $0.host <= e.host }) {
            offs(e); return
        }
        if e.on, inRecordedTime(e.host) { lost = true }
    }

    /// Note eines Anschlags bis `until` (fortlaufende Pulskoordinate, R28h-06).
    private func add(_ h: Held, until end: UInt64) {
        guard let take = h.run.take else { return }
        let ticks = Int(((h.run.u(end) - h.u) * Double(MIDITime.ticksPerPulse)).rounded())
        let note = MIDINote(start: h.tick, length: max(10, min(h.run.loopTicks, ticks)), pitch: h.pitch, velocity: max(1, h.velocity))
        if take.pending.count < MIDITime.maxNotesPerRegion { take.pending.append(note) } else { take.full = true }
    }

    /// Endende Läufe nach der Nachfrist abschließen (bei einer Stoppgrenze erst nach
    /// `completeStop`); gehaltene Tasten enden an der Grenze.
    private func finalize(now t: UInt64, force: Bool) {
        for run in ending where !run.finalized {
            guard let end = run.end, force || t >= end &+ Self.grace, !run.byStop || stopDone.contains(run.session) else { continue }
            for h in held where h.run === run { add(h, until: end) }
            held.removeAll { $0.run === run }
            run.finalized = true
            run.take?.sealed = true
            finished.append((run.start, end))
            if finished.count > 16 { finished.removeFirst() }
        }
        ending.removeAll { $0.finalized }
    }

    private func inRecordedTime(_ h: UInt64) -> Bool {
        if finished.contains(where: { $0.start <= h && h < $0.end }) { return true }
        if let c = current, h >= c.start { return true }
        return ending.contains { $0.start <= h && h < ($0.end ?? .max) }
    }

    /// Takes in der reservierten Reihenfolge schreiben; je Lane nur der älteste offene. Höchstens
    /// ein Abschluss je Durchgang: jeder Take bleibt ein eigener Undo-Schritt (beim Undo-Schnitt
    /// alle, die fertig sind).
    /// Nicht wiedereintretend (R11d-01): Schreiben meldet synchron, die Veröffentlichung kann über den Patternabgleich
    /// `structureDidChange` und damit hierher zurückführen. Ein innerer Aufruf wird nach dem Durchlauf nachgeholt.
    private var flushing = false
    private var flushAgain: Bool?

    private func flushTakes(force: Bool) {
        if flushing { flushAgain = (flushAgain ?? false) || force; return }
        flushing = true
        defer { flushing = false }
        var f = force
        while true {
            flushTakesOnce(force: f)
            guard let again = flushAgain else { break }
            flushAgain = nil
            f = again
        }
    }

    private func flushTakesOnce(force: Bool) {
        guard let engine else { return }
        var busy: [ObjectIdentifier] = []
        var registeredThisPass = false
        for t in takes where !t.registered {
            let lane = ObjectIdentifier(t.track.lane)
            guard !busy.contains(lane) else { continue }
            guard t.document == engine.documentEpoch, isAlive(t.track) else {
                t.track.lane.releaseRegions(t); t.registered = true; continue
            }
            write(t)
            if t.completedPass, t.old == nil { busy.append(lane); continue }  // Lane still held by a gesture
            if t.sealed, t.pending.isEmpty {
                guard t.old != nil else { t.registered = true; continue }      // nichts geschrieben
                if registeredThisPass, !force { busy.append(lane); continue }
                if register(t) { registeredThisPass = true }
            } else {
                busy.append(lane)
            }
        }
        takes.removeAll { $0.registered }
    }

    /// Wartende Noten schreiben, sobald die Lane frei ist (Schreibautorität, R28-04).
    private func write(_ t: Take) {
        guard !t.pending.isEmpty || (t.completedPass && t.region == nil) else { return }
        let lane = t.track.lane
        guard lane.claimRegions(t) else { return }        // eine Geste hält die Lane: später
        var regions = lane.regions
        if t.old == nil { t.old = regions }
        if let cycle = t.cycle, let group = t.group {
            if !Self.writePass(t, cycle: cycle, group: group, into: &regions) { t.full = true }
        } else {
            for n in t.pending {
                do { t.region = try Self.insert(n, into: &regions, take: t.region, loopTicks: t.loopTicks, barTicks: t.barTicks, name: t.regionName) }
                catch { t.full = true }
            }
        }
        t.pending.removeAll()
        if regions != lane.regions {
            lane.regions = regions
            lane.changed.send()
        }
        if t.full, !t.fullReported { t.fullReported = true; engine?.showTransportHint(strings.midiLimitReached) }
    }

    /// A pass owns a fresh note list, even when the previous pass covers the same time.
    /// A complete silent pass replaces the last one. Stopping just after wrap leaves it intact.
    private static func writePass(_ t: Take, cycle: Range<Int>, group: UUID, into regions: inout [MIDIRegion]) -> Bool {
        let scale = MIDITime.ticksPerPulse
        guard cycle.upperBound <= MIDITime.maxLinearTicks / scale else { return false }
        let start = cycle.lowerBound * scale, length = cycle.count * scale
        if t.region == nil {
            guard regions.passCount < MIDITime.maxRegionsPerLane else { return false }
            let pass = MIDIRegion(id: group, name: t.regionName, start: start, length: length)
            if let i = regions.firstIndex(where: { $0.id == group }) {
                regions[i].appendPass(pass)
            } else { regions.append(pass) }
            t.region = group
        }
        guard let i = regions.firstIndex(where: { $0.id == group }) else { return false }
        let available = MIDITime.maxNotesPerRegion - regions[i].notes.count
        for var n in t.pending.prefix(available) {
            // Rounding at the right edge must not place an attack in the following pass.
            n.start = min(length - 1, max(0, n.start - start))
            n.length = min(n.length, length - n.start)
            regions[i].notes.append(n)
        }
        regions[i].notes.sort { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
        return t.pending.count <= available
    }

    /// true, wenn ein Undo-Schritt eingetragen wurde.
    @discardableResult
    private func register(_ t: Take) -> Bool {
        defer { t.track.lane.releaseRegions(t); t.registered = true }
        guard let engine, let old = t.old, old != t.track.lane.regions else { return false }
        ModelWriter().apply(.setRegions(trackID: t.track.id, old: old, new: t.track.lane.regions, actionName: t.actionName),
                            to: t.track, undoManager: engine.undoManager)
        registeredTakes += 1
        return true
    }

    /// Verwaltungsdaten abgeschlossener Schlüssel und Sitzungen aufräumen (R28h-07).
    private func prune() {
        for s in liveSessions where stopDone.contains(s) { liveSessions.remove(s) }
        for (k, info) in keys where k != keyID && info.closedAt != .max && keyFinal(k) {
            let used = current?.key == k || ending.contains { $0.key == k } || held.contains { $0.run.key == k }
            if !used { keys.removeValue(forKey: k); lastOf.removeValue(forKey: k) }
        }
        let running = engine?.runningSessionID
        for s in stopDone where s != running && !liveSessions.contains(s) {
            // Grenze bleibt, solange Pulse der Sitzung noch warten (R28j-02).
            let used = current?.session == s || ending.contains { $0.session == s } || pendingRecords.contains { $0.session == s }
            if !used, engine?.transportIdle ?? true { stopDone.remove(s); stopAt.removeValue(forKey: s) }
        }
    }

    private func report() {
        guard let engine else { return }
        if beforeStart {
            beforeStart = false
            engine.showTransportHint(strings.midiRecordBeforeStart)
        }
        guard !lostReported, lost || inboxOverflow else { return }
        lostReported = true
        engine.showTransportHint(strings.midiRecordIncomplete)
    }

    // MARK: Hilfen

    private static func insertSorted<T>(_ x: T, into a: inout [T], by key: (T) -> UInt64) {
        let k = key(x)
        if a.last.map({ key($0) <= k }) ?? true { a.append(x); return }
        var lo = 0, hi = a.count
        while lo < hi { let m = (lo + hi) / 2; if key(a[m]) <= k { lo = m + 1 } else { hi = m } }
        a.insert(x, at: lo)
    }

    private func isAlive(_ td: TrackData) -> Bool {
        guard let engine else { return false }
        return engine.patterns.contains { $0.tracks.contains { $0 === td } } || engine.linearMIDI.tracks.contains { $0 === td }
    }

    private func armedTrack() -> TrackData? {
        guard let info = keys[keyID], state.armedTrackID != nil else { return nil }
        guard let engine else { return nil }
        // Im Song kann die Spur aus einem anderen Pattern als dem Basispattern spielen (Codex 96-3).
        // Nur eine Spur, die im aktiven Song wirklich spielt (Codex 98-5).
        if engine.playSong.isActive { return engine.recordableTrack(info.track.id) === info.track ? info.track : nil }
        return engine.currentPattern.tracks.first { $0 === info.track }
            ?? engine.linearMIDI.tracks.first { $0 === info.track }
    }

    /// Lage einer Hostzeit über ihren Pulseintrag mit Nenndauer (Werkzeug, Tests).
    static func position(host: UInt64, record r: MIDIPulseRecord, loopTicks: Int) -> Int {
        guard loopTicks > 0, r.pulseMach > 0 else { return 0 }
        let d = Double(Int64(bitPattern: host &- r.heard))
        let t = Int(((Double(r.pos) + d / Double(r.pulseMach)) * Double(MIDITime.ticksPerPulse)).rounded())
        return ((t % loopTicks) + loopTicks) % loopTicks
    }

    private func now() -> UInt64 {
        #if DEBUG
        if let c = _now { return c() }
        #endif
        return mach_absolute_time()
    }

    private func ensureTimer() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 0.02, repeats: true) { [weak self] _ in self?.poll() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    /// Erst aufhören, wenn nichts mehr offen ist — auch keine wartenden Eingänge (R28i-02).
    private func stopTimerIfIdle() {
        guard state.armedTrackID == nil, takes.isEmpty, ending.isEmpty, current == nil, inbox.isEmpty,
              pendingRecords.isEmpty, keys.allSatisfy({ $0.value.closedAt == .max || keyFinal($0.key) }) else { return }
        timer?.invalidate(); timer = nil
    }

    #if DEBUG
    /// Tests: Uhr in der Zeitbasis des Tests (dessen Hostzeiten in der Zukunft liegen).
    var _now: (() -> UInt64)?
    /// Tests: Schleifenbeginn des laufenden Laufs.
    var _loopStart: UInt64? {
        guard let r = current?.last ?? lastApplied, r.present else { return nil }
        return r.heard &- UInt64(r.pos) &* r.pulseMach
    }
    var _keyID: UInt64 { keyID }
    var _timerRunning: Bool { timer != nil }
    /// Tests: Umfang der Verwaltungsdaten (R28h-07).
    var _bookkeeping: (keys: Int, sessions: Int, pending: Int, held: Int) {
        (keys.count, stopAt.count + stopDone.count, pendingRecords.count + inbox.count, held.count)
    }
    #endif

    // MARK: Rein (testbar)

    /// Lage in der Schleife (Ticks, 0 ≤ t < loop) zur Hostzeit `host`; davor liegende Zeiten
    /// zählen rückwärts in den vorigen Durchlauf.
    static func position(host: UInt64, loopStart: UInt64, pulseHostTicks: Double, loopTicks: Int) -> Int {
        guard pulseHostTicks > 0, loopTicks > 0 else { return 0 }
        let d = host >= loopStart ? Double(host - loopStart) : -Double(loopStart - host)
        let t = Int((d / pulseHostTicks * Double(MIDITime.ticksPerPulse)).rounded())
        return ((t % loopTicks) + loopTicks) % loopTicks
    }

    /// Notenlänge in Ticks zwischen zwei Hostzeiten, mindestens 10 Ticks, höchstens die Schleife.
    static func length(from a: UInt64, to b: UInt64, pulseHostTicks: Double, loopTicks: Int) -> Int {
        guard b > a, pulseHostTicks > 0 else { return 10 }
        let t = Int((Double(b - a) / pulseHostTicks * Double(MIDITime.ticksPerPulse)).rounded())
        return max(10, min(loopTicks, t))
    }

    /// Note in eine Region legen: in die erste nicht stumme Region an ihrer Stelle, sonst in die
    /// Region des Takes (wächst taktweise) bzw. eine neue Region über ihren Takt. Liefert die
    /// Region des Takes.
    /// Wirft `MIDIRecordFull`, wenn die Note die Mengengrenzen überschreiten würde (R28b-03);
    /// die Liste bleibt dann unverändert.
    static func insert(_ note: MIDINote, into regions: inout [MIDIRegion], take: UUID?,
                       loopTicks: Int, barTicks: Int, name: String) throws -> UUID? {
        let t = note.start
        if let i = regions.firstIndex(where: { !$0.isMuted && $0.start <= t && t < $0.end }) {
            guard regions[i].notes.count < MIDITime.maxNotesPerRegion else { throw MIDIRecordFull() }
            // Region des eigenen Takes wächst bis zum Takt des Notenendes (R11d-03); fremde Regionen behalten ihre Kante.
            if regions[i].id == take {
                let noteEnd = min(loopTicks, t + note.length)
                let end = min(loopTicks, (noteEnd + barTicks - 1) / barTicks * barTicks)
                if end > regions[i].end { regions[i].length = end - regions[i].start }
            }
            var n = note; n.start = t - regions[i].start
            regions[i].notes.append(n)
            regions[i].notes.sort { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
            return take
        }
        let barStart = t / barTicks * barTicks
        // Die Region reicht bis zum Takt, in dem die Note endet (R11c-03: über den Taktstrich gehaltene Note).
        let noteEnd = min(loopTicks, t + note.length)
        let barEnd = min(loopTicks, max(barStart + barTicks, (noteEnd + barTicks - 1) / barTicks * barTicks))
        if let take, let i = regions.firstIndex(where: { $0.id == take }) {
            guard regions[i].notes.count < MIDITime.maxNotesPerRegion else { throw MIDIRecordFull() }
            let newStart = min(regions[i].start, barStart)
            let newEnd = max(regions[i].end, barEnd)
            let shift = regions[i].start - newStart
            if shift > 0 { for k in regions[i].notes.indices { regions[i].notes[k].start += shift } }
            regions[i].start = newStart
            regions[i].length = newEnd - newStart
            var n = note; n.start = t - newStart
            regions[i].notes.append(n)
            regions[i].notes.sort { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
            return take
        }
        guard regions.count < MIDITime.maxRegionsPerLane else { throw MIDIRecordFull() }
        var n = note; n.start = t - barStart
        let r = MIDIRegion(name: name, start: barStart, length: max(MIDITime.ticksPerSixteenth, barEnd - barStart), notes: [n])
        regions.append(r)
        return r.id
    }
}

/// Die Aufnahme hätte die Mengengrenzen der MIDI-Spur überschritten (R28b-03).
struct MIDIRecordFull: Error {}
