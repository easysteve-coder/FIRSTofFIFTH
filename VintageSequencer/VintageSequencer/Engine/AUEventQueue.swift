import Foundation
import AudioToolbox
import Atomics

// MARK: - AUEvent

/// Ein kurzes MIDI-Ereignis (≤ 3 Bytes) oder ein Parameterwert für ein gehostetes
/// AU-Instrument, datiert in Host-Zeit (`mach_absolute_time`-Einheiten = `MIDITimeStamp`).
/// `hostTime == 0` heißt „sofort" (nächster Renderblock, Offset 0).
struct AUEvent {
    var hostTime:   UInt64
    /// MIDI: b0 | b1 << 8 | b2 << 16. Parameter: Wert als Float-Bitmuster.
    var packed:     UInt32
    /// Leer-Generation (`invalidate`) beim Einreihen.
    var generation: UInt32
    /// Belegung des Slots, für die das Ereignis bestimmt ist (v1.13.13).
    var epoch:      UInt32
    /// Parameter-Ereignis (v1.13.9): `address` ist die Parameter-Adresse des Instruments.
    var address:     UInt64 = 0
    var isParameter: Bool   = false
    /// Vom Keyboard (`pushLive`): nur solche Spielhilfen werden ausgedünnt (v1.20.46).
    var isLive:      Bool   = false

    @inline(__always)
    static func pack(_ b0: UInt8, _ b1: UInt8, _ b2: UInt8) -> UInt32 {
        UInt32(b0) | UInt32(b1) << 8 | UInt32(b2) << 16
    }

    static let empty = AUEvent(hostTime: 0, packed: 0, generation: 0, epoch: 0)
}

/// Wrapping-Vergleich zweier nur steigender Zähler: liegt `a` nach `b`?
@inline(__always)
func counterIsNewer(_ a: UInt32, than b: UInt32) -> Bool { Int32(bitPattern: a &- b) > 0 }

// MARK: - AUEventRing

/// Lock-freier SPSC-Ring fester Größe. Genau ein Produzent, genau ein Konsument.
/// Kein Heap nach `init`, kein Lock, kein Warten.
final class AUEventRing {
    /// Standardgröße (Instrument-Warteschlangen). Effekt-Warteschlangen sind kleiner.
    /// 4096 seit v1.20.234 (Codex R15-04): der Tick läuft um die größte Routenlatenz (bis 250 ms) vor, auch für
    /// latenzfreie Kanäle; deren Ring hält dann so lange Ereignisse. Bei 240 BPM und 32 Noten je Puls fallen in
    /// 250 ms rund 1600 Ereignisse an. Die Warteliste bleibt klein (Entnahmegrenze je Block); was nicht hineinpasst,
    /// wartet im Ring. Speicher je genutztem Kanal und Ring etwa 160 KB, Seiten erst bei Nutzung.
    static let capacity = 4096
    let capacity: Int                                // Zweierpotenz
    private let mask: Int
    private let buffer: UnsafeMutablePointer<AUEvent>
    private let head = ManagedAtomic<Int>(0)         // nächster Lese-Index (Konsument)
    private let tail = ManagedAtomic<Int>(0)         // nächster Schreib-Index (Produzent)

    init(capacity: Int = AUEventRing.capacity) {
        precondition(capacity > 0 && capacity & (capacity - 1) == 0, "Zweierpotenz")
        self.capacity = capacity
        mask = capacity - 1
        buffer = ZeroedMemory.allocate(capacity)        // Nullmuster = `.empty`; Seiten erst bei Nutzung
    }
    deinit { ZeroedMemory.free(buffer, count: capacity) }

    /// Main, vor der ersten Nutzung: Seiten belegen (siehe `ZeroedMemory`).
    func prefault() { ZeroedMemory.prefault(buffer, count: capacity) }

    /// Produzent. false = Ring voll (Ereignis nicht übernommen).
    @inline(__always)
    func push(_ e: AUEvent, keepFree: Int = 0) -> Bool {
        let t = tail.load(ordering: .relaxed)
        let h = head.load(ordering: .acquiring)
        guard t &- h < capacity - keepFree else { return false }
        buffer[t & mask] = e
        tail.store(t &+ 1, ordering: .releasing)
        return true
    }

    /// Konsument: nächstes Ereignis lesen, ohne es zu entnehmen. false = Ring leer.
    @inline(__always)
    func peek(into e: inout AUEvent) -> Bool {
        let h = head.load(ordering: .relaxed)
        let t = tail.load(ordering: .acquiring)
        guard h != t else { return false }
        e = buffer[h & mask]
        return true
    }

    /// Konsument. false = Ring leer.
    @inline(__always)
    func pop(into e: inout AUEvent) -> Bool {
        let h = head.load(ordering: .relaxed)
        let t = tail.load(ordering: .acquiring)
        guard h != t else { return false }
        e = buffer[h & mask]
        head.store(h &+ 1, ordering: .releasing)
        return true
    }
}

// MARK: - AUEventQueue

/// Übergabe von Ereignissen an EIN gehostetes Instrument (v1.13.0, Vertrag v1.13.13).
///
/// **Zeitbasis.** Der Tick-Pfad datiert Ereignisse wie für CoreMIDI in Host-Zeit. Der
/// Render-Durchlauf des Instruments (Render-Observer, Audio-Thread) rechnet jedes fällige
/// Ereignis über den Zeitstempel seines Blocks in einen Sample-Offset um.
///
/// **Threads.**
///   - `pushFromTick` / `pushParameterFromTick`: Inhaber des Tick-Zutritts — ein Produzent.
///   - `pushFromMain`: Main-Thread (Vorhören, Panik, Aufräumen) — eigener Ring.
///   - `pushLive`: CoreMIDI-Empfangsthread (Keyboard, v1.20.23) — eigener Ring.
///   - `render`: Audio-Thread des Instruments — einziger Konsument beider Ringe und
///     einziger Besitzer der Warteliste.
///
/// **Aufnahmevertrag (H1).** Ein Produzent erfährt, ob sein Ereignis übernommen wurde:
/// `push…` liefert `false` nur, wenn der Ring voll ist. Mit Absicht verworfen (kein
/// Instrument geladen, Ereignis für eine frühere Belegung) gilt als erledigt (`true`) — es
/// gibt niemanden, der es spielen könnte. Kein Ereignis wird je vor seiner Zeit ausgegeben:
/// Ist die Warteliste voll, bleibt der Rest im Ring, bis Platz frei wird; der Ring füllt
/// sich dann und weist neue Ereignisse ab (Gegendruck statt Vorziehen). Das Notenbuch des
/// Sequencers behält ein abgewiesenes Off und versucht es im nächsten Tick erneut.
///
/// **Arbeitsgrenze (H7).** Ein `render`-Aufruf entnimmt beiden Ringen zusammen höchstens
/// `pendingCapacity` Ereignisse (und nie mehr, als die Warteliste Platz hat) und prüft die
/// Warteliste einmal (≤ `pendingCapacity`). Füllt ein Produzent während des Leerens nach,
/// bleibt das Überzählige für den nächsten Block liegen.
///
/// **Leeren (`invalidate`) und Belegung (`beginOccupancy`) (H2/H3).** Beide Zähler steigen
/// nur. Ein Ereignis gilt, solange seine Generation und seine Belegung den aktuellen
/// entsprechen. Der Konsument liest beide zu Beginn des Blocks; begegnet ihm ein Ereignis
/// mit NEUEREM Zähler (eingereiht nach einem `invalidate`, das während dieses Blocks
/// geschah), übernimmt er dessen Stand. Ein nach dem Leeren eingereihtes Aufräum-Ereignis
/// geht dadurch nie verloren, und ältere Ereignisse fallen weg. Grenze: Was vor dem Lesen
/// der Zähler schon zur Ausgabe bestimmt war, gehört zu diesem Block — `invalidate` wirkt
/// ab dem nächsten Lesen.
///
/// **Belegung.** Der Rack vergibt Slots neu. `beginOccupancy()` beim Laden, Tauschen und
/// Entfernen eines Instruments macht alle Ereignisse ungültig, die für die vorige Belegung
/// erzeugt wurden — auch solche, die erst danach aus einem älteren Snapshot oder einem
/// verspäteten Vorhör-Off eintreffen. Der Produzent übergibt die Belegung, für die er
/// geplant hat; sie wird nicht beim Einreihen nachgestempelt.
final class AUEventQueue {

    /// Standardgröße der Warteliste (Instrument-Warteschlangen).
    static let pendingCapacity = 512
    /// Größe dieser Warteliste; zugleich Entnahmegrenze je Block.
    let pendingCapacity: Int

    private let tickRing: AUEventRing
    private let mainRing: AUEventRing
    /// Keyboard (v1.20.23): ein Produzent, der CoreMIDI-Empfangsthread.
    private let liveRing: AUEventRing
    /// Generation (untere 32 Bit) und letzter Not-Aus (obere 32 Bit) in EINEM Wert (v1.20.139,
    /// Codex R29w-01): Not-Aus und neue Generation werden in einem Schritt wirksam, der Render liest
    /// beide aus einer Ladung. Obere Hälfte: volle Generation des Not-Aus (nie 0), 0 = keiner.
    /// Ab v1.20.140 (Testprüfung 29) ohne Kürzung: ein neuer Not-Aus trägt immer eine neuere
    /// Generation als jeder frühere — gleich wird er erst nach 2³² Generationen. Die Belegung steht
    /// nicht mehr darin: `beginOccupancy` löscht den offenen Not-Aus, bevor die neue Belegung gilt.
    /// Nur Main schreibt (CAS).
    private let state = ManagedAtomic<UInt64>(1)
    private let occupancy  = ManagedAtomic<UInt32>(1)
    /// false: kein Instrument geladen — Produzenten verwerfen sofort (kein Ring-Überlauf).
    private let active = ManagedAtomic<Bool>(false)
    /// Latenzausgleich der Route (v1.15.2, Codex T7): Tick-Ereignisse gehen um die
    /// deklarierte Latenz von Instrument + Effektkette früher in den Renderweg, damit der
    /// Kanalausgang auf dem geplanten Zeitpunkt liegt. Host-Ticks; Main schreibt.
    private let advance = ManagedAtomic<UInt64>(0)
    /// Diagnose: vom vollen Ring abgewiesene Ereignisse; Blöcke, in denen die volle
    /// Warteliste das Leeren der Ringe begrenzt hat.
    let rejected = ManagedAtomic<Int>(0)
    /// Audio-Diagnose (v1.13.14): Render-Durchläufe des Instruments vor/nach dem Rendern
    /// und gemeldete Renderfehler. Geschrieben vom Render-Observer (nur Inkrement).
    let preRenders   = ManagedAtomic<Int>(0)
    let postRenders  = ManagedAtomic<Int>(0)
    let renderErrors = ManagedAtomic<Int>(0)
    let backlog  = ManagedAtomic<Int>(0)
    /// Verworfene überfällige Note-Ons (v1.18.36): Diagnose, nur Inkrement im Render-Durchlauf.
    let staleNoteOns = ManagedAtomic<Int>(0)
    /// Ausgedünnte Live-Spielhilfen und auf den nächsten Block verschobene MIDI-Ereignisse.
    let coalesced = ManagedAtomic<Int>(0)
    /// Messung je Instrument (v1.20.46/47, Codex R6/R7): größte Zahl tatsächlicher Scheduler-
    /// Aufrufe (MIDI nach Drum-Expansion und Parameter) in einem Block und größte Blocklänge
    /// seit dem letzten Abholen.
    let peakEmits = ManagedAtomic<Int>(0)
    /// Blöcke eines Observers, dessen Belegung nicht (mehr) wirksam ist (R29v-02).
    let foreignRenders = ManagedAtomic<Int>(0)
    /// Eintrittsmarke des einen Konsumenten und abgewiesene überlappende Aufrufe (R29x-02).
    private let consuming = ManagedAtomic<Bool>(false)
    let consumerOverlaps = ManagedAtomic<Int>(0)
    let peakFrames = ManagedAtomic<Int>(0)
    /// Adaptergrenzen (v1.20.52, Codex R6-08): Nullblöcke ohne Zustellung, Offsets über der
    /// Grenze von `AUEventSampleTimeImmediate` (< 4096) auf deren Rand gesetzt.
    let zeroBlocks = ManagedAtomic<Int>(0)
    let offsetClamped = ManagedAtomic<Int>(0)
    /// Größter erlaubter Offset relativ zu `AUEventSampleTimeImmediate` (Apple: < 4096).
    static let maxImmediateOffset = 4095
    @inline(__always)
    func immediateOffset(_ offset: Int) -> AUEventSampleTime {
        if offset > Self.maxImmediateOffset {
            offsetClamped.wrappingIncrement(ordering: .relaxed)
            return AUEventSampleTimeImmediate + AUEventSampleTime(Self.maxImmediateOffset)
        }
        return AUEventSampleTimeImmediate + AUEventSampleTime(max(0, offset))
    }
    /// Ab so vielen Frames Verspätung gilt ein Note-On als verpasst (≈ 85 ms bei 48 kHz).
    /// Wurde das Instrument eine Weile nicht gerendert (Laden blockiert den Render-Durchlauf,
    /// Kanal auf Lautstärke 0 durch Solo/Mute), lagen alle aufgelaufenen Noten im nächsten
    /// Block auf Offset 0 — gemessen +19 dBFS (Shortcircuit XT). Offs, CCs und Parameter
    /// gehen weiter hinaus, damit nichts hängt und der letzte Stand gilt.
    static let staleFrames = 4096

    /// Drum-Gruppen (v1.18.28): 128 Tasten zu je 8 Bit (`DrumMap`), 8 Tasten je Wort. Main
    /// schreibt, der Render-Durchlauf liest (relaxed: ein halb geschriebener Satz betrifft nur
    /// den Block, in dem das Instrument ohnehin gewechselt wird). `drumOn` = Satz vorhanden.
    private let drumWords: UnsafeMutablePointer<UInt64.AtomicRepresentation>
    private let drumOn = ManagedAtomic<Bool>(false)

    // Nur Audio-Thread:
    private let pending: UnsafeMutablePointer<AUEvent>
    private var pendingCount = 0
    private var lastPrunedGeneration: UInt32 = 0, lastPrunedOccupancy: UInt32 = 0
    private var panicServed: UInt32 = 0               // zuletzt bedienter Not-Aus (obere Hälfte von `state`)

    /// Instrumente: Standardgrößen (Noten, Akkorde, Ratchets). Effekte bekommen nur
    /// Parameterwerte und kleinere Ringe (v1.17.3, Speicher bei 64 Kanälen).
    /// Eigener Eingang für die Automation von Parametern dieses Plug-ins (v1.20.251, Abstimmung 19): getrennt von
    /// Noten und CC-Parametern, überlebt Not-Aus und Noten-Flush.
    let paramAuto = ParamAutomationInput()

    /// Tick: Automationswert, Zeit wie bei Noten um den Routenvorlauf verschoben. Ohne aktive Warteschlange (Bypass,
    /// Abbau) abgelehnt — der Tick sendet dann mit Schnitt erneut, statt einen Wert für zugestellt zu halten (R26-09).
    @inline(__always) @discardableResult
    func pushAutomation(slot: Int, value: Float, at hostTime: UInt64, ramp: UInt64, from: Float,
                        flags: ParamAutomationInput.Flags, session: UInt32, epoch: UInt32, gen: UInt32,
                        pass: UInt32) -> Bool {
        guard active.load(ordering: .acquiring), epoch == occupancyEpoch else { return false }
        return paramAuto.push(slot: slot, host: compensated(hostTime), value: value, ramp: ramp, from: from,
                              flags: flags, session: session, epoch: epoch, gen: gen, pass: pass)
    }
    /// Main: Platz des Automationseingangs binden, Kante jetzt (wie gespielt verschoben).
    @discardableResult
    func bindAutomation(slot: Int, gen: UInt32, epoch: UInt32, address: UInt64?, hand: Float?, applyNow: Bool,
                        at hostTime: UInt64 = mach_absolute_time()) -> Bool {
        paramAuto.bind(slot: slot, gen: gen, epoch: epoch, address: address, hand: hand, at: compensated(hostTime),
                       applyNow: applyNow)
    }
    /// Routenvorlauf (Render: Stoppkante in die Zeitachse der Einträge).
    var routeAdvance: UInt64 { advance.load(ordering: .relaxed) }

    init(ringCapacity: Int = AUEventRing.capacity, pendingCapacity: Int = AUEventQueue.pendingCapacity) {
        tickRing = AUEventRing(capacity: ringCapacity)
        mainRing = AUEventRing(capacity: ringCapacity)
        liveRing = AUEventRing(capacity: min(ringCapacity, Self.liveRingCapacity))
        self.pendingCapacity = pendingCapacity
        pending = ZeroedMemory.allocate(pendingCapacity)
        drumWords = .allocate(capacity: 16)
        drumWords.initialize(repeating: .init(0), count: 16)
    }
    deinit {
        sysExOwned?.deallocate()        // kein Render-Durchlauf mehr: niemand hält den Puffer
        ZeroedMemory.free(pending, count: pendingCapacity)
        drumWords.deinitialize(count: 16); drumWords.deallocate()
    }

    private var prefaulted = false
    /// Main, bevor die Warteschlange aktiv wird (Kanal angelegt, Effekt belegt): Ringe und
    /// Warteliste real belegen, damit Tick und Render-Observer keine erste Seitenberührung
    /// treffen. Einmal je Warteschlange.
    func prefault() {
        guard !prefaulted else { return }
        prefaulted = true
        tickRing.prefault(); mainRing.prefault(); liveRing.prefault()
        ZeroedMemory.prefault(pending, count: pendingCapacity)
    }

    // MARK: Main

    var isActive: Bool { active.load(ordering: .acquiring) }
    func setActive(_ on: Bool) { active.store(on, ordering: .releasing) }

    /// Drum-Gruppen des geladenen Instruments setzen oder entfernen (Main, beim Laden/Entfernen).
    func setDrumMap(_ map: DrumMap?) {
        drumOn.store(false, ordering: .releasing)
        guard let map else { return }
        for w in 0..<16 {
            var v: UInt64 = 0
            for j in 0..<8 { v |= UInt64(map.keys[w * 8 + j]) << (8 * UInt64(j)) }
            UInt64.AtomicRepresentation.atomicStore(v, at: drumWords + w, ordering: .relaxed)
        }
        drumOn.store(true, ordering: .releasing)
    }

    @inline(__always)
    private func drumEntry(_ key: Int) -> UInt8 {
        let v = UInt64.AtomicRepresentation.atomicLoad(at: drumWords + (key >> 3), ordering: .relaxed)
        return UInt8(truncatingIfNeeded: v >> (8 * UInt64(key & 7)))
    }

    /// Verwirft alles bisher Eingereihte (Stop, Panik, Ausschalten).
    func invalidate() {
        var old = state.load(ordering: .relaxed)
        while true {
            let new = old & 0xFFFF_FFFF_0000_0000 | UInt64(UInt32(truncatingIfNeeded: old) &+ 1)
            let r = state.compareExchange(expected: old, desired: new, ordering: .acquiringAndReleasing)
            if r.exchanged { return }
            old = r.original
        }
    }

    /// Aktuelle Generation (untere Hälfte von `state`).
    @inline(__always)
    private func loadGeneration() -> UInt32 { UInt32(truncatingIfNeeded: state.load(ordering: .acquiring)) }

    /// Latenzausgleich der Route in Host-Ticks (Main).
    func setLatencyAdvance(_ host: UInt64) { advance.store(host, ordering: .relaxed) }
    var latencyAdvance: UInt64 { advance.load(ordering: .relaxed) }

    /// Neue Belegung des Slots (Instrument geladen, getauscht, entfernt). Liefert die
    /// Epoche, die Produzenten für die neue Belegung übergeben.
    @discardableResult
    func beginOccupancy() -> UInt32 {
        // Erst den offenen Not-Aus der alten Belegung löschen (mit neuer Generation), dann die
        // Belegung — `render` liest Belegung, `state`, Belegung und sieht so nie einen Not-Aus
        // einer anderen Belegung als der, die es zweimal gleich gelesen hat.
        var old = state.load(ordering: .relaxed)
        while true {
            let new = UInt64(UInt32(truncatingIfNeeded: old) &+ 1)
            let r = state.compareExchange(expected: old, desired: new, ordering: .acquiringAndReleasing)
            if r.exchanged { break }
            old = r.original
        }
        return occupancy.wrappingIncrementThenLoad(ordering: .acquiringAndReleasing)
    }

    /// Aktuelle Belegung (Main: für Snapshot und Vorhören).
    var occupancyEpoch: UInt32 { occupancy.load(ordering: .acquiring) }

    // MARK: Produzenten

    /// - Parameter epoch: Belegung, für die geplant wurde (aus dem Snapshot); nil = aktuelle.
    /// - Returns: false nur bei vollem Ring.
    @inline(__always) @discardableResult
    func pushFromTick(_ b0: UInt8, _ b1: UInt8, _ b2: UInt8, at hostTime: UInt64,
                      epoch: UInt32? = nil) -> Bool {
        push(tickRing, AUEvent.pack(b0, b1, b2), compensated(hostTime), epoch, address: 0, isParameter: false)
    }

    /// Ergebnis eines Tick-Push mit Rückmeldung (MIDI-CC-Kurven, Codex 107-1): übernommen (mit der Generation, unter
    /// der das Ereignis eingereiht wurde), ignoriert (kein aktives Instrument, andere Belegung) oder voll.
    enum TickPush: Equatable { case accepted(UInt32), ignored, full }

    /// Freihaltung im Tick-Ring für CC-Kurven (Codex 107-2): Noten und Abschlüsse finden immer noch Platz.
    static let ccRingReserve = AUEventRing.capacity / 2

    /// MIDI-CC einer Automationskurve: wie `pushFromTick`, aber mit Rückmeldung und Freihaltung im Ring.
    @inline(__always)
    func pushCCFromTick(_ number: UInt8, _ value: UInt8, at hostTime: UInt64, epoch: UInt32) -> TickPush {
        let gen = loadGeneration()                                          // vor Aktiv (R10-01)
        guard active.load(ordering: .acquiring) else { return .ignored }
        guard epoch == occupancy.load(ordering: .acquiring) else { return .ignored }
        let e = AUEvent(hostTime: compensated(hostTime), packed: AUEvent.pack(0xB0, number & 0x7F, value & 0x7F),
                        generation: gen, epoch: epoch, address: 0, isParameter: false, isLive: false)
        if tickRing.push(e, keepFree: Self.ccRingReserve) { return .accepted(gen) }
        rejected.wrappingIncrement(ordering: .relaxed)
        return .full
    }

    /// Stand, unter dem ein früher angenommener CC-Wert noch gilt: aktuelle Generation, nil ohne aktives Instrument
    /// oder bei anderer Belegung. Ändert sich die Generation (Not-Aus, Aus/Ein, neue Instanz), ist der Wert verloren.
    @inline(__always)
    func ccStamp(epoch: UInt32) -> UInt32? {
        let gen = loadGeneration()
        guard active.load(ordering: .acquiring), epoch == occupancy.load(ordering: .acquiring) else { return nil }
        return gen
    }

    /// Geplanter Zeitpunkt minus Routenlatenz (nie 0 — 0 heißt „sofort").
    @inline(__always)
    private func compensated(_ hostTime: UInt64) -> UInt64 {
        let a = advance.load(ordering: .relaxed)
        return hostTime > a ? hostTime - a : 1
    }

    /// Parameterwert (bereits im Wertebereich des Parameters) für das Instrument.
    @inline(__always) @discardableResult
    func pushParameterFromTick(address: UInt64, value: Float, at hostTime: UInt64,
                               epoch: UInt32? = nil) -> Bool {
        push(tickRing, value.bitPattern, compensated(hostTime), epoch, address: address, isParameter: true)
    }

    /// Not-Aus (v1.20.135 … 139, Codex R29s-03 … R29w-01): entwertet alles Eingereihte und legt
    /// „All Notes Off“ auf allen 16 Kanälen ohne Ringplatz ab — der einzige Weg für Stopp und
    /// Abschalten. Neue Generation und Not-Aus werden in EINEM atomaren Schritt wirksam (`state`):
    /// ein Block, der Ereignisse der neuen Generation sieht, sieht ihren Not-Aus und gibt ihn davor
    /// aus; ein Block der alten Generation sieht den bisherigen Not-Aus, nie einen noch nicht
    /// wirksamen. Gebunden an die Belegung: Aus → Ein derselben Instanz behält ihn (`invalidate`
    /// lässt die obere Hälfte stehen), eine neue Belegung löscht ihn (`beginOccupancy`). Je Not-Aus
    /// genau eine Zustellung; mehrere vor dem nächsten Block fallen zum letzten zusammen. Main.
    func requestAllNotesOff() {
        var old = state.load(ordering: .relaxed)
        while true {
            var g = UInt32(truncatingIfNeeded: old) &+ 1
            if g == 0 { g = 1 }                                   // 0 heißt „kein Not-Aus“
            let r = state.compareExchange(expected: old, desired: UInt64(g) << 32 | UInt64(g),
                                          ordering: .acquiringAndReleasing)
            if r.exchanged { return }
            old = r.original
        }
    }

    @discardableResult
    func pushFromMain(_ b0: UInt8, _ b1: UInt8, _ b2: UInt8, at hostTime: UInt64 = 0,
                      epoch: UInt32? = nil) -> Bool {
        push(mainRing, AUEvent.pack(b0, b1, b2), hostTime, epoch, address: 0, isParameter: false)
    }

    /// Live-Spiel vom Keyboard (v1.20.23, `LiveKeys`): eigener Ring, Produzent ist der
    /// CoreMIDI-Empfangsthread. Sofort (nächster Block, Offset 0), ohne Latenzausgleich.
    @inline(__always) @discardableResult
    func pushLive(_ b0: UInt8, _ b1: UInt8, _ b2: UInt8, epoch: UInt32? = nil, release: Bool = false) -> Bool {
        pushLiveResult(b0, b1, b2, epoch: epoch, release: release) != .full
    }

    /// Ergebnis eines Live-Push (v1.20.50, Codex R9-01): übernommen, ignoriert (kein Instrument
    /// aktiv oder andere Belegung) oder voll. Besitz (gehaltene Taste, Pedal) nur bei `.accepted`.
    enum LivePush { case accepted, ignored, full }
    @inline(__always)
    func pushLiveResult(_ b0: UInt8, _ b1: UInt8, _ b2: UInt8, epoch: UInt32? = nil, release: Bool = false) -> LivePush {
        // Reihenfolge ist der Vertrag (v1.20.53, Codex R10-01): erst Generation, dann Aktiv.
        // Main schaltet ab mit `setActive(false)` VOR `invalidate()`. Sieht der Produzent noch
        // „aktiv“, ist die gelesene Generation die alte — das Ereignis fällt im Render weg.
        let gen = loadGeneration()
        #if DEBUG
        _afterLiveGenerationLoaded?()
        #endif
        guard active.load(ordering: .acquiring) else { return .ignored }
        let current = occupancy.load(ordering: .acquiring)
        guard (epoch ?? current) == current else { return .ignored }
        let e = AUEvent(hostTime: 0, packed: AUEvent.pack(b0, b1, b2),
                        generation: gen, epoch: current, isLive: true)
        if liveRing.push(e, keepFree: release ? 0 : Self.liveNormalReserve) { return .accepted }
        rejected.wrappingIncrement(ordering: .relaxed)
        return .full
    }

    /// Parameterwert vom Keyboard (Controller-Zuweisung, v1.20.453): Live-Ring, Produzent ist wie bei `pushLive` der
    /// Empfangsthread des Keyboard-Eingangs (`LiveKeys`). Sofort (nächster Block, Offset 0), gebunden an die Belegung,
    /// für die die Zuweisung aufgelöst wurde; der Vorrat für Abschlüsse bleibt frei. true = übernommen.
    @inline(__always) @discardableResult
    func pushLiveParameter(address: UInt64, value: Float, epoch: UInt32, release: Bool = false) -> Bool {
        let gen = loadGeneration()                                          // vor Aktiv (R10-01)
        guard active.load(ordering: .acquiring), epoch == occupancy.load(ordering: .acquiring) else { return false }
        let e = AUEvent(hostTime: 0, packed: value.bitPattern, generation: gen, epoch: epoch,
                        address: address, isParameter: true, isLive: true)
        // Derselbe Ring wie die Noten (Codex 168: Reihenfolge zwischen Parameter und Anschlag bleibt), aber eigener
        // Vorrat (Codex 167): die Rückkehr eines Tasters/Haltens darf nur bis zum Vorrat der Note-Offs füllen, nie in
        // ihn hinein. Je Zuweisung steht höchstens eine Rückkehr im Vorrat aus (ein Einschalten braucht den vollen
        // Normalabstand, eine Rückkehr folgt nur auf ein angenommenes Einschalten), eine Warteschlange gehört einem
        // Kanal mit höchstens `maxPerChannel` Zuweisungen.
        if liveRing.push(e, keepFree: release ? Self.liveReleaseReserve : Self.liveNormalReserve) { return true }
        rejected.wrappingIncrement(ordering: .relaxed)
        return false
    }

    /// Aktuelle Belegung (Live-Spiel bindet Abschlüsse daran).
    var currentEpoch: UInt32 { occupancy.load(ordering: .acquiring) }

    /// Live-Ring mit Vorrat für Abschlüsse (v1.20.48, Codex R8-01…03): Anschläge und Regler
    /// werden nur angenommen, solange `liveReleaseReserve` Plätze frei bleiben; Abschlüsse
    /// (Note-Off, Pedal aus, Tonhöhe Mitte) dürfen den Vorrat nutzen. Je gehaltener Taste steht
    /// höchstens ein Abschluss aus, dazu Pedal und Tonhöhe: 130 ≤ Vorrat — ein Abschluss findet
    /// immer Platz, in derselben Reihenfolge hinter seinem Anschlag, an dessen Belegung gebunden.
    static let liveRingCapacity = 512
    /// Ring der Controller-Zuweisungen und sein Vorrat für Abschlüsse (eine Rückkehr je Zuweisung des Kanals).
    static let liveReleaseReserve = 136
    /// Vorrat für die Rückkehr von Tastern/Halten der Controller-Zuweisungen (v1.20.456), über dem der Note-Offs.
    static let controlReleaseReserve = ControllerMapping.maxPerChannel
    /// Freizuhaltender Platz für Anschläge, Regler und Einschaltwerte.
    static let liveNormalReserve = liveReleaseReserve + controlReleaseReserve

    @inline(__always)
    private func push(_ ring: AUEventRing, _ packed: UInt32, _ hostTime: UInt64, _ epoch: UInt32?,
                      address: UInt64, isParameter: Bool, isLive: Bool = false, keepFree: Int = 0) -> Bool {
        let gen = loadGeneration()                                          // vor Aktiv (R10-01)
        guard active.load(ordering: .acquiring) else { return true }         // niemand da
        let current = occupancy.load(ordering: .acquiring)
        let target = epoch ?? current
        guard target == current else { return true }                         // andere Belegung
        let e = AUEvent(hostTime: hostTime, packed: packed,
                        generation: gen, epoch: target,
                        address: address, isParameter: isParameter, isLive: isLive)
        if ring.push(e, keepFree: keepFree) { return true }
        rejected.wrappingIncrement(ordering: .relaxed)
        return false
    }

    // MARK: Konsument (Audio-Thread)

    /// Gibt alle Ereignisse aus, die in den Renderblock `[hostStart, hostStart + frames)`
    /// fallen oder überfällig sind. `emit(offset, packed)` wird je MIDI-Ereignis mit dem
    /// Sample-Offset im Block (0 ..< frames) aufgerufen.
    ///
    /// - Parameter hostValid: false, wenn der Block keine gültige Host-Zeit trägt
    ///   (Offline-Rendering) — dann gilt alles Eingereihte als fällig, Offset 0.
    @inline(__always)
    func render(hostStart: UInt64, hostValid: Bool, frames: Int, ticksPerFrame: Double,
                emit: (Int, UInt32) -> Void) {
        render(hostStart: hostStart, hostValid: hostValid, frames: frames,
               ticksPerFrame: ticksPerFrame, emit: emit, emitParameter: { _, _, _ in })
    }

    /// Wie oben; Parameter-Ereignisse gehen an `emitParameter(offset, address, value)`.
    @inline(__always)
    func render(hostStart: UInt64, hostValid: Bool, frames: Int, ticksPerFrame: Double,
                emit: (Int, UInt32) -> Void, emitParameter: (Int, UInt64, Float) -> Void) {
        render(hostStart: hostStart, hostValid: hostValid, frames: frames, ticksPerFrame: ticksPerFrame,
               emit: emit, emitParameterWithEpoch: { o, a, v, _ in emitParameter(o, a, v) })
    }

    /// Render-Observer eines Instruments (v1.20.138, R29v-02): `bound` ist die Belegung, für die der
    /// Observer installiert wurde. Ist eine andere wirksam, entnimmt er nichts, stellt nichts zu und
    /// quittiert keinen Not-Aus — das bleibt dem Empfänger der passenden Belegung.
    /// Ab v1.20.142 (R29y-03): `sysEx` wird im selben Eintritt vor den Ereignissen zugestellt — ein
    /// überlappender Aufruf erreicht weder SysEx noch Ringe. Nicht entkommend (kein Heap im Render).
    @inline(__always)
    func render(bound: UInt32, hostStart: UInt64, hostValid: Bool, frames: Int, ticksPerFrame: Double,
                sysEx: (UnsafePointer<UInt8>, Int) -> Void,
                emit: (Int, UInt32) -> Void, emitParameter: (Int, UInt64, Float) -> Void) {
        guard consuming.compareExchange(expected: false, desired: true, ordering: .acquiring).exchanged else {
            consumerOverlaps.wrappingIncrement(ordering: .relaxed); return
        }
        defer { consuming.store(false, ordering: .releasing) }
        #if DEBUG
        _afterConsumerEntered?()
        #endif
        deliverSysEx(bound: bound, sysEx)
        render(hostStart: hostStart, hostValid: hostValid, frames: frames, ticksPerFrame: ticksPerFrame,
               bound: bound, entered: true, emit: emit, emitParameterTimed: { o, a, v, _, _ in emitParameter(o, a, v) })
    }

    /// Wie oben, mit der Belegung des Ereignisses (Freeze, R29d-01: die Stimme erbt sie).
    @inline(__always)
    func render(hostStart: UInt64, hostValid: Bool, frames: Int, ticksPerFrame: Double,
                emit: (Int, UInt32) -> Void, emitParameterWithEpoch emitParameter: (Int, UInt64, Float, UInt32) -> Void) {
        render(hostStart: hostStart, hostValid: hostValid, frames: frames, ticksPerFrame: ticksPerFrame,
               emit: emit, emitParameterTimed: { o, a, v, e, _ in emitParameter(o, a, v, e) })
    }

    /// Wie oben, zusätzlich mit der eingereihten Host-Zeit des Ereignisses (Freeze, R29g-04:
    /// der Startanker hängt nicht davon ab, welcher Block das Ereignis entnimmt).
    @inline(__always)
    func render(hostStart: UInt64, hostValid: Bool, frames: Int, ticksPerFrame: Double, bound: UInt32? = nil,
                entered: Bool = false,
                emit: (Int, UInt32) -> Void, emitParameterTimed emitParameter: (Int, UInt64, Float, UInt32, UInt64) -> Void) {
        // Ein Konsument zur Zeit (v1.20.141, R29x-02): Ringköpfe, Warteliste und SysEx-Abruf gehören
        // dem Block, der hier eintritt, bis zu seinem Ende. Ein zweiter, überlappender Aufruf (sollte
        // nach dem Render-Vertrag nie vorkommen) wartet nicht, sondern kehrt sofort zurück und wird
        // gezählt. `entered`: der Aufrufer hält die Marke schon (Instrument-Observer mit SysEx).
        if !entered {
            guard consuming.compareExchange(expected: false, desired: true, ordering: .acquiring).exchanged else {
                consumerOverlaps.wrappingIncrement(ordering: .relaxed); return
            }
        }
        defer { if !entered { consuming.store(false, ordering: .releasing) } }
        #if DEBUG
        if !entered { _afterConsumerEntered?() }
        #endif
        var gen = loadGeneration()
        var occ = occupancy.load(ordering: .acquiring)
        if let bound, occ != bound { foreignRenders.wrappingIncrement(ordering: .relaxed); return }
        #if DEBUG
        _afterCountersLoaded?()
        #endif

        // 0. Veraltete Einträge (andere Generation/Belegung, v1.20.131 R29o-03) zuerst entfernen —
        //    sonst begrenzen zukünftig datierte alte Meldungen das Leeren der Ringe für die neue
        //    Belegung. Höchstens `pendingCapacity` Schritte.
        // Ab v1.20.132 (R29p-02): bei jedem Wechsel von Generation oder Belegung seit dem letzten
        // Block, nicht erst bei voller Liste.
        if pendingCount > 0, gen != lastPrunedGeneration || occ != lastPrunedOccupancy {
            var keep = 0
            for i in 0..<pendingCount where pending[i].generation == gen && pending[i].epoch == occ {
                pending[keep] = pending[i]; keep += 1
            }
            pendingCount = keep
        }
        lastPrunedGeneration = gen; lastPrunedOccupancy = occ
        // 1. Ringe in die Warteliste leeren — höchstens so viel, wie Platz ist (Main zuerst:
        //    Panik/Aufräumen sind „sofort").
        var drained = 0
        var limited = drain(mainRing, gen: &gen, occ: &occ, drained: &drained, bound: bound)
        limited = drain(liveRing, gen: &gen, occ: &occ, drained: &drained, coalesce: true, bound: bound) || limited
        limited = drain(tickRing, gen: &gen, occ: &occ, drained: &drained, bound: bound) || limited
        if frames > peakFrames.load(ordering: .relaxed) { peakFrames.store(frames, ordering: .relaxed) }

        // Zähler, die seit Blockbeginn gestiegen sind, gelten ab hier (nie rückwärts). Ab v1.20.134
        // (R29r-01): maßgeblich ist der wirksame Stand nach dem ersten Leeren — auch ein Stand, den
        // ein entnommenes Ereignis vorgezogen hat — gegenüber dem Stand der letzten Bereinigung.
        // Weicht er ab, fallen veraltete Einträge, und ein zweites Leeren mit dem übrigen gemeinsamen
        // Budget holt z. B. die restlichen Panikmeldungen noch in diesen Block (Main → Live → Tick).
        // Zugesagt ist das nur, soweit das Budget reicht.
        let g2 = loadGeneration(), o2 = occupancy.load(ordering: .acquiring)
        if counterIsNewer(g2, than: gen) { gen = g2 }
        if counterIsNewer(o2, than: occ) { occ = o2 }
        if let bound, occ != bound { foreignRenders.wrappingIncrement(ordering: .relaxed); return }
        if gen != lastPrunedGeneration || occ != lastPrunedOccupancy {
            var keep = 0
            for i in 0..<pendingCount where pending[i].generation == gen && pending[i].epoch == occ {
                pending[keep] = pending[i]; keep += 1
            }
            pendingCount = keep
            lastPrunedGeneration = gen; lastPrunedOccupancy = occ
            limited = drain(mainRing, gen: &gen, occ: &occ, drained: &drained, bound: bound)
            limited = drain(liveRing, gen: &gen, occ: &occ, drained: &drained, coalesce: true, bound: bound) || limited
                limited = drain(tickRing, gen: &gen, occ: &occ, drained: &drained, bound: bound) || limited
            #if DEBUG
            _afterSecondDrain?()
            #endif
        }
        // Gemeinsame Ausgabegrenze (v1.20.139, R29u-01 … R29w-01): eine Ladung von `state` liefert
        // Generation und Not-Aus zusammen (R29r-02: abschließender Stand), danach die Belegung.
        // Kein drittes Leeren.
        // Belegung, `state`, Belegung (v1.20.140): nur bei zweimal gleicher Belegung gehört ein
        // sichtbarer Not-Aus zu ihr; sonst bleibt er offen bis zum nächsten Block.
        #if DEBUG
        _beforePanicRead?()
        #endif
        let o3a = occupancy.load(ordering: .acquiring)
        let s3 = state.load(ordering: .acquiring)
        #if DEBUG
        _afterPanicRead?()
        #endif
        let o3 = occupancy.load(ordering: .acquiring)
        let g3 = UInt32(truncatingIfNeeded: s3)
        let panicTag = o3a == o3 ? UInt32(truncatingIfNeeded: s3 >> 32) : 0
        if counterIsNewer(g3, than: gen) { gen = g3 }
        if counterIsNewer(o3, than: occ) { occ = o3 }
        if let bound, occ != bound { foreignRenders.wrappingIncrement(ordering: .relaxed); return }
        // Diagnose einmal je Block, nach beiden Durchgängen (R29r-03): zählt, ob der letzte Durchgang
        // die Platz- oder Entnahmegrenze erreicht hat — auch wenn dabei genau alles hineinpasste
        // (Sättigungssignal, R29s-04).
        if limited { backlog.wrappingIncrement(ordering: .relaxed) }
        #if DEBUG
        _lastDrainCount = drained
        #endif
        // Not-Aus: einmal, vor allem anderen (er gehört zur zweimal gleich gelesenen Belegung).
        var calls = 0
        if panicTag != 0, panicTag != panicServed {
            panicServed = panicTag
            for ch in 0..<16 { emit(0, AUEvent.pack(0xB0 | UInt8(ch), 123, 0)) }
            calls = 16
        }
        guard pendingCount > 0 else {
            if calls > peakEmits.load(ordering: .relaxed) { peakEmits.store(calls, ordering: .relaxed) }
            return
        }

        // 2. Fälliges in Ankunftsreihenfolge ausgeben, Rest stabil nach vorn schieben.
        //    Vollständig und in Reihenfolge (v1.20.47: die Obergrenze je Block aus v1.20.45/46
        //    ist wieder entfernt — sie beruhte auf einer unbelegten Vermutung und vertauschte
        //    Noten-/Pedalzustände, Codex R7-01…04). Gemessen wird, was tatsächlich hinausgeht.
        let drums   = drumOn.load(ordering: .acquiring)
        let span    = Double(max(frames, 1)) * ticksPerFrame
        let hostEnd = hostStart &+ UInt64(span)
        let staleTicks = UInt64(Double(Self.staleFrames) * max(ticksPerFrame, 0))
        var keep = 0
        for i in 0..<pendingCount {
            let p = pending[i]
            if p.generation != gen || p.epoch != occ { continue }          // ungültig gemacht
            if !hostValid || p.hostTime == 0 || p.hostTime < hostEnd {
                if hostValid, p.hostTime != 0, !p.isParameter, staleTicks > 0,
                   p.hostTime &+ staleTicks < hostStart, Self.isNoteOn(p.packed) {
                    staleNoteOns.wrappingIncrement(ordering: .relaxed)
                    continue
                }
                var offset = 0
                if hostValid, p.hostTime > hostStart, ticksPerFrame > 0 {
                    offset = min(max(frames, 1) - 1, Int(Double(p.hostTime - hostStart) / ticksPerFrame))
                }
                if p.isParameter {
                    guard !paramAuto.owns(address: p.address, epoch: p.epoch) else { continue }
                    calls += 1
                    emitParameter(offset, p.address, Float(bitPattern: p.packed), p.epoch, p.hostTime)
                }
                else if drums { calls += emitDrum(offset, p.packed, emit) }
                else { calls += 1; emit(offset, p.packed) }
            } else {
                pending[keep] = p
                keep += 1
            }
        }
        if calls > peakEmits.load(ordering: .relaxed) { peakEmits.store(calls, ordering: .relaxed) }
        pendingCount = keep
    }

    @inline(__always)
    static func isNoteOn(_ packed: UInt32) -> Bool {
        UInt8(truncatingIfNeeded: packed) & 0xF0 == 0x90 && (packed >> 16) & 0x7F != 0
    }

    /// Drum-Gruppen (v1.18.28): Note-Off an One-Shot-Tasten entfällt; ein Note-On in einer
    /// Sperrgruppe beendet vorher alle Tasten der Gruppe (auch die eigene) im selben Offset.
    /// Höchstens 128 Lesezugriffe, keine Allokation.
    @inline(__always) @discardableResult
    private func emitDrum(_ offset: Int, _ packed: UInt32, _ emit: (Int, UInt32) -> Void) -> Int {
        var n = 0
        let status = UInt8(truncatingIfNeeded: packed), kind = status & 0xF0
        let key = Int((packed >> 8) & 0x7F), vel = UInt8(truncatingIfNeeded: packed >> 16)
        let entry = drumEntry(key)
        if kind == 0x80 || (kind == 0x90 && vel == 0) {
            if entry & DrumMap.oneShotBit != 0 { return 0 }
        } else if kind == 0x90, entry & 0x7F != 0 {
            let group = entry & 0x7F, off = 0x80 | (status & 0x0F)
            for k in 0..<128 where drumEntry(k) & 0x7F == group {
                emit(offset, AUEvent.pack(off, UInt8(k), 0)); n += 1
            }
        }
        emit(offset, packed)
        return n + 1
    }

    /// Entnimmt einem Ring, solange die Warteliste Platz hat. true = durch volle
    /// Warteliste begrenzt (Rest bleibt im Ring).
    @inline(__always)
    private func drain(_ ring: AUEventRing, gen: inout UInt32, occ: inout UInt32,
                       drained: inout Int, coalesce: Bool = false, bound: UInt32? = nil) -> Bool {
        var e = AUEvent.empty
        // Zwei Grenzen: Platz in der Warteliste und Gesamtzahl der Entnahmen je Block —
        // auch verworfene (veraltete) Ereignisse zählen, sonst wäre die Arbeit unbegrenzt.
        while pendingCount < pendingCapacity, drained < pendingCapacity {
            if let bound {
                // Gebundener Empfänger (R29w-02): ein Ereignis einer neueren Belegung bleibt im
                // Ring — es gehört dem Empfänger dieser Belegung.
                guard ring.peek(into: &e) else { return false }
                if counterIsNewer(e.epoch, than: bound) { return false }
            }
            guard ring.pop(into: &e) else { return false }
            drained += 1
            if counterIsNewer(e.generation, than: gen) { gen = e.generation }
            if counterIsNewer(e.epoch, than: occ) { occ = e.epoch }
            guard e.generation == gen, e.epoch == occ else { continue }    // veraltet
            // Fortlaufende Spielhilfen vom Keyboard (Tonhöhenrad, Druck, Regler) wie Logic
            // ausdünnen (v1.20.45): ein noch nicht ausgegebener Wert derselben Art wird ersetzt
            // statt einen weiteren anzuhängen. Noten bleiben vollständig und in Reihenfolge.
            if coalesce, let j = coalescibleSlot(for: e) { pending[j].packed = e.packed; coalesced.wrappingIncrement(ordering: .relaxed); continue }
            pending[pendingCount] = e
            pendingCount += 1
        }
        return true
    }

    /// Ausdünnbare Spielhilfe (v1.20.46, Codex R6-02): Tonhöhenrad, Kanaldruck, Tastendruck,
    /// Modulationsrad (1), Blaswandler (2), Expression (11). Andere Regler (Bank, RPN/NRPN,
    /// Data Entry, Pedale) tragen Zustand und bleiben vollständig.
    @inline(__always)
    static func isContinuous(_ packed: UInt32) -> Bool {
        let kind = UInt8(truncatingIfNeeded: packed) & 0xF0
        if kind == 0xE0 || kind == 0xD0 || kind == 0xA0 { return true }
        guard kind == 0xB0 else { return false }
        let d1 = (packed >> 8) & 0x7F
        return d1 == 1 || d1 == 2 || d1 == 11
    }

    /// Wartender Live-Eintrag derselben Spielhilfe (gleicher Status samt Kanal, gleicher
    /// Regler/gleiche Taste). Gesucht wird nur rückwärts über andere Live-Spielhilfen; jedes
    /// andere Ereignis (Note, Zustandsregler, Main/Tick, Parameter) ist eine Barriere.
    @inline(__always)
    private func coalescibleSlot(for e: AUEvent) -> Int? {
        guard e.isLive, !e.isParameter, Self.isContinuous(e.packed) else { return nil }
        let status = UInt8(truncatingIfNeeded: e.packed)
        let keyed = status & 0xF0 == 0xA0 || status & 0xF0 == 0xB0
        let key = (e.packed >> 8) & 0x7F
        var i = pendingCount - 1
        let stop = max(0, pendingCount - 32)
        while i >= stop {
            let p = pending[i]
            guard p.isLive, !p.isParameter, Self.isContinuous(p.packed),
                  p.generation == e.generation, p.epoch == e.epoch else { return nil }
            if UInt8(truncatingIfNeeded: p.packed) == status, !keyed || (p.packed >> 8) & 0x7F == key { return i }
            i -= 1
        }
        return nil
    }

    // MARK: SysEx (v1.20.75, Klangkatalog)
    //
    // Ein Paket aus einer oder mehreren vollständigen F0 … F7-Nachrichten (ein Klang). Main legt
    // einen eigenen, danach unveränderlichen Puffer ab und bietet seine Adresse an; der
    // Render-Durchlauf nimmt das Angebot (Austausch gegen 0), stellt jede Nachricht einmal mit
    // Offset 0 zu und meldet die Adresse zurück (unterstes Bit: verworfen). Nur Main gibt frei,
    // und nur einen zurückgemeldeten oder nie genommenen Puffer. Ein Paket zur Zeit.
    // Kopf des Puffers: Länge (Int32), Belegung (UInt32), Generation (UInt32), dann die Bytes.

    /// Arbeitsgrenze je Block (v1.20.143, R29z-02): ein Paket wird in einem Block vollständig
    /// zugestellt, also höchstens so viele Bytes und Nachrichten (Scheduler-Aufrufe). Der Katalog
    /// braucht höchstens 88 Nachrichten und 13,7 KB je Klang (gemessen an 9079 Klängen).
    static let maxSysExBytes = 32 * 1024
    static let maxSysExMessages = 128
    private static let sysExHeader = 16
    private let sysExOffer = ManagedAtomic<UInt>(0)
    private let sysExDone  = ManagedAtomic<UInt>(0)
    /// Main: der abgelegte Puffer, bis er zurückgemeldet ist, mit Auftragsnummer und Belegung.
    private var sysExOwned: UnsafeMutableRawPointer?
    private var sysExOwnedTicket: UInt64 = 0
    private var sysExOwnedOccupancy: UInt32 = 0
    /// Main (v1.20.141, R29x-01): höchstens ein vorgemerktes Paket, solange das abgelegte aussteht;
    /// Ausgänge erledigter Aufträge bis zur Abfrage durch ihren Auftraggeber.
    private var sysExQueued: (ticket: UInt64, bytes: [UInt8], occupancy: UInt32, generation: UInt32)?
    /// Höchstzahl offener Aufträge samt noch nicht abgefragter Ausgänge (R29y-04): jeder angenommene
    /// Auftrag hat seinen Ergebnisplatz sicher; ist keiner frei, wird nicht angenommen.
    static let maxSysExTickets = 16
    private var sysExResults: [UInt64: SysExState] = [:]
    private var sysExNextTicket: UInt64 = 0

    enum SysExState: Equatable { case idle, pending, delivered, dropped }

    /// Main: legt ein Paket für die aktuelle Belegung ab und liefert seine Auftragsnummer (v1.20.141,
    /// R29x-01). Steht noch ein Paket aus, wird das neue vorgemerkt — ein Paket einer abgelösten
    /// Belegung wird dafür zurückgezogen. nil: schon eins vorgemerkt, kein Instrument aktiv oder die
    /// Bytes sind keine vollständigen F0 … F7-Nachrichten. Status und Rückzug nur mit der Nummer.
    func offerSysEx(_ bytes: [UInt8]) -> UInt64? {
        pumpSysEx()
        let open = (sysExOwned != nil ? 1 : 0) + (sysExQueued != nil ? 1 : 0) + sysExResults.count
        guard sysExQueued == nil, open < Self.maxSysExTickets, isActive, Self.isSysExPacket(bytes) else { return nil }
        sysExNextTicket &+= 1
        let ticket = sysExNextTicket
        let occ = occupancy.load(ordering: .acquiring), gen = loadGeneration()
        if sysExOwned == nil { placeSysEx(bytes, ticket: ticket, occupancy: occ, generation: gen) }
        else { sysExQueued = (ticket, bytes, occ, gen) }
        return ticket
    }

    /// Belegung und Generation der Annahme (R29y-01): ein vorgemerktes Paket gilt nach demselben
    /// Vertrag wie ein abgelegtes — eine Entwertung seit der Annahme lässt es fallen.
    private func placeSysEx(_ bytes: [UInt8], ticket: UInt64, occupancy occ: UInt32, generation gen: UInt32) {
        let p = UnsafeMutableRawPointer.allocate(byteCount: Self.sysExHeader + bytes.count, alignment: 8)
        p.storeBytes(of: Int32(bytes.count), as: Int32.self)
        p.storeBytes(of: occ, toByteOffset: 4, as: UInt32.self)
        p.storeBytes(of: gen, toByteOffset: 8, as: UInt32.self)
        bytes.withUnsafeBytes { (p + Self.sysExHeader).copyMemory(from: $0.baseAddress!, byteCount: bytes.count) }
        sysExOwned = p; sysExOwnedTicket = ticket; sysExOwnedOccupancy = occ
        #if DEBUG
        _sysExPublished += 1
        #endif
        sysExDone.store(0, ordering: .relaxed)
        sysExOffer.store(UInt(bitPattern: p), ordering: .releasing)
    }

    private func settleSysEx(_ result: SysExState) {
        sysExOwned?.deallocate(); sysExOwned = nil
        sysExDone.store(0, ordering: .relaxed)
        sysExResults[sysExOwnedTicket] = result        // Platz bei der Annahme reserviert
    }

    /// Main: erledigtes Paket abholen, ein noch nicht genommenes Paket einer abgelösten Belegung
    /// zurückziehen, dann ein vorgemerktes ablegen (oder verwerfen, wenn seine Belegung vorbei ist).
    private func pumpSysEx() {
        if let p = sysExOwned {
            let d = sysExDone.load(ordering: .acquiring)
            if d & ~UInt(1) == UInt(bitPattern: p) {
                settleSysEx(d & 1 == 0 ? .delivered : .dropped)
            } else if sysExOwnedOccupancy != occupancy.load(ordering: .acquiring),
                      sysExOffer.compareExchange(expected: UInt(bitPattern: p), desired: 0,
                                                 ordering: .acquiringAndReleasing).exchanged {
                settleSysEx(.dropped)
            }
        }
        // Vormerkung unabhängig vom abgelegten Paket prüfen (R29y-01/02): abgelöste Belegung oder
        // Entwertung seit der Annahme → verworfen, der Platz wird frei.
        if let next = sysExQueued,
           next.occupancy != occupancy.load(ordering: .acquiring) || next.generation != loadGeneration() || !isActive {
            sysExQueued = nil
            sysExResults[next.ticket] = .dropped
        }
        guard sysExOwned == nil, let next = sysExQueued else { return }
        sysExQueued = nil
        placeSysEx(next.bytes, ticket: next.ticket, occupancy: next.occupancy, generation: next.generation)
    }

    /// Main: Stand des Auftrags `ticket`; ein Ausgang wird einmal gemeldet, danach `.idle`.
    func sysExState(_ ticket: UInt64) -> SysExState {
        pumpSysEx()
        if sysExOwned != nil, sysExOwnedTicket == ticket { return .pending }
        if sysExQueued?.ticket == ticket { return .pending }
        return sysExResults.removeValue(forKey: ticket) ?? .idle
    }

    /// Main: Auftrag `ticket` zurückziehen (Instrument weg, Wartezeit um). Andere Aufträge bleiben
    /// unberührt. `.dropped`: zurückgezogen; `.pending`: der Render-Durchlauf hat ihn gerade
    /// (später erneut fragen); sonst der Ausgang, der inzwischen feststand.
    @discardableResult
    func withdrawSysEx(_ ticket: UInt64) -> SysExState {
        // Eigene Vormerkung zuerst entfernen (v1.20.143, R29z-01) — sonst könnte der Abgleich sie
        // gerade jetzt dem Render-Durchlauf veröffentlichen.
        if sysExQueued?.ticket == ticket { sysExQueued = nil; return .dropped }
        pumpSysEx()
        if let p = sysExOwned, sysExOwnedTicket == ticket {
            if sysExOffer.compareExchange(expected: UInt(bitPattern: p), desired: 0, ordering: .acquiringAndReleasing).exchanged {
                settleSysEx(.dropped)
                pumpSysEx()
                _ = sysExResults.removeValue(forKey: ticket)
                return .dropped
            }
            return .pending
        }
        return sysExResults.removeValue(forKey: ticket) ?? .idle
    }

    /// Vollständige SysEx-Nachrichten hintereinander: jede beginnt mit F0, endet mit F7, dazwischen
    /// nur Datenbytes (< 0x80). Höchstens `maxSysExBytes` Bytes und `maxSysExMessages` Nachrichten.
    static func isSysExPacket(_ b: [UInt8]) -> Bool {
        guard !b.isEmpty, b.count <= maxSysExBytes, b.first == 0xF0, b.last == 0xF7 else { return false }
        var inside = false, messages = 0
        for x in b {
            switch x {
            case 0xF0: if inside { return false }; inside = true
            case 0xF7:
                if !inside { return false }; inside = false
                messages += 1
                if messages > maxSysExMessages { return false }
            default: if x >= 0x80 || !inside { return false }
            }
        }
        return !inside
    }

    /// Audio-Thread (Render-Observer, vor `render`): stellt ein angebotenes Paket zu. `send`
    /// bekommt jede Nachricht (Zeiger, Länge). Kein Heap, kein Lock; Arbeit ≤ Paketlänge.
    @inline(__always)
    func deliverSysEx(bound: UInt32? = nil, _ send: (UnsafePointer<UInt8>, Int) -> Void) {
        // Gebundener Empfänger (R29w-03): fremde Belegung → nichts entnehmen.
        if let bound, occupancy.load(ordering: .acquiring) != bound { return }
        #if DEBUG
        _afterSysExBoundCheck?()
        #endif
        let a = sysExOffer.exchange(0, ordering: .acquiring)
        guard a != 0, let p = UnsafeMutableRawPointer(bitPattern: a) else { return }
        #if DEBUG
        _afterSysExTaken?()
        #endif
        let n = Int(p.load(as: Int32.self))
        let target = p.load(fromByteOffset: 4, as: UInt32.self)
        if let bound, counterIsNewer(target, than: bound) {
            // Paket einer neueren Belegung: zurücklegen, nicht quittieren. Main bietet nicht neu an,
            // solange es das Paket besitzt; ein Rückzug wartet auf `.pending` und versucht es erneut.
            if sysExOffer.compareExchange(expected: 0, desired: a, ordering: .releasing).exchanged { return }
        }
        let ok = active.load(ordering: .acquiring)
            && (bound.map { target == $0 } ?? true)
            && target == occupancy.load(ordering: .acquiring)
            && p.load(fromByteOffset: 8, as: UInt32.self) == loadGeneration()
        if ok {
            let bytes = UnsafePointer((p + Self.sysExHeader).assumingMemoryBound(to: UInt8.self))
            var start = 0
            for i in 0..<n where bytes[i] == 0xF7 {
                send(bytes + start, i + 1 - start)
                start = i + 1
            }
        }
        sysExDone.store(a | (ok ? 0 : 1), ordering: .releasing)
    }

    #if DEBUG
    /// Nur für Tests, nur wenn kein Render läuft.
    var _pendingCount: Int { pendingCount }
    var _rejectedCount: Int { rejected.load(ordering: .relaxed) }
    var _backlogCount:  Int { backlog.load(ordering: .relaxed) }
    /// Zahl der im letzten `render` entnommenen Ereignisse.
    private(set) var _lastDrainCount = 0
    /// Test: Unterbrechung des Live-Produzenten nach dem Lesen der Generation (R10-01).
    var _afterLiveGenerationLoaded: (() -> Void)?
    /// Testhaken: läuft im `render` direkt nach dem Lesen der Zähler (Interleaving-Tests).
    var _afterCountersLoaded: (() -> Void)?
    /// Tests (R29r-02): nach dem zweiten Leeren, vor dem abschließenden Zählerstand.
    var _afterSecondDrain: (() -> Void)?
    /// Tests (R29x-02): direkt nach dem Eintritt des Konsumenten.
    var _afterConsumerEntered: (() -> Void)?
    /// Tests (R29x-03): Konsumentenrolle übernehmen — Render-Durchläufe kehren dann sofort zurück —
    /// und die Ringe selbst leeren.
    func _holdConsumer() -> Bool { consuming.compareExchange(expected: false, desired: true, ordering: .acquiring).exchanged }
    func _releaseConsumer() { consuming.store(false, ordering: .releasing) }
    func _popAllForTest() -> [AUEvent] {
        var out: [AUEvent] = [], e = AUEvent.empty
        for r in [mainRing, liveRing, tickRing] { while r.pop(into: &e) { out.append(e) } }
        return out
    }
    /// Tests (R29w-03): nach der Bindungsprüfung des SysEx-Abrufs.
    var _afterSysExBoundCheck: (() -> Void)?
    /// Tests (R29y-03): nach dem Abholen des Angebots.
    var _afterSysExTaken: (() -> Void)?
    /// Tests (R30-01): Zahl der Veröffentlichungen an den Render-Durchlauf.
    private(set) var _sysExPublished = 0

    /// Tests (R29u-01/02): vor bzw. nach dem Lesen des Not-Aus-Auftrags.
    var _beforePanicRead: (() -> Void)?
    var _afterPanicRead: (() -> Void)?
    #endif
}
