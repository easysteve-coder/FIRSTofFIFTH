import Foundation
import AVFoundation
import AppKit
import CoreAudioKit
import SwiftUI
import Atomics
import os

// MARK: - PluginLifecycle (v1.18.5, Codex A17-10 — Zerlegung des Racks, Schritt 5)
//
// Was ein Plug-in vom Laden bis zum Entfernen braucht, ohne Kanäle oder Engine zu kennen:
// Laden (nur out-of-process), Klangzustand lesen/setzen, Host-Takt-Bindung samt Bestätigung
// nach dem Verdrahten und nach Engine-Starts (A17-09), Render-Observer (Übergabe an den
// Audio-Thread) und Editorfenster. Das Rack entscheidet, wann was geschieht, und hält Knoten,
// Warteschlangen und Belegung; der Lebenszyklus hält nur die Fenster. Nur Main — bis auf die
// Render-Observer, die auf dem Audio-Thread laufen (dort nur Warteschlange und Schedule-Blöcke).

final class PluginLifecycle {

    private let hostSync: HostSync
    private let recorder: AudioDiagnostics

    init(hostSync: HostSync, recorder: AudioDiagnostics) {
        self.hostSync = hostSync
        self.recorder = recorder
    }

    static let hostTicksPerSecond: Double = {
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
        return 1_000_000_000.0 * Double(tb.denom) / Double(tb.numer)
    }()

    // MARK: Laden

    /// Ladezeiten der Plug-ins im Systemprotokoll (v1.20.149, Kategorie „load“, nur Main): Anlegen im
    /// Hilfsprozess, Wartezeit bis Main, Zustand, Einhängen, Parameterbaum. Lesbar mit
    /// `log show --predicate 'subsystem == "com.firstoffifth.sequencer" AND category == "load"'`.
    static let loadLog = Logger(subsystem: "com.firstoffifth.sequencer", category: "load")

    /// Stoppuhr für die Ladezeiten (Millisekunden seit dem letzten Abschnitt).
    struct LoadClock {
        private var last = DispatchTime.now().uptimeNanoseconds
        let start = DispatchTime.now().uptimeNanoseconds
        mutating func lap() -> Int {
            let now = DispatchTime.now().uptimeNanoseconds
            defer { last = now }
            return Int((now - last) / 1_000_000)
        }
        var total: Int { Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000) }
    }

    #if DEBUG
    /// Ersetzt das Laden von Plug-ins: der Test bekommt den Abschluss und ruft ihn selbst auf.
    var _instantiateOverride: ((PluginRef, @escaping (AVAudioUnit?) -> Void) -> Void)?
    #endif

    /// Lädt ein Plug-in; der Abschluss kommt auf Main (nil = nicht ladbar).
    func instantiate(_ ref: PluginRef, completion: @escaping (AVAudioUnit?) -> Void) {
        #if DEBUG
        if let override = _instantiateOverride { override(ref, completion); return }
        #endif
        var d = ref.componentDescription
        // Nicht installiert (v1.20.106): sofort „fehlt“, ohne Auftrag an den Hilfsprozess. Unter
        // macOS 12 kam auf einen solchen Auftrag keine Antwort, und alle späteren Plug-ins des
        // Projekts warteten dahinter (iMac, Projekt mit fehlendem UADx Lion 68).
        guard Self.isInstalled(&d) else {
            recorder.event("loadError", ["plugin": ref.name, "error": "not installed"])
            DispatchQueue.main.async { completion(nil) }
            return
        }
        // Standard: im Hilfsprozess von macOS (ein Absturz des Plug-ins reißt FoF nicht mit).
        // Je Plug-in einstellbar im eigenen Prozess (v1.20.110): kein Prozessaustausch je
        // Audioblock, dafür stürzt FoF mit, wenn das Plug-in abstürzt.
        let inProcess = Self.runsInProcess(ref)
        recorder.event("load", ["plugin": ref.name, "inProcess": inProcess])
        let job = LoadJob(description: d, ref: ref, inProcess: inProcess, completion: completion)
        if inProcess { start(job, onDone: nil); return }
        helperQueue.append(job)
        pumpHelperQueue()
    }

    // MARK: Laden im Hilfsprozess der Reihe nach (v1.20.151)
    //
    // macOS legt Plug-ins im Hilfsprozess nacheinander an. Stieß FoF alle Plug-ins eines Projekts
    // zugleich an, war der Hilfsprozess beim Setzen des Klangzustands (`fullState`, synchron) noch
    // mit dem nächsten Anlegen beschäftigt: jedes Setzen wartete die Zeitgrenze von 1 s ab und
    // blockierte Main (iMac, 9 Instrumente + 16 Effekte: 10 × 1000 ms). Jetzt genau ein Auftrag
    // zur Zeit: der nächste beginnt erst, wenn der Abschluss des vorigen (Zustand, Einhängen im
    // Rack) gelaufen ist. Antwortet ein Auftrag nicht, geht es nach `helperLoadTimeout` weiter.

    private struct LoadJob {
        let description: AudioComponentDescription
        let ref: PluginRef
        let inProcess: Bool
        let completion: (AVAudioUnit?) -> Void
    }
    private var helperQueue: [LoadJob] = []
    private var helperBusy = false
    private var helperJob = 0
    static var helperLoadTimeout: TimeInterval = 30
    /// Aufträge, die noch auf den Hilfsprozess warten (Tests, Diagnose).
    var waitingHelperLoads: Int { helperQueue.count }

    #if DEBUG
    /// Ersetzt `AVAudioUnit.instantiate` (Tests der Reihenfolge); Abschluss auf beliebigem Thread.
    var _instantiateBackend: ((AudioComponentDescription, @escaping (AVAudioUnit?) -> Void) -> Void)?
    #endif

    private func pumpHelperQueue() {
        guard !helperBusy, !helperQueue.isEmpty else { return }
        let job = helperQueue.removeFirst()
        helperBusy = true
        helperJob &+= 1
        let mine = helperJob
        let release: (Bool) -> Void = { [weak self] timedOut in
            guard let self, self.helperJob == mine, self.helperBusy else { return }
            if timedOut { Self.loadLog.notice("timeout \(job.ref.name, privacy: .public): next load starts") }
            self.helperBusy = false
            self.pumpHelperQueue()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.helperLoadTimeout) { release(true) }
        start(job, onDone: { release(false) })
    }

    private func start(_ job: LoadJob, onDone: (() -> Void)?) {
        let requested = DispatchTime.now().uptimeNanoseconds
        let finish: (AVAudioUnit?, Error?) -> Void = { [weak self] unit, error in
            let created = DispatchTime.now().uptimeNanoseconds
            DispatchQueue.main.async {
                let now = DispatchTime.now().uptimeNanoseconds
                Self.loadLog.notice("""
                    instantiate \(job.ref.name, privacy: .public) ok=\(unit != nil) inProcess=\(job.inProcess) \
                    create=\((created - requested) / 1_000_000)ms mainWait=\((now - created) / 1_000_000)ms
                    """)
                if let error {
                    self?.recorder.event("loadError", ["plugin": job.ref.name, "error": "\(error)"])
                }
                job.completion(unit)          // Rack setzt hier Zustand und hängt ein
                onDone?()
            }
        }
        #if DEBUG
        if let backend = _instantiateBackend { backend(job.description) { finish($0, nil) }; return }
        #endif
        AVAudioUnit.instantiate(with: job.description, options: job.inProcess ? [] : .loadOutOfProcess) { unit, error in
            finish(unit, error)
        }
    }

    /// Plug-ins, die im eigenen Prozess laden (je Rechner, `componentKey`; v1.20.110).
    static let inProcessKey = "pluginsInProcess"
    static func runsInProcess(_ ref: PluginRef) -> Bool {
        (UserDefaults.standard.stringArray(forKey: inProcessKey) ?? []).contains(ref.componentKey)
    }
    static func setRunsInProcess(_ on: Bool, _ ref: PluginRef) {
        var set = Set(UserDefaults.standard.stringArray(forKey: inProcessKey) ?? [])
        if on { set.insert(ref.componentKey) } else { set.remove(ref.componentKey) }
        UserDefaults.standard.set(set.sorted(), forKey: inProcessKey)
    }

    /// Ist eine Komponente mit genau diesem Typ, Subtyp und Hersteller auf diesem Rechner registriert?
    static func isInstalled(_ d: inout AudioComponentDescription) -> Bool {
        d.componentFlags = 0; d.componentFlagsMask = 0
        return AudioComponentFindNext(nil, &d) != nil
    }

    // MARK: Klangzustand

    static func stateData(of unit: AVAudioUnit) -> Data? {
        guard let state = unit.auAudioUnit.fullState else { return nil }
        return try? PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0)
    }

    /// Katalogklang als JUCE-Plug-in-Zustand (v1.20.148): ersetzt nur `jucePluginState` im Zustand der
    /// Audio Unit. false, wenn das Plug-in diesen Eintrag nicht führt (kein JUCE-Plug-in).
    @discardableResult
    static func applyPluginState(_ data: Data, to unit: AVAudioUnit) -> Bool {
        guard var dict = unit.auAudioUnit.fullState, dict["jucePluginState"] != nil else { return false }
        dict["jucePluginState"] = data
        unit.auAudioUnit.fullState = dict
        return true
    }

    static func restoreState(_ data: Data?, into unit: AVAudioUnit) {
        guard let data,
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              var dict = plist as? [String: Any] else { return }
        // Apple-Sampler (v1.18.16): Samplepfade eines anderen Rechners auf freigegebene Ordner.
        if AppleSampler.isSampler(unit.audioComponentDescription) { dict = AppleSampler.relocate(dict) }
        unit.auAudioUnit.fullState = dict
    }

    // MARK: Host-Takt (v1.17.6, Codex A17-09)

    /// Setzt die Host-Blöcke eines Plug-ins einmal je Installation (vor dem Einhängen in die
    /// Engine, damit sie beim Anlegen der Renderressourcen feststehen). Die Bindung ist neu je
    /// Installation; Blöcke und Render-Observer halten sie stark. Ob der Renderpfad die Blöcke
    /// nutzt, zeigen ihre Zähler (Diagnose `hostCalls`).
    func bindHost(_ unit: AVAudioUnit, queue: Unmanaged<AUEventQueue>) -> HostBinding {
        let binding = HostBinding()
        let q = queue.takeUnretainedValue()           // stark gefangen: lebt so lange wie die Blöcke
        let (music, transport) = hostSync.blocks(binding: binding, advance: { q.latencyAdvance })
        unit.auAudioUnit.musicalContextBlock = music
        unit.auAudioUnit.transportStateBlock = transport
        binding.install = { [weak unit] in
            guard let au = unit?.auAudioUnit else { return }
            au.musicalContextBlock = music
            au.transportStateBlock = transport
        }
        return binding
    }

    /// Zweiter, fester Installationspunkt: nach dem Verdrahten (Renderressourcen stehen).
    /// Beobachtet im Volllauf: ein ausgelagertes Instrument rief vor dem Einhängen gesetzte
    /// Blöcke nicht auf (Nutzungszähler 0, Effekt daneben versorgt).
    func confirm(_ binding: HostBinding?, _ unit: AVAudioUnit) {
        guard let binding else { return }
        if unit.auAudioUnit.musicalContextBlock == nil || unit.auAudioUnit.transportStateBlock == nil {
            binding.install?()
            recorder.event("hostBlocksInstalledAfterWiring", ["unit": unit.name])
        }
    }

    /// Nach jedem Lebenszyklus-Ereignis der Engine (Neuverdrahten, Start, Neustart): Befund
    /// v1.17.10 — ein ausgelagertes Instrument verlor die Blöcke beim Neustart der Engine.
    /// Gesetzt wird nur, wenn der Getter leer ist — dieselbe Bindung, vermerkt in der Diagnose.
    func reaffirm(_ binding: HostBinding, _ unit: AVAudioUnit, force: Bool = false) {
        let au = unit.auAudioUnit
        guard force || au.musicalContextBlock == nil || au.transportStateBlock == nil else { return }
        binding.install?()
        binding.reinstalls.wrappingIncrement(ordering: .relaxed)
        recorder.event("hostBlocksReaffirmed", ["unit": unit.name])
    }

    /// Zustand einer Bindung zum Zeitpunkt eines Engine-Starts.
    struct UseMark { let renders: Int; let calls: Int }
    func mark(_ b: HostBinding) -> UseMark { UseMark(renders: b.renders.load(ordering: .relaxed), calls: b.calls) }

    /// Nach einem Start: hat das Plug-in seither gerendert, die Host-Blöcke aber nie
    /// aufgerufen, sind sie im Hostprozess verloren (A17-09) — dann, und nur dann, einmal
    /// setzen. Ein Plug-in, das sie aufruft, wird nie angefasst: Ersetzen eines Blocks, den
    /// der Renderthread im Hostprozess gerade benutzt, lässt diesen abstürzen (v1.18.10).
    @discardableResult
    func restoreIfUnused(_ binding: HostBinding, _ unit: AVAudioUnit, since m: UseMark) -> Bool {
        guard binding.renders.load(ordering: .relaxed) - m.renders >= 4, binding.calls == m.calls else { return false }
        binding.install?()
        binding.reinstalls.wrappingIncrement(ordering: .relaxed)
        recorder.event("hostBlocksRestored", ["unit": unit.name])
        return true
    }

    // MARK: Render-Observer (Übergabe an den Audio-Thread)

    /// Hängt die Warteschlange eines Kanals an den Render-Durchlauf seines Instruments.
    ///
    /// Der Block läuft auf dem Audio-Thread: er fängt nur die Warteschlange (unretained — das
    /// Rack hält sie für seine ganze Lebensdauer), die Schedule-Blöcke des AUs, die Bindung
    /// (Atomics) und eine Konstante. Kein Heap, kein Lock, kein Zugriff auf Rack oder Engine.
    /// - Returns: Observer-Token, nil ohne MIDI-Eingang oder Abtastrate.
    func installInstrumentObserver(_ unit: AVAudioUnit, queue: Unmanaged<AUEventQueue>,
                                   binding: HostBinding?, occupancy: UInt32) -> Int? {
        guard let schedule = unit.auAudioUnit.scheduleMIDIEventBlock else { return nil }
        let scheduleParameter = unit.auAudioUnit.scheduleParameterBlock
        let sampleRate = unit.outputFormat(forBus: 0).sampleRate
        guard sampleRate > 0 else { return nil }
        let ticksPerFrame = Self.hostTicksPerSecond / sampleRate
        let binding = binding ?? HostBinding()
        binding.ticksPerFrame.store(ticksPerFrame.bitPattern, ordering: .relaxed)
        binding.resetCycle()        // neue Zeitbasis (z. B. offline ab 0), bevor der Observer hängt
        return unit.auAudioUnit.token(byAddingRenderObserver: { flags, timestamp, frameCount, _ in
            if flags.contains(.unitRenderAction_PostRender) {
                binding.leaveRender()
                // Diagnose: nur Zähler (Atomics), sonst nichts.
                queue._withUnsafeGuaranteedRef { q in
                    q.postRenders.wrappingIncrement(ordering: .relaxed)
                    if flags.contains(.unitRenderAction_PostRenderError) {
                        q.renderErrors.wrappingIncrement(ordering: .relaxed)
                    }
                }
                return
            }
            guard flags.contains(.unitRenderAction_PreRender) else { return }
            binding.enterRender()
            let ts = timestamp.pointee
            // Host-Takt (v1.17.2): Blockzeit für `musicalContextBlock`/`transportStateBlock`.
            binding.renderHost.store(ts.mFlags.contains(.hostTimeValid) ? ts.mHostTime : 0, ordering: .relaxed)
            binding.renders.wrappingIncrement(ordering: .relaxed)
            queue._withUnsafeGuaranteedRef { q in
                q.preRenders.wrappingIncrement(ordering: .relaxed)
                // Nullblock: nichts zustellen, nichts verbrauchen (v1.20.52, Codex R6-08).
                guard frameCount > 0 else { q.zeroBlocks.wrappingIncrement(ordering: .relaxed); return }
                // Mehrere Ausgangsbusse (v1.19.0): nur der erste Aufruf des Zyklus stellt zu.
                guard binding.beginsCycle(ts, frames: frameCount) else { return }
                // Read vor Note-On derselben Samplekante. Während der SysEx-Übernahme
                // bleibt Read gesperrt. SysEx und MIDI teilen weiter den Eintritt in q.render.
                q.paramAuto.render(epoch: occupancy, current: { q.occupancyEpoch }, advance: q.routeAdvance, hostStart: ts.mHostTime,
                                   hostValid: ts.mFlags.contains(.hostTimeValid), frames: Int(frameCount),
                                   ticksPerFrame: ticksPerFrame) { offset, ramp, address, value in
                    scheduleParameter(q.immediateOffset(offset), AUAudioFrameCount(max(0, ramp)), address, value)
                }
                q.render(bound: occupancy, hostStart: ts.mHostTime,
                         hostValid: ts.mFlags.contains(.hostTimeValid),
                         frames: Int(frameCount),
                         ticksPerFrame: ticksPerFrame,
                         sysEx: { bytes, count in schedule(AUEventSampleTimeImmediate, 0, count, bytes) },
                         emit: { offset, packed in
                    var bytes = (UInt8(truncatingIfNeeded: packed),
                                 UInt8(truncatingIfNeeded: packed >> 8),
                                 UInt8(truncatingIfNeeded: packed >> 16))
                    withUnsafeBytes(of: &bytes) { raw in
                        // Programmwechsel/Kanaldruck haben zwei Bytes (v1.20.45: genaue Länge).
                        let kind = UInt8(truncatingIfNeeded: packed) & 0xF0
                        schedule(q.immediateOffset(offset), 0,
                                 kind == 0xC0 || kind == 0xD0 ? 2 : 3,
                                 raw.bindMemory(to: UInt8.self).baseAddress!)
                    }
                }, emitParameter: { offset, address, value in
                    scheduleParameter(q.immediateOffset(offset), 0, address, value)
                })
            }
        })
    }

    /// Render-Observer eines Effekts (nach dem Verdrahten: Abtastrate steht fest). Läuft vor
    /// dem Rendern des Effekts und plant Parameter mit Sample-Offset ein — sie gelten für
    /// denselben Block (v1.17.1).
    func installEffectObserver(_ unit: AVAudioUnit, queue: Unmanaged<AUEventQueue>,
                               binding: HostBinding?) -> Int? {
        let scheduleParameter = unit.auAudioUnit.scheduleParameterBlock
        let sampleRate = unit.outputFormat(forBus: 0).sampleRate
        guard sampleRate > 0 else { return nil }
        let ticksPerFrame = Self.hostTicksPerSecond / sampleRate
        let binding = binding ?? HostBinding()
        binding.ticksPerFrame.store(ticksPerFrame.bitPattern, ordering: .relaxed)
        // Belegung bei der Installation (R26-02): ein überholter Observer entnimmt nichts für seinen Nachfolger.
        let installed = queue.takeUnretainedValue().occupancyEpoch
        return unit.auAudioUnit.token(byAddingRenderObserver: { flags, timestamp, frameCount, _ in
            guard flags.contains(.unitRenderAction_PreRender) else { return }
            let ts = timestamp.pointee
            binding.renderHost.store(ts.mFlags.contains(.hostTimeValid) ? ts.mHostTime : 0, ordering: .relaxed)
            binding.renders.wrappingIncrement(ordering: .relaxed)
            queue._withUnsafeGuaranteedRef { q in
                guard frameCount > 0 else { q.zeroBlocks.wrappingIncrement(ordering: .relaxed); return }
                // An die Installationsbelegung gebunden (R28-06): ein überholter Observer stellt nichts zu.
                q.paramAuto.render(epoch: installed, current: { q.occupancyEpoch }, advance: q.routeAdvance, hostStart: ts.mHostTime,
                                   hostValid: ts.mFlags.contains(.hostTimeValid), frames: Int(frameCount),
                                   ticksPerFrame: ticksPerFrame) { offset, ramp, address, value in
                    scheduleParameter(q.immediateOffset(offset), AUAudioFrameCount(max(0, ramp)), address, value)
                }
                q.render(hostStart: ts.mHostTime,
                         hostValid: ts.mFlags.contains(.hostTimeValid),
                         frames: Int(frameCount),
                         ticksPerFrame: ticksPerFrame, bound: installed, emit: { _, _ in },
                         emitParameterTimed: { offset, address, value, _, _ in
                    scheduleParameter(q.immediateOffset(offset), 0, address, value)
                })
            }
        })
    }

    func removeObserver(_ token: Int?, from unit: AVAudioUnit?) {
        guard let token, let unit else { return }
        unit.auAudioUnit.removeRenderObserver(token)
    }

    // MARK: Editorfenster

    /// Instrument eines Kanals bzw. Effekt (nach Token).
    enum Editor: Hashable { case instrument(UUID), effect(UUID) }

    private var windows: [Editor: NSWindow] = [:]
    /// Größe des Editors beobachtet (v1.20.65, Stephan: „wird nur die Oberfläche des Plugins kleiner,
    /// das Fenster bleibt gleich groß“): ändert das Plug-in seine Größe selbst, folgt das Fenster.
    private var sizeObservers: [Editor: NSKeyValueObservation] = [:]
    private var fullScreenObservers: [Editor: NSObjectProtocol] = [:]
    deinit { fullScreenObservers.values.forEach(NotificationCenter.default.removeObserver) }
    /// Angefordert, Controller noch nicht da: ein zweiter Klick öffnet kein zweites Fenster,
    /// ein Schließen vorher verwirft das Fenster.
    private var pending: Set<Editor> = []

    /// Öffnet den Editor oder holt ein offenes Fenster nach vorn.
    func openEditor(_ key: Editor, unit: AVAudioUnit, title: String) {
        HangWatchdog.mark("Editor öffnen: \(title)"); defer { HangWatchdog.mark("Editor öffnen fertig") }
        if let w = windows[key] {
            // Beim Schließen verworfene Größenmeldungen nachholen (R21-06).
            if let size = w.contentViewController?.preferredContentSize { Self.follow(w, size) }
            w.makeKeyAndOrderFront(nil)
            return
        }
        guard pending.insert(key).inserted else { return }
        makeEditorWindow(for: unit, title: title) { [weak self] w in
            guard let self, self.pending.remove(key) != nil else { w?.close(); return }
            guard let w else { return }
            self.windows[key] = w
            if let vc = w.contentViewController {
                self.sizeObservers[key] = vc.observe(\.preferredContentSize, options: [.new]) { [weak w] _, change in
                    guard let size = change.newValue else { return }
                    DispatchQueue.main.async { if let w, w.isVisible { Self.follow(w, size) } }
                }
                // Im Vollbild verworfene Meldungen beim Verlassen nachholen (R22-05).
                self.fullScreenObservers[key] = NotificationCenter.default.addObserver(
                    forName: NSWindow.didExitFullScreenNotification, object: w, queue: .main) { [weak w, weak vc] _ in
                    if let w, let vc { Self.follow(w, vc.preferredContentSize) }
                }
            }
        }
    }

    func closeEditor(_ key: Editor) {
        HangWatchdog.mark("Editor schließen: \(windows[key]?.title ?? "?")"); defer { HangWatchdog.mark("Editor schließen fertig") }
        pending.remove(key)
        sizeObservers.removeValue(forKey: key)?.invalidate()
        fullScreenObservers.removeValue(forKey: key).map(NotificationCenter.default.removeObserver)
        windows.removeValue(forKey: key)?.close()
    }

    func window(_ key: Editor) -> NSWindow? { windows[key] }

    /// Fenster auf die gemeldete Editorgröße (endlich, mindestens 40 pt, höchstens 8000 pt);
    /// obere linke Ecke bleibt stehen, wie bei Logic. Nicht im Vollbild.
    /// Gemeinsame Grenze für Erstöffnung und Folgegrößen (R22-05).
    static func validSize(_ size: NSSize) -> Bool {
        size.width.isFinite && size.height.isFinite && (40...8000).contains(size.width) && (40...8000).contains(size.height)
    }

    private static func follow(_ w: NSWindow, _ size: NSSize) {
        guard validSize(size), !w.styleMask.contains(.fullScreen), w.contentLayoutRect.size != size else { return }
        var frame = w.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin = NSPoint(x: w.frame.minX, y: w.frame.maxY - frame.height)
        w.setFrame(frame, display: true, animate: false)
    }

    /// Baut das Editor-Fenster eines Plug-ins.
    ///
    /// `requestViewController` liefert bei out-of-process geladenen AUs immer einen
    /// (entfernten) Controller — auch für Plug-ins OHNE eigene Oberfläche; dessen View ist
    /// dann 1 × 1 Punkt groß (z. B. AUMatrixReverb). Ein so kleiner oder fehlender Editor
    /// wird durch die FoF-Regleransicht ersetzt. Die Fenstergröße folgt der
    /// tatsächlichen Editorgröße.
    private func makeEditorWindow(for unit: AVAudioUnit, title: String, store: @escaping (NSWindow?) -> Void) {
        unit.auAudioUnit.requestViewController { controller in
            DispatchQueue.main.async {
                var vc = controller
                var size = Self.editorSize(of: controller)
                if size == nil {
                    let host = NSViewController()
                    host.view = NSHostingView(rootView: PluginControls(unit: unit))
                    vc = host
                    let count = unit.auAudioUnit.parameterTree?.allParameters.count ?? 0
                    size = NSSize(width: count <= 3 ? 470 : 760, height: min(640, 210 + (count / 5) * 136))
                }
                guard let vc, let size else { store(nil); return }
                let w = NSWindow(contentViewController: vc)
                w.title = title
                w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
                w.isReleasedWhenClosed = false
                // Wie Logic (v1.20.41, Stephan: „AU-Fenster verschwinden, wenn man auf FoF klickt“):
                // Plug-in-Fenster schweben über dem Hauptfenster und treten nur beim Wechsel in ein
                // anderes Programm zurück (kommen beim Zurückwechseln wieder).
                w.level = .floating
                w.hidesOnDeactivate = true
                // Vollbild (v1.17.10): unter macOS 12 öffnete der Editor sonst einen eigenen
                // Schreibtisch. Hilfsfenster des Vollbild-Raums, über dem Hauptfenster.
                w.collectionBehavior.insert([.fullScreenAuxiliary, .moveToActiveSpace])
                if let main = NSApp.windows.first(where: { $0.styleMask.contains(.fullScreen) && $0 !== w }) {
                    main.addChildWindow(w, ordered: .above)
                }
                w.setContentSize(size)
                w.center()
                w.makeKeyAndOrderFront(nil)
                store(w)
            }
        }
    }

    /// Brauchbare Größe eines gelieferten Editors, nil wenn er fehlt oder leer ist.
    private static func editorSize(of controller: NSViewController?) -> NSSize? {
        guard let controller else { return nil }
        for size in [controller.preferredContentSize, controller.view.frame.size] where validSize(size) { return size }
        return nil
    }
}
