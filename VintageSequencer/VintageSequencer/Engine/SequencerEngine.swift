import Foundation
import Combine
import AppKit
import CoreMIDI
import CoreAudio
import Darwin
import UniformTypeIdentifiers
import Atomics   // E3: ManagedAtomic — add via Xcode: File → Add Package Dependencies
                 // URL: https://github.com/apple/swift-atomics  version 1.1.0 – <2.0.0

/// Beleg für den Schreibweg des Arrangements (Codex 124): nur dieser Dateiteil kann ihn erzeugen.
struct ArrangementInstallToken { fileprivate init() {} }

class SequencerEngine: ObservableObject {

    // MARK: - Transport-Zustand (Arch-Slice-19)
    //
    // BPM, isPlaying, clockMode, currentPatternIndex, queuedPatternIndex wurden aus
    // SequencerEngine in ein separates TransportState-Objekt ausgelagert.
    // engine.objectWillChange feuert bei diesen Änderungen NICHT mehr →
    // StepGrid/StepButton re-evaluieren NICHT bei BPM-Drehung (war: ~6.700/s).
    //
    // Interner Engine-Code bleibt unverändert — die Computed-Properties forwarden
    // transparent auf transportState, sodass `bpm`, `isPlaying` etc. ohne Präfix
    // weiterhin nutzbar sind. Writes/Reads delegieren an transportState.
    //
    // Schreibregel: Ausschließlich die Engine schreibt auf transportState.
    // Views verwenden engine.play(), engine.stop(), engine.setBPM(_:), engine.setClockMode(_:).

    let transportState = TransportState()

    /// Wirksames Wiedergabetempo (Anzeige, Snapshot, Plug-ins, Loops). Bei externer Clock die Schätzung aus dem
    /// Pulsabstand; sie ändert das Projekttempo nicht (Codex 39 B1).
    var bpm: Double {
        get { transportState.bpm }
        set {
            transportState.bpm = newValue
            if !applyingExternalBPMEstimate { projectBPM = newValue }
            updateExtLookahead(refreshDevice: false)   // EXT-Vorlauf enthält ein Pulsintervall
            timelineTempoChanged()                     // Audio in Pulsen hängt am Tempo (Z1a, Codex 109-2)
        }
    }
    /// Tempo des Projekts: gespeichert, exportiert, Start der internen Clock. Nur Eingabe und Laden schreiben es.
    private(set) var projectBPM: Double = 120
    /// Zuletzt unter EXT veröffentlichtes Wiedergabetempo (R65/R66, Main): EXT-Tempo jedes Bundles.
    private var extTempo: Double = 0
    /// Zuletzt unter INT veröffentlichtes Wiedergabetempo (R68-02, Main): INT-Tempo eines unter EXT veröffentlichten Bundles.
    private var intTempo: Double = 0
    /// Freischaltung der Szenentempi (s. `sceneTemposActive`); seit v1.20.315 an, Tests schalten gezielt ab.
    var sceneTemposEnabled = true
    /// Tempokarte der laufenden Sitzung (Codex 43, R43-03/04): beim Sitzungsbeginn festgelegt, bis zum Stopp
    /// unverändert. `nil` im Lauf = diese Sitzung spielt ohne Szenentempi. Änderungen an Projekttempo oder Szenen,
    /// auch per Undo, wirken auf die Abschnitte erst in der nächsten Sitzung.
    private(set) var sessionTempi: SessionTempi?
    private(set) var sessionTempiCaptured = false
    /// Puls↔Zeit-Abbildung der Sitzung zur Karte (Etappe 8a Schritt 3); nil ohne Karte. Fassung je Erfassung neu.
    private(set) var sessionTempoMap: TempoMap?
    private var tempoMapVersion: UInt64 = 0
    var isPlaying: Bool {
        get { transportState.isPlaying }
        // v1.20.0: nur noch die UI-Übernahme einer Sitzung (`takeOverUI`/`endUI`). Ob gespielt
        // wird, entscheidet der Transportwert des Tick-Kerns, nicht dieser Wert.
        set {
            transportState.isPlaying = newValue
            if newValue { rack.transportStarted(); automationTransportStarted() }   // Loop-Anzeigen: Wiedergabeort abfragen
        }
    }
    var clockMode: ClockMode {
        get { transportState.clockMode }
        // v1.20.0: Anzeige/Projektwert. Die Quelle, nach der Ticks zugelassen werden, steht im
        // Transportwert (`setClockMode` setzt beide).
        set { transportState.clockMode = newValue }
    }
    var currentPatternIndex: Int {
        get { transportState.currentPatternIndex }
        // Taktart, Raster und Vormerkanzeige folgen dem aktuellen Pattern (v1.18.24).
        // Der Editor folgt, solange er das spielende Pattern zeigt (Plan A1).
        set {
            // Mitlauf (Plan A5, wie „Catch“ in Logic): im laufenden Song mit Fokus im Arrangement holt der Editor das
            // spielende Pattern auch zurück, wenn er zuvor ein anderes zeigte. Mit Fokus im Editor bleibt, was man bearbeitet.
            let follows = editorTakesPlaybackSwitch
            transportState.currentPatternIndex = newValue
            if follows, transportState.editedPatternIndex != newValue { transportState.editedPatternIndex = newValue }
            if patterns.indices.contains(newValue) { syncMeter() }
        }
    }
    /// Im Editor gezeigtes Pattern (Plan A1). Spurlisten, Spurbefehle nach Index, Learn, Kopieren/Einfügen und die
    /// Lane-Geometrie richten sich danach; Wiedergabe, Snapshot und Aufnahme nach `currentPatternIndex`.
    var editedPatternIndex: Int {
        let i = transportState.editedPatternIndex
        return patterns.indices.contains(i) ? i : currentPatternIndex
    }
    var editedPattern: Pattern { patterns[editedPatternIndex] }
    /// Zeigt der Editor das spielende Pattern (dann folgt er Wechseln der Wiedergabe)?
    var editorFollowsPlayback: Bool { editedPatternIndex == currentPatternIndex }
    var queuedPatternIndex: Int? {
        get { transportState.queuedPatternIndex }
        // RT-1: atomaren Spiegel mitschreiben (nil → Sentinel −1). Alle
        // Schreibpfade (switchPattern, stop, Drain) laufen durch diesen Setter.
        // RT-1a: Atomic vor @Published — dieselbe Producer-before-observer-
        // Invariante wie isPlaying/clockMode.
        set {
            queuedPatternAtomic.store(newValue ?? -1, ordering: .releasing)
            transportState.queuedPatternIndex = newValue
        }
    }

    // Swing — delegiert an presetEditorState (Pre-Lane Slice C).
    // Kein @Published hier — feuert kein engine.objectWillChange bei Knob-Drehung.
    var swing: Double {
        get { presetEditorState.swing }
        set { presetEditorState.swing = newValue }
    }

    @Published var patterns: [Pattern] = Pattern.defaultSlots()
    var numTracks: Int { currentPattern.tracks.count }  // D3: computed — kein manuelles Sync nötig
    /// Höhe der Step-Buttons — fix auf L (54 px).
    let stepDisplaySize: Double = 54
    /// Breite der Step-Buttons — in eigenem StepWidthState-Objekt,
    /// damit Width-/Pinch-Änderungen keine Engine-weite Re-Render-Kaskade auslösen.
    /// Analog zu playbackDisplay und scrollState.
    let stepWidthState = StepWidthState()

    /// Convenience-Accessor für Nicht-View-Code (z.B. Utility-Funktionen).
    /// Kein @Published — feuert KEIN engine.objectWillChange.
    var stepWidthSize: Double { stepWidthState.size }
    // MARK: - Clock Jitter Diagnostics (Arch-Slice-A)
    //
    // Ausgelagert aus SequencerEngine in ClockDiagnosticsState, damit Jitter-Writes
    // (~1×/s während Playback) kein engine.objectWillChange feuern und keine
    // engine-weiten View-Invalidierungen auslösen. Analog zu TransportState,
    // PlaybackDisplayState, ScrollState, StepWidthState.
    //
    // Schreiber: SequencerEngine (Clock-Sampling-Fenster, Main-Thread).
    // Leser: StatusBar (MainView), BodyRunCounter (Debug).
    let clockDiagnostics = ClockDiagnosticsState()
    // activeSelectionTrack — ENTFERNT (Arch-Slice-3).
    // Das Single-Track-Selection-Enforcement übernimmt jetzt der Combine-Sink
    // in StepGridCoordinator.connectInteractionController: wenn IC einen
    // RubberBandUpdate für eine andere Track-ID publiziert, löscht jeder
    // Koordinator selbstständig seine selectedSteps.
    // Kein @Published-Property in der Engine mehr nötig.

    /// Playback-Anzeigezustand (aktuell beleuchteter Step pro Track) — in eigenem
    /// PlaybackDisplayState-Objekt, damit Drain-Timer-Writes keine Engine-weite
    /// SwiftUI-Re-Render-Kaskade auslösen. Analog zu scrollState.
    let playbackDisplay = PlaybackDisplayState()
    /// Song (v1.14.0): Szenenfolge über allen Patterns; eigenes State-Objekt, nur die
    /// Song-Lane beobachtet es.
    let songState = SongState()
    /// Performance aufnehmen (v1.20.258, Etappe 7). Nur Main.
    let performance = PerformanceRecorder()
    /// Metronom und Einzähler (v1.20.333): Einstellungen je Rechner; Erster Tick eines Starts mit Einzähler.
    let metronomeState = MetronomeState()
    var pendingFirstTick: UInt64?
    var metronomeSubs: Set<AnyCancellable> = []
    /// Stumm-/Solo-Stand je Kennung (`perfStamp`), für die Meldungen des Takt-Threads (v1.20.264).
    var performanceStates: [UInt32: PerformanceState] = [:]
    var performanceStampCounter: UInt32 = 0
    var performanceLastState: PerformanceState?
    /// Kennung für die Fassungen der laufenden Veröffentlichung.
    var currentPerfStamp: UInt32 = 0
    var performanceTakeCounter: UInt32 = 0
    /// Eingetragene Performance-Schritte (Vergleich beim Stopp aus Undo, wie bei Takes).
    var performanceRegistrations = 0
    /// Ansicht Pattern/Arrangement (v1.20.163); eigenes State-Objekt, Schlüssel `view`.
    let workspaceState = WorkspaceState()
    /// Auswahl der Regionen auf linearen Spuren (v1.20.447).
    let regionSelection = RegionSelectionState()
    /// Automation unter der Spur (Plan B2): welcher Kanal unter welcher Arrangement-Zeile steht.
    let automationPlacement = AutomationPlacementState()
    /// Gewünschter Wiedergabemodus aus dem Fokus (Plan A3), bis er im Stillstand übernommen ist.
    var pendingFocusSong: Bool?
    var songTrackIDCache: (song: Song, epoch: Int, token: [[UUID]], ids: Set<UUID>)?
    /// Lineare MIDI-Spuren (Etappe 5, v1.20.220).
    let linearMIDI = LinearMIDIState()
    var linearMIDISubs: Set<AnyCancellable> = []
    /// Stand im Stillstand geändert (lineare Spuren, Routen): die nächste Übernahme eines Laufs veröffentlicht neu (R11c-01).
    var republishOnTakeOver = false
    /// Änderungsmeldung linearer Spuren läuft (nicht wiedereintretend: Veröffentlichen kann den Recorder schreiben lassen,
    /// der wieder meldet); eine Meldung währenddessen wird danach einmal nachgeholt.
    var linearChangeRunning = false
    var linearChangeAgain = false
    /// Song während der Wiedergabe eingeschaltet: Zähler im Bundle, der Tick gibt die alte Lage im Stück sofort auf (R11c-09).
    var songEntryEpoch: UInt32 = 0
    /// Zuletzt bediente Audio-Loop-Spur (Ziel der Taste R).
    var lastAudioLoopTrack: UUID?
    /// Freie Aufnahme per Taste läuft an (Eingang wird eingeschaltet, v1.20.480).
    var freeKeyWarmup: UUID?
    /// Gespeichertes Modell des Songs (Bearbeiten, Schreiben). Die Wiedergabe liest `playSong` (Zeitachse Z1a).
    var song: Song { songState.song }
    /// Inhaltsende der Zeitachse (Z1a, Codex 109): gemerkt bis zur nächsten Änderung (`timelineInputsChanged`).
    var contentEndCache: Double?
    /// Ende der vorbereiteten bzw. laufenden Sitzung (ab `prepareSession` bis `endUI`): Plan und Fassung gehören zusammen.
    var timelinePinned: Double?
    /// Arrangement als Quelle der Wiedergabe (Z2a-2b): gesetzt, spielt `playSong` dessen Wiedergabefassung statt des
    /// Songs. Eigentümer ist `songState` (Z2a-3a); geschrieben über `applyArrangementEdit` bzw. `installArrangement`.
    var arrangementModel: ArrangementModel? { songState.arrangement }
    var bouncePlan: BouncePlan?
    /// Laufendes Werkzeug (v1.20.466) und sein Fortschrittsfenster.
    var toolJob: ToolJob?
    var toolWindow: NSWindow?
    var bounceWriter: BounceWriter?
    var playSongCache: (key: PlaySongKey, song: Song, plan: LivePlan?)?
    struct PlaySongKey: Equatable {
        let song: Song; let arrangement: ArrangementModel?; let contentEnd: Double
        let meters: [TimeSignature]; let projectMeter: TimeSignature
        /// Arrangement: Spur- und Zeilenkennungen (der Plan hält aufgelöste Zellen, Codex 118 .399).
        let tracks: [[UUID]]
        /// Pattern des gedachten Clips ohne Pattern-Clips (v1.20.480), sonst -1.
        var implicitPattern = -1
    }
    /// Eingaben, aus denen `timelinePinned` stammt: nur sie rechnet ein Tempowechsel im Lauf um (Codex 110-3).
    var timelinePinnedInputs: TimelineInputs?
    /// Tempo, mit dem `timelinePinned` zuletzt gerechnet wurde.
    var timelinePinnedBPM = 0.0
    /// Quelle des Transportworts ist EXT (vorbereitet oder laufend).
    var transportSourceIsExt: Bool { kernel.word().source == .ext }
    var lastLinearAudioSignature = 0
    var timelineSubs = Set<AnyCancellable>()
    /// Der laufende Song-Abschnitt ist still (Z1a): `currentPatternIndex` bleibt das zuletzt gespielte Pattern.
    var playingSilent = false

    /// Horizontaler Scroll-Offset — in eigenem ScrollState-Objekt,
    /// damit Scroll-Events keine Engine-weite Re-Render-Kaskade auslösen.
    let scrollState = ScrollState()

    /// Single scroll-write authority — created lazily from scrollState.
    /// Arch-Slice-1: Count Handle edge-scroll flows through here.
    lazy var viewportController: ViewportController = ViewportController(scrollState: scrollState)

    /// Global interaction state machine (modal, one session at a time).
    /// Arch-Slice-1: Count Handle drag session managed here.
    lazy var interactionController: InteractionController = InteractionController(viewportController: viewportController)

    /// Cursor and modifier feedback controller.
    ///
    /// Observes `interactionController.sessionCursorHint` via Combine and
    /// `NSEvent.flagsChanged` via a local monitor. Sets `NSCursor` exclusively
    /// during active sessions; view-layer hover cursors take over when idle.
    ///
    /// Initialized lazily; triggered by the `.onAppear` in `VintageSequencerApp`.
    /// (Arch-Slice-9 — Phase 1)
    lazy var cursorController: CursorController = CursorController(ic: interactionController)

    // MARK: - MIDILearnState (Pre-Lane Slice D)
    //
    // Ausgelagert aus SequencerEngine: patternSwitchCC, trackMuteCCs, learnMode,
    // learnTarget. CC-Remote-Control- und Learn-Writes feuern nur noch
    // midiLearnState.objectWillChange — nicht mehr engine.objectWillChange.
    // TransportView, StepButtonView, SettingsView subscriben direkt via
    // @EnvironmentObject MIDILearnState.
    let midiLearnState = MIDILearnState()
    /// Learn für CC-Ziele (v1.20.108): eigenes Zustandsobjekt, beobachtet nur vom CC-Kopf.
    let parameterLearn = ParameterLearn()
    /// Controller-Zuweisungen (v1.20.453): Lernphase, Platzvergabe, Anzeige-Rückmeldung.
    let controllers = ControllerHub()
    /// Eingefrorene Kanäle (v1.20.113): Fingerabdruck je Pattern und Schleifenlänge; laufende Aufträge.
    var freezeRecords: [UUID: FreezeRecord] = [:]
    var freezeJobs: [UUID: FreezeJobHandle] = [:]
    /// Speicherreservierungen der Freeze-Renderer bis zu ihrem Rücklauf (R29b-03), getrennt von der
    /// Berechtigung zum Einsetzen (`freezeJobs`).
    var freezeReserved: [ObjectIdentifier: Int] = [:]
    /// Einfrieren der Reihe nach (v1.20.154): ein Kanal rechnet zur Zeit.
    let freezeTurns = FreezeTurns()
    var validatingFreezes = false
    /// Budget je Puls (R28-05): ausgelassene Noten je MIDI-Spur beim letzten Bau, und was gemeldet ist.
    var midiBudgetDropped: [UUID: Int] = [:]
    private var midiBudgetShown: [UUID: Int] = [:]
    private var tickBudgetShown = 0
    var midiScanCapped: Set<UUID> = []
    private var midiScanShown: Set<UUID> = []

    /// Fensterweite Step-Markierung (v1.20.17): Leser Statusleiste und Tastenbefehle.
    let stepSelection = StepSelectionState()

    // Convenience-Accessors — SequencerEngine+MIDILearn.swift (und andere Extensions)
    // können engine.patternSwitchCC / engine.learnMode etc. weiterhin direkt nutzen.
    // Kein @Published — feuern kein engine.objectWillChange.
    var patternSwitchCC: Int {
        get { midiLearnState.patternSwitchCC }
        set { midiLearnState.patternSwitchCC = newValue }
    }
    var trackMuteCCs: [Int] {
        get { midiLearnState.trackMuteCCs }
        set { midiLearnState.trackMuteCCs = newValue }
    }
    var learnMode: Bool {
        get { midiLearnState.learnMode }
        set { midiLearnState.learnMode = newValue }
    }
    var learnTarget: (track: Int, step: Int)? {
        get { midiLearnState.learnTarget }
        // Nur bei echter Änderung schreiben: `learnTarget` ist @Published und wird von jeder
        // Step-Taste beobachtet; ein gleichbleibendes `nil` (jede Strukturänderung setzt es)
        // weckte sonst alle Tasten aller Spuren (v1.20.8, Messung Einfügen).
        set {
            let old = midiLearnState.learnTarget
            guard old?.track != newValue?.track || old?.step != newValue?.step else { return }
            midiLearnState.learnTarget = newValue
        }
    }

    // MARK: - PresetEditorState (Pre-Lane Slice C)
    //
    // Ausgelagert aus SequencerEngine: swing, hasUnsavedChanges, currentPresetURL,
    // recentFiles, lastErrorMessage, clipboard, stepClipboard.
    // Preset-I/O-Writes feuern nur presetEditorState.objectWillChange —
    // nicht mehr engine.objectWillChange. TransportView und StepSelectionCommands
    // subscriben direkt via @EnvironmentObject PresetEditorState.
    let presetEditorState = PresetEditorState()

    // Convenience-Accessors — Nicht-View-Code (Extensions, AppDelegate) kann
    // engine.hasUnsavedChanges etc. weiterhin direkt lesen/schreiben.
    // Kein @Published — feuern kein engine.objectWillChange.
    /// Nicht-fataler Hinweis des letzten `loadData` (z. B. nicht wiederherstellbare Loops).
    var loadWarning: String?
    var lastErrorMessage: String? {
        get { presetEditorState.lastErrorMessage }
        set { presetEditorState.lastErrorMessage = newValue }
    }
    var hasUnsavedChanges: Bool {
        get { presetEditorState.hasUnsavedChanges }
        set { presetEditorState.hasUnsavedChanges = newValue }
    }
    var currentPresetURL: URL? {
        get { presetEditorState.currentPresetURL }
        set { presetEditorState.currentPresetURL = newValue }
    }
    var recentFiles: [URL] {
        get { presetEditorState.recentFiles }
        set { presetEditorState.recentFiles = newValue }
    }
    var clipboard: Pattern? {
        get { presetEditorState.clipboard }
        set { presetEditorState.clipboard = newValue }
    }
    var stepClipboard: [Step] {
        get { presetEditorState.stepClipboard }
        set { presetEditorState.stepClipboard = newValue }
    }

    let midi = MIDIManager()

    // Externe Clock: BPM-Schätzung aus Pulsabstand.
    // Nur vom MIDI-Read-Thread geschrieben — kein Sharing, kein Lock nötig.
    private var extPulseCount:  Int    = 0
    private var extBeatStart:   UInt64 = 0
    /// Messfassung, unter der die laufende Messung begann (R68-01, R69-01, MIDI-Thread).
    private var extMeasureSeen: UInt32 = 0
    /// Paketzeit des letzten gezählten F8 und größter Abstand im laufenden Fenster (R70-01/02, R71-03, MIDI-Thread).
    private var extLastPulse: UInt64 = 0
    private var extMaxGap: UInt64 = 0

    // Externe Clock (v1.15.1, Codex T1): Zeitbezug ist der Paketzeitstempel des 0xF8, nicht
    // die Ankunft des Callbacks; jeder Puls — auch der erste — wird um denselben festen
    // Vorlauf `extLookaheadMach` später geplant. Früher: Callbackzeit + EMA eines Pulses,
    // erster Puls ohne Vorlauf (Phasensprung nach dem Start, Bündelung verfälschte die EMA).
    /// Vorlauf im EXT-Modus: 10 ms + ein Ausgabepuffer (Renderhorizont gehosteter
    /// Instrumente/Loops, Codex T3). Main setzt, MIDI-Read-Thread liest.
    private let extLookaheadMach = ManagedAtomic<UInt64>(0)
    /// Externer Stopp/Neustart der laufenden Sitzung (MIDI-Thread): Kante der Audio-Spuren auf Paketzeit plus
    /// Vorlauf; Main übernimmt sie beim Abschluss statt der eigenen Uhrzeit (R9d-06, R9e-05).
    private let extEdgeCandidate = ManagedAtomic<UInt64>(0)
    /// Messfassung der EXT-Tempomessung (R69-01/03, R70-04, R71-02): Main zählt sie bei jedem Quellenwechsel und jedem
    /// Wechsel des Clock-Eingangs hoch, nicht bei Vorbereitung, Stopp oder FA/FB — die Messung gilt dem Master, nicht
    /// der Sitzung. Der MIDI-Read-Thread liest sie vor dem Transportwort; ein F8 einer anderen Fassung beginnt neu,
    /// Main nimmt eine Schätzung nur in ihrer Fassung an. Ein Fenster mit einer Lücke (Taktlücke an FA/FB, Paket von vor
    /// einem Wechsel) verwirft die Lückenprüfung beim Fensterabschluss (R70-01/02, R71-03).
    /// Die Variablen oben schreibt ausschließlich der MIDI-Read-Thread.
    private let extMeasureEpoch = ManagedAtomic<UInt32>(0)

    // MARK: - Playback Snapshot (E3, RT-3, S01)
    //
    // Publikation und Erwerb des Bundles besitzt `SnapshotPublisher` (Hazard-Pointer-
    // Protokoll und Ordnungsbeweis dort). Die Engine baut Bundles und ruft publish/acquire.
    let publisher = SnapshotPublisher()

    /// Exklusiver Tick-Zutritt (RT-3a, seit v1.12.19 als CAS — siehe `enterTick()`):
    /// true, solange ein Tick läuft — vom Zutritt bis nach dem letzten MIDI-Send dieses
    /// Ticks, gleich ob er vom internen Clock-Thread oder vom MIDI-Read-Thread kommt.
    /// stop() wartet auf false, bevor es Snapshot-Box oder Notenbuch anfasst.
    @inline(__always) private var activeTick: ManagedAtomic<Bool> { kernel.activeTick }
    /// RT-3b: true zwischen „Sync-Spin-Backstop in stop() erreicht" und dem
    /// tatsächlichen Abschluss des aufgeschobenen RT-State-Teardowns. Nur
    /// Main-Thread (stop()/play()/startFromExternal() und der Async-Retry
    /// laufen alle auf der Main-Queue — GCD serialisiert sie, kein Atomic
    /// nötig). Schließt Codex-Befund H3: der frühere Backstop-Pfad in stop()
    /// führte den Teardown trotz activeTick == true durch (H2 in anderer
    /// Form). Jetzt gilt hart: activeTick == true ⇒ nie freigeben, auch nicht
    /// auf dem Timeout-Pfad — stattdessen aufschieben, bis wirklich quieszent.
    /// Sitzung, deren Abschluss läuft (Quieszenz abwarten, dann abbauen). Main.
    private var finishingSession: UInt32?
    // MARK: Runtime-Slots (v1.12.19 — Topologie reist im Snapshot)
    //
    // Fester Block von `runtimeSlotCount` TrackRuntimes, einmal in init alloziert und nie
    // in der Größe verändert. AUSSCHLIESSLICH der Tick-Thread liest/schreibt ihn (innerhalb
    // des activeTick-Fensters). Der Main-Thread fasst ihn nie an: er vergibt nur Slot +
    // Epoche pro Track-Identität (`slotByTrack`) und schreibt beides in den Snapshot. Der
    // Tick-Thread vergleicht je Track `runtime.epoch` mit `snapshot.epoch` und beginnt bei
    // Abweichung frisch. Damit gibt es keinen Versatz mehr zwischen Snapshot-Topologie und
    // Runtime-Zuordnung (früher: getrennte Command-Mailbox, Befund B3) und keine
    // Strukturmutation eines Arrays im Tick-Pfad.
    static let runtimeSlotCount = TickKernel.runtimeSlotCount
    /// Obergrenze für neue Spuren je Pattern: aktuelles + vorgemerktes Pattern müssen
    /// zusammen in den Slot-Block passen, sonst blieben Spuren stumm.
    static let maxTracksPerPattern = runtimeSlotCount / 2
    /// Mit Freeze zählt die Zahl der Runtime-Identitäten (Spur 1 + Freeze-Spuren, R29b-04).
    /// Abschnitte mit mehreren Quellen je Zeile (Codex 95-4): eine neue Zeile belegt in jedem Abschnitt höchstens eine
    /// weitere Spur — die ungekürzte Belegung muss danach noch passen, sonst kürzte die Wiedergabe und das Laden lehnte ab.
    var canGrowTracks: Bool {
        patterns.indices.allSatisfy { patterns[$0].tracks.count < Self.maxTracksPerPattern
            && (freezeRecords.isEmpty || runtimeIDs(of: $0).count < Self.maxTracksPerPattern) }
            && (song.scenes.isEmpty
                || arrangementLayout().cells.allSatisfy { Set($0.map(\.trackID)).count < Self.maxTracksPerPattern })
    }
    #if DEBUG
    private var rtRuntimes: UnsafeMutablePointer<TrackRuntime> { kernel.rtRuntimes }   // Test-Fenster
    #endif
    /// Main-only: Slot-Vergabe je Track-UUID. Slots bleiben belegt, solange der Track im
    /// aktuellen oder im vorgemerkten Pattern liegt.
    private var slotByTrack: [UUID: (slot: Int, epoch: UInt32)] = [:]
    /// Umkehrung von `slotByTrack` für die Anzeige: wem gehört ein Slot mit welcher Epoche.
    private var slotOwner = [(id: UUID, epoch: UInt32)?](repeating: nil, count: SequencerEngine.runtimeSlotCount)
    private var freeSlots: [Int] = Array((0..<SequencerEngine.runtimeSlotCount).reversed())
    private var nextSlotEpoch: UInt32 = 1
    /// Main-only: Aktivierungsnummer des aktuellen Patterns (siehe PlaybackStateBundle.serial).
    private var patternSerial = 1
    #if DEBUG
    var _patternSerialForTests: Int { patternSerial - 1 }
    var _tickActivations: (section: Int, music: Int) { kernel._activations }
    #endif
    /// Rückkanal des Tick-Pfads (Besitzer `TickKernel`): letzter Wechsel, Songende, Zähler.
    private var rtSwitchStamp: ManagedAtomic<UInt64> { kernel.rtSwitchStamp }
    private var rtLateTicks: ManagedAtomic<Int> { kernel.rtLateTicks }
    private var rtHorizonUnderruns: ManagedAtomic<Int> { kernel.rtHorizonUnderruns }
    private var rtPlanConflicts: ManagedAtomic<Int> { kernel.rtPlanConflicts }
    private var rtSongEnded: ManagedAtomic<Bool> { kernel.rtSongEnded }
    private var rtSongEndHost: ManagedAtomic<UInt64> { kernel.rtSongEndHost }
    /// Transportbesitz (v1.20.0, ENGINEERING „Transportbesitz“): Main-Buchführung neben dem
    /// gepackten Wert `kernel.transport`. Sitzung, deren Anzeige übernommen ist.
    private var uiSession: UInt32?
    /// Main hält `mainBusy` (Abschluss, Vorbereitung, Planinstallation): Rack-Pläne werden
    /// unter diesem Besitz direkt eingesetzt (`withQuiescentTransport`, Codex TP2/5).
    private(set) var ownsQuiescentTransport = false
    /// Audiokante des letzten Stopps (R9zl-02): wartende Takes werden erst danach eingesetzt — bis dorthin klingt
    /// der Live-Pfad (Hallfahne) aus.
    var freezeInstallNotBefore: UInt64 = 0
    /// Sitzung, deren Stopp ein lokaler Befehl gewonnen hat (Play/Stop/Songende auf Main): dann
    /// gibt FoF selbst 0xFC aus — ebenso für jede Sitzung mit eigener Startausgabe
    /// (`ownStartSession`, Tick-Beleg `rtOwnStart`). Externe Stopps/Neustarts einer vom Master
    /// gestarteten Sitzung geben nichts aus (Codex TI-02/TIR4-01).
    private var localStopSession: UInt32?
    /// Sitzung, für die FoF selbst 0xFA ausgegeben hat (EXT, lokaler Start). Ihr Abschluss gibt
    /// immer ein eigenes 0xFC aus, auch nach externem Stopp — kein unbeendetes eigenes Startsignal
    /// (Codex TIR3-01). Main ist seriell: das 0xFA liegt vor jedem Abschluss dieser Sitzung.
    private var ownStartSession: UInt32?
    /// Main hat den Stopp der Sitzung zum Songende T selbst gesetzt (Entscheidungszeit ≥ T).
    private var songEndStop: (session: UInt32, host: UInt64)?

    /// Token, mit dem die ClockSource gerade läuft (nil = steht).
    private var clockToken: UInt32?
    /// Einzähler (v1.20.333): Start aus dem Stillstand mit interner Clock; Zusatzvorlauf der Clock.
    var transportStoppedWithInternalClock: Bool { let w = kernel.word(); return w.phase == .stopped && w.source == .int }
    var clockExtraLeadNs: Double { audioClock.extraLeadNs }
    /// Main: vorgemerkter Stopp auf dem Endpuls (Host-Zeit, Sitzung).
    private var pendingSongStop: (host: UInt64, session: UInt32)?
    private var songStopScheduled = false

    // MARK: Song-Steuerung (Main-only, v1.14.0)
    /// Songplanung (Werttyp, Codex M6) und Plan-Linien/Sitzungen (R1/R6).
    private var songPlanner = SongPlanner()
    /// Startposition der laufenden Sitzung (v1.20.164): Einstieg in die erste Szene (Pulse) und
    /// Takt des ersten Pulses. Bleibt für die ganze Sitzung im Bündel gleich.
    private var sessionStart: (offset: Int, bar: Int, songBase: Int) = (0, 0, -1)
    private var hintSerial = 0
    #if DEBUG
    /// Tests: jede gezeigte Statuszeile in Reihenfolge.
    var _hintLog: [String] = []
    /// Tests: Ziel von „Speichern unter“ statt des Dialogs.
    var _chooseSaveURL: (() -> URL?)? = nil
    #endif
    /// Zählt registrierte Loop-Aufnahmen (R22-04: hat der Undo-Stopp eine beendet?).
    private var loopTakeRegistrations = 0
    #if DEBUG
    /// Tests: Undo-Schritte mit Transportvertrag, die ohne Prüfung aufgerufen wurden (dürfen nicht vorkommen).
    var _unguardedTransportUndo = 0
    #endif
    private var planLedger  = PlanLedger()
    typealias PlanEntry = PlanLedger.Entry
    static var songHorizon: Int { SongPlanner.horizon }
    /// Laufende Schreibsitzungen der Automation je Kanal (v1.20.241, Main).
    var automationSessions: [AutomationKey: AutomationWriteSession] = [:]
    var automationTimer: Timer?
    /// Kanäle, deren Fader gerade gegriffen ist (R19-01).
    var automationGrips: Set<AutomationKey> = []
    /// Nach dem Abschluss vor einem Projektwechsel: bis zum nächsten Start kein neuer Schreibdurchgang (R20-04).
    var automationWritingBlocked = false
    /// Griffe, die die Engine beendet hat, während der Regler noch gehalten wird (R22-03).
    var automationOrphanGrips: Set<AutomationKey> = []
    /// Ziele, die beim Start in Write standen (nur sie beginnen am Laufeinstieg), und zuletzt gesehener Modus je Ziel.
    var automationWriteAtStart: Set<AutomationKey> = []
    var automationLastMode: [AutomationKey: AutomationMode?] = [:]
    private var songRunStart: Int? { songPlanner.runStart }
    /// Laufender Song-Lauf für den Abspielpunkt im Arrangement (Main): Szene und Puls, auf dem er
    /// begann (seit Sitzungsbeginn); nil ohne Song-Lauf.
    var songRunAnchor: SongRunAnchor? {
        guard let scene = songPlanner.runStart else { return nil }
        let prev = songPlanner.previousRun
        return SongRunAnchor(run: .init(scene: scene, startPulse: songPlanner.runStartPulse, offset: songPlanner.runOffset),
                             entryPulse: songPlanner.entry?.pulse,
                             previous: prev.map { .init(scene: $0.scene, startPulse: $0.startPulse, offset: $0.offset) })
    }
    private var songNextScene: Int? { songPlanner.nextScene }
    private var sessionCounter: UInt32 { planLedger.session }

    // MARK: Notenbuch und Ausgabe (v1.16.0: eigener Besitzer `NoteOutput`, Codex M6)
    /// In `init` angelegt (lazy nur wegen der Abhängigkeit von `midi`/`rack`).
    private lazy var noteOut = NoteOutput(midi: midi, rack: rack)
    /// Der Off-Wächter braucht noch den Zeitpunkt des letzten externen Ticks.
    private var lastExtTickHost: ManagedAtomic<UInt64> { kernel.lastExtTickHost }
    /// Main-only: läuft während der Wiedergabe (siehe `startOffWatchdog`).
    private var offWatchdog: DispatchSourceTimer?

    // MARK: - TrackViewModel cache (Slice G)
    //
    // One TrackViewModel per TrackData, created lazily. Views never hold TrackData
    // directly; they receive TrackViewModel from this cache via viewModel(for:).
    // The cache is pruned after preset loads and newProject() to release stale VMs.
    private var vmCache: [UUID: TrackViewModel] = [:]
    private var chordLabelsPending = false

    /// Returns the cached TrackViewModel for `td`, creating one if needed.
    func viewModel(for td: TrackData) -> TrackViewModel {
        // Identität prüfen, nicht nur die UUID: nach Decode/Restore kann eine NEUE
        // TrackData-Instanz dieselbe UUID tragen. Ein VM auf die alte Instanz würde
        // Edits an einem Objekt zeigen, das Snapshot und Save nicht mehr lesen.
        if let vm = vmCache[td.id], vm.data === td { return vm }
        let vm = TrackViewModel(data: td)
        vmCache[td.id] = vm
        scheduleChordLabels()          // neue Zeile: Namen nachreichen
        return vm
    }

    /// Removes cache entries whose IDs are not in `liveIDs`.
    /// Call after preset load or newProject() to release ViewModels for discarded tracks.
    /// Verwirft alle ViewModels (Preset-Load, New Project).
    func resetVMCache() { vmCache.removeAll() }

    /// Undo-Manager des Fensters (von MainView gesetzt). Strukturoperationen, Paste und
    /// MIDI-Learn registrieren hier ihr Undo; Load/New leeren den Stack.
    /// Projektverlauf (v1.20.65): von der Engine erzeugt, nicht der des Fensters (Codex R20-02).
    let documentUndo = DocumentUndoManager()
    /// Wohin die Engine Undo registriert; in der App `documentUndo` (`useDocumentUndo`), in Tests
    /// nil oder ein eigener.
    weak var undoManager: UndoManager? {
        didSet {
            if let d = undoManager as? DocumentUndoManager, d.engine == nil { d.engine = self }
            observeUndoManager()
        }
    }
    /// App-Start: Projektverlauf ist der Undo-Manager der Engine und der Ansichten.
    func useDocumentUndo() { undoManager = documentUndo }

    /// App endet (`applicationShouldTerminate`, Codex R22/R23): Wiedergabe gesperrt, anhalten, dann
    /// den ruhenden Transport dauerhaft beanspruchen (`mainBusy`, nie wieder verlassen): danach startet
    /// weder ein Master (0xFA/0xFB, Folgestart) noch tritt ein Tick ein. Erst mit diesem Besitz und
    /// ohne aktiven Tick baut Main MIDI ab — kein Abbau nach Frist. Läuft der Master wieder an, wird
    /// erneut angehalten. `done` kommt nach dem Abbau.
    private(set) var midiShuttingDown = false
    /// Externe Vorhörnoten, deren zeitgesteuertes Off noch aussteht (R24-02).
    /// Mit dem Ausgang des Ons (R25-01): das Off geht dorthin, auch nach einem Gerätewechsel.
    struct PreviewOff: Equatable { let channel: Int; let note: Int; let output: MIDIEndpointRef; var token = UUID() }
    var pendingPreviewOffs: [PreviewOff] = []
    private var shutdownClaimed = false
    private var shutdownDone: [() -> Void] = []
    func shutdownMIDI(_ done: (() -> Void)? = nil) {
        if let done { shutdownDone.append(done) }
        if midi.isClosed { flushShutdown(); return }
        guard !midiShuttingDown else { return }
        midiShuttingDown = true
        freezeParked.removeAll()                       // beim Beenden nichts mehr umschalten (R9zl)
        stop()
        continueMIDIShutdown()
    }
    private func continueMIDIShutdown() {
        if !shutdownClaimed {
            if kernel.transition({ TransportCore.enterMainBusy($0) }) != nil {
                shutdownClaimed = true
            } else if kernel.word().phase == .running {
                stop()                                   // Master startete im Fenster: erneut anhalten
            }
        }
        if shutdownClaimed, !activeTick.load(ordering: .sequentiallyConsistent) {
            // Vorhörnoten über den noch gültigen Ausgang abschließen (R24-02).
            stopPreview()
            pendingPreviewOffs.forEach { midi.previewOff(channel: $0.channel, note: $0.note, to: $0.output) }
            pendingPreviewOffs = []
            midi.cleanup()
            flushShutdown()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in self?.continueMIDIShutdown() }
    }
    private func flushShutdown() {
        let d = shutdownDone; shutdownDone = []
        d.forEach { $0() }
    }
    #if DEBUG
    var _midiClosed: Bool { midi._closed }
    #endif

    /// Vor Undo/Redo des Projektverlaufs (aus `DocumentUndoManager`, vor der Transportprüfung).
    /// false: eine Geste hält eine MIDI-Lane oder ein Take wartet auf sie — Undo/Redo unterbleibt,
    /// beide Stapel bleiben unberührt (R28f-03).
    @discardableResult
    func prepareDocumentUndo() -> Bool {
        if regionGestureActive || rack.linear.gestureActive { showTransportHint(strings.undoWhileEditing); return false }
        // Mitschrift, deren Stopp noch abschließt: ihr Schritt kommt gleich (R36-05).
        if performance.recording, !isPlaying || transportStopping { showTransportHint(strings.undoTakeFinishing); return false }
        rack.settleLoopTakes()
        if let r = _midiRecorder, !r.settle() { showTransportHint(strings.undoWhileRecordingSettles); return false }
        // Take der linearen Spur unterwegs: sein Undo-Schritt kommt erst noch (R9e-06).
        if rack.linear.takesInFlight { rack.linear.refresh(); showTransportHint(strings.undoWhileLinearTake); return false }
        return true
    }

    /// Vor Dokument-Undo/Redo beendete Aufnahmen abschließen (v1.20.39, Codex R3-02): sonst
    /// stünde der Schritt der eben beendeten Aufnahme noch nicht auf dem Stapel.
    private var undoObservers: [NSObjectProtocol] = []
    private func observeUndoManager() {
        undoObservers.forEach(NotificationCenter.default.removeObserver)
        undoObservers = []
        // Der Projektverlauf schließt Aufnahmen selbst ab, einmal vor seiner Prüfung (R21-03).
        guard let um = undoManager, !(um is DocumentUndoManager) else { return }
        for n in [NSNotification.Name.NSUndoManagerWillUndoChange, .NSUndoManagerWillRedoChange] {
            undoObservers.append(NotificationCenter.default.addObserver(forName: n, object: um, queue: nil) { [weak self] _ in
                // Nur auf Main (App); Tests rufen Undo teils von anderen Threads.
                guard Thread.isMainThread else { return }
                MainActor.assumeIsolated { self?.rack.settleLoopTakes(); self?._midiRecorder?.settle() }
            })
        }
    }

    func pruneVMCache(keeping liveIDs: Set<UUID>) {
        vmCache.keys
            .filter { !liveIDs.contains($0) }
            .forEach { vmCache.removeValue(forKey: $0) }
        playbackDisplay.prune(keeping: liveIDs)
    }

    // MARK: - Infrastruktur (Display-Buffer, Event-Buffer, Timer, ClockSource)
    private let displayBuffer      = DisplayEventBuffer()
    /// Engine-Event-Buffer für RT-sichere Main-Thread-Mutationen (A2+A3).
    /// Produzent: Tick-Thread (advanceSteps). Konsument: displaySignal handler.
    private let engineEventBuffer  = EngineEventBuffer()
    /// Gehört dem Tick-Kern (Weckruf aus dem Tick); Main legt ihn in init an.
    private var displaySignal: DispatchSourceUserDataOr? {
        get { kernel.displaySignal } set { kernel.displaySignal = newValue }
    }
    /// Tick-Pfad (v1.16.0, Codex M6). In `init` angelegt, bevor ein Tick laufen kann.
    private lazy var kernel = TickKernel(publisher: publisher, noteOut: noteOut, outputs: rack.tickOutputs, midi: midi,
                                         displayBuffer: displayBuffer, engineEventBuffer: engineEventBuffer)

    var kernelFreezeMixed: ManagedAtomic<UInt64> { kernel.freezeMixed }
    /// Eingefrorene Kanäle, deren Take im letzten Snapshot keinen Slot bekam (R9zg-01).
    var freezeUnbound = Set<UUID>()
    /// Fertig gerechnete Takes, die auf den Stopp warten (R9zj-02, R9zk): im Lauf wird nicht umgeschaltet — die
    /// schon zum Instrument geplanten Anschläge gingen dabei verloren. Wie in Logic: eingesetzt im Stillstand.
    var freezeParked: [UUID: () -> Void] = [:]
    private var thawingUnbound = false
    func kernelFreezeMixedEpoch(_ r: Int) -> UInt32 { kernel.freezeMixedEpoch[r].load(ordering: .relaxed) }
    /// AU-Host (v1.13.0): Instrumentenkanäle, Effekte, Mixer. Main-eigen; der Tick-Pfad
    /// erreicht nur die festen Ereigniswarteschlangen (`rack.queues[route]`).
    let rack = InstrumentRack()
    /// Live-Spiel über MIDI-Keyboards (v1.20.23): Instrument der Spur im Fokus.
    /// MIDI-Aufnahme der MIDI-Spuren (v1.20.93, `MIDIRecording.swift`).
    /// Erst bei Bedarf angelegt; die Abschluss-Haken fragen `_midiRecorder` ohne Anlegen.
    private(set) var _midiRecorder: MIDIRecorder?
    var midiRecorder: MIDIRecorder {
        if let r = _midiRecorder { return r }
        let r = MIDIRecorder(engine: self, ring: liveKeys.recordRing, link: kernel.midiRecordLink)
        _midiRecorder = r
        return r
    }
    #if DEBUG
    /// Tests: Hostzeit des Schleifenbeginns der aufnehmenden Spur, wenn der Anker gilt.
    var _midiAnchorHost: UInt64? { _midiRecorder?._loopStart }
    var _midiRecordLink: MIDIRecordLink { kernel.midiRecordLink }
    #endif
    /// Laufende Transport-Sitzung (Abschnitt der MIDI-Aufnahme); nil außerhalb von `running`.
    /// Transport ruht vollständig (kein Tick, kein Stopp unterwegs); EXT wartet dabei auf 0xFA (`armed`).
    var transportIdle: Bool { let p = kernel.word().phase; return p == .stopped || p == .armed }
    /// Ein Stopp ist unterwegs (auch ein externer, den Main noch nicht übernommen hat).
    var transportStopping: Bool { kernel.word().phase == .stopping }
    var runningSessionID: UInt32? {
        let w = kernel.word()
        return w.phase == .running ? w.session : nil
    }

    /// Eine Geste hält gerade die Regionen einer MIDI-Lane (Regionsspur, Piano Roll).
    var regionGestureActive: Bool {
        patterns.contains { $0.tracks.contains { $0.lane.kind == .midi && $0.lane.regionsOwner != nil && !$0.lane.regionsRecording } }
            || linearMIDI.tracks.contains { $0.lane.regionsOwner != nil && !$0.lane.regionsRecording }   // R11a-09
    }

    private(set) lazy var liveKeys = LiveKeys(queues: rack.queues, count: InstrumentRack.maxChannels, owner: rack,
                                              effectQueues: rack.effectQueues, effectCount: InstrumentRack.effectQueueCount)
    private var liveFocusSink: AnyCancellable?
    private var learnModeSink: AnyCancellable?
    // Learn (v1.20.37/38): gehaltene Tasten (Gerät, Kanal, Ton → Anzahl) und gesammelter Akkord
    // bis zum Loslassen der letzten; Sitzung gebunden an Pattern und Spur des Ziels.
    struct LearnKey: Hashable { var source: UInt32; var channel: Int; var note: Int }
    var learnHeld: [LearnKey: Int] = [:]
    var learnChord: [Int] = []
    var learnVelocity = 0
    weak var learnTargetPattern: Pattern?
    var learnTargetTrackID: UUID?

    /// Interne Clock-Quelle.
    /// onTick → clockTick(at:) → advanceSteps(tickTime:).
    private let audioClock         = ClockSource()

    // MARK: - Clamp-Zähler (Besitzer `TickKernel`, nur diagnostisch)
    private var clampCountNotes: ManagedAtomic<Int> { kernel.clampCountNotes }
    private var clampCountClock: ManagedAtomic<Int> { kernel.clampCountClock }
    #if DEBUG
    /// Letzter vom Drain gelesener clampCountNotes-Wert — für Delta-Erkennung.
    /// Nur Main-Thread (Drain-Handler).
    private var _drainLastClampNotes: Int = 0
    private var _drainLastClampClock: Int = 0

    #endif

    // MARK: - MIDI-Start-Timing (Arch-Slice-16b)
    //
    // Im INT-Modus wird 0xFA (MIDI Start) NICHT sofort bei play() gesendet.
    // Stattdessen sendet clockTick() es auf dem Tick-Thread mit demselben
    // Future-Timestamp wie den ersten 0xF8-Puls.
    //
    // Grund: ein sofort gesendetes 0xFA läge um den Tick-Vorlauf (ein Tick-Intervall
    // + ClockSource.emitMargin) vor dem ersten 0xF8. Das externe Gerät setzte Beat 1
    // auf „jetzt" und fände den ersten Puls verspätet → Resync-Ruckeln.
    //
    // Fix: 0xFA und erster 0xF8 landen gleichzeitig → sofortiger Lock, kein Ruckeln.
    //
    // Thread-Safety: ManagedAtomic<Bool> — atomar von Main-Thread geschrieben (play/stop),
    // atomar vom Tick-Thread gelesen und gelöscht (clockTick).
    private var midiStartPending: ManagedAtomic<Bool> { kernel.midiStartPending }

    // MARK: - RT-1: Playback-State-Ownership (v1.12.2)
    //
    // Der Tick-Thread (INT: Clock-Thread; EXT: MIDI-Read-Thread) las bisher
    // `isPlaying`, `clockMode` und `queuedPatternIndex` direkt aus den
    // `@Published`-Objekten (TransportState). Das sind Cross-Thread-Datenrennen:
    // Main-Thread schreibt, Audio-/MIDI-Thread liest ungeschützt (auf ARM64 ohne
    // TSO eine reale Gefahr für torn reads / Sichtbarkeitslücken).
    //
    // Fix: atomare Spiegel, geschrieben ausschließlich über die Computed-Property-
    // Setter (isPlaying/clockMode/queuedPatternIndex — alle Schreibpfade laufen dort
    // durch), gelesen vom Audio-/MIDI-Thread. Vorlage: `midiStartPending`.
    //
    // `queuedPatternAtomic`: Sentinel −1 = kein Wechsel angefragt (nil).
    // Laufzustand und Quelle: `kernel.transport` (v1.20.0).
    private let queuedPatternAtomic = ManagedAtomic<Int>(-1)

    #if DEBUG
    // RT-1: Test-only-Fenster auf die atomaren Playback-Spiegel und den
    // aktuell publizierten Bundle. Read-only, keine Mutation. Ermöglicht
    // Bundle-Konsistenz- und Pattern-Queue-Tests ohne Zugriff auf die
    // privaten Atomics.
    func _rt1PublishedBundle() -> PlaybackStateBundle? {
        publisher._publishedBundle
    }
    var _rt1QueuedPatternAtomic: Int  { queuedPatternAtomic.load(ordering: .acquiring) }
    var _rt1ClockIsInternal:     Bool { kernel.word().source == .int }
    var _rt1IsPlayingRT:         Bool { kernel.word().phase == .running }
    var _transportWord: TransportWord { kernel.word() }
    var _maxTransportRetries: Int { kernel.maxTransportRetries.load(ordering: .relaxed) }

    // RT-1a: Deterministisches Test-Setup für die clockTick-Modus-Invariante.
    // Baut Runtimes + Bundle wie play(), aber OHNE die ClockSource zu
    // starten — so lässt sich clockTick(at:) synchron und ohne Tick-Thread-
    // Race treiben. Nur für Unit-Tests der Producer-before-observer-Regel.
    var _testSession: UInt32 { sessionCounter }
    func _rt1SetupRuntimesForTest() {
        beginRuntimeSession()
        publishSnapshot()
        // Tick-Zutritt verlangt `running` mit passender Quelle; die UI bleibt unberührt.
        var w = kernel.word()
        w.phase = .running; w.session = sessionCounter; w.activation = w.nextActivation(); w.follow = false
        kernel.transport.store(w.packed, ordering: .sequentiallyConsistent)
    }
    /// Slot des Tracks an Position `track` im zuletzt publizierten Snapshot (−1 = keiner).
    private func _testSlot(track: Int) -> Int {
        guard let b = publisher.current?.bundle, b.snapshot.tracks.indices.contains(track) else { return -1 }
        return b.snapshot.tracks[track].slot
    }
    /// Aktueller Runtime-Step eines Tracks (Test-Fenster). −1 auch für „frisch": eine
    /// Runtime, deren Epoche noch nicht zur Slot-Vergabe passt, startet beim nächsten Tick neu.
    func _rt1CurrentStep(track: Int) -> Int {
        let slot = _testSlot(track: track)
        guard slot >= 0, let b = publisher.current?.bundle else { return -999 }
        let rt = rtRuntimes[slot]
        return rt.epoch == b.snapshot.tracks[track].epoch ? rt.currentStep : -1
    }

    /// Treibt genau einen internen Tick.
    func _rt2DriveOneTick(at ts: UInt64) { clockTick(at: ts) }
    /// Setzt den Cursor eines Tracks (Test-Tagging); bindet die Runtime dabei an die
    /// aktuelle Slot-Epoche, als hätte der Track bereits gespielt.
    func _rt2SetCurrentStep(track: Int, to value: Int) {
        let slot = _testSlot(track: track)
        guard slot >= 0, let b = publisher.current?.bundle else { return }
        rtRuntimes[slot].epoch = b.snapshot.tracks[track].epoch
        rtRuntimes[slot].armed = false
        rtRuntimes[slot].currentStep = value
    }
    /// pulseAccumulator eines Tracks (Read-only) — für Cursor-Erhalt-Prüfung.
    func _rt2PulseAccumulator(track: Int) -> Double {
        let slot = _testSlot(track: track)
        return slot >= 0 ? rtRuntimes[slot].pulseAccumulator : -1
    }
    /// Zahl der Tracks im zuletzt publizierten Snapshot (0 = kein Bundle publiziert).
    func _rt2RuntimeCount() -> Int { publisher.current?.bundle.snapshot.tracks.count ?? 0 }
    /// Sitzung des aktuell publizierten Bundles (nil = keins).
    var _publishedSession: UInt32? { publisher.current?.bundle.session }
    /// Tests (R29h-04): Zahl der vorausgeplanten Wechsel im veröffentlichten Bundle.
    var _publishedPlanCount: Int { publisher.current?.bundle.planCount ?? 0 }
    /// Aktives Pattern des zuletzt publizierten Bundles: Platz, Taktart, Spurzahl.
    var _publishedActive: (pattern: Int, meter: TimeSignature, tracks: Int)? {
        publisher.current.map { ($0.bundle.snapshot.pattern, $0.bundle.snapshot.meter, $0.bundle.snapshot.tracks.count) }
    }
    /// Spur des zuletzt publizierten Bundles: stumm und Route (Tests, R26-01).
    func _publishedTrack(_ i: Int) -> (muted: Bool, route: Int)? {
        guard let t = publisher.current?.bundle.snapshot.tracks, t.indices.contains(i) else { return nil }
        return (t[i].isMuted, t[i].route)
    }
    /// Zahl der aktuell vergebenen Runtime-Slots (Main-seitige Buchhaltung).
    var _slotsInUse: Int { slotByTrack.count }
    /// Track-Identität hinter einer Runtime-Bindung, wie sie die Anzeige auflöst.
    func _displayTrackID(slot: Int, epoch: UInt32) -> UUID? {
        guard slotOwner.indices.contains(slot), let o = slotOwner[slot], o.epoch == epoch else { return nil }
        return o.id
    }
    var _patternSerial: Int { patternSerial }
    /// Ticks, die abgewiesen wurden, weil bereits ein Tick lief (Tick-Zutritt).
    var _rejectedTicks: Int { kernel.rejectedTicks.load(ordering: .relaxed) }
    /// Spätester geplanter Off-Zeitpunkt einer Note im Notenbuch (0 = keiner).
    /// Spätestes bekanntes Off der Note (ungesendet oder gesendet); 0 = Buch leer.
    func _noteBookEntry(channel: Int, note: Int, route: Int = -1) -> UInt64 {
        let e = noteOut._entry(channel: channel, note: note, route: route)
        return max(e.pendingOff, e.sentOff)
    }
    func _noteBookPendingOff(channel: Int, note: Int, route: Int = -1) -> UInt64 {
        noteOut._entry(channel: channel, note: note, route: route).pendingOff
    }
    /// Treibt den Off-Wächter synchron, als stünde die externe Clock schon lange genug still.
    func _runOffWatchdogForTest() { flushOverdueOffsIfClockStalled(stallMach: 0) }

    // RT-3: Test-Fenster auf die Hazard-Pointer-Lebensdauer-Sicherung.
    var _rt3HazardRaw:     Int { publisher._hazardRaw }
    var _rt3AtomicRaw:     Int { publisher._publishedRaw }
    var _rt3CurrentBoxRaw: Int { publisher.current.map  { SnapshotPublisher.rawOf($0) } ?? 0 }
    var _rt3DeferredBoxRaw: Int { publisher._deferredRaw }
    /// Simuliert einen Audio-Leser mitten im Tick: Hazard auf die aktuell
    /// publizierte Box setzen.
    func _rt3AnnounceCurrentHazard() {
        publisher._announceCurrentHazard()
    }
    func _rt3ClearHazard() { publisher.release() }
    /// Welche Box der letzte Tick tatsächlich dereferenziert hat.
    var _rt3LastTickBoxRaw: Int { kernel._rt3LastTickBoxRaw }
    /// Weak-Sonde auf die aktuelle Box — beweist Deallozierung/Am-Leben-Bleiben.
    weak var _rt3WeakProbe: PlaybackBundleBox?
    func _rt3SetWeakProbeToCurrent() { _rt3WeakProbe = publisher.current }
    var _rt3WeakProbeAlive: Bool { _rt3WeakProbe != nil }
    func _rt3DriveOneTick(at ts: UInt64) { clockTick(at: ts) }

    // S01: Test-Fenster an den echten Grenzen des Snapshot-Erwerbs. Der Hook läuft
    // synchron auf dem Reader-Thread; ein Test, der darin publishSnapshot() aufruft,
    // erzwingt Pointerwechsel deterministisch (kein Allocator-Zufall). Nur DEBUG —
    // der Produktionsbuild enthält weder Hook noch Aufruf.
    typealias _S01Stage = SnapshotPublisher.Stage
    var _s01AcquireHook: ((_S01Stage, Int) -> Void)? {
        get { publisher._acquireHook } set { publisher._acquireHook = newValue }
    }
    var _s01ForceExhaustion: ManagedAtomic<Bool> { publisher._forceExhaustion }
    /// Anzahl publishSnapshot()-Aufrufe (nur Main schreibt) — Diagnose für Swing-/Main-Hop-Tests.
    private(set) var _s01PublishCount = 0
    /// Anzahl abgebrochener Gesamttick wegen erschöpftem Erwerb (Atomic-Spiegel).
    var _s01AcquireFailures: Int { publisher.acquireFailures }
    /// Entscheidungsstellen der Clock-Ausgabe in clockTick (Aufruf von sendClock/sendStartRT).
    /// Zählt nur den Sendeentschluss, keine CoreMIDI-Bytes (Beobachtungsnaht: Slice S04).
    var _s01ClockSendCount: Int { kernel._s01ClockSendCount }
    var _s01StartSendCount: Int { kernel._s01StartSendCount }
    var _s01MidiStartPending: Bool { midiStartPending.load(ordering: .acquiring) }
    func _s01ArmMidiStart() { midiStartPending.store(true, ordering: .releasing) }
    func _s01PulseAccumulator(track: Int) -> Double { _rt2PulseAccumulator(track: track) }
    /// Deinit-Sonde an der aktuell publizierten Box (feuert auf dem Thread, der die letzte Referenz löst).
    func _s01SetDeinitProbeOnCurrent(_ probe: @escaping () -> Void) { publisher.current?._deinitProbe = probe }
    /// Sonde (Deinit + Weak) auf die Box, die der Reader gerade hält (`_rt3LastTickBoxRaw`).
    /// Nur aufrufen, während der Reader geparkt ist — sein Hazard hält die Box am Leben.
    func _s01ProbeHeldBox(_ probe: @escaping () -> Void) {
        guard let p = UnsafeRawPointer(bitPattern: _rt3LastTickBoxRaw) else { return }
        let box = Unmanaged<PlaybackBundleBox>.fromOpaque(p).takeUnretainedValue()
        box._deinitProbe = probe
        _rt3WeakProbe = box
    }

    // RT-3a: Test-Fenster auf die Stop-/External-Clock-Quieszenz.
    /// Einmaliger Pause-Hook mitten in advanceSteps() (nach Snapshot-Erwerb +
    /// Hazard-Announce, vor MIDI-Emission) — Test-Fenster, um einen externen
    /// Tick deterministisch mitten im Lauf zu parken. No-op wenn nil; feuert
    /// höchstens einmal (selbst-löschend), kein Folge-Tick pausiert versehentlich.
    var _rt3aPausePoint: (() -> Void)? {
        get { kernel._rt3aPausePoint } set { kernel._rt3aPausePoint = newValue }
    }
    var _rt3aActiveTick: Bool { activeTick.load(ordering: .acquiring) }
    /// Treibt den EXTERNEN Clock-Pfad direkt (tick(scheduledAt:) ist private) —
    /// exakt der Aufrufpfad von midi.onClockPulse auf dem MIDI-Read-Thread.
    /// Seit v1.20.0 unter der aktuellen Quelle (Tests nutzen den Haken auch im INT-Modus).
    func _rt3aDriveOneExternalTick(at ts: UInt64) { kernel._tickUnderCurrentSource(scheduledAt: ts) }
    var _extLookaheadMach: UInt64 { extLookaheadMach.load(ordering: .relaxed) }
    var _skipReconcileOnce = false
    /// Tests (R68-01): im F8-Pfad nach dem Lesen des Transportworts, vor dem Messbeginn.
    var _afterF8Capture: (() -> Void)?
    /// Tests (R65-02): unmittelbar vor dem Quellen-CAS in `setClockMode`.
    var _beforeModeCAS: (() -> Void)?
    /// Tests: Tempo, mit dem der letzte Tick geantwortet hätte.
    var _lastTickBPM: Double { kernel._rtTickBPM }
    /// Tests: Zahl der Tempoentscheide im Tick (Fortschritt eines getriebenen Ticks).
    var _tempoDecisions: Int { kernel._tempoDecisions }
    /// Nur Tests: Main sieht vollzogene Wechsel des Ticks nicht, bis wieder false (alle Abgleiche).
    var _holdReconcile = false
    var _horizonUnderruns: Int { rtHorizonUnderruns.load(ordering: .relaxed) }
    var _planConflicts: Int { rtPlanConflicts.load(ordering: .relaxed) }
    var _clockExtraLeadNs: Double { audioClock.extraLeadNs }
    var _lateTicks: Int { rtLateTicks.load(ordering: .relaxed) }

    // RT-3b: Test-Fenster auf den Fail-Safe Deferred Cleanup.
    var _rt3bCleanupPending: Bool { finishingSession != nil }

    // RT-4a: Test-Fenster auf die Catch-up-/Resync-Strategie (geclampte
    // ausgehende 0xF8-Pulse werden verworfen statt gebursted — die interne
    // Step-Fortschreibung in advanceSteps() bleibt davon unberührt, s.
    // clockTick() unten).
    var _rt4ClampCountClock: Int { clampCountClock.load(ordering: .relaxed) }

    // RT-4b: Test-Fenster auf den RT-sicheren PRNG — deterministischer Seed
    // für reproduzierbare Zufalls-Assertions (Random-Direction, Probability-Gate).
    func _rt4bSetRandomSeedForTest(_ seed: UInt64) { kernel.rtRandom = RTRandom(seed: seed) }
    #endif

    // Zeitumrechnung: `HostTime` (v1.16.1). Die Engine-Namen bleiben als Weiterleitung.
    private static var machTimebase: mach_timebase_info_data_t { HostTime.timebase }
    @inline(__always)
    static func shifted(_ t: UInt64, bySeconds seconds: Double) -> UInt64 { HostTime.shifted(t, bySeconds: seconds) }
    static func machToNanos(_ t: UInt64) -> UInt64 { HostTime.machToNanos(t) }
    static func nanosToMachTime(_ ns: UInt64) -> UInt64 { HostTime.nanosToMachTime(ns) }

    /// RT-SAFE: Klemmt einen MIDITimeStamp auf ≥ jetzt + 1 ms.
    /// Identische Logik wie der Safety-Clamp in advanceSteps() — als shared Helper extrahiert,
    /// damit clockTick() denselben Clamp-Boden verwenden kann.
    /// @inline(__always): Keine Call-Overhead im Tick-Thread-Pfad.
    @inline(__always)
    private var cancellables:      Set<AnyCancellable> = []
    /// Per-Track-Mutations subscribing bag — rebuilt automatically whenever the
    /// pattern / track structure changes. Cleared at the start of every
    /// `rebuildAllTrackSubs(for:)` call.
    private var trackChangeSubs:      Set<AnyCancellable> = []
    /// Structural subscriptions — one per Pattern, watching `pattern.$tracks`.
    /// Cleared and rebuilt alongside `trackChangeSubs`.
    private var patternStructureSubs: Set<AnyCancellable> = []
    /// RunLoop-coalescing gate for `publishSnapshot()`.
    ///
    /// Set to `true` when the first `td.changed` fires during a RunLoop pass and
    /// a `main.async` snapshot rebuild is already enqueued. Subsequent fires within
    /// the same synchronous execution path skip the enqueue — only one snapshot
    /// is published per RunLoop pass regardless of how many `changed.send()` calls
    /// arrived (e.g. dragging velocity across 16 steps fires 16 sends → 1 snapshot).
    ///
    /// The async closure always resets the flag **before** the `isPlaying` guard so
    /// the flag is never left `true` after the closure runs, even on a Stop/Play cycle.
    private var snapshotPending = false
    /// Main-only: true, während die EXT-Clock-BPM-Schätzung `bpm` schreibt (kein Dirty-Flag).
    private var applyingExternalBPMEstimate = false
    /// Wiedergabetempo setzen, ohne das Projekttempo zu ändern (EXT-Schätzung, Rückkehr zum Projekttempo).
    func applyExternalBPMEstimate(_ value: Double) {
        applyingExternalBPMEstimate = true
        bpm = value
        applyingExternalBPMEstimate = false
    }
    /// Main-only: ein asynchroner Speichervorgang läuft (v1.16.1).
    var saveInFlight = false
    /// Zählt Dokumentwechsel (Laden, Neu, Assistenten-Projekt): ein Speicherrückruf gilt nur
    /// für das Dokument, an dem er begann (Codex R12-02).
    var documentEpoch = 0
    /// Laufender DAWproject-Import (v1.20.236, R16-01): nur der zuletzt begonnene wird übernommen.
    var dawImportTicket: UInt64 = 0
    /// Projektversionen (v1.20.78, Total Recall); Tests setzen einen eigenen Ordner.
    lazy var projectVersions: ProjectVersions = .shared
    #if DEBUG
    /// Tests: hält einen Speichervorgang nach dem Kodieren an, bis die Fortsetzung läuft.
    var _parkSave: ((@escaping () -> Void) -> Void)?
    /// Tests: Taktart des aktiven Patterns in jedem veröffentlichten Snapshot.
    var _onPublishMeter: ((TimeSignature) -> Void)?
    #endif
    var currentPattern: Pattern { patterns[currentPatternIndex] }

    init() {
        _ = kernel    // jetzt (Main) anlegen, samt `noteOut` — der Tick-Pfad darf nie eine
                      // lazy-Initialisierung auslösen
        documentUndo.engine = self
        // Plan A3: Fokus (Arrangement / Pattern-Editor) bestimmt, was Play spielt.
        workspaceState.onFocusChange = { [weak self] in self?.focusDidChange(to: $0) }
        // Kaltstart wie „Neu“ (Codex 98-8): Fokus im Arrangement, Song-Modus.
        songState.song.enabled = workspaceState.focus == .arrangement
        midi.liveKeys = liveKeys        // vor `setup`: der Empfangsthread liest es danach nur
        midi.setup()
        // Learn hört den Keyboard-Eingang nur, solange Learn an ist (v1.20.37).
        learnModeSink = midiLearnState.$learnMode.removeDuplicates().sink { [weak self] on in
            guard let self else { return }
            self.midi.learnListening.store(on, ordering: .relaxed)
            self.bumpLearnGeneration()
        }
        liveFocusSink = stepSelection.laneFocus.$trackID.removeDuplicates()
            .sink { [weak self] id in DispatchQueue.main.async { self?.updateLiveKeys(focus: id) } }
        loadRecentFiles()
        startDisplaySignal()
        // AU-Host: Änderungen am Rack sind Projektänderungen; eine neue Slot-Zuordnung muss
        // in den Playback-Snapshot. Bei Struktur-Undo bleibt die Ziel-ID erhalten.
        rack.onProjectChange = { [weak self] in
            guard let self else { return }
            self.presetEditorState.markChanged()
            // Plug-in-Kette eines eingefrorenen Kanals geändert (Überbrücken, Effekt): auftauen (v1.20.113).
            if !self.freezeRecords.isEmpty, self.validateFreezes() {
                DispatchQueue.main.async { [weak self] in self?.publishSnapshot() }
            }
        }
        rack.onRoutingChange = { [weak self] in
            guard let self else { return }
            // Keyboard-Ziel auch im Stillstand nachführen: ein gerade geladenes Instrument ist
            // sofort spielbar, ohne Fokuswechsel (Stephan 25.11.).
            self.resumeFreezes()
            if self.parameterLearn.trackID != nil { self.parameterLearnStructureDidChange() }   // Plug-in-Tausch (R29-12)
            self.controllerLearnStructureDidChange()                                          // zweite Lernphase (Codex 166-6)
            guard self.transportState.isPlaying else {
                self.validateFreezes(); self.updateLiveKeys()
                // Route einer linearen Spur geändert (Kanal gelöscht): vorbereitete EXT-Sitzung neu (R11b-02); kam ein
                // Master-Start zuvor, reicht die Übernahme den Stand nach (R11c-02).
                if !self.linearMIDI.tracks.isEmpty { self.republishOnTakeOver = true; self.armExternalStart() }
                // Plug-in-Kurven (R26-07/08): ein gerade geladenes Plug-in bekommt Bindung und Handwert jetzt, und ein
                // vorbereiteter EXT-Start übernimmt die neuen Ziele.
                if self.rack.channels.contains(where: { $0.automation.contains { !$0.target.isMixer } }) {
                    self.publishSnapshot()
                    if self.linearMIDI.tracks.isEmpty { self.republishOnTakeOver = true; self.armExternalStart() }
                }
                return
            }
            self.publishSnapshot()
        }
        rack.onFrozenWake = { [weak self] id in self?.frozenChannelNeeded(id) }
        automationPlacement.bind(self)
        rack.onOutputConfigChange = { [weak self] in self?.updateExtLookahead() }
        rack.onAutomationChange = { [weak self] in self?.publishSnapshot() }
        rack.onParameterTreeChange = { [weak self] in
            guard let self else { return }
            if self.controllers.phase == .parameter { self.cancelControllerLearn(announce: true) }
            self.parameterLearn.cancel()
        }
        rack.onParamBindRetry = { [weak self] in self?.publishSnapshot() }
        rack.onCCLimit = { [weak self] n in
            guard let self else { return }
            self.showTransportHint(self.strings.ccAutomationOverLimit(n))
        }
        _ = HostTime.ticksPerSecond        // vorwärmen: erste Nutzung sonst im Tick (Codex 26)
        installAutomationHooks()
        rack.onAutomationLaneChange = { [weak self] id in self?.automationLaneChanged(id) }
        rack.neededChannels = { [weak self] in self?.instrumentChannelsInUse() ?? [] }
        rack.onLoopTake = { [weak self] id, before, after in self?.registerLoopTake(id, before: before, after: after) }
        rack.linear.timeline = { [weak self] in self?.linearTimeline() }   // lineare Spuren (v1.20.175)
        rack.linear.songPulses = kernel.songPulseRing                    // Kartenpfad (Etappe 8a Schritt 3)
        rack.linear.sessionEnd = kernel.sessionEndEdge
        rack.linear.transportWord = kernel.transport
        rack.linear.endHistory = kernel.endHistory
        rack.linear.tickEnd = kernel.tickEndEdge
        rack.linear.wonStop = kernel.wonStopEdge
        rack.linear.onTake = { [weak self] id, region in self?.addLinearTake(id, region) }
        rack.linear.onRecordProblem = { [weak self] text in self?.showTransportHint(text) }
        observeTimelineInputs()                                           // Zeitachse Z1a (Codex 109)
        // Planinstallation (Zweig- und Busplan): eine vorbereitete EXT-Sitzung wird unter demselben Besitz aus
        // dem neuen Stand neu vorbereitet (Codex R17-01).
        rack.withQuiescentTransport = { [weak self] body in self?.withQuiescentTransport(rearmExternal: true, body) ?? false }
        rack.externalClock = { [weak self] in self?.kernel.word().source == .ext }
        rack.ownsTransportEdge = { [weak self] in self?.ownsQuiescentTransport ?? false }
        rack.onChannelRemoved = { [weak self] id in
            guard let self else { return }
            for pattern in self.patterns {
                for td in pattern.tracks where td.instrumentID == id {
                    td.instrumentID = nil
                    td.changed.send()
                }
            }
        }
        // onTick einmalig vor start() setzen — Lebenszyklus-Pflicht (ClockSource).
        // Der Clock-Thread erreicht nur den Tick-Kern (kein Engine-Zugriff, kein weak-Load).
        rack.diagnosticsTimeline = { [weak self] in
            guard let self else { return [:] }
            return ["lateTicks": self.rtLateTicks.load(ordering: .relaxed),
                    "reanchors": self.audioClock.reanchorCount,
                    "maxWakeMs": AudioDiagnostics.num(Float(self.audioClock.maxWakeLatenessMs)),
                    "liveReleaseRejected": self.liveKeys.releaseRejected.load(ordering: .relaxed)]
        }
        audioClock.onTick = { [kernel] token, timestamp in
            kernel.clockTick(token: token, at: timestamp)
        }
        setupMetronome()
        midi.onInputChanged = { [weak self] in
            guard let self else { return }
            self.extMeasureEpoch.wrappingIncrement(ordering: .releasing)   // neuer Master: neue Messung (R71-02)
            // Das gemessene Tempo des alten Masters gilt nicht für den neuen (R72-02): bis zur ersten Messung gilt
            // unter EXT das Projekttempo (Anzeige und, im Lauf, das EXT-Feld über den Tempo-Sink).
            if self.clockMode == .external, self.bpm != self.projectBPM { self.applyExternalBPMEstimate(self.projectBPM) }
        }
        midi.onClockPulse = { [weak self] packetTime in
            // Guard: nur im EXT-Modus verarbeiten.
            // Verhindert Doppel-Tick wenn ClockSource (INT) und eingehende
            // 0xF8-Nachrichten (z.B. aus Logic) gleichzeitig aktiv sind → vorher: 2× Tempo-Bug.
            // RT-1: atomarer Read statt @Published (läuft auf dem MIDI-Read-Thread).
            // v1.20.0: Aktivierung beim Empfang erfassen (Codex TP3-03); der Zutritt weist den
            // Puls ab, wenn seither gestoppt, neu gestartet oder die Quelle gewechselt wurde.
            guard let self else { return }
            let epoch = self.extMeasureEpoch.load(ordering: .acquiring)
            let captured = self.kernel.word()
            guard captured.source == .ext else { return }
            let now = packetTime
            #if DEBUG
            if let h = self._afterF8Capture { self._afterF8Capture = nil; h() }
            #endif
            if epoch != self.extMeasureSeen {
                self.extPulseCount = 0
                self.extMeasureSeen = epoch
            }
            // Rückschritt der Paketzeit: neues Fenster ab diesem Puls. Gleiche Zeit (gebündelte Pakete) zählt normal.
            if self.extPulseCount >= 1 {
                if now < self.extLastPulse { self.extPulseCount = 0 }
                else { self.extMaxGap = max(self.extMaxGap, now - self.extLastPulse) }
            }
            self.extLastPulse = now
            // BPM-Schätzung aus Pulsabstand: alle 24 Pulse (= 1 Beat) neu berechnen.
            // Aktualisiert die BPM-Anzeige im Takt des externen Masters.
            self.extPulseCount += 1
            if self.extPulseCount == 1 {
                self.extBeatStart = now
                self.extMaxGap = 0
            } else if self.extPulseCount > 24 {
                let tb = SequencerEngine.machTimebase
                let intervalMach = now - self.extBeatStart
                let intervalNS   = Double(intervalMach) * Double(tb.numer) / Double(tb.denom)
                // Lückenprüfung (R70-01/02, R71-03): der Mittelwert über 24 Abstände verträgt Jitter, Bündelung und
                // ungleichmäßige Folgen; ein einzelner Abstand über 2,5 Mittelwerten ist eine Lücke (Pause an FA/FB,
                // Paket von vor einem Wechsel) — keine Schätzung aus diesem Fenster. In Gleitkomma, ohne Überlauf.
                let gapped = Double(self.extMaxGap) * 24 > Double(intervalMach) * 2.5
                if intervalNS > 0, !gapped {
                    let calcBPM = (60_000_000_000.0 / intervalNS * 10).rounded() / 10
                    if calcBPM > 20 && calcBPM < 300 {
                        DispatchQueue.main.async { [weak self] in
                            // Beim Beenden eingereihte Schätzung verwerfen (R24-04); nach einem Quellenwechsel gehört
                            // sie nicht mehr dazu (Codex 37 B1) — an der Messfassung erkannt, auch im Stillstand bei
                            // gleicher Aktivierung (R69-01); FA/FB und Neuvorbereitung lassen sie gelten (R69-03, R70-04).
                            guard let self, !self.midiShuttingDown else { return }
                            guard self.kernel.word().source == .ext,
                                  self.extMeasureEpoch.load(ordering: .acquiring) == epoch else { return }
                            self.applyExternalBPMEstimate(calcBPM)
                        }
                    }
                }
                self.extPulseCount = 1
                self.extBeatStart  = now
                self.extMaxGap     = 0
            }
            // Fester Vorlauf ab der Paketzeit: konstante Phase zum Master, Future-Timestamps
            // für CoreMIDI, AU-Warteschlangen und Taktanker.
            self.tick(scheduledAt: packetTime &+ self.extLookaheadMach.load(ordering: .relaxed),
                      token: captured.activation)
        }
        // Externe Transportbefehle (v1.20.0): Wirkung im CAS auf dem MIDI-Read-Thread — eine
        // vorbereitete Sitzung startet sofort (der nächste 0xF8 ist Puls 0), Stop/Neustart sperrt
        // den Tick sofort. Main bereitet danach nur nach (`reconcileTransport`).
        // Externer Stopp/Neustart (R9e-05, R9f-04, R9g-04): Kante = Paketzeit + Vorlauf. Sie steht in `extStopEdge`,
        // BEVOR der Übergang sichtbar wird — Main, der den Stopp abschließt, findet sie und beendet die Taktanker
        // dort. Den Taktanker selbst senkt der MIDI-Thread erst nach gewonnenem Übergang; ein abgewiesener Befehl
        // nimmt die Kante zurück und lässt die Sitzung unberührt.
        let edgeClock = rack.loops.barClock
        midi.onTransportRT = { [weak self] e in
            guard let self else { return false }
            let cand = self.extEdgeCandidate.exchange(0, ordering: .relaxed)
            // Kante vorab, unabhängig vom ersten Blick auf den Transport: gilt nur, wenn der CAS selbst running →
            // stopping vollzieht (Quellenwechsel oder lokaler Start dazwischen, R9h-03, R9i-02); die Sitzung des
            // Taktankers dazu.
            let ends = cand != 0 && e != .cont
            var published: DoubleWord?
            var endBefore: DoubleWord?
            var endPublished: DoubleWord?
            // Die Kante entsteht in der Entscheidung selbst, für genau den Zustand, auf dem der CAS dann aufsetzt:
            // nur bei running → stopping, mit der Sitzung dieses Zustands (R9i-02, R9j-02, R9k-01). Ein Befehl, der
            // nicht selbst stoppt, schreibt nichts; ein späterer Stopp einer neuen Sitzung trägt seine eigene ein.
            guard let (o, n) = self.kernel.transition({ w in
                // Neuer Versuch auf einem anderen Wort (R28-01): der Beleg des vorigen Versuchs gilt nicht mehr.
                if let p = endPublished, let b = endBefore {
                    _ = self.kernel.sessionEndEdge.compareExchange(expected: p, desired: b, ordering: .acquiringAndReleasing)
                    endPublished = nil; endBefore = nil
                }
                guard let n = TransportCore.midi(e, w) else { return nil }
                if ends, w.phase == .running, n.phase == .stopping {
                    let p = DoubleWord(first: UInt(cand), second: UInt(w.session) | 1 << 32)
                    self.kernel.extStopEdge.store(p, ordering: .sequentiallyConsistent)
                    // Sitzungsende für die Automationseingänge (R27-02); ein abgewiesener Befehl stellt den alten zurück.
                    endBefore = self.kernel.sessionEndEdge.exchange(p, ordering: .sequentiallyConsistent)
                    endPublished = p
                    published = p
                }
                return n
            }) else {
                if let p = published { _ = self.kernel.extStopEdge.compareExchange(expected: p, desired: DoubleWord(first: 0, second: 0), ordering: .acquiringAndReleasing) }
                if let p = endPublished, let b = endBefore {
                    _ = self.kernel.sessionEndEdge.compareExchange(expected: p, desired: b, ordering: .acquiringAndReleasing)
                }
                return false
            }
            if let p = published, o.phase == .running, n.phase == .stopping {
                TickKernel.publishWon(self.kernel.wonStopEdge, p)                              // Sieger (R55-01, R56-01)
                // Erst jetzt das Taktanker-Ende, nur für das Fenster dieser Transportsitzung: ein abgewiesener Befehl
                // verändert die laufende Sitzung nie (R9g-04), ein verspätetes Ende trifft nie die nächste (R9h-03,
                // R9j-01); beginnt ihr Fenster erst danach, übernimmt der Tick die Kante (R9l-01).
                atomicMemoryFence(ordering: .sequentiallyConsistent)
                edgeClock.stop(at: cand, transport: o.session)
            } else if let p = published {
                _ = self.kernel.extStopEdge.compareExchange(expected: p, desired: DoubleWord(first: 0, second: 0), ordering: .acquiringAndReleasing)
            }
            return true
        }
        midi.onTransportChanged = { [weak self] in self?.reconcileTransport() }
        midi.onTransportEdgeRT = { [weak self] t in
            guard let self else { return }
            self.extEdgeCandidate.store(t &+ self.extLookaheadMach.load(ordering: .relaxed), ordering: .relaxed)
        }
        midi.onCC         = { [weak self] _, num, val in self?.handleIncomingCC(num, val) }
        // Learn über den Keyboard-Eingang (v1.20.37), mit Akkorden; Sitzung ab v1.20.38.
        midi.onKeyNote    = { [weak self] e in self?.handleLearnEvent(e) }
        // Gerät weg: Sitzung neu — eingereihte Ons des Geräts dürfen nicht wieder halten (R3-09).
        midi.onKeySourcesChanged = { [weak self] in
            self?.bumpLearnGeneration()
            self?.pedalSourcesChanged()
        }
        midi.onKeySourcesUpdated = { [weak self] in self?.publishControllerTable() }
        installLooperPedals()
        // C1: MIDI Device Disconnect — läuft auf dem Main-Thread (via refreshPorts).
        midi.onOutputDisconnected = { [weak self] in
            self?.lastErrorMessage = self?.strings.errMIDIOutputGone
        }
        // Slice B: midi.objectWillChange-Forwarding entfernt.
        // MIDIManager ist als eigenes @EnvironmentObject(engine.midi) injiziert.
        // SettingsView und StatusBar subscriben direkt via @EnvironmentObject MIDIManager —
        // MIDI-Device-Änderungen feuern nicht mehr engine.objectWillChange.
        // Pre-Lane Slice F: reaktive Track-Subscription einrichten.
        // Ersetzt den manuellen resubscribeTrackChanges()-Aufruf.
        setupTrackSubscriptions()
        // Arch-Slice-19: Combine-Sinks für TransportState-Seiteneffekte.
        // Ersetzt die früheren @Published-didSet-Blöcke für bpm und clockMode.
        setupTransportSinks()
    }

    deinit {
        // libdispatch rule: a suspended DispatchSource must not be released while suspended.
        // cancel() followed by resume() is the documented teardown sequence for inactive sources.
        // Arch-Slice-12a: discovered by WorkflowEngineTests.PlaybackTransportTests.
        // Without this, ARC deinit of a test-scope SequencerEngine crashes with:
        //   BUG IN CLIENT OF LIBDISPATCH: Release of an inactive object
        offWatchdog?.cancel()
        displaySignal?.cancel()
        if !isPlaying {
            // Signal was suspended (D4) — must be resumed once after cancel() so
            // libdispatch can complete its internal teardown without the crash.
            displaySignal?.resume()
        }
    }

    // MARK: - Reactive Track Subscriptions (Pre-Lane Slice F)

    /// One-time setup called from `init()`.
    ///
    /// 1. Does an immediate `rebuildAllTrackSubs` for the current (initial) patterns.
    /// 2. Subscribes to future `$patterns` changes so that preset loads, `newProject()`,
    ///    and `pasteToCurrentPattern()` trigger an automatic rebuild without any
    ///    manual call-site.
    ///
    /// Track-structural changes (add / remove / insert / duplicate / restore) are handled
    /// by per-Pattern `pattern.$tracks` watchers installed inside `rebuildAllTrackSubs`.
    private func setupTrackSubscriptions() {
        rebuildAllTrackSubs(for: patterns)   // initial setup

        // React to future $patterns replacements (preset load, newProject, pastePattern).
        $patterns
            .dropFirst()   // initial value already handled above
            .sink { [weak self] newPatterns in
                self?.rebuildAllTrackSubs(for: newPatterns)
            }
            .store(in: &cancellables)
    }

    /// Rebuilds both `patternStructureSubs` (Pattern.$tracks watchers) and
    /// `trackChangeSubs` (Track.objectWillChange handlers) from the given pattern set.
    ///
    /// **Safe to call from within a Combine sink** — Combine allows a subscription to
    /// cancel itself (by clearing the bag that holds it) during its own sink closure.
    ///
    /// **Thread safety:** always called on the Main Thread (all pattern/track mutations
    /// happen on Main Thread; `$patterns` and `pattern.$tracks` emit on their write thread).
    ///
    /// **Subscription lifetime:**
    ///   - `patternStructureSubs` is owned by the Engine instance. Each rebuild clears
    ///     the bag first, which cancels all previous structural watchers before installing
    ///     the new ones. No dangling structural subscriptions.
    ///   - `trackChangeSubs` is similarly owned and cleared on each rebuild. Old Track
    ///     objects whose sinks are cancelled are released by the bag; they hold no strong
    ///     reference back to Engine (only `[weak self]`). No leak.
    ///
    /// **No rebuild loops:**
    ///   - Track sinks write `hasUnsavedChanges` and defer `publishSnapshot()`. Neither
    ///     touches `patterns` or `pattern.tracks` → no re-trigger. ✓
    ///   - Pattern.$tracks sinks call `rebuildAllTrackSubs(for: self.patterns)` but do NOT
    ///     modify `patterns` or `pattern.tracks` themselves → no re-trigger. ✓
    private func rebuildAllTrackSubs(for patterns: [Pattern],
                                     pending: (pattern: Pattern, tracks: [TrackData])? = nil) {
        #if DEBUG
        _subscriptionRebuilds += 1
        #endif
        trackChangeSubs      = []
        patternStructureSubs = []

        for pattern in patterns {
            // Level 2 — structural watcher.
            // When pattern.tracks is mutated (append / remove / insert), $tracks fires
            // → full rebuild automatically picks up the new track set.
            // @Published emittiert im willSet: `pattern.tracks` trägt hier noch den ALTEN
            // Stand. Deshalb den emittierten Wert verwenden — sonst bliebe der neu
            // eingefügte Track dieses Patterns ohne Change-Subscription.
            pattern.$tracks
                .dropFirst()
                .sink { [weak self, weak pattern] newTracks in
                    guard let self, let pattern else { return }
                    // In einer Strukturtransaktion genau ein Neuaufbau am Ende (Codex A17-07).
                    if self.structureTransactionDepth > 0 { self.structureRebuildPending = true; return }
                    self.rebuildAllTrackSubs(for: self.patterns, pending: (pattern, newTracks))
                }
                .store(in: &patternStructureSubs)

            // Level 3 — content-change handlers.
            // Lane-Modell v1: container and sequence signals fire independently;
            // both must mark unsaved changes and trigger a snapshot republish
            // during playback. We subscribe to td.changed AND td.lane.changed
            // with an identical handler. `snapshotPending` coalesces multiple
            // emissions (container + lane, or multi-step drags) into one rebuild
            // per RunLoop pass.
            let handler: () -> Void = { [weak self] in
                guard let self else { return }
                self.hasUnsavedChanges = true
                self.scheduleLaneShapes()
                self.automationPlacement.schedule()          // Ausgangswechsel und dessen Undo (Codex 103-1)
                guard self.isPlaying, !self.snapshotPending else { return }
                self.snapshotPending = true
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    // Reset flag unconditionally — before the isPlaying guard —
                    // so a Stop/Play cycle never leaves the flag stuck at true.
                    self.snapshotPending = false
                    guard self.isPlaying else { return }
                    self.publishSnapshot()
                }
            }
            let liveTracks = (pending?.pattern === pattern) ? pending!.tracks : pattern.tracks
            for td in liveTracks {
                td.changed
                    .sink(receiveValue: handler)
                    .store(in: &trackChangeSubs)
                td.lane.changed
                    .sink(receiveValue: handler)
                    .store(in: &trackChangeSubs)
            }
        }
    }

    /// Meldet die Lane-Topologien des aktuellen Patterns an den Viewport (v1.20.10), einmal je
    /// RunLoop-Durchgang. Deckt Inhaltsänderungen unsichtbarer Spuren ab (z. B. Rückgängig an
    /// einer weggescrollten Spur); Struktur und Patternwechsel meldet `MainView`.
    private var laneShapesPending = false
    private func scheduleLaneShapes() {
        guard !laneShapesPending else { return }
        laneShapesPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.laneShapesPending = false
            self.viewportController.reportLaneShapes(LaneShapes.of(self.editedPattern.tracks))
        }
    }

    // MARK: - Display-Signal (Event-basiert)

    /// Richtet das event-basierte Display-Signal ein (DispatchSource.makeUserDataOrSource).
    /// Ersetzt den früheren 16-ms-Polling-Timer — Signal feuert nur wenn advanceSteps
    /// tatsächlich neue Daten in den Ring-Buffer geschrieben hat (displaySignal.or(1)).
    /// Eliminiert Timer-Moiré (Interferenz 16ms-Timer ↔ Step-Events).
    /// Der Handler startet im suspendierten Zustand — resume() wird in play() aufgerufen.
    /// Leert den Ring-Buffer und merkt die Playheads je Spur in `playbackDisplay` vor.
    /// objectWillChange feuert auf playbackDisplay, nicht auf SequencerEngine —
    /// nur StepGridView (via @EnvironmentObject playbackDisplay) wird invalidiert.
    ///
    /// **Arch-Slice-14 — "Publishing changes from within view updates"-Fix:**
    /// Vorher: `queue: .main` → Handler feuerte synchron auf dem GCD-Main-Queue und
    /// konnte einen laufenden SwiftUI-Render-Pass unterbrechen → @Published-Write
    /// löste nested OWC aus → Warning + Render-Kaskade (StepGrid 304/s, Einfrieren).
    /// Nachher: `queue: drainQueue` (Background) → Handler postet via `main.async`
    /// → @Published-Writes landen zwischen RunLoop-Iterationen, nie während eines
    /// aktiven Render-Passes → Warning beseitigt, Kaskade eliminiert.
    private func startDisplaySignal() {
        // Arch-Slice-14: Dedizierte Background-Queue für den DispatchSource-Handler.
        // Die Queue wird vom DispatchSource retained — kein Instanz-Ivar nötig.
        let drainQueue = DispatchQueue(label: "com.vintageseq.displayDrain", qos: .userInteractive)
        let signal = DispatchSource.makeUserDataOrSource(queue: drainQueue)
        signal.setEventHandler { [weak self] in
            // Alle Drain-Arbeit auf dem Main-Thread ausführen, aber als async-Block —
            // damit @Published-Writes nie in einen laufenden SwiftUI-Render-Pass fallen.
            DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.thawMixedFreezes()
            #if DEBUG
            let drainStart = CACurrentMediaTime()
            #endif

            // ── Arch-Slice-18: Scheduled Display Updates ─────────────────────────────
            //
            // Problem (diagnostiziert): displayBuffer.push verwendete mach_absolute_time()
            // als hostTime — d.h. den damaligen Audio-Callback-Zeitpunkt, der auf das 5.8ms-Raster
            // quantisiert ist. Step-Intervalle variierten dadurch zwischen 96ms und 107ms
            // statt uniform 125ms (bei 120 BPM). Ursache: nicht-ganzzahliges Verhältnis
            // Tick-Intervall (20.83ms) / Callback-Intervall (5.80ms) = 3.59.
            //
            // Fix: hostTime = tickTime (geplanter Tick-Zeitpunkt als MIDITimeStamp).
            // tickTime-Werte sind exakt uniform (additives Modell in ClockSource).
            // Der Drain liest tickTime, berechnet den verbleibenden Delay bis zum geplanten
            // Zeitpunkt und plant asyncAfter exakt dorthin → Step-Cursor wechselt zum
            // musikalischen Zeitpunkt, nicht zur nächsten Callback-Grenze.
            //
            // Ab v1.20.7 kein globaler Broadcast mehr: Zustellung je Spur über die
            // Warteschlange in `PlaybackDisplayState` (ein Wecker, je Spur ein Playhead).
            //
            // Arch-Slice-14-Invariante erhalten: @Published-Write erfolgt im Wecker
            // (deferred) → nie während eines laufenden SwiftUI-Render-Passes.

            // --- 1./2. displayBuffer leeren, Bindung → Identität, zum Tick-Zeitpunkt vormerken ---
            // v1.20.7 (Codex GUI-P02/P03): Ereignisse tragen Slot + Epoche; nur eine aktuelle
            // Bindung wird zur Track-Identität aufgelöst (veraltete Sitzung oder freigegebener
            // Slot fällt weg). Die Zustellung zum geplanten Tick-Zeitpunkt übernimmt die
            // begrenzte Warteschlange in `PlaybackDisplayState` mit genau einem Wecker; je Spur
            // wird nur der Playhead dieser Spur veröffentlicht.
            let playing = self.isPlaying
            self.displayBuffer.drain { event in
                guard playing else { return }
                let owner = self.slotOwner[Int(event.slot)]
                guard let owner, owner.epoch == event.epoch else { return }
                self.playbackDisplay.schedule(owner.id, step: event.off ? -1 : Int(event.stepIdx),
                                              at: event.hostTime)
            }

            // --- 3. Engine-Events (A2+A3): Pattern-Switch, NotesFired — unverändert ---
            self.engineEventBuffer.drain { event in
                switch event.tag {
                case .notesFired:
                    // Slot + Epoche → Spur-Identität (Codex AR-01), wie beim Playhead: eine
                    // veraltete Bindung fällt weg statt einer fremden Spur zugeordnet zu werden.
                    guard let owner = self.slotOwner[Int(event.slot)], owner.epoch == event.epoch,
                          let td = self.currentPattern.tracks.first(where: { $0.id == owner.id })
                            ?? self.track(withID: owner.id)          // Spur einer abweichenden Zeile (ARR-03)
                    else { return }
                    let vm = self.viewModel(for: td)
                    // Folgepaket nur an das Paket desselben Pulses (R29c-05); fehlt dieses, beginnt es neu.
                    let tag = event.patternIdx & 0x7F
                    let continued = event.patternIdx & 0x80 != 0 && tag != 0 && vm.firedPulseTag == tag
                    vm.firedPulseTag = tag
                    let gen = continued ? vm.addFiredNotes(event.notesArray()) : vm.setFiredNotes(event.notesArray())
                    // Clear nach Gate-Dauer nur für genau diesen Anschlag (Generation, nicht
                    // Noteninhalt — Codex AR-02): ein gleicher neuerer Akkord bleibt stehen.
                    // Pakete desselben Pulses: das späteste Ende zählt (R29b-10).
                    let own = DispatchTime.now() + .milliseconds(Int(event.offDelayMs))
                    vm.firedDeadline = continued ? max(vm.firedDeadline, own) : own
                    DispatchQueue.main.asyncAfter(deadline: vm.firedDeadline) { [weak vm] in
                        vm?.clearFiredNotes(generation: gen)
                    }
                case .patternSwitch:
                    // Nur Weckruf: der Tick-Thread hat bereits gewechselt. Main zieht den
                    // sichtbaren Zustand nach; maßgeblich ist das Atomic, nicht das Event.
                    if self.reconcilePatternSwitch() { self.publishSnapshot() }
                }
            }

            // Falls das Weck-Event bei vollem Ring verworfen wurde: hier nachziehen.
            if self.reconcilePatternSwitch() { self.publishSnapshot() }
            // Gesamtbudget je Tick überschritten (R29-10): einmal je neuer Menge melden.
            let dropped = self.kernel.tickBudgetDropped.load(ordering: .relaxed)
            if dropped != self.tickBudgetShown {
                self.tickBudgetShown = dropped
                self.showTransportHint(self.strings.tickBudgetDropped(TickKernel.maxMIDINotesPerTick), beep: false)
            }
            // Songende erreicht (Tick-Thread spielt nichts mehr an): anhalten.
            self.stopIfSongEnded()
            self.reportPlanDiagnostics()

            // --- 4. S01: abgebrochene Gesamttick sichtbar machen (StatusBar) ---
            self.syncSnapshotAcquireDisplay()

            #if DEBUG
            let drainMs = (CACurrentMediaTime() - drainStart) * 1000
            if drainMs > 2.0 {
                print("⏱️ drain \(String(format: "%.1f", drainMs))ms pending=\(self.playbackDisplay.pending.count)")
            }
            // Arch-Slice-14+: Clamp-Diagnose — unverändert.
            // clampCountNotes steigt → MIDI Note-Timestamps lagen in der Vergangenheit
            //   → Tick kam zu spät → Notes wurden auf "jetzt" geclampt
            //   → mehrere Notes feuern gleichzeitig statt gleichmäßig → hörbarer "Haken".
            // clampCountClock steigt → dasselbe für ausgehende 0xF8-Clock-Pulse.
            let snapNotes = self.clampCountNotes.load(ordering: .relaxed)
            let snapClock = self.clampCountClock.load(ordering: .relaxed)
            let deltaNotes = snapNotes - _drainLastClampNotes
            let deltaClock = snapClock - _drainLastClampClock
            if deltaNotes > 0 || deltaClock > 0 {
                print("🔴 MIDI-CLAMP ΔNotes=\(deltaNotes) ΔClock=\(deltaClock) totalNotes=\(snapNotes) totalClock=\(snapClock) — Tick zu spät, Vorlauf nicht ausreichend!")
                _drainLastClampNotes = snapNotes
                _drainLastClampClock = snapClock
            }
            #endif
            } // end DispatchQueue.main.async (Arch-Slice-14)
        }
        // Signal suspendiert belassen — wird in play() via resume() aktiviert (D4).
        displaySignal = signal
    }

    // MARK: - S01 — Anzeige abgebrochener Ticks (Main-Thread only)

    /// Sitzungsbezogener Nullpunkt des atomaren Fehlerzählers (Main).
    private var snapshotAcquireBaseline = 0
    private var acquireDisplayLastPublish: CFTimeInterval = 0
    private var acquireDisplaySyncScheduled = false

    /// Setzt die Anzeige für eine neue Sitzung zurück (play()/EXT-Start). Main.
    private func resetSnapshotAcquireDisplay() {
        snapshotAcquireBaseline = publisher.acquireFailures
        acquireDisplayLastPublish = 0
        if clockDiagnostics.snapshotAcquireFailures != 0 { clockDiagnostics.snapshotAcquireFailures = 0 }
    }

    /// Spiegelt den atomaren Fehlerzähler (Reader schreibt) nach `clockDiagnostics`, das die
    /// StatusBar beobachtet. Der erste Fehler erscheint sofort; weitere Änderungen werden auf
    /// höchstens ein Update pro Sekunde koalesziert (kein Invalidierungssturm pro Tick), ein
    /// nachlaufender Abgleich stellt den Endstand sicher. Main.
    private func syncSnapshotAcquireDisplay() {
        let total = publisher.acquireFailures - snapshotAcquireBaseline
        let shown = clockDiagnostics.snapshotAcquireFailures
        guard total != shown else { return }
        let now = CACurrentMediaTime()
        if shown == 0 || now - acquireDisplayLastPublish >= 1.0 {
            clockDiagnostics.snapshotAcquireFailures = total
            acquireDisplayLastPublish = now
        } else if !acquireDisplaySyncScheduled {
            acquireDisplaySyncScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self else { return }
                self.acquireDisplaySyncScheduled = false
                self.syncSnapshotAcquireDisplay()
            }
        }
    }

    // MARK: - Snapshot Building (Main-Thread only)

    /// Baut einen vollständig validierten PatternSnapshot aus dem aktuellen Edit-Model.
    /// Darf ausschließlich auf dem Main-Thread aufgerufen werden.
    /// Der Tick-Thread vertraut blind auf die gelieferten Werte — keine ungültigen
    /// Werte dürfen den Snapshot verlassen.
    #if DEBUG
    func _buildPatternSnapshot(_ index: Int) -> PatternSnapshot { buildPatternSnapshot(for: patterns[index], index: index) }
    #endif

    /// Lane-Snapshot einer Spur (rein, ohne Runtime-Bindung; auch Freeze und Logic-Export).
    func buildLaneSnapshot(_ track: TrackData, meter: TimeSignature, cacheMIDI: Bool = true) -> LaneSnapshot {
        let lane = track.lane
        // Steplänge „Gruppe" (v1.18.30): Längen je Step aus der Gruppierung des Patterns;
        // ohne Gruppierung ein Takt.
        let grouped: (pps: Double?, groups: StepGroups) = {
            guard lane.stepGroup else { return (nil, StepGroups()) }
            let g = lane.groupSixteenths(meter).map { 6.0 * Double($0) }
            return g.count > 1 ? (g[0], StepGroups(g)) : (g[0], StepGroups())
        }()

        // Exhaustiveness-Anker (Lane Slice 3):
        // Der einzige Ort, an dem `LaneKind` zum Dispatch wird. Künftige
        // Lane-Typen fügen hier einen Case hinzu und werden vom Compiler
        // markiert. `advanceSteps` bleibt bewusst step-only — die Weiche
        // sitzt hier, nicht im Hot-Path.
        // Kein `default` — Exhaustiveness ist der Zweck dieses Switches.
        let laneSnap: LaneSnapshot
        switch lane.kind {
        case .step:
            let stepCount = max(1, min(64, lane.stepCount))
            let den       = max(1, lane.stepLengthDenominator)
            let num       = max(1, lane.stepLengthNumerator)
            let pps       = max(0.001, 6.0 * Double(num) / Double(den))

            let steps = (0..<stepCount).map { i -> StepSnapshot in
                let s = lane.steps[i]
                let notes = lane.fixedNotes.map { $0.map { max(0, min(127, $0)) } }
                    ?? (s.notes.isEmpty ? [60] : s.notes.map { max(0, min(127, $0)) })
                return StepSnapshot(
                    isActive:    s.isActive,
                    notes:       notes,
                    velocity:    max(1, min(127, s.velocity)),
                    gate:        max(0.001, s.gate),
                    probability: max(0.0, min(1.0, s.probability)),
                    ratchet:     s.ratchet,
                    isDrone:     s.isDrone,
                    isHold:      s.isActive && s.isHold,
                    holdSpan:    Self.holdSpan(after: i, in: lane.steps, count: stepCount),
                    nudge:       s.nudge.isFinite ? max(-Step.maxNudge, min(Step.maxNudge, s.nudge)) : 0
                )
            }

            laneSnap = LaneSnapshot(
                kind:          .step,
                stepCount:     stepCount,
                direction:     lane.direction,
                pulsesPerStep: grouped.pps ?? pps,
                payload:       .step(steps: steps),
                groups:        grouped.groups
            )
        case .midi:
            // Ein Step = die ganze Schleife (v1.20.93); Lage = Abschnittszeit im Tick. Budget je Puls (R28-05).
            let midi = lane.midiEventsBudgeted(cache: cacheMIDI)
            if cacheMIDI {                                    // Meldungen nur aus der Wiedergabe
                midiBudgetDropped[track.id] = midi.dropped > 0 ? midi.dropped : nil
                if midi.scanCapped { midiScanCapped.insert(track.id) } else { midiScanCapped.remove(track.id) }
            }
            laneSnap = LaneSnapshot(
                kind:          .midi,
                stepCount:     1,
                direction:     .forward,
                pulsesPerStep: Double(midi.loopPulses),
                payload:       .midi(events: midi.events, loopPulses: midi.loopPulses)
            )
        case .cc:
            let stepCount = max(1, min(64, lane.stepCount))
            let den       = max(1, lane.stepLengthDenominator)
            let num       = max(1, lane.stepLengthNumerator)
            let pps       = max(0.001, 6.0 * Double(num) / Double(den))

            let ccs = (0..<stepCount).map { i -> Int in
                max(0, min(127, lane.ccValues[i]))
            }

            laneSnap = LaneSnapshot(
                kind:          .cc,
                stepCount:     stepCount,
                direction:     lane.direction,
                pulsesPerStep: grouped.pps ?? pps,
                payload:       .cc(values:  ccs,
                                   number:  max(0, min(127, lane.ccNumber)),
                                   isMuted: lane.ccIsMuted),
                groups:        grouped.groups
            )
        }
        return laneSnap
    }

    /// `bindRuntime`: Runtime-Slots vergeben (nur für die Wiedergabe; Export ohne). `freezeAware`:
    /// Spuren eingefrorener Kanäle stumm, je Kanal eine Freeze-Spur (v1.20.113).
    /// `section` (v1.20.165): `pattern` ist der Abschnitt eines Song-Laufs mit Spuren aus `index`
    /// und abweichenden Zeilen — die Lauflichter eingefrorener Spuren behalten ihren Slot wie im Pattern.
    func buildPatternSnapshot(for pattern: Pattern, index: Int, bindRuntime: Bool = true,
                              freezeAware: Bool = true, sectionSlots: Set<UUID>? = nil,
                              rasters: [UUID: TimeSignature]? = nil) -> PatternSnapshot {
        let meter = pattern.timeSignature
        // Spuren eingefrorener Kanäle: stumm; Slot nach `runtimeIDs` (v1.20.154: mit Slot für die
        // Lauflichter, solange das Pattern in die Grenze passt, sonst ohne, R29-08).
        let frozenIDs = freezeAware && !freezeRecords.isEmpty ? frozenTrackIDs(pattern) : []
        let slotIDs: Set<UUID>? = frozenIDs.isEmpty || !patterns.indices.contains(index)
            || (patterns[index] !== pattern && sectionSlots == nil) ? nil
            : sectionSlots ?? Set(runtimeIDs(of: index))
        let firstID = pattern.tracks.first?.id
        var tracks = pattern.tracks.map { track -> TrackSnapshot in
            let lane = track.lane
            // Raster der Spur: Taktart des Abschnitts, bei eigener Abschnittstaktart (L2b) die ihres Patterns.
            let laneSnap = buildLaneSnapshot(track, meter: rasters?[track.id] ?? meter, cacheMIDI: bindRuntime)

            let bind = bindRuntime && (track.id == firstID || !frozenIDs.contains(track.id)
                                       || slotIDs?.contains(track.id) == true)
            let binding = bind ? runtimeBinding(for: track.id) : (slot: -1, epoch: UInt32(0))
            // CC-Lane mit Instrument-Parameter: Bereich jetzt (Main) auflösen. Fehlt der
            // Parameter oder lädt das Instrument noch, bleibt es bei MIDI-CC.
            let route = rack.route(for: track.output)
            // Ausdrücklich an einen Kanal gebunden, den es (noch) nicht gibt: stumm, nie externes MIDI
            // (R26-01). `.midi` ist der einzige externe Ausgang.
            let orphan = rack.resolve(track.output) == .missing
            var parameter: ParameterTarget?
            var ccUnresolved = false
            if lane.kind == .cc, let ref = lane.ccParameter, route >= 0, let ch = track.instrumentID {
                if let target = rack.resolveParameter(ref, in: ch) { parameter = target }
                else { ccUnresolved = true }
            }
            return TrackSnapshot(
                lane:          laneSnap,
                midiChannel:   track.outputChannel(route: route),
                isMuted:       track.isMuted || orphan,
                // Eine verwaiste Spur zählt nicht zur Solo-Menge: sonst stummte sie alle anderen (R27-01).
                isSolo:        track.isSolo && !orphan,
                timingOffset:  track.timingOffset,
                slot:          binding.slot,
                epoch:         binding.epoch,
                route:         route,
                routeEpoch:    rack.routeEpoch(for: track.output),
                parameter:     parameter,
                ccUnresolved:  ccUnresolved,
                isAudioLoop:   track.isAudioLoop && route >= 0,
                recordIdent:   lane.kind == .midi ? MIDIRecordLink.ident(of: track.id) : (0, 0),
                humanize:      lane.kind == .step ? track.humanize.clamped : Humanize(),
                diceSeed:      track.diceSeed
            )
        }

        if freezeAware, !freezeRecords.isEmpty { applyFreezes(&tracks, pattern: pattern, index: index, bindRuntime: bindRuntime) }
        let hasSolo = tracks.contains { $0.isSolo }         // lineare Spuren: `PlaybackStateBundle.linearSolo` (R11b-03)
        return PatternSnapshot(tracks: tracks, hasSolo: hasSolo, meter: meter, pattern: index, perfStamp: currentPerfStamp)
    }

    // MARK: Runtime-Slot-Vergabe (Main-Thread only)

    /// Liefert Slot + Epoche für eine Track-Identität; vergibt bei Bedarf einen freien Slot
    /// mit neuer Epoche. Ohne freien Slot: (−1, 0) → der Track bleibt stumm (> 256 Tracks
    /// in aktuellem + vorgemerktem Pattern; praktisch unerreichbar).
    /// Freeze-Spur (v1.20.113): Slot wie eine Spur, Identität aus Kanal und Pattern.
    func runtimeBinding(forFreeze id: UUID) -> (slot: Int, epoch: UInt32) { runtimeBinding(for: id) }

    private func runtimeBinding(for id: UUID) -> (slot: Int, epoch: UInt32) {
        if let b = slotByTrack[id] { return b }
        guard let slot = freeSlots.popLast() else { return (-1, 0) }
        let b = (slot: slot, epoch: nextSlotEpoch)
        nextSlotEpoch &+= 1
        if nextSlotEpoch == 0 { nextSlotEpoch = 1 }   // 0 = „nie gebunden"
        slotByTrack[id] = b
        slotOwner[slot] = (id, b.epoch)
        return b
    }

    /// Gibt die Slots aller Tracks frei, die weder im aktuellen noch im vorgemerkten
    /// Pattern liegen. Ein später zurückkehrender Track bekommt eine neue Epoche und
    /// startet damit frisch. Sicher gegen den Tick-Thread: der sieht eine Neuvergabe erst
    /// mit dem Snapshot, der sie enthält — zusammen mit der neuen Epoche.
    private func releaseUnusedSlots(keeping live: Set<UUID>) {
        for (id, b) in slotByTrack where !live.contains(id) {
            slotByTrack[id] = nil
            slotOwner[b.slot] = nil
            freeSlots.append(b.slot)
        }
    }

    /// Beginnt eine neue Wiedergabe-Sitzung: alle Slot-Bindungen verwerfen (jeder Track
    /// bekommt eine neue Epoche → frische Runtime), neue Aktivierungsnummer.
    private func beginRuntimeSession() {
        slotByTrack.removeAll(keepingCapacity: true)
        for i in slotOwner.indices { slotOwner[i] = nil }
        freeSlots = Array((0..<Self.runtimeSlotCount).reversed())
        patternSerial += 1
        planLedger.beginSession()
    }

    /// Zieht einen vom Tick-Thread vollzogenen Patternwechsel auf Main nach
    /// (currentPatternIndex, Anzeige). `true`, wenn ein Wechsel übernommen wurde —
    /// der Aufrufer publiziert danach einen Snapshot mit der neuen Aktivierung.
    @discardableResult
    private func reconcilePatternSwitch() -> Bool {
        #if DEBUG
        if _holdReconcile { return false }
        #endif
        // Der Tick-Thread kann seit dem letzten Publish mehrere geplante Wechsel vollzogen
        // haben (Song, v1.15.1): k = Anzahl, maßgeblich ist der zuletzt vollzogene.
        // Zuordnung über Sitzung und Plan-Linie des Stempels (v1.15.2): nur so lässt sich ein
        // Wechsel unter einer inzwischen ersetzten Vormerkung richtig benennen (Codex R6).
        let stamp = rtSwitchStamp.load(ordering: .acquiring)
        guard planLedger.matchesSession(stampByte: UInt32(stamp >> 56)) else { return false }
        let plan = UInt32((stamp >> 44) & 0xFFF)
        let low = UInt32((stamp >> 32) & 0xFFF)
        let k = Int((low &- UInt32(truncatingIfNeeded: patternSerial)) & 0xFFF)
        let lastPulse = Int(UInt32(truncatingIfNeeded: stamp))
        guard k >= 1, k < 0x800,
              let line = planLedger.line(stampPlan: plan),
              let step = line.steps[patternSerial + k] else { return false }
        let fromCurrentLine = line.id == planLedger.currentID
        let idx = step.pattern
        // Ein ausstehender Auftrag ist nur verbraucht, wenn der Tick seinen Schritt vollzogen hat (Codex 120-2): erkannt an
        // der Auftragskennung, mit der der Schritt veröffentlicht wurde — nicht an der Linie.
        let consumed = songPlanner.entry.map { e in (1...k).contains { line.orders[patternSerial + $0] == e.order } } ?? true
        let bridgeStep = !consumed && songPlanner.keepEdges && songPlanner.entry.map { $0.force && lastPulse < $0.pulse } == true
        // Nur technische Grenzen vollzogen (Z2a-2d, Codex 119-4): gleiche Spuren laufen weiter — kein Patternwechsel für
        // Anzeige, Editor und Aufnahme; Seriennummer, Slots und Nachplanung folgen wie bei jedem Schritt.
        // Allein aus den bestätigten Schritten (Codex 121): ein offener Auftrag wird im Songteil neu eingeordnet.
        if let scene = step.scene, (1...k).allSatisfy({ line.technical.contains(patternSerial + $0) }) {
            patternSerial += k
            planLedger.prune(before: patternSerial)
            var keep = line.bindings[patternSerial] ?? Set(runtimeIDs(of: idx))
            keep.formUnion(reachablePlannedBindings())
            releaseUnusedSlots(keeping: keep)
            continueSongRun(scene: scene, pattern: idx, offset: step.offset, at: lastPulse,
                            consumed: consumed, bridgeStep: bridgeStep)
            return true
        }
        // Stiller Abschnitt (Z1a): kein Pattern klingt; das zuletzt gespielte bleibt Bearbeitungs- und Anzeigeziel.
        let silent = idx == SongScene.silentPattern && step.scene != nil
        guard patterns.indices.contains(idx) || silent else { return false }
        // Spuren, die im erreichten Abschnitt weiterlaufen (gleiches Pattern, etwa an einer reinen Tempokante), behalten
        // ihre Töne; ihre Offs kommen aus dem Notenbuch des Tick-Threads (Codex 43, R43-04).
        // Töne enden über das Notenbuch des Tick-Threads an ihrem geplanten Ende (Codex Architektur 12/2026 A6, R28-15);
        // Main sendet keine Offs aus der Anzeige mehr — die träfen nach einem Ausgangswechsel ein anderes Ziel oder
        // einen neuen Anschlag derselben Tonhöhe. Nur die Anzeige der nicht weiterlaufenden Spuren wird gelöscht.
        let continuing = idx == currentPatternIndex && !playingSilent ? (line.bindings[patternSerial + k] ?? []) : []
        for td in currentPattern.tracks where !continuing.contains(td.id) { vmCache[td.id]?.lastFiredNotes = [] }
        if !silent { cancelEditorGesture(ifShownChangesTo: idx) }
        patternSerial += k
        planLedger.prune(before: patternSerial)    // gespielte Schritte fallen weg (Architektur 12/2026 A7)
        // Eine Vormerkung, die erst nach dem Wechsel unter der alten Linie kam, bleibt stehen.
        if fromCurrentLine || queuedPatternIndex == idx { queuedPatternIndex = nil }
        playingSilent = silent
        if !silent { currentPatternIndex = idx }
        _midiRecorder?.structureDidChange()   // nach dem Wechsel: Take an der Grenze des alten Patterns (R28f-04)
        // Das neue Pattern darf schon Updates haben (der Tick wechselte vor Main).
        // Abschnitt im Song (Codex ARR-03, R2-04): Anzeige und Slots nach den Bindungen, mit denen
        // dieser Schritt veröffentlicht wurde — nicht nach dem inzwischen vielleicht geänderten Modell.
        let shown = line.bindings[patternSerial]
        playbackDisplay.clearAll(except: shown ?? (silent ? [] : Set(patterns[idx].tracks.map(\.id))))
        // Das abgelöste Pattern gibt seine Runtime-Slots ab, sofern es nicht im verbleibenden
        // Plan liegt: der Tick-Thread kann ihn schon weiter abspielen (Song, mehrere Wechsel
        // ohne Main) — dessen Slots und Epochen müssen bis zum nächsten Publish stehen bleiben.
        // Kehrt ein Pattern zurück, setzt der Tick-Thread seine Runtimes beim Wechsel zurück.
        var keep = shown ?? (silent ? [] : Set(runtimeIDs(of: idx)))
        keep.formUnion(reachablePlannedBindings())
        releaseUnusedSlots(keeping: keep)
        if let scene = step.scene {
            // Song: der letzte Wechsel lag auf `rtSwitchPulse` — dort beginnt der neue Lauf. Ein noch
            // ausstehender neuerer Sprung (vollzogen wurde ein älterer, R2-04) bleibt vorgemerkt.
            continueSongRun(scene: scene, pattern: idx, offset: step.offset, at: lastPulse,
                            consumed: consumed, bridgeStep: bridgeStep)
        }
        return true
    }

    /// Songteil eines bestätigten Schritts (Main): neuer Lauf ab dem erreichten Abschnitt; ein noch offener Auftrag bleibt
    /// — vor seinem Termin als bestätigter Ausgang (`passBridge`), sonst neu terminiert.
    private func continueSongRun(scene: Int, pattern idx: Int, offset: Int, at lastPulse: Int,
                                 consumed: Bool, bridgeStep: Bool) {
        // Natürlicher Schritt vor einem Sprung (Codex 119-1): der Sprung bleibt vorgemerkt.
        if bridgeStep {
            songPlanner.passBridge(scene: scene, pulse: lastPulse, offset: offset)
            scheduleSongNext()
            return
        }
        // Song: der letzte Wechsel lag auf `rtSwitchPulse` — dort beginnt der neue Lauf. Ein noch
        // ausstehender Auftrag (vollzogen wurde ein anderer Schritt, R2-04, Codex 120-2) bleibt vorgemerkt.
        let pending = consumed ? nil : songPlanner.entry
        let keepEdges = songPlanner.keepEdges
        songPlanner.beginRun(scene: scene, pulse: lastPulse, offset: offset)
        if let p = pending {
            // Derselbe Grenzpuls ist schon belegt (R3-05): der Auftrag gilt am folgenden Taktstrich, mit derselben Lage im
            // Stück. Raster des tatsächlich erreichten Abschnitts (R6a-04); eigene Abschnittstaktart (L2b, Codex R76-05)
            // vor der des Patterns; beide ändern sich nur im Stillstand.
            let ps = playSong
            let ppbNew = max(1, (ps.scenes.indices.contains(scene) ? ps.scenes[scene].meter : nil)?.pulsesPerBar
                                ?? (patterns.indices.contains(idx) ? patterns[idx].timeSignature.pulsesPerBar : timeSignature.pulsesPerBar))
            let at = p.pulse > lastPulse ? lastPulse + (p.pulse - lastPulse + ppbNew - 1) / ppbNew * ppbNew
                                         : lastPulse + ppbNew
            if p.force { songPlanner.jump(scene: p.scene, offset: p.offset, at: at, keepEdges: keepEdges) }
            else { songPlanner.enterRun(scene: p.scene, pulse: at) }
        }
        scheduleSongNext()
    }

    // MARK: - Song (v1.14.0)

    /// Puls des nächsten Taktstrichs der laufenden Sitzung (Taktanker des Tick-Threads), mit
    /// mindestens 100 ms Abstand, sonst der übernächste. nil ohne Anker.
    private func nextBarPulse() -> Int? {
        let w = rack.barClock.window()
        guard !w.unstable else { return nil }
        let anchors: [BarClock.Anchor] = [w.a0, w.a1, w.a2, w.a3]
        guard let a = anchors.filter({ $0.isValid && $0.pulse >= 0 }).max(by: { $0.bar < $1.bar })
        else { return nil }
        var next = a.pulse + a.barPulses
        if a.pulseTicks > 0 {
            let at = a.host &+ UInt64(a.barPulses * a.pulseTicks)
            if at < mach_absolute_time() &+ HostTime.nanosToMachTime(100_000_000) { next += a.barPulses }
        }
        return next
    }

    /// Song-Start (Main, im Stop-Zustand oder bei externem Neustart, vor `beginRuntimeSession`):
    /// erstes Szenen-Pattern aktivieren, ersten Lauf ab Puls 0, nächsten Wechsel vormerken.
    private func beginSongIfActive() {
        clearSongSchedule()
        rtSongEnded.store(false, ordering: .releasing)
        sessionStart = (0, 0, -1)
        let song = playSong                        // mit stillem Nachlauf (Zeitachse Z1a)
        guard song.isActive else { return }
        // Startposition im Arrangement (v1.20.164): Szene und Lage des Starttakts; außerhalb des
        // Stücks Takt 1.
        let layout = playbackLayout()
        let startPulse = layout.pulse(ofBar: songState.startBar)
        let (scene, offset) = layout.scene(atPulse: startPulse) ?? (0, 0)
        let first = song.scenes[scene].pattern
        if patterns.indices.contains(first), first != currentPatternIndex { applyPatternSwitch(first) }
        playingSilent = song.scenes[scene].isSilent          // Start im stillen Abschnitt (Z1a)
        sessionStart = (offset, layout.scene(atPulse: startPulse) != nil ? songState.startBar : 0,
                        layout.sceneStarts.indices.contains(scene) ? layout.sceneStarts[scene] : -1)
        songPlanner.beginRun(scene: scene, pulse: 0, offset: offset)
        scheduleSongNext()
        rack.linear.refresh()                      // Startziel der linearen Spuren vor dem ersten Takt
    }

    /// Zeitstrahl des Songs aus dem aktuellen Modell (Main).
    func arrangementLayout() -> ArrangementLayout {
        ArrangementLayout.build(song: song, patterns: patterns, fallbackPattern: currentPatternIndex)
    }

    /// Tempo, das Abschnitt `i` ohne eigenes hätte (Bedienung, v1.20.315): das des vorigen, beim ersten das Projekttempo.
    func inheritedSceneTempo(_ i: Int, in song: Song) -> Double {
        let t = i > 0 ? song.tempo(at: i - 1) : 0
        return t > 0 ? t : projectBPM
    }

    /// Karte für die Anzeige linearer Regionen (v1.20.314): unter denselben Bedingungen wie die Sitzungskarte
    /// (`captureSessionTempi`), aber aus dem aktuellen Song; nil ohne wirksame Abschnittstempi. Eine laufende Sitzung
    /// spielt ihre beim Start festgelegte Karte, Änderungen wirken ab dem nächsten Start.
    func displayTempoMap(_ layout: ArrangementLayout, song: Song) -> TempoMap? {
        // Arrangement (Codex 118 §.404): dieselbe Projektkarte wie Lineal und Inhaltsende, aus den Tempopunkten.
        // Gespeicherte Regionen in derselben Abbildung wie die Breite der Zeitachse (Codex 147): geschriebene Karte und
        // Projekttempo, auch unter EXT oder ohne Tempopunkte — nie das gemessene Transporttempo.
        if let a = arrangementModel {
            return arrangementTempoMap(a, internalTempo: true) ?? TempoMap(version: 0, bpm: projectBPM)
        }
        guard sceneTemposActive, song.isActive, song.scenes.contains(where: { $0.bpm != nil }) else { return nil }
        let base = projectBPM
        return TempoMap(version: 0, layout: layout, tempo: { let t = song.tempo(at: $0); return t > 0 ? t : base })
    }

    /// Zeit des laufenden Takes (Codex 148): im Lauf die Sitzungszeit wie die Aufnahme (Sitzungskarte, unter EXT ohne
    /// Karte im Transporttempo), sonst die der gespeicherten Regionen. Nach dem Take-Ende gilt die Projektkarte.
    func liveTakeTime(bpm transportBPM: Double, stored: RegionTime) -> RegionTime {
        guard isPlaying else { return stored }
        return RegionTime(bpm: transportBPM, map: sessionTempoMap)
    }

    /// Karte aus den Tempopunkten eines Arrangements (nil ohne Punkte oder ohne wirksame Abschnittstempi);
    /// vor dem ersten Punkt das Projekttempo. `internalTempo`: auch, wenn die Tempi gerade nicht wirken (Codex 131).
    func arrangementTempoMap(_ a: ArrangementModel, internalTempo: Bool = false) -> TempoMap? {
        guard sceneTemposActive || internalTempo, !a.tempi.isEmpty else { return nil }
        var pts = a.tempi.map { (pulse: $0.pulse, bpm: $0.bpm) }
        if pts[0].pulse > 0 { pts.insert((0, projectBPM), at: 0) }
        return TempoMap(version: 0, tempi: pts)
    }

    /// Positionieren im Arrangement (v1.20.164): im Stillstand die Startposition; während eines
    /// Song-Laufs der Sprung auf diesen Takt am nächsten Taktstrich (die Spuren steigen an der
    /// Lage neu ein). Takt 0-basiert.
    func locateSong(bar: Int) { locateSong(bar: bar, at: nil) }

    #if DEBUG
    /// Tests: Positionieren mit vorgegebenem Sprungpuls (ohne Taktanker des Audiogeräts).
    func _locateSong(bar: Int, atPulse: Int) { locateSong(bar: bar, at: atPulse) }
    #endif

    private func locateSong(bar: Int, at fixedPulse: Int?) {
        let song = playSong
        let layout = playbackLayout()
        let target = max(0, min(bar, max(0, layout.totalBars - 1)))
        songState.startBar = target
        rack.linear.refresh()                      // Ziel der linearen Spuren vorbereiten (v1.20.175)
        if !isPlaying { armExternalStart() }       // vorbereitete EXT-Sitzung liest die neue Startlage (R9zf-06)
        guard isPlaying, songRunStart != nil, song.isActive,
              let (scene, offset) = layout.scene(atPulse: layout.pulse(ofBar: target)),
              let pulse = fixedPulse ?? nextBarPulse() else { return }
        reconcilePatternSwitch()
        // Vertrag (R6a-02): hat der Tick das Songende schon ausgegeben (Offs, 0xFC, Plug-in-Transport),
        // gilt es — Positionieren ändert dann nur die Startlage für den nächsten Start.
        if rtSongEnded.load(ordering: .acquiring) || pendingSongStop != nil { return }
        queuedPatternIndex = nil
        // Pflichtkanten vor dem Sprung (Codex 119-1, 120-1): mit Karte oder strengen Kanten (Arrangement) plant der Planer
        // den natürlichen Weg bis zum Sprung und legt diesen auf einen Taktstrich des dann gespielten Abschnitts.
        songPlanner.jump(scene: scene, offset: offset, at: pulse, keepEdges: sessionTempoMap != nil || strictSongEdges)
        scheduleSongNext()
        publishSnapshot()
    }

    /// Merkt aus dem laufenden Lauf den nächsten Wechsel (Pattern + absoluter Puls) oder das
    /// Songende vor. Publiziert nicht — der Aufrufer tut das (bzw. publishSnapshot baut danach).
    ///
    /// v1.15.1 (Codex H3): bis zu `songHorizon` Wechsel im Voraus, begrenzt durch die
    /// Runtime-Slots (jedes verschiedene Pattern im Plan belegt einen Slot je Spur). Der
    /// Tick-Thread geht den Plan allein durch; Main füllt beim Nachziehen auf.
    private func scheduleSongNext() {
        let perPattern = max(1, currentPattern.tracks.count)
        let layout = playbackLayout()
        guard songPlanner.schedule(song: plannedTempoSong, playing: playingSilent ? SongScene.silentPattern : currentPatternIndex,
                                   patternCount: patterns.count,
                                   maxDistinct: max(2, Self.runtimeSlotCount / perPattern),
                                   pulsesPerBar: { [patterns] p in
                                       patterns.indices.contains(p) ? patterns[p].timeSignature.pulsesPerBar : Song.pulsesPerBar
                                   },
                                   scenePulses: { [layout] i in layout.sections.indices.contains(i) ? layout.sections[i].pulses : 0 },
                                   cycle: layout.cyclePulses(playSong.cycle), sceneStarts: layout.sceneStarts,
                                   identities: { [unowned self] sc in sectionRuntimeIDs(sc, layout: layout) },
                                   occupied: plannedOccupied(layout),
                                   slotBudget: Self.runtimeSlotCount) else {
            clearSongSchedule(); return
        }
        // Hörbarer Abschnitt (Codex 73): vor einem ausstehenden Sprung spielt noch der Lauf davor; Anzeige,
        // Tempoangabe und Pattern-Ausschnitt wechseln erst mit dem Sprung (beginRun ruft hier erneut).
        songState.playingScene = songPlanner.entry == nil ? songPlanner.runStart : songPlanner.previousRun?.scene
        queuedPatternIndex = songPlanner.plan.first?.pattern
    }

    /// Tempo geändert (Z1a, Codex 109-2): ohne Sitzungskarte ergeben Audioregionen bei schnellerem Tempo mehr Pulse. Im
    /// Lauf wächst das festgehaltene Ende dann mit (nie kürzer: eine Stoppkante kann schon vorausgeplant sein).
    private func timelineTempoChanged() {
        contentEndCache = nil
        // Unter EXT rechnet das Ende schon mit dem höchsten Tempo (Codex 110-2); nur INT ohne Karte wächst hier, und nur
        // aus den Eingaben des Sitzungsbeginns (Codex 110-3), nur bei geändertem Tempo.
        guard isPlaying, clockMode == .internal, bpm != timelinePinnedBPM else { return }
        timelinePinnedBPM = bpm
        if growTimeline() { publishSnapshot() }
    }

    /// Festgehaltenes Ende aus den Eingaben des Sitzungsbeginns neu rechnen (aktuelles Tempo bzw. EXT-Höchsttempo, ohne
    /// nachträglich gesetzte Abschnittstempi) und, wenn es wächst, neu planen. Nie kürzer. true = neu geplant.
    private func growTimeline() -> Bool {
        guard isPlaying, let pinned = timelinePinned, let inputs = timelinePinnedInputs,
              songRunStart != nil, sessionTempoMap == nil else { return false }
        let e = contentEnd(inputs, song, useMap: false)
        guard e > pinned + Song.tailTolerance else { return false }
        timelinePinned = e
        scheduleSongNext()
        return true
    }

    /// Hebt jede Song-Vormerkung auf (Stop, Song aus). Lässt `queuedPatternIndex` nur dann
    /// stehen, wenn er nicht vom Song stammt.
    private func clearSongSchedule() {
        playingSilent = false
        if songNextScene != nil { queuedPatternIndex = nil }
        songPlanner.clear()
        if songState.playingScene != nil { songState.playingScene = nil }
    }

    /// Ersetzt den Song mit Undo. Läuft gerade ein Song, gilt die Änderung ab dem nächsten
    /// Wechsel (der laufende Lauf wird neu berechnet).
    func setSongUndoable(_ new: Song, actionName: String) {
        // Der Modus folgt dem Fokus (Plan A3, Codex A-1): Inhaltsänderungen schalten ihn nicht um.
        // Im Arrangement schreibt nur der Befehlsweg (Codex 118 §.400): kein Rückschreiben über den Song.
        guard arrangementModel == nil else { showTransportHint(strings.arrangementLinearOnly); return }
        var new = new
        new.enabled = song.enabled
        let old = song
        guard new != old else { return }
        // Läuft oder wartet eine Loop-Aufnahme, darf der Song ihre Taktlänge nicht ändern (Codex R80-01): der Eingang
        // schreibt bis zur Loopgrenze in der beim Scharfschalten gebundenen Länge weiter.
        if loopRecordingBusy, new.isActive, !loopRecordingFits(new) {
            showTransportHint(strings.loopBusyMeter); return
        }
        // Eigene Abschnittstaktart nur im Stillstand (L2b, wie die Taktart der Patterns).
        let meterChanged = new.scenes.contains { n in old.scenes.first { $0.id == n.id }.map { $0.meter != n.meter } ?? false }
        // In einem Song mit eigener Abschnittstaktart ist jede Änderung der Zeit eine Stillstandsänderung (Codex 79): kein
        // Anhalten mitten im Bedienschritt (Performance-Übernahme, EXT-Start, Undo-Gruppe), sondern Hinweis.
        let timeChanged = (hasOwnSectionMeter(old) || hasOwnSectionMeter(new)) && timeline(of: new) != timeline(of: old)
        // Regionen über einen Teil eines Abschnitts (L3a): der Plan entsteht im Stillstand.
        let windowsChanged = old.hasWindows || new.hasWindows
        if meterChanged || timeChanged || windowsChanged {
            // Wie die Taktart der Patterns (Codex R77-02): unter Besitz des ruhenden Transports, Undo/Redo als Gruppe
            // mit Transportvertrag.
            guard applySongQuiet(new, stopFirst: false) else {
                showTransportHint(meterChanged ? strings.songMeterStopped
                                  : timeChanged ? strings.songTimeStopped : strings.songWindowsStopped); return
            }
            guard let um = undoManager else { return }
            registerReversibleUndo(um: um, target: self, actionName: actionName, tag: .quiet,
                                   forward:  { $0.applySongQuiet(new, stopFirst: true) },
                                   backward: { $0.applySongQuiet(old, stopFirst: true) })
            return
        }
        applySong(new)
        guard let um = undoManager else { return }
        registerReversibleUndo(um: um, target: self, actionName: actionName,
                               forward:  { $0.applySong(new) },
                               backward: { $0.applySong(old) })
    }

    // MARK: Arrangement · ein Eigentümer, ein Befehlsweg (Z2a-3a, Codex 118 §.400)

    /// Dokumentwechsel (Laden, Neu): das Arrangement des neuen Dokuments (nil = Altmodus). Nur im Stillstand bzw. unter
    /// Besitz des ruhenden Transports, ohne Dirty und ohne Undo.
    func replaceDocumentArrangement(_ a: ArrangementModel?, _ token: DocumentReplaceToken) {
        guard ownsQuiescentTransport else { return }       // nur im vollständigen Dokumenttausch (Codex 125-9)
        installArrangement(a, dirty: false)
    }

    #if DEBUG
    /// Tests: ungeprüfter Tausch wie beim Laden.
    func _installArrangement(_ a: ArrangementModel?) { installArrangement(a, dirty: false) }
    #endif

    enum ArrangementEditResult: Equatable { case applied, unchanged, notArrangement, stale, invalid, busy, loopBusy, noSlots }

    var arrangementRevision: Int { songState.arrangementRevision }

    /// Installationsweg des Eigentümers (Laden, Neu, Befehle, Undo/Redo): Tausch, abhängige Caches, Startlage, Aufnahme,
    /// EXT-Vorbereitung, Snapshot. `dirty`: eine Bearbeitung.
    private func installArrangement(_ a: ArrangementModel?, dirty: Bool) {
        guard a != songState.arrangement else { return }
        songState.install(a, ArrangementInstallToken())
        if dirty { hasUnsavedChanges = true }
        playSongCache = nil
        timelineInputsChanged()                    // Ende neu, EXT neu vorbereiten (Codex 117-2)
        // Loop-Aufnahme mit fester Taktlänge (Codex 119-3, 121): eine passende Spur muss weiter spielen.
        if loopRecordingBusy, !loopRecordingFitsPlayback || !loopTargetsPlay { disarmLoopRecording() }
        if !isPlaying {
            // Startlage hinter dem neuen Ende (Codex 123-7): Takt 1, auch für die linearen Ziele.
            if songState.startBar > 0, songState.startBar >= playbackLayout().totalBars {
                songState.startBar = 0
                rack.linear.refresh()
            }
            _midiRecorder?.structureDidChange()
            publishSnapshot()
        }
    }

    /// Eine Bearbeitung des Arrangements (Codex 118 §.400): Kandidat auf einer Kopie, Prüfung (Modell, Plätze,
    /// Loop-Aufnahme, Nahtrecht), Stand und Dokument erneut geprüft, Installation unter Besitz des ruhenden Transports,
    /// ein Undo-Paar nur nach Erfolg. Marker gehen auch im Lauf und ändern samt Undo nur die Markerliste; alles andere nur
    /// im Stillstand (erster Stand). Bei Ablehnung bleiben Zustand und Verlauf unverändert.
    @discardableResult
    func applyArrangementEdit(_ op: ArrangementEdit, expectedRevision: Int, document: Int,
                              actionName: String) -> ArrangementEditResult {
        guard let old = songState.arrangement else { return .notArrangement }
        guard expectedRevision == arrangementRevision, document == documentEpoch else {
            showTransportHint(strings.arrangementStale); return .stale
        }
        var new: ArrangementModel
        do { new = try op.apply(to: old, patternCount: patterns.count) } catch {
            showTransportHint(strings.arrangementInvalid); return .invalid
        }
        if op.isMarkerOnly {
            guard new.markers != old.markers else { return .unchanged }
            installMarkers(new.markers)
            if let um = undoManager {
                let (was, now) = (old.markers, new.markers)
                registerReversibleUndo(um: um, target: self, actionName: actionName,
                                       forward:  { $0.reinstallMarkers(now) },
                                       backward: { $0.reinstallMarkers(was) })
            }
            return .applied
        }
        // Nahtrecht: Schlussstille trennt in der Wiedergabe selbst (`LivePlan.playbackSong`, Codex 126), der Befehl ändert es
        // nicht nach Inhalt oder Taktgeber.
        guard new != old else { return .unchanged }
        // Jeder Clip spielt ein ganzes Pattern: seine Runtime-Identitäten samt Freeze passen in einen Abschnitt.
        guard new.clips.allSatisfy({ runtimeIDs(of: $0.pattern).count <= Self.maxTracksPerPattern }) else {
            showTransportHint(strings.arrangementNoSlots); return .noSlots
        }
        guard canChangeMeter else { showTransportHint(strings.arrangementStopped); return .busy }
        // Loop-Aufnahme bindet ihre Taktlänge (Codex R80-01): eine Änderung, die sie bräche, wird abgelehnt.
        if loopRecordingBusy, !arrangementKeepsLoopRecording(new) { showTransportHint(strings.loopBusyMeter); return .loopBusy }
        var ok = false
        guard withQuiescentTransport(rearmExternal: true, {
            guard expectedRevision == self.arrangementRevision, document == self.documentEpoch else { return }
            self.installArrangement(new, dirty: true); ok = true
        }), ok else { showTransportHint(strings.arrangementStopped); return .busy }
        if let um = undoManager {
            registerReversibleUndo(um: um, target: self, actionName: actionName, tag: .quiet,
                                   forward:  { $0.reinstallArrangement(new) },
                                   backward: { $0.reinstallArrangement(old) })
        }
        return .applied
    }

    /// Undo/Redo struktureller Schritte: derselbe Installationsweg unter Besitz des ruhenden Transports (der Projektverlauf
    /// prüft das vor dem Verbrauch des Eintrags, `TransportUndoTag.quiet`).
    private func reinstallArrangement(_ a: ArrangementModel) {
        if !withQuiescentTransport(rearmExternal: true, { self.installArrangement(a, dirty: true) }) {
            rack.diagnostics.event("unguardedTransportUndoSkipped", [:])
        }
    }

    /// Undo/Redo eines Markerschritts: nur die Markerliste des aktuellen Modells (Codex 123-8).
    private func reinstallMarkers(_ markers: [ArrangementMarker]) { installMarkers(markers) }

    /// Nur die Markerliste des aktuellen Modells (Codex 123-4/124): keine Zeitachse, keine Vorbereitung.
    private func installMarkers(_ markers: [ArrangementMarker]) {
        guard var a = songState.arrangement, a.markers != markers else { return }
        a.markers = markers
        songState.install(a, ArrangementInstallToken())
        hasUnsavedChanges = true
    }

    /// Bliebe eine scharfe oder laufende Loop-Aufnahme mit `candidate` gültig (Codex 123-2)? Inhaltsende, Strecken und
    /// Zielkanäle aus dem Kandidaten mit denselben Sitzungseingaben wie beim Start; ohne Strecken die Pattern-Schleife.
    private func arrangementKeepsLoopRecording(_ candidate: ArrangementModel) -> Bool {
        guard song.enabled else { return true }
        let (_, plan) = arrangementPlayback(candidate, contentEnd: contentEnd(timelineInputs(), song, candidate: candidate))
        let ids: Set<UUID>
        if let plan {
            guard plan.intervals.allSatisfy({ $0.meter == timeSignature }),
                  candidate.clips.allSatisfy({ !patterns.indices.contains($0.pattern)
                      || patterns[$0.pattern].timeSignature == timeSignature })
            else { return false }
            ids = Set(plan.layout(patterns: patterns).cells.flatMap { $0.map(\.trackID) })
        } else {
            ids = Set(currentPattern.tracks.map(\.id))
        }
        return rack.channels.allSatisfy { c in
            guard c.audioLoop != nil, let core = rack.loopCore(for: c.id),
                  core.isRecordRequested || core.state == .armed || core.state == .recording || core.state == .finishing
            else { return true }
            return ids.contains { track(withID: $0)?.instrumentID == c.id }
        }
    }

    /// Mindestens ein Abschnitt hat eine eigene Taktart (L2b), auch eine gleiche wie sein Pattern: seine Spuren laufen
    /// dann im Raster ihrer Quellpatterns (Codex R78-07).
    func hasOwnSectionMeter(_ s: Song) -> Bool { s.scenes.contains { $0.meter != nil } }

    /// Loop-Aufnahme rechnet mit einer festen Taktlänge (Taktart beim Scharfschalten, Codex R77-01/R79-04): im Song nur,
    /// wenn kein Abschnitt eine eigene Taktart hat und alle in dieser Taktart zählen.
    func loopRecordingFits(_ s: Song) -> Bool {
        !s.isActive || (!hasOwnSectionMeter(s) && s.scenes.indices.allSatisfy { effectiveSceneMeter(s, $0) == timeSignature })
    }

    /// Wie `loopRecordingFits` für das, was spielt (Codex 119-3): im Arrangement alle Taktartpunkte und alle Clip-Patterns
    /// in der Projekttaktart; sonst der Song.
    /// Gespielte Abschnitte aus der Fassung (Codex 120-4): Anfangstaktart mit Vorgabe, nur erreichbare Strecken.
    var loopRecordingFitsPlayback: Bool {
        guard let a = arrangementModel, playSong.isActive, let plan = playSongCache?.plan else { return loopRecordingFits(song) }
        return plan.intervals.allSatisfy { $0.meter == timeSignature }
            && a.clips.allSatisfy { !patterns.indices.contains($0.pattern) || patterns[$0.pattern].timeSignature == timeSignature }
    }

    /// Jede scharfe, aufnehmende oder auslaufende Loop-Spur hat in dem, was spielt, noch eine Spur auf ihrem Kanal
    /// (Codex 121). Vor dem Befehlsweg (Z2a-3a) prüft der Modellwechsel das nachträglich und entwaffnet.
    var loopTargetsPlay: Bool {
        rack.channels.allSatisfy { c in
            guard c.audioLoop != nil, let core = rack.loopCore(for: c.id),
                  core.isRecordRequested || core.state == .armed || core.state == .recording || core.state == .finishing
            else { return true }
            let ids = playSong.isActive ? songTrackIDs() : Set(currentPattern.tracks.map(\.id))
            return ids.contains { track(withID: $0)?.instrumentID == c.id }
        }
    }

    /// Eine Loop-Spur ist scharf, nimmt auf oder läuft aus.
    var loopRecordingBusy: Bool {
        rack.channels.contains { c in
            guard c.audioLoop != nil, let core = rack.loopCore(for: c.id) else { return false }
            return core.isRecordRequested || core.state == .armed || core.state == .recording || core.state == .finishing
        }
    }

    /// Scharfe Loop-Spur nur, solange das, was spielt, ihren Kanal in der Projekttaktart spielt (Codex 143); sonst
    /// entschärft mit Hinweis. Unverändert passend bleibt sie scharf.
    /// Passt die Taktlänge, verlieren nur Kanäle ohne Ziel ihren Wunsch (Codex 144); andere bleiben scharf. Entfällt
    /// damit der letzte Aufnahmewunsch, entfallen auch Einzähler und Tickaufschub des bevorstehenden Starts.
    func revalidateLoopRecording() {
        guard loopRecordingBusy else { return }
        if !loopRecordingFitsPlayback {
            disarmLoopRecording(hint: strings.loopDisarmedPlayTarget)
        } else {
            let ids = playSong.isActive ? songTrackIDs() : Set(currentPattern.tracks.map(\.id))
            let played = Set(ids.compactMap { track(withID: $0)?.instrumentID })
            var dropped = false
            for c in rack.channels where c.audioLoop != nil && !played.contains(c.id) {
                guard let core = rack.loopCore(for: c.id), core.isRecordRequested || core.state == .recording else { continue }
                rack.setLoopRecording(false, for: c.id, bpm: bpm, quartersPerBar: timeSignature.quartersPerBar)
                dropped = true
            }
            guard dropped else { return }
            showTransportHint(strings.loopDisarmedPlayTarget)
            refreshMetronomeArm()
        }
        if !anyRecordArmed {
            rack.metronome.clearCountIn()
            pendingFirstTick = nil
        }
    }

    /// Scharfe Loop-Spuren abschalten (Song mit eigener Abschnittstaktart).
    func disarmLoopRecording(hint: String? = nil) {
        for c in rack.channels where c.audioLoop != nil {
            guard let core = rack.loopCore(for: c.id), core.isRecordRequested || core.state == .recording else { continue }
            rack.setLoopRecording(false, for: c.id, bpm: bpm, quartersPerBar: timeSignature.quartersPerBar)
            showTransportHint(hint ?? strings.loopOwnMeter)
        }
        refreshMetronomeArm()
    }

    /// Taktart, in der Szene `i` zählt (eigene, sonst die ihres Patterns); nil ohne Szene.
    func effectiveSceneMeter(_ s: Song, _ i: Int) -> TimeSignature? {
        guard s.scenes.indices.contains(i) else { return nil }
        let sc = s.scenes[i]
        return sc.meter ?? (patterns.indices.contains(sc.pattern) ? patterns[sc.pattern].timeSignature : nil)
    }

    /// Song mit geänderter Abschnittstaktart setzen (L2b): nur unter Besitz des ruhenden Transports (wie `setMeter`).
    @discardableResult
    private func applySongQuiet(_ s: Song, stopFirst: Bool) -> Bool {
        func apply() { applySong(s); publishSnapshot() }
        if stopFirst && !ownsQuiescentTransport {
            #if DEBUG
            _unguardedTransportUndo += 1
            #endif
            if !canChangeMeter { stop() }
            if !isPlaying, withQuiescentTransport(rearmExternal: true, apply) { return true }
            rack.diagnostics.event("unguardedTransportUndoSkipped", [:])
            return false
        }
        return (ownsQuiescentTransport || !isPlaying) && withQuiescentTransport(rearmExternal: true, apply)
    }

    /// Für die Performance-Aufnahme: übernommene Sitzung und Sitzungsende-Beleg (Kante, Sitzung | 1 << 32).
    var currentUISession: UInt32? { uiSession }
    var sessionEndRecord: DoubleWord { kernel.sessionEndEdge.load(ordering: .sequentiallyConsistent) }
    /// Meldungen des Takt-Threads für die Performance-Aufnahme (v1.20.264).
    var perfReports: PerformanceReportRing { kernel.perfReports }
    /// Song-Puls-Belege für die lineare Audiospur (Etappe 8a Schritt 3).
    var songPulseRing: SongPulseRing { kernel.songPulseRing }
    /// Sitzungen, die an einer nicht ausführbaren Kartenkante endeten (Diagnose, R46-01).
    var mapFaultCount: Int { kernel.mapFaults.load(ordering: .relaxed) }
    var perfListen: ManagedAtomic<UInt64> { kernel.perfListen }

    /// Song-Schreibweg der Performance-Aufnahme (ein Schritt mit den Stumm-Änderungen).
    /// Die Performance bringt ihren Modus mit (Plan A3): die Übernahme ist ein Song, ihr Undo der Stand davor. Der Fokus
    /// folgt ohne Meldung, der Bereich wird sichtbar.
    func applySongForPerformance(_ new: Song) {
        applySong(new, keepMode: false)
        workspaceState.setFocusQuietly(new.enabled ? .arrangement : .editor)
        if new.enabled, workspaceState.layout == .pattern { workspaceState.layout = .split }
        if !new.enabled, workspaceState.layout == .arrangement { workspaceState.layout = .split }
        // Zurück in den Pattern-Modus (Codex 98-6): der Editor zeigt, was Play spielt.
        if !new.enabled, editedPatternIndex != currentPatternIndex { showPattern(currentPatternIndex) }
        pendingFocusSong = nil
    }

    /// Zeitachse eines Songs: alles, was Pulsgrenzen, Tempi oder Sprünge bestimmt.
    private struct SongTimeline: Equatable {
        var enabled: Bool, loops: Bool, cycle: SongCycle?
        var scenes: [Scene]
        struct Scene: Equatable { var id: UUID; var bars: Int; var meter: TimeSignature?; var own: Bool; var bpm: Double? }
    }
    private func timeline(of s: Song) -> SongTimeline {
        SongTimeline(enabled: s.enabled, loops: s.loops, cycle: s.cycle, scenes: s.scenes.map {
            .init(id: $0.id, bars: $0.bars,
                  meter: $0.meter ?? (patterns.indices.contains($0.pattern) ? patterns[$0.pattern].timeSignature : nil),
                  own: $0.meter != nil, bpm: $0.bpm)
        })
    }

    /// Vorgängerszene eines Planschritts für den Weiterlauf: die direkt davor liegende, zyklisch (über die Songnaht nur
    /// bei `Song.windowSplit`, L3a); nil bei Sprung, Cycle und Einstieg.
    func predecessor(_ st: SongPlanner.Step) -> Int? {
        let scenes = playSong.scenes
        let n = scenes.count
        // Eigenständiger Clip desselben Patterns (Arrangement, Z2a-2b): Neueinstieg.
        guard st.sequential, n > 0, !(scenes.indices.contains(st.scene) && scenes[st.scene].restart) else { return nil }
        return (st.scene + n - 1) % n
    }

    /// Die Spur spielt im aktiven Song irgendwo nur in einem Teil eines Abschnitts (L3a), auch aus fremdem Pattern.
    func trackHasWindow(_ id: UUID) -> Bool {
        guard song.isActive, song.hasWindows else { return false }
        return arrangementLayout().cells.contains { $0.contains { $0.trackID == id && $0.windowed } }
    }

    private func applySong(_ new: Song, keepMode: Bool = true) {
        var s = new.withoutSilent                  // stille Abschnitte gibt es nur in der Wiedergabefassung (Z1a)
        contentEndCache = nil                      // Abschnittstempi bestimmen die Länge der Audioregionen
        if !isPlaying { timelinePinned = nil }
        // Undo/Redo und Inhaltsänderungen behalten den gültigen Modus (Plan A3, Codex A-1).
        if keepMode { s.enabled = song.enabled }
        // Song aktiv während einer Mitschrift (R33-05): die Aufnahme endet ohne Abschluss.
        // Im aufgeschobenen Stoppabschluss bleibt die Aufnahme bis zu ihrer Entscheidung (R39-02).
        if performance.recording, s.isActive, isPlaying, !transportStopping {
            stopPerformanceListening()
            performance.cancel()
            showTransportHint(strings.performanceDiscarded, beep: false)
            resumeFreezesLater()               // zurückgestellte Wiederherstellung (R42-01)
        }
        s.clamp(patternCount: patterns.count)
        // Zeitachse der Sitzung (Codex 44): mit Tempokarte ändert ein Lauf seine Zeitachse nicht — Reihenfolge, Längen,
        // Taktarten, Tempi, Song an/aus, Loop und Cycle. Eine solche Änderung (auch Undo/Redo) hält zuerst an;
        // Änderungen nur an Zeilen und Quellen laufen weiter.
        // Songs mit eigener Abschnittstaktart ändern ihre Zeit nur im Stillstand (`setSongUndoable`, Codex 79).
        // Auch eine geänderte Laufaufteilung (Codex 88-1): der Planer behält den Laufbeginn, eine Kante kann schon vergangen
        // sein; mit Tempokarte wäre sie eine Pflichtkante (Fehlerende).
        if isPlaying, sessionTempiCaptured, sessionTempi != nil,
           timeline(of: s) != timeline(of: song) || s.runJoins != song.runJoins { stop() }
        // Taktart des laufenden Abschnitts geändert (Szene gelöscht oder verschoben, Codex R77-03): der Tick zählt den
        // laufenden Takt in der bestätigten Taktart weiter, der Planer rechnete mit der neuen — erst anhalten.
        if isPlaying, let r = songRunStart, song.isActive, effectiveSceneMeter(song, r) != effectiveSceneMeter(s, r) { stop() }
        songState.song = s
        hasUnsavedChanges = true
        // Loop-Aufnahme rechnet in Takten des Patterns (Codex R77-01/R78-01): in einem Song mit eigener Abschnittstaktart
        // keine scharfe Loop-Spur.
        if s.isActive, !loopRecordingFits(s) { disarmLoopRecording() }
        if !isPlaying { armExternalStart(); return }
        // Song während der Wiedergabe eingeschaltet (v1.20.155, Stephan: „läuft nicht der Song, sondern
        // das Pattern in Schleife“): am nächsten Taktstrich mit Szene 1 einsteigen.
        guard songRunStart != nil else {
            // Ein schon vollzogenes Ende dieser Sitzung bleibt (Codex 45): kein Einstieg, Main schließt sie ab.
            if rtSongEnded.load(ordering: .acquiring) || pendingSongStop != nil { return }
            let song = playSong
            if song.isActive, let pulse = nextBarPulse() {
                reconcilePatternSwitch()
                queuedPatternIndex = nil
                // Einstieg immer als Wechsel am Taktstrich (Codex ARR-01, R2-05): auch auf dasselbe
                // Pattern — erst dort gelten Zeilen, Phasen und die Lage im Stück an den Taktankern.
                if song.scenes[0].pattern == currentPatternIndex {
                    songPlanner.jump(scene: 0, offset: 0, at: pulse)
                } else { songPlanner.enterRun(scene: 0, pulse: pulse) }
                songEntryEpoch &+= 1
                scheduleSongNext()
                publishSnapshot()
            }
            return
        }
        reconcilePatternSwitch()
        let ps = playSong
        if !ps.isActive {
            clearSongSchedule()
        } else {
            songPlanner.clampRun(sceneCount: ps.scenes.count)
            scheduleSongNext()
        }
        publishSnapshot()
    }

    // MARK: - Taktart je Pattern (v1.18.12, je Pattern seit v1.18.24)

    /// Taktart des aktuellen Patterns (Raster, Pad-Längen, Anzeige).
    var timeSignature: TimeSignature { transportState.timeSignature }
    var switchOnBar: Bool { transportState.switchOnBar }

    /// Taktart des aktuellen Patterns ändern, mit Undo. Läuft der Transport (oder ist sein
    /// ruhender Besitz nicht zu bekommen), wird die Wahl bis zum Stopp gehalten (E2 ab v1.20.59).
    /// false: abgelehnt (Wiedergabe läuft oder startet gerade), Hinweis in der Statusleiste.
    @discardableResult
    func setTimeSignatureUndoable(_ requested: TimeSignature, actionName: String) -> Bool {
        requestMeter(requested.clamped, pattern: currentPatternIndex, actionName: actionName)
    }

    /// Nicht modaler Hinweis in der Statusleiste (v1.20.63), nach 4 s wieder weg.
    func showTransportHint(_ text: String, beep: Bool = true) {
        #if DEBUG
        _hintLog.append(text)
        #endif
        hintSerial &+= 1
        let k = hintSerial
        transportState.transportHint = text
        if beep { NSSound.beep() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, self.hintSerial == k else { return }
            self.transportState.transportHint = nil
        }
    }

    // MARK: Taktvertrag (v1.20.62, Entscheidung Stephan 23.11.2026: „nur im Stillstand“)
    //
    // Eine Taktart ändert sich nur, wenn Main den ruhenden Transport besitzt
    // (`withQuiescentTransport`, im Stopp-Abschluss bereits gehalten). Modell, Snapshot, Raster,
    // Plug-in-Takt und Datei tragen damit immer dieselbe Taktart; es gibt keine Vormerkung.
    // Während der Wiedergabe ist die Taktwahl gesperrt, ein Pattern mit anderer Taktart wird
    // nicht eingesetzt. Undo/Redo einer Taktänderung halten die Wiedergabe zuerst an.

    /// Taktart eines Platzes (= Modell, = Wiedergabe).
    func intendedMeter(at slot: Int) -> TimeSignature {
        patterns.indices.contains(slot) ? patterns[slot].timeSignature : .common
    }

    /// Taktart ist gerade änderbar (Anzeige der Taktwahl).
    var canChangeMeter: Bool { !isPlaying && kernel.word().phase != .running && kernel.word().phase != .stopping }

    private func requestMeter(_ m: TimeSignature, pattern i: Int, actionName: String) -> Bool {
        guard patterns.indices.contains(i) else { return false }
        let pattern = patterns[i]
        let old = pattern.timeSignature
        guard m != old else { syncMeter(); return true }
        var pads: [(lane: LaneData, old: Int, new: Int)] = []
        // Lange Steps jeder Spur (v1.18.29; vorher nur Pad-Spuren), Step- und CC-Lanes.
        // MIDI-Spuren immer (R29-09: auch eine Schleife kürzer als ein langer Step, z. B. ein Takt 1/8).
        for t in pattern.tracks where t.lane.stepGroup || (t.lane.isLongStep && t.lane.stepLengthDenominator == 1)
            || (t.lane.kind == .midi && t.lane.stepLengthDenominator == 1) {
            // „Gruppe" (v1.18.30): Ersatzlänge = erste Gruppe in der neuen Taktart.
            let n = t.lane.stepLengthNumerator
            var k = t.lane.stepGroup ? t.lane.groupSixteenths(m)[0] : old.convert(sixteenths: n, to: m)
            // Gleiche Grenze wie beim Laden (R15-05).
            if t.lane.stepLengthDenominator == 1 { k = min(TrackData.maxLongSixteenths, max(1, k)) }
            // MIDI-Spur (R28-09): Zahl der Takte bleibt, höchstens die Schleifengrenze.
            if t.lane.kind == .midi { k = min(MIDITime.maxLoopSixteenths, max(1, k)) }
            if k != n { pads.append((t.lane, n, k)) }
        }
        // Nur im Stillstand mit Besitz; sonst bleibt alles, wie es ist (die Taktwahl ist dann gesperrt).
        guard setMeter(m, pads: pads.map { ($0.lane, $0.new) }, of: pattern, stopFirst: false) else {
            showTransportHint(strings.meterStopFirst)
            return false
        }
        guard let um = undoManager else { return true }
        // Identitätsgebunden an Pattern und Lanes.
        registerReversibleUndo(um: um, target: self, actionName: actionName, tag: .quiet,
                               forward:  { $0.setMeter(m, pads: pads.map { ($0.lane, $0.new) }, of: pattern, stopFirst: true) },
                               backward: { $0.setMeter(old, pads: pads.map { ($0.lane, $0.old) }, of: pattern, stopFirst: true) })
        return true
    }

    /// Taktart und Längen unter Besitz des ruhenden Transports setzen (EXT neu vorbereitet).
    /// `stopFirst` (Undo/Redo): läuft ausschließlich innerhalb `performTransportUndo`, das den
    /// Besitz schon hält; ein ungeprüfter Aufruf schreibt nichts (Debugzähler).
    @discardableResult
    private func setMeter(_ m: TimeSignature, pads: [(LaneData, Int)], of pattern: Pattern, stopFirst: Bool) -> Bool {
        guard patterns.contains(where: { $0 === pattern }) else { return false }
        func apply() {
            for (lane, n) in pads where lane.stepLengthNumerator != n {
                lane.stepLengthNumerator = n; lane.changed.send()
            }
            pattern.timeSignature = m
            hasUnsavedChanges = true
            // Scharfe Loop-Aufnahme hat ihre Taktlänge beim Scharfschalten gebunden (Codex R80-02): abschalten.
            if loopRecordingBusy { disarmLoopRecording(hint: strings.loopMeterChanged) }
            syncMeter()
            publishSnapshot()
        }
        if stopFirst && !ownsQuiescentTransport {
            // Ohne Prüfung vor dem Schritt (fremder Undo-Manager): selbst anhalten, nie ohne Besitz schreiben.
            #if DEBUG
            _unguardedTransportUndo += 1
            #endif
            if !canChangeMeter { stop() }
            if !isPlaying, withQuiescentTransport(rearmExternal: true, apply) { return true }
            rack.diagnostics.event("unguardedTransportUndoSkipped", [:])
            return false
        }
        return (ownsQuiescentTransport || !isPlaying) && withQuiescentTransport(rearmExternal: true, apply)
    }

    /// Undo/Redo einer Gruppe mit Transportvertrag (R19/R20). `op` führt die ganze Gruppe aus.
    /// Läuft die Wiedergabe, zuerst anhalten; dann `op` unter Besitz des ruhenden Transports,
    /// samt Vorbereitung der nächsten EXT-Sitzung mit dem neuen Stand. Besitz nicht zu bekommen
    /// (Master startet, Stopp wartet auf einen Tick): nichts, beide Stapel bleiben; Hinweis.
    func performTransportUndo(_ op: () -> Void) {
        if !canChangeMeter {
            let takes = loopTakeRegistrations
            let midiTakes = _midiRecorder?.registeredTakes ?? 0
            let performances = performanceRegistrations
            stop()
            // Beendet der Stopp eine Aufnahme, steht sie jetzt (oder gleich, wenn sie noch abschließt)
            // oben im Verlauf; ein Redo verfällt damit. Der Befehl endet hier mit Hinweis, der nächste
            // nimmt die Aufnahme zurück (R22-04, R23-04). MIDI-Takes ebenso (R28f-03).
            guard prepareDocumentUndo() else { return }
            if loopTakeRegistrations != takes || (_midiRecorder?.registeredTakes ?? 0) != midiTakes
                || performanceRegistrations != performances {
                showTransportHint(strings.undoAfterTake)
                return
            }
        }
        // Unabhängig vom Transportzustand (R24-03): eine Aufnahme, die noch abschließt, kommt
        // gleich als neuester Schritt; bis dahin bleibt die ältere Gruppe unberührt.
        if rack.loops.hasUnsettledTakes {
            showTransportHint(strings.undoTakeFinishing)
            return
        }
        if !isPlaying, withQuiescentTransport(rearmExternal: true, op) {
            rack.loops.setStretchTarget(bpm: bpm, quartersPerBar: timeSignature.quartersPerBar)
            return
        }
        showTransportHint(strings.undoTransportBusy)
    }

    /// Anzeige, Raster und Plug-in-Takt im Stillstand auf die Taktart des aktuellen Patterns.
    func syncMeter() {
        let m = currentPattern.timeSignature
        if transportState.timeSignature != m {
            objectWillChange.send()               // Taktart: Transportereignis (Raster, Pad-Längen)
            transportState.timeSignature = m
        }
        rack.hostSync.setMeter(m)
        // Keine Vormerkung mehr (v1.20.62).
        if transportState.pendingTimeSignature != nil { transportState.pendingTimeSignature = nil }
    }

    /// Laden: Vormerkungen gehören zum abgelösten Projekt.
    func pendingMetersReset() {

        syncMeter()
        publishSnapshot()
    }

    /// Ohne Undo (Laden/Neu, Tests): alle Patterns auf `m`.
    func replaceTimeSignature(_ m: TimeSignature) {
        let m = m.clamped

        for p in patterns { p.timeSignature = m }
        syncMeter()
        publishSnapshot()
    }

    /// Patternwechsel ohne Song: nächster Taktstrich oder Ende Spur 1 (E3), mit Undo.
    func setSwitchOnBarUndoable(_ on: Bool, actionName: String) {
        let old = switchOnBar
        guard on != old else { return }
        replaceSwitchOnBar(on)
        hasUnsavedChanges = true
        guard let um = undoManager else { return }
        registerReversibleUndo(um: um, target: self, actionName: actionName,
                               forward: { $0.replaceSwitchOnBar(on) }, backward: { $0.replaceSwitchOnBar(old) })
    }

    func replaceSwitchOnBar(_ on: Bool) {
        guard on != transportState.switchOnBar else { return }
        transportState.switchOnBar = on
        publishSnapshot()
    }

    /// Ohne Undo (Laden/Neu): der Undo-Stapel wird dort ohnehin geleert.
    func replaceSong(_ new: Song) {
        var s = new.withoutSilent
        contentEndCache = nil
        if !isPlaying { timelinePinned = nil }
        s.clamp(patternCount: patterns.count)
        songState.song = s
        if !isPlaying { armExternalStart() }
    }

    /// Veröffentlicht einen neuen PlaybackStateBundle atomar — kein Lock, kein Blocking.
    /// Darf ausschließlich auf dem Main-Thread aufgerufen werden.
    ///
    /// RT-3 — Hazard-Pointer-Freigabe (v1.12.5):
    ///   1. Neue Box erzeugen und in `bundleCurrent` halten (Main-Thread-Ownership).
    ///   2. Rohen Pointer atomar publizieren (.releasing) — der Tick-Thread sieht
    ///      danach entweder den alten oder den neuen Pointer, beide leben.
    ///   3. Die abgelöste Box NUR freigeben, wenn der Tick-Thread sie laut Hazard
    ///      nicht gerade dereferenziert; sonst um einen Zyklus aufschieben
    ///      (`bundleDeferred`). So kann keine Box unter dem Tick-Thread wegsterben,
    ///      unabhängig von Tick-Dauer und Preemption.
    /// `bpmOverride`: für Aufrufe aus einem `$bpm`-Sink. @Published emittiert im willSet,
    /// `bpm` läse dort noch den alten Wert.
    func publishSnapshot(bpmOverride: Double? = nil) {
        #if DEBUG
        _s01PublishCount &+= 1
        #endif
        rack.hostSync.setIdleTempo(bpmOverride ?? bpm)   // Plug-ins sehen das Tempo auch im Stillstand
        currentPerfStamp = performanceStamp()            // vor dem Bau der Fassungen (R37-03)
        // Ein bereits vollzogener Wechsel muss VOR dem Bauen übernommen sein — sonst trüge
        // der neue Bundle noch die alte Aktivierung.
        #if DEBUG
        // Test: simuliert einen Tick-Wechsel genau zwischen Abgleich und Veröffentlichung.
        if _skipReconcileOnce { _skipReconcileOnce = false } else { reconcilePatternSwitch() }
        #else
        reconcilePatternSwitch()
        #endif
        syncMeter()
        validateFreezes()                               // geänderte eingefrorene Kanäle tauen vorher auf (v1.20.113)
        rack.updateSleep(wakeOnly: true)                // gebrauchte Instrumente vor dem Snapshot wach (v1.20.109)
        rack.loops.setStretchTarget(bpm: bpmOverride ?? bpm, quartersPerBar: timeSignature.quartersPerBar)
        // Belegungsplan vor dem Bau (R29d-03): Slots, die keine der gleich gebauten Identitäten
        // mehr braucht (z. B. die Freeze-Spur eines eben aufgetauten Kanals), zuerst zurücknehmen —
        // sonst bekäme eine wieder gebrauchte Spur im ersten Snapshot keinen Slot.
        releaseUnusedSlots(keeping: plannedRuntimeIDs())
        trimMIDICaches()
        freezeUnbound = []
        // Arrangement (v1.20.165): im Song-Lauf baut jeder Abschnitt seine Spuren aus den Zeilen
        // (abweichende Quellen, Clip-Phase); ohne Song-Lauf das Pattern wie bisher.
        var live = Set<UUID>()
        let ps = playSong                          // Wiedergabefassung mit stillem Nachlauf (Z1a)
        let songLayout: ArrangementLayout? = songRunStart != nil && ps.isActive
            ? playbackLayout() : nil
        var sections: [String: PatternSnapshot] = [:]
        var sectionBindings: [String: Set<UUID>] = [:]
        func content(_ scene: Int) -> Int {
            guard let l = songLayout, l.cells.indices.contains(scene) else { return 0 }
            var h = Hasher()
            for c in l.cells[scene] { h.combine(c.row); h.combine(c.trackID); h.combine(c.lead); h.combine(c.spans); h.combine(c.cut) }
            if patterns.indices.contains(l.sections[scene].pattern) { h.combine(l.sections[scene].meter) }
            else if l.sections.indices.contains(scene) { h.combine(-1); h.combine(l.sections[scene].meter) }   // still (Z1a)
            h.combine(sceneTempo(scene))
            return h.finalize()
        }
        func songBase(_ scene: Int) -> Int {
            guard let starts = songLayout?.sceneStarts, starts.indices.contains(scene) else { return -1 }
            return starts[scene]
        }
        func section(_ scene: Int, previous: Int?) -> PatternSnapshot? {
            let key = "\(scene)|\(previous ?? -1)"
            // Stiller Abschnitt (Zeitachse Z1a): keine Pattern-Spur, keine Bindung, Taktart und Tempo der Zeitachse. Nie
            // der Rückfall auf das aktuelle Pattern (Codex 108-2).
            if let l = songLayout, l.sections.indices.contains(scene), l.sections[scene].pattern < 0 {
                if let s = sections[key] { return s }
                var snap = PatternSnapshot(tracks: [], hasSolo: false, meter: l.sections[scene].meter,
                                           pattern: SongScene.silentPattern, perfStamp: currentPerfStamp)
                snap.bpm = sceneTempo(scene)
                snap.songRunEnd = songRunEnd(scene, layout: l)
                snap.songCycleEnd = songCycleEnd(scene, layout: l)
                sectionBindings[key] = []
                sections[key] = snap
                return snap
            }
            guard let l = songLayout, let comp = compositePattern(scene, layout: l) else { return nil }
            if let s = sections[key] { return s }
            let bound = sectionRuntimeIDs(comp)
            var snap = buildPatternSnapshot(for: comp.pattern, index: comp.base, sectionSlots: bound,
                                            rasters: sectionRasters(scene, layout: l))
            let cells = Dictionary(l.cells[scene].map { ($0.trackID, $0.lead) }, uniquingKeysWith: { a, _ in a })
            let windows = Dictionary(l.cells[scene].filter(\.windowed).map { ($0.trackID, $0.spans) },
                                     uniquingKeysWith: { a, _ in a })
            // Technische Grenze im Clip (Z2a-2d): im direkten Lauf aus dem Vorgänger weiter, auch über einen Taktartwechsel;
            // die Spuren behalten ihr Raster (Pattern-Taktart), der Plan trägt ihre Lage.
            let ps = playSong
            let technical = previous == scene - 1 && ps.scenes.indices.contains(scene) && ps.scenes[scene].technicalJoin
            // Durchlaufen nur bei gleicher Taktart des vorigen Abschnitts (Codex ARR-04).
            let sameMeter = technical || previous.map { l.sections.indices.contains($0)
                && patterns.indices.contains(l.sections[$0].pattern)
                && l.sections[$0].meter == comp.pattern.timeSignature } ?? false
            // Weiterlauf nur bei gleichem Raster der Spur (Codex R77-04): ein anderes Raster beginnt neu.
            let before: [UUID: TimeSignature] = sameMeter ? previous.flatMap { p in
                // Eine Spur mit Bereichen (L3a/L3b) reicht einen Weiterlauf nur weiter, wenn ihr letzter Bereich bis zum
                // Abschnittsende spielt; ob sie dort wirklich lief, belegt der Tick (`TrackRuntime.lastPulse`).
                l.cells.indices.contains(p) ? Dictionary(l.cells[p].filter { $0.reachesEnd(l.sections[p].pulses) }
                                                            .map { ($0.trackID, cellRaster(p, $0, layout: l)) },
                                                         uniquingKeysWith: { a, _ in a }) : nil
            } ?? [:] : [:]
            let here = Dictionary(l.cells[scene].map { ($0.trackID, cellRaster(scene, $0, layout: l)) }, uniquingKeysWith: { a, _ in a })
            // Ein Schnitt am ersten Einsatz der Spur (R1b) beginnt einen eigenen Clip: kein Weiterlauf, auch ohne Fenster
            // und für die Freeze-Spur ihres Kanals (Codex 91-4/91-8).
            let cutIDs = Set(l.cells[scene].filter(\.cut).map(\.trackID))
            func continues(_ id: UUID) -> Bool { before[id] != nil && before[id] == here[id] && !cutIDs.contains(id) }
            var tracks = snap.tracks
            for (k, t) in comp.pattern.tracks.enumerated() where k < tracks.count {
                tracks[k].phaseLead = cells[t.id] ?? 0
                let cont = continues(t.id)
                if let w = windows[t.id] {
                    tracks[k].window = SectionWindow(spans: ContiguousArray(w.map {
                        SectionWindow.Span(from: $0.range.lowerBound, to: $0.range.upperBound, lead: $0.lead) }))
                    // Weiterlauf nur in den ersten Bereich ab dem Abschnittsanfang (L3b).
                    tracks[k].continues = cont && w.first?.range.lowerBound == 0
                } else {
                    tracks[k].continues = cont
                }
            }
            // Freeze-Spuren (hinten angehängt): Clip-Phase ihrer Kanalspuren, die im Abschnitt alle gleich ist
            // (`freezeDeviatingSection`), damit der Take auch beim Direkteinstieg und im Cycle an der Lage startet
            // (R9zb-01).
            if tracks.count > comp.pattern.tracks.count {
                for k in comp.pattern.tracks.count..<tracks.count {
                    guard case .frozen = tracks[k].lane.payload,
                          let ch = freezeRecords.keys.first(where: { rack.freezeRoute($0)?.route == tracks[k].route }),
                          let first = freezeTracks(comp.pattern, channel: ch).first else { continue }
                    tracks[k].phaseLead = cells[first.id] ?? 0
                    // Laufen die Kanalspuren weiter, läuft auch der Take weiter (R9zc-01/03): kein Neustart, kein
                    // doppelter Start auf der Grenze, derselbe Ursprung wie die Spuren.
                    let mine = freezeTracks(comp.pattern, channel: ch)
                    tracks[k].continues = !mine.isEmpty && mine.allSatisfy { continues($0.id) }
                }
            }
            snap = PatternSnapshot(tracks: tracks, hasSolo: snap.hasSolo, meter: snap.meter, pattern: snap.pattern)
            snap.bpm = sceneTempo(scene)                         // Tempo des Abschnitts (Etappe 8a)
            snap.songRunEnd = songRunEnd(scene, layout: l)
            snap.songCycleEnd = songCycleEnd(scene, layout: l)
            snap.technicalEntry = technical
            live.formUnion(bound)
            sectionBindings[key] = bound
            sections[key] = snap
            return snap
        }
        // Laufender Abschnitt; vor einem ausstehenden Sprung der bisherige, vor dem Einstieg des Songs
        // (eingeschaltet während der Wiedergabe) das Pattern.
        let currentScene = songPlanner.entry == nil ? songRunStart : songPlanner.previousRun?.scene
        let snap = currentScene.flatMap { section($0, previous: nil) }
            ?? buildPatternSnapshot(for: currentPattern, index: currentPatternIndex)
        #if DEBUG
        _onPublishMeter?(snap.meter)
        #endif
        if currentScene == nil || songLayout == nil { live.formUnion(runtimeIDs(of: currentPatternIndex)) }
        // Negative Spuroffsets brauchen Vorlauf (Codex T8): größten über alle Patterns führen.
        let reserve = min(TrackData.maxTimingOffset, max(0, -earliestFeel()))
        if reserve != negativeOffsetReserve {
            negativeOffsetReserve = reserve
            updateExtLookahead(refreshDevice: false)
        }
        var queued: PatternSnapshot?
        var later: [PlaybackStateBundle.PlanStep] = []
        var entries: [PlanEntry] = []
        var stepBindingList: [Set<UUID>] = []
        // Song-Schritt auf dasselbe Pattern (v1.20.164: Cycle-Sprung, Positionieren; v1.20.165:
        // Abschnitt mit anderen Zeilen) ist ein Wechsel.
        let songStepFirst = songPlanner.plan.first.flatMap { $0.pattern == queuedPatternIndex ? $0 : nil }
        // Ein stiller Abschnitt (Z1a) ist ein Songschritt ohne Pattern.
        if let q = queuedPatternIndex, patterns.indices.contains(q) || (q == SongScene.silentPattern && songStepFirst != nil),
           q != currentPatternIndex || songStepFirst != nil {
            // Song: der ganze Plan (je Abschnitt ein Snapshot, Wiederholungen teilen ihn);
            // sonst nur die manuelle Vormerkung.
            var built: [Int: PatternSnapshot] = playingSilent ? [:] : [currentPatternIndex: snap]
            func snapshot(_ p: Int) -> PatternSnapshot {
                if let s = built[p] { return s }
                let s = buildPatternSnapshot(for: patterns[p], index: p); built[p] = s
                live.formUnion(runtimeIDs(of: p))
                return s
            }
            // Ein Schritt ohne gültiges Pattern (stiller Abschnitt, dessen Fassung sich geändert hat) wird nie als Pattern
            // aufgelöst (Codex 109): er schweigt bis zum Nachziehen.
            func stepSnapshot(_ st: SongPlanner.Step) -> PatternSnapshot {
                section(st.scene, previous: predecessor(st))
                    ?? (patterns.indices.contains(st.pattern) ? snapshot(st.pattern)
                        : PatternSnapshot(tracks: [], hasSolo: false, meter: timeSignature,
                                          pattern: SongScene.silentPattern, perfStamp: currentPerfStamp))
            }
            func stepBindings(_ st: SongPlanner.Step) -> Set<UUID> {
                sectionBindings["\(st.scene)|\(predecessor(st) ?? -1)"]
                    ?? (patterns.indices.contains(st.pattern) ? Set(runtimeIDs(of: st.pattern)) : [])
            }
            if let first = songPlanner.plan.first, first.pattern == q {
                queued = stepSnapshot(first)
                entries = songPlanner.plan.map { ($0.pattern, $0.scene, $0.pulse, $0.offset, $0.sequential, content($0.scene)) }
                let jumpPulse = songPlanner.entry.flatMap { $0.force ? $0.pulse : nil }
                later = songPlanner.plan.dropFirst().map {
                    PlaybackStateBundle.PlanStep(snapshot: stepSnapshot($0), switchAtPulse: $0.pulse,
                                                 entryOffset: $0.offset, songBase: songBase($0.scene),
                                                 jump: $0.pulse == jumpPulse)
                }
                stepBindingList = songPlanner.plan.map(stepBindings)
            } else {
                queued = snapshot(q)
                entries = [(q, nil, -1, 0, false, 0)]
                stepBindingList = [Set(runtimeIDs(of: q))]
            }
        }
        // Ausführbar ist ein Schritt nur mit allen Slots seiner Belegung (Codex R4-01). Halten abgelöste,
        // noch erreichbare Linien sie, endet der veröffentlichte Plan vor diesem Schritt: der Tick spielt
        // am Grenzpuls weiter (Horizont, gezählt), Main veröffentlicht neu, sobald die Slots frei sind;
        // der Wechsel folgt dann am nächsten Taktstrich ab dem geplanten Puls.
        var planCut: Int?
        if let i = stepBindingList.firstIndex(where: { ids in ids.contains { slotByTrack[$0] == nil } }) {
            planCut = i
            if i == 0 { queued = nil; later = []; entries = []; stepBindingList = [] }
            else {
                later = Array(later.prefix(i - 1)); entries = Array(entries.prefix(i))
                stepBindingList = Array(stepBindingList.prefix(i))
            }
        }
        // Schritte früherer Linien, die der Tick noch erreichen kann, behalten ihre Bindungen (R2-04).
        live.formUnion(reachablePlannedBindings())
        releaseUnusedSlots(keeping: live)
        let songQueued = queued != nil && songNextScene != nil
        // Plan-Linie: Fortschreibung, solange jeder schon geplante künftige Schritt gleich
        // bleibt; sonst neue Linie mit dem bisherigen Plan als Vorgänger.
        let steps = Dictionary(uniqueKeysWithValues: entries.enumerated().map { (patternSerial + $0.offset + 1, $0.element) })
        let previous = publisher.current?.bundle
        var prevID: UInt32 = 0, prevBase = 0, prevSteps: [PatternSnapshot] = []
        var older: [PlaybackStateBundle.PrevLine] = []
        let stepBindings = Dictionary(uniqueKeysWithValues: stepBindingList.enumerated().map { (patternSerial + $0.offset + 1, $0.element) })
        let tickDone = kernel.midiRecordLink.tickDone.load(ordering: .acquiring)
        let stampPlan = stampPlanField()
        // Rückstau (R4-02): zu viele noch erreichbare abgelöste Linien — keine weitere, bis der Tick
        // weitergezogen ist (praktisch nur bei angehaltenem Tick-Thread).
        // Technische Grenzen (Z2a-2d): Main bestätigt sie ohne Patternwechsel (Codex 119-4).
        let plannedSnaps = queued.map { [$0] + later.map(\.snapshot) } ?? []
        let technical = Set(plannedSnaps.indices.filter { plannedSnaps[$0].technicalEntry && $0 < entries.count }
                                .map { patternSerial + $0 + 1 })
        // Auftragskennung am Sprungschritt (Codex 120-2).
        var orders: [Int: UInt32] = [:]
        // Auch der Einstieg eines im Lauf eingeschalteten Songs (Codex 121); das Sprungkennzeichen bleibt getrennt.
        if songQueued, let e = songPlanner.entry,
           let i = songPlanner.plan.firstIndex(where: { $0.pulse == e.pulse && $0.scene == e.scene }), i < entries.count {
            orders[patternSerial + i + 1] = e.order
        }
        if !planLedger.continuesCurrent(steps, serial: patternSerial, technical: technical, orders: orders),
           planLedger.reachableSuperseded(tickDone: tickDone, stampPlan: stampPlan).count >= PlanLedger.maxReachableLines {
            scheduleRebind()
            return
        }
        let newLine = planLedger.record(steps, serial: patternSerial, bindings: stepBindings, technical: technical,
                                        orders: orders, tickDone: tickDone, stampPlan: stampPlan)
        if let prev = previous, prev.session == sessionCounter {
            // Vorgänger-Linien (R3-03, R4-02): bei neuer Linie die bisherige zuerst; alle mitgeführten
            // bleiben, solange der Tick sie noch erreichen kann — keine Obergrenze, die still verwirft.
            let reachable = Set(planLedger.reachableSuperseded(tickDone: tickDone, stampPlan: stampPlan))
            var lines = prev.predecessorLines.filter { reachable.contains($0.id) }
            if newLine { lines.insert(.init(id: prev.planID, base: prev.serial, steps: prev.plannedSnapshots), at: 0) }
            if let first = lines.first { prevID = first.id; prevBase = first.base; prevSteps = first.steps }
            older = Array(lines.dropFirst())
        }
        // Tempo je Quelle (R65/R66): INT spielt das Wiedergabetempo unter INT bzw. das Projekttempo, EXT die Schätzung
        // bzw. das zuletzt unter EXT veröffentlichte Tempo. Der Tick wählt nach seiner zugelassenen Quelle.
        let playing = bpmOverride ?? bpm
        // Unter EXT bleibt das INT-Feld beim zuletzt unter INT veröffentlichten Tempo (R68-02): ein Projektwechsel unter
        // EXT erreicht keinen noch zugelassenen INT-Tick; der Wechsel auf INT publiziert das Projekttempo.
        if clockMode == .internal { intTempo = playing } else { extTempo = playing }
        let intT = clockMode == .internal ? playing : (intTempo > 0 ? intTempo : projectBPM)
        // MIDI-CC-Kurven vor dem Bündel (Codex 107-5): ein neu gebrauchter Kanal wird geweckt, bevor der Tick einreiht.
        let wokeBefore = rack.activeCCChannels
        let ccSnaps = rack.ccAutomationSnapshots(blocked: ccAutomationBlocked())
        if !rack.activeCCChannels.isSubset(of: wokeBefore) { rack.updateSleep(wakeOnly: true) }
        let bundle = PlaybackStateBundle(snapshot: snap, bpm: intT, swing: swing,
                                         meter: timeSignature, switchOnBar: switchOnBar,
                                         serial: patternSerial, queued: queued,
                                         switchAtPulse: songQueued ? songPlanner.switchAtPulse : -1,
                                         stopAtPulse: planCut == nil ? songPlanner.stopAtPulse : -1, later: later,
                                         session: sessionCounter, planID: planLedger.currentID,
                                         prevPlanID: prevID, prevBase: prevBase, prevSteps: prevSteps, olderLines: older,
                                         planEndPulse: planCut.flatMap { songNextScene != nil && songPlanner.plan.indices.contains($0) ? songPlanner.plan[$0].pulse : nil }
                                             ?? (songQueued ? songPlanner.planEndPulse : -1),
                                         queuedEntryOffset: songQueued ? (songPlanner.plan.first?.offset ?? 0) : 0,
                                         startOffset: sessionStart.offset, startBar: sessionStart.bar,
                                         startSongBase: sessionStart.songBase,
                                         queuedSongBase: songQueued ? songBase(songPlanner.plan.first?.scene ?? -1) : -1,
                                         songPulses: ps.loops ? (songLayout?.totalPulses ?? 0) : 0,
                                         songOn: songRunStart != nil && ps.isActive,
                                         linear: linearMIDISnapshots(),
                                         songEntryEpoch: songEntryEpoch,
                                         queuedJump: songQueued && songPlanner.entry.map { $0.force && $0.pulse == songPlanner.plan.first?.pulse } == true,
                                         automation: rack.automationSnapshots(), automationRevision: rack.automationRevision,
                                         paramAutomation: rack.paramAutomationSnapshots(blocked: ccParameterTargets()),
                                         ccAutomation: ccSnaps,
                                         tempoMap: sessionTempoMap?.version ?? 0,
                                         // Der erste fehlende Schritt ist der Sprung (Codex 120-3): Bedienschritt, keine Pflichtkante.
                                         planEndIsOperator: songNextScene != nil && (planCut.map { c in
                                             songPlanner.plan.indices.contains(c) && songPlanner.entry.map {
                                                 $0.force && $0.pulse == songPlanner.plan[c].pulse } == true
                                         } ?? songPlanner.planEndIsJump),
                                         extBPM: extTempo > 0 ? extTempo : playing,
                                         strictEdges: strictSongEdges)
        let newBox = PlaybackBundleBox(bundle)
        publisher.publish(newBox)
        // Erst nach der Veröffentlichung zählt der Tick-Fortschritt für abgelöste Linien (R4-02).
        planLedger.markPublished(tickStarted: kernel.midiRecordLink.tickStarted.load(ordering: .sequentiallyConsistent))
        #if DEBUG
        _lastPlanCut = planCut
        #endif
        if planCut != nil { scheduleRebind() } else if rebindPendingSession != sessionCounter { rebindAttempts = 0 }
        // Take ohne Slot (R9zg-01: alle Slots vom laufenden Plan belegt): der Kanal taut sofort auf und spielt live,
        // statt mit stummen Quellspuren und ungebundenem Take zu schweigen.
        if !freezeUnbound.isEmpty, !thawingUnbound {
            thawingUnbound = true; defer { thawingUnbound = false }
            let ids = freezeUnbound; freezeUnbound = []
            for id in ids where freezeRecords[id] != nil {
                thawChannel(id, announce: false)
                showTransportHint(strings.freezeNoSlot(rack.channel(id)?.name ?? ""), beep: false)
            }
            publishSnapshot()
        }
        reportMIDIBudget()
        updateLiveKeys()
        scheduleChordLabels()
    }

    /// Meldet neu ausgelassene Noten (R28-05) einmal je Spur und Menge in der Statusleiste.
    private func reportMIDIBudget() {
        for (id, n) in midiBudgetDropped where midiBudgetShown[id] != n {
            midiBudgetShown[id] = n
            showTransportHint(strings.midiBudgetDropped(track(withID: id)?.name ?? "", n), beep: false)
        }
        for id in midiBudgetShown.keys where midiBudgetDropped[id] == nil { midiBudgetShown[id] = nil }
        for id in midiScanCapped where !midiScanShown.contains(id) {
            showTransportHint(strings.midiScanCapped(track(withID: id)?.name ?? ""), beep: false)
        }
        midiScanShown = midiScanCapped
    }

    /// Identitäten, für die `publishSnapshot` gleich Slots bindet (aktuelles, vorgemerktes und
    /// geplante Patterns) — dieselbe Auswahl wie dort.
    private func plannedRuntimeIDs() -> Set<UUID> {
        // Arrangement (v1.20.167, Codex ARR-02/03): Belegung der laufenden und geplanten Abschnitte,
        // nicht ihrer Basispatterns.
        if songRunStart != nil, playSong.isActive {
            let l = playbackLayout()
            var out = Set<UUID>()
            if let c = songPlanner.entry == nil ? songRunStart : songPlanner.previousRun?.scene {
                out.formUnion(sectionRuntimeIDs(c, layout: l))
            } else {
                out.formUnion(runtimeIDs(of: currentPatternIndex))
            }
            for st in songPlanner.plan { out.formUnion(sectionRuntimeIDs(st.scene, layout: l)) }
            return out.union(reachablePlannedBindings())
        }
        var out = Set<UUID>()
        for p in plannedPatternIndices() { out.formUnion(runtimeIDs(of: p)) }
        return out
    }

    /// Runtime-Identitäten eines Abschnitts: seine zusammengesetzten Spuren und die Freeze-Spuren
    /// seines Basispatterns (Codex ARR-02).
    /// Genau die Bindungen, die der Abschnitts-Snapshot vergibt (Codex R2-03) — dieselbe Regel wie
    /// `runtimeIDs` für Patterns: Lauflichter eingefrorener Spuren nur, solange Spuren und Freeze-Spuren
    /// in `maxTracksPerPattern` passen (Spur 1 immer). `compositePattern` begrenzt die Spuren so, dass
    /// jeder Abschnitt höchstens `maxTracksPerPattern` Bindungen hat — zwei Abschnitte passen immer.
    func sectionRuntimeIDs(_ comp: (pattern: Pattern, base: Int), assuming extra: (UUID, FreezeRecord)? = nil) -> Set<UUID> {
        let baseTracks = Set(patterns[comp.base].tracks.map(\.id))
        let freezeIDs = runtimeIDs(of: comp.base, assuming: extra).filter { !baseTracks.contains($0) }
        // Spuren eingefrorener Kanäle behalten ihren Slot (v1.20.209, wie `runtimeIDs`).
        return Set(comp.pattern.tracks.map(\.id) + freezeIDs)
    }

    /// Sitzung des eingeplanten Auftrags (R6a-03): ein Auftrag einer früheren Sitzung blockiert keinen
    /// neuen und räumt nach seinem Ablauf nichts der neuen ab.
    private var rebindPendingSession: UInt32?
    private var rebindAttempts = 0
    private var rebindSession: UInt32 = 0
    #if DEBUG
    var _rebindPending: Bool { rebindPendingSession == sessionCounter }
    /// Nur Tests: statt `asyncAfter` den eingeplanten Rückruf hier abgeben (gezielte Zustellung).
    var _rebindScheduler: ((@escaping () -> Void) -> Void)?
    #endif
    #if DEBUG
    /// Nur Tests: Index des ersten nicht ausführbaren Schritts der letzten Veröffentlichung.
    var _lastPlanCut: Int?
    /// Nur Tests: Neuveröffentlichung sofort statt nach 5 ms (über `_runRebind`).
    func _runRebind() -> Bool { rebind() }
    #endif

    /// Wiederholt die Veröffentlichung in kurzen Abständen (Main), bis keine abgelöste Linie mehr
    /// erreichbar ist; dann sind deren Slots frei und der neue Plan bekommt sie (R3-01).
    /// Vertrag (Codex R5-05): gewartet wird, solange der Transport in derselben Sitzung läuft — die
    /// erste Sekunde alle 5 ms, danach alle 100 ms (z. B. angehaltene externe Clock: der Tick zieht
    /// erst weiter, wenn die Clock wiederkommt). Stopp oder neue Sitzung beenden den Auftrag. Fehlen
    /// Slots nach dem Freiwerden aller abgelösten Linien weiter, gilt dieselbe Taktung.
    private func scheduleRebind() {
        let session = sessionCounter
        guard rebindPendingSession != session else { return }
        rebindPendingSession = session
        if rebindSession != session { rebindSession = session; rebindAttempts = 0 }
        let ms = Self.rebindDelayMs(attempt: rebindAttempts)
        let fire: () -> Void = { [weak self] in
            guard let self, self.rebindPendingSession == session else { return }   // abgelöst: nichts tun
            self.rebindPendingSession = nil
            if !self.rebind() { self.scheduleRebind() }
        }
        #if DEBUG
        if let s = _rebindScheduler { s(fire); return }
        #endif
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms), execute: fire)
    }

    static func rebindDelayMs(attempt: Int) -> Int { attempt < 200 ? 5 : 100 }

    /// true = erledigt (veröffentlicht oder Auftrag beendet), false = später erneut.
    @discardableResult
    private func rebind() -> Bool {
        guard isPlaying, sessionCounter == rebindSession else { rebindAttempts = 0; return true }
        rebindAttempts += 1
        let tick = kernel.midiRecordLink.tickDone.load(ordering: .acquiring)
        guard planLedger.reachableSuperseded(tickDone: tick, stampPlan: stampPlanField()).isEmpty else { return false }
        publishSnapshot()                                  // kürzt sie erneut, plant sie sich selbst wieder ein
        return true
    }

    /// Planfeld des letzten Wechselstempels (12 Bit), solange Main ihn noch nicht nachgezogen hat.
    private func stampPlanField() -> UInt32? {
        let stamp = rtSwitchStamp.load(ordering: .acquiring)
        guard planLedger.matchesSession(stampByte: UInt32(stamp >> 56)) else { return nil }
        let k = Int((UInt32((stamp >> 32) & 0xFFF) &- UInt32(truncatingIfNeeded: patternSerial)) & 0xFFF)
        guard k >= 1, k < 0x800 else { return nil }        // schon nachgezogen
        return UInt32((stamp >> 44) & 0xFFF)
    }

    /// Bindungen aller Schritte, die der Tick noch erreichen kann (R2-04, R3-01): die geplanten der
    /// aktuellen Linie und der jeweils nächste Schritt abgelöster, noch erreichbarer Linien.
    private func reachablePlannedBindings() -> Set<UUID> {
        planLedger.plannedBindings(after: patternSerial,
                                   tickDone: kernel.midiRecordLink.tickDone.load(ordering: .acquiring),
                                   stampPlan: stampPlanField())
    }

    /// Belegung, die der Tick vor dem ersten geplanten Schritt noch spielt (Planungsbudget).
    private func plannedOccupied(_ l: ArrangementLayout) -> Set<UUID> {
        if let c = songPlanner.entry == nil ? songRunStart : songPlanner.previousRun?.scene {
            return sectionRuntimeIDs(c, layout: l)
        }
        return Set(runtimeIDs(of: currentPatternIndex))
    }

    func sectionRuntimeIDs(_ scene: Int, layout: ArrangementLayout) -> Set<UUID> {
        compositePattern(scene, layout: layout).map { sectionRuntimeIDs($0) } ?? []
    }

    /// Raster je Spur eines Abschnitts mit eigener Taktart (Lineare Basis L2b): jede Spur in der Taktart des Patterns,
    /// aus dem sie kommt; sie läuft als Polyrhythmus gegen den Takt des Abschnitts. nil ohne eigene Taktart (Altverhalten:
    /// alle Spuren im Raster des Abschnitts).
    func sectionRasters(_ scene: Int, layout: ArrangementLayout, song given: Song? = nil) -> [UUID: TimeSignature]? {
        let song = given ?? playSong               // Wiedergabefassung (Codex 116-1); Export: seine Fassung (Z2a-4)
        guard song.scenes.indices.contains(scene), song.scenes[scene].meter != nil,
              layout.cells.indices.contains(scene) else { return nil }
        var out: [UUID: TimeSignature] = [:]
        for c in layout.cells[scene] where patterns.indices.contains(c.pattern) { out[c.trackID] = patterns[c.pattern].timeSignature }
        return out
    }

    /// Raster einer klingenden Zeile (L2b): mit eigener Abschnittstaktart die ihres Patterns, sonst die des Abschnitts.
    func cellRaster(_ scene: Int, _ c: ArrangementLayout.Cell, layout: ArrangementLayout, song given: Song? = nil) -> TimeSignature {
        let song = given ?? playSong
        if song.scenes.indices.contains(scene), song.scenes[scene].meter != nil, patterns.indices.contains(c.pattern) {
            return patterns[c.pattern].timeSignature
        }
        return layout.sections.indices.contains(scene) ? layout.sections[scene].meter : .common
    }

    /// Spuren eines Abschnitts als Pattern (v1.20.165): Reihenfolge des Abschnitts-Patterns, jede
    /// Zeile aus ihrer Quelle (abweichend oder das Pattern), schweigende Zeilen fehlen; Zeilen, die nur
    /// eine abweichende Quelle hat, hinten. Taktart des Abschnitts-Patterns. Spuren eingefrorener
    /// Kanäle macht `applyFreezes` wie im Pattern stumm (es klingt der Take des Abschnitts-Patterns).
    func compositePattern(_ scene: Int, layout: ArrangementLayout, limit: Bool = true,
                          song given: Song? = nil) -> (pattern: Pattern, base: Int)? {
        let song = given ?? playSong
        guard song.scenes.indices.contains(scene), layout.cells.indices.contains(scene) else { return nil }
        let base = song.scenes[scene].pattern
        guard patterns.indices.contains(base) else { return nil }
        let cells = layout.cells[scene]
        func track(_ c: ArrangementLayout.Cell) -> TrackData? {
            patterns.indices.contains(c.pattern) ? patterns[c.pattern].tracks.first { $0.id == c.trackID } : nil
        }
        // Mehrere Quellen je Zeile (R1b, Codex 91-5): je Zeile des Abschnitts-Patterns alle ihre Spuren in der Reihenfolge
        // ihres ersten Einsatzes (die Zellen sind so geordnet), dann Zeilen, die nur eine abweichende Quelle hat.
        var tracks: [TrackData] = []
        var used = Set<UUID>()
        for t in patterns[base].tracks {
            for c in cells where c.row == t.row { if used.insert(c.trackID).inserted, let tr = track(c) { tracks.append(tr) } }
        }
        let baseRows = Set(patterns[base].tracks.map(\.row))
        for c in cells where !baseRows.contains(c.row) { if used.insert(c.trackID).inserted, let tr = track(c) { tracks.append(tr) } }
        // Audio-Loop-Spuren schweigen in einem Abschnitt mit anderer Taktart als ihr Pattern (Codex R77-01): ihre Länge ist
        // in Takten des Patterns gerechnet, die Loop-Fenster folgen dem Takt des Abschnitts. Mit Fenster im Abschnitt (L3a)
        // ebenso: Fenster gibt es vorerst nur für Step-, CC- und MIDI-Spuren.
        if layout.sections.indices.contains(scene) {
            let own = layout.sections[scene].meter
            tracks.removeAll { t in
                // Ein Schnitt (R1b, Codex 93-2) ebenso: der Loop liest seine Lage aus dem gemeinsamen Taktanker, ein Neustart
                // des Clips erreicht ihn nicht.
                t.isAudioLoop && (cells.first { $0.trackID == t.id }.map { $0.windowed || $0.cut
                    || (patterns.indices.contains($0.pattern) ? patterns[$0.pattern].timeSignature != own : true) } ?? true)
            }
        }
        // Höchstens `maxTracksPerPattern` Bindungen je Abschnitt (R2-03): klingende Spuren plus
        // Freeze-Spuren; darüber hinaus fallen Zusatzzeilen von hinten weg (sie schweigen hier).
        let comp = Pattern(name: patterns[base].name, trackCount: 0)
        comp.tracks = tracks
        // Eine Rechnung für Grenze und Bindung (R3-02): Spur 1 und Takes zählen mit.
        while limit, comp.tracks.count > 1, sectionRuntimeIDs((comp, base)).count > Self.maxTracksPerPattern {
            comp.tracks.removeLast()
        }
        // Taktart aus der Zeitkarte (L2a); Altprojekte: die des Szenen-Patterns. Das Raster der Spuren folgt ihr wie bisher.
        comp.timeSignature = layout.sections.indices.contains(scene) ? layout.sections[scene].meter : patterns[base].timeSignature
        return (comp, base)
    }

    /// MIDI-Cache nur für die gespielten Patterns (R29f-04, beim Stopp R29g-05): die übrigen geben
    /// ihre Arrays frei. Das aktuelle Pattern bleibt (Folgestart, EXT-Bereitschaft, Snapshot).
    func trimMIDICaches() {
        let planned = plannedPatternIndices()
        for (i, p) in patterns.enumerated() where !planned.contains(i) {
            for t in p.tracks where t.lane.kind == .midi && t.lane.midiBudgetCache != nil { t.lane.midiBudgetCache = nil }
        }
    }

    /// Freie Slots für die Takes eines Kanals in den laufenden und geplanten Abschnitten bzw. Patterns (R9zh-01).
    func canBindFreeze(_ id: UUID, _ record: FreezeRecord) -> Bool {
        reconcilePatternSwitch()                       // ein vom Tick schon vollzogener Wechsel gibt Slots frei (R9zi-05)
        let planned = plannedRuntimeIDs()
        let releasable = slotByTrack.keys.filter { !planned.contains($0) }.count
        var pats = Set<Int>()
        if songRunStart != nil, playSong.isActive {
            var scenes = songPlanner.plan.map(\.scene)
            if let c = songPlanner.entry == nil ? songRunStart : songPlanner.previousRun?.scene { scenes.append(c) }
            let ps = playSong
            for s in scenes where ps.scenes.indices.contains(s) { pats.insert(ps.scenes[s].pattern) }
            pats.insert(currentPatternIndex)
        } else { pats = plannedPatternIndices() }
        let need = pats.filter { record.loopPulses[$0] != nil }
            .map { Self.freezeTrackID(channel: id, pattern: $0) }.filter { slotByTrack[$0] == nil }.count
        return need <= freeSlots.count + releasable
    }

    private func plannedPatternIndices() -> Set<Int> {
        var ps: Set<Int> = [currentPatternIndex]
        let songStep = songPlanner.plan.first.map { $0.pattern == queuedPatternIndex } ?? false
        if let q = queuedPatternIndex, patterns.indices.contains(q), q != currentPatternIndex || songStep {
            ps.insert(q)
            if let first = songPlanner.plan.first, first.pattern == q {
                for st in songPlanner.plan where patterns.indices.contains(st.pattern) { ps.insert(st.pattern) }
            }
        }
        return ps
    }

    /// Frühester Versatz vor einem Step in Sekunden (≤ 0) über alle Spuren: Spurversatz, negativer
    /// Nudge (v1.20.114) und Humanize. Der Clock-Vorlauf deckt ihn bis `maxTimingOffset` ab.
    func earliestFeel() -> Double {
        var m = 0.0
        for p in patterns { for t in p.tracks { m = min(m, earliestFeel(of: t, meter: p.timeSignature)) } }
        return m
    }

    /// Langsamstes Tempo der Wiedergabe: Projekt- bzw. Wiedergabetempo und jedes wirksame Szenentempo (Karte der
    /// Sitzung im Lauf, sonst das Modell).
    var slowestPlayTempo: Double {
        guard sceneTemposActive else { return bpm }
        if sessionTempiCaptured { return min(bpm, sessionTempi?.byScene.values.min() ?? bpm) }
        return min(bpm, playSong.scenes.compactMap(\.bpm).min() ?? bpm)
    }

    /// Frühester Einsatz einer Spur relativ zum Step (Sekunden, ≤ 0): Versatz, Humanize und der
    /// negativste Nudge mal der konkreten Länge seines Steps (Gruppen, R29-11). Den Snapshot der
    /// Lane baut es nur, wenn ein aktiver Step früher liegt.
    func earliestFeel(of t: TrackData, meter: TimeSignature) -> Double {
        var v = t.timingOffset
        guard t.lane.kind == .step else { return min(0, v) }
        v -= t.humanize.clamped.time
        let n = min(t.lane.stepCount, t.lane.steps.count)
        if t.lane.steps.prefix(n).contains(where: { $0.isActive && $0.nudge < 0 }) {
            // Langsamstes Tempo, das spielen kann (Codex 43, R43-05): ein Nudge vor einer Tempokante zählt im Tempo des
            // Abschnitts links davon.
            let pulseSeconds = 60.0 / (max(1, slowestPlayTempo) * Double(MIDITime.pulsesPerQuarter))
            let lane = buildLaneSnapshot(t, meter: meter)
            var worst = 0.0
            // Feste Zufallsrichtung (R9z-02): ein Step klingt auf jedem Rasterplatz und nimmt dessen Länge.
            let anySlot = t.diceSeed != 0 && t.lane.direction == .random
            let longest = (0..<lane.stepCount).map { lane.pulses(ofStep: $0) }.max() ?? 0
            for k in 0..<min(n, lane.stepCount) where t.lane.steps[k].isActive && t.lane.steps[k].nudge < 0 {
                worst = min(worst, max(-Step.maxNudge, t.lane.steps[k].nudge) * (anySlot ? longest : lane.pulses(ofStep: k)))
            }
            v += worst * pulseSeconds
        }
        return min(0, v)
    }

    /// Akkordnamen des aktuellen Patterns nach einer Veröffentlichung, gesammelt einmal je
    /// Main-Durchlauf (v1.20.89). Nur Spuren, deren Namen sich ändern, zeichnen neu.
    func scheduleChordLabels() {
        guard !chordLabelsPending else { return }
        chordLabelsPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.chordLabelsPending = false
            self.updateChordLabels()
        }
    }

    func updateChordLabels() {
        // Spielendes und gezeigtes Pattern (Codex 96-7): im Song zeigt der Editor eines, das nicht spielt.
        for pattern in Set([currentPatternIndex, editedPatternIndex]).map({ patterns[$0] }) {
            let labels = ChordNamer.labels(for: pattern)
            for td in pattern.tracks {
                guard let vm = vmCache[td.id], vm.data === td else { continue }
                vm.setChordLabels(labels[td.id] ?? [:])
            }
        }
    }

    /// Ziel des Keyboards: Instrumentkanal der Spur im Fokus (v1.20.23). Nach jeder
    /// Veröffentlichung (Ausgang, Pattern, Kanäle geändert) und bei Fokuswechsel.
    func updateLiveKeys(focus: UUID? = nil) {
        liveKeys.setTarget(liveKeysSlot(focus: focus ?? stepSelection.laneFocus.trackID))
        publishControllerTable()                        // Controller-Zuweisungen folgen Belegung und Plug-ins (v1.20.453)
        rack.updateSleep(wakeOnly: true)                // Keyboard-Ziel wach (v1.20.109)
    }

    /// Instrumentenkanäle, die gerade gebraucht werden (ruhende Instrumente, v1.20.109): Spuren mit
    /// Inhalt, nicht stumm, im laufenden und vorgemerkten Pattern und — im Song-Modus — in allen
    /// Patterns des Songs; dazu der Kanal der Spur mit Keyboard-Fokus.
    func instrumentChannelsInUse() -> Set<UUID> {
        var indices: Set<Int> = [currentPatternIndex]
        if let q = queuedPatternIndex { indices.insert(q) }
        if song.enabled { for s in playSong.scenes { indices.insert(s.pattern) } }
        var out: Set<UUID> = []
        for i in indices where patterns.indices.contains(i) {
            for t in patterns[i].tracks where !t.isMuted {
                guard case .instrument(let ch) = t.output else { continue }
                switch t.lane.kind {
                case .cc: out.insert(ch)                            // bereitet den Klang vor: Parameter müssen ankommen (R29-13)
                case .midi: if !t.lane.regions.isEmpty { out.insert(ch) }
                case .step: if t.lane.steps.contains(where: \.isActive) { out.insert(ch) }
                }
            }
        }
        // Plug-in-Kurven (R26-09): ein ruhendes Plug-in empfinge sie nicht — der Kanal bleibt wach, solange der Song sie
        // spielen kann.
        let songPlays = playSong.isActive
        if songPlays {
            // Nur wirksame Kurven (R27-07), aus der letzten Auflösung.
            for (id, queues) in rack.activeParamQueues where !queues.isEmpty { out.insert(id) }
            out.formUnion(rack.activeCCChannels)          // MIDI-CC-Kurven (B3)
        }
        // Lineare MIDI-Spuren (R11a-01): ihr Instrument wird gebraucht, sobald der Song sie spielen kann.
        if songPlays {
            for t in linearMIDI.tracks where !t.isMuted && t.lane.hasMIDINotes {
                if case .instrument(let ch) = t.output { out.insert(ch) }
            }
        }
        if let f = stepSelection.laneFocus.trackID, let t = track(withID: f),
           let row = currentPattern.tracks.first(where: { $0.id == f || $0.row == t.row }) ?? Optional(t),
           case .instrument(let ch) = row.output { out.insert(ch) }
        if let f = stepSelection.laneFocus.trackID, let t = linearMIDITrack(f), case .instrument(let ch) = t.output { out.insert(ch) }
        // Kanäle mit Controller-Zuweisung (v1.20.453): ein Pedal muss sie jederzeit erreichen.
        for c in rack.channels where !c.controls.isEmpty { out.insert(c.id) }
        return out
    }

    /// Slot für eine Spur im Fokus; im aktuellen Pattern über die Zeile, wenn die Spur einem
    /// anderen Pattern gehört (Fokus bleibt beim Patternwechsel auf derselben Zeile).
    func liveKeysSlot(focus: UUID?) -> Int {
        guard let id = focus else { return -1 }
        var track = currentPattern.tracks.first { $0.id == id }
        if track == nil, let row = patterns.lazy.flatMap(\.tracks).first(where: { $0.id == id })?.row {
            track = currentPattern.tracks.first { $0.row == row }
        }
        if track == nil { track = self.track(withID: id) }   // Spur eines nur gezeigten Patterns (Plan A1)
        if track == nil { track = linearMIDITrack(id) }        // lineare Spur (Etappe 5b)
        guard let t = track, case .instrument(let ch) = t.output else { return -1 }
        if rack.isFrozen(ch) { return -1 }                  // eingefroren: kein Live-Spiel (v1.20.113)
        return rack.route(for: ch)
    }


    // MARK: - Transport-Sink-Setup (Arch-Slice-19)

    /// Richtet Combine-Sinks für TransportState-Properties ein.
    /// Ersetzt die früheren @Published-didSet-Blöcke:
    ///   bpm.didSet:       ClockSource-Sync + publishSnapshot + hasUnsavedChanges
    ///   clockMode.didSet: ClockSource Start/Stop bei Modus-Wechsel
    ///
    /// isPlaying und currentPatternIndex werden zusätzlich an engine.objectWillChange
    /// weitergeleitet, damit VintageSequencerApp (CommandMenu) und MainView (ForEach
    /// über tracks) korrekt aktualisiert werden. BPM und clockMode werden bewusst NICHT
    /// weitergeleitet — das ist der Kern des Performance-Fixes.
    private func setupTransportSinks() {
        // bpm → ClockSource + Snapshot + Unsaved-Flag
        // KEIN Forwarding an engine.objectWillChange → StepGrid/StepButton re-rendert
        // nicht bei BPM-Änderung. Nur transportState.objectWillChange feuert.
        transportState.$bpm
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] newBPM in
                guard let self else { return }
                self.audioClock.bpm = newBPM
                // Laufender Transport, auch vor der UI-Übernahme eines MIDI-Starts (R64-01): der Tick antwortet aus dem
                // Bundle; ein neues Wiedergabetempo muss dort ankommen, bevor ClockSource damit taktet.
                if self.transportState.isPlaying || self.kernel.word().phase == .running {
                    self.publishSnapshot(bpmOverride: newBPM)
                }
                // Die BPM-Schätzung aus der externen Clock ist keine Projektänderung.
                guard !self.applyingExternalBPMEstimate else { return }
                // Guard: @Published feuert objectWillChange auch bei true=true.
                // Nur beim ersten Wechsel false→true zuweisen, sonst engine.OWC-Flood
                // bei jedem BPM-Tick → StepGrid-Rebuilds trotz TransportState-Isolation.
                self.presetEditorState.markChanged()
            }
            .store(in: &cancellables)

        // clockMode → ClockSource Start/Stop bei Modus-Wechsel während Playback.
        // .removeDuplicates() = Äquivalent zum alten `guard oldValue != clockMode`.
        // KEIN Forwarding an engine.objectWillChange.
        transportState.$clockMode
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] newMode in
                guard let self else { return }
                // Start/Stopp der ClockSource folgt dem Transportwert (`syncClockProducer`).
                self.extMeasureEpoch.wrappingIncrement(ordering: .releasing)   // jede Quellenkante: neue Messung
            }
            .store(in: &cancellables)

        // isPlaying → engine.objectWillChange forwarden.
        // Notwendig für VintageSequencerApp CommandMenu-Label-Update und allg. Konsistenz.
        // Play/Stop ist ein seltenes Ereignis — kein Performance-Problem.
        transportState.$isPlaying
            .dropFirst()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        // currentPatternIndex → engine.objectWillChange forwarden.
        // Notwendig für MainView (ForEach über engine.currentPattern.tracks).
        // Pattern-Wechsel ist selten — kein Performance-Problem.
        transportState.$currentPatternIndex
            .dropFirst()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        transportState.$editedPatternIndex
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        // Slice C: recentFiles + clipboard → engine.objectWillChange forwarden.
        // VintageSequencerApp Commands lesen engine.recentFiles und engine.clipboard
        // in einem .commands {}-Kontext, der kein @EnvironmentObject unterstützt.
        // Um "Open Recent"-Menü und ".disabled(clipboard == nil)" reaktiv zu halten,
        // werden diese beiden Felder gezielt weitergeleitet. Sie ändern sich nur bei
        // expliziten Benutzeraktionen (Preset-Open/Save/Copy) — kein Performance-Problem.
        presetEditorState.$recentFiles
            .dropFirst()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        presetEditorState.$clipboard
            .dropFirst()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        // RT-1: swing → Snapshot-Republish während Playback.
        // Swing liegt seit v1.12.2 im PlaybackStateBundle; der Tick-Thread liest
        // es nicht mehr direkt aus presetEditorState. Damit eine Swing-Änderung
        // wirkt, muss der Bundle neu publiziert werden.
        //
        // Bewusst über die snapshotPending-Koaleszierung (async) statt synchron:
        // @Published emittiert den neuen Wert im willSet, BEVOR das Backing-Feld
        // committet ist — ein synchrones publishSnapshot() läse hier noch den alten
        // swing. Der main.async-Hop garantiert den committeten Wert und koalesziert
        // zugleich schnelle Knob-Drags auf einen Publish pro RunLoop-Pass.
        // KEIN engine.objectWillChange; hasUnsavedChanges bleibt unberührt
        // (Save-Dirty-Handling ist nicht Teil dieses Slices).
        presetEditorState.$swing
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                guard let self, self.isPlaying, !self.snapshotPending else { return }
                self.snapshotPending = true
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.snapshotPending = false
                    guard self.isPlaying else { return }
                    self.publishSnapshot()
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - Transport-API für Views (Arch-Slice-19)

    /// Setzt BPM über TransportState — einziger von Views verwendeter Schreibpfad.
    /// Klemmt auf 20…300. Löst ClockSource-Sync und Snapshot-Update via Combine-Sink aus.
    func setBPM(_ value: Double) {
        // Eingabe gilt dem Projekttempo; geändert und markiert wird am Projektwert, nicht am Wiedergabewert (der unter
        // EXT die Schätzung trägt, R43-07).
        let v = value.clamped(to: 20...300)
        let changed = v != projectBPM
        // Unter EXT bestimmt der Master das Wiedergabetempo: nur der Projektwert ändert sich (Codex 44).
        if clockMode == .internal { applyExternalBPMEstimate(v) }
        projectBPM = v
        if changed { presetEditorState.markChanged() }
    }

    /// Setzt ClockMode über TransportState — einziger von Views verwendeter Schreibpfad.
    /// v1.20.0: zugleich lokale Transportaktion „Quelle“ (ein CAS, `TransportCore.local`):
    /// im Lauf läuft die Sitzung mit neuer Aktivierung weiter; im Stopp bereitet Main die
    /// Sitzung der neuen Quelle vor; im Abschluss gilt die Quelle ab dem CAS, ein gemerkter
    /// Folgestart verfällt (Codex TP4-03).
    func setClockMode(_ mode: ClockMode) {
        let previousMode = clockMode
        // Quellenwechsel bei aktiver Tempokarte (Codex 43, R43-03): klarer Sitzungswechsel — erst anhalten, dann umschalten.
        // Ohne Karte läuft die Sitzung wie bisher mit neuer Aktivierung weiter.
        if mode != clockMode, isPlaying, sessionTempiCaptured, sessionTempi != nil { stop() }
        // Ein Einzähler gehört zum Start mit interner Clock (Codex R75-07).
        if mode != clockMode { rack.metronome.clearCountIn(); pendingFirstTick = nil }
        clockMode = mode
        // Zurück auf INT: das Projekttempo gilt wieder, die letzte EXT-Schätzung verfällt (Codex 39 B1).
        if mode == .internal, bpm != projectBPM { applyExternalBPMEstimate(projectBPM) }
        let q: TransportWord.Source = mode == .internal ? .int : .ext
        // Laufende Sitzung wechselt die Quelle (R65-01, R66-01): vor dem Quellen-CAS ein Bundle mit beiden Tempi des
        // neuen Stands — INT das Projekttempo, EXT (unter EXT veröffentlicht) der jetzt angezeigte Wert als
        // Ausgangsschätzung. Auch bei unverändertem Wert (der Tempo-Sink feuert dann nicht). Ticks der alten Quelle lesen
        // ihr eigenes Tempo weiter.
        let wasRunning = kernel.word().phase == .running
        // Wechsel INT → EXT im Lauf (Codex 111-2): das Ende gilt ab jetzt für ein unbekanntes Tempo.
        if mode != previousMode, wasRunning { _ = growTimeline(); publishSnapshot() }
        #if DEBUG
        if let h = _beforeModeCAS { _beforeModeCAS = nil; h() }
        #endif
        let switched = kernel.transition({ TransportCore.local(.mode(q), $0) })
        if let (before, after) = switched, after.phase == .mainBusy, before.phase != .mainBusy {
            leaveMainBusy(prepared: q == .ext ? prepareSession() : nil)
        }
        // Hat ein MIDI-Start zwischen Phasenprüfung und Quellen-CAS gewonnen (R67-01), trifft der CAS schon `running`:
        // das Bundle der vorbereiteten Sitzung trägt dann noch das alte Projekttempo. Vor dem Clock-Start
        // (`reconcileTransport`) nachpublizieren.
        if mode != previousMode, !wasRunning, let (_, after) = switched, after.phase == .running { publishSnapshot() }
        updateExtLookahead()
        reconcileTransport()
        // Erfassung verwerfen nur, wenn keine Sitzung sie mehr besitzt (`stopped`, Vorschau im Stillstand). Eine
        // vorbereitete (`armed`, R63-01) behält ihre Erfassung bis zum Start und Abschluss — auch die kartenlose unter
        // EXT, sonst fiele sie nach EXT → INT im Lauf auf die Modelltempi zurück; im Abschluss (`stopping`, R62-01)
        // gehört sie der auslaufenden Sitzung, `completeStop` räumt sie ab.
        if kernel.word().phase == .stopped { sessionTempiCaptured = false }
    }

    /// Tempo eines Abschnitts für den Takt-Thread (Etappe 8a): unter externer Clock bestimmt der Master (0 = Bundle).
    /// Im Lauf aus der Karte der Sitzung, sonst (Vorschau im Stillstand) aus dem Modell.
    func sceneTempo(_ scene: Int) -> Double {
        // Erfasste Sitzung zuerst (R62-01): ihre Tempi gelten bis zum Abschluss, auch wenn die Quelle schon gewechselt
        // hat (ohne Karte, etwa unter EXT erfasst, 0 = Bundle).
        // Wiedergabefassung (Z1a): der stille Nachlauf erbt das Tempo des letzten Abschnitts.
        if sessionTempiCaptured { return sessionTempi?.tempo(at: scene, in: playSong) ?? 0 }
        guard sceneTemposActive else { return 0 }
        return playSong.tempo(at: scene)
    }

    /// Song für den Planer: Szenentempi aus der Karte der Sitzung, jede Szene mit ihrem aufgelösten Tempo.
    private var plannedTempoSong: Song {
        let song = playSong
        // Erfasste Sitzung zuerst (R62-01), wie `sceneTempo`.
        guard sessionTempiCaptured else { return sceneTemposActive ? song : song.withoutTempi }
        guard let map = sessionTempi else { return song.withoutTempi }
        var s = song
        for i in s.scenes.indices { s.scenes[i].bpm = map.tempo(at: i, in: song) }
        return s
    }

    /// Song mit Bereichen (L3b, Codex 83-5/84-1): Pflichtkanten und Laufgrenzen auch ohne Tempokarte (`strictEdges`).
    /// Arrangement (Codex 119-2): Taktart- und Abschnittsgrenzen sind auch ohne Tempokarte Pflichtkanten.
    var strictSongEdges: Bool { songRunStart != nil && (song.hasWindows || arrangementModel != nil) && playSong.isActive }

    /// Natürliches Ende des Laufs ab Szene `scene` in ungefalteten Song-Pulsen (exklusiv) für die Kartenprüfung im Tick
    /// (R46-01): Beginn der Folgeszene, über die Loop-Naht hinaus um die Stücklänge weiter, bzw. Stückende. Ohne Cycle
    /// (R47-01: der gilt nur bei einem Eintritt davor, das weiß erst der Tick). −1 ohne Karte oder ohne Ende.
    private func songRunEnd(_ scene: Int, layout l: ArrangementLayout) -> Int {
        guard sessionTempoMap != nil || strictSongEdges, l.sections.indices.contains(scene) else { return -1 }
        let starts = l.sceneStarts
        let r = plannedTempoSong.run(from: scene, playing: l.sections[scene].pattern)
        let end: Int
        switch r.then {
        case .scene(let j):
            guard starts.indices.contains(j) else { return -1 }
            end = j > scene ? starts[j] : l.totalPulses + starts[j]
        case .end: end = l.totalPulses
        case .never: return -1
        }
        return end
    }

    /// Cycle-Ende, wenn es hinter dem Szenenanfang liegt (Kartenlauf; der Tick wendet es nur bei einem Eintritt davor
    /// an). −1 ohne Karte oder ohne Cycle.
    private func songCycleEnd(_ scene: Int, layout l: ArrangementLayout) -> Int {
        guard sessionTempoMap != nil || strictSongEdges, l.sceneStarts.indices.contains(scene),
              let c = l.cyclePulses(playSong.cycle), l.sceneStarts[scene] < c.upperBound else { return -1 }
        return c.upperBound
    }

    /// Legt die Karte der neuen Sitzung fest (in `prepareSession`): nur unter INT und nur, wenn der Song Tempi trägt.
    private func captureSessionTempi() {
        sessionTempiCaptured = true
        let song = playSong
        // Nur für einen Song-Lauf (Codex 45): ein Pattern-Lauf (auch mit Performance-Mitschrift) hat keine Karte;
        // Abschnittstempi eines erst im Lauf eingeschalteten Songs klingen ab dem nächsten Start.
        guard sceneTemposActive, song.isActive, song.scenes.contains(where: { $0.bpm != nil }) else {
            sessionTempi = nil; sessionTempoMap = nil; return
        }
        let map = SessionTempi(song: song, base: projectBPM)
        sessionTempi = map
        tempoMapVersion &+= 1
        let current = song
        sessionTempoMap = TempoMap(version: tempoMapVersion,
                                   layout: ArrangementLayout.build(song: current, patterns: patterns, fallbackPattern: currentPatternIndex),
                                   tempo: { map.tempo(at: $0, in: current) })
    }

    /// Nach dem Veröffentlichen der Sitzung (in `prepareSession`): lineare Spuren legen Regionen, Ziele und Karte der
    /// neuen Fassung ab, bevor der erste Tick läuft (Codex 46). Ohne Karte unverändert.
    private func publishLinearMap() {
        if sessionTempoMap != nil { rack.linear.refresh() }
    }
    /// Szenentempi wirken (Etappe 8a): freigeschaltet und INT. Freigeschaltet seit v1.20.315, nachdem lineare
    /// Audiospur, Loops, Freeze und Export die Tempokarte kennen (Codex 43, R43-01).
    var sceneTemposActive: Bool { sceneTemposEnabled && clockMode == .internal }

    // MARK: - Transportbesitz (v1.20.0, ENGINEERING „Transportbesitz“)
    //
    // Ein gepackter Wert (`kernel.transport`, `TransportCore`) entscheidet, ob gespielt wird.
    // Jeder Befehl ist ein CAS darauf: 0xFA/0xFB/0xFC auf dem MIDI-Thread, Play/Stop/Quelle,
    // Songende und Planinstallation auf Main. Main deutet keine externen Befehle; es bereitet
    // nur nach (`reconcileTransport`): UI einer laufenden Sitzung einmal übernehmen, eine
    // gestoppte Sitzung einmal abschließen (`finishStop`), ClockSource dem Wert nachführen.

    /// Verlässt `mainBusy` (nur Main hält es; MIDI ändert darin nur den Folgestart).
    private func leaveMainBusy(prepared: UInt32?) {
        guard !shutdownClaimed else { return }           // Abbau hält den Transport für immer
        guard let (before, after) = kernel.transition({ w in
            w.phase == .mainBusy ? TransportCore.leaveMainBusy(w, prepared: prepared) : nil
        }) else { return }
        // Ohne Sitzung zurück im Stillstand (R64-02): keine Erfassung bleibt stehen, auch wenn der Quellenbefehl in
        // einem schon gehaltenen `mainBusy` lief.
        if after.phase == .stopped { sessionTempiCaptured = false; sessionTempi = nil; sessionTempoMap = nil }
        guard after.phase == .running else { return }
        if after.source == .int {
            // Neue INT-Sitzung: 0xFA mit dem ersten 0xF8 (Arch-Slice-16b). Vor dem Clock-Start.
            midiStartPending.store(true, ordering: .releasing)
        } else if before.followLocal {
            // EXT: 0xFA nur für einen Start aus lokalem Play; die Herkunft stand im selben Wert
            // wie der Folgestart, den dieser CAS verbraucht (Codex TIR2-02). Ein Start vom Master
            // (FA/FB) gibt nichts aus.
            #if DEBUG
            if let h = _afterStartCASHook { _afterStartCASHook = nil; h() }
            #endif
            midi.start()
            ownStartSession = after.session
        }
    }

    /// Bereitet eine neue Sitzung vor (unter `mainBusy`): Song-Beginn, frische Runtimes,
    /// Snapshot veröffentlicht. Liefert die Sitzung für `leaveMainBusy`.
    private func prepareSession() -> UInt32 {
        #if DEBUG
        _armPausePoint?()
        #endif
        queuedPatternIndex = nil
        contentEndCache = nil              // Länge der Sitzung (Z1a): frisch, festgehalten bis `endUI` (Codex 109/110)
        timelinePinnedInputs = timelineInputs()
        timelinePinned = contentEnd(timelinePinnedInputs!, song)
        timelinePinnedBPM = bpm
        captureSessionTempi()
        beginSongIfActive()
        // Scharfe Loop-Spur gegen die Fassung dieser Sitzung (Codex 143): Pattern-Tausch, lineare Aufnahme oder
        // Inhaltsende können sie verlassen haben. Vor dem ersten Tick entschärfen, auch für EXT.
        revalidateLoopRecording()
        // Neue Sitzung: frische Slot-Epochen → jeder Track startet mit frischer Runtime.
        beginRuntimeSession()
        noteOut.clear()
        // Arch-Slice-17: -1 statt 0 — kein vorzeitiges Highlight auf Step 0.
        playbackDisplay.cancelPending()
        playbackDisplay.clearAll()
        resetSnapshotAcquireDisplay()   // S01: Fehleranzeige gilt je Sitzung
        publishSnapshot()
        publishLinearMap()
        updateExtLookahead()
        // Siegerwort an die neue Sitzung binden (R57-01, R58): nur ihr Sieger kann es füllen. Die vorige ist abgelegt.
        TickKernel.prepareWon(kernel.wonStopEdge, session: sessionCounter)
        return sessionCounter
    }

    /// Inhaltslose Nachbereitung: beliebig oft und spät aufrufbar, belebt nichts wieder.
    func reconcileTransport() {
        switch TransportCore.reconcile(kernel.word(), uiSession: uiSession, finishing: finishingSession) {
        case .takeOverUI(let s): takeOverUI(s)
        case .beginFinishStop(let s): finishStop(s)
        case .none: break
        }
        syncClockProducer()
    }

    private func takeOverUI(_ s: UInt32) {
        uiSession = s
        isPlaying = true
        beginPerformanceIfArmed(session: s)   // jeder Start (lokal, extern) mit Taste an (Etappe 7)
        displaySignal?.resume()       // D4: Signal nur während Playback aktiv.
        startOffWatchdog()
        // Im Stillstand geänderter Stand, dessen Vorbereitung ein Master-Start überholt hat (R11c-01/02). Die Zeitachse
        // (Codex 110-1): ist ihr Ende nach der Vorbereitung verworfen worden, gilt jetzt das aktuelle, neu geplant.
        if timelinePinned == nil {
            timelinePinnedInputs = timelineInputs()
            timelinePinned = contentEnd(timelinePinnedInputs!, song)
            timelinePinnedBPM = bpm
            if songRunStart != nil { scheduleSongNext(); republishOnTakeOver = true }
        }
        if republishOnTakeOver { republishOnTakeOver = false; publishSnapshot() }
    }

    private func endUI() {
        guard uiSession != nil else { return }
        uiSession = nil
        isPlaying = false
        timelinePinned = nil          // Länge der Sitzung (Z1a) gilt bis hier
        timelinePinnedInputs = nil
        displaySignal?.suspend()      // D4: genau einmal je übernommener Sitzung
        stopOffWatchdog()
    }

    /// ClockSource folgt dem Wert: läuft genau bei `running·INT`, mit dessen Aktivierungstoken.
    private func syncClockProducer() {
        let w = kernel.word()
        if w.phase == .running, w.source == .int {
            guard clockToken != w.activation || !audioClock.isRunning else { return }
            #if DEBUG
            if _holdClockSource { return }
            #endif
            audioClock.stop()
            audioClock.bpm = bpm
            updateExtLookahead()   // INT-Vorlauf: Ausgabepuffer + negative Offsets
            audioClock.start(token: w.activation, firstTickAt: pendingFirstTick)   // Einzähler (v1.20.333)
            pendingFirstTick = nil
            clockToken = w.activation
        } else if clockToken != nil {
            audioClock.stop()
            clockToken = nil
        }
    }

    /// Puffergröße umstellen (v1.20.46, Codex R6-05): nur unter dem Besitz des ruhenden
    /// Transports — ein 0xFA vom Master in diesem Fenster startet erst danach. nil = läuft.
    /// `done(nil, false)` = abgewiesen (Transport läuft oder startet gerade): nichts geändert.
    /// Puffergröße im Stillstand wählen; false = Transport läuft (nichts geändert).
    /// Abtastrate des Audiogeräts im Stillstand wählen (v1.20.482); false = Transport läuft.
    @discardableResult
    func setSampleRate(_ rate: Double) -> Bool {
        withQuiescentTransport { rack.setSampleRate(rate) }
    }

    @discardableResult
    func setIOBuffer(_ frames: Int) -> Bool {
        withQuiescentTransport { rack.setIOBuffer(frames) }
    }

    /// Führt `body` aus, solange der Transport nachweislich ruht (Zweigpläne, Codex M7-01):
    /// Main nimmt `mainBusy` (aus stopped/armed); ein 0xFA in diesem Fenster setzt nur den
    /// Folgestart, gestartet wird beim Verlassen. Unter bereits gehaltenem Besitz (Abschluss)
    /// direkt. false: nicht ruhend (der Plan bleibt beim Rack ausstehend).
    /// `rearmExternal`: nach dem Rumpf noch unter demselben Besitz eine neue EXT-Sitzung aus dem
    /// geänderten Stand vorbereiten (Pattern-, Projektwechsel, Codex R12-03/-05); ein 0xFA im
    /// Fenster startet genau diese.
    @discardableResult
    func withQuiescentTransport(rearmExternal: Bool = false, _ body: () -> Void) -> Bool {
        if ownsQuiescentTransport { body(); return true }
        guard let (before, _) = kernel.transition({ w in
            #if DEBUG
            if let h = _quiescentDecideHook { _quiescentDecideHook = nil; h() }
            #endif
            return TransportCore.enterMainBusy(w)
        }) else { return false }
        var prepared: UInt32? = before.phase == .armed ? before.session : nil
        defer {
            // Ohne neue Sitzung: zurück in die vorbereitete (armed) bzw. in den Stopp.
            leaveMainBusy(prepared: prepared)
            if kernel.word().phase == .running {
                DispatchQueue.main.async { [weak self] in self?.reconcileTransport() }
            }
        }
        // Eine abgewiesene Eintrittsprobe kann `activeTick` kurz setzen: dann später erneut.
        guard !activeTick.load(ordering: .sequentiallyConsistent) else { return false }
        ownsQuiescentTransport = true
        defer { ownsQuiescentTransport = false }
        body()
        // Neu vorbereiten nach der Quelle, die nach dem Rumpf gilt (R64-02): ein Wechsel auf INT im Rumpf bereitet nichts vor.
        if rearmExternal, kernel.word().source == .ext { prepared = prepareSession() }
        return true
    }

    /// Bereitet im Stopp (EXT) die vorbereitete Sitzung neu vor, wenn sich ihr Beginn ändert
    /// (Song, Pattern): danach genügt dem MIDI-Thread ein CAS, um bei 0xFA/0xFB zu starten.
    func armExternalStart() {
        guard let _ = kernel.transition({ w in
            w.source == .ext && (w.phase == .armed || w.phase == .stopped) ? TransportCore.enterMainBusy(w) : nil
        }) else { return }
        leaveMainBusy(prepared: prepareSession())
        reconcileTransport()
    }
    #if DEBUG
    /// Tests: mitten in der Vorbereitung einer Sitzung (Main hält `mainBusy`).
    var _armPausePoint: (() -> Void)?
    /// Tests: Uhr des Abschlusses (gedachte Host-Zeit statt `mach_absolute_time`).
    var _stopClock: UInt64?
    /// Tests (R54-02): Ablage, gemeinsamer Endbeleg und Sitzung des Transportworts.
    var _endHistory: SessionEndHistory { kernel.endHistory }
    var _sessionEndEdge: ManagedAtomic<DoubleWord> { kernel.sessionEndEdge }
    var _wonStopEdge: ManagedAtomic<DoubleWord> { kernel.wonStopEdge }
    var _transportSession: UInt32 { kernel.word().session }
    /// Tests: ClockSource nicht starten (INT-Sitzung läuft, aber kein Tick sendet 0xFA).
    var _holdClockSource = false
    /// Tests: nach gewonnenem Start-CAS, vor dem eigenen 0xFA (Codex TIR3-01).
    var _afterStartCASHook: (() -> Void)?
    /// Tests: zwischen Zeitentscheidung und Flush (Codex TIR2-01).
    var _beforeFlushHook: (() -> Void)?
    /// Tests: im ersten Entscheidungsschritt des Besitz-CAS der Planinstallation (TIR2-03).
    var _quiescentDecideHook: (() -> Void)?
    /// Tests: ob der letzte Abschluss das natürliche Songende war (kein Flush, kein 0xFC).
    private(set) var _lastStopWasNatural: Bool?
    /// Tests: Übergang mit eigener Entscheidung (erzwungene CAS-Verluste).
    func _transition(_ decide: (TransportWord) -> TransportWord?) -> (TransportWord, TransportWord)? {
        kernel.transition(decide)
    }
    /// Tests: Raw-Wert setzen, als hätte ein anderer Thread gerade gewonnen.
    func _storeTransport(_ w: TransportWord) { kernel.transport.store(w.packed, ordering: .sequentiallyConsistent) }
    /// Tests: Zutrittsprobe für eine erfasste Aktivierung (true = wäre zugelassen).
    func _noteRetries(_ n: Int) { kernel._noteRetries(n) }
    func _probeTick(_ entry: TickKernel.Entry) -> Bool {
        guard kernel.enterTick(entry) else { return false }
        kernel.exitTick(); return true
    }
    var _extArmed: Bool { kernel.word().phase == .armed }
    var _isPlayingRT: Bool { kernel.word().phase == .running }
    /// Tests: externer Befehl nur auf dem MIDI-Thread (ohne Main-Nachbereitung).
    @discardableResult
    func _receiveRT(_ e: TransportCore.MIDIEvent) -> Bool { midi.onTransportRT?(e) ?? false }
    /// Tests: externer Befehl wie vom MIDIManager — RT-Übergang, dann Main-Nachbereitung.
    func _receive(_ e: TransportCore.MIDIEvent) { if _receiveRT(e) { reconcileTransport() } }
    /// Tests: Befehl mit Paketzeit wie vom MIDIManager (Kante zuerst), dann Main-Nachbereitung.
    func _receive(_ e: TransportCore.MIDIEvent, packetTime: UInt64) {
        midi.onTransportEdgeRT?(packetTime)
        if _receiveRT(e) { reconcileTransport() }
    }
    /// Tests: Zeitpunkt, an dem der letzte Abschluss die Audio-Spuren enden ließ.
    var _lastAudioStopAt: UInt64?
    #endif

    /// Vorläufe beider Clock-Quellen (v1.15.2, Codex T3/R8/T8) aus Renderhorizont, Overshoot
    /// und negativen Spuroffsets:
    ///   - INT: die ClockSource ruft jeden Tick ein Intervall + 10 ms + ein Ausgabepuffer +
    ///     größter negativer Spuroffset vor seinem Zeitpunkt auf. Ändert nur den Aufrufzeitpunkt,
    ///     nie das Raster — keine Phasenänderung.
    ///   - EXT: Tick-Zeit = Paketzeit + ein Pulsintervall (Overshoot) + 10 ms + ein
    ///     Ausgabepuffer + größter negativer Spuroffset (v1.16.1, Codex V16-3). Konstante Phase
    ///     zum Master, solange Tempo, Gerät und Offsetreserve gleich bleiben; ändert sich eines
    ///     davon, wird der Vorlauf neu gesetzt (einmaliger Phasenschritt).
    ///   Zulässiger Spuroffset in beiden Modi: ±50 ms (`TrackData.maxTimingOffset`); er liegt
    ///   damit bei fristgerechten Ticks immer vor der Frist und wird nicht begrenzt.
    /// `refreshDevice`: Puffergröße neu abfragen (Gerätewechsel); sonst Zwischenwert.
    func updateExtLookahead(refreshDevice: Bool = true) {
        if refreshDevice || outputBufferSeconds == 0 {
            outputBufferSeconds = rack.outputBufferSeconds
        }
        let pulse = 60.0 / (max(20, bpm) * 24.0)
        // Auf volle ms aufgerundet: kleine Schwankungen der Tempo-Schätzung bewegen ihn nicht.
        // Routenlatenz (Codex T7): AU-Ereignisse gehen um sie früher in den Renderweg — der
        // Vorlauf muss sie mit abdecken.
        let route = rack.maxRouteLatency
        let ext = ((pulse + 0.010 + outputBufferSeconds + negativeOffsetReserve + route) * 1000).rounded(.up) / 1000
        extLookaheadMach.store(Self.nanosToMachTime(UInt64(ext * 1_000_000_000)), ordering: .relaxed)
        audioClock.extraLeadNs = (outputBufferSeconds + negativeOffsetReserve + route) * 1_000_000_000
    }
    /// Puffer des Ausgabegeräts in Sekunden (zwischengespeichert, Main).
    private var outputBufferSeconds: Double = 0
    /// Größter negativer Spuroffset des laufenden Projekts in Sekunden (≥ 0).
    private var negativeOffsetReserve: Double = 0

    // MARK: - Transport

    /// Lokales Play (v1.20.0): aus stopped/armed nimmt Main `mainBusy`, bereitet die Sitzung vor
    /// und startet beim Verlassen (Folgestart); während eines Abschlusses wird nur der Folgestart
    /// gemerkt. Im EXT-Modus geht 0xFA sofort hinaus, im INT-Modus mit dem ersten 0xF8.
    func play() {
        // Ein noch nicht übernommener Fokuswunsch gilt vor dem Start (Codex 98-2).
        if !isPlaying { applyPendingFocusMode() }
        guard !midiShuttingDown else { return }
        prepareCountIn()
        rack.updateSleep(wakeOnly: true)
        // Herkunft (v1.20.470): die ersten Aufrufer, damit ein Start „von Geisterhand“ zuzuordnen ist.
        rack.diagnostics.event("play", ["bpm": bpm, "via": rack.diagnostics.isRecording
            ? Thread.callStackSymbols.dropFirst().prefix(4).map { String($0.suffix(70)) } : []])
        if let (before, after) = kernel.transition({ TransportCore.local(.play, $0) }) {
            if after.phase == .mainBusy, before.phase != .mainBusy {
                leaveMainBusy(prepared: prepareSession())
            }
        }
        reconcileTransport()
        // Automation hängt am Song-Zeitstrahl (Stephan 14.12.2026): in der Pattern-Schleife wird sie nicht gelesen.
        if !song.enabled, rack.channels.contains(where: { $0.automation.contains { $0.enabled && !$0.points.isEmpty } }) {
            showTransportHint(Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en").automationNeedsSong, beep: false)
        }
        hintIfSongHasNoSection()
    }

    func stop() {
        rack.metronome.clearCountIn()             // Einzähler endet mit dem Stopp (v1.20.333)
        pendingFirstTick = nil
        var at = mach_absolute_time()
        #if DEBUG
        if let t = _stopClock { at = t }
        #endif
        // Sitzungsende für die Automationseingänge vor dem Übergang (R27-02): Befehlszeit der laufenden Sitzung.
        let w0 = kernel.word()
        var endBefore: DoubleWord?
        let endMark = DoubleWord(first: UInt(at), second: UInt(w0.session) | 1 << 32)
        let cur = kernel.sessionEndEdge.load(ordering: .sequentiallyConsistent)
        // Ein früheres Ende derselben Sitzung (Songende) bleibt.
        // Nur ein früheres Ende behalten (Codex 46 R46-03): CAS statt Lesen + Tauschen — ein dazwischen vom Tick gesetztes
        // früheres Ende bleibt.
        if w0.phase == .running {
            var c = cur
            while !(c.second == endMark.second && c.first <= endMark.first) {
                let (done, seen) = kernel.sessionEndEdge.compareExchange(expected: c, desired: endMark,
                                                                          ordering: .sequentiallyConsistent)
                if done { endBefore = c; break }
                c = seen
            }
        }
        let won = kernel.transition({ TransportCore.local(.stop, $0) })
        if let (before, _) = won, before.phase == .running {
            localStopSession = before.session
            // Sieger (R55-01, R56-01)
            TickKernel.publishWon(kernel.wonStopEdge, DoubleWord(first: UInt(at), second: UInt(before.session) | 1 << 32))
            _midiRecorder?.transportWillStop(at: at, session: before.session)   // Eingang an der Befehlszeit (R28f-01)
            markPerformanceStop(session: before.session, at: at)                // Performance an derselben Zeit (R41-01)
        }
        // Nicht diese Sitzung gestoppt: den eigenen Beleg zurücknehmen.
        if let b = endBefore, won.map({ $0.0.phase == .running && $0.0.session == w0.session }) != true {
            _ = kernel.sessionEndEdge.compareExchange(expected: endMark, desired: b, ordering: .acquiringAndReleasing)
        }
        reconcileTransport()
    }

    /// Songende erreicht (Tick-Thread spielt nichts mehr an). Den Abschluss aller Wege hat der
    /// Tick schon auf den geplanten Endpuls T gelegt — Offs, 0xFC, Loop-Fenster, Plug-in-Transport.
    /// Main setzt zum Zeitpunkt T `running·s → stopping` (nur dieselbe Sitzung, CAS); dieser
    /// eigene Stopp ist ein natürlicher Abschluss ohne Flush und ohne zweites 0xFC (Codex TP5-01).
    /// Für jeden anderen Stopp entscheidet der Abschluss am Beleg (`completeStop`).
    private func stopIfSongEnded(now: UInt64 = mach_absolute_time()) {
        if rtSongEnded.exchange(false, ordering: .acquiringAndReleasing), isPlaying {
            pendingSongStop = (rtSongEndHost.load(ordering: .relaxed), sessionCounter)
        }
        guard let pending = pendingSongStop, isPlaying, pending.session == sessionCounter else {
            pendingSongStop = nil; return
        }
        if now >= pending.host {
            pendingSongStop = nil
            if kernel.transition({ w in
                w.phase == .running && w.session == pending.session ? TransportCore.local(.stop, w) : nil
            }) != nil {
                localStopSession = pending.session
                // Sieger (R55-01, R56-01)
                TickKernel.publishWon(kernel.wonStopEdge,
                                      DoubleWord(first: UInt(pending.host), second: UInt(pending.session) | 1 << 32))
                songEndStop = (pending.session, pending.host)
                _midiRecorder?.transportWillStop(at: pending.host, session: pending.session)
                markPerformanceStop(session: pending.session, at: pending.host)
            }
            reconcileTransport()
        } else if !songStopScheduled {
            songStopScheduled = true
            let wait = Double(Self.machToNanos(pending.host - now)) / 1_000_000_000
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                guard let self else { return }
                self.songStopScheduled = false
                self.stopIfSongEnded()
            }
        }
    }
    /// Erschöpften Song-Horizont und Planabweichungen melden (Diagnose-Ereignis).
    private func reportPlanDiagnostics() {
        let u = rtHorizonUnderruns.load(ordering: .relaxed), c = rtPlanConflicts.load(ordering: .relaxed)
        if u != reportedUnderruns || c != reportedConflicts {
            rack.diagnostics.event("songPlan", ["horizonUnderruns": u, "planConflicts": c])
            reportedUnderruns = u; reportedConflicts = c
        }
    }
    private var reportedUnderruns = 0, reportedConflicts = 0

    #if DEBUG
    func _stopIfSongEnded(now: UInt64 = mach_absolute_time()) { stopIfSongEnded(now: now) }
    var _pendingSongStopHost: UInt64? { pendingSongStop?.host }
    var _songEndStopCount: Int { kernel._songEndStopCount }
    var _clampCountNotes: Int { clampCountNotes.load(ordering: .relaxed) }
    var _tickBudgetDropped: Int { kernel.tickBudgetDropped.load(ordering: .relaxed) }
    #endif

    /// Abschluss der Sitzung `s` (v1.20.0, Entwurf §4): Phase ist schon `stopping` (lokaler
    /// Stopp, 0xFC, Neustart über 0xFA, Songende). Einmal je Sitzung: UI beenden, ClockSource
    /// anhalten, Quieszenz abwarten (kurz synchron, sonst aufgeschoben), dann `completeStop`.
    private func finishStop(_ s: UInt32) {
        finishingSession = s
        rack.diagnostics.event("stop")
        // Externer Stopp: Grenze ist die Zeit auf Main (die Paketzeit erreicht den Auftrag nicht).
        var stopAt = mach_absolute_time()
        #if DEBUG
        if let t = _stopClock { stopAt = t }
        #endif
        _midiRecorder?.transportWillStop(at: stopAt, session: s)
        markPerformanceStop(session: s, at: stopAt)        // externer Stopp: Zeit auf Main; ein lokaler Befehl war früher
        endUI()
        syncClockProducer()            // stopping → ClockSource steht
        // Arch-Slice-16b: ein nie gesendetes 0xFA verfällt mit der Sitzung.
        midiStartPending.store(false, ordering: .relaxed)
        // RT-3b/H3: activeTick == true ⇒ nie abbauen; aufschieben statt erzwingen. Der Stopp-CAS
        // (Main oder MIDI) liegt vor diesem Lesen (seq_cst, Dekker mit dem Tick-Zutritt).
        if awaitActiveTickQuiescence() {
            completeStop(s)
        } else {
            #if DEBUG
            print("⚠️ RT-3b: Stopp-Sync-Spin-Backstop erreicht — Abschluss aufgeschoben")
            #endif
            scheduleDeferredRTStateCleanup(s)
        }
    }

    /// Nach bewiesener Quieszenz: Sitzung abbauen, Ausgaben abschließen, `mainBusy` nehmen,
    /// Pläne einsetzen, nächste Sitzung vorbereiten, verlassen (Folgestart → läuft).
    private func completeStop(_ s: UInt32) {
        // Diagnose (Codex TP5-04): größte Zahl verlorener CAS eines Transportbefehls bisher.
        rack.diagnostics.event("transportRetries", ["max": kernel.maxTransportRetries.load(ordering: .relaxed)])
        // Karte endet mit der Sitzung — erst nach der Tick-Quieszenz (R61-01): bis dahin trägt jedes veröffentlichte
        // Bundle dieser Sitzung ihre Fassung, ein noch zugelassener Tick schreibt keinen Beleg mit Fassung 0.
        sessionTempiCaptured = false; sessionTempi = nil; sessionTempoMap = nil
        teardownRTState()
        // Ein vom Tick-Thread bereits vollzogener Patternwechsel wird noch übernommen, damit die
        // Anzeige das zuletzt gespielte Pattern zeigt. Arch-Slice-19: -1 = kein Step-Highlight.
        reconcilePatternSwitch()
        playbackDisplay.cancelPending()
        playbackDisplay.clearAll()
        let local = localStopSession == s
        localStopSession = nil
        // Eigene Startausgabe dieser Sitzung über beide Wege: EXT von Main gesendet, INT vom Tick
        // gesendet (Beleg des Ticks, hier nach Quieszenz verbraucht; über Quellenwechsel derselben
        // Sitzung erhalten). Ein nur vorgemerktes, nie gesendetes INT-0xFA hinterlässt keinen Beleg.
        let tickStart = kernel.rtOwnStart.exchange(0, ordering: .acquiringAndReleasing)
        let ownStart = ownStartSession == s || (tickStart >> 32 == 1 && UInt32(truncatingIfNeeded: tickStart) == s)
        ownStartSession = nil
        // Songende (Codex TP5-01/TI-01/TIR2-01): Beim Lesen hier ist kein zugelassener Tick mehr
        // aktiv und noch keine neue Sitzung vorbereitet — ein vorliegender Beleg gehört zu `s`
        // (ein zugelassener Tick kann ihn auch nach dem Stopp-CAS noch erzeugt haben). Er sagt,
        // für welche Host-Zeit T Offs, Loop-Fenster und 0xFC (T+1) geplant sind — gleich wer den
        // Stopp gewann. Entschieden wird unmittelbar vor dem Flush, ohne Arbeit dazwischen:
        //   - 0xFC-Zeit ≤ jetzt: das geplante Ende ist schon ausgegeben → natürlicher Abschluss
        //     (kein Flush, kein zweites 0xFC, Loops und Plug-in-Transport enden auf T).
        //   - sonst: regulärer Stopp — Flush verwirft das geplante Ende, 0xFC jetzt (lokal).
        // Grenze (ehrlich, Codex TIR3-03): ein lokaler regulärer Stopp sendet sein eigenes 0xFC
        // unabhängig vom Ausgang des Flush; verstreicht T zwischen Uhr-Lesen und Flush, kann ein
        // schon zugestelltes geplantes 0xFC daneben stehen (doppelt). Keine Exactly-once- oder
        // Zustellgarantie; die virtuelle Quelle erreicht der Flush nicht. T ist Plan, keine Zustellung.
        var planned: UInt64?
        if rtSongEnded.exchange(false, ordering: .acquiringAndReleasing) {
            planned = rtSongEndHost.load(ordering: .relaxed)
        } else if let p = pendingSongStop, p.session == s {
            planned = p.host
        }
        if pendingSongStop?.session == s { pendingSongStop = nil }
        var flushAt = mach_absolute_time()
        #if DEBUG
        if let t = _stopClock { flushAt = t }
        #endif
        // Nur die Kante des Stopps dieser Sitzung (R9k-01), und nur wenn ein externer Befehl ihn gewonnen hat — das
        // steht im Transportwort selbst (`extStop`, R9n-01). Abholen bis zum Erfolg (der Wert ändert sich hier nur noch
        // durch einen späteren Befehl einer anderen Sitzung).
        var extEdge: UInt64 = 0
        let stopWord = kernel.word()
        if stopWord.phase == .stopping, stopWord.extStop, stopWord.session == s {
            var cur = kernel.extStopEdge.load(ordering: .acquiring)
            while cur.second == UInt(s) | 1 << 32 {
                // Erst dauerhaft ins Fenster dieser Sitzung, dann den Beleg löschen (R9q-01).
                rack.barClock.stop(at: UInt64(cur.first), transport: s)
                let r = kernel.extStopEdge.compareExchange(expected: cur, desired: DoubleWord(first: 0, second: 0),
                                                           ordering: .acquiringAndReleasing)
                if r.exchanged { extEdge = UInt64(cur.first); break }
                cur = r.original
            }
        }
        // Endgültiges Ende dieser Sitzung ablegen, bevor eine neue beginnen kann (R49-01, R51-01, R54-02): das früheste aus
        // Tickende (ein zugelassener Tick kann es nach dem Stopp-CAS noch geschrieben haben; hier ist er quieszent) und
        // der Kante des Stopps, der tatsächlich gewonnen hat (`wonStopEdge`, vom Sieger nach seinem CAS geschrieben;
        // extern zusätzlich die abgeholte `extStop`-Kante). Nie aus dem gemeinsamen Endbeleg, den ein verlorener Versuch
        // vorläufig gesetzt haben kann. Ohne bekannte Kante: 0 (abgelöste Puffer verstummen).
        do {
            let tag = UInt(s) | 1 << 32
            var end: UInt64?
            let te = kernel.tickEndEdge.load(ordering: .sequentiallyConsistent)
            if te.second == tag { end = UInt64(te.first) }
            let w = kernel.wonStopEdge.load(ordering: .sequentiallyConsistent)
            if w.second == tag { end = min(end ?? UInt64(w.first), UInt64(w.first)) }
            if extEdge != 0 { end = min(end ?? extEdge, extEdge) }
            kernel.endHistory.record(session: s, edge: DoubleWord(first: UInt(end ?? 0), second: tag))
        }
        var natural = planned.flatMap { $0 &+ 1 <= flushAt ? $0 : nil }
        if let e = songEndStop, e.session == s { natural = e.host }   // eigener Stopp auf T
        songEndStop = nil
        if let writer = bounceWriter {
            if let natural { writer.natural.store(natural, ordering: .releasing) }
            else { writer.interrupted.store(true, ordering: .releasing) }
        }
        #if DEBUG
        _lastStopWasNatural = natural != nil
        _beforeFlushHook?()
        #endif
        if natural == nil {
            midi.flushOutput()
            // Eigenes 0xFC bei lokalem Stopp und für jede Sitzung, deren Start FoF selbst ausgab
            // (TIR3-01). Externer Stopp/Neustart einer vom Master gestarteten Sitzung: nichts —
            // FoF spiegelt Transportbefehle des Masters nicht.
            if local || ownStart { midi.stop() }
        }
        // Der Flush hat auch geplante Note-Offs verworfen: jede Note, deren Off noch aussteht,
        // bekommt jetzt ein sofortiges Off (Notenbuch).
        noteOut.sendPendingNoteOffs()
        // Automation: letzte Lage an der Stoppkante, solange der Songplan noch steht (R19-03, R20-02).
        automationTransportStopping(at: natural ?? (!local && extEdge != 0 ? extEdge : flushAt))
        clearSongSchedule()
        queuedPatternIndex = nil
        trimMIDICaches()                                       // Songplan leer: nur das aktuelle Pattern
        for td in currentPattern.tracks {
            vmCache[td.id]?.lastFiredNotes = []          // nur Anzeige; Offs kommen aus dem Notenbuch (A6)
            // Gehostete Instrumente hat sendPendingNoteOffs/silenceAll bereits beruhigt. Nur
            // ausdrücklich externe Spuren bekommen All Notes Off — nie eine verwaiste (R27-01).
            if rack.resolve(td.output) == .external {
                midi.allNotesOff(channel: td.midiChannel)
            }
        }
        // Besitz: stopping → mainBusy (MIDI ändert in stopping nur den Folgestart).
        _ = kernel.transition { TransportCore.finishStopping($0) }
        finishingSession = nil
        // Plug-in-Transport und Zweigpläne unter gewonnenem Besitz (Codex TP2/TP5B-05): ein
        // ausstehender Plan wird jetzt vor jeder neuen Sitzung eingesetzt.
        ownsQuiescentTransport = true
        // Externer Stopp: Audio endet auf der Kante des Befehls, nicht auf Mains Uhrzeit (R9e-05).
        let audioStop = natural ?? (!local && extEdge != 0 ? extEdge : flushAt)
        #if DEBUG
        _lastAudioStopAt = audioStop
        #endif
        let performanceEnd = performanceEndPulse(session: s, at: audioStop)   // vor dem Anhalten der Host-Uhr
        rack.transportStopped(at: audioStop, session: s)
        automationTransportStopped()                    // Touch/Latch/Write übernehmen (v1.20.241)
        // EXT: eine halbe Sekunde Ruhe nach der Kante (R9zm-01) — ein Neustart des Masters direkt nach dem Stopp trifft
        // dann nicht in den kurzen Besitz des Einsetzens (dort zählte erst der zweite F8 als Puls 0).
        freezeInstallNotBefore = clockMode == .external ? HostTime.shifted(audioStop, bySeconds: 0.5) : audioStop
        rack.transportQuiesced()
        // MIDI-Aufnahme nach Flush und Offs: Abschnitt an seiner Grenze versiegeln (R28f-01).
        _midiRecorder?.transportDidStop(session: s, natural: natural)
        finishPerformance(session: s, endPulse: performanceEnd)   // Etappe 7: unter Besitz, vor jeder neuen Sitzung (R34-01)
        ownsQuiescentTransport = false
        // Nächste Sitzung: EXT immer vorbereitet (armed), INT nur für einen Folgestart. In INT
        // ändert nur Main den Folgestart, das Lesen hier ist daher endgültig.
        // Fokuswunsch aus dem Lauf (Plan A3, Codex A-2): unter diesem Besitz, vor der Vorbereitung des Folgestarts.
        takePendingFocusModeAtStop()
        let w = kernel.word()
        // Ohne Folgestart gibt `teardownRTState` (nach bewiesener Quieszenz) den veröffentlichten
        // Bundle samt Songplan frei (R29h-04, geprüft in `stopReleasesThePublishedSongPlan`).
        leaveMainBusy(prepared: w.follow || w.source == .ext ? prepareSession() : nil)
        DispatchQueue.main.async { self.objectWillChange.send(); self.installParkedFreezes() }
        reconcileTransport()
    }

    // MARK: - RT-3b — Quieszenz-Warten + Fail-Safe Deferred Cleanup

    /// Bounded Sync-Spin — deckt den Normalfall ab (Tick < 1 ms), ohne die UI
    /// spürbar zu blockieren. 150 ms sind großzügig gegenüber jeder realistischen
    /// Tick-Dauer (auch unter TSan-Overhead), aber kurz genug, um „kein
    /// UI-Hänger" ernst zu nehmen. Anders als der frühere 2-s-Wert ist die genaue
    /// Dauer jetzt unkritisch für die Sicherheit: Der Fail-Safe-Pfad in stop()
    /// ist so oder so korrekt (Codex H3) — hier geht es nur um die Fast-Path-Grenze.
    private func awaitActiveTickQuiescence(timeoutNs: UInt64 = 150_000_000) -> Bool {
        let deadline = mach_absolute_time() + Self.nanosToMachTime(timeoutNs)
        while activeTick.load(ordering: .sequentiallyConsistent) {
            sched_yield()
            if mach_absolute_time() >= deadline { return false }
        }
        return true
    }

    /// Tatsächlicher RT-State-Teardown. Aufrufer MUSS activeTick == false bereits
    /// bewiesen haben (sync über awaitActiveTickQuiescence(), oder async über
    /// scheduleDeferredRTStateCleanup()). Den Hazard schreibt nie Main
    /// geschrieben — nur der Reader selbst löscht seinen eigenen Hazard; hier wird
    /// nur die Invariante geprüft.
    private func teardownRTState() {
        #if DEBUG
        // Ein Tick, der nach dem Stopp-CAS eintritt, setzt activeTick nur kurz und
        // bricht in enterTick ab, ohne die Box zu berühren (Dekker-Paar). Dieses Fenster
        // abwarten, statt es als Verletzung zu melden (Falschalarm im Volllauf).
        assert(awaitActiveTickQuiescence(timeoutNs: 50_000_000),
               "RT-3b: Teardown nur nach bewiesener Quieszenz")
        assert(publisher.hazardIsClear,
               "RT-3b: Hazard sollte nach bewiesener Quieszenz bereits 0 sein")
        #endif
        publisher.teardown()
        // Die Runtime-Slots bleiben alloziert (Tick-Thread-Eigentum); die nächste Sitzung
        // vergibt neue Epochen und startet damit frisch.
    }

    // MARK: - Notenbuch

    // MARK: Ausgabe nach Ausgang (Tick-Pfad und quieszenter Main)
    //
    // route < 0  → CoreMIDI (gewählter Ausgang + virtuelle Quelle), Future-Timestamp.
    // route ≥ 0  → Warteschlange des gehosteten Instruments; dessen Render-Durchlauf
    //              rechnet denselben Zeitstempel in einen Sample-Offset um.
    // Beides ohne Heap und ohne Lock.

    //
    // Rückgabe (v1.13.13): true = übernommen oder mit Absicht verworfen (kein Instrument,
    // frühere Belegung); false = Warteschlange voll. CoreMIDI meldet keine Ablehnung.
    // `epoch`: Belegung des Slots, für die geplant wurde (`TrackSnapshot.routeEpoch`).


    /// Route fürs Vorhören beim Ziehen (R27-01): nil = verwaist, nichts vorhören.
    func previewRoute(for td: TrackData) -> Int? {
        switch rack.resolve(td.output) {
        case .external: return -1
        case .rack(let r): return r
        case .missing: return nil
        }
    }

    /// PANIC: beendet sofort alle klingenden Noten — gehostete Instrumente (geplante
    /// Ereignisse verworfen, All Notes Off) und externe MIDI-Ausgabe (All Notes Off auf
    /// allen 16 Kanälen). Die Wiedergabe läuft weiter; kommende Steps klingen wieder.
    func panic() {
        rack.silenceAll()
        for ch in 1...16 { midi.allNotesOff(channel: ch) }
    }

    /// Stellt den Ausgang einer Spur ein (nil = externe MIDI-Ausgabe), rücknehmbar, und
    /// hebt den gewählten Kanal im Mixer hervor.
    func setOutput(of td: TrackData, to channelID: UUID?) {
        if let id = channelID, let src = rack.channel(id)?.source, src.isAux || src.isBus || src.isAudioLinear { return }   // kein Spurziel (v1.19.0, Bus v1.20.158, linear v1.20.177)
        // Wer den Ausgang einer Spur wählt, will sie spielen: Fokus (und damit Keyboard) dorthin.
        stepSelection.laneFocus.set(td.id)
        defer { updateLiveKeys(focus: td.id) }
        // Für die ganze Zeile (v1.20.85): alle Patterns spielen dieselbe Spur auf demselben Ausgang.
        changeRow(of: td, actionName: ModelCommand.setInstrument(trackID: td.id, old: td.instrumentID, new: channelID).undoActionName,
                  get: { $0.instrumentID }, set: { $0.instrumentID = $1 }, to: channelID)
        // Step-Spur auf einen Loop-Kanal (v1.20.32): der Loop spielt dann als Slice-Spur. Seit
        // v1.20.35 (Codex LR-08) nimmt Undo des Ausgangs auch diese Umschaltung zurück.
        if !td.isAudioLoop, let id = channelID, var loop = rack.channel(id)?.audioLoop, loop.play.mode != .steps {
            let old = loop.play.mode
            loop.play.mode = .steps
            rack.setAudioLoopSettings(loop, for: id)
            if let um = undoManager {
                // Eigener Name (R20-04): nie Titel oder Transportvertrag einer fremden Gruppe erben.
                registerReversibleUndo(um: um, target: self, actionName: strings.undoTrackOutput,
                    forward: { e in
                        guard var s = e.rack.channel(id)?.audioLoop else { return }
                        s.play.mode = .steps; e.rack.setAudioLoopSettings(s, for: id)
                    },
                    backward: { e in
                        guard var s = e.rack.channel(id)?.audioLoop, s.play.mode == .steps else { return }
                        s.play.mode = old; e.rack.setAudioLoopSettings(s, for: id)
                    })
            }
        }
        rack.highlightedChannel = channelID
    }

    /// Externes MIDI auf Kanal `channel` (v1.18.33, Untermenü der Ausgangswahl). Undo wie
    /// bisher: der Ausgang ja, der Kanal nein (Containerfeld; wirkt nur bei externem MIDI).
    func setMIDIOutput(of td: TrackData, channel: Int) {
        let ch = max(1, min(16, channel))
        // Kanal für die ganze Zeile, wie der Ausgang (v1.20.85); ohne Undo wie bisher.
        for t in rowMates(of: td) where t.midiChannel != ch {
            ModelWriter().apply(.setMIDIChannel(trackID: t.id, old: t.midiChannel, new: ch), to: t)
        }
        setOutput(of: td, to: nil)
    }

    /// Legt einen Instrumentenkanal an und macht ihn zum Ausgang der Spur. nil, wenn das
    /// Rack voll ist. Undo nimmt nur die Zuweisung zurück; der Kanal bleibt bestehen.
    @discardableResult
    func setOutputToNewChannel(of td: TrackData, name: String) -> UUID? {
        guard let id = rack.addChannel(name: name) else { return nil }
        setOutput(of: td, to: id)
        return id
    }

    /// Kurzes Vorhören eines Tons am Ausgang der Spur (Klaviatur, Drum-Auswahl).
    func previewNote(_ note: Int, on td: TrackData, velocity: Int = 90, duration: Double = 0.35) {
        guard !midiShuttingDown else { return }
        guard let route = previewRoute(for: td) else { return }      // fehlender Kanal: nichts (R26-01, R27-01)
        let epoch = rack.routeEpoch(for: td.output)   // Off nur an dieselbe Belegung
        let ch    = td.outputChannel(route: route)
        let pending: PreviewOff? = route < 0
            ? PreviewOff(channel: ch, note: note, output: midi.previewOn(channel: ch, note: note, velocity: velocity))
            : nil
        if let pending { pendingPreviewOffs.append(pending) }
        else { rack.sendFromMain(route: route, UInt8(0x90 | (ch - 1) & 0x0F), UInt8(note & 0x7F), UInt8(velocity & 0x7F)) }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self else { return }
            // Das Off geht an den Ausgang, der das On bekam — und nur, solange dort noch
            // dieselbe Belegung sitzt (sonst träfe es ein anderes Instrument).
            if route < 0 {
                // Schon vom Beenden abgeschlossen: kein zweites Off (R24-02).
                guard let entry = pending, let i = self.pendingPreviewOffs.firstIndex(of: entry) else { return }
                self.pendingPreviewOffs.remove(at: i)
                self.midi.previewOff(channel: ch, note: note, to: entry.output)
            } else {
                self.rack.sendFromMain(route: route, epoch: epoch,
                                       UInt8(0x80 | (ch - 1) & 0x0F), UInt8(note & 0x7F), 0)
            }
        }
    }


    // MARK: - Off-Wächter (Main)
    //
    // Offs gehen mit dem Tick hinaus, in dessen Fenster sie fallen. Bleibt die externe Clock
    // ohne Stop-Nachricht aus (Kabel gezogen, Master abgestürzt), käme kein Tick mehr und
    // klingende Noten blieben hängen. Der Wächter prüft während der Wiedergabe alle 100 ms:
    // EXT-Modus, ungesendete Offs vorhanden, letzter Tick älter als 300 ms → er nimmt sich
    // den Tick-Zutritt (wie ein Tick; ein gleichzeitig eintreffender Puls würde abgewiesen)
    // und sendet die überfälligen Offs. Im INT-Modus tut er nichts — der Clock-Thread
    // läuft, solange gespielt wird. Kein Teil des Tick-Pfads.
    private static let offWatchdogStallMach = nanosToMachTime(300_000_000)

    private func startOffWatchdog() {
        offWatchdog?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .milliseconds(100), repeating: .milliseconds(100),
                       leeway: .milliseconds(20))
        timer.setEventHandler { [weak self] in
            self?.flushOverdueOffsIfClockStalled(stallMach: Self.offWatchdogStallMach)
        }
        timer.resume()
        offWatchdog = timer
    }

    private func stopOffWatchdog() {
        offWatchdog?.cancel()
        offWatchdog = nil
    }

    private func flushOverdueOffsIfClockStalled(stallMach: UInt64) {
        guard kernel.word().source == .ext,
              noteOut.hasPendingOffs.load(ordering: .relaxed) else { return }
        let now = mach_absolute_time()
        let last = lastExtTickHost.load(ordering: .relaxed)
        guard now >= last, now - last >= stallMach else { return }
        guard kernel.enterTick(.watchdog) else { return }
        defer { exitTick() }
        noteOut.flushDueNoteOffs(upTo: mach_absolute_time())
    }

    /// Fail-Safe-Pfad (Codex-Befund H3): Sync-Spin-Backstop erreicht, ein Tick lief noch.
    /// NICHT freigeben — alle 20 ms auf Main erneut prüfen, gebunden an die Sitzung `s` (ein
    /// verspäteter Versuch einer abgeschlossenen Sitzung tut nichts), dann `completeStop`.
    private func scheduleDeferredRTStateCleanup(_ s: UInt32) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
            guard let self, self.finishingSession == s else { return }
            let w = self.kernel.word()
            guard w.phase == .stopping, w.session == s else { return }
            if self.activeTick.load(ordering: .sequentiallyConsistent) {
                self.scheduleDeferredRTStateCleanup(s)
            } else {
                self.completeStop(s)
            }
        }
    }

    /// Wechselt das Pattern quantisiert (an der Track-1-Grenze) oder sofort wenn gestoppt.
    ///
    /// Im Playback wird das Zielpattern vorgemerkt und fertig gebaut mitpubliziert
    /// (`PlaybackStateBundle.queued`). Der Tick-Thread wechselt an der Grenze selbst —
    /// der erste Step des neuen Patterns fällt auf denselben Tick, auf dem Step 1 des
    /// alten gelegen hätte. Main zieht Index und Anzeige nach (reconcilePatternSwitch).
    func switchPattern(_ idx: Int) {
        guard (0..<patterns.count).contains(idx) else { return }
        // Im laufenden Song bestimmt die Szenenfolge das Pattern; die Wahl zeigt es nur im Editor (Plan A1).
        if isPlaying && songRunStart != nil { showPattern(idx); return }
        // Patternwahl außerhalb des Songs: der Editor zeigt wieder, was spielt, und folgt dem Wechsel — im Stillstand erst
        // mit dem Besitz, damit eine abgelehnte Wahl den Editor stehen lässt (Codex 96-5).
        if isPlaying {
            showPattern(currentPatternIndex)
            reconcilePatternSwitch()
            // Das aktuelle Pattern erneut wählen hebt eine Vormerkung auf.
            queuedPatternIndex = (idx == currentPatternIndex) ? nil : idx
            publishSnapshot()
        } else {
            // Sofortwahl nur unter Besitz des ruhenden Transports, samt Vorbereitung der nächsten
            // EXT-Sitzung (Codex R18-02). Startet der Master gerade oder steht ein Stopp aus:
            // nichts wählen, Hinweis.
            guard withQuiescentTransport(rearmExternal: true, {
                showPattern(currentPatternIndex); applyPatternSwitch(idx); syncMeter()
            }) else {
                showTransportHint(strings.patternSwitchBusy)
                return
            }
        }
    }

    /// Zeigt ein Pattern im Editor, ohne die Wiedergabe zu ändern (Plan A1). Zeigt es wieder das spielende, folgt der
    /// Editor dessen Wechseln erneut. Eine laufende Geste im bisher gezeigten Pattern endet (seine Lanes verschwinden).
    func showPattern(_ idx: Int) {
        guard patterns.indices.contains(idx), idx != editedPatternIndex else { return }
        interactionController.cancelActiveSession(resolveTrack: { [unowned self] in self.track(withID: $0) })
        learnTarget = nil
        transportState.editedPatternIndex = idx
        scheduleLaneShapes()
        updateChordLabels()
    }

    /// Bricht die Geste im Editor ab, wenn ein Wechsel der Wiedergabe das gezeigte Pattern mitnimmt (Codex A-3): zeigt
    /// der Editor ein anderes Pattern, bleibt seine Geste stehen.
    private func cancelEditorGesture(ifShownChangesTo idx: Int) {
        // Auch beim Mitlauf (Plan A5): er nimmt das gezeigte Pattern mit.
        guard editorTakesPlaybackSwitch, idx != editedPatternIndex else { return }
        interactionController.cancelActiveSession(resolveTrack: { [unowned self] in self.track(withID: $0) })
    }

    /// Plan A3: Editor-Fokus spielt das gezeigte Pattern (unter Besitz des ruhenden Transports).
    func applyPatternSwitchForFocus(_ idx: Int) { applyPatternSwitch(idx) }
    func disarmLoopRecordingForFocus(hint: String) { disarmLoopRecording(hint: hint) }

    /// Sofortiger Wechsel im Stop-Zustand (Main).
    private func applyPatternSwitch(_ idx: Int) {
        for td in currentPattern.tracks {
            vmCache[td.id]?.lastFiredNotes = []          // nur Anzeige; Offs kommen aus dem Notenbuch (A6)
        }
        cancelEditorGesture(ifShownChangesTo: idx)
        currentPatternIndex = idx
        _midiRecorder?.structureDidChange()
        playbackDisplay.clearAll(except: Set(patterns[idx].tracks.map(\.id)))
    }

    // MARK: - Tick (v1.16.0: eigener Besitzer `TickKernel`, Codex M6)
    //
    // Zutritt, Tick-eigener Zustand und `advanceSteps` liegen in `TickKernel`. Main nutzt den
    // Zutritt nur für den Off-Wächter und wartet in stop() auf `activeTick`.
    @inline(__always) private func exitTick() { kernel.exitTick() }
    /// Externer Clock-Puls (MIDI-Read-Thread).
    private func tick(scheduledAt: MIDITimeStamp, token: UInt32) { kernel.tick(scheduledAt: scheduledAt, token: token) }

    /// Rückt einen TrackRuntime-Step weiter (Testschnittstelle `AdvanceRuntimeSource`).
    func advanceRuntime(_ runtime: inout TrackRuntime, snap: TrackSnapshot) -> Int {
        kernel.advanceRuntime(&runtime, snap: snap)
    }


    /// Anzahl der aktiven Halte-Steps direkt nach `index` (Vorwärtsrichtung, zyklisch,
    /// höchstens bis vor `index` selbst). Ein Halte-Step selbst hat Spanne 0.
    static func holdSpan(after index: Int, in steps: [Step], count: Int) -> Int {
        guard count > 1, steps.indices.contains(index), !(steps[index].isHold) else { return 0 }
        var span = 0
        var j = (index + 1) % count
        while j != index, steps[j].isActive, steps[j].isHold {
            span += 1
            j = (j + 1) % count
        }
        return span
    }

    // MARK: - Track management

    /// Liefert den kleinsten in `tracks` nicht benutzten Palettenindex.
    /// Ist die Palette voll ausgeschöpft, fällt die Vergabe zyklisch auf
    /// `tracks.count % palette` zurück (stabile, deterministische Zuordnung,
    /// keine Ausnahmesituation — Duplikate sind dann zwangsläufig).
    ///
    /// Track-Farben-Slice v1.12.0: neu hinzugefügte Tracks erhalten damit die
    /// nächste freie Farbe statt einer einfachen Count-Modulo-Zuweisung, die
    /// nach Löschungen zu vermeidbaren Dubletten geführt hätte.
    private func firstFreeColorIndex(in tracks: [TrackData]) -> Int {
        let palette = VintageTheme.trackColors.count
        let used = Set(tracks.map { ((($0.colorIndex % palette) + palette) % palette) })
        for i in 0..<palette where !used.contains(i) { return i }
        return tracks.count % palette
    }

    // MARK: - Track-Struktur (identitätsbasiert, v1.12.18)
    //
    // Strukturoperationen arbeiten mit `TrackPlacement` (Pattern + Track-Instanz +
    // Position) statt mit JSON-Kopien und einem gemeinsamen Index:
    //   - Undo/Redo setzt DIESELBE TrackData-Instanz wieder ein. Ältere Undo-Einträge,
    //     die auf deren LaneData/TrackData zielen (ModelWriter), bleiben gültig.
    //   - Jedes Pattern trägt seine eigene Position — Patterns mit unterschiedlicher
    //     Track-Zahl verrutschen nicht mehr gegeneinander.
    //   - Entfernen sucht per Identität (===), nie per gemerktem Index.
    //   - Ein Placement wirkt nur, solange sein Pattern noch Teil von `patterns` ist
    //     (nach Pattern-Paste/Load ist es wirkungslos statt falsch).

    final class TrackRemoval {
        var channel: InstrumentRack.TakenLoop?
        let instruments = InstrumentRemoval()
    }

    /// Ein Track an seiner Position in genau einem Pattern. Der erste Eintrag hält die Instrumente der Gruppe.
    struct TrackPlacement {
        let removal = TrackRemoval()
        let pattern: Pattern
        let track:   TrackData
        let index:   Int
    }

    private func makeTrack(for pattern: Pattern, kind: LaneKind,
                           audioLoopChannel: UUID? = nil, ordinal: Int? = nil,
                           row: UUID, strings s: Str) -> TrackData {
        // v1.9.1 (Slice A): monotoner Ordnungszähler statt count+1 —
        // verhindert doppelte „Track N"-Namen nach Löschungen.
        // Zähler ausgeschöpft (R28c-07): kleinste freie Nummer statt doppelter Namen.
        // Audio-Loop-Zeilen geben eine gemeinsame Nummer vor (R28e-01).
        let n = ordinal ?? pattern.ordinalForNewTrack
        pattern.nextTrackOrdinal = min(Pattern.maxTrackOrdinal, pattern.nextTrackOrdinal + 1)
        let lane = LaneData(stepCount: kind == .midi ? 1 : 16, kind: kind)
        if kind == .midi {
            // Neue MIDI-Spur (v1.20.93): Schleife von vier Takten in der Taktart des Patterns.
            lane.stepLengthNumerator = min(MIDITime.maxLoopSixteenths, 4 * pattern.timeSignature.sixteenthsPerBar)
            lane.stepLengthDenominator = 1
        }
        let td = TrackData(name: audioLoopChannel != nil ? s.audioLoopTrackName(n)
                                 : s.trackName(n),
                           midiChannel: min(n, 16),
                           row: row,
                           colorIndex: firstFreeColorIndex(in: pattern.tracks),
                           lane: lane)
        if let ch = audioLoopChannel { td.output = .audioLoop(ch) }
        return td
    }

    /// Neue Audio-Loop-Spur in allen Patterns mit eigenem Audio-Loop-Kanal (v1.15.0). Der
    /// Kanal gehört der Zeile: alle Patterns spielen denselben Loop; Mute je Pattern.
    @discardableResult
    func addAudioLoopTrack() -> [TrackPlacement] {
        guard canGrowTracks else { return [] }
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        let n = audioLoopOrdinal(strings: s)
        guard let channel = rack.addAudioLoopChannel(name: s.audioLoopTrackName(n)) else { return [] }
        let row = UUID()
        let set = patterns.map { p in
            TrackPlacement(pattern: p, track: makeTrack(for: p, kind: .step, audioLoopChannel: channel,
                                                        ordinal: n, row: row, strings: s),
                           index: p.tracks.count)
        }
        insertPlacements(set)
        selectLoopTarget(channel)
        return set
    }

    /// Nummer einer neuen Audio-Loop-Zeile (R28e-01): der Zähler des aktiven Patterns, solange
    /// der Name weder im Rack noch in einem Pattern vorkommt, sonst die kleinste freie Nummer
    /// über Rack und alle Patterns. Kanal und Spuren aller Patterns tragen denselben Namen.
    private func audioLoopOrdinal(strings s: Str) -> Int {
        var taken = Set(rack.channels.map(\.name))
        for p in patterns { for t in p.tracks { taken.insert(t.name) } }
        let preferred = editedPattern.ordinalForNewTrack
        if !taken.contains(s.audioLoopTrackName(preferred)) { return preferred }
        var n = 1
        while taken.contains(s.audioLoopTrackName(n)) { n += 1 }
        return n
    }

    /// Mit Undo: Spuren UND der eigens angelegte Kanal werden gemeinsam entfernt bzw.
    /// wiederhergestellt (Codex M3) — Identität und Material bleiben im Undo-Eintrag erhalten.
    func addAudioLoopTrackUndoable(actionName: String) {
        registerStructureUndo(addAudioLoopTrack(), inserted: true, actionName: actionName)
    }

    /// Erst nach erfolgreichem Lesen eine neue Zeile anlegen. Ihr Struktur-Undo
    /// bewahrt das geladene Material zusammen mit dem Kanal auf.
    func importAsNewLoop(_ url: URL, action: String, done: @escaping (AudioLoopFileIO.ImportError?) -> Void) {
        let document = documentEpoch, sr = rack.loopSampleRate ?? 48_000
        let tempo = bpm, quarters = timeSignature.quartersPerBar
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = AudioLoopFileIO.load(url, sampleRate: sr, bpm: tempo, quartersPerBar: quarters)
            DispatchQueue.main.async {
                guard let self, self.documentEpoch == document else { done(.busy); return }
                guard (self.rack.loopSampleRate ?? 48_000) == sr, self.bpm == tempo,
                      self.timeSignature.quartersPerBar == quarters else { done(.busy); return }
                switch result {
                case .failure(let error): done(error)
                case .success(let material):
                    let placements = self.addAudioLoopTrack()
                    guard let id = placements.first?.track.instrumentID else { done(.budget); return }
                    guard self.rack.exchangeLoop(id, expected: nil, with: material, keepUndo: false) else {
                        self.removePlacements(placements, deleting: false)
                        done(.busy); return
                    }
                    self.registerStructureUndo(placements, inserted: true, actionName: action)
                    done(nil)
                }
            }
        }
    }

    func loopPatterns(_ channel: UUID) -> [Int] {
        patterns.indices.filter { i in patterns[i].tracks.contains { $0.isAudioLoop && $0.instrumentID == channel } }
    }

    func setPatternLoopMute(row: UUID, pattern: Int, channel: UUID, muted: Bool, action: String) {
        guard patterns.indices.contains(pattern),
              let track = patterns[pattern].tracks.first(where: { $0.row == row && $0.isAudioLoop && $0.instrumentID == channel }),
              track.isMuted != muted else { return }
        func set(_ t: TrackData, _ value: Bool) {
            ModelWriter().apply(.setMuted(trackID: t.id, old: t.isMuted, new: value), to: t)
        }
        set(track, muted)
        if let um = undoManager {
            registerReversibleUndo(um: um, target: track, actionName: action,
                                   forward: { set($0, muted) }, backward: { set($0, !muted) })
        }
    }

    // MARK: Loop-Material als Dokumentbefehl (v1.15.2, Codex M2)
    //
    // Vertrag: Kanal-Einstellungen eines Loops (Länge, Eingang, Mithören, Gate, Ausgleich)
    // folgen dem Kanalvertrag wie Fader/Panorama — kein Dokument-Undo. Material-Operationen
    // (Löschen, letzten Durchlauf zurücknehmen) laufen über den Dokument-UndoManager und sind
    // versionsgebunden: Undo/Redo greift nur, solange der Kanal noch genau den Speicher trägt,
    // den der Befehl hinterlassen hat. Aufnahme selbst ist Transport, kein Dokumentbefehl.

    func clearAudioLoopUndoable(_ channel: UUID, actionName: String) {
        guard let old = rack.clearLoop(channel) else { return }
        registerLoopExchange(channel, before: old, after: nil, keepUndo: false, actionName: actionName)
    }

    /// Audiodatei in die Loop-Spur laden (v1.20.33). Seit v1.20.35 (Codex LR-08/09): Lesen und
    /// Umrechnen im Hintergrund, Einsetzen auf Main nur, wenn der Kanal noch dasselbe Material
    /// trägt und ruht; Undo stellt Material und Kanaleinstellungen (Takte, Verkürzung) wieder her.
    /// `done(nil)` = geladen.
    func importAudioLoopUndoable(_ channel: UUID, url: URL, actionName: String,
                                 done: @escaping (AudioLoopFileIO.ImportError?) -> Void = { _ in }) {
        guard let core = rack.loopCore(for: channel), core.isQuiescent else { done(.busy); return }
        let sr = rack.loopSampleRate ?? 48_000
        let bpm = bpm, q = timeSignature.quartersPerBar
        let before = rack.loopMaterial(channel)
        // Material-, Aufnahme- und Belegungsstand beim Start (Codex R2-02/R3): auch eine Aufnahme
        // in einen leeren, schon angelegten Speicher (gleiche Identität) zählt.
        let serial = core.takeSerial, version = core.materialVersion, occ = core.occupancyEpoch
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = AudioLoopFileIO.load(url, sampleRate: sr, bpm: bpm, quartersPerBar: q)
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .failure(let e): done(e)
                case .success(let st):
                    // Seit dem Start nichts aufgenommen (jede Aufnahme bindet eine Kopie, die
                    // Identität ändert sich, Codex R2-02) und dieselbe Ausgaberate.
                    guard let settingsBefore = self.rack.channel(channel)?.audioLoop,
                          let now = self.rack.loopCore(for: channel), now === core, now.isQuiescent,
                          now.takeSerial == serial, now.materialVersion == version, now.occupancyEpoch == occ,
                          self.rack.loopMaterial(channel) === before,
                          (self.rack.loopSampleRate ?? 48_000) == sr,
                          self.rack.exchangeLoop(channel, expected: before, with: st, keepUndo: false),
                          let settingsAfter = self.rack.channel(channel)?.audioLoop
                    else { done(.busy); return }
                    self.hasUnsavedChanges = true
                    if let um = self.undoManager {
                        registerReversibleUndo(um: um, target: self, actionName: actionName,
                            forward: { e in
                                if e.rack.exchangeLoop(channel, expected: before, with: st, keepUndo: false) {
                                    e.rack.setAudioLoopSettings(settingsAfter, for: channel)
                                }
                            },
                            backward: { e in
                                if e.rack.exchangeLoop(channel, expected: st, with: before, keepUndo: false) {
                                    e.rack.setAudioLoopSettings(settingsBefore, for: channel)
                                }
                            })
                    }
                    done(nil)
                }
            }
        }
    }

    /// Aufnahme als Dokumentschritt (v1.20.37; Revisionen ab v1.20.38, Codex R2-01). Jede
    /// Aufnahme schreibt in eine Kopie des vorherigen Materials (`AudioLoopController.setRecording`),
    /// beide Stände bleiben danach unverändert: Undo tauscht `after` gegen `before`, Redo zurück —
    /// über beliebig viele Aufnahmen, solange das Speicherbudget die Stände hält. Versionsgebunden
    /// über die Identität: nur wenn der Kanal noch genau den erwarteten Stand trägt.
    func registerLoopTake(_ channel: UUID, before: AudioLoopStorage?, after: AudioLoopStorage) {
        hasUnsavedChanges = true
        loopTakeRegistrations &+= 1
        guard let um = undoManager else { return }
        registerReversibleUndo(um: um, target: self, actionName: strings.undoLoopTake,
                               forward: { e in e.rack.exchangeLoop(channel, expected: before, with: after, keepUndo: false) },
                               backward: { e in e.rack.exchangeLoop(channel, expected: after, with: before, keepUndo: false) })
    }

    func undoAudioLoopPassUndoable(_ channel: UUID, actionName: String) {
        guard let swap = rack.undoLoop(channel) else { return }
        registerLoopExchange(channel, before: swap.old, after: swap.new, keepUndo: true, actionName: actionName)
    }

    private func registerLoopExchange(_ channel: UUID, before: AudioLoopStorage?, after: AudioLoopStorage?,
                                      keepUndo: Bool, actionName: String) {
        hasUnsavedChanges = true
        guard let um = undoManager else { return }
        registerReversibleUndo(um: um, target: self, actionName: actionName,
                               forward: { e in e.rack.exchangeLoop(channel, expected: before, with: after, keepUndo: keepUndo) },
                               backward: { e in e.rack.exchangeLoop(channel, expected: after, with: before, keepUndo: keepUndo) })
    }

    /// Audio-Loop-Spur scharf schalten bzw. Aufnahme beenden (Klick oder Taste R). Ohne
    /// Angabe: die zuletzt bediente Audio-Loop-Spur, sonst die erste im aktuellen Pattern.
    /// Taste R (Stephan 25.11.): Spur im Fokus ist eine MIDI-Spur → deren Aufnahme ein/aus wie
    /// die Aufnahmetaste im Spurkopf; sonst wie bisher der Audio-Loop.
    func toggleRecordingForFocus() {
        if let id = stepSelection.laneFocus.trackID, let t = linearMIDITrack(id) {   // lineare Spur im Fokus (R11c-10)
            if let ch = t.instrumentID, rack.isFrozen(ch) { frozenChannelNeeded(ch) }
            midiRecorder.toggle(t.id, actionName: strings.undoMIDIRecording, regionName: strings.midiRecordingName)
            return
        }
        if let id = stepSelection.laneFocus.trackID {
            var track = recordableTrack(id)
            // Über die Zeile nur, solange der Editor dem spielenden Pattern folgt (Fokus über einen Patternwechsel);
            // eine Spur eines nur gezeigten Patterns nimmt nicht auf (Entscheidung Stephan 14.12.2026, Plan A1).
            if track == nil, editorFollowsPlayback,
               let row = patterns.lazy.flatMap(\.tracks).first(where: { $0.id == id })?.row {
                track = currentPattern.tracks.first { $0.row == row }
            }
            if track == nil, let shown = self.track(withID: id), shown.lane.kind == .midi || shown.isAudioLoop {
                showTransportHint(strings.recordOnlyPlayingPattern); return
            }
            if let t = track, t.lane.kind == .midi {
                if case .instrument(let ch) = t.output, rack.isFrozen(ch) { frozenChannelNeeded(ch) }
                midiRecorder.toggle(t.id, actionName: strings.undoMIDIRecording, regionName: strings.midiRecordingName)
                return
            }
            if let t = track, t.isAudioLoop { loopRecordKey(t); return }
        }
        if let t = lastAudioLoopTrack.flatMap({ id in currentPattern.tracks.first { $0.id == id } })
            ?? currentPattern.tracks.first(where: { $0.isAudioLoop }) { loopRecordKey(t); return }
        toggleAudioLoopRecording()
    }

    /// Spur, die aufnehmen darf (Plan A1, Entscheidung Stephan: nur was spielt; Codex 96-1…3): eine lineare MIDI-Spur,
    /// im Song jede Spur, die ein Abschnitt tatsächlich spielt (auch aus einem anderen Pattern als dem Basispattern),
    /// sonst eine Spur des spielenden Patterns. Spuren eines nur gezeigten Patterns nicht.
    /// Spuren, die im aktiven Song irgendwo spielen. Zwischengespeichert je Song und Spurbestand (Codex 99): die scharfe
    /// MIDI-Spur fragt im 20-ms-Abholen, ein Neuaufbau des Arrangements je Abfrage wäre zu teuer. Der Schlüssel trägt
    /// je Spur ihre Zeile und die Dokumentepoche (Codex 100): eine geladene Datei mit gleichen Spur-IDs, aber vertauschten
    /// Zeilen spielt andere Spuren.
    func songTrackIDs() -> Set<UUID> {
        let token = patterns.map { $0.tracks.flatMap { [$0.id, $0.row] } }
        let ps = playSong
        if let c = songTrackIDCache, c.song == ps, c.epoch == documentEpoch, c.token == token { return c.ids }
        let ids = Set(playbackLayout().cells.flatMap { $0.map(\.trackID) })
        songTrackIDCache = (ps, documentEpoch, token, ids)
        return ids
    }

    func recordableTrack(_ id: UUID) -> TrackData? {
        if let t = linearMIDITrack(id) { return t }
        // Wiedergabefassung (Codex 109-5): ein rein lineares Arrangement spielt keine Pattern-Spur.
        if playSong.isActive {
            guard songTrackIDs().contains(id) else { return nil }
            return track(withID: id)
        }
        return currentPattern.tracks.first { $0.id == id }
    }

    func toggleAudioLoopRecording(_ td: TrackData? = nil, punchIn: UInt64 = 0) {
        guard let track = td ?? lastAudioLoopTrack.flatMap({ id in currentPattern.tracks.first { $0.id == id } })
                ?? currentPattern.tracks.first(where: { $0.isAudioLoop }),
              let ch = track.instrumentID, let core = rack.loopCore(for: ch) else { return }
        let active = core.isRecordRequested || core.state == .recording
        // Diagnose (v1.20.470, Stephan: Aufnahme schaltet sich von selbst an und aus): jeder Umschaltwunsch mit Herkunft.
        rack.diagnostics.event("loopRecToggle", ["track": track.name, "on": !active, "punch": punchIn != 0,
                                                "via": rack.diagnostics.isRecording
                                                    ? Thread.callStackSymbols.dropFirst().prefix(4).map { String($0.suffix(70)) } : []])
        // Einschalten nur auf einer Spur, die spielt (Codex 96-2, 109-5: der Kanal ist zwischen Patterns geteilt; ein rein
        // lineares Arrangement spielt keine). Ausschalten geht immer (Codex 110-5).
        if !active, recordableTrack(track.id) == nil { showTransportHint(strings.recordOnlyPlayingPattern); return }
        selectLoopTarget(ch)
        lastAudioLoopTrack = track.id
        // Loop-Aufnahme rechnet mit der Taktlänge des Patterns (Codex R77-01): nicht in Songs mit eigener Abschnittstaktart.
        if !active, !loopRecordingFitsPlayback { showTransportHint(strings.loopOwnMeter); return }
        if !active { core.setPunch(in: punchIn) }      // 0 = am Takt wie bisher (Looper Schritt 3)
        rack.setLoopRecording(!active, for: ch, bpm: bpm, quartersPerBar: timeSignature.quartersPerBar,
                              pedalUnit: punchIn != 0 && !core.hasMaterial ? timeSignature.denominator : 0)
        refreshMetronomeArm()
    }


    /// Hängt in allen Patterns einen neuen leeren Track an.
    @discardableResult
    func addTrack(kind: LaneKind = .step) -> [TrackPlacement] {
        guard canGrowTracks else { return [] }
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        let row = UUID()
        let set = patterns.map { p in
            TrackPlacement(pattern: p, track: makeTrack(for: p, kind: kind, row: row, strings: s),
                           index: p.tracks.count)
        }
        insertPlacements(set)
        return set
    }

    /// Neue leere Spur direkt nach der Zeile der Spur `index` (aktuelles Pattern), in allen
    /// Patterns; ein Pattern ohne diese Zeile bekommt sie an derselben Nummer.
    @discardableResult
    func insertTrack(after index: Int, kind: LaneKind = .step) -> [TrackPlacement] {
        guard canGrowTracks else { return [] }
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        let anchor = editedPattern.tracks.indices.contains(index) ? editedPattern.tracks[index].row : nil
        let row = UUID()
        let set = patterns.map { p in
            let at = anchor.flatMap { a in p.tracks.firstIndex { $0.row == a } }.map { $0 + 1 }
                ?? min(index + 1, p.tracks.count)
            return TrackPlacement(pattern: p, track: makeTrack(for: p, kind: kind, row: row, strings: s),
                                  index: at)
        }
        insertPlacements(set)
        return set
    }

    /// Dupliziert die Zeile der Spur `index` (aktuelles Pattern) in allen Patterns, die sie
    /// haben; die Kopien bilden eine neue Zeile direkt darunter.
    @discardableResult
    func duplicateTrack(at index: Int) -> [TrackPlacement] {
        guard canGrowTracks, let row = row(at: index) else { return [] }
        let originals = patterns.flatMap(\.tracks).filter { $0.row == row && $0.isAudioLoop }
        let ids = Set(originals.compactMap(\.instrumentID))
        guard rack.channels.count + ids.count <= InstrumentRack.maxChannels,
              ids.allSatisfy({ rack.channel($0)?.audioLoop != nil && rack.loopCore(for: $0)?.isQuiescent == true })
        else { return [] }
        var copies: [UUID: UUID] = [:]
        for id in ids {
            guard let c = rack.channel(id), let dup = rack.duplicateChannel(id, name: c.name + " 2") else {
                for created in copies.values { rack.removeChannel(created) }
                showTransportHint(strings.loopImportReason(.budget))
                return []
            }
            copies[id] = dup
        }
        let newRow = UUID()
        let set = patterns.compactMap { p -> TrackPlacement? in
            guard let i = p.tracks.firstIndex(where: { $0.row == row }) else { return nil }
            let copy = p.tracks[i].freshCopy()
            if copy.isAudioLoop, let id = copy.instrumentID, let dup = copies[id] { copy.output = .audioLoop(dup) }
            copy.row = newRow
            copy.name = p.tracks[i].name + " 2"
            return TrackPlacement(pattern: p, track: copy, index: i + 1)
        }
        insertPlacements(set)
        return set
    }

    /// Entfernt die Zeile der Spur `index` (aktuelles Pattern) aus allen Patterns, die sie haben. Seit v1.20.439 auch
    /// die letzte: ein Projekt darf ganz ohne Step-Spuren auskommen (reine Audio-/MIDI-Projekte), leere Patterns spielen
    /// still. Rückgabe: die entfernten Instanzen samt Position.
    @discardableResult
    func removeTrack(at index: Int) -> [TrackPlacement] {
        guard let row = row(at: index) else { return [] }
        return removeRows([row])
    }

    /// Die Arrangement-Zeile muss im gerade editierten Pattern nicht vorkommen.
    /// Aufsteigende Indizes je Pattern ergeben beim Einsetzen die alte Reihenfolge.
    private func removeRows(_ rows: Set<UUID>) -> [TrackPlacement] {
        let set = patterns.flatMap { p in
            p.tracks.enumerated().compactMap { i, t in
                rows.contains(t.row) ? TrackPlacement(pattern: p, track: t, index: i) : nil
            }
        }
        guard removePlacements(set) else { return [] }
        return set
    }

    /// Setzt Tracks an ihrer Position ein (Add/Insert/Duplicate und Undo von Remove).
    func insertPlacements(_ set: [TrackPlacement]) {
        let restore = set.compactMap { $0.removal.channel }
        guard rack.channels.count + restore.count + (set.first?.removal.instruments.count ?? 0) <= InstrumentRack.maxChannels else {
            showTransportHint(strings.mixerAuxRackFull)
            return
        }
        let restoresInstruments = (set.first?.removal.instruments.count ?? 0) > 0
        if let first = set.first, !first.removal.instruments.restore(self) { return }
        // Rückwärts einsetzen, da sich die Indizes beim Entnehmen verschoben haben.
        for taken in restore.reversed() { rack.putAudioLoopChannel(taken) }
        for item in set { item.removal.channel = nil }
        withStructureTransaction {
            for p in set where patterns.contains(where: { $0 === p.pattern }) {
                guard !p.pattern.tracks.contains(where: { $0 === p.track }) else { continue }
                let at = max(0, min(p.index, p.pattern.tracks.count))
                p.pattern.tracks.insert(p.track, at: at)
            }
        }
        structureDidChange()
        if restoresInstruments { refreshInstrumentStart() }
    }

    /// Entfernt Tracks per Identität (Remove und Undo von Add/Insert/Duplicate).
    @discardableResult
    func removePlacements(_ set: [TrackPlacement], deleting: Bool = true) -> Bool {
        guard let first = set.first else { return false }
        let removed = Set(set.map { ObjectIdentifier($0.track) })
        var remaining = Set(patterns.flatMap(\.tracks).filter {
            $0.isAudioLoop && !removed.contains(ObjectIdentifier($0))
        }.compactMap(\.instrumentID))
        // Alte Projekte konnten mehrere Zeilen auf denselben Loop legen. Nur der letzte Besitzer nimmt ihn mit.
        let owners = set.filter { item in
            guard item.track.isAudioLoop, let id = item.track.instrumentID, rack.channel(id)?.audioLoop != nil,
                  patterns.contains(where: { $0 === item.pattern }), item.pattern.tracks.contains(where: { $0 === item.track })
            else { return false }
            return remaining.insert(id).inserted
        }
        guard owners.allSatisfy({ rack.loopCore(for: $0.track.instrumentID)?.isQuiescent == true }) else {
            showTransportHint(strings.loopImportReason(.busy))
            return false
        }
        let instruments = first.removal.instruments
        if deleting {
            instruments.prepare(self, tracks: set.compactMap { item in
                guard patterns.contains(where: { $0 === item.pattern }),
                      item.pattern.tracks.contains(where: { $0 === item.track }) else { return nil }
                return item.track
            })
        }
        for owner in owners { if let id = owner.track.instrumentID { rack.loops.settleTake(id) } }
        withStructureTransaction {
            for p in set where patterns.contains(where: { $0 === p.pattern }) {
                guard let at = p.pattern.tracks.firstIndex(where: { $0 === p.track }) else { continue }
                vmCache[p.track.id]?.lastFiredNotes = []   // nur Anzeige; Offs kommen aus dem Notenbuch (A6)
                p.pattern.tracks.remove(at: at)
            }
        }
        pruneVMCache(keeping: Set(patterns.flatMap { $0.tracks.map(\.id) }))
        for owner in owners {
            guard let id = owner.track.instrumentID else { continue }
            owner.removal.channel = rack.takeAudioLoopChannel(id)
        }
        if deleting { instruments.take(self) }
        if instruments.count > 0 { refreshInstrumentStart() }
        structureDidChange()
        return true
    }

    /// Zeile der Spur `index` im aktuellen Pattern.
    func row(at index: Int) -> UUID? {
        editedPattern.tracks.indices.contains(index) ? editedPattern.tracks[index].row : nil
    }

    /// Alle Spuren einer Zeile über alle Patterns.
    func tracks(inRow row: UUID) -> [TrackData] {
        patterns.compactMap { p in p.tracks.first { $0.row == row } }
    }

    // MARK: Eigenschaften der Zeile (v1.20.85)
    //
    // Stephan: „wenn ich jetzt in Pattern A die Drums auf ein AU Instrument leite, wird das für
    // Pattern B nicht übernommen“ → Ausgang (mit MIDI-Kanal), Name und Farbe gehören zur Zeile,
    // wie eine Spur in Logic. Alle Spuren der Zeile ändern sich zugleich, ein Undo-Schritt.
    // Steps, Länge, Skala, Drum-Zuordnung bleiben je Pattern.

    /// Die Spur und alle Spuren derselben Zeile in den anderen Patterns, die gleich heißen und
    /// dieselbe Spurart haben. Ältere KI-Projekte teilten Zeilen nach Position („Kick“ in A,
    /// „Bass“ in B): die bleiben so getrennt.
    func rowMates(of td: TrackData) -> [TrackData] {
        let name = td.name.lowercased()
        let mates = tracks(inRow: td.row).filter { $0 === td || ($0.lane.kind == td.lane.kind && $0.name.lowercased() == name) }
        return mates.contains { $0 === td } ? mates : [td] + mates
    }

    /// Setzt einen Wert in allen Spuren der Zeile; Undo stellt jede Spur auf ihren alten Wert.
    func changeRow<V: Equatable>(of td: TrackData, actionName: String,
                                 get: @escaping (TrackData) -> V, set: @escaping (TrackData, V) -> Void, to new: V) {
        let mates = rowMates(of: td).filter { get($0) != new }
        guard !mates.isEmpty else { return }
        let olds = mates.map(get)
        for t in mates { set(t, new); t.changed.send() }
        if let um = undoManager {
            registerReversibleUndo(um: um, target: self, actionName: actionName,
                forward: { _ in for t in mates { set(t, new); t.changed.send() } },
                backward: { _ in for (t, v) in zip(mates, olds) { set(t, v); t.changed.send() } })
        }
    }

    /// Pattern umbenennen (v1.20.480, Clip-Menü im Arrangement), mit Undo. Leerer Name = Buchstabe.
    func renamePatternUndoable(_ index: Int, to name: String, actionName: String) {
        guard patterns.indices.contains(index) else { return }
        let p = patterns[index]
        let new = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = new.isEmpty ? Pattern.slotNames[index] : String(new.prefix(40))
        let old = p.name
        guard old != value else { return }
        p.name = value
        songState.objectWillChange.send()                         // Arrangement zeigt die Namen der Clips
        if let um = undoManager {
            registerReversibleUndo(um: um, target: self, actionName: actionName,
                forward: { e in p.name = value; e.songState.objectWillChange.send() },
                backward: { e in p.name = old; e.songState.objectWillChange.send() })
        }
    }

    func renameRow(of td: TrackData, to name: String) {
        changeRow(of: td, actionName: ModelCommand.setName(trackID: td.id, old: td.name, new: name).undoActionName,
                  get: { $0.name }, set: { $0.name = $1 }, to: name)
    }

    struct TrackColorValue: Equatable { var index: Int; var custom: String? }
    func setRowColor(of td: TrackData, index: Int, custom: String?) {
        changeRow(of: td, actionName: ModelCommand.setTrackColorIndex(trackID: td.id, old: td.colorIndex, new: index).undoActionName,
                  get: { TrackColorValue(index: $0.colorIndex, custom: $0.customColor) },
                  set: { $0.colorIndex = $1.index; $0.customColor = $1.custom },
                  to: TrackColorValue(index: index, custom: custom))
    }

    /// Sucht eine Spur per UUID über alle Patterns.
    func track(withID id: UUID) -> TrackData? {
        for p in patterns { if let t = p.tracks.first(where: { $0.id == id }) { return t } }
        return linearMIDI.tracks.first { $0.id == id }     // lineare Spur (Meldungen, R11a-14)
    }

    /// Bricht eine laufende Drag-Session ab, wenn sich das Modell unter ihr ändert
    /// (Struktur, Patternwechsel, Load/New). Siehe InteractionController.cancelActiveSession.
    func cancelInteractionSession() {
        interactionController.cancelActiveSession(resolveTrack: { [unowned self] in self.track(withID: $0) })
        _midiRecorder?.structureDidChange()
    }

    /// Gemeinsamer Abschluss jeder Strukturmutation (Main).
    ///
    /// Im Playback genügt der neue Snapshot: er trägt die Runtime-Bindung jedes Tracks
    /// (Slot + Epoche). Bestehende Tracks behalten ihren Cursor, neue starten frisch,
    /// entfernte geben ihren Slot frei — ohne Mailbox und ohne Versatz zum Snapshot.
    private func structureDidChange() {
        cancelInteractionSession()
        hasUnsavedChanges = true
        // Positionsbasiertes Learn-Ziel ist nach einer Strukturänderung nicht mehr belastbar.
        learnTarget = nil
        parameterLearnStructureDidChange()
        // MainView-ForEach rendert nur bei engine.objectWillChange (Pattern.tracks ist
        // @Published auf Pattern, nicht auf der Engine).
        objectWillChange.send()
        guard isPlaying else { return }
        // v1.20.7: Playheads hängen an der Track-Identität — bestehende Spuren leuchten weiter,
        // eine neue Spur beginnt dunkel, eine entfernte verliert ihren Playhead über
        // `pruneVMCache`. Kein globales Dunkelschalten mehr (Codex GUI-P04).
        publishSnapshot()
    }

    // MARK: Undo-fähige Strukturoperationen (einziger Aufrufweg aus Views)

    private func registerStructureUndo(_ set: [TrackPlacement], inserted: Bool, actionName: String, ownsInstrument: Bool = false) {
        guard let um = undoManager, !set.isEmpty else { return }
        if ownsInstrument, let first = set.first { first.removal.instruments.createdChannel = first.track.instrumentID }
        let insert: (SequencerEngine) -> Void = { $0.insertPlacements(set) }
        let remove: (SequencerEngine) -> Void = { $0.removePlacements(set, deleting: !inserted || ownsInstrument) }
        registerReversibleUndo(um: um, target: self, actionName: actionName,
                               forward:  inserted ? insert : remove,
                               backward: inserted ? remove : insert)
    }

    func addTrackUndoable(kind: LaneKind, actionName: String) {
        registerStructureUndo(addTrack(kind: kind), inserted: true, actionName: actionName)
    }

    /// Neue Zeile in allen Patterns; `configure` richtet jede neue Instanz vor dem Einsetzen ein, damit Einrichtung und
    /// Einfügen ein Undo-Schritt sind (v1.20.231, Region als Zyklus). Rückgabe: die neue Zeile, nil ohne Platz.
    @discardableResult
    func addTrackUndoable(kind: LaneKind, actionName: String, ownsInstrument: Bool = false, configure: (Pattern, TrackData) -> Void) -> UUID? {
        guard canGrowTracks else { return nil }
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        let row = UUID()
        let set = patterns.map { p -> TrackPlacement in
            let t = makeTrack(for: p, kind: kind, row: row, strings: s)
            configure(p, t)
            return TrackPlacement(pattern: p, track: t, index: p.tracks.count)
        }
        insertPlacements(set)
        registerStructureUndo(set, inserted: true, actionName: actionName, ownsInstrument: ownsInstrument)
        return row
    }
    func insertTrackUndoable(after index: Int, kind: LaneKind, actionName: String) {
        registerStructureUndo(insertTrack(after: index, kind: kind), inserted: true,
                              actionName: actionName)
    }
    func duplicateTrackUndoable(at index: Int, actionName: String) {
        registerStructureUndo(duplicateTrack(at: index), inserted: true, actionName: actionName)
    }
    func removeLoopChannelUndoable(_ id: UUID, actionName: String) {
        let set = patterns.flatMap { p in
            p.tracks.enumerated().compactMap { i, t in
                t.output == .audioLoop(id) ? TrackPlacement(pattern: p, track: t, index: i) : nil
            }
        }
        guard !set.isEmpty, removePlacements(set) else { return }
        registerStructureUndo(set, inserted: false, actionName: actionName)
    }

    func removeRowsUndoable(_ rows: Set<UUID>, actionName: String) {
        registerStructureUndo(removeRows(rows), inserted: false, actionName: actionName)
    }

    func removeTrackUndoable(at index: Int, actionName: String) {
        registerStructureUndo(removeTrack(at: index), inserted: false, actionName: actionName)
    }

    // MARK: Strukturtransaktion (v1.17.7, Codex A17-07)

    /// Tiefe laufender Strukturtransaktionen; währenddessen bauen die `$tracks`-Senken die
    /// Abos nicht je Pattern neu auf, sondern einmal am Ende.
    private var structureTransactionDepth = 0
    private var structureRebuildPending = false

    /// Führt mehrere Strukturänderungen aus und baut die Abos danach genau einmal neu auf.
    private func withStructureTransaction(_ body: () -> Void) {
        structureTransactionDepth += 1
        body()
        structureTransactionDepth -= 1
        guard structureTransactionDepth == 0, structureRebuildPending else { return }
        structureRebuildPending = false
        rebuildAllTrackSubs(for: patterns)
    }

    #if DEBUG
    /// Tests: Abo-Neuaufbauten seit Erzeugung.
    private(set) var _subscriptionRebuilds = 0
    #endif

    // MARK: Zeilen verschieben und einklappen (v1.17.3, Identität v1.17.7)

    /// Reihenfolge der Spuren eines Patterns (Instanzen). Verschieben wird als Vorher/Nachher
    /// je Pattern erfasst und identitätsgebunden angewendet; Undo setzt den Vorher-Stand
    /// ein — exakt invers, auch bei unterschiedlich langen Patterns (Codex A17-05).
    struct TrackOrder {
        let pattern: Pattern
        let tracks: [TrackData]
    }

    /// Setzt die Reihenfolgen in einer Transaktion (nur Patterns des Dokuments).
    func applyTrackOrders(_ orders: [TrackOrder]) {
        withStructureTransaction {
            for o in orders where patterns.contains(where: { $0 === o.pattern })
                && !o.pattern.tracks.elementsEqual(o.tracks, by: ===) {
                o.pattern.tracks = o.tracks
            }
        }
        structureDidChange()
    }

    /// Vorher/Nachher für „Spur `from` nach `to`" (Nummern im aktuellen Pattern), über die
    /// Zeile (v1.18.6): in jedem Pattern, das die Zeile hat, kommt sie vor die erste Zeile, die
    /// im aktuellen Pattern nach dem Verschieben unter ihr liegt und dort vorkommt — sonst
    /// ans Ende. Andere Patterns bleiben unberührt. nil = keine Bewegung.
    /// Hinweis: die neue Zeile 0 bestimmt die Länge eines Patterns ohne Song.
    func trackMovePlan(from: Int, to: Int) -> (before: [TrackOrder], after: [TrackOrder])? {
        let n = editedPattern.tracks.count
        guard from != to, from >= 0, from < n, to >= 0, to < n else { return nil }
        var order = editedPattern.tracks.map(\.row)
        let row = order.remove(at: from)
        order.insert(row, at: to)
        let below = Array(order[(to + 1)...])
        var before: [TrackOrder] = [], after: [TrackOrder] = []
        for p in patterns {
            guard let i = p.tracks.firstIndex(where: { $0.row == row }) else { continue }
            var t = p.tracks
            let moved = t.remove(at: i)
            let at = below.lazy.compactMap { r in t.firstIndex { $0.row == r } }.first ?? t.count
            t.insert(moved, at: at)
            guard !t.elementsEqual(p.tracks, by: ===) else { continue }
            before.append(TrackOrder(pattern: p, tracks: p.tracks))
            after.append(TrackOrder(pattern: p, tracks: t))
        }
        return (before, after)
    }

    /// Verschieben ohne Undo (Tests, interne Aufrufer).
    @discardableResult
    func moveTrack(from: Int, to: Int) -> Bool {
        guard let plan = trackMovePlan(from: from, to: to) else { return false }
        applyTrackOrders(plan.after)
        return true
    }

    func moveTrackUndoable(from: Int, to: Int, actionName: String) {
        guard let plan = trackMovePlan(from: from, to: to) else { return }
        applyTrackOrders(plan.after)
        guard let um = undoManager else { return }
        let before = plan.before, after = plan.after
        registerReversibleUndo(um: um, target: self, actionName: actionName,
                               forward:  { $0.applyTrackOrders(after) },
                               backward: { $0.applyTrackOrders(before) })
    }

    /// Verschiebt die Spur mit `id` (aktuelles Pattern) an die Position von `targetID`.
    func moveTrackUndoable(id: UUID, onto targetID: UUID, actionName: String) {
        guard let from = editedPattern.tracks.firstIndex(where: { $0.id == id }),
              let to = editedPattern.tracks.firstIndex(where: { $0.id == targetID }) else { return }
        moveTrackUndoable(from: from, to: to, actionName: actionName)
    }

    /// Zielzeile, wenn die Zeile `from` in die Lücke `gap` kommt (0 = über der ersten Zeile,
    /// `count` = unter der letzten); nil, wenn sich nichts bewegt.
    static func moveDestination(from: Int, gap: Int, count: Int) -> Int? {
        guard from >= 0, from < count, gap >= 0, gap <= count else { return nil }
        let to = gap > from ? gap - 1 : gap
        return to == from ? nil : to
    }

    /// Ziehen im Spurkopf: die Spur `id` kommt in die Lücke `gap`.
    func moveTrackUndoable(id: UUID, toGap gap: Int, actionName: String) {
        guard let from = editedPattern.tracks.firstIndex(where: { $0.id == id }),
              let to = Self.moveDestination(from: from, gap: gap, count: editedPattern.tracks.count)
        else { return }
        moveTrackUndoable(from: from, to: to, actionName: actionName)
    }

    /// Ein- oder Ausklappen einer Spur-Instanz (Ansicht, kein Playback-Snapshot, A17-08).
    struct CollapseChange {
        let track: TrackData
        let collapsed: Bool
    }

    /// Setzt die Ansichtszustände je Instanz. Nur Ansichtssignal (`viewChanged`) — die
    /// Senken der Engine (Snapshot bei Playback) reagieren darauf nicht.
    func applyCollapse(_ changes: [CollapseChange]) {
        for c in changes where c.track.isCollapsed != c.collapsed {
            c.track.isCollapsed = c.collapsed
            c.track.viewChanged.send()
        }
        hasUnsavedChanges = true       // Teil des Presets
        scheduleLaneShapes()           // eingeklappte Spuren zählen nicht zur Scrollbreite
    }

    /// Mit Undo: der alte Zustand jeder betroffenen Instanz wird gemerkt (Codex A17-06).
    func setTrackCollapsedUndoable(at index: Int, _ collapsed: Bool, actionName: String) {
        guard index >= 0, index < editedPattern.tracks.count,
              editedPattern.tracks[index].isCollapsed != collapsed else { return }
        let tracks = tracks(inRow: editedPattern.tracks[index].row)
        let before = tracks.map { CollapseChange(track: $0, collapsed: $0.isCollapsed) }
        let after = tracks.map { CollapseChange(track: $0, collapsed: collapsed) }
        applyCollapse(after)
        guard let um = undoManager else { return }
        registerReversibleUndo(um: um, target: self, actionName: actionName,
                               forward:  { $0.applyCollapse(after) },
                               backward: { $0.applyCollapse(before) })
    }

    /// Ersetzt das Pattern bei `idx` (Pattern-Paste und dessen Undo). Die abgelöste
    /// Pattern-Instanz bleibt im Undo-Eintrag am Leben und wird beim Undo unverändert
    /// wieder eingesetzt.
    func setPattern(at idx: Int, to new: Pattern) {
        guard patterns.indices.contains(idx), patterns[idx] !== new else { return }
        cancelInteractionSession()
        for td in patterns[idx].tracks {
            vmCache[td.id]?.lastFiredNotes = []          // nur Anzeige; Offs kommen aus dem Notenbuch (A6)
        }
        patterns[idx] = new   // $patterns → rebuildAllTrackSubs (emittierter Wert)
        pruneVMCache(keeping: Set(patterns.flatMap { $0.tracks.map(\.id) }))
        hasUnsavedChanges = true
        learnTarget = nil
        guard isPlaying else { return }
        // Die Tracks des neuen Patterns haben eigene Identitäten → eigene Slots/Epochen,
        // der Tick-Thread startet sie frisch. (Betrifft auch ein vorgemerktes Pattern.)
        // Playheads der ersetzten Tracks entfernt `pruneVMCache` oben.
        publishSnapshot()
    }

    /// Pattern-Platz neu belegen — KI-Assistent, Pattern einsetzen und deren Undo/Redo. Ab v1.20.65
    /// (Entscheidung Stephan, Codex R20-03) nur unter Besitz des ruhenden Transports: Tausch, Wahl
    /// (`select`) und (EXT) Vorbereitung der nächsten Sitzung in einem Besitz. Sonst false.
    @discardableResult
    func installPattern(_ p: Pattern, at slot: Int, select: Bool = false, prepare: (() -> Void)? = nil,
                        removal: InstrumentRemoval = InstrumentRemoval(), restoring: Bool = false) -> Bool {
        guard patterns.indices.contains(slot) else { return false }
        // Ein Pattern-Tausch darf die letzte Referenz eines Loop-Kanals nicht beseitigen.
        let others = patterns.indices.filter { $0 != slot }.flatMap { patterns[$0].tracks }
        var owners = Set((others + p.tracks).filter(\.isAudioLoop).compactMap(\.instrumentID))
        var recovered: [TrackData] = []
        for track in patterns[slot].tracks where track.isAudioLoop {
            guard let id = track.instrumentID, owners.insert(id).inserted, rack.channel(id)?.audioLoop != nil else { continue }
            let copy = track.freshCopy()
            if p.tracks.contains(where: { $0.row == track.row }) { copy.row = UUID() }
            copy.isMuted = true
            recovered.append(copy)
        }
        guard recovered.isEmpty || p.tracks.count + recovered.count <= Self.maxTracksPerPattern else { return false }
        var installed = false
        func swap() {
            if restoring {
                guard removal.restore(self) else { return }
            } else {
                removal.prepare(self, tracks: patterns[slot].tracks)
            }
            if !recovered.isEmpty { p.tracks.append(contentsOf: recovered) }
            prepare?()                       // z. B. Kanäle des Assistenten, im selben Besitz (R26-01)
            setPattern(at: slot, to: p)
            if !restoring { removal.take(self) }
            installed = true
            if select, currentPatternIndex != slot { applyPatternSwitch(slot) }
            if select { showPattern(slot) }          // ausdrückliche Wahl zeigt das Ziel (Codex 96-6)
            syncMeter()
            revalidateLoopRecording()        // ein getauschtes Pattern kann den Loop-Kanal nicht mehr spielen (Codex 143)
            publishSnapshot()
        }
        guard ownsQuiescentTransport || !isPlaying else { return false }
        return withQuiescentTransport(rearmExternal: true, swap) && installed
    }

    /// Pattern einsetzen (⌘V). false: abgelehnt (Wiedergabe läuft, startet oder stoppt).
    @discardableResult
    func replacePatternUndoable(at idx: Int, with new: Pattern, actionName: String,
                                select: Bool = false, prepare: (() -> Void)? = nil) -> Bool {
        guard patterns.indices.contains(idx) else { return false }
        let old = patterns[idx]
        let removal = InstrumentRemoval()
        guard installPattern(new, at: idx, select: select, prepare: prepare, removal: removal) else { return false }
        guard let um = undoManager else { return true }
        registerReversibleUndo(um: um, target: self, actionName: actionName, tag: .quiet,
                               forward:  { $0.installPattern(new, at: idx, removal: removal) },
                               backward: { $0.installPattern(old, at: idx, removal: removal, restoring: true) })
        return true
    }

    // Note Preview state — methods → SequencerEngine+MIDILearn.swift.
    var previewChannel: Int  = 1
    var previewRoute:   Int  = -1
    var previewEpoch:   UInt32 = 0
    var previewNotes:  [Int] = []
    /// Ausgang der Drag-Vorhörnoten (R25-01).
    var previewOutput: MIDIEndpointRef = 0

    // MARK: - Preset I/O + Clipboard
    // Stored properties; all methods → SequencerEngine+PresetIO.swift.
    // Serialization, file panels, and bookmark logic → PresetManager.swift.

    /// Handles encode/decode, file panels, and recent-files bookmark management.
    let presetManager = PresetManager()   // internal: zugänglich für Extensions in anderen Dateien (E1b)

    // currentPresetURL, hasUnsavedChanges, recentFiles, clipboard, stepClipboard —
    // delegiert an presetEditorState (Pre-Lane Slice C). Computed-Property-Accessors
    // stehen weiter oben in der Klassendefinition.
}

// MARK: - AdvanceRuntimeSource

extension SequencerEngine: AdvanceRuntimeSource {
    // advanceRuntime(_:snap:) ist in der Hauptklasse implementiert (MARK: Step sequencing).
    // Die Protocol-Konformität macht die Funktion für Tests erreichbar
    // (@testable import VintageSequencer) und dokumentiert die testbare
    // Schnittstelle formal. Kein Behavior-Change — der Produktionspfad
    // in advanceSteps() ruft weiterhin self.advanceRuntime(...) direkt auf.
}

// MARK: - Interner Clock-Tick

extension SequencerEngine {
    /// Ein 24-PPQ-Tick der ClockSource (Clock-Thread). Ausführung: `TickKernel.clockTick`.
    /// Tests: mit dem Token der laufenden Aktivierung (wie die ClockSource dieses Laufs).
    @discardableResult
    func clockTick(at timestamp: MIDITimeStamp) -> ClockReply { kernel.clockTick(token: kernel.word().activation, at: timestamp) }
    #if DEBUG
    /// Prüfstand (Codex 39 B4): die echte Clock läuft, liefert aber keine Ticks; der Test treibt `clockTick` mit
    /// vorgegebenen Zeiten durch dieselbe Produktionslogik.
    func _detachClockSource() { audioClock.onTick = { _, _ in .rejected } }
    var _songPlanPulses: [Int] { songPlanner.plan.map(\.pulse) }
    #endif
}
