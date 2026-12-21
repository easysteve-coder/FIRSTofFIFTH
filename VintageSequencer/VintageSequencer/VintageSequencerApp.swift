import SwiftUI
import AppKit

// Handles "Unsaved changes?" when the window closes.
final class AppDelegate: NSObject, NSApplicationDelegate {
    var engine: SequencerEngine? {
        didSet { openPending() }
    }
    /// Im Finder geöffnete Projekte, bevor das Fenster die Engine übergeben hat (Start per Doppelklick).
    private var pendingOpen: URL?

    /// Doppelklick auf eine `.fof`-Datei (oder „Öffnen mit“): Projekt laden, bei ungesicherten
    /// Änderungen wie ⌘O nachfragen. Nur die erste Datei — FoF hat ein Projekt zur Zeit.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        pendingOpen = url
        openPending()
    }

    private func openPending() {
        guard let engine, let url = pendingOpen else { return }
        pendingOpen = nil
        engine.openProject(at: url)
    }
    private var mouseMonitor: Any?
    /// Einmaliger Freibrief nach dem Abschluss der Aufnahme: das erneute Beenden wartet nicht noch einmal,
    /// auch wenn die Zeitgrenze erreicht wurde (sonst Schleife alle 5 s).
    private var recordingsSettled = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        HangWatchdog.shared.start()
        // Resign text-field focus whenever the user clicks anywhere outside a text field.
        // The click event is NOT consumed — the target view still receives it normally.
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            if let window = NSApp.keyWindow,
               let hit = window.contentView?.hitTest(
                   window.contentView!.convert(event.locationInWindow, from: nil)),
               !(hit is NSTextField), !(hit is NSTextView) {
                // Ein aktives Textfeld wird über seinen Feld-Editor (NSTextView) getroffen;
                // ein Klick hinein darf die Bearbeitung nicht beenden.
                window.makeFirstResponder(nil)
            }
            return event
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let m = mouseMonitor { NSEvent.removeMonitor(m); mouseMonitor = nil }
    }

    /// Beenden nach dem geordneten MIDI-Abbau. Hängt er (ein Tick kehrt nicht zurück), endet der
    /// Prozess nach 3 s trotzdem — ohne Abbau unter einem laufenden Tick; das System räumt auf.
    private static func shutdownThenQuit(_ engine: SequencerEngine, _ app: NSApplication) {
        // Antwort immer erst nach der Rückgabe von `.terminateLater` (R24-01): auch ein sofort
        // fertiger Abbau antwortet im nächsten Main-Durchlauf. Genau eine Antwort.
        var replied = false
        func reply() {
            DispatchQueue.main.async {
                guard !replied else { return }
                replied = true
                app.reply(toApplicationShouldTerminate: true)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { reply() }
        engine.shutdownMIDI { reply() }
    }

    /// Beenden wartet auf den Abschluss einer Performance-Aufnahme (genau ein Warten).
    private var performanceStopping = false

    /// Abgelehntes Beenden immer mit Grund (v1.20.316): nach der Rückgabe an AppKit, nicht im Beenden-Aufruf.
    private static func refuseQuit(_ reason: String) {
        HangWatchdog.mark("Beenden abgelehnt: \(reason)")
        DispatchQueue.main.async {
            let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
            let alert = NSAlert()
            alert.messageText = s.quitRefusedTitle
            alert.informativeText = reason
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let engine else { return .terminateNow }
        HangWatchdog.mark("Beenden angefordert")
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        // Laufende Performance-Aufnahme: erst anhalten und übernehmen, dann fragt der Speichern-Dialog mit ihr (R36-04).
        // Genau ein Warten; bleibt die Aufnahme offen (Stopp hängt), endet das Beenden ohne neuen Anlauf (R37, R36-04).
        // Ein Beenden zur Zeit: solange das erste auf die Aufnahme wartet, wird kein zweites fortgesetzt (R38-04).
        guard !performanceStopping else { engine.showTransportHint(s.quitWaitingPerformance, beep: false); return .terminateCancel }
        if engine.performance.recording {
            performanceStopping = true
            engine.stop()
            func retry(_ n: Int) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    if engine.performance.recording, n > 0 { retry(n - 1); return }
                    self?.performanceStopping = false
                    if !engine.performance.recording { sender.terminate(nil) } else { Self.refuseQuit(s.quitRefusedPerformance) }
                }
            }
            retry(100)
            return .terminateCancel
        }
        engine.flushAutomationSessions(keepOpen: false)    // Automationsdurchgänge zählen für die Frage (R19-05)
        // Laufende Aufnahme der linearen Spuren erst abschließen (Takes geschrieben und eingesetzt), dann das
        // Beenden neu anstoßen — so fragt der Speichern-Dialog mit den neuen Regionen (R9d-04).
        let settled = recordingsSettled
        recordingsSettled = false                       // gilt nur für genau diesen Durchlauf
        if engine.rack.linear.isRecording, !settled {
            // Ein zweites Beenden während des Abschließens wird verworfen (`settle` läuft einmal, R9e-06).
            let started = engine.rack.linear.settle { [weak self] ok in
                // „Abbrechen“ in der Rückfrage ist die Entscheidung des Nutzers: keine zweite Meldung.
                guard ok || engine.confirmUnsettledRecording() else { return }
                self?.recordingsSettled = true
                sender.terminate(nil)
            }
            engine.showTransportHint(s.quitWaitingRecording, beep: !started)
            return .terminateCancel
        }
        // Ab v1.20.68 (Codex R23-03): erst Speichern klären, dann MIDI geordnet abbauen
        // (Note-offs/0xFC über gültige Anschlüsse), dann beenden.
        func quitAfterMIDI() -> NSApplication.TerminateReply {
            // Grenze des Beendens (R9i-03): keine Aufnahme, die nicht ausdrücklich bestätigt ist.
            if engine.rack.linear.busyBeyondAccepted { Self.refuseQuit(s.quitRefusedRecording); return .terminateCancel }
            if engine.performance.recording { Self.refuseQuit(s.quitRefusedPerformance); return .terminateCancel }
            Self.shutdownThenQuit(engine, sender)
            return .terminateLater
        }
        guard engine.hasUnsavedChanges else { return quitAfterMIDI() }
        // Die Frage gilt für den jetzigen Stand: kommt währenddessen eine Performance dazu, wird nicht beendet (R38-04).
        let performances = engine.performanceRegistrations
        let alert = NSAlert()
        alert.messageText     = s.unsavedTitle
        alert.informativeText = s.unsavedMessage
        alert.addButton(withTitle: s.save)
        alert.addButton(withTitle: s.discard)
        alert.addButton(withTitle: s.cancel)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            // Speichern läuft asynchron (v1.16.1): beenden erst nach dem Schreiben.
            engine.savePreset { ok in
                // Während des Speicherns neu aufgenommen: nicht beenden (R9g-01). Fehlgeschlagenes Schreiben meldet
                // das Speichern selbst, Abbrechen im Dialog ist die Entscheidung des Nutzers; sonst mit Grund.
                let reason: String? = !ok ? nil
                    : engine.rack.linear.busyBeyondAccepted ? s.quitRefusedRecording
                    : engine.performance.recording ? s.quitRefusedPerformance
                    : engine.performanceRegistrations != performances ? s.quitRefusedNewPerformance
                    : engine.hasUnsavedChanges ? s.quitRefusedChangedWhileSaving : nil
                guard ok, reason == nil else {
                    DispatchQueue.main.async { sender.reply(toApplicationShouldTerminate: false) }   // nach der Rückgabe (R24-01)
                    if let reason { Self.refuseQuit(reason) }
                    return
                }
                Self.shutdownThenQuit(engine, sender)
            }
            return .terminateLater
        case .alertSecondButtonReturn:
            guard engine.performanceRegistrations == performances else { Self.refuseQuit(s.quitRefusedNewPerformance); return .terminateCancel }
            return quitAfterMIDI()
        default:
            return .terminateCancel
        }
    }
}

// AppStorage doesn't bind directly inside .commands — use small View wrappers.
private struct TooltipToggleItem: View {
    @AppStorage("showTooltips") private var showTooltips: Bool   = true
    @AppStorage("appLanguage")  private var lang:         String = "en"
    private var s: Str { Str(lang) }
    var body: some View {
        Toggle(s.showTooltips, isOn: $showTooltips)
            .keyboardShortcut("T", modifiers: [.command, .option])
    }
}

private struct MuteMenuItem: View {
    @ObservedObject var track: TrackViewModel
    let number: Int
    @AppStorage("appLanguage") private var lang: String = "en"
    var body: some View {
        Button(Str(lang).muteMenuItem(number, isMuted: track.data.isMuted)) {
            ModelWriter().apply(.setMuted(trackID: track.data.id,
                                          old: track.data.isMuted,
                                          new: !track.data.isMuted),
                                to: track.data, undoManager: nil)
        }
        // Kürzel ⌥1…⌥9 nur für die ersten neun Spuren: `Character("10")` ist kein
        // einzelnes Zeichen und bricht beim Menüaufbau ab.
        .modifier(OptionDigitShortcut(number: number))
    }
}

/// ⌥1…⌥9 (ab macOS 12: ohne die optionale `keyboardShortcut(_:)`-Variante aus 12.3).
private struct OptionDigitShortcut: ViewModifier {
    let number: Int
    func body(content: Content) -> some View {
        if number <= 9 {
            content.keyboardShortcut(KeyEquivalent(Character(String(number))), modifiers: .option)
        } else {
            content
        }
    }
}

/// Hilfe-Menü: Audio-Diagnose (v1.13.14). Beobachtet nur das Diagnose-Objekt.
private struct DiagnosticsMenuItems: View {
    @ObservedObject var diagnostics: AudioDiagnostics
    @AppStorage("appLanguage") private var lang: String = "en"
    private var s: Str { Str(lang) }
    var body: some View {
        Toggle(s.diagnosticsRecord, isOn: Binding(get: { diagnostics.isRecording },
                                                  set: { _ in diagnostics.toggle() }))
        Button(s.diagnosticsMark) { diagnostics.mark() }
            .keyboardShortcut("m", modifiers: [.command, .option])
            .disabled(!diagnostics.isRecording)
        Button(s.diagnosticsReveal) { diagnostics.revealInFinder() }
    }
}

private struct LanguageToggleItem: View {
    @AppStorage("appLanguage") private var lang: String = "en"
    private var s: Str { Str(lang) }
    var body: some View {
        Button(s.languageToggle) { lang = lang == "en" ? "de" : "en" }
            .keyboardShortcut("L", modifiers: [.command, .option])
    }
}

@main
struct VintageSequencerApp: App {
    @StateObject private var engine     = SequencerEngine()
    @StateObject private var notesStore = NotesStore()
    @AppStorage(MixerWindowController.detachedKey) private var mixerDetached = false
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @AppStorage("appLanguage") private var lang: String = "en"
    private var s: Str { Str(lang) }

    init() {
        // Vor allem anderen: Einstellungen aus dem früheren Sandbox-Ordner (v1.20.26).
        SandboxMigration.run()
        _ = LayoutDiag.on
        // Überlagernde Rollbalken auch mit Maus (v1.20.476): Feste Rollbalken nehmen Platz weg; in den verschachtelten
        // Scrollansichten des Arrangements schaukeln sie sich gegenseitig auf (Endlosschleife im Layout, iMac mit Maus).
        // Nur Vorgabe: eine ausdrückliche Systemeinstellung „Immer“ bleibt.
        UserDefaults.standard.register(defaults: ["AppleShowScrollBars": "WhenScrolling"])
    }

    private static var repeatedShortcut: Bool {
        guard let event = NSApp.currentEvent, event.type == .keyDown else { return false }
        return event.isARepeat
    }

    var body: some Scene {
        WindowGroup("FIRSTofFIFTH") {
            MainView()
                // Anfangsgröße des Fensters (statt `defaultSize`, das es erst ab macOS 13 gibt).
                .frame(idealWidth: 1200, idealHeight: 700)
                // Erster Start: fast bildschirmfüllend; danach die gespeicherte Größe.
                .background(MainWindowFrame())
                .environmentObject(notesStore)
                .environmentObject(engine)
                .environment(\.documentUndo, engine.documentUndo)
                .environmentObject(engine.transportState)
                .environmentObject(engine.presetEditorState)
                .environmentObject(engine.midiLearnState)
                .environmentObject(engine.stepSelection)
                .environmentObject(engine.playbackDisplay)
                .environmentObject(engine.scrollState)
                .environmentObject(engine.stepWidthState)
                .environmentObject(engine.viewportController)
                .environmentObject(engine.interactionController)
                .environmentObject(engine.clockDiagnostics)
                .environmentObject(engine.midi)
                .preferredColorScheme(.dark)
                .onAppear {
                    // Startdokument im Modus des Schalters (§.405), vor einer wartenden Datei aus dem Finder.
                    engine.prepareLaunchDocument()
                    appDelegate.engine = engine
                    engine.rack.diagnostics.resumeIfEnabled()
                    // Trigger lazy init of CursorController — installs
                    // Combine subscription + NSEvent flagsChanged monitor.
                    _ = engine.cursorController
                    #if DEBUG
                    // Diagnose-Tracker einmalig initialisieren.
                    // Aktivierung im Debugger: EngineChangeTracker.shared.isEnabled = true
                    //                         BodyRunCounter.shared.isEnabled = true
                    EngineChangeTracker.shared.start(engine: engine)
                    #endif
                }
        }
        // Geöffnete Dateien kommen über `AppDelegate.application(_:open:)` ins vorhandene
        // Fenster; die Szene selbst nimmt keine an, sonst öffnete SwiftUI ein zweites Fenster.
        .handlesExternalEvents(matching: [])
        .commands {
            // Remove "New Window" from File menu — single-window app
            CommandGroup(replacing: .newItem) {
                Button(s.newProjectMenuItem) { engine.newProject() }
                    .keyboardShortcut("n", modifiers: .command)
            }

            // Rückgängig/Wiederholen über den Projektverlauf mit Transportvertrag (v1.20.65).
            CommandGroup(replacing: .undoRedo) {
                UndoMenuItems(document: engine.documentUndo, state: engine.documentUndo.menuState, s: s)
            }

            // Einträge im vorhandenen Menü „Darstellung" statt eines zweiten „View"-Menüs.
            CommandGroup(before: .toolbar) {
                AreaControls(state: engine.workspaceState, menu: true)
                Divider()
                TooltipToggleItem()
                LanguageToggleItem()
                Divider()
            }

            CommandGroup(after: .help) {
                Divider()
                DiagnosticsMenuItems(diagnostics: engine.rack.diagnostics)
            }

            // Fenster → Mixer im eigenen Fenster (v1.20.365).
            CommandGroup(before: .windowArrangement) {
                Button(mixerDetached ? s.mixerDockBack : s.mixerOwnWindow) {
                    engine.workspaceState.restoreWorkArea()
                    mixerDetached.toggle()
                    UserDefaults.standard.set(true, forKey: "showMixer")
                }
                // Controller-Zuweisungen (v1.20.453).
                Button(s.controllerMenuItem) {
                    ControllerWindowController.shared.show(engine: engine,
                                                           lang: UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
                }
                .keyboardShortcut("k", modifiers: [.command, .option])
                Divider()
            }

            // App-Menü → Einstellungen … (⌘,)
            CommandGroup(replacing: .appSettings) {
                Button(s.settingsMenuItem) {
                    NotificationCenter.default.post(name: .fofOpenSettings, object: nil)
                }
                .keyboardShortcut(",", modifiers: .command)
            }

            // File → Open / Open Recent  (after Neu, before Save — standard macOS order)
            // Note: CommandGroupPlacement has no .openItem member; .after(.newItem) is correct.
            CommandGroup(after: .newItem) {
                Button(s.openPreset) { engine.loadPreset() }
                    .keyboardShortcut("o", modifiers: .command)
                if !engine.recentFiles.isEmpty {
                    Menu(s.openRecent) {
                        ForEach(engine.recentFiles, id: \.self) { url in
                            Button(url.deletingPathExtension().lastPathComponent) {
                                engine.openProject(at: url)   // Rückfrage und Aufnahmeabschluss wie ⌘O (R9f-01)
                            }
                        }
                        Divider()
                        Button(s.clearRecent) { engine.clearRecentFiles() }
                    }
                }
            }

            // File → Save / Save As  (macOS-standard position: saveItem group)
            CommandGroup(replacing: .saveItem) {
                Button(s.savePresetInPlace) { engine.savePresetInPlace() }
                    .keyboardShortcut("s", modifiers: .command)
                Button(s.saveAsPreset) { engine.savePreset() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                Divider()
                // Total Recall (v1.20.78)
                Button(s.versionSaveMenu) { engine.saveVersion(title: s.versionManual) }
                    .keyboardShortcut("s", modifiers: [.command, .option])
                Button(s.versionsMenu) { VersionsPanel.shared.open(engine: engine, s: s) }
                Divider()
                Button(s.bounceMenu) { engine.showBounce(s) }
                    .keyboardShortcut("b", modifiers: .command)
                Button(s.logicExportMenu) { engine.exportForLogicInteractive() }
                Button(s.dawExportMenu) { engine.exportDAWprojectInteractive() }
                Button(s.dawImportMenu) { engine.importDAWprojectInteractive() }
            }

            // Regionen der linearen Spuren (v1.20.447, Plan kleine DAW Schritt 3).
            CommandMenu(s.regionMenu) {
                RegionCommandItems(engine: engine, selection: engine.regionSelection, s: s, shortcuts: true)
                Divider()
                AudioToolMenu(engine: engine, s: s, selection: engine.regionSelection)
            }

            CommandMenu("Sequencer") {
                Button(engine.isPlaying ? s.stopMenuItem : s.playMenuItem) {
                    guard !Self.repeatedShortcut else { return }
                    engine.isPlaying ? engine.stop() : engine.play()
                }
                .keyboardShortcut(.space, modifiers: [])

                Button(s.recordMenuItem) {
                    if !Self.repeatedShortcut { engine.toggleRecordingForFocus() }
                }
                    .keyboardShortcut("r", modifiers: [])

                Divider()

                ForEach(0..<9, id: \.self) { i in
                    Button(s.patternMenuItem(Pattern.slotNames[i])) {
                        engine.switchPattern(i)
                    }
                    .keyboardShortcut(KeyEquivalent(Character(String(i + 1))),
                                      modifiers: .command)
                }
                Menu(s.patternMenuMore) {
                    ForEach(9..<Pattern.slotNames.count, id: \.self) { i in
                        Button(s.patternMenuItem(Pattern.slotNames[i])) { engine.switchPattern(i) }
                    }
                }

                Divider()

                // Eigene Blatt-View je Spur: beobachtet das TrackViewModel, damit die
                // Beschriftung dem Mute-Zustand folgt (engine.objectWillChange feuert bei
                // Mute bewusst nicht).
                ForEach(Array(engine.editedPattern.tracks.enumerated()), id: \.element.id) { i, td in
                    MuteMenuItem(track: engine.viewModel(for: td), number: i + 1)
                }

                Divider()

                Button(s.copyPattern) { engine.copyCurrentPattern() }
                    .keyboardShortcut("c", modifiers: [.command, .option])

                Button(s.pastePattern) { engine.pasteToCurrentPattern() }
                    .keyboardShortcut("v", modifiers: [.command, .option])
                    .disabled(engine.clipboard == nil)
            }
        }
    }
}
