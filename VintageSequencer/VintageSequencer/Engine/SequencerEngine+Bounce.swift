import Combine
import SwiftUI
import AVFoundation
import Atomics

// Keep the prefix intact (tempo inheritance, clip phase and offsets). Only the
// transport's entry bar moves. The normal song planner schedules the final edge.
struct BouncePlan {
    var song: Song
    var layout: ArrangementLayout
    let startBar: Int

    init?(song: Song, layout: ArrangementLayout, cycle: Bool) {
        guard song.isActive, layout.totalBars > 0, song.scenes.count == layout.sections.count else { return nil }
        self.song = song
        self.layout = layout
        self.song.loops = false
        self.song.cycle = nil
        guard cycle else { startBar = 0; return }
        guard let c = song.cycle, c.startBar >= 0, let pulses = layout.cyclePulses(c),
              let i = layout.sections.lastIndex(where: { $0.startPulse < pulses.upperBound }) else { return nil }
        startBar = c.startBar
        let last = layout.sections[i]
        let end = min(c.endBar, layout.totalBars)
        let bars = end - last.startBar
        self.song.scenes = Array(song.scenes.prefix(i+1))
        self.song.scenes[i].bars = bars
        self.layout.sections = Array(layout.sections.prefix(i))
        self.layout.sections.append(.init(scene: i, pattern: last.pattern, startPulse: last.startPulse,
            pulses: pulses.upperBound - last.startPulse, startBar: last.startBar, bars: bars,
            pulsesPerBar: last.pulsesPerBar, meter: last.meter))
        self.layout.cells = Array(layout.cells.prefix(i+1))
        self.layout.clips.removeAll { $0.scene > i }
        self.layout.totalBars = end
        self.layout.totalPulses = pulses.upperBound
    }
}

extension SequencerEngine {
    var bounceReady: Bool {
        transportStoppedWithInternalClock && !isPlaying && clockMode == .internal && pendingFocusSong == nil
            && !anyRecordArmed && !performance.armed && !loopRecordingBusy && !rack.linear.isRecording
            && freezeJobs.isEmpty && bounceWriter == nil && playSong.isActive
            && !rack.channels.contains { $0.automation.contains { $0.enabled && $0.mode == .write } }
            && rack.bounceEngine?.isRunning == true
    }

    /// Erster Grund, warum Bounce gerade nicht geht (v1.20.480: die Meldung nennt ihn statt aller Bedingungen).
    func bounceBlocker(_ s: Str) -> String? {
        if isPlaying || !transportStoppedWithInternalClock && clockMode == .internal { return s.bounceWhyPlaying }
        if clockMode != .internal { return s.bounceWhyClock }
        if anyRecordArmed || performance.armed || loopRecordingBusy || rack.linear.isRecording { return s.bounceWhyArmed }
        if !freezeJobs.isEmpty { return s.bounceWhyFreeze }
        if bounceWriter != nil { return s.bounceWhyRunning }
        if !playSong.isActive { return s.bounceWhyEmpty }
        if rack.channels.contains(where: { $0.automation.contains { $0.enabled && $0.mode == .write } }) { return s.bounceWhyWrite }
        if rack.bounceEngine?.isRunning != true || (rack.loopSampleRate ?? 0) <= 0 { return s.bounceWhyDevice }
        return nil
    }

    @MainActor func showBounce(_ s: Str) {
        guard let parent = NSApp.mainWindow, parent.attachedSheet == nil else { return }
        guard bounceReady, let rate = rack.loopSampleRate, rate > 0 else {
            let alert = NSAlert()
            alert.messageText = bounceBlocker(s) ?? s.bounceReady
            alert.beginSheetModal(for: parent)
            return
        }
        let sheet = NSPanel(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        sheet.title = "Bounce"
        let model = BounceSession(engine: self, sheet: sheet, s: s, rate: rate)
        let view = NSHostingView(rootView: BounceSheet(model: model))
        sheet.contentView = view
        sheet.setContentSize(view.fittingSize)
        parent.beginSheet(sheet)
    }
}

@MainActor private final class BounceSession: ObservableObject {
    let engine: SequencerEngine
    weak var sheet: NSPanel?
    let s: Str
    let rate: Double
    let hasCycle: Bool
    /// Takte des Cycles für die Anzeige (1-basiert, einschließlich), v1.20.483.
    let cycleBars: (Int, Int)?
    @Published var format = BounceFormat()
    @Published var cycle = false
    @Published var stems = false
    @Published var active = false
    @Published var progress = 0.0
    @Published var status = ""
    private var timer: Timer?
    private var monitor: Any?
    private var observer: NSObjectProtocol?
    private var overload: AudioObjectPropertyListenerBlock?
    private var oldBar = 0
    private var started = false
    private var session: UInt32?
    private var ownsPlayback: Bool { started && engine.isPlaying && session == engine.currentUISession }
    private var ports = [BouncePort]()

    init(engine: SequencerEngine, sheet: NSPanel, s: Str, rate: Double) {
        self.engine = engine
        self.sheet = sheet
        self.s = s
        self.rate = rate
        let layout = engine.playbackLayout(), c = engine.playSong.cycle
        hasCycle = layout.cyclePulses(c) != nil
        cycleBars = hasCycle ? c.map { ($0.startBar + 1, min($0.endBar, layout.totalBars)) } : nil
    }

    func close() {
        if let sheet { sheet.sheetParent?.endSheet(sheet) }
    }

    private let offlineCancelled = ManagedAtomic<Bool>(false)
    private var offline = false

    private func startOffline(_ job: OfflineBounceJob, target: URL) {
        offline = true
        active = true
        status = s.bounceOffline
        let format = self.format
        let cancelFlag = offlineCancelled
        Task { @MainActor in
            guard let units = await OfflineBounce.instantiate(job) else {
                self.finishOffline(.failure(BounceError.file), target: target); return
            }
            if cancelFlag.load(ordering: .acquiring) { self.finishOffline(.failure(BounceError.cancelled), target: target); return }
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result {
                    try OfflineBounce.run(job, units: units, format: format, destination: target, name: "Master",
                        progress: { p in DispatchQueue.main.async { self.progress = p } },
                        cancelled: { cancelFlag.load(ordering: .acquiring) })
                }
                withExtendedLifetime(units) {}
                DispatchQueue.main.async { self.finishOffline(result, target: target) }
            }
        }
    }

    private func finishOffline(_ result: Result<Void, Error>, target: URL) {
        active = false
        close()
        switch result {
        case .success: NSWorkspace.shared.activateFileViewerSelecting([target])
        case .failure(BounceError.cancelled): break
        case .failure:
            let alert = NSAlert()
            alert.messageText = s.bounceFile
            alert.runModal()
        }
    }

    func cancel() {
        if offline { offlineCancelled.store(true, ordering: .releasing); return }
        guard active, let writer = engine.bounceWriter else { close(); return }
        writer.cancelled.store(true, ordering: .releasing)
        if ownsPlayback { engine.stop() }
    }

    private func streamErrors() -> [Int] {
        let linear = engine.rack.linear
        return linear.rows.rows.flatMap { row -> [Int] in
            guard let c = linear.counters(row.id) else { return [] }
            return [c.underrun, c.failed, c.mismatch]
        }
    }

    func start() {
        let rack = engine.rack
        guard engine.bounceReady, rack.loopSampleRate == rate,
              let graph = rack.bounceEngine, let device = rack.bounceDevice,
              let plan = BouncePlan(song: engine.playSong, layout: engine.playbackLayout(), cycle: cycle)
        else { status = s.bounceReady; return }
        guard let folder = FoFFolders.folder(.audio, german: s.de) else { status = s.bounceFile; return }
        let name = engine.presetEditorState.currentPresetURL?.deletingPathExtension().lastPathComponent ?? "FIRSTofFIFTH"
        let target = folder.appendingPathComponent("\(name.prefix(40)) Bounce \(UUID().uuidString.prefix(8))")
        // Offline, wenn das Projekt es zulässt (v1.20.485, wie Logic): schneller als Echtzeit, ohne Gerät.
        if let job = engine.offlineBounceJob(plan: plan, rate: rate, stems: stems) {
            startOffline(job, target: target)
            return
        }
        var names = ["Master"]
        ports = [rack.masterMeter.bounce]
        if stems {
            for c in rack.channels where rack.isAudible(c) {
                guard let m = rack.bounceMeter(c.id) else { status = s.bounceDrop; return }
                let safe = c.name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
                names.append("\(names.count) \(safe.prefix(45))")
                ports.append(m.bounce)
            }
        }
        let writer = BounceWriter(names: names, rate: rate, format: format, destination: target, clock: rack.barClock)
        let errors = streamErrors(), recoveries = rack.audioRecoveries, faults = engine.mapFaultCount
        let fail: (BounceDrop) -> Void = { writer.interrupt($0) }
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
            object: graph, queue: nil) { _ in fail(.configuration) }
        var address = Self.overloadAddress
        let listener: AudioObjectPropertyListenerBlock = { _, _ in fail(.overload) }
        if AudioObjectAddPropertyListenerBlock(device, &address, .main, listener) == noErr { overload = listener }
        oldBar = engine.songState.startBar
        rack.bounceKeepsAwake = true
        engine.bounceWriter = writer
        engine.bouncePlan = plan
        engine.songState.startBar = plan.startBar
        active = true
        status = "Bounce"
        for (port, ring) in zip(ports, writer.rings) { port.attach(ring) }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] e in
            if e.type == .keyDown && e.keyCode == 53 { self?.cancel(); return nil }
            if e.type == .keyDown && e.modifierFlags.contains(.command) { return nil }
            return e.window === self?.sheet ? e : nil
        }

        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let rack = self.engine.rack
                if writer.converting.load(ordering: .acquiring) {
                    self.status = self.s.bounceWrite
                    return
                }
                if rack.bounceDevice != device || rack.loopSampleRate != self.rate || !graph.isRunning { fail(.device); return }
                if rack.audioRecoveries != recoveries { fail(.recovery); return }
                if self.engine.mapFaultCount != faults { fail(.tempoMap); return }
                if self.streamErrors() != errors { fail(.linearStream); return }
                // Require a pre-roll block from every tap before requesting pulse zero.
                if !self.started {
                    guard !writer.cancelled.load(ordering: .acquiring),
                          !writer.interrupted.load(ordering: .acquiring),
                          writer.rings.allSatisfy({ $0.available > 0 && !$0.failed }) else { return }
                    guard self.engine.transportStoppedWithInternalClock else { fail(.transport); return }
                    self.started = true
                    self.engine.play()
                    self.session = self.engine.currentUISession
                    if !self.ownsPlayback { fail(.transport) }
                }
                if self.engine.isPlaying && !self.ownsPlayback { fail(.transport); return }
                if writer.natural.load(ordering: .acquiring) != 0 {
                    self.progress = 1
                    self.status = self.s.bounceTail
                } else {
                    self.progress = min(1, max(0, rack.hostSync.state(at: mach_absolute_time()).pulse /
                        Double(max(1, plan.layout.totalPulses - plan.layout.pulse(ofBar: plan.startBar)))))
                }
            }
        }
        let attached = ports
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result {
                try writer.run { for port in attached { port.detach() } }
            }
            for port in attached { port.detach() }
            withExtendedLifetime(writer) { for port in attached { port.drain() } }
            let reason = writer.reason.load(ordering: .acquiring), sub = writer.ringReason
            DispatchQueue.main.async { self.finish(result, device: device, target: target, writerReason: reason, sub: sub) }
        }
    }

    private static var overloadAddress: AudioObjectPropertyAddress {
        .init(mSelector: kAudioDeviceProcessorOverload, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
    }

    private func finish(_ result: Result<Void, Error>, device: AudioDeviceID, target: URL, writerReason: Int, sub: Int) {
        timer?.invalidate()
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if let overload {
            var address = Self.overloadAddress
            AudioObjectRemovePropertyListenerBlock(device, &address, .main, overload)
        }
        if ownsPlayback { engine.stop() }
        engine.bounceWriter = nil
        engine.bouncePlan = nil
        engine.rack.bounceKeepsAwake = false
        engine.songState.startBar = oldBar
        engine.rack.linear.refresh()
        close()
        switch result {
        case .success: NSWorkspace.shared.activateFileViewerSelecting([target])
        case .failure(BounceError.cancelled): break
        case .failure(let error):
            let alert = NSAlert()
            alert.messageText = (error as? BounceError) == .dropout ? s.bounceDrop : s.bounceFile
            if (error as? BounceError) == .dropout {
                alert.informativeText = s.bounceDropReason(BounceDrop(rawValue: writerReason) ?? .unknown, sub: sub)
            }
            alert.runModal()
        }
    }
}

private struct BounceSheet: View {
    @ObservedObject var model: BounceSession

    var body: some View {
        let s = model.s
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Bounce").font(.title2.bold())
                Spacer()
                Text("\(Int(model.rate)) Hz").foregroundColor(.secondary)
            }
            Group {
                Picker(s.bounceFormat, selection: $model.format.aiff) {
                    Text("WAV").tag(false)
                    Text("AIFF").tag(true)
                }
                Picker(s.bounceDepth, selection: $model.format.bits) {
                    Text("16").tag(16)
                    Text("24").tag(24)
                    Text("32 Float").tag(32)
                }
                Picker(s.bounceRange, selection: $model.cycle) {
                    Text(s.bounceAll).tag(false)
                    if let (a, b) = model.cycleBars { Text(s.bounceCycleBars(a, b)).tag(true) }
                }
                Toggle(s.bounceStems, isOn: $model.stems)
                Toggle(s.bouncePeak, isOn: $model.format.normalize)
            }.pickerStyle(.segmented).disabled(model.active)
            VStack(alignment: .leading) {
                if model.active { ProgressView(value: model.progress).accessibilityLabel(model.status) }
                Text(model.status).font(.callout).fixedSize(horizontal: false, vertical: true)
            }.frame(height: 62, alignment: .topLeading)
            HStack {
                Spacer()
                Button(s.cancel) { model.cancel() }.keyboardShortcut(.cancelAction)
                Button("Bounce") { model.start() }.keyboardShortcut(.defaultAction).disabled(model.active)
            }
        }.padding(22).frame(width: 420).fixedSize(horizontal: false, vertical: true)
    }
}
