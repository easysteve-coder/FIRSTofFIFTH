import SwiftUI
import AppKit
import CoreMIDI

struct SettingsView: View {
    @EnvironmentObject var engine: SequencerEngine
    @EnvironmentObject private var midi: MIDIManager
    @EnvironmentObject private var mls: MIDILearnState
    @EnvironmentObject private var ts: TransportState
    @Environment(\.dismiss) private var dismiss
    /// Im eigenen Fenster: schließt das Fenster (v1.20.227).
    var onClose: (() -> Void)? = nil
    @AppStorage("appLanguage") private var lang: String = "en"
    @AppStorage(AudioDevices.ioBufferKey) private var ioBuffer: Int = 0
    @AppStorage(InstrumentRack.sleepDefaultsKey) private var instrumentSleep: Bool = true
    @State private var confirmedIOBuffer: (frames: Int, rate: Double)?
    @State private var deviceRates: (current: Double?, available: [Double]) = (nil, [])
    @AppStorage(FoFFolders.rootKey) private var folderPath: String = ""
    private var s: Str { Str(lang) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {

            // ── Header ──────────────────────────────────────────────────
            HStack {
                Text(s.settingsTitle)
                    .font(VintageTheme.monoTitle)
                    .foregroundColor(VintageTheme.textAmber)
                Spacer()
                Button(s.close) { if let onClose { onClose() } else { dismiss() } }
                    .buttonStyle(VintageSmallButtonStyle(isActive: false, accent: VintageTheme.amber))
            }
            .padding(16)
            .background(VintageTheme.panelDark)

            Rectangle().fill(VintageTheme.panelBorder).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {

                    // ── Tracks ───────────────────────────────────────────
                    SectionLabel(s.settingsTracks)
                    Text(s.settingsTracksHint)
                        .font(VintageTheme.monoSmall)
                        .foregroundColor(VintageTheme.textSecondary)

                    settingsDivider

                    // ── FoF-Ordner (v1.20.157) ───────────────────────────
                    SectionLabel(s.settingsFolder)
                    Text(folderPath.isEmpty ? FoFFolders.defaultRoot.path : folderPath)
                        .font(VintageTheme.monoMedium)
                        .foregroundColor(VintageTheme.textPrimary)
                        .lineLimit(2).truncationMode(.middle)
                        .textSelection(.enabled)
                    HStack(spacing: 8) {
                        Button(s.settingsFolderChoose) { chooseFolder() }
                            .buttonStyle(VintageSmallButtonStyle(isActive: false, accent: VintageTheme.amber))
                        Button(s.settingsFolderShow) { showFolder() }
                            .buttonStyle(VintageSmallButtonStyle(isActive: false, accent: VintageTheme.amber))
                        if !folderPath.isEmpty {
                            Button(s.settingsFolderReset) { FoFFolders.setRoot(nil) }
                                .buttonStyle(VintageSmallButtonStyle(isActive: false, accent: VintageTheme.amber))
                        }
                    }
                    Text(s.settingsFolderHint)
                        .font(VintageTheme.monoSmall)
                        .foregroundColor(VintageTheme.textSecondary)

                    settingsDivider

                    // ── MIDI Output ──────────────────────────────────────
                    SectionLabel(s.settingsMIDIOutput)
                    HStack {
                        SettingsLabel(s.settingsDevice)
                        Picker("", selection: $midi.selectedOutput) {
                            Text(s.settingsNone).tag(MIDIEndpointRef(0))
                            ForEach(midi.outputs, id: \.ref) { out in
                                Text(out.name).tag(out.ref)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 220)
                    }

                    settingsDivider

                    // ── Clock-Quelle (v1.13.10: aus der Transportleiste hierher) ──
                    SectionLabel(s.settingsClock)
                    HStack {
                        SettingsLabel(s.settingsClockSource)
                        ForEach(ClockMode.allCases, id: \.self) { mode in
                            Button(mode.rawValue) { engine.setClockMode(mode) }
                                .buttonStyle(VintageSmallButtonStyle(
                                    isActive: ts.clockMode == mode,
                                    accent: mode == .external
                                        ? Color(red: 0.2, green: 0.8, blue: 1.0)
                                        : VintageTheme.amber))
                                .help(mode == .external ? s.extClockTooltip : s.intClockTooltip)
                        }
                    }

                    settingsDivider

                    // ── Audio: Puffergröße (v1.20.41, wie Logic) ─────────
                    SectionLabel(s.settingsAudio)
                    HStack(spacing: 4) {
                        SettingsLabel(s.settingsIOBuffer)
                        ForEach(AudioDevices.ioBufferChoices, id: \.self) { f in
                            Button(f == 0 ? s.settingsIOBufferAuto : "\(f)") {
                                engine.setIOBuffer(f)
                                confirmedIOBuffer = engine.rack.currentIOBuffer
                            }
                            .buttonStyle(VintageSmallButtonStyle(isActive: ioBuffer == f))
                            .disabled(ts.isPlaying)
                        }
                    }
                    // Istwert vom Gerät, nicht der Wunsch; folgt auch späteren Änderungen (v1.20.53).
                    Text(s.settingsIOBufferHint(confirmedIOBuffer.map {
                        s.settingsIOBufferMs($0.frames, Double($0.frames) / $0.rate * 1000)
                    } ?? "") + (ts.isPlaying ? " " + s.settingsIOBufferStopped : ""))
                        .font(VintageTheme.monoSmall)
                        .foregroundColor(VintageTheme.textSecondary)
                        .onAppear { confirmedIOBuffer = engine.rack.currentIOBuffer; deviceRates = engine.rack.deviceRates }
                        .onReceive(NotificationCenter.default.publisher(for: InstrumentRack.ioBufferDidChange)) { _ in
                            confirmedIOBuffer = engine.rack.currentIOBuffer
                            deviceRates = engine.rack.deviceRates
                        }
                    // Abtastrate des Geräts (v1.20.482, wie Logic).
                    if !deviceRates.available.isEmpty {
                        HStack(spacing: 4) {
                            SettingsLabel(s.settingsSampleRate)
                            ForEach(deviceRates.available, id: \.self) { r in
                                Button(s.sampleRateLabel(r)) {
                                    engine.setSampleRate(r)
                                    deviceRates = engine.rack.deviceRates
                                }
                                .buttonStyle(VintageSmallButtonStyle(isActive: deviceRates.current.map { abs($0 - r) < 0.5 } ?? false))
                                .disabled(ts.isPlaying)
                            }
                        }
                        Text(s.settingsSampleRateHint + (ts.isPlaying ? " " + s.settingsIOBufferStopped : ""))
                            .font(VintageTheme.monoSmall)
                            .foregroundColor(VintageTheme.textSecondary)
                    }
                    // Ruhende Instrumente (v1.20.109).
                    Toggle(s.settingsInstrumentSleep, isOn: $instrumentSleep)
                        .font(VintageTheme.monoMedium)
                        .foregroundColor(VintageTheme.textPrimary)
                        .onValueChange(of: instrumentSleep) { _ in engine.rack.updateSleep() }
                    Text(s.settingsInstrumentSleepHelp)
                        .font(VintageTheme.monoSmall)
                        .foregroundColor(VintageTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    settingsDivider

                    // ── MIDI Input (Clock) ───────────────────────────────
                    SectionLabel(s.settingsMIDIInput)
                    HStack {
                        SettingsLabel(s.settingsSource)
                        Picker("", selection: $midi.selectedInput) {
                            Text(s.settingsNone).tag(MIDIEndpointRef(0))
                            if midi.virtualInput != 0 {
                                Text(s.settingsVirtualClockInput).tag(midi.virtualInput)
                            }
                            ForEach(midi.inputs, id: \.ref) { src in
                                Text(src.name).tag(src.ref)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 220)
                        .onValueChange(of: midi.selectedInput) { ep in
                            midi.connectInput(ep)
                        }
                    }

                    Button(s.settingsRefreshPorts) { midi.refreshPorts() }
                        .buttonStyle(VintageSmallButtonStyle(isActive: false,
                                                             accent: VintageTheme.amber))

                    settingsDivider

                    // ── CC Remote Control ────────────────────────────────
                    SectionLabel(s.settingsCCRemote)
                    HStack(spacing: 12) {
                        SettingsLabel(s.settingsPatternCC)
                        Stepper(mls.patternSwitchCC < 0 ? "Off" : "\(mls.patternSwitchCC)",
                                value: $mls.patternSwitchCC, in: -1...127)
                            .font(VintageTheme.monoMedium)
                            .foregroundColor(VintageTheme.textPrimary)
                    }
                    Text(s.settingsPatternCCHint)
                        .font(VintageTheme.monoSmall)
                        .foregroundColor(VintageTheme.textSecondary)

                    ForEach(engine.currentPattern.tracks.indices, id: \.self) { i in
                        HStack(spacing: 12) {
                            SettingsLabel(s.settingsMuteCC(i + 1))
                            Stepper(i < mls.trackMuteCCs.count && mls.trackMuteCCs[i] >= 0
                                        ? "\(mls.trackMuteCCs[i])" : s.settingsOff,
                                    value: Binding(
                                        get: { i < mls.trackMuteCCs.count ? mls.trackMuteCCs[i] : -1 },
                                        set: { v in if i < mls.trackMuteCCs.count { mls.trackMuteCCs[i] = v } }),
                                    in: -1...127)
                                .font(VintageTheme.monoMedium)
                                .foregroundColor(VintageTheme.textPrimary)
                        }
                    }

                }
                .padding(16)
            }
        }
        .background(VintageTheme.background)
        .frame(width: 500, height: 720)
        .preferredColorScheme(.dark)
    }

    // MARK: - Helpers

    private func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = s.settingsFolderChoosePrompt
        p.directoryURL = FoFFolders.root().deletingLastPathComponent()
        guard p.runModal() == .OK, let url = p.url else { return }
        FoFFolders.setRoot(url)
    }

    private func showFolder() {
        let root = FoFFolders.root()
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([root])
    }

    private var settingsDivider: some View {
        Rectangle().fill(VintageTheme.panelBorder).frame(height: 1)
    }

}

// MARK: - Small helpers

private struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(VintageTheme.monoBold)
            .foregroundColor(VintageTheme.textAmber)
    }
}

private struct SettingsLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(VintageTheme.monoMedium)
            .foregroundColor(VintageTheme.textPrimary)
    }
}


// MARK: - Fenster der Einstellungen (v1.20.227)

/// Einstellungen als eigenes Fenster statt Blatt (Stephan: Blatt verschwand hinter den Plug-in-Fenstern und ließ sich
/// nicht verschieben). Eine Ebene über den schwebenden Plug-in-Fenstern, verschiebbar, Position gemerkt.
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()
    private var window: NSWindow?

    func open(engine: SequencerEngine) {
        if let w = window { w.makeKeyAndOrderFront(nil); return }
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 640),
                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        w.title = s.settingsTitle
        w.contentView = NSHostingView(rootView: SettingsView(onClose: { [weak w] in w?.close() })
            .environmentObject(engine)
            .environmentObject(engine.midi)
            .environmentObject(engine.midiLearnState)
            .environmentObject(engine.transportState)
            .environment(\.documentUndo, engine.documentUndo)
            .preferredColorScheme(.dark))
        w.setContentSize(w.contentView?.fittingSize ?? NSSize(width: 560, height: 640))
        w.setFrameAutosaveName("FoFSettings")
        if !w.setFrameUsingName("FoFSettings") { w.center() }
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow, w === window else { return }
        w.contentView = nil
        window = nil
    }
}
