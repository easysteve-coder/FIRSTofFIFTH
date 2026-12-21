import Foundation

// MARK: - PlaybackSnapshot
//
// Unveränderliche Datenstrukturen für den Tick-Thread.
// Der Tick-Thread liest ausschließlich aus diesen Structs —
// niemals direkt aus Track oder Pattern.
//
// Lifecycle:
//   buildPatternSnapshot() wird NUR auf dem Main-Thread aufgerufen.
//   Der Tick-Thread greift pro Tick via PlaybackStateBundle auf den Snapshot zu.
//
// ═══════════════════════════════════════════════════════════════════════════════
// D9 — DESIGN-INVARIANTE: SNAPSHOT-IMMUTABILITY NACH PUBLISH
// ═══════════════════════════════════════════════════════════════════════════════
//
// Alle Snapshot-Typen (StepSnapshot, TrackSnapshot, PatternSnapshot,
// PlaybackStateBundle, PlaybackBundleBox) sind nach dem Publish VOLLSTÄNDIG
// unveränderlich. Das ist keine Konvention — es ist eine strukturelle Anforderung
// des Lock-Free-Atomic-Modells (E3).
//
// Warum das zwingend ist:
//   Der Tick-Thread liest Snapshot-Felder OHNE jede Synchronisation (kein Lock,
//   kein Barrier außer dem einmaligen acquiring load des Pointers). Das ist nur
//   korrekt, weil nach dem Publish niemand die Daten mehr schreibt. Würde ein
//   Feld nach dem Publish mutiert, könnte der Tick-Thread einen halb-aktualisierten
//   Zustand lesen — undefiniertes Verhalten, plattformabhängige Korruption.
//
// Konkrete Regeln für spätere Erweiterungen:
//   ✗ Keine `var`-Properties in StepSnapshot, TrackSnapshot, PatternSnapshot,
//     PlaybackStateBundle einführen (würde die statische Immutabilitäts-Garantie brechen).
//   ✗ Keine Klassen-Referenzen (class-Typen) in Snapshot-Structs, die nach dem
//     Publish von außen mutiert werden könnten.
//   ✗ Kein `lazy var` in Snapshot-Structs (lazy var schreibt beim ersten Zugriff
//     zurück in self — Race-Condition auf dem Tick-Thread).
//   ✓ Neue Felder immer als `let` mit werttyp (struct / enum / primitiv / [T] mit T: Sendable).
//   ✓ PlaybackBundleBox.bundle ist `let` — darf nie zu `var` werden.
//
// Änderungen am Modell (z. B. neue Track-Parameter) erfordern immer:
//   1. Neues `let`-Feld in TrackSnapshot/StepSnapshot hinzufügen.
//   2. buildPatternSnapshot() / Track.makeSnapshot() anpassen.
//   3. Tick-Thread-Lesepfad in advanceSteps() ergänzen.
//   Kein direkter Zugriff des Tick-Threads auf Track/Pattern — je.
// ═══════════════════════════════════════════════════════════════════════════════

// MARK: - StepSnapshot

/// Unveränderlicher Snapshot eines einzelnen Steps.
/// Alle Werte sind geclampt und garantiert gültig.
struct StepSnapshot: Sendable {
    let isActive:    Bool
    let notes:       [Int]          // mind. 1 Element, alle 0…127
    let velocity:    Int            // 1…127
    let gate:        Double         // > 0
    let probability: Double         // 0.0…1.0
    let ratchet:     RatchetCount
    /// Drone: Ton hält einen ganzen Durchlauf der Spur (v1.13.12).
    var isDrone:     Bool = false
    /// Halten (v1.13.16): schlägt nicht an; der Ton des vorherigen Steps läuft weiter.
    var isHold:      Bool = false
    /// Anzahl der direkt folgenden aktiven Halte-Steps (Vorwärtsrichtung, zyklisch), um
    /// deren Länge dieser Step klingt. Auf Main vorberechnet, der Tick-Pfad liest nur.
    var holdSpan:    Int  = 0
    /// Nudge (v1.20.114): Verschiebung in Bruchteilen der Steplänge (−0,5 … +0,5).
    var nudge:       Double = 0
    // Step-Lane-Purify (P1/P3): per-Step-CC-Felder wurden in P1 aus dem
    // RT-Snapshot und in P3 (v1.11.0) aus dem Modell entfernt. CC-Verläufe
    // laufen ausschließlich über echte CC-Lanes (LaneSnapshotPayload.cc).
}

// MARK: - LaneSnapshotPayload

/// Typsichere, lane-kind-abhängige Payload eines `LaneSnapshot`
/// (Lane Slice 6 — Snapshot-Payload als discriminated union).
///
/// Ersetzt die vorherige flache Mischform auf `LaneSnapshot`, in der
/// `steps` / `ccValues` / `ccNumber` / `ccIsMuted` nebeneinander lagen
/// und pro Kind je ein Teil per Sentinel leer gesetzt wurde. Die
/// Diskriminierung ist jetzt im Typsystem verankert — der RT-Pfad
/// switcht direkt über diesen Enum und kann die Sentinel-Guards
/// entfallen lassen.
///
/// **D9-Immutabilität:** alle assoziierten Werte sind Werttypen mit
/// ausschließlich `let`-Semantik (Arrays, Ints, Bool). Nach Publish
/// nicht mehr veränderbar — identische Garantie wie bei den früheren
/// flachen `let`-Feldern.
enum LaneSnapshotPayload: Sendable {
    /// Step-Lane: klassische Noten-/Gate-/Ratchet-Steps.
    /// Die Array-Länge entspricht `LaneSnapshot.stepCount`.
    case step(steps: [StepSnapshot])

    /// CC-Lane: pro-Step-CC-Werte + CC-Controller-Nummer + Mute.
    /// `values.count` entspricht `LaneSnapshot.stepCount`.
    case cc(values: [Int], number: Int, isMuted: Bool)

    /// MIDI-Spur (v1.20.93): Noten nach Beginn sortiert, Schleife in Pulsen. Die Lane hat genau
    /// einen Step der Länge `loopPulses`; die Lage in der Schleife ist der Akkumulator.
    case midi(events: [MIDIEventSnapshot], loopPulses: Int)

    /// Eingefrorener Kanal (v1.20.113): eine Spur je Kanal und Pattern, ein Step = die Schleife
    /// des Freeze-Takes. Der Tick meldet den Schleifenbeginn an `FreezeCore` (Route = Kanal,
    /// Routenepoche = Belegung des Kerns); `preroll` Sekunden Vorlauf (negativer Spurversatz).
    case frozen(loopPulses: Int, pattern: Int, preroll: Double)
}

/// Eine Note einer MIDI-Spur für den Tick-Pfad (v1.20.93): Puls in der Schleife, Bruchteil des
/// Pulses (0 ≤ f < 1, als Verzögerung geplant), Dauer in Pulsen, Ton und Anschlag. Flach und
/// skalar (R28-05, v1.20.115): kein Array je Note; je Puls höchstens `MIDITime.maxNotesPerPulse`.
struct MIDIEventSnapshot: Sendable, Equatable {
    let pulse: Int
    let fraction: Double
    let durationPulses: Double
    let pitch: Int
    let velocity: Int

    /// Erster Index mit `pulse >= p` in sortierten Ereignissen (binäre Suche, ohne Allokation).
    @inline(__always)
    static func firstIndex(_ events: [MIDIEventSnapshot], atOrAfter p: Int) -> Int {
        var lo = 0, hi = events.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if events[mid].pulse < p { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }
}

// MARK: - LaneSnapshot

/// Unveränderlicher Snapshot des Sequenzkerns (Lane-Modell v1).
/// Enthält ausschließlich Felder, die den Step-Ablauf beschreiben.
///
/// Lane Slice 6: Payload liegt jetzt in `payload: LaneSnapshotPayload`
/// als discriminated union. `kind` bleibt als schneller Diskriminator
/// für Display-/Logging-Pfade erhalten — Cache-freundlicher als ein
/// Enum-Unpack nur zum Typ-Check.
struct LaneSnapshot: Sendable {
    /// Lane-Typ-Diskriminator (Lane Slice 3).
    /// Spiegel von LaneData.kind; fließt via buildPatternSnapshot() in den RT-Pfad.
    /// Redundant zur Diskriminierung in `payload`, bleibt aber als schneller
    /// Kurzzugriff für Nicht-Hot-Path-Code erhalten.
    let kind:          LaneKind
    let stepCount:     Int             // 1…64
    let direction:     PlayDirection
    let pulsesPerStep: Double          // > 0, geclampt vor Speicherung
    /// Kind-abhängige Payload — Step-Steps oder CC-Werte/Nummer/Mute.
    let payload:       LaneSnapshotPayload
    /// Steplänge „Gruppe" (v1.18.30): Länge je Step zyklisch aus der Gruppierung; leer =
    /// alle Steps `pulsesPerStep`.
    var groups:        StepGroups = StepGroups()

    /// Pulse von Step `k` (Tick-Pfad, ohne Allokation).
    @inline(__always)
    func pulses(ofStep k: Int) -> Double {
        groups.count == 0 ? pulsesPerStep : groups.pulses(at: k)
    }
    /// Pulse eines ganzen Durchlaufs (Drone).
    @inline(__always)
    func cyclePulses() -> Double {
        guard groups.count > 0 else { return pulsesPerStep * Double(stepCount) }
        var sum = 0.0
        for k in 0..<stepCount { sum += groups.pulses(at: k) }
        return sum
    }
}

/// Bis zu 8 Gruppenlängen in Pulsen als festes Tupel (v1.18.30): der Tick liest sie ohne
/// Allokation und ohne Array-Zugriff über Referenzen.
struct StepGroups: Sendable {
    private(set) var count = 0
    private var p: (Double, Double, Double, Double, Double, Double, Double, Double) = (0, 0, 0, 0, 0, 0, 0, 0)

    init() {}
    /// Main: Längen in Pulsen (> 0), höchstens 8 werden übernommen.
    init(_ pulses: [Double]) {
        count = min(8, pulses.count)
        for (i, v) in pulses.prefix(8).enumerated() {
            let x = max(0.001, v)
            switch i {
            case 0: p.0 = x
            case 1: p.1 = x
            case 2: p.2 = x
            case 3: p.3 = x
            case 4: p.4 = x
            case 5: p.5 = x
            case 6: p.6 = x
            default: p.7 = x
            }
        }
    }

    /// Länge der Gruppe für Step `k` (zyklisch, auch für negative k). Nur mit count > 0.
    @inline(__always)
    func pulses(at k: Int) -> Double {
        let i = ((k % count) + count) % count
        switch i {
        case 0: return p.0
        case 1: return p.1
        case 2: return p.2
        case 3: return p.3
        case 4: return p.4
        case 5: return p.5
        case 6: return p.6
        default: return p.7
        }
    }
}

// MARK: - TrackSnapshot

/// Unveränderlicher Snapshot eines Tracks für einen Playback-Zyklus.
/// Container-Felder liegen direkt auf TrackSnapshot; der Sequenzkern wird
/// als verschachtelter `lane: LaneSnapshot` gehalten (Lane-Modell v1).
/// Alle Werte sind geclampt — der Tick-Thread darf blind darauf vertrauen.
/// Ziel einer CC-Lane im gehosteten Instrument (v1.13.9): Parameter-Adresse und der
/// Wertebereich, auf den die Lane-Werte 0 … 127 abgebildet werden.
struct ParameterTarget: Sendable, Equatable {
    let address: UInt64
    let min: Float
    let max: Float
    /// Platz im Block `InstrumentRack.effectQueues` (v1.17.1); −1 = Instrument des Kanals.
    var queue: Int = -1
    /// Belegung dieses Platzes, für die geplant wird (nur bei `queue >= 0`).
    var epoch: UInt32 = 0
}

struct TrackSnapshot: Sendable {
    let lane:          LaneSnapshot
    let midiChannel:   Int             // 1…16
    let isMuted:       Bool
    let isSolo:        Bool
    let timingOffset:  Double
    /// Runtime-Bindung (v1.12.19): Index des `TrackRuntime`-Slots, den dieser Track im
    /// Tick-Thread benutzt (−1 = kein Slot frei → Track bleibt stumm). Vom Main-Thread
    /// pro Track-Identität vergeben und über Snapshots hinweg stabil gehalten.
    let slot:          Int
    /// Generation der Slot-Vergabe. Weicht sie von `TrackRuntime.epoch` ab, beginnt der
    /// Tick-Thread für diesen Slot mit einer frischen Runtime. Topologie und Runtime-
    /// Zuordnung reisen damit IM Snapshot — atomar mit ihm, ohne getrennte Mailbox.
    let epoch:         UInt32
    /// Ausgang (v1.13.0): −1 = externe MIDI-Ausgabe (CoreMIDI), sonst der Slot der
    /// Ereigniswarteschlange eines gehosteten Instruments (`InstrumentRack.queues`).
    let route:         Int
    /// Belegung des Ausgangs-Slots beim Snapshot-Bau (v1.13.13). Ereignisse tragen sie;
    /// eine spätere Belegung (anderes Instrument im selben Slot) verwirft sie.
    let routeEpoch:    UInt32
    /// CC-Lane mit Instrument-Parameter als Ziel; nil = kein Parameterziel aufgelöst.
    let parameter:     ParameterTarget?
    /// CC-Lane hat ein Parameterziel, das sich nicht auflösen lässt (Instrument lädt noch,
    /// anderes Instrument, Parameter fehlt): die Lane sendet dann NICHTS — nicht still
    /// MIDI-CC statt des gewählten Parameters (v1.13.13).
    let ccUnresolved:  Bool
    /// Audio-Loop-Spur (v1.15.0): der Tick-Thread markiert nur das Zeitfenster, in dem der
    /// Loop-Kern `route` klingt; keine Steps, keine Ereignisse.
    let isAudioLoop:   Bool
    /// Kennung der Spurinstanz für die MIDI-Aufnahme (`MIDIRecordLink.ident`, aus der Track-UUID).
    /// MIDI-Spur: volle Track-UUID in zwei Hälften (Aufnahmeerkennung, R28h-08); sonst 0/0.
    let recordHi:      UInt64
    let recordLo:      UInt64
    /// Humanize (v1.20.114): größte zufällige Zeitabweichung in Sekunden und Anschlagabweichung.
    let humanTime:     Double
    let humanVelocity: Int
    /// Würfelart (v1.20.199): 0 = lebendig (Tick-PRNG), sonst Startwert der festen Folge (`RTRandom.keyed`).
    let diceSeed:      UInt64
    /// Arrangement (v1.20.165): so viele Pulse ist der Zyklus dieser Spur am Beginn des Abschnitts
    /// schon gelaufen (Clip-Phase); 0 = beginnt mit dem Abschnitt.
    var phaseLead:     Int = 0
    /// Die Spur lag direkt davor im selben Clip (gleiche Spur, Szene folgt ohne Sprung): beim
    /// Wechsel läuft ihre Runtime weiter statt neu einzusteigen.
    var continues:     Bool = false
    /// Spur eines eingefrorenen Kanals, deren Take sie ersetzt (v1.20.209): der Tick meldet ihren Ursprung, die
    /// Freeze-Spur desselben Kanals folgt ihm.
    var feedsFreeze:   Bool = false
    /// Fenster im Abschnitt (Lineare Basis L3a, v1.20.342): nil = ganzer Abschnitt (Altpfad). Sonst löst die Spur nur in
    /// [from, to) Pulsen ab Abschnittsanfang aus und steigt beim ersten Puls darin an der Lage ihres Zyklus ein.
    var window:        SectionWindow? = nil

    init(lane: LaneSnapshot, midiChannel: Int, isMuted: Bool, isSolo: Bool,
         timingOffset: Double, slot: Int = -1, epoch: UInt32 = 0, route: Int = -1,
         routeEpoch: UInt32 = 0, parameter: ParameterTarget? = nil, ccUnresolved: Bool = false,
         isAudioLoop: Bool = false, recordIdent: (hi: UInt64, lo: UInt64) = (0, 0),
         humanize: Humanize = Humanize(), diceSeed: UInt64 = 0) {
        self.diceSeed = diceSeed
        self.humanTime = humanize.time
        self.humanVelocity = humanize.velocity
        self.isAudioLoop = isAudioLoop
        self.recordHi = recordIdent.hi
        self.recordLo = recordIdent.lo
        self.parameter = parameter
        self.routeEpoch = routeEpoch
        self.ccUnresolved = ccUnresolved
        self.lane = lane; self.midiChannel = midiChannel; self.isMuted = isMuted
        self.isSolo = isSolo; self.timingOffset = timingOffset
        self.slot = slot; self.epoch = epoch; self.route = route
    }
}

// MARK: - PatternSnapshot

/// Snapshot des aktiven Patterns.
struct PatternSnapshot: Sendable {
    let tracks:  [TrackSnapshot]
    let hasSolo: Bool              // vorberechnet — kein contains() im Hot Path
    /// Taktart dieses Patterns (v1.18.23, Konzept Taktart und Zeit 4.1). Der Tick übernimmt sie
    /// beim Öffnen eines Abschnitts. Bis zur Taktart je Pattern (Paket 3) = Projekttaktart.
    let meter:   TimeSignature
    /// Pattern-Platz 0…15 (Anzeige des Abschnitts); −1 = unbekannt.
    let pattern: Int
    /// Kennung des Stumm-/Solo-Stands, mit dem diese Fassung gebaut wurde (Performance aufnehmen, R37-03): reist mit
    /// der Fassung, auch in Vorgängerlinien.
    let perfStamp: UInt32
    /// Tempo dieses Abschnitts (Etappe 8a); 0 = Tempo des Bundles (Projekt bzw. Regler).
    var bpm: Double = 0
    /// Exklusives natürliches Ende des Laufs dieser Fassung in ungefalteten Song-Pulsen (Kartenlauf, R46-01), ohne
    /// Cycle. Rückhalt für eine gehaltene Linie; sonst prüft der Tick am Plan (R47-01). −1 = kein Ende (ohne Karte,
    /// einheitlicher Loop).
    var songRunEnd: Int = -1
    /// Cycle-Ende in Song-Pulsen, wenn es im Lauf dieser Fassung liegt; gilt nur bei einem Eintritt davor (R47-01).
    var songCycleEnd: Int = -1
    /// Im direkten Lauf erreichte technische Grenze (Z2a-2d): neuer Abschnitt für Takt, Tempo und Host, aber keine
    /// musikalische Neuaktivierung (Aufnahme und Spuren laufen weiter).
    var technicalEntry = false

    init(tracks: [TrackSnapshot], hasSolo: Bool, meter: TimeSignature = .common, pattern: Int = -1, perfStamp: UInt32 = 0) {
        self.tracks = tracks; self.hasSolo = hasSolo; self.meter = meter; self.pattern = pattern; self.perfStamp = perfStamp
    }
}

// MARK: - PlaybackStateBundle

/// Atomares Bündel aus Pattern-Snapshot, BPM und Swing.
/// Wird in einem einzigen Lock-Zugriff gelesen — kein doppeltes Locken.
/// BPM und Swing sind Transport-/Editor-State, kein Pattern-Inhalt, daher
/// konzeptionell getrennt, aber technisch im selben Bundle, damit der
/// Tick-Thread pro Tick nur einen atomaren Load braucht.
///
/// RT-1 (Playback-State-Ownership): `swing` liegt seit v1.12.2 hier statt
/// per `@Published`-Read (`presetEditorState.swing`) im Tick-Thread gelesen
/// zu werden. Der frühere Direktzugriff war ein Cross-Thread-Datenrennen
/// (Main-Thread schreibt, Tick-Thread liest ungeschützt). Publiziert wird
/// bei Swing-Änderung über den `presetEditorState.$swing`-Sink.
/// Lineare MIDI-Spur im Snapshot (Etappe 5, v1.20.220): Ereignisse nach Lage im Stück (Song-Puls ab Takt 1),
/// sortiert. Der Tick spielt je Puls die Ereignisse am Song-Puls dieses Pulses (dieselbe Lage wie die lineare
/// Audiospur); ohne Song-Lauf schweigen sie.
struct LinearMIDISnapshot: Sendable {
    let events: [MIDIEventSnapshot]
    let route: Int
    let routeEpoch: UInt32
    let midiChannel: Int
    let isMuted: Bool
    let isSolo: Bool
    /// Volle Spurkennung für die MIDI-Aufnahme (Etappe 5b): der Tick meldet für die aufnehmende Spur je Puls die Lage.
    var recordHi: UInt64 = 0
    var recordLo: UInt64 = 0
}

/// Lautstärke-Hüllkurve eines Kanals für den Tick (v1.20.240): Punkte nach Lage (Song-Pulse), Wert als Faktor der
/// Automationsstufe (0 … 1), „Halten“ je Punkt. Unveränderlich, von Main gebaut.
struct AutomationSnapshot: Sendable {
    let slot: Int
    /// Spur der Stufe (0 Lautstärke, 1 Panorama; v1.20.243).
    var lane: Int = 0
    /// Belegung des Slots (Epoche der Notenqueue), an die die Stufe gebunden ist (R18-03).
    var epoch: UInt32 = 0
    /// Revision dieser Kurve (R19-08): eine Änderung ist ein Schnitt nur für diesen Kanal.
    var revision: UInt32 = 0
    let pulses: [Double]
    let values: [Float]
    let hold: [Bool]

    /// Index des letzten Punkts mit Lage ≤ p (−1 = davor). Binär, ohne Allokation.
    func index(atOrBefore p: Double) -> Int {
        var lo = 0, hi = pulses.count - 1, r = -1
        while lo <= hi { let m = (lo + hi) >> 1; if pulses[m] <= p { r = m; lo = m + 1 } else { hi = m - 1 } }
        return r
    }
    /// Wert an der Lage; `left`: Grenzwert von links (an einem Halte-Sprung der alte Wert).
    func value(at p: Double, left: Bool = false) -> Float {
        guard !pulses.isEmpty else { return 1 }
        var i = index(atOrBefore: p)
        if left, i >= 0, pulses[i] == p { i -= 1 }
        if i < 0 { return values[0] }
        if i >= pulses.count - 1 { return values[pulses.count - 1] }
        if hold[i] || pulses[i + 1] <= pulses[i] { return values[i] }
        let f = Float((p - pulses[i]) / (pulses[i + 1] - pulses[i]))
        return values[i] + (values[i + 1] - values[i]) * f
    }
}

/// Hüllkurve eines Plug-in-Parameters (v1.20.251, Abstimmung 19): Kurve normiert 0 … 1, aufgelöstes Ziel.
struct ParamAutomationSnapshot: Sendable {
    let curve: AutomationSnapshot          // `slot`/`lane` unbenutzt; Werte 0 … 1
    /// Warteschlange des Plug-ins: Effekt-Platz in `effectQueues`, −1 = Instrument des Kanals `route`.
    let queue: Int
    let route: Int
    /// Belegung des Plug-ins (Epoche seiner Warteschlange).
    let epoch: UInt32
    /// Platz im Automationseingang des Plug-ins (0 ..< `ParamAutomationInput.targets`), stabil je Ziel und Instanz.
    let target: Int
    /// Generation der Bindung dieses Platzes (Main legt den Bindungsbefehl vor der Veröffentlichung ab, R26-03).
    var gen: UInt32 = 0
    let address: UInt64
    let min: Float
    let max: Float
    /// Darf gleiten (Plug-in meldet Rampen); sonst nur Sprünge an den Punkten (Stephan 2026-12-08: „nur Stufen“).
    let rampable: Bool
    /// Handwert in der Einheit des Parameters (Rückgabe), nil = keiner bekannt (dann keine Rückgabe).
    let hand: Float?
    var discrete = false
    @inline(__always) func scaled(_ v: Float) -> Float {
        let raw = min + (max - min) * Swift.max(0, Swift.min(1, v))
        return discrete ? raw.rounded() : raw
    }
}

/// MIDI-CC-Kurve eines Kanals für den Tick (Plan B3, v1.20.386): ganze Song-Pulse, Werte 0 … 127 oder −1 (Ende).
/// `index` ist ein stabiler Platz in den Tick-Tabellen (0 ..< `maxEntries`), `bind` wechselt bei jeder Änderung von
/// Inhalt, Slot oder Belegung (global eindeutig): dann stellt der Tick den gültigen Wert einmal neu her.
struct CCAutomationSnapshot: Sendable {
    static let maxEntries = 64
    let index: Int
    let route: Int
    let epoch: UInt32
    let number: UInt8
    let bind: UInt32
    let pulses: [Int]
    let values: [Int16]
    /// Wert an der Lage: −1 vor dem ersten Punkt und ab einem Endpunkt. Binär, ohne Allokation.
    func value(at p: Int) -> Int16 {
        var lo = 0, hi = pulses.count - 1, r = -1
        while lo <= hi { let m = (lo + hi) >> 1; if pulses[m] <= p { r = m; lo = m + 1 } else { hi = m - 1 } }
        return r < 0 ? -1 : values[r]
    }
}

struct PlaybackStateBundle: Sendable {
    let snapshot: PatternSnapshot
    let bpm:      Double
    let swing:    Double
    /// Taktart (v1.18.12). Der Tick-Thread übernimmt sie zu Beginn einer Sitzung; geändert
    /// wird sie nur im Stillstand.
    let meter:    TimeSignature
    /// Manueller Wechsel (`switchAtPulse` −1) auf dem nächsten Taktstrich statt am Ende von
    /// Spur 1 (v1.18.24, Entscheidung E3).
    let switchOnBar: Bool
    /// Aktivierungsnummer des Patterns in `snapshot`. Erhöht sich bei jedem vollzogenen
    /// Patternwechsel und jedem Session-Start.
    let serial:   Int
    /// Vorgemerktes Pattern (quantisierter Wechsel), bereits vollständig gebaut. Der
    /// Tick-Thread wechselt an der Track-0-Grenze selbst darauf (Aktivierung `serial + 1`)
    /// — der erste Step des neuen Patterns fällt exakt auf die Grenze, ohne Main-Hop.
    let queued:   PatternSnapshot?
    /// Song (v1.14.0): absoluter Puls (seit Sitzungsbeginn), auf dem zu `queued` gewechselt
    /// wird — eine Taktgrenze. −1 = an der Track-0-Grenze (manueller Wechsel).
    let switchAtPulse: Int
    /// Song-Ende ohne Loop: ab diesem Puls schlägt der Tick-Thread nichts mehr an. −1 = nie.
    let stopAtPulse:   Int
    /// Song (v1.15.1, Codex H3): weitere vorausgeplante Wechsel nach `queued`, in Reihenfolge.
    /// Der Tick-Thread geht sie ohne Main durch (Aktivierung `serial + 2`, `+ 3`, …); Main
    /// zieht nur nach und füllt den Horizont wieder auf.
    let later:         [PlanStep]

    struct PlanStep: Sendable {
        let snapshot:      PatternSnapshot
        let switchAtPulse: Int
        /// Einstieg so viele Pulse nach dem Szenenanfang (v1.20.164, Cycle/Positionieren).
        var entryOffset:   Int = 0
        /// Song-Puls des Szenenanfangs dieses Schritts (v1.20.167, lineare Audiospur); −1 = kein Song.
        var songBase:      Int = -1
        /// Dieser Schritt ist ein Sprung (Positionieren hinter Brückenschritten, Codex 119-1).
        var jump:          Bool = false
    }

    /// Einstieg von `queued` (v1.20.164): Pulse nach dem Szenenanfang; die Spuren steigen an
    /// dieser Lage ein (`TickKernel.join`), MIDI-Schleifen rechnen ab dem verschobenen Ursprung.
    let queuedEntryOffset: Int
    /// Sitzungsbeginn mitten im Stück (v1.20.164, Startposition): Lage des ersten Pulses im
    /// ersten Abschnitt (Pulse nach dessen Anfang) und Taktnummer des ersten Pulses. Der Tick
    /// liest beides nur beim Beginn einer Sitzung.
    let startOffset: Int
    let startBar:    Int
    /// Lage im Stück (v1.20.167): Song-Puls des Szenenanfangs beim Sitzungsbeginn und beim
    /// vorgemerkten Wechsel (−1 = kein Song); `songPulses` > 0: das Stück läuft rundum (Loop).
    let startSongBase:  Int
    let queuedSongBase: Int
    let songPulses:     Int
    /// Song-Lauf aktiv (R2-05): sonst setzt der Tick die Lage im Stück auf −1 (Song im Lauf aus).
    let songOn:         Bool
    /// Lineare MIDI-Spuren (Etappe 5). Ihre Solo-Schalter stecken in `hasSolo` jedes Pattern-Snapshots.
    let linear:         [LinearMIDISnapshot]
    /// Lautstärke-Hüllkurven (v1.20.240) und ihre Revision (jede Änderung ist ein Schnitt, R18-02).
    let automation:     [AutomationSnapshot]
    let automationRevision: UInt32
    /// Hüllkurven von Plug-in-Parametern (v1.20.251).
    let paramAutomation: [ParamAutomationSnapshot]
    /// MIDI-CC-Kurven an Instrumente (Plan B3, v1.20.386), höchstens `CCAutomationSnapshot.maxEntries`.
    let ccAutomation: [CCAutomationSnapshot]
    /// Eine hörbare lineare Spur steht auf Solo; der Tick nimmt das nur in die Solo-Menge, solange der Song lineare
    /// Spuren spielt (R11b-03). `PatternSnapshot.hasSolo` enthält nur Pattern-Spuren.
    let linearSolo:     Bool
    /// Song im Lauf eingeschaltet (Zähler, R11c-09): ändert er sich, gibt der Tick die bisherige Lage im Stück sofort auf.
    let songEntryEpoch: UInt32
    /// Der vorgemerkte Wechsel ist ein Sprung (Positionieren, R11c-05): lineare Aufnahme beginnt dort einen neuen Lauf,
    /// auch wenn die Lage lückenlos weitergeht.
    let queuedJump:     Bool

    /// Anzahl vorausgeplanter Wechsel (`queued` + `later`).
    var planCount: Int { queued == nil ? 0 : 1 + later.count }

    /// Snapshot der Aktivierung `serial + k` (0 = `snapshot`); nil außerhalb des Plans.
    @inline(__always)
    func plannedSnapshot(_ k: Int) -> PatternSnapshot? {
        if k == 0 { return snapshot }
        if k == 1 { return queued }
        return k - 2 < later.count && k >= 2 ? later[k - 2].snapshot : nil
    }

    /// Wechselpuls in die Aktivierung `serial + k` (k ≥ 1); −1 = an der Track-0-Grenze.
    @inline(__always)
    func switchPulse(_ k: Int) -> Int { k == 1 ? switchAtPulse : later[k - 2].switchAtPulse }

    /// Einstieg in die Aktivierung `serial + k` (k ≥ 1), Pulse nach dem Szenenanfang.
    @inline(__always)
    func entryOffset(_ k: Int) -> Int { k == 1 ? queuedEntryOffset : later[k - 2].entryOffset }

    /// Song-Puls des Szenenanfangs der Aktivierung `serial + k` (k ≥ 1); −1 = kein Song.
    @inline(__always)
    func songBase(_ k: Int) -> Int { k == 1 ? queuedSongBase : later[k - 2].songBase }

    /// Aktivierung `serial + k` (k ≥ 1) ist ein Sprung (Bedienauftrag, kein Pflichtwechsel).
    @inline(__always)
    func isJump(_ k: Int) -> Bool { k == 1 ? queuedJump : (k >= 2 && k - 2 < later.count && later[k - 2].jump) }

    // MARK: Identität (v1.15.2, Codex R1/R6/R7)

    /// Wiedergabe-Sitzung. Getrennt von der Aktivierungsnummer: eine neue Sitzung erkennt der
    /// Tick-Thread an diesem Wert, nicht an einer höheren `serial` (die kann ein schon ohne
    /// Main vollzogener Songwechsel ebenfalls erreicht haben).
    let session: UInt32
    /// Plan-Linie. Gleich bleibt sie, solange Main den Plan nur fortschreibt (Nachziehen,
    /// Horizont auffüllen); jede inhaltliche Änderung (Vormerkung, Song) bekommt eine neue.
    let planID: UInt32
    /// Vorgänger-Linie samt ihrer geplanten Snapshots: Hat der Tick-Thread unter ihr schon
    /// gewechselt, ohne dass Main es vor dem Bau dieses Bundles gesehen hat, spielt er den dort
    /// erreichten Schritt weiter und wartet auf Main, statt ihn dem neuen Plan zuzuordnen.
    let prevPlanID: UInt32
    let prevBase:   Int
    let prevSteps:  [PatternSnapshot]
    /// Weitere Vorgänger-Linien (v1.20.169, Codex R3-03), jüngste zuerst: so lange mitgeführt, bis ein
    /// nach ihrer Ablösung begonnener Tick abgeschlossen ist — auch über wiederholte Publikationen.
    struct PrevLine: Sendable { let id: UInt32; let base: Int; let steps: [PatternSnapshot] }
    let olderLines: [PrevLine]
    /// Puls, auf dem nach dem letzten geplanten Schritt der nächste Wechsel fällig wäre
    /// (−1 = keiner). Erreicht der Tick ihn ohne neuen Plan: Horizont erschöpft (gezählt).
    let planEndPulse: Int
    /// `planEndPulse` stammt aus einem abgeschnittenen Bedienschritt (Locate ohne freie Slots, R49-02): keine Pflichtkante.
    let planEndIsOperator: Bool
    /// Fassung der `TempoMap` der Sitzung (0 = ohne Karte); der Tick trägt sie in die Song-Puls-Belege (Schritt 3).
    let tempoMap: UInt64
    /// Tempo für einen EXT-Tick (R65/R66): die Schätzung des Masters bzw. das zuletzt unter EXT veröffentlichte Tempo.
    /// `bpm` ist das Tempo für einen INT-Tick (Projekttempo bzw. INT-Wiedergabetempo). Jeder Tick nimmt das Tempo seiner
    /// zugelassenen Quelle — unabhängig davon, unter welcher Quelle Main das Bundle veröffentlicht hat. 0 = wie `bpm`.
    let extBPM: Double
    /// Song mit Bereichen in Abschnitten (L3b, Codex 82-2/83-5): Pflichtkanten (Wechsel, Cycle, Horizont) werden auch ohne
    /// Tempokarte geprüft — der Tick findet Bereiche über die Lage im gespielten Abschnitt, ein verpasster Wechsel spielte
    /// sonst Material außerhalb der Strecke.
    let strictEdges: Bool

    init(snapshot: PatternSnapshot, bpm: Double, swing: Double, meter: TimeSignature = .common,
         switchOnBar: Bool = false, serial: Int = 0, queued: PatternSnapshot? = nil,
         switchAtPulse: Int = -1, stopAtPulse: Int = -1, later: [PlanStep] = [],
         session: UInt32 = 0, planID: UInt32 = 0,
         prevPlanID: UInt32 = 0, prevBase: Int = 0, prevSteps: [PatternSnapshot] = [], olderLines: [PrevLine] = [],
         planEndPulse: Int = -1, queuedEntryOffset: Int = 0, startOffset: Int = 0, startBar: Int = 0,
         startSongBase: Int = -1, queuedSongBase: Int = -1, songPulses: Int = 0, songOn: Bool = false,
         linear: [LinearMIDISnapshot] = [], songEntryEpoch: UInt32 = 0, queuedJump: Bool = false,
         automation: [AutomationSnapshot] = [], automationRevision: UInt32 = 0,
         paramAutomation: [ParamAutomationSnapshot] = [], ccAutomation: [CCAutomationSnapshot] = [], tempoMap: UInt64 = 0, planEndIsOperator: Bool = false,
         extBPM: Double = 0, strictEdges: Bool = false) {
        self.strictEdges = strictEdges
        self.tempoMap = tempoMap
        self.extBPM = extBPM
        self.planEndIsOperator = planEndIsOperator
        self.snapshot = snapshot; self.bpm = bpm; self.swing = swing; self.meter = meter
        self.switchOnBar = switchOnBar
        self.serial = serial; self.queued = queued
        self.switchAtPulse = switchAtPulse; self.stopAtPulse = stopAtPulse
        self.later = queued == nil ? [] : later
        self.session = session; self.planID = planID
        self.prevPlanID = prevPlanID; self.prevBase = prevBase; self.prevSteps = prevSteps
        self.olderLines = olderLines
        self.planEndPulse = planEndPulse
        self.queuedEntryOffset = queued == nil ? 0 : max(0, queuedEntryOffset)
        self.startOffset = max(0, startOffset)
        self.startBar = max(0, startBar)
        self.startSongBase = startSongBase
        self.queuedSongBase = queued == nil ? -1 : queuedSongBase
        self.songPulses = max(0, songPulses)
        self.songOn = songOn
        self.linear = linear
        self.automation = automation
        self.automationRevision = automationRevision
        self.paramAutomation = paramAutomation
        self.ccAutomation = Array(ccAutomation.prefix(CCAutomationSnapshot.maxEntries))
        self.linearSolo = linear.contains { $0.isSolo }
        self.songEntryEpoch = songEntryEpoch
        self.queuedJump = queued == nil ? false : queuedJump
    }

    /// Alle Vorgänger-Linien, jüngste zuerst (Main, Weitergabe an den Nachfolger).
    var predecessorLines: [PrevLine] {
        (prevPlanID != 0 ? [PrevLine(id: prevPlanID, base: prevBase, steps: prevSteps)] : []) + olderLines
    }

    /// Alle geplanten Snapshots (für `prevSteps` des Nachfolgers). Main.
    var plannedSnapshots: [PatternSnapshot] {
        guard let q = queued else { return [] }
        return [q] + later.map(\.snapshot)
    }
}

// MARK: - PlaybackBundleBox

/// Reference-type wrapper for PlaybackStateBundle — required for E3 lock-free atomic exchange.
///
/// Because PlaybackStateBundle is a value type (struct), it cannot be stored directly in an
/// atomic pointer. This thin class box gives it a stable object identity that can be referenced
/// via `Unmanaged<PlaybackBundleBox>` as a raw `Int` in `ManagedAtomic<Int>`.
///
/// `@unchecked Sendable`: intentionally read from the audio thread without a lock.
/// Written only by the Main thread (indirectly, by publishing a new box). RT-3
/// (v1.12.5): der Single-Reader-Hazard-Pointer in SequencerEngine garantiert
/// formal — preemptions-unabhängig, nicht mehr zeitbasiert — dass der Main-Thread
/// eine Box nie freigibt, solange der Tick-Thread sie dereferenziert. Der Pointer
/// ist damit immer gültig, wenn der Tick-Thread ihn liest.
///
/// RT-3a (v1.12.6): Die Garantie galt ursprünglich nur gegen `publishSnapshot()`.
/// `stop()` riss Hazard-Pointer und Box-Referenzen bedingungslos ab — sicher für
/// den internen Clock-Thread (durch `audioClock.stop()` synchron beendet), aber
/// nicht für einen bereits laufenden externen MIDI-Tick (eigener Thread, von
/// `audioClock.stop()` nicht erfasst). `stop()` beweist jetzt per `activeTick`-
/// Atomic (bounded Spin), dass kein Tick — intern oder extern — mehr läuft,
/// bevor es die Box freigibt. Die Lifetime-Garantie gilt damit gegen jeden
/// Aufrufer, nicht mehr nur gegen den Publish-Pfad.
final class PlaybackBundleBox: @unchecked Sendable {
    let bundle: PlaybackStateBundle
    init(_ bundle: PlaybackStateBundle) { self.bundle = bundle }
    #if DEBUG
    /// S01: Test-Sonde — feuert im deinit auf dem freigebenden Thread (Nachweis „nicht RT“).
    var _deinitProbe: (() -> Void)?
    deinit { _deinitProbe?() }
    #endif
}

// MARK: - TrackRuntime

/// Mutabler Laufzeitzustand eines Tracks — ausschließlich im Tick-Thread.
/// Niemals von der UI gelesen oder geschrieben.
///
/// v1.12.19: Die Runtimes liegen in einem festen Slot-Block der SequencerEngine, den
/// ausschließlich der Tick-Thread anfasst. Welcher Track welchen Slot benutzt und ob er
/// frisch beginnt, steht im Snapshot (`TrackSnapshot.slot`/`.epoch`). Strukturänderungen
/// und Patternwechsel brauchen damit keine eigene Übergabe an den Tick-Thread mehr
/// (früher: Array + Command-Mailbox, Befunde K1/B3).
///
/// currentStep = -1 bedeutet "noch nicht gestartet".
/// Beim ersten Advance wird -1 → 0 (Forward/PingPong) bzw. → n-1 (Reverse),
/// sodass der erste ausgelöste Step korrekt Step 0 (bzw. Step n-1 bei Reverse) ist.
/// (B2 — Off-by-one-Fix)
/// Bereiche einer Spur im Abschnitt (L3a/L3b): Pulse ab dem Anfang des gespielten Abschnitts, aufsteigend, durch Lücken
/// getrennt. Fensterabschnitte verschmelzen nie (`Song.windowsRepeat`), die Lage im Abschnitt ist also immer
/// `pulse − rtPhaseOrigin`. Auf Main gebaut, im Tick nur gelesen.
struct SectionWindow: Sendable, Equatable {
    struct Span: Sendable, Equatable {
        let from: Int
        let to: Int
        /// Lage des Zyklus bei `from`.
        let lead: Int
    }
    let spans: ContiguousArray<Span>
}

struct TrackRuntime {
    var currentStep:       Int    = -1
    var pulseAccumulator:  Double = 0.0
    var pingPongForward:   Bool   = true
    /// Slot-Generation, zu der dieser Zustand gehört (vgl. `TrackSnapshot.epoch`).
    var epoch:             UInt32 = 0
    /// Frische Runtime: der erste Tick löst sofort den ersten Step aus (statt erst nach
    /// einer vollen Step-Länge). Damit fällt Step 1 auf den ersten Clock-Puls nach
    /// MIDI-Start bzw. exakt auf die Patterngrenze.
    var armed:             Bool   = true
    /// Ursprung des Zyklus in Sitzungspulsen (v1.20.165): MIDI- und Freeze-Lage rechnen ab hier.
    var origin:            Int    = 0
    /// Zahl der seit `origin` ausgelösten Steps (v1.20.199): Nummer des Würfels der festen Würfelart. `join` setzt sie
    /// aus der Lage, damit ein Sprung an dieselbe Stelle dasselbe würfelt.
    var fired:             Int    = 0
    /// Würfelart, mit der diese Runtime läuft (R9z-03): weicht der Snapshot ab, steigt die Spur neu ein.
    var diceFixed:         Bool   = false
    /// Spur mit Fenster (L3a): im Fenster eingestiegen und seither darin (Lauflicht an).
    var windowActive:      Bool   = false
    /// Abschnittsaktivierung des Ticks (`TickKernel.rtWindowSeq`), zu der dieser Fensterzustand gehört; eine andere
    /// heißt: Zustand stammt aus einem früheren Abschnitt.
    var windowSeq:         UInt32 = 0
    /// Bereich, in dem die Spur zuletzt eingestiegen ist (L3b); ein anderer heißt neuer Einsatz.
    var windowSpan:        Int    = -1
    /// Letzter Puls, den diese Runtime gespielt hat (L3b, Codex 83-3): Beleg für den Weiterlauf an einem Wechsel.
    var lastPulse:         Int    = Int.min
    var lastSession:       UInt32 = 0
}
