import Foundation
import CoreMIDI
import Atomics

// MARK: - TickKernel (v1.16.0, Codex M6)
//
// Besitzer des Tick-Pfads: Tick-Zutritt, Tick-eigener Zustand (Runtime-Slots, PRNG,
// Aktivierung, Puls, Sitzung/Plan-Linie, Verspätung), die Rückkanal-Atomics an Main und die
// Tick-Funktionen (`clockTick` INT, `tick` EXT, `advanceSteps`). Vorher Teil von
// `SequencerEngine`; Verhalten unverändert.
//
// Eigentum: alles mit `rt`-Präfix und der PRNG gehört dem Inhaber des Tick-Zutritts
// (`enterTick`/`exitTick`). Main liest nur die Atomics; den Transport besitzt der gepackte
// Wert `transport` (v1.20.0, `TransportCore`), dazu `midiStartPending`. Die Abhängigkeiten sind
// unveränderliche Referenzen, in `init` (Main) übergeben; `displaySignal` setzt Main einmal,
// bevor der erste Tick laufen kann. Keine Allokation, kein Lock nach init.

/// Feste Rack-Blöcke für den Tick-Pfad. Die Zeiger gelten, solange `owner` lebt; der Kern
/// hält ihn deshalb stark (kein Zugriff über ihn).
struct TickOutputs {
    let queues: UnsafeMutablePointer<Unmanaged<AUEventQueue>>
    /// Warteschlangen der Effekte (v1.17.1), erreicht über `ParameterTarget.queue`.
    let effectQueues: UnsafeMutablePointer<Unmanaged<AUEventQueue>>
    let loopCores: UnsafeMutablePointer<Unmanaged<AudioLoopCore>>
    /// Freeze-Kerne je Kanal-Slot (v1.20.113): Schleifenbeginn eingefrorener Kanäle.
    let freezeCores: UnsafeMutablePointer<Unmanaged<FreezeCore>>
    let barClock: BarClock
    /// Host-Takt der Plug-ins (v1.17.2): Anker je Puls.
    let hostSync: HostSync
    /// Stützpunkte der Automation je Slot (v1.20.240).
    let automationRings: UnsafeMutablePointer<Unmanaged<AutomationRing>>
    let owner: AnyObject
}

final class TickKernel {
    /// Größe des Runtime-Slot-Blocks.
    static let runtimeSlotCount = 256
    private let publisher: SnapshotPublisher
    private let noteOut: NoteOutput
    /// Echtzeit-Zugang zum Rack: Warteschlangen, Loop-Kerne, Taktanker — sonst nichts.
    private let out: TickOutputs
    private let midi: MIDIManager
    private let displayBuffer: DisplayEventBuffer
    private let engineEventBuffer: EngineEventBuffer
    /// Weckruf des Display-Drains (Main legt ihn in init an).
    var displaySignal: DispatchSourceUserDataOr?

    init(publisher: SnapshotPublisher, noteOut: NoteOutput, outputs: TickOutputs, midi: MIDIManager,
         displayBuffer: DisplayEventBuffer, engineEventBuffer: EngineEventBuffer) {
        self.publisher = publisher
        self.noteOut = noteOut
        self.out = outputs
        self.midi = midi
        self.displayBuffer = displayBuffer
        self.engineEventBuffer = engineEventBuffer
        outputs.barClock.attachTransport(transport, edge: extStopEdge)
        // Automationseingänge der Plug-ins erkennen das Sitzungsende selbst (R26-04).
        for i in 0..<InstrumentRack.maxChannels {
            outputs.queues[i]._withUnsafeGuaranteedRef { $0.paramAuto.attachTransport(transport, end: sessionEndEdge) }
        }
        for i in 0..<InstrumentRack.effectQueueCount {
            outputs.effectQueues[i]._withUnsafeGuaranteedRef { $0.paramAuto.attachTransport(transport, end: sessionEndEdge) }
        }
    }

    deinit {
        rtAutoRevs.deallocate()
        rtParamLast.deallocate(); rtParamValid.deallocate(); rtParamRev.deallocate(); rtParamGen.deallocate()
        rtParamEpoch.deallocate(); rtParamLost.deallocate(); rtParamRetry.deallocate()
        rtParamRetryHost.deallocate(); rtParamRetrySession.deallocate()
        rtParamRetryPass.deallocate(); rtParamRetryEpoch.deallocate(); rtParamRetryGen.deallocate()
        rtCCLast.deallocate(); rtCCBind.deallocate(); rtCCGen.deallocate(); rtCCBudget.deallocate()
        rtRuntimes.deinitialize(count: Self.runtimeSlotCount); rtRuntimes.deallocate()
        rtFreezeSrc.deinitialize(count: InstrumentRack.maxChannels); rtFreezeSrc.deallocate()
        rtFreezeOut.deinitialize(count: InstrumentRack.maxChannels); rtFreezeOut.deallocate()
    }

    // MARK: Transport-Spiegel (Main schreibt, Tick liest — RT-1, Arch-Slice-16b)

    /// Exklusiver Tick-Zutritt (RT-3a, seit v1.12.19 als CAS — siehe `enterTick()`):
    /// true, solange ein Tick läuft — vom Zutritt bis nach dem letzten MIDI-Send dieses
    /// Ticks, gleich ob er vom internen Clock-Thread oder vom MIDI-Read-Thread kommt.
    /// stop() wartet auf false, bevor es Snapshot-Box oder Notenbuch anfasst.
    let activeTick       = ManagedAtomic<Bool>(false)
    /// Transportbesitz (v1.20.0, `TransportCore`/`TransportWord`): Phase, Quelle, Folgestart,
    /// Aktivierung, Sitzung in einem Wert. Jeder Transportbefehl ist ein CAS darauf (MIDI-Thread
    /// und Main); der Tick-Zutritt liest ihn nach `activeTick` (Dekker-Partner, seq_cst).
    let transport        = ManagedAtomic<UInt64>(TransportWord().packed)
    @inline(__always) func word() -> TransportWord {
        TransportWord(packed: transport.load(ordering: .sequentiallyConsistent))
    }
    /// Größte Zahl verlorener CAS eines einzelnen Befehls (Diagnose, Codex TP5-04).
    let maxTransportRetries = ManagedAtomic<Int>(0)
    /// Laden → entscheiden → CAS; bei Verlust mit dem gelesenen Wert neu entscheiden. nil aus
    /// `decide` = keine Wirkung (linearisiert am Laden). Liefert (vorher, nachher) des eigenen
    /// erfolgreichen Übergangs. RT-sicher: keine Allokation, kein Warten auf eine Phase.
    @inline(__always)
    func transition(_ decide: (TransportWord) -> TransportWord?) -> (TransportWord, TransportWord)? {
        var raw = transport.load(ordering: .sequentiallyConsistent)
        var retries = 0
        while true {
            let w = TransportWord(packed: raw)
            guard let n = decide(w) else { noteRetries(retries); return nil }
            let r = transport.compareExchange(expected: raw, desired: n.packed, ordering: .sequentiallyConsistent)
            if r.exchanged { noteRetries(retries); return (w, n) }
            raw = r.original; retries += 1
        }
    }
    /// Atomares Maximum (Codex TI-03): der Wert sinkt nie; die Schleife läuft nur, solange ein
    /// anderer gleichzeitig einen kleineren Wert gesetzt hat.
    @inline(__always) private func noteRetries(_ n: Int) {
        var cur = maxTransportRetries.load(ordering: .relaxed)
        while n > cur {
            let r = maxTransportRetries.compareExchange(expected: cur, desired: n, ordering: .relaxed)
            if r.exchanged { return }
            cur = r.original
        }
    }
    #if DEBUG
    func _noteRetries(_ n: Int) { noteRetries(n) }
    /// Tests (Z2a-2d): Abschnitts- und musikalische Aktivierung (nur bei ruhendem Tick lesen).
    var _activations: (section: Int, music: Int) { (rtActivation, rtMusicActivation) }
    #endif
    /// 0xFA mit dem ersten 0xF8 senden (Arch-Slice-16b): Main setzt, `clockTick` konsumiert.
    let midiStartPending = ManagedAtomic<Bool>(false)

    // MARK: Tick-eigener Zustand

    /// Fester Block von `runtimeSlotCount` TrackRuntimes (v1.12.19). Main vergibt nur Slot +
    /// Epoche im Snapshot; nur der Tick liest/schreibt den Block.
    let rtRuntimes: UnsafeMutablePointer<TrackRuntime> = {
        let p = UnsafeMutablePointer<TrackRuntime>.allocate(capacity: TickKernel.runtimeSlotCount)
        p.initialize(repeating: TrackRuntime(), count: TickKernel.runtimeSlotCount)
        return p
    }()
    /// Ursprung der Quellspuren je Kanal in diesem Tick (v1.20.209): fest angelegt, nur der Tick schreibt und liest.
    struct FreezeSource { var serial: UInt64 = 0; var origin = 0; var mixed = false }
    let rtFreezeSrc: UnsafeMutablePointer<FreezeSource> = {
        let p = UnsafeMutablePointer<FreezeSource>.allocate(capacity: InstrumentRack.maxChannels)
        p.initialize(repeating: FreezeSource(), count: InstrumentRack.maxChannels)
        return p
    }()
    var rtTickSerial: UInt64 = 0
    /// Zuletzt gespielte Freeze-Spur je Route (R9zg-02): fehlt sie im nächsten Tick (Pattern ohne Take), wird die
    /// hörbare Stimme dort geschnitten — sonst klänge der Rest der Schleife ins Folgepattern.
    /// `pendingCut`: Schnitt der vorigen Stimme vom Ring abgelehnt (R9zi-02) — wird nachgeliefert, solange auf der
    /// Route keine neue Stimme beginnt.
    struct FreezeOut {
        var serial: UInt64 = 0; var epoch: UInt32 = 0; var slot = -1; var slotEpoch: UInt32 = 0; var audible = false
        var pendingCut = false; var pendingEpoch: UInt32 = 0
    }
    let rtFreezeOut: UnsafeMutablePointer<FreezeOut> = {
        let p = UnsafeMutablePointer<FreezeOut>.allocate(capacity: InstrumentRack.maxChannels)
        p.initialize(repeating: FreezeOut(), count: InstrumentRack.maxChannels)
        return p
    }()
    /// Kanäle, deren Quellspuren in verschiedener Lage laufen (ein Bit je Route): Main taut sie auf.
    let freezeMixed = ManagedAtomic<UInt64>(0)
    /// Belegung der Route zur Meldung (R9zg-04): Main taut nur auf, wenn sie noch dieselbe ist.
    let freezeMixedEpoch: [ManagedAtomic<UInt32>] = (0..<InstrumentRack.maxChannels).map { _ in ManagedAtomic<UInt32>(0) }
    /// RT-4b: alloc-freier PRNG (Random-Direction, Probability-Gate). Seed einmalig auf Main.
    var rtRandom = RTRandom(seed: UInt64.random(in: .min ... .max))
    /// Aktivierung, die der Tick gerade spielt.
    private var rtActiveSerial = 0
    /// Pulse seit Sitzungsbeginn (erster Tick = 0).
    private var rtPulse = 0
    /// Musikalischer Abschnitt (v1.18.23, Konzept Taktart und Zeit 4.1, Codex KT-01): Taktart,
    /// Ursprung (Puls, absoluter Takt) und Aktivierung des laufenden Patterns. Taktgrenzen
    /// liegen bei `rtOrigin + k · rtPulsesPerBar`, Takt = `rtBar0 + k` — nie `pulse % ppb` ab
    /// Sitzungsbeginn. Nur der Tick schreibt; HostSync und Taktanker bekommen ihn je Puls.
    private var rtMeter = TimeSignature.common
    private var rtPulsesPerBar = 96
    private var rtOrigin = 0
    /// Ursprung der Zyklen im Abschnitt (v1.20.164): Puls, auf dem der Abschnitt am Szenenanfang
    /// begonnen hätte. Gleich `rtOrigin`, außer beim Einstieg mitten in eine Szene (Startposition,
    /// Cycle, Positionieren): dann liegt er um den Einstieg davor. Takte zählen weiter ab `rtOrigin`.
    private var rtPhaseOrigin = 0
    /// Zähler der Abschnittsaktivierungen für Fensterspuren (L3a): steigt bei jeder Sitzung und jedem vollzogenen Wechsel.
    private var rtWindowSeq: UInt32 = 0
    /// Verspätung des zuletzt vollzogenen geplanten Wechsels gegenüber seinem Plan-Puls (v1.20.171,
    /// Codex R5-02): spätere Schritte und das Songende desselben Plans rücken um sie nach. Null,
    /// sobald Main nachgezogen hat (dessen Plan rechnet ab dem tatsächlichen Wechsel).
    private var rtPlanDelay = 0
    /// Song-Puls an `rtPhaseOrigin` (Szenenanfang des laufenden Abschnitts, v1.20.167); −1 = kein Song.
    private var rtSongBase = -1
    private var rtSongEntryEpoch: UInt32 = 0
    /// Lineare Aufnahme (Etappe 5b): zuletzt gespielter Song-Puls und Abschnittsnummer eines ununterbrochenen Laufs
    /// (Sprung, Cycle, Schleife beginnen einen neuen).
    private var rtLinearLast = -2
    private var rtLinearSegment: UInt32 = 0
    private var rtSongPulses = 0

    /// Gefaltete Songlage eines Pulses ab `rtSongBase` (nur bei `rtSongBase >= 0` sinnvoll). Tick-Zutritt.
    @inline(__always) private func foldedSongPulse(_ pulse: Int) -> Int {
        var sp = rtSongBase &+ (pulse &- rtPhaseOrigin)
        if rtSongPulses > 0 { sp %= rtSongPulses }
        return sp
    }
    private var rtBar0 = 0
    private var rtActivation = 0
    /// Musikalische Aktivierung (Z2a-2d): zählt nur echte Eintritte (Start, Wechsel, Sprung), nicht technische Grenzen;
    /// die Aufnahme trennt ihre Läufe daran. `rtActivation` zählt jeden Abschnitt (HostSync).
    private var rtMusicActivation = 0
    private var rtPattern = -1
    /// Sitzung und Plan-Linie, unter denen der Tick gerade spielt.
    private var rtSession: UInt32 = 0
    /// Automation (v1.20.240): Lauf mit Lage, letzte Lage, Sitzung und Kurvenrevision der zuletzt gelieferten Punkte.
    private var rtAutoRunning = false
    private var rtAutoLast = -2
    private var rtAutoSession: UInt32 = 0
    /// Kurvenrevision je Slot (R19-08), beim Anlegen belegt.
    private let rtAutoRevs: UnsafeMutablePointer<UInt32> = {
        let p = UnsafeMutablePointer<UInt32>.allocate(capacity: InstrumentRack.automationLaneCount * InstrumentRack.maxChannels)
        p.initialize(repeating: .max, count: InstrumentRack.automationLaneCount * InstrumentRack.maxChannels); return p
    }()
    /// Sprung in diesem Puls (aus dem Plan, auch auf den ohnehin nächsten Puls).
    private var rtAutoJump = false
    /// Plug-in-Parameter (v1.20.251): je Plug-in-Warteschlange (Instrumente, dann Effekte) und Platz der zuletzt
    /// angenommene Wert, seine Gültigkeit, Adresse und Kurvenrevision.
    static let paramUnits = InstrumentRack.maxChannels + InstrumentRack.effectQueueCount
    private let rtParamLast: UnsafeMutablePointer<Float> = {
        let n = TickKernel.paramUnits * ParamAutomationInput.targets
        let p = UnsafeMutablePointer<Float>.allocate(capacity: n); p.initialize(repeating: 0, count: n); return p
    }()
    private let rtParamValid: UnsafeMutablePointer<Bool> = {
        let n = TickKernel.paramUnits * ParamAutomationInput.targets
        let p = UnsafeMutablePointer<Bool>.allocate(capacity: n); p.initialize(repeating: false, count: n); return p
    }()
    private let rtParamRev: UnsafeMutablePointer<UInt32> = {
        let n = TickKernel.paramUnits * ParamAutomationInput.targets
        let p = UnsafeMutablePointer<UInt32>.allocate(capacity: n); p.initialize(repeating: .max, count: n); return p
    }()
    private let rtParamGen: UnsafeMutablePointer<UInt32> = {
        let n = TickKernel.paramUnits * ParamAutomationInput.targets
        let p = UnsafeMutablePointer<UInt32>.allocate(capacity: n); p.initialize(repeating: 0, count: n); return p
    }()
    private let rtParamEpoch: UnsafeMutablePointer<UInt32> = {
        let n = TickKernel.paramUnits * ParamAutomationInput.targets
        let p = UnsafeMutablePointer<UInt32>.allocate(capacity: n); p.initialize(repeating: 0, count: n); return p
    }()
    private let rtParamLost: UnsafeMutablePointer<UInt32> = {
        let n = TickKernel.paramUnits * ParamAutomationInput.targets
        let p = UnsafeMutablePointer<UInt32>.allocate(capacity: n); p.initialize(repeating: 0, count: n); return p
    }()
    private let rtParamRetry: UnsafeMutablePointer<Bool> = {
        let n = TickKernel.paramUnits * ParamAutomationInput.targets
        let p = UnsafeMutablePointer<Bool>.allocate(capacity: n); p.initialize(repeating: false, count: n); return p
    }()
    private var rtParamRetries = 0
    /// Read-Durchgang (R28-03): neu bei jedem Beginn eines Song-Laufs, auch in derselben Sitzung.
    private var rtAutoPass: UInt32 = 0
    private let rtParamRetryPass: UnsafeMutablePointer<UInt32> = {
        let n = TickKernel.paramUnits * ParamAutomationInput.targets
        let p = UnsafeMutablePointer<UInt32>.allocate(capacity: n); p.initialize(repeating: 0, count: n); return p
    }()
    private let rtParamRetryEpoch: UnsafeMutablePointer<UInt32> = {
        let n = TickKernel.paramUnits * ParamAutomationInput.targets
        let p = UnsafeMutablePointer<UInt32>.allocate(capacity: n); p.initialize(repeating: 0, count: n); return p
    }()
    private let rtParamRetryGen: UnsafeMutablePointer<UInt32> = {
        let n = TickKernel.paramUnits * ParamAutomationInput.targets
        let p = UnsafeMutablePointer<UInt32>.allocate(capacity: n); p.initialize(repeating: 0, count: n); return p
    }()
    private let rtParamRetryHost: UnsafeMutablePointer<UInt64> = {
        let n = TickKernel.paramUnits * ParamAutomationInput.targets
        let p = UnsafeMutablePointer<UInt64>.allocate(capacity: n); p.initialize(repeating: 0, count: n); return p
    }()
    private let rtParamRetrySession: UnsafeMutablePointer<UInt32> = {
        let n = TickKernel.paramUnits * ParamAutomationInput.targets
        let p = UnsafeMutablePointer<UInt32>.allocate(capacity: n); p.initialize(repeating: 0, count: n); return p
    }()
    /// MIDI-CC-Kurven (Plan B3, v1.20.386): je Platz zuletzt angenommener Wert (−1 = keiner, nächster gültiger Wert geht
    /// hinaus) und Bindung, fest belegt.
    private let rtCCLast: UnsafeMutablePointer<Int16> = {
        let p = UnsafeMutablePointer<Int16>.allocate(capacity: CCAutomationSnapshot.maxEntries)
        p.initialize(repeating: -1, count: CCAutomationSnapshot.maxEntries); return p
    }()
    private let rtCCBind: UnsafeMutablePointer<UInt32> = {
        let p = UnsafeMutablePointer<UInt32>.allocate(capacity: CCAutomationSnapshot.maxEntries)
        p.initialize(repeating: 0, count: CCAutomationSnapshot.maxEntries); return p
    }()
    private let rtCCGen: UnsafeMutablePointer<UInt32> = {
        let p = UnsafeMutablePointer<UInt32>.allocate(capacity: CCAutomationSnapshot.maxEntries)
        p.initialize(repeating: 0, count: CCAutomationSnapshot.maxEntries); return p
    }()
    /// Sendungen je Instrument in diesem Puls und Startversatz der Reihe (Codex 107-2).
    private let rtCCBudget: UnsafeMutablePointer<Int> = {
        let p = UnsafeMutablePointer<Int>.allocate(capacity: InstrumentRack.maxChannels)
        p.initialize(repeating: 0, count: InstrumentRack.maxChannels); return p
    }()
    private var rtCCRotate: UInt32 = 0
    /// Abgewiesene CC-Sendungen (Diagnose; der Wert wird im nächsten Puls erneut versucht).
    let ccRejected = ManagedAtomic<Int>(0)
    /// Quelle beim letzten Parameterpuls (Wechsel INT/EXT in derselben Sitzung = Schnitt, R26-06).
    private var rtParamExtLast = false
    /// Quelle des laufenden Ticks (EXT: Parameterautomation nur im Pulsraster, R26-06).
    private var rtExtSource = false
    private var rtPlanID:  UInt32 = 0
    private var rtSongEndSignaled = false
    /// Verschiebung des zuletzt verarbeiteten Ticks (`clockTick` liest sie für das 0xF8
    /// desselben Ticks).
    private var rtLastLateShift: UInt64 = 0
    /// Performance aufnehmen (v1.20.264): Meldungen an Main; `perfListen` = Sitzung, die mitgeschrieben wird (Main).
    let perfReports = PerformanceReportRing()
    /// Übergabebelege der Song-Lage für die lineare Audiospur (Etappe 8a Schritt 3, Codex 45).
    let songPulseRing = SongPulseRing()
    /// Letzter belegter Song-Puls (−2 = keiner in diesem Lauf) und Sprungzähler der Sitzung. Nur im Tick-Zutritt.
    private var rtSPLast = -2
    private var rtSPJump: UInt32 = 0
    private var rtSPForceJump = false
    /// Zeitlücke zum vorigen Beleg (R46-02): Abstand weicht um mehr als 2 Host-Ticks von dessen nominaler Pulsdauer ab
    /// (abgewiesener Tick, Neuverankerung, Verspätung). Der Leser setzt dort neu an.
    @inline(__always) static func spGap(_ host: UInt64, _ lastHost: UInt64, _ lastTicks: Double) -> Bool {
        guard lastHost > 0, lastTicks > 0 else { return false }
        return abs(Double(host) - Double(lastHost) - lastTicks) > 2
    }
    private var rtSPLastHost: UInt64 = 0
    private var rtSPLastTicks: Double = 0
    /// Diese Sitzung endet an einer nicht ausführbaren Kartenkante (R46-01); `mapFaults` zählt sie für die Diagnose.
    private var rtMapFault = false
    /// Song-Lage, an der der laufende Lauf betreten wurde (ungefaltet; −1 = unbekannt): ein Cycle-Ende gilt nur bei einem
    /// Eintritt davor (R47-01).
    private var rtRunEntryPos = -1
    let mapFaults = ManagedAtomic<Int>(0)
    /// Auftrag: Sitzung << 32 | Aufnahmekennung (R37-01); 0 = keine Mitschrift.
    let perfListen = ManagedAtomic<UInt64>(0)
    private var rtPerfKey: UInt64 = 0
    private var rtPerfStarted = false
    private var rtPerfStamp: UInt32 = 0
    private var rtPerfPattern = -1
    private var rtPerfTempo: Double = 0
    /// Tempo des zuletzt zugelassenen Pulses (Etappe 8a, Schritt 1): bestimmt den Abstand zum nächsten INT-Tick.
    /// Nur im Tick-Zutritt geschrieben und gelesen.
    private var rtTickBPM: Double = 0
    #if DEBUG
    var _rtTickBPM: Double { rtTickBPM }
    private(set) var _tempoDecisions = 0
    #endif
    /// Dauer des Intervalls, das an diesem Puls endet (Sekunden): Zeiten vor dem Puls (Overshoot, negativer Nudge)
    /// liegen im Tempo links der Kante (Codex 39 B3). 0 = noch kein Puls in dieser Sitzung.
    private var rtLeftPulseDuration: Double = 0
    /// Am Songende: das F8 des Endpulses ist gesendet, danach keines mehr in dieser Sitzung (R43-06).
    private var rtClockEnded = false
    /// Tempo des laufenden Abschnitts (Codex 43, R43-04): gilt vom Sitzungsbeginn bzw. vom vollzogenen Wechsel bis
    /// zum nächsten. Ein Neuveröffentlichen derselben Stelle (Planersatz, gehaltene Linie, fehlende alte Fassung)
    /// ändert es nicht. 0 = kein Abschnittstempo (Bundle-Tempo gilt).
    private var rtSectionTempo: Double = 0

    // MARK: Rückkanal an Main (Atomics)

    /// Letzter selbst vollzogener Wechsel (v1.15.1/v1.15.2): Bit 56–63 Sitzung, 44–55
    /// Plan-Linie, 32–43 Aktivierung (je niederwertige Bits), 0–31 Puls. Ein Atomic, damit
    /// Main Aktivierung und Puls desselben Wechsels liest. Verlustfrei; das Ring-Event ist
    /// nur der Weckruf.
    let rtSwitchStamp = ManagedAtomic<UInt64>(0)
    static func switchStamp(session: UInt32, plan: UInt32, serial: Int, pulse: Int) -> UInt64 {
        UInt64(session & 0xFF) << 56 | UInt64(plan & 0xFFF) << 44
            | UInt64(UInt32(truncatingIfNeeded: serial) & 0xFFF) << 32
            | UInt64(UInt32(truncatingIfNeeded: pulse))
    }
    /// Verspätete Ticks seit Start (Diagnose).
    let rtLateTicks        = ManagedAtomic<Int>(0)
    /// Erschöpfter Song-Horizont und Planabweichungen (Tick zählt, Main meldet).
    let rtHorizonUnderruns = ManagedAtomic<Int>(0)
    let rtPlanConflicts    = ManagedAtomic<Int>(0)
    /// Songende erreicht (`stopAtPulse`); Main hält auf `rtSongEndHost` an.
    let rtSongEnded   = ManagedAtomic<Bool>(false)
    let rtSongEndHost = ManagedAtomic<UInt64>(0)
    /// Geclampte Note/CC-Timestamps bzw. verschobene 0xF8 — kumulativ, diagnostisch.
    let clampCountNotes = ManagedAtomic<Int>(0)
    /// Gesamtbudget je Tick (R29-10): Noten aller MIDI-Spuren auf einem Puls, darüber verworfen
    /// (kumulativ gezählt, Main meldet). Hält Tickdauer und Zustellung je Puls fest begrenzt.
    static let maxMIDINotesPerTick = 1024
    let tickBudgetDropped = ManagedAtomic<Int>(0)
    /// MIDI-Aufnahme (v1.20.93): Runtime-Slot der aufnehmenden MIDI-Spur (Main schreibt, −1 =
    /// keine) und Hostzeit, zu der ihre Schleife (rechnerisch) begonnen hat — vom Tick bei jedem
    /// Puls dieser Spur aus dem geplanten Klangzeitpunkt zurückgerechnet. Main ordnet damit
    /// gespielte Noten in die Schleife ein (`MIDIRecorder`).
    /// Aufnehmende MIDI-Spur: Bindung und Abschnitt von Main, Anker vom Tick (`MIDIRecordLink`).
    let midiRecordLink = MIDIRecordLink()
    /// Laufende Nummer jedes versuchten Pulseintrags (auch verworfener): Lücken sind sichtbar.
    private var rtRecordSeq: UInt64 = 0
    /// Klangzeit je Aufnahmeschlüssel (L3b Teil 3, Codex 83-6): letzter geschriebener Wert und Versatz der aufnehmenden
    /// Spur. Einträge ohne Lage (Spur fehlt, still außerhalb ihres Bereichs) und das Ende tragen denselben Versatz, und die
    /// Klangzeit steigt streng — der Recorder deutet eine rückläufige Klangzeit sonst als Verlust.
    private var rtRecHeardKey: UInt64 = 0
    private var rtRecHeardLast: UInt64 = 0
    private var rtRecOffset: Double = 0

    /// Klangzeit eines Pulseintrags für `rec`: `offset` nil = Versatz der zuletzt gesehenen aufnehmenden Spur, zu Beginn
    /// der mit dem Schlüssel veröffentlichte (Codex 85-3: die Spur kann im ersten Abschnitt fehlen).
    private func recordHeard(_ rec: (key: UInt64, hi: UInt64, lo: UInt64, offset: Double), host: UInt64, offset: Double?) -> UInt64 {
        if rtRecHeardKey != rec.key { rtRecHeardKey = rec.key; rtRecHeardLast = 0; rtRecOffset = rec.offset }
        if let offset { rtRecOffset = offset }
        var h = HostTime.shifted(host, bySeconds: rtRecOffset)
        if h <= rtRecHeardLast { h = rtRecHeardLast &+ 1 }
        rtRecHeardLast = h
        return h
    }
    let clampCountClock = ManagedAtomic<Int>(0)
    /// Beleg einer vom Tick tatsächlich ausgegebenen eigenen 0xFA (INT): Bit 32 gesetzt + Sitzung.
    /// Main verbraucht ihn im Abschluss nach bewiesener Quieszenz (Codex TIR4-01).
    let rtOwnStart = ManagedAtomic<UInt64>(0)
    /// Kante eines externen Stopps und die Transportsitzung, der er gehört (`second` = Sitzung | 1 << 32, 0 = keine;
    /// R9k-01, R9l-01). MIDI-Thread schreibt in der Entscheidung des Stopp-CAS, vor ihm. Gültig ist sie genau dann, wenn
    /// das Transportwort `stopping` mit `extStop` für diese Sitzung zeigt (R9n-01/02) — der Sieg steht im selben Wert
    /// wie der Stopp. Main übernimmt sie beim Abschluss, der Tick beim Beginn eines Ankerfensters.
    let extStopEdge = ManagedAtomic<DoubleWord>(DoubleWord(first: 0, second: 0))
    /// Sitzungsende-Beleg für die Automationseingänge der Plug-ins (R27-02): Kante und Sitzung (`second` = Sitzung | 1 << 32).
    /// Geschrieben vor dem Übergang, der die Sitzung beendet (lokaler Stopp: Befehlszeit; externer: Paketzeit + Vorlauf;
    /// Songende: Endpuls), nie gelöscht — erst das Ende einer späteren Sitzung überschreibt ihn.
    let sessionEndEdge = ManagedAtomic<DoubleWord>(DoubleWord(first: 0, second: 0))
    /// Endkanten der letzten vier beendeten Sitzungen (R49-01), von Main im Stoppabschluss eingetragen.
    let endHistory = SessionEndHistory()
    /// Natur- oder Fehlerende des Ticks (R50-01): Host-Zeit und Sitzung (`second` = Sitzung | 1 << 32), geschrieben einmal
    /// je Sitzung beim Songende — unabhängig vom Ring und vom Transportzustand, für den letzten Freigabepunkt der Audiospur.
    let tickEndEdge = ManagedAtomic<DoubleWord>(DoubleWord(first: 0, second: 0))
    /// Kante des gewonnenen Stopps (R55-01): geschrieben nur vom Sieger, unmittelbar nach seinem CAS running → stopping
    /// (`second` = Sitzung | 1 << 32). Vorher „vorbereitet“ (`second` = Sitzung | 1 << 33); eine spätere Sitzung bereitet
    /// es erst nach dem Abschluss dieser neu vor.
    let wonStopEdge = ManagedAtomic<DoubleWord>(DoubleWord(first: 0, second: 0))

    /// Siegerkante eintragen (R56-01, R58 zu R57-01): ein einziger CAS vom Zustand „vorbereitet für genau diese
    /// Sitzung“ (`second` = Sitzung | 1 << 33, von `prepareSession` gesetzt) auf die Kante (`second` = Sitzung | 1 << 32).
    /// Ein verspäteter Sieger einer früheren Sitzung findet das Wort für eine andere Sitzung vorbereitet und schreibt
    /// nichts — ohne Altersvergleich der Sitzungsnummern. Wartefrei mit festem Budget (ein CAS). Geltungsbereich (Codex
    /// 59/60): bis dieselbe Sitzungsnummer wieder vergeben wird (`beginSession` überspringt Nummern mit Low-Byte 0, also
    /// nach rund 4,28 Milliarden Vorbereitungen), solange ein Sieger zwischen Transport-CAS und diesem CAS hängt.
    static func publishWon(_ word: ManagedAtomic<DoubleWord>, _ d: DoubleWord) {
        let prepared = DoubleWord(first: 0, second: (d.second & 0xFFFF_FFFF) | 1 << 33)
        _ = word.compareExchange(expected: prepared, desired: d, ordering: .sequentiallyConsistent)
    }

    /// Main (`prepareSession`): Siegerwort für die neue Sitzung vorbereiten.
    static func prepareWon(_ word: ManagedAtomic<DoubleWord>, session: UInt32) {
        word.store(DoubleWord(first: 0, second: UInt(session) | 1 << 33), ordering: .sequentiallyConsistent)
    }
    /// Zeitpunkt des letzten externen Ticks (Off-Wächter).
    let lastExtTickHost = ManagedAtomic<UInt64>(0)

    /// 1 ms in Host-Ticks: Boden für Future-Timestamps.
    private static let safetyOffsetMach: MIDITimeStamp = HostTime.nanosToMachTime(1_000_000)

    #if DEBUG
    /// Welche Box der letzte Tick dereferenziert hat (RT-3).
    private(set) var _rt3LastTickBoxRaw: Int = 0
    /// Einmaliger Pause-Hook mitten in advanceSteps() (RT-3a), selbst-löschend.
    var _rt3aPausePoint: (() -> Void)?
    /// Sendeentschlüsse für 0xF8/0xFA in clockTick (S01).
    private(set) var _s01ClockSendCount = 0
    private(set) var _s01StartSendCount = 0
    /// Vom Tick gesendete Songende-Abschlüsse (0xFC) — je Sitzung höchstens einer.
    private(set) var _songEndStopCount = 0
    #endif

    // MARK: Tick-Zutritt (v1.12.19 — ein Tick zur Zeit, nur während Wiedergabe)
    //
    // `activeTick` ist der exklusive Zutritt zum gesamten Tick-Pfad (Runtime-Slots, PRNG,
    // Notenbuch, Hazard-Fenster, alle MIDI-Sends eines Ticks):
    //   - CAS false→true: höchstens EIN Thread ist im Tick-Pfad. Das setzt die Single-
    //     Reader-Annahme des Hazard-Protokolls durch (S02) — auch wenn sich ein verspäteter
    //     Clock-Thread-Tick und ein externer Puls überlappen sollten. Der Verlierer verwirft
    //     seinen Tick (gezählt), er wartet nie.
    //   - Danach den Transportwert prüfen (v1.20.0): Phase `running`, passende Quelle und das
    //     bei der Erfassung gültige Aktivierungstoken (INT: von ClockSource durchgereicht, EXT:
    //     beim Empfang gelesen). Mit dem Stopp-CAS bildet das ein Dekker-Paar (Tick: CAS
    //     activeTick → load transport; Main: CAS transport → load activeTick; alle seq_cst):
    //     entweder sieht der Tick den Stopp und kehrt um, oder Main sieht den laufenden Tick
    //     und wartet. Ein vor einem Neustart oder Quellenwechsel erfasster Puls trägt ein altes
    //     Token und wird abgewiesen, auch nach Rückkehr zur gleichen Quelle.
    let rejectedTicks = ManagedAtomic<Int>(0)

    enum Entry { case int(UInt32), ext(UInt32), watchdog }

    @inline(__always)
    func enterTick(_ entry: Entry) -> Bool {
        guard activeTick.compareExchange(expected: false, desired: true,
                                         ordering: .sequentiallyConsistent).exchanged else {
            rejectedTicks.store(rejectedTicks.load(ordering: .relaxed) &+ 1, ordering: .relaxed)
            return false
        }
        let w = word()
        let ok: Bool
        switch entry {
        case .int(let t): ok = TransportCore.tickAllowed(w, source: .int, activation: t)
        case .ext(let t): ok = TransportCore.tickAllowed(w, source: .ext, activation: t)
        // Off-Wächter: spielt keine Steps, nur fällige Offs der laufenden EXT-Wiedergabe.
        case .watchdog:   ok = w.phase == .running && w.source == .ext
        }
        guard ok else {
            activeTick.store(false, ordering: .sequentiallyConsistent)
            return false
        }
        if case .ext = entry { rtExtSource = true } else if case .int = entry { rtExtSource = false }
        return true
    }

    @inline(__always)
    func exitTick() {
        activeTick.store(false, ordering: .sequentiallyConsistent)
    }

    #if DEBUG
    /// Tests: ein Puls unter der aktuellen Quelle und Aktivierung (wie ein fristgerechter Tick
    /// des gerade gültigen Taktgebers), ohne 0xF8-Ausgabe.
    func _tickUnderCurrentSource(scheduledAt: MIDITimeStamp) {
        let w = word()
        guard enterTick(w.source == .ext ? .ext(w.activation) : .int(w.activation)) else { return }
        defer { exitTick() }
        if w.source == .ext { lastExtTickHost.store(mach_absolute_time(), ordering: .relaxed) }
        advanceSteps(tickTime: scheduledAt)
    }
    #endif

    /// Externer Clock-Puls (MIDI-Read-Thread) mit dem beim Empfang gelesenen Token. Im EXT-Modus
    /// erzeugen wir keine ausgehende Clock.
    func tick(scheduledAt: MIDITimeStamp, token: UInt32) {
        guard enterTick(.ext(token)) else { return }
        defer { exitTick() }
        lastExtTickHost.store(mach_absolute_time(), ordering: .relaxed)
        advanceSteps(tickTime: scheduledAt)
    }

    // MARK: - Step sequencing

    /// Rückt einen TrackRuntime-Step entsprechend der Playback-Richtung weiter.
    /// Arbeitet ausschließlich auf TrackRuntime + TrackSnapshot — kein Track-Zugriff.
    func advanceRuntime(_ runtime: inout TrackRuntime,
                        snap: TrackSnapshot) -> Int {
        Self.advance(&runtime, snap: snap, rng: &rtRandom)
    }

    /// Reine Fortschreibung (ohne Engine-Zustand außer dem übergebenen PRNG) — erlaubt
    /// dem Tick-Pfad, den nächsten Step von Track 0 auf einer Kopie vorauszuberechnen.
    @inline(__always)
    static func advance(_ runtime: inout TrackRuntime,
                                snap: TrackSnapshot,
                                rng: inout RTRandom) -> Int {
        let n = snap.lane.stepCount   // geclampt ≥ 1, kein % 0 möglich
        switch snap.lane.direction {
        case .forward:
            runtime.currentStep = (runtime.currentStep + 1) % n
        case .reverse:
            // <= 0 fängt auch den Startzustand -1 ab: erster Step = n-1 (B2).
            runtime.currentStep = runtime.currentStep <= 0 ? n - 1 : runtime.currentStep - 1
        case .pingPong:
            if runtime.pingPongForward {
                if runtime.currentStep >= n - 1 {
                    runtime.pingPongForward = false
                    runtime.currentStep     = max(0, n - 2)
                } else {
                    runtime.currentStep += 1
                }
            } else {
                if runtime.currentStep <= 0 {
                    runtime.pingPongForward = true
                    runtime.currentStep     = min(1, n - 1)
                } else {
                    runtime.currentStep -= 1
                }
            }
        case .random:
            // RT-4b: RT-sicherer PRNG statt Int.random (SystemRandomNumberGenerator).
            if snap.diceSeed != 0 {                      // feste Würfelart: Würfel Nr. `fired` (v1.20.199)
                var k = RTRandom.keyed(snap.diceSeed, runtime.fired, 1)
                runtime.currentStep = k.nextInt(bound: n)
            } else {
                runtime.currentStep = rng.nextInt(bound: n)
            }
        }
        runtime.fired &+= 1
        return runtime.currentStep
    }

    /// Rasterplatz des klingenden Steps (v1.20.200, R9x-02): bei fester Würfelart in Zufallsrichtung bleibt der Rhythmus
    /// der Vorwärtsfolge (Platz `fired − 1` mod n), nur der Inhalt wird gewürfelt — so ist die Lage eine reine Funktion
    /// des Pulses und `join` exakt. Sonst der klingende Step selbst.
    /// Würfelart der Runtime an den Snapshot angleichen (R9z-03): bei Zufallsrichtung Neueinstieg am Ursprung ihres
    /// Zyklus. Auch die Vorschau „Ende Spur 1“ rechnet so auf ihrer Kopie (R9za-04). RT-sicher.
    @inline(__always)
    static func followDiceMode(_ rt: inout TrackRuntime, _ t: TrackSnapshot, pulse: Int) {
        let fixed = t.diceSeed != 0
        guard rt.diceFixed != fixed else { return }
        if t.lane.direction == .random, !rt.armed {
            // Nur Step- und Würfelzustand neu (Codex 84-2): Ursprung, Bereichszustand und Weiterlaufbeleg bleiben.
            let old = rt
            rt = TrackRuntime(epoch: t.epoch)
            rt.origin = old.origin
            rt.windowActive = old.windowActive; rt.windowSeq = old.windowSeq; rt.windowSpan = old.windowSpan
            rt.lastPulse = old.lastPulse; rt.lastSession = old.lastSession
            let elapsed = pulse &- old.origin
            if elapsed > 0 { join(&rt, lane: t.lane, lastPulse: elapsed - 1, diceSeed: t.diceSeed) }
        }
        rt.diceFixed = fixed
    }

    /// Toleranz der Step-Grenze in Pulsen: Tick, `join` und Export (`LogicExport.play`) behandeln eine Grenze im
    /// Rundungsabstand gleich als erreicht (v1.20.201, R9y-02).
    static let boundaryEpsilon = 1e-9

    @inline(__always)
    static func gridStep(_ rt: TrackRuntime, _ t: TrackSnapshot) -> Int {
        guard t.diceSeed != 0, t.lane.direction == .random else { return rt.currentStep }
        return max(0, rt.fired &- 1) % max(1, t.lane.stepCount)
    }

    /// Ein Puls einer eingefrorenen Spur (v1.20.113, R29n-01): meldet Start bzw. Schnitt an den
    /// Freeze-Kern und liefert den neuen Zustand „hörbar“. Abgelehnte Meldung (voller Ring): der
    /// Zustand bleibt „nicht hörbar“ bzw. „hörbar“, damit der nächste Puls mit Lage einsteigt bzw.
    /// den Schnitt wiederholt. `start(true)` = Schleifenbeginn mit Vorlauf, `start(false)` = Einstieg
    /// mit Lage. Rein (Tests), RT-sicher.
    @inline(__always)
    /// Freeze-Spur folgt dem in diesem Tick gemeldeten Ursprung ihrer Quellspuren (v1.20.209). `moved`: Ursprung
    /// übernommen, der Take steigt mit Lage neu ein; `mixed`: Quellen in verschiedener Lage. Ohne Meldung in diesem
    /// Tick bleibt der eigene Ursprung.
    static func followSources(origin: inout Int, _ src: FreezeSource, serial: UInt64) -> (moved: Bool, mixed: Bool) {
        guard src.serial == serial else { return (false, false) }
        if src.mixed { return (false, true) }
        guard origin != src.origin else { return (false, false) }
        origin = src.origin
        return (true, false)
    }

    static func freezeStep(muted: Bool, atLoopStart: Bool, joined: Bool, wasAudible: Bool,
                           cut: () -> Bool, start: (Bool) -> Bool) -> Bool {
        if muted { return wasAudible ? !cut() : false }
        if atLoopStart { return start(true) }
        if joined || !wasAudible { return start(false) }
        return true
    }

    /// Lage einer Schleife (MIDI-Spur, Freeze) im Abschnitt: Pulse seit Abschnittsbeginn modulo
    /// Schleifenlänge (R28-09). Ohne Allokation.
    @inline(__always)
    static func loopPosition(pulse: Int, origin: Int, loopPulses: Int) -> Int {
        let l = max(1, loopPulses), e = pulse &- origin
        return e <= 0 ? 0 : e % l
    }

    /// Synchroner Einstieg (v1.20.2): Runtime-Zustand nach Puls `e` (relativ zum
    /// Abschnittsbeginn), als hätte die Spur ab Puls 0 gespielt. Step k beginnt am ersten Puls
    /// t ≥ S_k (S_k = Summe der Längen davor) — dieselbe Regel wie der Akkumulator im Tick.
    /// Ein Durchlauf ist periodisch; gerechnet wird im Rest `e mod Durchlauf`, höchstens
    /// 2·64 Schritte, ohne Allokation. Zufall: Raster wie vorwärts (nächster Step zufällig).
    /// Plug-in-Parameter je Puls (v1.20.251, Vertrag nach Codex 26). INT: Wert am Pulsanfang, Punkte im Puls auf ihrer
    /// Zeit (höchstens 4, weitere gezählt und in die letzte Kante gefasst). Gleitet ein Abschnitt und darf das Ziel
    /// gleiten, eine Rampe mit Anfangswert bis zur nächsten Kante; sonst Sprünge an den Punkten. EXT: nur das Pulsraster
    /// (Wert am Pulsanfang, keine Rampen) — Zwischenzeiten aus geschätztem Tempo lägen hinter dem echten nächsten Puls.
    /// Gleiche Werte gehen nicht erneut hinaus; Schnitt bei Einstieg, Sprung, neuer Bindung/Kurve, abgelehntem Eintrag
    /// oder gemeldetem Verlust im Render.
    private func emitParams(_ bundle: PlaybackStateBundle, p0: Double, cut posCut: Bool, outTime: UInt64,
                            pulseDuration: Double) {
        let tps = HostTime.ticksPerSecond
        let ext = rtExtSource
        let sourceCut = ext != rtParamExtLast
        rtParamExtLast = ext
        for a in bundle.paramAutomation {
            guard let k = paramKey(a) else { continue }
            let q = a.queue >= 0 ? out.effectQueues[a.queue] : out.queues[a.route]
            q._withUnsafeGuaranteedRef { q in
                // Offene Rückgabe des vorigen Durchgangs zuerst (R29-04): sie wird nie aufgegeben; solange sie nicht
                // angenommen ist, folgt kein neuer Wert (der Platz bleibt ungültig, der nächste Puls versucht beides).
                if rtParamRetry[k] {
                    guard pushRelease(k) else { rtParamValid[k] = false; return }
                    rtParamRetry[k] = false
                }
                let lostNow = q.paramAuto.lostCount(slot: a.target)
                let changed = rtParamRev[k] != a.curve.revision || rtParamGen[k] != a.gen || rtParamEpoch[k] != a.epoch
                    || rtParamLost[k] != lostNow
                rtParamRev[k] = a.curve.revision; rtParamGen[k] = a.gen; rtParamEpoch[k] = a.epoch; rtParamLost[k] = lostNow
                var cut = posCut || sourceCut || changed || !rtParamValid[k]
                @inline(__always) func send(_ v: Float, at host: UInt64, ramp: UInt64, from: Float) {
                    let ok = q.pushAutomation(slot: a.target, value: v, at: host, ramp: ramp, from: from,
                                              flags: cut ? .cut : [], session: rtSession, epoch: a.epoch, gen: a.gen,
                                              pass: rtAutoPass)
                    if ok { cut = false; rtParamValid[k] = true; rtParamLast[k] = v } else { rtParamValid[k] = false }
                }
                if ext || !a.rampable {
                    let v0 = a.scaled(a.curve.value(at: p0))
                    if cut || rtParamLast[k] != v0 { send(v0, at: outTime, ramp: 0, from: .nan) }
                    return
                }
                var t0 = p0
                var i = a.curve.index(atOrBefore: p0) + 1, n = 0
                while true {
                    let inner = n < 4 && i < a.curve.pulses.count && a.curve.pulses[i] < p0 + 1
                    if !inner, n == 4, i < a.curve.pulses.count, a.curve.pulses[i] < p0 + 1 {
                        q.paramAuto.thinned.wrappingIncrement(ordering: .relaxed)
                    }
                    let t1 = inner ? a.curve.pulses[i] : p0 + 1
                    let v0 = a.scaled(a.curve.value(at: t0)), v1 = a.scaled(a.curve.value(at: t1, left: true))
                    let host = HostTime.shifted(outTime, bySeconds: (t0 - p0) * pulseDuration)
                    if a.rampable && v1 != v0 {
                        // Rampe mit Anfangswert: ein Eintrag je Abschnitt, der Render setzt den Anfang selbst (R26-06).
                        send(v1, at: host, ramp: UInt64((t1 - t0) * pulseDuration * tps), from: v0)
                    } else if cut || rtParamLast[k] != v0 {
                        send(v0, at: host, ramp: 0, from: .nan)
                    }
                    guard inner else { break }
                    t0 = t1; i += 1; n += 1
                }
            }
        }
    }

    /// MIDI-CC-Kurven je Puls (Plan B3, v1.20.386; Zustellung nach Codex 107): Wert am Pulsanfang (ganze Pulse, nur
    /// Halten), auf der Pulskante vor den Noten dieses Pulses. Gesendet bei Wertwechsel, nach Schnitt (Einstieg, Sprung,
    /// Cycle, neue Sitzung), neuer Bindung oder wenn die Warteschlange seit der Annahme eine neue Generation hat (Not-Aus,
    /// Aus/Ein, neue Instanz). Vor dem ersten Punkt und ab einem Ende nichts, ohne Controller-Reset. Höchstens
    /// `ccPerQueuePerPulse` Sendungen je Instrument und Puls, Beginn reihum: Überzählige folgen im nächsten Puls (die
    /// vorausgeplanten CC belegen die Warteliste des Instruments nicht über Gebühr, Codex 107-2). Nur Instrument-Slots.
    static let ccPerQueuePerPulse = 4
    private func emitCC(_ bundle: PlaybackStateBundle, sp: Int, cut: Bool, outTime: UInt64) {
        let n = bundle.ccAutomation.count
        guard n > 0 else { return }
        for a in bundle.ccAutomation where a.route >= 0 && a.route < InstrumentRack.maxChannels { rtCCBudget[a.route] = 0 }
        rtCCRotate = rtCCRotate &+ 1
        let start = Int(rtCCRotate % UInt32(n))
        for j in 0..<n {
            let a = bundle.ccAutomation[(start + j) % n]
            let k = a.index
            guard k >= 0, k < CCAutomationSnapshot.maxEntries, a.route >= 0, a.route < InstrumentRack.maxChannels else { continue }
            let q = out.queues[a.route]
            let r = a.route
            let full = !Self.ccStep(a, sp: sp, cut: cut, last: &rtCCLast[k], bind: &rtCCBind[k], gen: &rtCCGen[k],
                                    stamp: { q._withUnsafeGuaranteedRef { $0.ccStamp(epoch: a.epoch) } },
                                    push: { v in
                guard rtCCBudget[r] < Self.ccPerQueuePerPulse else { return .ignored }
                rtCCBudget[r] += 1
                return q._withUnsafeGuaranteedRef { $0.pushCCFromTick(a.number, v, at: outTime, epoch: a.epoch) }
            })
            if full { ccRejected.wrappingIncrement(ordering: .relaxed) }
        }
    }

    /// Sendeentscheid einer CC-Kurve für einen Puls (rein, ohne Allokation). `last` −1 = kein gültiger Wert gesendet,
    /// `gen` die Generation der Annahme. false nur, wenn `push` wegen vollem Ring abwies.
    @inline(__always)
    static func ccStep(_ a: CCAutomationSnapshot, sp: Int, cut: Bool, last: inout Int16, bind: inout UInt32,
                       gen: inout UInt32, stamp: () -> UInt32?, push: (UInt8) -> AUEventQueue.TickPush) -> Bool {
        if cut || bind != a.bind { last = -1; bind = a.bind }
        let v = a.value(at: sp)
        guard v >= 0 else { last = -1; return true }
        if v == last, let g = stamp(), g == gen { return true }
        switch push(UInt8(v & 0x7F)) {
        case .accepted(let g): last = v; gen = g; return true
        case .ignored: last = -1; return true
        case .full: last = -1; return false
        }
    }

    /// Platz eines Ziels in den Tick-Tabellen (Plug-in-Warteschlange × Platz), nil bei ungültigen Angaben.
    @inline(__always) private func paramKey(_ a: ParamAutomationSnapshot) -> Int? {
        guard a.target >= 0, a.target < ParamAutomationInput.targets, a.queue < InstrumentRack.effectQueueCount,
              a.queue >= 0 || (a.route >= 0 && a.route < InstrumentRack.maxChannels) else { return nil }
        let unit = a.queue >= 0 ? InstrumentRack.maxChannels + a.queue : a.route
        return unit * ParamAutomationInput.targets + a.target
    }

    /// Ende des Song-Laufs (Song aus, Songende): Rückgabe auf den Handwert der Bindung, auf derselben Kante wie die
    /// Mixerziele. Abgelehnt: im nächsten Puls erneut (`retryParamReleases`); ein Stopp gibt im Render ohnehin zurück.
    private func releaseParams(_ bundle: PlaybackStateBundle, at outTime: UInt64) {
        for a in bundle.paramAutomation {
            guard let k = paramKey(a) else { continue }
            rtParamValid[k] = false
            // Offene Rückgabe eines früheren Durchgangs behält ihren Datensatz (R30-03). Solange sie aussteht, hat
            // dieser Platz im neuen Durchgang keinen Wert gesendet — eine eigene Rückgabe braucht er dann nicht.
            if rtParamRetry[k] {
                if !pushRelease(k) { rtParamRetries += 1; continue }
                rtParamRetry[k] = false
            }
            rtParamRetryHost[k] = outTime; rtParamRetrySession[k] = rtSession; rtParamRetryPass[k] = rtAutoPass
            rtParamRetryEpoch[k] = a.epoch; rtParamRetryGen[k] = a.gen
            rtParamRetry[k] = !pushRelease(k)
            if rtParamRetry[k] { rtParamRetries += 1 }
        }
    }
    /// Rückgabe des Platzes `k` mit den gespeicherten Angaben (Kante, Sitzung, Durchgang, Belegung, Bindung).
    @inline(__always) private func pushRelease(_ k: Int) -> Bool {
        let unit = k / ParamAutomationInput.targets, slot = k % ParamAutomationInput.targets
        let q = unit < InstrumentRack.maxChannels ? out.queues[unit] : out.effectQueues[unit - InstrumentRack.maxChannels]
        return q._withUnsafeGuaranteedRef {
            $0.pushAutomation(slot: slot, value: 0, at: rtParamRetryHost[k], ramp: 0, from: .nan, flags: [.release, .cut],
                              session: rtParamRetrySession[k], epoch: rtParamRetryEpoch[k], gen: rtParamRetryGen[k],
                              pass: rtParamRetryPass[k])
        }
    }
    /// Wiederholt abgelehnte Rückgaben mit allen ursprünglichen Angaben (R27-04, R28-04), unabhängig vom aktuellen Stand.
    /// Eine Rückgabe einer inzwischen beendeten Sitzung übernimmt der Render am Sitzungsende selbst.
    private func retryParamReleases(_ bundle: PlaybackStateBundle, at outTime: UInt64) {
        guard rtParamRetries > 0 else { return }
        rtParamRetries = 0
        for k in 0..<(Self.paramUnits * ParamAutomationInput.targets) where rtParamRetry[k] {
            guard rtParamRetrySession[k] == rtSession else { rtParamRetry[k] = false; continue }
            rtParamRetry[k] = !pushRelease(k)
            if rtParamRetry[k] { rtParamRetries += 1 }
        }
    }

    /// Index der Ringspur einer Automationsstufe (Lautstärke, Panorama, Sends), -1 außerhalb (R23-01). Eine Prüfung für
    /// alle Stellen im Takt-Thread, damit keine Spurart aus dem Raster fällt.
    @inline(__always) static func autoRing(slot: Int, lane: Int) -> Int {
        guard slot >= 0, slot < InstrumentRack.maxChannels, lane >= 0, lane < InstrumentRack.automationLaneCount else { return -1 }
        return lane * InstrumentRack.maxChannels + slot
    }

    static func join(_ rt: inout TrackRuntime, lane: LaneSnapshot, lastPulse e: Int, diceSeed: UInt64 = 0) {
        let n = lane.stepCount
        let pingPong = lane.direction == .pingPong && n > 1
        let len = pingPong ? 2 * n - 2 : n
        @inline(__always) func step(_ j: Int) -> Int {
            switch lane.direction {
            case .reverse:  return n - 1 - j
            case .pingPong: return j < n ? j : 2 * n - 2 - j
            default:        return j
            }
        }
        var cycle = 0.0
        for j in 0..<len { cycle += lane.pulses(ofStep: step(j)) }
        guard cycle > 0 else { return }
        // Durchläufe und Rest aus derselben Rechnung (R9x-03); eine Grenze im Rundungsabstand gilt als erreicht,
        // wie unten bei den Steps.
        var rounds = Int((Double(e) / cycle).rounded(.down))
        var r = Double(e) - Double(rounds) * cycle
        if r < 0 { rounds -= 1; r += cycle }
        if r + boundaryEpsilon >= cycle { rounds += 1; r = max(0, r - cycle) }
        var j = 0
        while j < len - 1 {
            let p = lane.pulses(ofStep: step(j))
            if r + boundaryEpsilon < p { break }   // Rundung: Grenze gilt als erreicht
            r -= p; j += 1
        }
        rt.armed = false
        rt.currentStep = step(j)
        rt.pulseAccumulator = max(0, r)
        rt.pingPongForward = !(pingPong && j >= n)
        // Würfelnummer aus der Lage (feste Würfelart): der klingende Step ist Nr. `index`.
        let index = rounds &* len &+ j
        rt.fired = index &+ 1
        if diceSeed != 0, lane.direction == .random, n > 1 {
            var k = RTRandom.keyed(diceSeed, index, 1)
            rt.currentStep = k.nextInt(bound: n)
        }
    }

    /// Neuer Abschnitt beim Patternwechsel auf Puls `pulse` (Tick-Thread).
    ///
    /// Mit dem Wechsel beginnt ein neuer Abschnitt in der Taktart des neuen Patterns und ein
    /// neuer Takt (Konzept 4.2). Auf einer Taktgrenze (Song immer) zählt die Taktnummer einmal
    /// weiter, nie doppelt; mitten im Takt (Ende Spur 1) ist der alte Takt verkürzt und der neue
    /// beginnt hier (v1.18.24; bis v1.18.23 blieb das Raster stehen).
    @inline(__always)
    private func openSection(at pulse: Int, meter: TimeSignature) {
        rtActivation &+= 1
        let rel = pulse &- rtOrigin
        guard rel >= 0 else { return }
        rtBar0 &+= rel / rtPulsesPerBar + (rel % rtPulsesPerBar == 0 ? 0 : 1)
        rtOrigin = pulse
        rtMeter = meter
        rtPulsesPerBar = max(1, meter.pulsesPerBar)
    }

    /// Würde Track 0 des Patterns `snap` auf DIESEM Tick auf Step 0 zurückspringen?
    /// Rechnet auf Kopien von Runtime und PRNG — verändert nichts. Der spätere echte
    /// Advance liefert denselben Wert (gleicher Ausgangszustand, deterministisch).
    @inline(__always)
    private func track0WillWrap(in snap: PatternSnapshot, pulse: Int) -> Bool {
        guard let t0 = snap.tracks.first, t0.slot >= 0 else { return false }
        // MIDI-Spur (R29-09): dieselbe Lage wie Wiedergabe und Aufnahme — Wechsel, wo die Schleife
        // in der Abschnittszeit von vorn beginnt, auch nach einer Längenänderung im Lauf.
        if case let .midi(_, loop) = t0.lane.payload {
            return pulse &- rtPhaseOrigin > 0 && Self.loopPosition(pulse: pulse, origin: rtPhaseOrigin, loopPulses: loop) == 0
        }
        var rt = rtRuntimes[t0.slot]
        // Frische Runtime (prevStep == -1): erster Step, kein Wrap (B2).
        guard rt.epoch == t0.epoch, !rt.armed, rt.currentStep >= 0 else { return false }
        Self.followDiceMode(&rt, t0, pulse: pulse)                   // wie die Spurschleife danach (R9za-04)
        guard !rt.armed else { return false }
        // Fälligkeit wie im Advance: Rasterplatz und Grenzregel (R9y-04, R9y-02).
        guard rt.pulseAccumulator + 1.0 + Self.boundaryEpsilon >= t0.lane.pulses(ofStep: Self.gridStep(rt, t0)) else { return false }
        var rng = rtRandom
        return Self.advance(&rt, snap: t0, rng: &rng) == 0
    }


    /// Rückgabe `true` = Tick vollständig verarbeitet. `false` = Gesamttick-Abbruch
    /// vor jedem Runtime-Fortschritt (kein Snapshot erwerbbar, S01) — der Aufrufer
    /// darf dann keine Clock-/Start-Bytes allein senden.
    ///
    /// Vorbedingung: der Aufrufer hält den Tick-Zutritt (`enterTick()` erfolgreich);
    /// stop() wartet darauf, bevor es Snapshot-Box oder Notenbuch anfasst.
    @discardableResult
    private func advanceSteps(tickTime: MIDITimeStamp) -> Bool {
        // E3/S01 — Lock-freier, beschränkter Snapshot-Erwerb (Protokoll und Ordnungs-
        // beweis: siehe `SnapshotPublisher`).
        //
        // Dereferenziert wird AUSSCHLIESSLICH eine Box, die im Hazard gemeldet und
        // anschließend gegen die aktuelle Publikation validiert wurde (`.protected`).
        // Es gibt keinen Fall-through: bei erschöpftem Erwerb oder fehlendem Bundle
        // endet advanceSteps hier mit `false` — bevor Runtime-Fortschritt (pulse-
        // Accumulator, currentStep, PRNG), Display-Events oder MIDI entstehen.
        //
        // Gesamttick-Abbruch (S01, Kriterium 4): Der Aufrufer (`clockTick`) sendet bei
        // `false` weder 0xF8 noch 0xFA (midiStartPending bleibt gesetzt und wird vom
        // nächsten erfolgreichen Tick konsumiert). Steps und Clock verlieren damit
        // denselben Puls statt sich zu entkoppeln. Der Erwerb liegt vor jeder Runtime-Arbeit:
        // ein Abbruch hinterlässt weder Runtime-Mutation noch Pulse-/PRNG-Fortschritt.
        let acquired = publisher.acquire()
        guard case let .protected(raw) = acquired,
              let ptr = UnsafeRawPointer(bitPattern: raw)
        else {
            if case .exhausted = acquired {
                // Sichtbarer Fehlerpfad: wartefreier Zähler (einziger Schreiber) + Wecken
                // des Display-Drains; Main spiegelt ihn in clockDiagnostics.
                publisher.recordAcquireFailure()
                displaySignal?.or(data: 1)
            }
            return false
        }
        // Hazard am Tick-Ende freigeben — deckt alle weiteren Rückkehrpfade ab.
        // Reihenfolge: `bundle`/`snap` (lexikalisch später deklariert) enden vor diesem defer;
        // die Reader-Kopien der Arrays sind damit vor dem Hazard-Clear freigegeben.
        defer {
            publisher.release()
        }
        // Fortschritt für die MIDI-Aufnahme (v1.20.104, R28i-01/02): Beginn vor jedem Lesen des
        // Aufnahmeschlüssels, Ende nach allen Pulseinträgen dieses Ticks.
        let recTick = midiRecordLink.tickStarted.load(ordering: .relaxed) &+ 1
        midiRecordLink.tickStarted.store(recTick, ordering: .sequentiallyConsistent)
        defer { midiRecordLink.tickDone.store(recTick, ordering: .releasing) }
        #if DEBUG
        _rt3LastTickBoxRaw = raw   // Test-Fenster: welche Box dieser Tick dereferenziert
        #endif
        let bundle = Unmanaged<PlaybackBundleBox>.fromOpaque(ptr).takeUnretainedValue().bundle
        // Bis zum Grenzentscheid; abgewiesen/früh verlassen: Bundle-Tempo der zugelassenen Quelle (R66-02).
        rtTickBPM = rtExtSource && bundle.extBPM > 0 ? bundle.extBPM : bundle.bpm
        #if DEBUG
        // RT-3a: Test-Fenster, um einen Tick deterministisch mitten im Lauf zu
        // parken (Hazard bereits gemeldet, vor
        // MIDI-Emission). Einmalig, selbst-löschend.
        if let pause = _rt3aPausePoint { _rt3aPausePoint = nil; pause() }
        #endif
        // Aktives Pattern bestimmen (Patternwechsel im Tick-Thread, Befund N3/S09b).
        //
        //   rtActiveSerial == bundle.serial      → `snapshot` spielen; liegt ein vorgemerktes
        //                                           Pattern vor und Track 0 springt auf DIESEM
        //                                           Tick auf Step 0, wird jetzt gewechselt.
        //   rtActiveSerial == bundle.serial + 1  → der Wechsel ist schon vollzogen, Main hat
        //                                           noch nicht nachgezogen → weiter `queued`.
        //   sonst                                → neue Sitzung/Aktivierung übernehmen.
        //
        // Die Runtimes des neuen Patterns haben eigene Slots/Epochen und sind frisch
        // (armed): ihr erster Step feuert auf diesem Tick — exakt auf der Grenze.
        // Neue Sitzung (v1.15.2): an der Sitzungsnummer erkannt, nicht an der Aktivierung —
        // die kann ein ohne Main vollzogener Songwechsel schon erreicht haben (Codex R1).
        if bundle.session != rtSession {
            rtSession = bundle.session
            rtPulse = 0
            rtSongEndSignaled = false
            rtMeter = bundle.snapshot.meter
            rtPulsesPerBar = max(1, rtMeter.pulsesPerBar)
            rtOrigin = 0; rtBar0 = bundle.startBar; rtActivation = 1; rtMusicActivation = 1
            rtPhaseOrigin = -bundle.startOffset
            rtWindowSeq &+= 1
            rtSongBase = bundle.startSongBase
            rtSongEntryEpoch = bundle.songEntryEpoch
            out.barClock.beginSession(transport: bundle.session, mapVersion: bundle.tempoMap)
            // Ein externer Stopp dieser Sitzung, der schon vor dem Fenster gewonnen hat, beendet es auf seiner Kante
            // (R9l-01) — nur ein gewonnener (Transportwort, R9m-01, R9n-02). Reihenfolge wie beim MIDI-Thread (CAS,
            // dann Fensterende): einer von beiden sieht den anderen.
            atomicMemoryFence(ordering: .sequentiallyConsistent)
            // Erst das Wort, dann die Kante (R9o-01): die Kante steht vor dem CAS, der `extStop` setzt — zeigt das Wort
            // den Sieg, ist sie sichtbar.
            let tw = TransportWord(packed: transport.load(ordering: .sequentiallyConsistent))
            let edge = extStopEdge.load(ordering: .sequentiallyConsistent)
            if tw.phase == .stopping, tw.extStop, tw.session == bundle.session, edge.second == UInt(bundle.session) | 1 << 32 {
                out.barClock.stop(at: UInt64(edge.first), transport: bundle.session)
            }
            // Taktart der Sitzung = die ihres ersten Abschnitts (wie `rtMeter`; L2b: eigene Abschnittstaktart, R76-05).
            out.hostSync.beginSession(bundle.session, meter: bundle.snapshot.meter)
            rtActiveSerial = bundle.serial
            rtPlanID = bundle.planID
            rtLeftPulseDuration = 0
            rtClockEnded = false
            rtSectionTempo = 0
            rtSPLast = -2; rtSPJump = 0; rtSPForceJump = false; rtMapFault = false
            rtRunEntryPos = rtSongBase >= 0 ? rtSongBase &+ (0 &- rtPhaseOrigin) : -1
        }
        var snap = bundle.snapshot
        // `holding`: der erreichte Schritt gehört zu einer abgelösten Plan-Linie — weiter
        // spielen, nicht weiter wechseln, bis Main nachgezogen hat (Codex R6).
        var holding = false
        /// Ist `snap` die tatsächlich gespielte Fassung? Nein, wenn der erreichte Schritt in keiner bekannten Linie steht
        /// (dann ist `snap` der Bundle-Abschnitt der neuen Linie, R48-03).
        var snapKnown = true
        let k = rtActiveSerial &- bundle.serial
        if k <= 0 {
            rtActiveSerial = bundle.serial
            rtPlanID = bundle.planID
            rtPlanDelay = 0
        } else if bundle.planID == rtPlanID {
            if k <= bundle.planCount, let q = bundle.plannedSnapshot(k) { snap = q } else {
                holding = true; snapKnown = false
                rtPlanConflicts.wrappingIncrement(ordering: .relaxed)       // R49-02: auch hier gezählt
            }
        } else {
            let kp = rtActiveSerial &- bundle.prevBase
            if bundle.prevPlanID == rtPlanID, kp >= 1, kp <= bundle.prevSteps.count {
                snap = bundle.prevSteps[kp - 1]
            } else {
                // Ältere Vorgänger (R3-03): der erreichte Schritt bleibt auffindbar, bis Main nachzieht.
                var found = false
                for i in 0..<bundle.olderLines.count where bundle.olderLines[i].id == rtPlanID {
                    let ko = rtActiveSerial &- bundle.olderLines[i].base
                    if ko >= 1, ko <= bundle.olderLines[i].steps.count { snap = bundle.olderLines[i].steps[ko - 1]; found = true }
                    break
                }
                if !found { rtPlanConflicts.wrappingIncrement(ordering: .relaxed); snapKnown = false }
            }
            holding = true
        }
        let pulse = rtPulse
        rtPulse &+= 1
        // Verspäteter Tick (v1.15.2, Codex T2): EINE Verschiebung für alle Wege dieses Ticks —
        // Noten, CCs, Taktanker, Loop-Fenster, Songende und das ausgehende 0xF8 (`clockTick`
        // liest `rtLastLateShift`); keiner verliert seinen Puls. Darüber hinaus gibt es genau
        // einen Einzelboden: ein Ereignis, das Overshoot-Korrektur oder negativer Spuroffset
        // trotzdem vor `nowSafe` legen würde, wird auf `nowSafe` begrenzt (gezählt in
        // `clampCountNotes`). Bei fristgerechten Ticks tritt das nicht ein — beide Vorläufe
        // enthalten Overshoot (ein Intervall) und die Offsetreserve (v1.16.1, Codex V16-3).
        let nowSafe = mach_absolute_time() + Self.safetyOffsetMach
        let lateShift = tickTime < nowSafe ? nowSafe - tickTime : 0
        let outTime = tickTime &+ lateShift
        rtLastLateShift = lateShift
        if lateShift > 0 { rtLateTicks.wrappingIncrement(ordering: .relaxed) }
        // Reihenfolge des Grenzticks (v1.18.23, Konzept 4.2): erst Songende bzw. Wechsel
        // entscheiden und den Abschnitt bestimmen, dann Taktanker, Host-Takt, Loop-Fenster und
        // Noten mit demselben `outTime` veröffentlichen. Am Songende kein neuer Abschnitt.
        let ppb = rtPulsesPerBar
        // Songende erst nach jedem noch ausstehenden geplanten Wechsel (R5-02): ein verspäteter
        // Einstieg spielt vollständig, das Ende rückt mit ihm nach.
        let pendingK = rtActiveSerial &- bundle.serial &+ 1
        let pendingSwitch = !holding && pendingK >= 1 && pendingK <= bundle.planCount && bundle.switchPulse(pendingK) >= 0
        // Nur aus dem Plan, den der Tick gerade abspielt (R6a-01): auf einer abgelösten Linie (`holding`)
        // gehören Endpuls und Verspätung nicht zusammen — das Ende kommt nach Main' Nachziehen.
        // Ein vollzogenes Ende bleibt endgültig (Codex 44): ein danach veröffentlichter Plan (Song verlängert, aus,
        // ersetzt) belebt die Sitzung nicht wieder — keine Anschläge, Anker oder Fenster mehr.
        var songOver = rtSongEndSignaled || bundle.stopAtPulse >= 0 && !holding && !pendingSwitch && pulse >= bundle.stopAtPulse &+ rtPlanDelay
        // Wechselgrenze: im Song der vorgegebene Takt-Puls, sonst das Ende von Track 0. Liegt
        // der Puls schon zurück (Song während des Laufs gekürzt), an der nächsten Taktgrenze.
        // Nächster geplanter Wechsel (Song: mehrere hintereinander ohne Main, v1.15.1).
        let nextK = rtActiveSerial &- bundle.serial &+ 1
        // Horizont erschöpft (Codex R7): der nächste Wechsel wäre fällig, Main hat keinen
        // weiteren geplant. Das Pattern spielt weiter; gezählt und von Main gemeldet.
        if !songOver, !holding, nextK == bundle.planCount &+ 1, bundle.planEndPulse >= 0,
           pulse >= bundle.planEndPulse &+ rtPlanDelay, (pulse &- bundle.planEndPulse &- rtPlanDelay) % ppb == 0 {
            rtHorizonUnderruns.wrappingIncrement(ordering: .relaxed)
        }
        // Song im Lauf neu eingeschaltet (R11c-09): die alte Lage gilt nicht mehr, auch wenn kein Tick „aus“ gesehen hat;
        // der geplante Einstieg setzt die neue.
        if bundle.songEntryEpoch != rtSongEntryEpoch {
            rtSongEntryEpoch = bundle.songEntryEpoch; rtSongBase = -1; rtRunEntryPos = -1
            rtSPLast = -2; rtSPForceJump = false      // neuer Einstieg: auch der Beleg beginnt neu (Codex 46)
        }
        var switched = false
        if !songOver, !holding, nextK >= 1, nextK <= bundle.planCount, let q = bundle.plannedSnapshot(nextK) {
            let raw = bundle.switchPulse(nextK)
            let at = raw >= 0 ? raw &+ rtPlanDelay : raw
            let atBoundary = at >= 0
                ? pulse >= at && (pulse &- at) % ppb == 0
                : nextK == 1 && (bundle.switchOnBar || snap.tracks.isEmpty    // leeres Pattern: Taktstrich (Codex 156)
                    ? (pulse &- rtOrigin) % ppb == 0          // nächster Taktstrich (E3)
                    : track0WillWrap(in: snap, pulse: pulse))
            if atBoundary {
                switched = true
                if at >= 0 { rtPlanDelay &+= pulse &- at }     // verspäteter Wechsel (R5-02)
                rtActiveSerial = bundle.serial &+ nextK
                rtSwitchStamp.store(Self.switchStamp(session: rtSession, plan: rtPlanID,
                                                     serial: rtActiveSerial, pulse: pulse), ordering: .releasing)
                engineEventBuffer.pushPatternSwitch(patternIdx: 0)   // Weckruf für Main
                displaySignal?.or(data: 1)
                snap = q
                openSection(at: pulse, meter: q.meter)
                if !(at >= 0 && q.technicalEntry) { rtMusicActivation &+= 1 }
                // Einstieg mitten in die Szene (v1.20.164): Zyklen rechnen ab dem Szenenanfang.
                let entry = at >= 0 ? bundle.entryOffset(nextK) : 0
                rtPhaseOrigin = pulse &- entry
                rtWindowSeq &+= 1
                rtSongBase = at >= 0 ? bundle.songBase(nextK) : -1
                rtRunEntryPos = rtSongBase >= 0 ? rtSongBase &+ entry : -1
                if bundle.isJump(nextK) { rtLinearLast = -2; rtAutoJump = true; rtSPForceJump = true }   // Sprung: neuer Lauf (R11c-05, R19-08)
                // Ein im Plan wiederkehrendes Pattern teilt Slots und Epochen mit seinem
                // früheren Lauf: frisch beginnen (Tick-eigene Runtime, keine Allokation), beim
                // Einstieg mitten in der Szene an der Lage, als liefe die Spur seit ihrem Anfang.
                // Arrangement (v1.20.165): eine Spur desselben Clips läuft weiter; jede andere steigt
                // an der Lage ihres Zyklus ein (Vorlauf `phaseLead` plus Einstieg in die Szene).
                if at >= 0 {
                    for t in q.tracks where t.slot >= 0 {
                        let rt = rtRuntimes + t.slot
                        // Weiterlauf nur mit Beleg (L3b, Codex 83-3): die Runtime hat den Puls direkt davor gespielt.
                        let played = rt.pointee.lastSession == rtSession && rt.pointee.lastPulse == pulse &- 1
                        // Fensterspuren (L3a/L3b) steigen in der Spurschleife beim ersten Puls in einem Bereich ein
                        // (`rtWindowSeq`); läuft ihr Clip lückenlos aus dem Vorgänger weiter, gilt sie hier schon als
                        // eingestiegen in ihren ersten Bereich.
                        if let w = t.window {
                            if t.continues, entry == 0, rt.pointee.epoch == t.epoch, played, w.spans.first?.from == 0 {
                                rt.pointee.windowActive = true
                                rt.pointee.windowSeq = rtWindowSeq
                                rt.pointee.windowSpan = 0
                            }
                            continue
                        }
                        if t.continues, entry == 0, rt.pointee.epoch == t.epoch, played || t.isAudioLoop { continue }
                        let elapsed = entry &+ t.phaseLead
                        rt.pointee = TrackRuntime(epoch: t.epoch)
                        rt.pointee.origin = pulse &- elapsed
                        guard elapsed > 0 else { continue }
                        Self.join(&rt.pointee, lane: t.lane, lastPulse: elapsed - 1, diceSeed: t.diceSeed)
                        rt.pointee.diceFixed = t.diceSeed != 0
                        // Eingefroren: „nicht hörbar“ — der Puls steigt mit Lage ein (`freezeStep`).
                        if case .frozen = t.lane.payload { rt.pointee.pingPongForward = false }
                    }
                }
            }
        }
        rtPattern = snap.pattern
        // Tempo dieses Pulses (Etappe 8a): erst nach dem Grenzentscheid — der angenommene Abschnitt (auch eine gehaltene
        // Linie) bestimmt es; es gilt ab diesem Puls für alle Wege und für den Abstand zum nächsten (`clockTick`).
        // Nur unter der zugelassenen INT-Quelle (R43-03): ein EXT-Tick, der noch eine INT-Fassung liest, folgt dem Master.
        // Abschnittstempo nur am Sitzungsbeginn und am vollzogenen Wechsel übernehmen (R43-04).
        let tempo: Double
        if rtExtSource {
            rtSectionTempo = 0
            // EXT-Tempo des Bundles (R65/R66): auch aus einem schon für INT veröffentlichten Bundle (Quellenwechsel im Gang).
            tempo = bundle.extBPM > 0 ? bundle.extBPM : bundle.bpm
        } else if !snapKnown {
            // Unbekannte gespielte Fassung (R51-03): nichts übernehmen, weder Tempo noch Löschen — das zuletzt bestätigte
            // Abschnittstempo gilt weiter, ohne eins das Projekttempo.
            tempo = rtSectionTempo > 0 ? rtSectionTempo : bundle.bpm
        } else if snap.bpm <= 0 {
            rtSectionTempo = 0
            tempo = bundle.bpm
        } else {
            if rtSectionTempo <= 0 || switched { rtSectionTempo = snap.bpm }
            tempo = rtSectionTempo
        }
        rtTickBPM = tempo
        #if DEBUG
        _tempoDecisions &+= 1
        #endif
        // Kartenkante nicht ausführbar (Codex 46 R46-01): erreicht ein Kartenlauf das Ende seines Laufs ohne vollzogenen
        // Wechsel (Horizont erschöpft, gehaltene Linie, verspäteter Plan), endet die Sitzung hier gemeinsam — auf der
        // letzten gültigen Zeitachse, mit eigenem Grund. Kein Beleg zeigt eine nicht ausgeführte Sollkante.
        // Maßgeblich ist die tatsächlich laufende Planstrecke (R47-01): der fällige nächste Wechsel bzw. das Horizontende
        // des Plans, den der Tick abspielt. Nur auf einer gehaltenen Linie (Plan unbekannt) das natürliche Laufende der
        // Fassung, mit dem Cycle-Ende nur bei einem Eintritt davor.
        if !songOver, !switched, bundle.tempoMap != 0 || bundle.strictEdges, bundle.songOn, rtSongBase >= 0 {
            var fault = false
            // Ein Bedienauftrag (Locate, Einstieg) ist keine Pflichtkante (R48-03): verspätet sichtbar, gilt die gespielte
            // Strecke bis zu ihrer eigenen Grenze; der Wechsel folgt am nächsten passenden Taktstrich (`rtPlanDelay`).
            // Auch ein mangels Slots abgeschnittener Bedienschritt (R49-02) bleibt einer.
            let operatorStep = !holding
                && (nextK >= 1 && nextK <= bundle.planCount && bundle.isJump(nextK)
                    || nextK == bundle.planCount &+ 1 && bundle.planEndIsOperator)   // Horizont vor dem Sprung (Codex 120-3)
            if !holding, !operatorStep {
                if nextK >= 1, nextK <= bundle.planCount {
                    let raw = bundle.switchPulse(nextK)
                    fault = raw >= 0 && pulse >= raw &+ rtPlanDelay        // fälliger Wechsel nicht vollzogen
                } else if nextK == bundle.planCount &+ 1, bundle.planEndPulse >= 0 {
                    fault = pulse >= bundle.planEndPulse &+ rtPlanDelay    // Horizont erschöpft
                }
            } else if !snapKnown {
                // Gespielte Fassung unbekannt (R49-02): Lage und Abschnitt passen nicht mehr sicher zur Karte — definierter
                // Ausgang ist das Fehlerende hier.
                fault = true
            } else {
                // Gespielte Fassung bekannt, Plan nicht maßgeblich (gehaltene Linie, Bedienschritt): ihr natürliches
                // Laufende. Ungefaltet: ein Lauf über die Loop-Naht zählt weiter (sein Ende liegt dann hinter der Stücklänge).
                let pos = rtSongBase &+ (pulse &- rtPhaseOrigin)
                var end = snap.songRunEnd
                if snap.songCycleEnd >= 0, rtRunEntryPos >= 0, rtRunEntryPos < snap.songCycleEnd,
                   end < 0 || snap.songCycleEnd < end { end = snap.songCycleEnd }
                fault = end >= 0 && pos >= end
            }
            if fault {
                songOver = true
                rtMapFault = true
                mapFaults.wrappingIncrement(ordering: .relaxed)
            }
        }
        // Performance aufnehmen: Beginn am Taktstrich, danach jeder Wechsel von Pattern oder Stumm-/Solo-Stand.
        // Kennung der gespielten Fassung (`snap`, auch aus einer Vorgängerlinie, R37-03); Auftrag je Aufnahme (R37-01).
        let perfKey = perfListen.load(ordering: .acquiring)
        if !songOver, perfKey != 0, UInt32(truncatingIfNeeded: perfKey >> 32) == rtSession {
            if rtPerfKey != perfKey { rtPerfKey = perfKey; rtPerfStarted = false }
            let rel0 = pulse &- rtOrigin
            let perfTempo = rtExtSource ? 0 : tempo     // gehörtes Tempo; unter EXT unbekannt (Schätzung)
            if !rtPerfStarted {
                // Beginn nur auf einer Pattern-Fassung mit Kennung (Szenen-Fassungen tragen keine, R38-05).
                if rel0 >= 0, rel0 % rtPulsesPerBar == 0, snap.perfStamp != 0 {
                    rtPerfStarted = true; rtPerfStamp = snap.perfStamp; rtPerfPattern = rtPattern; rtPerfTempo = perfTempo
                    perfReports.push(PerformanceReport(key: perfKey, pulse: pulse, host: outTime, pattern: rtPattern,
                                                       stamp: snap.perfStamp, start: true, bpm: perfTempo))
                }
            } else if rtPerfStamp != snap.perfStamp || rtPerfPattern != rtPattern || rtPerfTempo != perfTempo {
                rtPerfStamp = snap.perfStamp; rtPerfPattern = rtPattern; rtPerfTempo = perfTempo
                perfReports.push(PerformanceReport(key: perfKey, pulse: pulse, host: outTime, pattern: rtPattern,
                                                   stamp: snap.perfStamp, start: false, bpm: perfTempo))
            }
        }
        // Taktanker für Audio-Loops (v1.15.0): Takt n beginnt auf diesem Tick — gezählt ab dem
        // Ursprung des Abschnitts.
        let rel = pulse &- rtOrigin
        let barStart = !songOver && rel >= 0 && rel % rtPulsesPerBar == 0
        if barStart {
            // Lage im Stück (v1.20.167): ab dem Szenenanfang des Abschnitts, rundum im Loop.
            rtSongPulses = bundle.songPulses
            if !bundle.songOn { rtSongBase = -1 }         // Song im Lauf ausgeschaltet (R2-05)
        }
        // Gefaltete Songlage dieses Pulses, einmal nach dem Grenzentscheid (Architektur 12/2026 A5): Taktanker,
        // Songpuls-Beleg, Automation und lineare Spuren lesen dieselbe Zahl. −1 = keine Lage (kein Song-Lauf, am Endpuls
        // keine gefaltete Lage, Codex R9b-01). `songRun`: Lage und Song an — Bedingung der Song-Wege.
        let songPos = !songOver && rtSongBase >= 0 ? foldedSongPulse(pulse) : -1
        let songRun = songPos >= 0 && bundle.songOn
        // Ab dem Ende keine Taktanker mehr (Codex 45): die Vorgeschichte vor T bleibt für Blöcke vor T gültig.
        if barStart {
            out.barClock.publish(bar: rtBar0 &+ rel / rtPulsesPerBar, host: outTime,
                                 pulse: pulse, barPulses: rtPulsesPerBar,
                                 pulseTicks: tempo > 0 ? Int(AudioLoopCore.hostTicksPerSecond * 2.5 / tempo) : 0,
                                 songPulse: songPos)
        }
        // Host-Takt der Plug-ins (v1.17.2): Puls, Zeitpunkt, Tempo und Abschnitt — auf demselben
        // Zeitpunkt. Ab dem Endpuls kein Anker mehr: das Ende setzt der Tick selbst (unten);
        // spätere Ticks dürfen die Position nicht weiterbewegen (v1.17.6, Codex A17-01).
        if !songOver {
            let nk = rtActiveSerial &- bundle.serial &+ 1
            var nextPattern = -1, nextAt = -1
            if !holding, nk >= 1, nk <= bundle.planCount, let q = bundle.plannedSnapshot(nk) {
                nextPattern = q.pattern
                let raw = bundle.switchPulse(nk); nextAt = raw >= 0 ? raw &+ rtPlanDelay : raw
                // Überfälliger Wechsel (R6a, Countdown): der tatsächliche ist der nächste Taktstrich ab dort.
                if nextAt >= 0, nextAt <= pulse { nextAt &+= ((pulse &- nextAt) / rtPulsesPerBar &+ 1) &* rtPulsesPerBar }
            }
            out.hostSync.publish(pulse: pulse, host: outTime, bpm: tempo,
                                 section: HostSync.Section(meter: rtMeter, originPulse: rtOrigin,
                                                           originBar: rtBar0, activation: rtActivation,
                                                           pattern: rtPattern, nextPattern: nextPattern,
                                                           nextSwitchPulse: nextAt))
        }
        // Song-Puls-Beleg (Etappe 8a Schritt 3): jeder bestätigte Puls eines Song-Laufs, nach dem Grenzentscheid und
        // vor der Ausgabe. Art aus der ausgeführten Lage: Vorgänger + 1 ohne Wechsel = Puls, mit Wechsel = Abschnitt,
        // sonst (oder erzwungen) Sprung.
        if !songOver {
            if songRun {
                let sp = songPos
                let kind: SongPulseRecord.Kind
                if rtSPLast < 0 { kind = .entry }
                else if rtSPForceJump || sp != rtSPLast &+ 1 { kind = .jump; rtSPJump &+= 1 }
                else { kind = switched ? .section : .pulse }
                let ticks = AudioLoopCore.hostTicksPerSecond * 60.0 / (tempo * 24.0)
                let gap = kind != .entry && Self.spGap(outTime, rtSPLastHost, rtSPLastTicks)
                rtSPForceJump = false
                rtSPLast = sp; rtSPLastHost = outTime; rtSPLastTicks = ticks
                songPulseRing.push(session: rtSession, map: bundle.tempoMap, host: outTime, songPulse: sp,
                                   pulseTicks: ticks, kind: kind, jump: rtSPJump, gap: gap)
            } else {
                rtSPLast = -2; rtSPForceJump = false     // kein Song-Lauf: der nächste beginnt mit einem Einstieg
            }
        }
        // Songende (v1.14.0): ab `stopAtPulse` kein neuer Anschlag mehr; Main hält an.
        // Fällige Offs laufen weiter aus.
        if songOver {
            // Ende zur geplanten Zeit dieses Pulses, nicht zur Reaktionszeit von Main (Codex
            // H5): Loop-Fenster schließen hier, Main beendet die Taktanker auf `rtSongEndHost`.
            if !rtSongEndSignaled {
                rtSongEndSignaled = true   // einmal je Sitzung: Main merkt den Endpuls vor
                tickEndEdge.store(DoubleWord(first: UInt(outTime), second: UInt(rtSession) | 1 << 32), ordering: .sequentiallyConsistent)
                out.barClock.stop(at: outTime)            // lineare Spuren enden hier, nicht bei Main (R9b-01)
                // Endkante T: genau ein Endbeleg, danach keiner dieser Sitzung (Codex 45).
                if rtSPLast >= 0 {
                    songPulseRing.push(session: rtSession, map: bundle.tempoMap, host: outTime, songPulse: rtSPLast &+ 1,
                                       pulseTicks: 0, kind: rtMapFault ? .fault : .end, jump: rtSPJump,
                                       gap: Self.spGap(outTime, rtSPLastHost, rtSPLastTicks))
                    rtSPLast = -2
                } else if rtMapFault, bundle.songOn, rtSongBase >= 0 {
                    // Fehlerende schon am ersten Puls (R47-01): auch ohne Vorgänger ein unterscheidbarer Beleg.
                    songPulseRing.push(session: rtSession, map: bundle.tempoMap, host: outTime,
                                       songPulse: foldedSongPulse(pulse), pulseTicks: 0, kind: .fault, jump: rtSPJump)
                }
                for i in 0..<InstrumentRack.maxChannels {
                    out.loopCores[i]._withUnsafeGuaranteedRef { $0.closeWindow(at: outTime) }
                }
                // Abschluss aller Wege auf demselben Zeitpunkt, ohne Main (Codex V16-1):
                // klingende Noten (MIDI und Instrumente) enden spätestens jetzt, 0xFC folgt
                // 1 ns danach. Main hält später nur noch Anzeige und Transport an und sendet
                // für das Songende weder Flush noch ein zweites 0xFC.
                noteOut.endAllNotes(at: outTime)
                midi.sendStopRT(at: outTime &+ 1)
                // Kante für die Automationseingänge, bevor Main die Sitzung beendet (R27-02).
                // Nur solange diese Sitzung läuft und kein früheres Ende für sie steht (R28-01).
                let mark = DoubleWord(first: UInt(outTime), second: UInt(rtSession) | 1 << 32)
                var cur = sessionEndEdge.load(ordering: .sequentiallyConsistent)
                while !(cur.second == mark.second && cur.first <= mark.first) {
                    let tw = TransportWord(packed: transport.load(ordering: .sequentiallyConsistent))
                    guard tw.phase == .running, tw.session == rtSession else { break }
                    let (done, seen) = sessionEndEdge.compareExchange(expected: cur, desired: mark, ordering: .sequentiallyConsistent)
                    if done { break }
                    cur = seen
                }
                // Plug-in-Transport steht auf demselben Zeitpunkt (A17-01) — Main nur Nachbereitung.
                out.hostSync.end(at: outTime)
                // Automation (R18-01): Rückgabe an den Fader auf derselben Kante, ohne Main.
                if rtAutoRunning {
                    rtAutoRunning = false
                    releaseParams(bundle, at: outTime)
                    for a in bundle.automation where Self.autoRing(slot: a.slot, lane: a.lane) >= 0 {
                        out.automationRings[Self.autoRing(slot: a.slot, lane: a.lane)]._withUnsafeGuaranteedRef {
                            $0.push(host: outTime, value: 0, flags: .release, session: rtSession, epoch: a.epoch)
                        }
                    }
                }
                #if DEBUG
                _songEndStopCount &+= 1
                #endif
                rtSongEndHost.store(outTime, ordering: .relaxed)
                rtSongEnded.store(true, ordering: .releasing)
                if let rec = midiRecordLink.key() {     // Aufnahme endet auf T
                    rtRecordSeq &+= 1
                    midiRecordLink.records.push(MIDIPulseRecord(
                        seq: rtRecordSeq, key: rec.key, session: rtSession, activation: UInt32(truncatingIfNeeded: rtMusicActivation),
                        host: outTime, heard: recordHeard(rec, host: outTime, offset: nil), pulseMach: 0, pos: -1,
                        loopPulses: 0, kind: .end))
                }
            }
            displaySignal?.or(data: 1)
            noteOut.flushDueNoteOffs(upTo: tickTime)
            return true
        }
        let pulseDuration = 60.0 / (tempo * 24.0)
        let leftPulseDuration = rtLeftPulseDuration > 0 ? rtLeftPulseDuration : pulseDuration
        rtLeftPulseDuration = pulseDuration
        // Safety-Clamp-Boden je Ereignis (`nowSafe`, oben): greift nur noch für Ereignisse,
        // die die Overshoot-Korrektur oder ein negativer Spuroffset vor „jetzt + 1 ms" legt.

        // Audio-Loop-Fenster: ein Puls plus ein Viertel Reserve (Jitter externer Clock). Jeder
        // Kern, den dieser Tick nicht meldet (stumm, nicht im Pattern, anderer Ausgang),
        // schließt sein Fenster exakt auf tickTime — die Reserve reicht damit nie über eine
        // Mute-, Pattern- oder Songgrenze (Codex H5/T6).
        let loopSpan = HostTime.nanosToMachTime(UInt64(pulseDuration * 1.25 * 1_000_000_000))
        // Song im Lauf ausgeschaltet: Lage im Stück sofort aufgeben, nicht erst am Taktanker (R11b-03) — ein
        // Wiedereinschalten setzt sie erst am geplanten Einstieg neu.
        if !bundle.songOn { rtSongBase = -1 }
        // Solo-Menge dieses Pulses: Pattern-Spuren plus ein lineares Solo, solange lineare Spuren spielen können
        // (R11b-03). Gilt für alle Ausgaben dieses Ticks.
        let hasSolo = snap.hasSolo || (bundle.linearSolo && !songOver && bundle.songOn && rtSongBase >= 0)
        var loopMarked: UInt64 = 0          // ein Bit je Kanal (maxChannels ≤ 64)
        for trackSnap in snap.tracks where trackSnap.isAudioLoop {
            let muted = trackSnap.isMuted || (hasSolo && !trackSnap.isSolo)
            guard !muted, trackSnap.route >= 0, trackSnap.route < InstrumentRack.maxChannels else { continue }
            out.loopCores[trackSnap.route]._withUnsafeGuaranteedRef {
                $0.markActive(tickTime: outTime, spanTicks: loopSpan, epoch: trackSnap.routeEpoch)
            }
            loopMarked |= 1 << UInt64(trackSnap.route)
        }
        for i in 0..<InstrumentRack.maxChannels where loopMarked & (1 << UInt64(i)) == 0 {
            out.loopCores[i]._withUnsafeGuaranteedRef { $0.closeWindow(at: outTime) }
        }
        // Automation (v1.20.240, Vertrag nach Codex 18): Stützpunkte der Lautstärke an der Lage im Stück. Je Puls der
        // Wert am Pulsanfang; ein Schnitt (Einstieg, Sprung, Cycle, Song-Loop, neue Kurve, neue Sitzung) wird markiert —
        // die Stufe interpoliert nicht dorthin vor. Innerhalb eines Laufs bei Halte-Stufe zuerst der alte Wert 1 Hostick
        // davor; Punkte innerhalb des Pulses auf ihrer Zeit (höchstens 8, weitere gezählt). Endet der Song-Lauf (Song
        // aus, Songende), Rückgabe an den Fader zur Ausgabezeit dieses Pulses.
        retryParamReleases(bundle, at: outTime)
        if !bundle.automation.isEmpty || !bundle.paramAutomation.isEmpty || !bundle.ccAutomation.isEmpty || rtAutoRunning {
            if songRun {
                let sp = songPos
                let continuing = rtAutoRunning && rtAutoSession == rtSession
                let posCut = !continuing || rtAutoJump || sp != rtAutoLast &+ 1
                let prevPos = Double(rtAutoLast &+ 1)
                if !continuing { rtAutoPass &+= 1; if rtAutoPass == 0 { rtAutoPass = 1 } }
                rtAutoRunning = true; rtAutoSession = rtSession; rtAutoLast = sp; rtAutoJump = false
                let p0 = Double(sp)
                for a in bundle.automation where Self.autoRing(slot: a.slot, lane: a.lane) >= 0 {
                    let revCut = rtAutoRevs[Self.autoRing(slot: a.slot, lane: a.lane)] != a.revision
                    rtAutoRevs[Self.autoRing(slot: a.slot, lane: a.lane)] = a.revision
                    let cut = posCut || revCut
                    out.automationRings[Self.autoRing(slot: a.slot, lane: a.lane)]._withUnsafeGuaranteedRef { r in
                        let right = a.value(at: p0)
                        if !cut {
                            let left = a.value(at: p0, left: true)
                            if left != right, outTime > 1 { r.push(host: outTime &- 1, value: left, session: rtSession, epoch: a.epoch) }
                        } else if continuing, !revCut, outTime > 1 {
                            // Auslaufender Abschnitt bis zur Kante (Cycle, Sprung, Song-Loop): linker Grenzwert der
                            // alten Lage, danach der Schnitt (R19-08).
                            r.push(host: outTime &- 1, value: a.value(at: prevPos, left: true), session: rtSession, epoch: a.epoch)
                        }
                        r.push(host: outTime, value: right, flags: cut ? .cut : [], session: rtSession, epoch: a.epoch)
                        // Punkte innerhalb des Pulses: höchstens 8, der Rest gezählt; Arbeit fest begrenzt (R19-11).
                        var i = a.index(atOrBefore: p0) + 1, n = 0
                        while i < a.pulses.count, a.pulses[i] < p0 + 1 {
                            guard n < 8 else {
                                let rest = a.index(atOrBefore: p0 + 1 - 1e-9) - i + 1
                                r.dropped.wrappingIncrement(by: max(1, rest), ordering: .relaxed)
                                break
                            }
                            let t = HostTime.shifted(outTime, bySeconds: (a.pulses[i] - p0) * pulseDuration)
                            let l = a.value(at: a.pulses[i], left: true)
                            if l != a.values[i], t > 1 { r.push(host: t &- 1, value: l, session: rtSession, epoch: a.epoch) }
                            r.push(host: t, value: a.values[i], session: rtSession, epoch: a.epoch)
                            i += 1; n += 1
                        }
                    }
                }
                emitParams(bundle, p0: p0, cut: posCut, outTime: outTime, pulseDuration: pulseDuration)
                emitCC(bundle, sp: sp, cut: posCut, outTime: outTime)
            } else if rtAutoRunning {
                rtAutoRunning = false
                releaseParams(bundle, at: outTime)
                for a in bundle.automation where Self.autoRing(slot: a.slot, lane: a.lane) >= 0 {
                    out.automationRings[Self.autoRing(slot: a.slot, lane: a.lane)]._withUnsafeGuaranteedRef {
                        $0.push(host: outTime, value: 0, flags: .release, session: rtSession, epoch: a.epoch)
                    }
                }
            }
        }
        // MIDI-Aufnahme: je Puls genau ein Eintrag für die aufnehmende Spur (spielt / spielt nicht).
        let recKey = midiRecordLink.key()
        var recWritten = false
        var midiNotesThisTick = 0
        let recPulseMach = recKey == nil ? 0 : HostTime.nanosToMachTime(UInt64(pulseDuration * 1_000_000_000))
        rtTickSerial &+= 1
        // Lineare MIDI-Spuren (Etappe 5, v1.20.220): Ereignisse am Song-Puls dieses Pulses — dieselbe Lage wie die
        // Taktanker der linearen Audiospur. Ohne Song-Lauf und ab dem Songende nichts.
        if songRun, !bundle.linear.isEmpty {   // Song aus wirkt sofort (R11a-05)
            let sp = songPos
            if sp != rtLinearLast &+ 1 { rtLinearSegment &+= 1 }
            rtLinearLast = sp
            for lane in bundle.linear {
                // Aufnahme (Etappe 5b): Lage im Stück als Pulseintrag, auch wenn die Spur stumm ist (wie MIDI-Spuren).
                if let rec = recKey, !recWritten, lane.recordHi == rec.hi, lane.recordLo == rec.lo {
                    recWritten = true
                    rtRecordSeq &+= 1
                    midiRecordLink.records.push(MIDIPulseRecord(
                        seq: rtRecordSeq, key: rec.key, session: rtSession, activation: rtLinearSegment,
                        host: outTime, heard: recordHeard(rec, host: outTime, offset: 0), pulseMach: recPulseMach,
                        pos: Int32(truncatingIfNeeded: sp),
                        loopPulses: Int32(MIDITime.maxLinearTicks / MIDITime.ticksPerPulse), kind: .pulse))
                }
                if lane.isMuted || (hasSolo && !lane.isSolo) { continue }
                let events = lane.events
                var i = MIDIEventSnapshot.firstIndex(events, atOrAfter: sp)
                while i < events.count, events[i].pulse == sp {
                    let e = events[i]
                    i += 1
                    guard midiNotesThisTick < Self.maxMIDINotesPerTick else {
                        let rest = MIDIEventSnapshot.firstIndex(events, atOrAfter: sp &+ 1) - (i - 1)
                        tickBudgetDropped.wrappingIncrement(by: max(1, rest), ordering: .relaxed)
                        break
                    }
                    midiNotesThisTick += 1
                    let onRaw = HostTime.shifted(outTime, bySeconds: e.fraction * pulseDuration)
                    let onTime: MIDITimeStamp
                    if onRaw < nowSafe {
                        onTime = nowSafe
                        clampCountNotes.store(clampCountNotes.load(ordering: .relaxed) &+ 1, ordering: .relaxed)
                    } else {
                        onTime = onRaw
                    }
                    let seconds = max(0.005, e.durationPulses * pulseDuration)
                    let offTime = onTime + HostTime.nanosToMachTime(UInt64(seconds * 1_000_000_000))
                    noteOut.sendNote(route: lane.route, epoch: lane.routeEpoch, channel: lane.midiChannel, note: e.pitch,
                                     velocity: e.velocity, on: onTime, off: offTime, tie: false)
                }
            }
        }
        for trackIdx in snap.tracks.indices {
            let trackSnap = snap.tracks[trackIdx]
            if trackSnap.isAudioLoop { continue }   // keine Steps; Fenster oben gemeldet
            guard trackSnap.slot >= 0 else { continue }       // kein Runtime-Slot → stumm
            let runtime = rtRuntimes + trackSnap.slot

            // Bereiche im Abschnitt (Lineare Basis L3a/L3b): Lage im gespielten Abschnitt (Fensterabschnitte verschmelzen
            // nie). Außerhalb löst die Spur nichts aus; beim ersten Puls in einem Bereich steigt sie an der Lage ihres
            // Zyklus ein (auch mitten darin: Start, Sprung, Cycle, verspäteter Tick), ohne nachzuholen. Ohne Fenster bleibt
            // der Weg unverändert.
            var windowJoined = false
            if let w = trackSnap.window {
                let rel = pulse &- rtPhaseOrigin
                var span = -1
                var k = 0
                while k < w.spans.count {
                    if rel >= w.spans[k].from && rel < w.spans[k].to { span = k; break }
                    k += 1
                }
                let fresh = runtime.pointee.epoch != trackSnap.epoch
                let current = !fresh && runtime.pointee.windowSeq == rtWindowSeq
                if span < 0 {
                    // Aufnehmende Spur still außerhalb ihres Bereichs (L3b Teil 3): ihr Versatz gilt für den Eintrag ohne Lage.
                    if let rec = recKey, trackSnap.recordHi == rec.hi, trackSnap.recordLo == rec.lo {
                        if rtRecHeardKey != rec.key { rtRecHeardKey = rec.key; rtRecHeardLast = 0 }
                        rtRecOffset = trackSnap.timingOffset
                    }
                    // Lauflicht aus, wenn die Spur eben noch lief (in einem Bereich oder im vorigen Abschnitt).
                    if !current || runtime.pointee.windowActive, trackSnap.slot <= 255 {
                        displayBuffer.push(slot: UInt8(trackSnap.slot), stepIdx: 0,
                                           epoch: trackSnap.epoch, hostTime: tickTime, off: true)
                        displaySignal?.or(data: 1)
                    }
                    if fresh { runtime.pointee = TrackRuntime(epoch: trackSnap.epoch) }
                    runtime.pointee.windowActive = false
                    runtime.pointee.windowSeq = rtWindowSeq
                    continue
                }
                if !current || !runtime.pointee.windowActive || runtime.pointee.windowSpan != span {
                    let s = w.spans[span]
                    let elapsed = s.lead &+ (rel &- s.from)
                    runtime.pointee = TrackRuntime(epoch: trackSnap.epoch)
                    runtime.pointee.origin = pulse &- elapsed
                    if elapsed > 0 {
                        Self.join(&runtime.pointee, lane: trackSnap.lane, lastPulse: elapsed - 1, diceSeed: trackSnap.diceSeed)
                    }
                    runtime.pointee.diceFixed = trackSnap.diceSeed != 0
                    runtime.pointee.windowActive = true
                    runtime.pointee.windowSeq = rtWindowSeq
                    runtime.pointee.windowSpan = span
                    windowJoined = true
                }
            }

            // Slot wurde (neu) an diesen Track gebunden → frische Runtime. Mitten im Abschnitt
            // (neue Spur während der Wiedergabe, v1.20.2) steigt sie synchron ein: Zustand, als
            // liefe sie seit dem Abschnittsbeginn mit; dieser Tick zählt dann wie bei allen.
            var joined = windowJoined
            if runtime.pointee.epoch != trackSnap.epoch {
                runtime.pointee = TrackRuntime(epoch: trackSnap.epoch)
                runtime.pointee.origin = rtPhaseOrigin &- trackSnap.phaseLead
                let elapsed = pulse &- runtime.pointee.origin
                if elapsed > 0 {
                    Self.join(&runtime.pointee, lane: trackSnap.lane, lastPulse: elapsed - 1, diceSeed: trackSnap.diceSeed)
                    joined = true
                }
                runtime.pointee.diceFixed = trackSnap.diceSeed != 0
            }
            runtime.pointee.lastPulse = pulse          // Beleg für den Weiterlauf am nächsten Wechsel (L3b)
            runtime.pointee.lastSession = rtSession
            // Würfelart im Lauf umgeschaltet (R9z-03): Zufallsrichtung steigt am Ursprung ihres Zyklus neu ein, damit
            // Raster und Würfelnummer sofort zu „fest“ bzw. „lebendig“ passen.
            if !joined { Self.followDiceMode(&runtime.pointee, trackSnap, pulse: pulse) }
            // Quellspur eines eingefrorenen Kanals (v1.20.209): ihren tatsächlichen Ursprung melden. Sie steht im
            // Snapshot vor der Freeze-Spur; laufen mehrere in verschiedener Lage, passt kein Take.
            if trackSnap.feedsFreeze, trackSnap.route >= 0, trackSnap.route < InstrumentRack.maxChannels {
                let src = rtFreezeSrc + trackSnap.route
                if src.pointee.serial != rtTickSerial {
                    src.pointee = FreezeSource(serial: rtTickSerial, origin: runtime.pointee.origin, mixed: false)
                } else if src.pointee.origin != runtime.pointee.origin { src.pointee.mixed = true }
            }
            // Eingefrorener Kanal (v1.20.113): wie eine MIDI-Spur eine Schleife in Pulsen; gemeldet
            // wird nur ihr Beginn (mit Vorlauf), ein Einstieg mitten darin (neue Spur, Ende von
            // Stumm/Solo) mit Lage, und „aus“ beim Verstummen. `pingPongForward` = war hörbar.
            if case let .frozen(loopPulses, pat, preroll) = trackSnap.lane.payload {
                // Lage der laufenden Quellspuren (v1.20.209, R9zd/R9ze/R9zf): der Take folgt ihrem tatsächlichen
                // Ursprung statt einer Vorausrechnung auf Main; weicht er ab, steigt er dort mit Lage neu ein.
                var mixed = false
                if trackSnap.route >= 0, trackSnap.route < InstrumentRack.maxChannels {
                    let f = Self.followSources(origin: &runtime.pointee.origin, rtFreezeSrc[trackSnap.route], serial: rtTickSerial)
                    mixed = f.mixed; if f.moved { joined = true }
                }
                if mixed {
                    freezeMixedEpoch[trackSnap.route].store(trackSnap.routeEpoch, ordering: .relaxed)
                    freezeMixed.loadThenBitwiseOr(with: 1 << UInt64(trackSnap.route), ordering: .releasing)
                    displaySignal?.or(data: 1)
                }
                // Bleibt diese Freeze-Spur stumm, während auf der Route noch eine Stimme klingt, die sie selbst nicht
                // schneidet (andere Freeze-Spur oder beim Sprung zurückgesetzte Runtime, R9zh-02/R9zi-02): hier
                // schneiden. Beginnt eine neue Stimme, ersetzt ihr Start die alte (kein Schnitt — er träfe sonst auch
                // eine mit Vorlauf früher gestartete neue Stimme, R9zi-01).
                let willMute = trackSnap.isMuted || (hasSolo && !trackSnap.isSolo) || mixed
                if willMute, trackSnap.route >= 0, trackSnap.route < InstrumentRack.maxChannels {
                    let o = rtFreezeOut[trackSnap.route]
                    let selfCuts = runtime.pointee.pingPongForward && o.slot == trackSnap.slot && o.slotEpoch == trackSnap.epoch
                    if o.audible, !selfCuts {
                        let ok = out.freezeCores[trackSnap.route]._withUnsafeGuaranteedRef { $0.pushCut(at: outTime, epoch: o.epoch) }
                        if !ok { rtFreezeOut[trackSnap.route].pendingCut = true; rtFreezeOut[trackSnap.route].pendingEpoch = o.epoch }
                        if o.slot >= 0, o.slot < Self.runtimeSlotCount, rtRuntimes[o.slot].epoch == o.slotEpoch {
                            rtRuntimes[o.slot].pingPongForward = false
                        }
                        rtFreezeOut[trackSnap.route].audible = false
                    }
                }
                let pos = Self.loopPosition(pulse: pulse, origin: runtime.pointee.origin, loopPulses: loopPulses)
                runtime.pointee.armed = false
                runtime.pointee.currentStep = 0
                runtime.pointee.pulseAccumulator = Double(pos)
                guard trackSnap.route >= 0, trackSnap.route < InstrumentRack.maxChannels else { continue }
                let muted = willMute
                let accumulator = runtime.pointee.pulseAccumulator
                runtime.pointee.pingPongForward = out.freezeCores[trackSnap.route]._withUnsafeGuaranteedRef { core in
                    Self.freezeStep(muted: muted, atLoopStart: pos == 0, joined: joined,
                                    wasAudible: runtime.pointee.pingPongForward,
                                    cut: { core.pushCut(at: outTime, epoch: trackSnap.routeEpoch) },
                                    start: { fromStart in
                        if fromStart {
                            var at = HostTime.shifted(outTime, bySeconds: -preroll)
                            if at < nowSafe { at = nowSafe }
                            return core.pushStart(pattern: pat, value: -1, at: at, epoch: trackSnap.routeEpoch)
                        }
                        return core.pushStart(pattern: pat, value: Float(accumulator), at: outTime, epoch: trackSnap.routeEpoch)
                    })
                }
                let prev = rtFreezeOut[trackSnap.route]
                rtFreezeOut[trackSnap.route] = FreezeOut(serial: rtTickSerial, epoch: trackSnap.routeEpoch, slot: trackSnap.slot,
                                                         slotEpoch: trackSnap.epoch, audible: runtime.pointee.pingPongForward,
                                                         pendingCut: prev.pendingCut, pendingEpoch: prev.pendingEpoch)
                continue
            }
            // MIDI-Spur (v1.20.93): ein Step = die Schleife; der Akkumulator ist die Lage in Pulsen.
            // Jeder Puls spielt die Noten, die auf ihm beginnen (binäre Suche, keine Allokation).
            if case let .midi(events, loopPulses) = trackSnap.lane.payload {
                // Lage = Abschnittszeit modulo Schleife (R28-09): dieselbe Regel für Start, Einstieg
                // einer neuen Spur und eine Längenänderung während der Wiedergabe.
                let pos = Self.loopPosition(pulse: pulse, origin: runtime.pointee.origin, loopPulses: loopPulses)
                runtime.pointee.armed = false
                runtime.pointee.currentStep = 0
                runtime.pointee.pulseAccumulator = Double(pos)
                if let rec = recKey, !recWritten, trackSnap.recordHi == rec.hi, trackSnap.recordLo == rec.lo {
                    // Aufnahme (v1.20.102): Puls der aufnehmenden Spur mit Lage, Klangzeit und Dauer.
                    recWritten = true
                    rtRecordSeq &+= 1
                    midiRecordLink.records.push(MIDIPulseRecord(
                        seq: rtRecordSeq, key: rec.key, session: rtSession, activation: UInt32(truncatingIfNeeded: rtMusicActivation),
                        host: outTime, heard: recordHeard(rec, host: outTime, offset: trackSnap.timingOffset),
                        pulseMach: recPulseMach, pos: Int32(pos), loopPulses: Int32(loopPulses), kind: .pulse,
                        origin: runtime.pointee.origin,
                        span: Int32(truncatingIfNeeded: runtime.pointee.windowSpan)))
                }
                // Anzeige: Viertel in der Schleife (höchstens 255), nur auf Viertelgrenzen.
                if pos % MIDITime.pulsesPerQuarter == 0, trackSnap.slot <= 255 {
                    displayBuffer.push(slot: UInt8(trackSnap.slot), stepIdx: UInt8(min(255, pos / MIDITime.pulsesPerQuarter)),
                                       epoch: trackSnap.epoch, hostTime: tickTime)
                    displaySignal?.or(data: 1)
                }
                let muted = trackSnap.isMuted || (hasSolo && !trackSnap.isSolo)
                guard !muted, !events.isEmpty else { continue }
                var i = MIDIEventSnapshot.firstIndex(events, atOrAfter: pos)
                // Anzeige: Töne dieses Pulses gesammelt, je acht ein Eintrag (R28-05).
                var fired = FiredNotes()
                var firedOff: UInt16 = 0
                var firedBatches = 0
                let firedTag = UInt8(truncatingIfNeeded: pulse % 127 + 1)
                while i < events.count, events[i].pulse == pos {
                    let e = events[i]
                    i += 1
                    guard midiNotesThisTick < Self.maxMIDINotesPerTick else {
                        // Rest dieses Pulses einmal zählen, nicht je Ereignis (R29b-09).
                        let rest = MIDIEventSnapshot.firstIndex(events, atOrAfter: pos &+ 1) - (i - 1)
                        tickBudgetDropped.wrappingIncrement(by: max(1, rest), ordering: .relaxed)
                        break
                    }
                    midiNotesThisTick += 1
                    let onRaw = HostTime.shifted(outTime, bySeconds: trackSnap.timingOffset + e.fraction * pulseDuration)
                    let onTime: MIDITimeStamp
                    if onRaw < nowSafe {
                        onTime = nowSafe
                        clampCountNotes.store(clampCountNotes.load(ordering: .relaxed) &+ 1, ordering: .relaxed)
                    } else {
                        onTime = onRaw
                    }
                    let seconds = max(0.005, e.durationPulses * pulseDuration)
                    let offTime = onTime + HostTime.nanosToMachTime(UInt64(seconds * 1_000_000_000))
                    noteOut.sendNote(route: trackSnap.route, epoch: trackSnap.routeEpoch,
                                     channel: trackSnap.midiChannel, note: e.pitch,
                                     velocity: e.velocity, on: onTime, off: offTime, tie: false)
                    if trackSnap.slot <= 255 {
                        fired.add(e.pitch)
                        firedOff = max(firedOff, HostTime.displayDelayMs(from: outTime, to: offTime))
                        if fired.isFull {
                            if engineEventBuffer.pushNotesFired(slot: UInt8(trackSnap.slot), epoch: trackSnap.epoch,
                                                                batch: fired, offDelayMs: firedOff, continued: firedBatches > 0,
                                                                pulseTag: firedTag) { firedBatches += 1 }
                            fired = FiredNotes(); firedOff = 0
                        }
                    }
                }
                if trackSnap.slot <= 255, fired.count > 0 {
                    _ = engineEventBuffer.pushNotesFired(slot: UInt8(trackSnap.slot), epoch: trackSnap.epoch,
                                                         batch: fired, offDelayMs: firedOff, continued: firedBatches > 0,
                                                         pulseTag: firedTag)
                }
                continue
            }
            if runtime.pointee.armed {
                // Erster Tick einer frischen Runtime: Step sofort auslösen (Akkumulator 0).
                runtime.pointee.armed = false
            } else {
                runtime.pointee.pulseAccumulator += 1.0
                // Länge des klingenden Steps (Gruppe: je Step verschieden, v1.18.30).
                let pps = trackSnap.lane.pulses(ofStep: Self.gridStep(runtime.pointee, trackSnap))
                // Grenze im Rundungsabstand gilt als erreicht — dieselbe Regel wie `join` und Export (R9y-02).
                guard runtime.pointee.pulseAccumulator + Self.boundaryEpsilon >= pps else { continue }
                runtime.pointee.pulseAccumulator -= pps
            }

            // T2 — Overshoot-Korrektur: exakter Schritt-Timestamp statt Tick-Timestamp.
            //
            // Nach der Subtraktion enthält pulseAccumulator den Überschuss in [0, 1) Ticks:
            // wie viele Bruchteile eines Ticks der ideale Schrittzeitpunkt VOR tickTime lag.
            // Ohne Korrektur landen alle MIDI-Events auf dem nächsten ganzzahligen Tick,
            // was bei nicht-ganzzahligen pulsesPerStep (z.B. 4:5 → pps=4.8) ein hörbares
            // Muster erzeugt (5,5,5,5,4 Ticks statt gleichmäßig 4.8).
            //
            // Für ganzzahlige Verhältnisse (pps = 6.0, 4.0 …) ist der Überschuss immer 0.0
            // → exactStepTime == tickTime → kein Behavior-Change.
            //
            // Vorlauf-Vertrag: Overshoot < 1 Tick-Intervall. Die ClockSource gibt jeden Tick
            // ein volles Intervall + emitMargin vor seinem Zeitpunkt aus — exactStepTime liegt
            // damit immer mindestens emitMargin in der Zukunft. Externer Clock: Safety-Clamp
            // greift falls nötig.
            let overshootNS    = max(0, runtime.pointee.pulseAccumulator) * leftPulseDuration * 1_000_000_000   // vor dem Puls (B3)
            let overshootMach  = HostTime.nanosToMachTime(UInt64(overshootNS))
            let exactStepTime  = outTime > overshootMach ? outTime - overshootMach : outTime

            let stepIdx  = Self.advance(&runtime.pointee, snap: trackSnap, rng: &rtRandom)
            let gridIdx  = Self.gridStep(runtime.pointee, trackSnap)      // Länge des Rasterplatzes (R9x-02)

            // displayStep: Feedback an UI via Ring-Buffer → displaySignal (Main-Thread).
            // Kein DispatchQueue.main.async mehr — kein Alloc, kein Dispatch-Overhead.
            // Arch-Slice-18: hostTime = tickTime (MIDITimeStamp, future-scheduled).
            // tickTime liegt auf dem additiven Raster der Clock-Quelle — mathematisch uniform.
            // Der Drain plant asyncAfter(deadline: tickTime) → Step-Cursor wechselt exakt
            // zum musikalischen Zeitpunkt statt zur nächsten Callback-Grenze.
            if trackSnap.slot <= 255, stepIdx <= 255 {
                displayBuffer.push(slot: UInt8(trackSnap.slot), stepIdx: UInt8(stepIdx),
                                   epoch: trackSnap.epoch, hostTime: tickTime)
                displaySignal?.or(data: 1)  // Event-basierter Trigger → Main-Thread drain
            }

            let effectiveMute = trackSnap.isMuted || (hasSolo && !trackSnap.isSolo)
            guard !effectiveMute else { continue }

            // Lane-Kind-Dispatch (CC-Lane Slice 1): Step-Zweig bleibt strukturell
            // unverändert; CC-Zweig ist ein eigener, kleinerer Pfad.
            // Lane Slice 6: Switch auf typsichere Payload-Union statt auf `kind`.
            // Sentinel-Guards gegen leere Step-/CC-Arrays entfallen — der Compiler
            // garantiert, dass jeder Zweig nur die ihm zustehenden Felder sieht.
            switch trackSnap.lane.payload {
            case let .cc(ccValues, ccNumber, ccIsMuted):
                guard !ccIsMuted else { continue }
                guard stepIdx < ccValues.count else { continue }

                let stepDuration = trackSnap.lane.pulses(ofStep: gridIdx) * pulseDuration
                let isOddStep    = (stepIdx % 2 == 1)
                let swingDelay   = isOddStep
                    ? stepDuration * ((bundle.swing / 100.0) - 0.5) * 0.66
                    : 0.0
                let offset = trackSnap.timingOffset

                // Vorzeichenbehaftet (v1.15.2, Codex T8): ein negativer Spuroffset zieht vor;
                // begrenzt wird erst an der echten Frist `nowSafe`.
                let ccTimeRaw  = HostTime.shifted(exactStepTime, bySeconds: swingDelay + offset)
                let ccTime: MIDITimeStamp
                if ccTimeRaw < nowSafe {
                    ccTime = nowSafe
                    clampCountNotes.store(clampCountNotes.load(ordering: .relaxed) &+ 1, ordering: .relaxed)
                } else {
                    ccTime = ccTimeRaw
                }
                if trackSnap.ccUnresolved {
                    // Gewähltes Parameterziel nicht verfügbar: nichts senden (kein Ersatz-CC).
                } else if trackSnap.route >= 0, let p = trackSnap.parameter {
                    let v = p.min + (p.max - p.min) * Float(ccValues[stepIdx]) / 127
                    if p.queue >= 0 {
                        // Effekt im Kanal (v1.17.1): eigene Warteschlange und Belegung.
                        out.effectQueues[p.queue]._withUnsafeGuaranteedRef {
                            _ = $0.pushParameterFromTick(address: p.address, value: v, at: ccTime, epoch: p.epoch)
                        }
                    } else {
                        out.queues[trackSnap.route]._withUnsafeGuaranteedRef {
                            _ = $0.pushParameterFromTick(address: p.address, value: v, at: ccTime,
                                                         epoch: trackSnap.routeEpoch)
                        }
                    }
                } else {
                    noteOut.outCC(route:   trackSnap.route,
                          epoch:   trackSnap.routeEpoch,
                          channel: trackSnap.midiChannel,
                          number:  ccNumber,
                          value:   ccValues[stepIdx],
                          at:      ccTime)
                }
                continue   // CC-Lane feuert keine Notes / Ratchets

            case .step:
                break   // Step-Pfad nachstehend
            case .midi, .frozen:
                continue   // oben behandelt
            }

            // Step-Payload auspacken für den nachstehenden, strukturell unveränderten
            // Step-Pfad. `guard case let` ist minimal-invasiv: nur 2 Identifier-
            // Ersetzungen (`trackSnap.lane.steps` → `laneSteps`), sonst keine
            // Änderung an der bestehenden Step-Logik.
            guard case let .step(laneSteps) = trackSnap.lane.payload else { continue }
            guard stepIdx < laneSteps.count else { continue }

            let step = laneSteps[stepIdx]
            guard step.isActive else { continue }
            // Halten: kein Anschlag; der vorherige Step hat seine Dauer schon um diesen
            // Step verlängert (holdSpan).
            guard !step.isHold else { continue }
            // RT-4b: RT-sicherer PRNG statt Double.random (SystemRandomNumberGenerator).
            // Feste Würfelart (v1.20.199): eigener Generator für diesen Step (Nr. `fired − 1`), Reihenfolge der
            // Würfe wie im Export (Wahrscheinlichkeit, dann je Anschlag Zeit und Anschlag).
            let fixedDice = trackSnap.diceSeed != 0
            var stepDice = RTRandom.keyed(trackSnap.diceSeed, runtime.pointee.fired &- 1, 2)
            guard (fixedDice ? stepDice.nextUnitDouble() : rtRandom.nextUnitDouble()) <= step.probability else { continue }

            let stepDuration = trackSnap.lane.pulses(ofStep: gridIdx) * pulseDuration
            let isOddStep    = (stepIdx % 2 == 1)
            let swingDelay   = isOddStep
                ? stepDuration * ((bundle.swing / 100.0) - 0.5) * 0.66
                : 0.0
            let offset = trackSnap.timingOffset

            // Step-Lane-Purify (P2/P3): Step-Lanes senden keine CCs — CC-Verläufe
            // laufen ausschließlich über CC-Lanes (LaneKind.cc). Track/Step
            // tragen seit P3 (v1.11.0) keine Legacy-CC-Felder mehr.

            // Drone: ein Anschlag, kein Ratchet; die Note hält einen ganzen Durchlauf.
            let isDrone       = step.isDrone
            let holdSteps     = Double(step.holdSpan)
            let ratchets      = (isDrone || step.holdSpan > 0) ? 1 : step.ratchet.rawValue
            let rInterval     = stepDuration / Double(ratchets)
            // Halten über folgende Steps (vorwärts, wie `holdSpan`); Drone: ganzer Durchlauf.
            var heldPulses = 0.0
            if step.holdSpan > 0 {
                for j in 1...step.holdSpan { heldPulses += trackSnap.lane.pulses(ofStep: stepIdx + j) }
            }
            let cycleSeconds  = trackSnap.lane.cyclePulses() * pulseDuration
            let capturedNotes = step.notes
            let capturedVel   = step.velocity
            let capturedCh    = trackSnap.midiChannel
            let capturedGate  = step.gate

            // Human Feel (v1.20.114): Nudge je Step, Humanize je Anschlag (Tick-eigener PRNG, nur wenn
            // eingeschaltet — sonst bleibt die Zufallsfolge unverändert). Früher als der Spurversatz-
            // Vorlauf (`maxTimingOffset`) vor dem Step geht nicht.
            // Früher als der Step: im Tempo links der Kante (B3); innerhalb eines Abschnitts gleich.
            let nudgeDelay = step.nudge < 0
                ? step.nudge * trackSnap.lane.pulses(ofStep: gridIdx) * leftPulseDuration
                : step.nudge * stepDuration
            for r in 0..<ratchets {
                var human = 0.0
                if trackSnap.humanTime > 0 {
                    human = ((fixedDice ? stepDice.nextUnitDouble() : rtRandom.nextUnitDouble()) * 2 - 1) * trackSnap.humanTime
                }
                var capturedVel = capturedVel
                if trackSnap.humanVelocity > 0 {
                    let u = fixedDice ? stepDice.nextUnitDouble() : rtRandom.nextUnitDouble()
                    let dv = Int(((u * 2 - 1) * Double(trackSnap.humanVelocity)).rounded())
                    capturedVel = max(1, min(127, capturedVel + dv))
                }
                let feel = max(-TrackData.maxTimingOffset, offset + nudgeDelay + human)
                let onDelay  = swingDelay + feel + Double(r) * rInterval   // vorzeichenbehaftet (T8)
                let isChord  = capturedNotes.count > 1
                let effectiveGate = ratchets > 1 ? min(capturedGate, 1.0) :
                                    isChord      ? max(capturedGate, 0.5)  : capturedGate
                // Gehaltene Steps: volle eigene Länge plus jede Halte-Step-Länge (bei „Gruppe"
                // die Längen der folgenden Steps), der letzte Abschnitt mit dem Gate dieses
                // Steps (höchstens legato).
                let heldSeconds = holdSteps > 0
                    ? heldPulses * pulseDuration + rInterval * min(effectiveGate, 1.0)
                    : rInterval * effectiveGate

                let onTimeRaw = HostTime.shifted(exactStepTime, bySeconds: onDelay)
                let onTime: MIDITimeStamp
                let offTime: MIDITimeStamp
                if onTimeRaw < nowSafe {
                    onTime = nowSafe
                    clampCountNotes.store(clampCountNotes.load(ordering: .relaxed) &+ 1, ordering: .relaxed)
                } else {
                    onTime = onTimeRaw
                }
                // offTime: Gate-Dauer relativ zu onTime (nach Clamp), nicht zu tickTime.
                // Garantiert korrekte Gate-Länge auch wenn der Safety-Clamp greift.
                // Drone: Dauer = ganzer Durchlauf der Spur + ein halber Step. Der Überhang hält
                // das Off im Buch, bis derselbe Step wieder fällig ist — `sendNote(tie:)`
                // verlängert dann, statt neu anzuschlagen. Bleibt der Step aus (deaktiviert,
                // Wahrscheinlichkeit, andere Richtung), endet der Ton einen halben Step später.
                let gateSeconds = isDrone
                    ? cycleSeconds + stepDuration * 0.5
                    : max(0.010, heldSeconds)
                let gateDurationMach = HostTime.nanosToMachTime(UInt64(gateSeconds * 1_000_000_000))
                offTime = onTime + gateDurationMach

                for note in capturedNotes {
                    noteOut.sendNote(route: trackSnap.route, epoch: trackSnap.routeEpoch,
                             channel: capturedCh, note: note,
                             velocity: capturedVel, on: onTime, off: offTime, tie: isDrone)
                }

                if r == ratchets - 1 {
                    // A2: RT-sicher über EngineEventBuffer statt DispatchQueue.main.async.
                    // Anzeigeverzögerung aus dem tatsächlichen Off-Zeitpunkt, beidseitig begrenzt
                    // (Codex R28-01: kurzes Gate + negativer Spurversatz ergab einen negativen Wert).
                    let offDelayMs = HostTime.displayDelayMs(from: exactStepTime, to: offTime)
                    // Slot + Epoche statt Index (Codex AR-01): Main ordnet die Noten der
                    // Spur-Identität zu, auch wenn sich die Spurliste inzwischen verschoben hat.
                    if trackSnap.slot <= 255 {
                        engineEventBuffer.pushNotesFired(
                            slot:       UInt8(trackSnap.slot),
                            epoch:      trackSnap.epoch,
                            notes:      capturedNotes,
                            offDelayMs: offDelayMs)
                    }
                }
            }
        }

        // Freeze-Spur in diesem Tick nicht mehr da (Pattern ohne Take, R9zg-02): hörbare Stimme schneiden und die Runtime
        // als „nicht hörbar“ markieren, damit eine Rückkehr wieder startet.
        for r in 0..<InstrumentRack.maxChannels where rtFreezeOut[r].pendingCut {
            // Nachgelieferter Schnitt (R9zi-02); beginnt auf der Route gerade eine Stimme, hat ihr Start die alte ersetzt.
            if rtFreezeOut[r].audible && rtFreezeOut[r].serial == rtTickSerial { rtFreezeOut[r].pendingCut = false; continue }
            let e = rtFreezeOut[r].pendingEpoch
            if out.freezeCores[r]._withUnsafeGuaranteedRef({ $0.pushCut(at: outTime, epoch: e) }) { rtFreezeOut[r].pendingCut = false }
        }
        for r in 0..<InstrumentRack.maxChannels where rtFreezeOut[r].audible && rtFreezeOut[r].serial != rtTickSerial {
            let o = rtFreezeOut[r]
            if out.freezeCores[r]._withUnsafeGuaranteedRef({ $0.pushCut(at: outTime, epoch: o.epoch) }) {
                rtFreezeOut[r].audible = false
                if o.slot >= 0, o.slot < Self.runtimeSlotCount, rtRuntimes[o.slot].epoch == o.slotEpoch {
                    rtRuntimes[o.slot].pingPongForward = false
                }
            }
        }

        if let rec = recKey, !recWritten {
            rtRecordSeq &+= 1
            midiRecordLink.records.push(MIDIPulseRecord(
                seq: rtRecordSeq, key: rec.key, session: rtSession, activation: UInt32(truncatingIfNeeded: rtMusicActivation),
                host: outTime, heard: recordHeard(rec, host: outTime, offset: nil), pulseMach: recPulseMach, pos: -1,
                loopPulses: 0, kind: .pulse))
        }
        // Nach allen Ons dieses Ticks: Offs ausgeben, die bis zum Tick-Zeitpunkt fällig sind.
        noteOut.flushDueNoteOffs(upTo: tickTime)
        return true
    }

    /// Empfängt jeden 24-PPQ-Tick der ClockSource.
    ///
    /// ⚠️ RT-Pflicht: Diese Methode läuft auf dem Clock-Thread (Echtzeit).
    ///   — keine Heap-Allokationen
    ///   — kein blockierender Lock
    ///   — kein DispatchQueue.main.async
    /// Rückgabe: Tempo des eben zugelassenen Pulses, also des Abstands bis zum nächsten Tick (0 = nicht
    /// zugelassen; dann rechnet die Clock mit ihrem Startwert weiter). Eine Autorität für die Pulsstrecke: der
    /// Snapshot, den auch Noten, Anker und Host-Lage dieses Pulses nutzen (Etappe 8a, Codex 35 B1).
    @discardableResult
    func clockTick(token: UInt32, at timestamp: MIDITimeStamp) -> ClockReply {
        // RT-1a/v1.20.0: Ein verspäteter Tick nach INT→EXT (audioClock.stop() wartet nicht auf
        // den Clock-Thread) darf weder den internen Step fortschreiben NOCH 0xF8 senden. Der
        // Zutritt prüft Quelle INT und das Token dieses ClockSource-Laufs.
        // Tick-Zutritt umschließt Step-Advance UND die Clock-/Start-Sends dieses Ticks:
        // ein Stopp kann nicht zwischen beidem durchgreifen.
        guard enterTick(.int(token)) else { return .rejected }
        defer { exitTick() }
        // 1. Step-Advance. S01: ohne erwerbbaren Snapshot ist der Gesamttick
        //    abgebrochen — dann auch KEIN 0xF8/0xFA (kein alleiniger Clock-Send,
        //    Steps und Clock verlieren denselben Puls). midiStartPending bleibt
        //    gesetzt und geht mit dem nächsten vollständigen Tick raus.
        guard advanceSteps(tickTime: timestamp) else { return .rejected }
        // 2. Ausgehende MIDI-Clock 0xF8 (nur INT — hier garantiert, s. Guard oben).
        //    v1.15.2 (Codex T2): ein verspäteter Tick wird um dieselbe Verschiebung wie seine
        //    Noten und Taktanker später gesendet, nicht verworfen — ein pulszählender
        //    Empfänger verliert sonst dauerhaft seine Taktposition. Die ClockSource verankert
        //    nach mehr als zwei Intervallen Rückstand neu; mehr als zwei eng aufeinander
        //    folgende Pulse entstehen dadurch nicht. `clampCountClock` zählt verschobene Pulse.
        let shift = rtLastLateShift
        if shift > 0 { clampCountClock.store(clampCountClock.load(ordering: .relaxed) &+ 1, ordering: .relaxed) }
        let safeTickTime = timestamp &+ shift
        // Arch-Slice-16b: 0xFA (MIDI Start) mit dem ersten 0xF8 senden.
        //
        // Hintergrund: play() sendet 0xFA traditionell sofort. Der erste 0xF8 kommt
        // aber erst um den Tick-Vorlauf später. Das externe Gerät resettet seinen
        // Arp/Clock bei 0xFA (Beat 1 = jetzt) → beim ersten 0xF8 "resync-ruckeln".
        //
        // Fix: midiStartPending wird in play() auf true gesetzt (statt midi.start()).
        // Beim ersten non-clamped clockTick() wird 0xFA atomar gelesen und mit
        // demselben Future-Timestamp wie 0xF8 gesendet.
        //
        // 0xFA wird 1 ns vor 0xF8 eingeplant, damit CoreMIDI die Reihenfolge einhält.
        // Musikalisch absolut irrelevant; stellt sicher, dass der Empfänger zuerst
        // den Start-Befehl sieht, bevor der erste Clock-Puls ankommt.
        //
        // RT-sicher: midiStartPending.exchange ist ein einzelner atomarer Read+Clear.
        // midi.sendStartRT nutzt sendRTSafe (stack-only, keine Allokation).
        if midiStartPending.exchange(false, ordering: .acquiringAndReleasing) {
            let startTS = safeTickTime > 0 ? safeTickTime - 1 : safeTickTime
            #if DEBUG
            _s01StartSendCount &+= 1
            #endif
            midi.sendStartRT(at: startTS)
            rtOwnStart.store(1 << 32 | UInt64(rtSession), ordering: .releasing)
        }
        // Songende: letztes F8 auf dem Endpuls T (FC folgt bei T+1), danach keines mehr, auch wenn Main später
        // nachzieht (R43-06).
        if rtClockEnded { return ClockReply(bpm: rtTickBPM, shift: shift) }
        if rtSongEndSignaled { rtClockEnded = true }
        #if DEBUG
        _s01ClockSendCount &+= 1
        #endif
        midi.sendClock(at: safeTickTime)
        return ClockReply(bpm: rtTickBPM, shift: shift)
    }
}
