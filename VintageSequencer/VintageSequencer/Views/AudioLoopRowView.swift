import SwiftUI
import UniformTypeIdentifiers

// MARK: - AudioLoopRowView (v1.15.0)
//
// Zeile einer Audio-Loop-Spur: Kopf mit Aufnahme, Undo, Löschen, Länge, Eingang, Mithören,
// Gate; daneben Wellenform mit Takten und Wiedergabeort. Seit v1.15.2 (Codex M5) beobachtet
// die Zeile nur den Anzeigezustand ihres Kanals (`AudioLoopDisplay`) und das Kanalverzeichnis
// (Anlegen/Entfernen) — nie das ganze Rack. Hochfrequente Blätter (Wiedergabeort, Pegel,
// Blinken) laufen nur, solange es etwas zu zeigen gibt.

struct AudioLoopRowView<Menu: View, Edge: View>: View {
    @ObservedObject var track: TrackViewModel
    let rack: InstrumentRack
    @ObservedObject var directory: ChannelDirectory
    var accentColor: Color
    var height: CGFloat
    let edge: () -> Edge
    @ViewBuilder var contextMenu: () -> Menu

    @Environment(\.sequencerEngine) private var engineRef

    init(track: TrackViewModel, rack: InstrumentRack, accentColor: Color, height: CGFloat,
         edge: @escaping () -> Edge,
         @ViewBuilder contextMenu: @escaping () -> Menu) {
        self.track = track
        self.rack = rack
        self.directory = rack.directory
        self.accentColor = accentColor
        self.height = height
        self.edge = edge
        self.contextMenu = contextMenu
    }

    var body: some View {
        let _ = LayoutDiag.mark() ? Self._printChanges() : ()
        // Das Verzeichnis ändert sich beim Anlegen/Entfernen von Kanälen: dann neu nachschlagen.
        let display = directory.entries.contains { $0.id == track.instrumentID && $0.isAudioLoop }
            ? rack.loopDisplay(track.instrumentID) : nil
        HStack(spacing: 0) {
            AudioLoopHeader(track: track, rack: rack, display: display, accentColor: accentColor)
                .frame(width: VintageTheme.trackHeaderWidth, height: height)
                .contentShape(Rectangle())
                .contextMenu { contextMenu() }
            Rectangle()
                .fill(Color(red: 0.55, green: 0.42, blue: 0.20).opacity(0.55))
                .frame(width: 1)
            Group {
                if let display { AudioLoopBody(display: display, accentColor: accentColor) }
                else { Color.clear }
            }
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(GridWellSurface())
            // Audiodatei auf die Wellenform ziehen (v1.20.33).
            .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
                guard let id = track.instrumentID, let p = providers.first else { return false }
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async {
                        let lang = UserDefaults.standard.string(forKey: "appLanguage") ?? "en"
                        let s = Str(lang)
                        if let engineRef { LoopFileImport.load(url, engine: engineRef, channel: id, s: s) }
                    }
                }
                return true
            }
            edge().frame(height: height)
        }
        .background(VintageTheme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.red.opacity(0.35), lineWidth: 1))
        // Klick markiert die Loop-Spur (v1.20.36): Rahmen, Ziel des MIDI-Keyboards (Slice-Spur).
        .simultaneousGesture(TapGesture().onEnded { engineRef?.stepSelection.laneFocus.set(track.id) })
        .overlay { if let e = engineRef { LaneFocusRing(focus: e.stepSelection.laneFocus, trackID: track.id) } }
    }
}

// MARK: - Kopf

struct AudioLoopHeader: View {
    @ObservedObject var track: TrackViewModel
    let rack: InstrumentRack
    let display: AudioLoopDisplay?
    var accentColor: Color
    // Nur Aktionsziel, nicht beobachtet (EngineEnvironment.swift, v1.20.8).
    @Environment(\.sequencerEngine) private var engineRef
    private var engine: SequencerEngine {
        guard let engineRef else { fatalError("\\.sequencerEngine fehlt in der Umgebung (MainView setzt sie)") }
        return engineRef
    }
    @AppStorage("appLanguage") private var lang: String = "en"
    @AppStorage("showTooltips") private var showTooltips: Bool = true
    private var s: Str { Str(lang) }
    private func tip(_ t: String) -> String { showTooltips ? t : "" }

    var body: some View {
        HStack(spacing: 6) {
            rows
            // Eingangspegel senkrecht am rechten Rand des Kopfs (v1.18.42).
            if let display { LoopHeaderMeter(display: display, s: s) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .modifier(LoopTargetHeader(engine: engine, channel: track.instrumentID))
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 6) {
            // ── Zeile 1: Schild, Name, m/s ─────────────────────────────────
            HStack(spacing: 4) {
                // Spurfarbe wie bei den anderen Spuren (v1.20.28, Stephan: „die Farbe der
                // Audiospur sieht man nicht“).
                Circle().fill(accentColor).frame(width: 6, height: 6)
                LoopPedalBadge(engine: engine, hub: engine.controllers, channel: track.instrumentID, s: s)
                // Umbenennen wie bei allen Spuren (v1.17.3).
                TrackNameField(track: track, accentColor: accentColor, placeholder: s.namePlaceholder)
                // Aufnahmelampe getrennt von der Taste (v1.20.317): nur Anzeige.
                if let display { LoopRecordLamp(display: display, s: s) }
                TrackMuteSoloButtons(track: track, s: s, tip: tip)
            }

            if let display {
                AudioLoopControls(track: track, rack: rack, display: display, accentColor: accentColor)
            } else {
                Text(s.loopNoChannel)
                    .font(VintageTheme.monoSmall)
                    .foregroundColor(VintageTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension AudioLoopDisplay.Status {
    /// Anzeige für Aufnahmetaste und -lampe (v1.20.317).
    var recordPhase: RecordPhase {
        switch state {
        case .recording: return .recording
        case .finishing: return .finishing
        default: return armed ? .armed : .idle
        }
    }
}

/// Lampe im Kopf: beobachtet nur den Anzeigezustand des Kanals.
private struct LoopRecordLamp: View {
    @ObservedObject var display: AudioLoopDisplay
    let s: Str
    var body: some View { RecordLamp(phase: display.status.recordPhase, s: s) }
}

/// Beobachtet nur den Anzeigezustand des Kanals, damit der Kopf nicht mit jedem Status neu baut.
private struct LoopHeaderMeter: View {
    @ObservedObject var display: AudioLoopDisplay
    let s: Str
    var body: some View {
        InputLevelMeter(core: display.core, active: display.status.inputActive, s: s)
    }
}

/// Bedienzeilen 2 und 3 — beobachten nur den Anzeigezustand des Kanals.
private struct AudioLoopControls: View {
    @ObservedObject var track: TrackViewModel
    let rack: InstrumentRack
    @ObservedObject var display: AudioLoopDisplay
    var accentColor: Color
    // Nur Aktionsziel, nicht beobachtet (EngineEnvironment.swift, v1.20.8).
    @Environment(\.sequencerEngine) private var engineRef
    private var engine: SequencerEngine {
        guard let engineRef else { fatalError("\\.sequencerEngine fehlt in der Umgebung (MainView setzt sie)") }
        return engineRef
    }
    @AppStorage("appLanguage") private var lang: String = "en"
    @AppStorage("showTooltips") private var showTooltips: Bool = true
    private var s: Str { Str(lang) }
    private func tip(_ t: String) -> String { showTooltips ? t : "" }
    @State private var showInput = false
    @State private var showGate = false

    private func update(_ change: (inout AudioLoopSettings) -> Void) {
        var s = display.settings
        change(&s)
        rack.setAudioLoopSettings(s, for: display.channelID)
    }

    // MARK: Länge und Verkürzung (v1.20.34)

    private var length: LoopLength {
        LoopLength(engine: engine, display: display, s: s)
    }

    // MARK: Audiodatei laden/speichern (v1.20.33)

    private func loadFile(_ url: URL) { LoopFileImport.load(url, engine: engine, channel: display.channelID, s: s) }
    private func openFile() { LoopFileImport.open(engine: engine, channel: display.channelID, s: s) }

    private func exportFile() {
        guard let st = rack.loopMaterial(display.channelID) else { return }
        let p = NSSavePanel()
        p.allowedContentTypes = [.wav]
        p.nameFieldStringValue = (track.name.isEmpty ? "Loop" : track.name) + ".wav"
        p.directoryURL = FoFFolders.folder(.loops, german: FoFFolders.german)
        guard p.runModal() == .OK, let url = p.url else { return }
        if !AudioLoopFileIO.exportWAV(st, to: url) {
            let a = NSAlert(); a.messageText = s.loopExportFailed; a.runModal()
        }
    }

    /// Menü der Abspielart (v1.20.30): Art, Stücklänge, Stärke.
    private func playMenu(_ p: LoopPlaySettings) -> NSMenu {
        let grains = p.mode == .granular
        let slicing = p.mode == .slices || p.mode == .glitch || grains || p.mode == .steps
        var items: [NSMenuItem] = [.note(s.loopPlayHeader)]
        items += LoopPlayMode.allCases.map { m in
            ClosureMenuItem(title: s.loopPlayName(m), checked: p.mode == m) { update { $0.play.mode = m } }
        }
        items.append(.separator())
        items.append(.note(grains ? s.loopGrainSizeHeader : s.loopPlaySliceHeader))
        items += LoopPlaySettings.sliceOptions.map { n in
            ClosureMenuItem(title: grains ? "\(Int(LoopPlaySettings.grainMs(n))) ms" : s.noteValue(num: n, den: 1, meter: .common),
                            checked: p.slice == n) {
                update { $0.play.slice = n }
            }.with(enabled: slicing)
        }
        items.append(.separator())
        items.append(.note(grains ? s.loopGrainSpreadHeader : s.loopPlayAmountHeader))
        items += LoopPlaySettings.amountOptions.map { a in
            ClosureMenuItem(title: "\(Int(a * 100)) %", checked: abs(p.amount - a) < 0.01) {
                update { $0.play.amount = a }
            }.with(enabled: slicing && p.mode != .steps)
        }
        return .of(items)
    }

    var body: some View {
        let settings = display.settings
        let st = display.status
        let id = display.channelID
        // ── Zeile 2: Aufnahme, Undo, Löschen, Länge ────────────────
        HStack(spacing: 4) {
            FreeAwareRecordKey(hub: engine.controllers, channel: id, phase: st.recordPhase, s: s) {
                engine.loopRecordKey(track.data)
            }
                .help(tip(recordTip(st)))
            Button(s.loopUndoLabel) { engine.undoAudioLoopPassUndoable(id, actionName: s.undoLoopPass) }
                .buttonStyle(VintageSmallButtonStyle(isActive: false))
                .disabled(!st.canUndo)
                .help(tip(s.loopUndoTip))
            Button(s.loopClearLabel) { engine.clearAudioLoopUndoable(id, actionName: s.undoLoopClear) }
                .buttonStyle(VintageSmallButtonStyle(isActive: false, accent: .red))
                .disabled(!st.hasMaterial || !st.isQuiescent)
                .help(tip(s.loopClearTip))
            // Datei laden / als WAV ausgeben (v1.20.33).
            MenuKey(menu: {
                .of([ClosureMenuItem(title: s.loopImportItem, checked: false) { openFile() }.with(enabled: st.isQuiescent),
                     ClosureMenuItem(title: s.loopExportItem, checked: false) { exportFile() }.with(enabled: st.hasMaterial)])
            }) {
                Text(s.loopFileLabel).font(VintageTheme.monoSmall).lineLimit(1)
                    .foregroundColor(VintageTheme.textSecondary)
                    .padding(.horizontal, 6).frame(height: 20)
                    .background(PlasticKeyBackground(cornerRadius: 3))
            }
            .fixedSize()
            .help(tip(s.loopFileTip))
            Spacer(minLength: 0)
            MenuKey(menu: { length.lengthMenu(settings, hasMaterial: st.hasMaterial) }) {
                // Wie die Ausgangswahl der Step-Spuren (v1.20.29, Stephan: „konsistenter“).
                HStack(spacing: 3) {
                    Text(length.lengthLabel(settings)).font(VintageTheme.monoSmall).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.system(size: 6, weight: .bold))
                }
                .padding(.horizontal, 5)
                .foregroundColor(st.hasMaterial ? VintageTheme.textSecondary : .black)
                .frame(width: 82, height: 20)
                .background(
                    ZStack {
                        PlasticKeyBackground(cornerRadius: 3)
                        if !st.hasMaterial {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(LinearGradient(colors: [accentColor, accentColor.opacity(0.78)],
                                                     startPoint: .top, endPoint: .bottom))
                                .padding(1)
                        }
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(accentColor.opacity(0.55), lineWidth: 1))
            }
            .fixedSize()
            .disabled(!st.isQuiescent)
            .accessibilityLabel(s.loopBarsTip)
            .accessibilityValue(length.lengthLabel(settings))
            .help(tip(s.loopBarsTip))
        }

        // ── Zeile 3: Eingang, Mithören, Gate ───────────────────────
        HStack(spacing: 4) {
            // Feste Breite nach Inhalt (Stephan: Input/Mon nicht lesbar — wurden gestaucht).
            Button(s.loopInputChannel(settings.inputChannel, stereo: settings.stereo)) { showInput = true }
                .buttonStyle(VintageSmallButtonStyle(isActive: false))
                .lineLimit(1).fixedSize().layoutPriority(2)
                .help(tip(s.loopInputTip))
                .popover(isPresented: $showInput, arrowEdge: .bottom) {
                    LoopInputPopover(settings: settings, devices: rack.loops.devices,
                                     display: display, s: s, update: update,
                                     measure: { rack.measureLoopLatency(id) })
                }
            Button(s.loopMonLabel) { update { $0.monitor.toggle() } }
                .buttonStyle(VintageSmallButtonStyle(isActive: settings.monitor))
                .lineLimit(1).fixedSize().layoutPriority(2)
                .help(tip(s.loopMonitorTip))
            // Gate wie ein Effektplatz (v1.20.37): links Ein/Aus, Mitte Einstellungen, rechts Ort.
            let gatePos = settings.gate.isOn ? settings.gate.position : (settings.gate.resume ?? .input)
            MixerSlotRow(title: "\(s.loopGateLabel) \(s.gatePositionShort(gatePos))",
                         tint: Color(red: 0.2, green: 0.6, blue: 0.85),
                         isOn: settings.gate.isOn, canToggle: true, canOpen: true,
                         toggle: { update { $0.gate.toggle() } },
                         open: { showGate = true },
                         choices: [GatePosition.input, .preFader, .postFader].map { p in
                             MixerSlotChoice(id: p.rawValue, title: s.gatePosition(p), selected: settings.gate.position == p) {
                                 update { $0.gate.position = p; $0.gate.resume = nil }
                             }
                         }, s: s, height: 19)
                .frame(minWidth: 60, maxWidth: 80)
                .help(tip(s.loopGateTip))
                .popover(isPresented: $showGate, arrowEdge: .bottom) {
                    GatePopover(gate: settings.gate, s: s) { g in update { $0.gate = g } }
                }
            // Abspielart (v1.20.30): Vorwärts, Rückwärts, Pingpong, Zufall, Glitch.
            MenuKey(menu: { playMenu(settings.play) }) {
                Text(s.loopPlayShort(settings.play.mode))
                    .font(VintageTheme.monoSmall)
                    .foregroundColor(settings.play.mode == .forward ? VintageTheme.textPrimary : .black)
                    .padding(.horizontal, 5).padding(.vertical, 3)
                    .background(
                        ZStack {
                            PlasticKeyBackground(cornerRadius: 3)
                            if settings.play.mode != .forward {
                                RoundedRectangle(cornerRadius: 3).fill(accentColor).padding(1)
                            }
                        })
                    .clipShape(RoundedRectangle(cornerRadius: 3))
            }
            .fixedSize()
            .help(tip(s.loopPlayTip))
            LoopDeviceLabel(devices: rack.loops.devices, s: s)
            Spacer(minLength: 0)
        }
    }

    private func recordTip(_ st: AudioLoopDisplay.Status) -> String {
        switch st.state {
        case .idle:      return st.requested ? s.loopArmedTip : s.loopRecTip
        case .armed:     return s.loopArmedTip
        case .recording: return s.loopRecordingTip
        case .finishing: return s.loopFinishingTip
        }
    }
}

/// Eingangspegel (v1.18.27, vorher nur LED; seit v1.18.42 senkrecht im Spurkopf): Balken
/// −60…0 dBFS von unten mit Abfall und Spitzenhalter, grün, gelb ab −12 dB, rot ab −1 dB;
/// gehaltene Spitze in der Hilfe. Fragt nur ab, solange der Kanal den Eingang braucht
/// (Mithören, scharf, Aufnahme) — sonst gedimmt.
private struct InputLevelMeter: View {
    let core: AudioLoopCore
    let active: Bool
    let s: Str

    var body: some View {
        if active {
            // Ebenen am Anzeigetakt des Fensters (v1.20.10), keine TimelineView.
            InputMeterLayerHost(core: core)
            .frame(width: 6)
            .frame(maxHeight: .infinity)
            .help(s.loopInputLevelTip)
        } else {
            face(level: nil, hold: nil)
        }
    }

    private func face(level: Float?, hold: Float?) -> some View {
        Canvas { ctx, size in
            ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 2),
                     with: .color(Color.black.opacity(0.45)))
            guard let level else { return }
            // Höhe von unten: 0 = −60 dBFS, size.height = 0 dBFS.
            func y(_ db: Float) -> CGFloat { size.height * (1 - CGFloat(InputMeterBallistics.position(db))) }
            let top = y(level), yellow = y(-12), red = y(-1)
            func bar(_ from: CGFloat, _ to: CGFloat, _ c: Color) {     // from unten, to oben
                guard from > to else { return }
                ctx.fill(Path(CGRect(x: 1, y: to, width: size.width - 2, height: from - to)), with: .color(c))
            }
            bar(size.height, max(top, yellow), .green)
            bar(yellow, max(top, red), .yellow)
            bar(red, top, .red)
            if let hold, hold > InputMeterBallistics.floor {
                ctx.fill(Path(CGRect(x: 0, y: max(0, y(hold) - 1), width: size.width, height: 2)),
                         with: .color(hold > -1 ? .red : .white.opacity(0.85)))
            }
        }
        .frame(width: 6)
        .frame(maxHeight: .infinity)
        .opacity(level == nil ? 0.4 : 1)
        .help(s.loopInputLevelTip)
    }
}

/// Anzeigeverhalten des Eingangspegels (Main, rein rechnerisch, testbar): sofortiger Anstieg,
/// Abfall 24 dB/s, Spitzenhalter 1,5 s.
final class InputMeterBallistics {
    static let floor: Float = -60
    private(set) var level: Float = floor
    private(set) var hold: Float = floor
    private var holdAt: Double = 0
    private var last: Double?

    static func db(_ peak: Float) -> Float { peak > 0 ? max(floor, 20 * log10(peak)) : floor }
    /// 0…1 auf der Skala −60…0 dBFS.
    static func position(_ db: Float) -> Float { max(0, min(1, (db - floor) / -floor)) }

    func step(peak: Float, at t: Double) -> (level: Float, hold: Float) {
        let dt = last.map { max(0, t - $0) } ?? 0
        last = t
        let d = Self.db(peak)
        level = max(d, level - Float(dt) * 24)
        if d >= hold || t - holdAt > 1.5 { hold = d; holdAt = t }
        return (level, hold)
    }
}

/// Gerät, von dem der Loop gerade aufnimmt (Spurkopf). Blatt: beobachtet nur die Geräte.
/// Läuft der Eingang nicht, steht dort „Eingang aus" statt des Systemstandards.
private struct LoopDeviceLabel: View {
    @ObservedObject var devices: AudioDeviceState
    let s: Str
    var body: some View {
        let i = devices.input
        let text = i.running ? (i.device ?? s.deviceUnknown) : s.deviceInputOffShort
        Text(text)
            .font(VintageTheme.monoSmall)
            .foregroundColor(i.differsFromDefault ? .orange : i.running ? VintageTheme.textPrimary : VintageTheme.textSecondary)
            .lineLimit(1).truncationMode(.middle)
            .frame(maxWidth: 110, alignment: .leading)
            .help(s.deviceHeaderTip(input: text,
                                    output: devices.output.running ? (devices.output.device ?? s.deviceUnknown)
                                                                   : s.deviceOutputOff(defaultName: devices.output.systemDefault)))
    }
}

/// Ein- und Ausgang mit Gerät, Zustand und Format — klar getrennt (Eingangs-Popover).
private struct LoopDeviceSection: View {
    @ObservedObject var devices: AudioDeviceState
    let settings: AudioLoopSettings
    let s: Str

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            endpoint(devices.input, role: s.deviceInputRole, input: true)
            endpoint(devices.output, role: s.deviceOutputRole, input: false)
        }
    }

    private func endpoint(_ e: AudioDeviceState.Endpoint, role: String, input: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(role).font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textSecondary)
            if e.running {
                HStack(spacing: 6) {
                    Circle().fill(Color.green).frame(width: 7, height: 7)
                    Text(e.device ?? s.deviceUnknown).font(VintageTheme.monoBold)
                        .foregroundColor(VintageTheme.textPrimary).lineLimit(1).truncationMode(.middle)
                }
                Text("\(s.deviceActive) · \(s.deviceFormat(channels: e.channels, sampleRate: e.sampleRate))")
                    .font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textSecondary)
                if e.differsFromDefault {
                    Text(s.deviceDiffers(defaultName: e.systemDefault))
                        .font(VintageTheme.monoSmall).foregroundColor(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(spacing: 6) {
                    Circle().stroke(VintageTheme.textSecondary, lineWidth: 1).frame(width: 7, height: 7)
                    Text(input ? s.deviceInputOff(defaultName: e.systemDefault)
                               : s.deviceOutputOff(defaultName: e.systemDefault))
                        .font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let err = e.error {
                    Text(s.loopError(err)).font(VintageTheme.monoSmall).foregroundColor(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if input {
                Text(s.loopChannelSelection(settings.inputChannel, stereo: settings.stereo))
                    .font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textAmber)
                let need = settings.inputChannel + (settings.stereo ? 2 : 1)
                if e.channels > 0, need > e.channels {
                    Text(s.loopChannelMissing(settings.inputChannel, stereo: settings.stereo, available: e.channels))
                        .font(VintageTheme.monoSmall).foregroundColor(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: - Popover

struct LoopInputPopover: View {
    let settings: AudioLoopSettings
    @ObservedObject var devices: AudioDeviceState
    @ObservedObject var display: AudioLoopDisplay
    let s: Str
    let update: ((inout AudioLoopSettings) -> Void) -> Void
    let measure: () -> Void

    var body: some View {
        let count = max(devices.input.channels, 2)
        VStack(alignment: .leading, spacing: 10) {
            Text(s.loopInputHeader).font(VintageTheme.monoBold).foregroundColor(VintageTheme.textAmber)
            LoopDeviceSection(devices: devices, settings: settings, s: s)
            HStack(spacing: 4) {
                ForEach(0..<min(count, 16), id: \.self) { c in
                    Button("\(c + 1)") { update { $0.inputChannel = c } }
                        .buttonStyle(VintageSmallButtonStyle(isActive: settings.inputChannel == c))
                }
            }
            Toggle(s.loopStereo, isOn: Binding(get: { settings.stereo },
                                                set: { v in update { $0.stereo = v } }))
                .font(VintageTheme.monoSmall)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(s.loopLatency): \(Int(settings.latencyOffsetMs)) ms").font(VintageTheme.monoSmall)
                Slider(value: Binding(get: { Double(settings.latencyOffsetMs) },
                                      set: { v in update { $0.latencyOffsetMs = Float(v.rounded()) } }),
                       in: Double(AudioLoopSettings.latencyRange.lowerBound)...Double(AudioLoopSettings.latencyRange.upperBound))
                Text(s.loopLatencyHelp)
                    .font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Loopback-Messung (T4/M1): Ausgang per Kabel auf den Eingang.
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Button(s.loopMeasureLabel) { measure() }
                        .buttonStyle(VintageSmallButtonStyle(isActive: display.probe == .running))
                        .disabled(display.probe == .running)
                    switch display.probe {
                    case .idle: EmptyView()
                    case .running:
                        Text(s.loopMeasureRunning).font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textAmber)
                    case .failed:
                        Text(s.loopMeasureFailed).font(VintageTheme.monoSmall).foregroundColor(.red)
                    case let .done(rt, off, clamped):
                        Text(s.loopMeasureResult(roundTripMs: rt, offsetMs: off, clamped: clamped))
                            .font(VintageTheme.monoSmall)
                            .foregroundColor(clamped ? .orange : VintageTheme.textPrimary)
                    }
                }
                Text(s.loopMeasureHelp)
                    .font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(width: 300)
        .onAppear { devices.refresh() }
        .background(VintageTheme.panelDark)
        .preferredColorScheme(.dark)
    }
}

struct GatePopover: View {
    let gate: GateSettings
    let s: Str
    let set: (GateSettings) -> Void

    private func slider(_ title: String, _ value: Float, _ unit: String, _ range: ClosedRange<Float>,
                        _ apply: @escaping (inout GateSettings, Float) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(title): \(Int(value)) \(unit)").font(VintageTheme.monoSmall)
            Slider(value: Binding(get: { Double(value) },
                                  set: { v in var g = gate; apply(&g, Float(v.rounded())); set(g) }),
                   in: Double(range.lowerBound)...Double(range.upperBound))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(s.gateHeader).font(VintageTheme.monoBold).foregroundColor(VintageTheme.textAmber)
            HStack(spacing: 4) {
                ForEach(GatePosition.allCases, id: \.self) { p in
                    Button(s.gatePosition(p)) { var g = gate; g.position = p; set(g) }
                        .buttonStyle(VintageSmallButtonStyle(isActive: gate.position == p,
                                                             accent: Color(red: 0.3, green: 0.8, blue: 1.0)))
                }
            }
            slider(s.gateThreshold, gate.thresholdDB, "dB", GateSettings.thresholdRange) { $0.thresholdDB = $1 }
            slider(s.gateRelease, gate.releaseMs, "ms", GateSettings.releaseRange) { $0.releaseMs = $1 }
            slider(s.gateHold, gate.holdMs, "ms", GateSettings.holdRange) { $0.holdMs = $1 }
            Text(s.gateHelp)
                .font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 320)
        .background(VintageTheme.panelDark)
        .preferredColorScheme(.dark)
    }
}

// MARK: - Wellenform

private struct AudioLoopBody: View {
    @ObservedObject var display: AudioLoopDisplay
    var accentColor: Color
    @AppStorage("appLanguage") private var lang: String = "en"
    @Environment(\.displayScale) private var displayScale
    private var s: Str { Str(lang) }

    var body: some View {
        let st = display.status
        let bars = display.settings.meter?.repeats ?? max(display.settings.bars, 1)
        let wave = display.wave
        ZStack {
            Canvas { ctx, size in
                LoopWaveDrawing.draw(ctx, size: size, bars: bars, wave: wave, accent: accentColor,
                                     scale: displayScale, played: display.settings.playedFraction)
            }
            if st.playing, st.frames > 0 {
                LoopPlayhead(core: display.core, frames: st.frames)
            }
        }
        // Abschnitte = Bildpunkte der Breite (v1.20.28).
        .background(GeometryReader { g in
            Color.clear
                .onAppear { display.setWantedBuckets(Int(g.size.width * displayScale)) }
                .onValueChange(of: g.size.width) { w in display.setWantedBuckets(Int(w * displayScale)) }
        })
        .overlay(alignment: .leading) {
            if let err = display.error {
                Text(s.loopError(err)).font(VintageTheme.monoSmall).foregroundColor(.red).padding(8)
            } else if st.rateMismatch {
                Text(s.loopRateMismatch).font(VintageTheme.monoSmall).foregroundColor(.red).padding(8)
            } else if st.tempoOutOfRange {
                Text(s.loopTempoOutOfRange).font(VintageTheme.monoSmall).foregroundColor(.red).padding(8)
            } else if !st.hasMaterial {
                Text(s.loopEmptyHint).font(VintageTheme.monoSmall)
                    .foregroundColor(VintageTheme.textSecondary).padding(8)
            }
        }
        .overlay { FreeRecordingOverlay(channel: display.channelID) }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .modifier(LoopWaveMenu(display: display))
    }
}

/// Aufnahmetaste, die auch während der freien Aufnahme (Kern noch idle) rot leuchtet (v1.20.474).
private struct FreeAwareRecordKey: View {
    @ObservedObject var hub: ControllerHub
    let channel: UUID
    let phase: RecordPhase
    let s: Str
    let action: () -> Void
    var body: some View {
        RecordKey(phase: hub.freeRecording?.channel == channel ? .recording : phase, s: s, action: action)
    }
}

/// Freie erste Aufnahme (v1.20.474): Transport steht, der Kern nimmt noch nicht auf – darum eigenes Feedback auf der
/// Wellenfläche: roter pulsierender Rahmen, „● AUFNAHME FREI“ und laufende Zeit. Beobachtet nur den Controller-Hub.
private struct FreeRecordingOverlay: View {
    @Environment(\.sequencerEngine) private var engine
    let channel: UUID
    var body: some View {
        if let engine { FreeRecordingOverlayBody(hub: engine.controllers, channel: channel) }
    }
}

private struct FreeRecordingOverlayBody: View {
    @ObservedObject var hub: ControllerHub
    let channel: UUID
    @AppStorage("appLanguage") private var lang: String = "en"

    var body: some View {
        if let rec = hub.freeRecording, rec.channel == channel {
            TimelineView(.periodic(from: rec.since, by: 0.1)) { ctx in
                let t = max(0, ctx.date.timeIntervalSince(rec.since))
                let pulse = 0.55 + 0.45 * abs(sin(t * .pi))
                ZStack {
                    RoundedRectangle(cornerRadius: 4).fill(Color.red.opacity(0.10 * pulse))
                    RoundedRectangle(cornerRadius: 4).strokeBorder(Color.red.opacity(pulse), lineWidth: 2)
                    HStack(spacing: 8) {
                        Circle().fill(Color.red.opacity(pulse)).frame(width: 10, height: 10)
                        Text(Str(lang).looperFreeRecordingBadge).font(VintageTheme.monoBold).foregroundColor(.red)
                        Text(Self.clock(t)).font(VintageTheme.monoMedium).monospacedDigit()
                            .foregroundColor(VintageTheme.textPrimary)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.55)))
                }
            }
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(Str(lang).looperFreeRecordingBadge)
        }
    }

    static func clock(_ t: TimeInterval) -> String {
        let tenths = Int(t * 10)
        return String(format: "%d:%02d,%d", tenths / 600, (tenths / 10) % 60, tenths % 10)
    }
}

/// Darstellung der Wellenform (nur Anzeige, Material unverändert): Normierung auf die lauteste
/// Stelle (höchstens +36 dB), danach Quadratwurzel — leise Anteile werden sichtbar, die Spitze
/// füllt die Höhe. Stille bleibt flach (unter −90 dBFS keine Anhebung).
enum WaveformScale {
    static let maxGain: Float = 64

    static func gain(for wave: [AudioLoopDisplay.WaveBucket]) -> Float {
        let peak = wave.reduce(Float(0)) { max($0, abs($1.hi), abs($1.lo)) }
        guard peak > 0.000_03 else { return 1 }
        return min(maxGain, 1 / peak)
    }

    /// Vorzeichenbehaftete Höhe −1…1.
    static func height(_ x: Float, gain: Float) -> CGFloat {
        let v = min(1, abs(x) * gain)
        return CGFloat((x < 0 ? -1 : 1) * v.squareRoot())
    }
}

/// Wiedergabeort — eigenes Blatt mit Bildtakt, nur solange der Kern spielt.
private struct LoopPlayhead: View {
    let core: AudioLoopCore
    let frames: Int
    var body: some View {
        // Ebene am Anzeigetakt des Fensters (v1.20.10), keine TimelineView.
        LoopPlayheadLayerHost(core: core, frames: frames)
    }
}

// MARK: - Wellenform-Zeichnung (gemeinsam für volle und eingeklappte Zeile, v1.20.35)

enum LoopWaveDrawing {
    static func draw(_ ctx: GraphicsContext, size: CGSize, bars: Int, wave: [AudioLoopDisplay.WaveBucket],
                     accent: Color, scale: CGFloat, played f: Double) {
        // Taktlinien
        for b in 1..<max(bars, 2) where b < bars {
            let x = size.width * CGFloat(b) / CGFloat(bars)
            ctx.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)),
                     with: .color(VintageTheme.textDim.opacity(0.4)))
        }
        // Wellenform, überhöht (v1.18.27): auf die Spitze normiert, leise Stellen angehoben
        if !wave.isEmpty {
            let mid = size.height / 2
            let w = size.width / CGFloat(wave.count)
            let gain = WaveformScale.gain(for: wave)
            var path = Path()
            for (i, b) in wave.enumerated() {
                let top = mid - WaveformScale.height(b.hi, gain: gain) * mid * 0.92
                let bottom = mid - WaveformScale.height(b.lo, gain: gain) * mid * 0.92
                // Schmale Abschnitte (ein Bildpunkt) ohne Lücke, breite mit Fuge.
                path.addRect(CGRect(x: CGFloat(i) * w, y: top, width: w >= 2 ? w - 0.5 : w,
                                    height: max(1 / scale, bottom - top)))
            }
            ctx.fill(path, with: .color(accent.opacity(0.75)))
        }
        // Verkürzt (v1.20.34): nicht gespielter Rest abgedunkelt, Endlinie.
        if f < 1 {
            let x = size.width * CGFloat(f)
            ctx.fill(Path(CGRect(x: x, y: 0, width: size.width - x, height: size.height)),
                     with: .color(Color.black.opacity(0.55)))
            ctx.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: size.height)), with: .color(accent))
        }
    }
}

/// Eingeklappte Loop-Spur (v1.20.35, Stephan: „sollte die Wellenform noch zu sehen sein“):
/// flache Wellenform mit Wiedergabeort. Beobachtet nur Verzeichnis und Anzeige ihres Kanals.
struct CollapsedLoopWave: View {
    @ObservedObject var track: TrackViewModel
    @ObservedObject var directory: ChannelDirectory
    let rack: InstrumentRack
    var accentColor: Color

    var body: some View {
        let display = directory.entries.contains { $0.id == track.instrumentID && $0.isAudioLoop }
            ? rack.loopDisplay(track.instrumentID) : nil
        if let display { CollapsedLoopWaveBody(display: display, accentColor: accentColor) }
        else { Color.clear }
    }
}

private struct CollapsedLoopWaveBody: View {
    @ObservedObject var display: AudioLoopDisplay
    var accentColor: Color
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let st = display.status
        let wave = display.wave
        let bars = display.settings.meter?.repeats ?? max(display.settings.bars, 1)
        ZStack {
            Canvas { ctx, size in
                LoopWaveDrawing.draw(ctx, size: size, bars: bars, wave: wave, accent: accentColor,
                                     scale: displayScale, played: display.settings.playedFraction)
            }
            if st.playing, st.frames > 0 {
                LoopPlayhead(core: display.core, frames: st.frames)
            }
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 4)
        .modifier(LoopWaveMenu(display: display))
    }
}

private struct LoopLength {
    let engine: SequencerEngine
    let display: AudioLoopDisplay
    let s: Str

    private func update(_ change: (inout AudioLoopSettings) -> Void) {
        guard engine.rack.loopDisplay(display.channelID) === display else { return }
        var settings = display.settings
        change(&settings)
        engine.rack.setAudioLoopSettings(settings, for: display.channelID)
    }

    /// Einheit der Verkürzung in Sechzehnteln: Achtel, in x/16-Takten Sechzehntel.
    private var trimUnit: Int { engine.timeSignature.denominator == 16 ? 1 : 2 }
    private var sixteenthsPerBar: Int { max(1, Int((engine.timeSignature.quartersPerBar * 4).rounded())) }

    private func trimTitle(_ units: Int) -> String {
        trimUnit == 1 ? "\(units)/16" : "\(units / 2)/8"
    }

    func lengthLabel(_ settings: AudioLoopSettings) -> String {
        if let meter = settings.meter { return meter.label }
        guard let t = settings.trim else { return s.songBars(settings.bars) }
        return t.perBar == sixteenthsPerBar ? trimTitle(t.units) : "\(Int((settings.playedFraction * 100).rounded())) %"
    }

    func lengthMenu(_ settings: AudioLoopSettings, hasMaterial: Bool) -> NSMenu {
        var items: [NSMenuItem] = [
            ClosureMenuItem(title: s.loopThrough, checked: settings.resetAtBar != true) {
                update { $0.resetAtBar = nil }
            },
            ClosureMenuItem(title: s.loopReset, checked: settings.resetAtBar == true) {
                update { $0.resetAtBar = true }
            }, .separator()
        ]
        let unitValue = engine.timeSignature.denominator
        let lengths = NSMenuItem(title: s.loopAnnounce, action: nil, keyEquivalent: "")
        lengths.submenu = .of(TimeSignature.numeratorRange.map { n in
            let row = NSMenuItem(title: "\(n)/\(unitValue)", action: nil, keyEquivalent: "")
            row.submenu = .of((1...16).map { k in
                let m = LoopMeter(beats: n, unit: unitValue, repeats: k, preset: true)
                return ClosureMenuItem(title: m.label, checked: settings.meter == m) {
                    update { $0.meter = m }
                }
            })
            return row
        })
        lengths.isEnabled = !hasMaterial
        items.append(lengths)
        items.append(.note(s.loopSpontaneous))
        items += AudioLoopSettings.barOptions.map { b in
            ClosureMenuItem(title: s.songBars(b), checked: settings.meter == nil && b == settings.bars) {
                update { $0.meter = nil; $0.bars = b; $0.trim = nil }
            }.with(enabled: !hasMaterial)
        }
        guard settings.meter == nil else { return .of(items) }
        items.append(.separator())
        items.append(.note(s.loopTrimHeader))
        items.append(ClosureMenuItem(title: s.loopTrimFull, checked: settings.trim == nil) { update { $0.trim = nil } })
        let per = sixteenthsPerBar, unit = trimUnit
        let total = settings.bars * per
        let sub = NSMenu(); sub.autoenablesItems = false
        for u in stride(from: total - unit, through: unit, by: -unit) {
            let t = LoopTrim(units: u, perBar: per)
            sub.addItem(ClosureMenuItem(title: trimTitle(u), checked: settings.trim == t) { update { $0.trim = t } })
        }
        let shorter = NSMenuItem(title: s.loopTrimShorter, action: nil, keyEquivalent: "")
        shorter.submenu = sub
        shorter.isEnabled = total > unit
        items.append(shorter)
        return .of(items)
    }


}

/// Audiodatei in eine Loop-Spur laden (v1.20.33); gemeinsam für Kopfmenü und Wellenform-Rechtsklick (v1.20.475).
enum LoopFileImport {
    static func load(_ url: URL, engine: SequencerEngine, channel: UUID, s: Str) {
        guard let core = engine.rack.loopCore(for: channel) else { return }
        let epoch = engine.documentEpoch
        func finish(_ err: AudioLoopFileIO.ImportError?) {
            guard engine.documentEpoch == epoch, let err else { return }
            let a = NSAlert()
            a.messageText = s.loopImportFailed(url.lastPathComponent)
            a.informativeText = s.loopImportReason(err)
            a.runModal()
        }
        if core.hasMaterial {
            let version = core.materialVersion, occupancy = core.occupancyEpoch
            let affected = engine.loopPatterns(channel)
            let alert = NSAlert()
            alert.messageText = s.loopImportItem
            alert.informativeText = s.loopAffected(affected.map { ArrangementView.letter($0) }.joined(separator: ", "))
            alert.addButton(withTitle: s.loopNewTrack).isEnabled = engine.rack.canAddChannel && engine.canGrowTracks
            alert.addButton(withTitle: s.loopReplace)
            alert.addButton(withTitle: s.cancel).keyEquivalent = "\u{1b}"
            let response = alert.runModal()
            guard engine.documentEpoch == epoch else { return }
            if response == .alertFirstButtonReturn {
                engine.importAsNewLoop(url, action: s.undoLoopImport, done: finish)
                return
            }
            guard response == .alertSecondButtonReturn else { return }
            guard engine.rack.loopCore(for: channel) === core, core.materialVersion == version,
                  core.occupancyEpoch == occupancy, engine.loopPatterns(channel) == affected else { finish(.busy); return }
        }
        engine.importAudioLoopUndoable(channel, url: url, actionName: s.undoLoopImport, done: finish)
    }

    static func open(engine: SequencerEngine, channel: UUID, s: Str) {
        let document = engine.documentEpoch
        let p = NSOpenPanel()
        p.allowedContentTypes = [.audio]
        p.allowsMultipleSelection = false
        p.message = s.loopImportTip
        p.directoryURL = FoFFolders.folder(.loops, german: FoFFolders.german)       // v1.20.157
        guard p.runModal() == .OK, engine.documentEpoch == document, let url = p.url else { return }
        load(url, engine: engine, channel: channel, s: s)
    }
}

private struct LoopWaveMenu: ViewModifier {
    @Environment(\.sequencerEngine) private var engine
    @AppStorage("appLanguage") private var lang = "en"
    let display: AudioLoopDisplay

    func body(content: Content) -> some View {
        let s = Str(lang), id = display.channelID, st = display.status
        content.contentShape(Rectangle()).contextMenu {
            if let engine {
                // Leere Aufnahme: Datei importieren steht oben (Stephan, v1.20.475).
                Button(s.loopImportItem) {
                    DispatchQueue.main.async { LoopFileImport.open(engine: engine, channel: id, s: s) }
                }.disabled(!st.isQuiescent)
                Divider()
                Button(s.loopPassMenu) { engine.undoAudioLoopPassUndoable(id, actionName: s.undoLoopPass) }
                    .disabled(!st.canUndo)
                Button(s.loopLengthMenu) {
                    NSMenu.popUpAtMouse {
                        LoopLength(engine: engine, display: display, s: s)
                            .lengthMenu(display.settings, hasMaterial: display.status.hasMaterial)
                    }
                }
                Divider()
                Button(s.loopDeleteRecording, role: .destructive) {
                    engine.clearAudioLoopUndoable(id, actionName: s.undoLoopClear)
                }.disabled(!st.hasMaterial || !st.isQuiescent)
            }
        }
    }
}

struct PedalMenuItems: View {
    let engine: SequencerEngine
    let channel: UUID
    let s: Str
    @ObservedObject private var hub: ControllerHub

    init(engine: SequencerEngine, channel: UUID, s: Str) {
        self.engine = engine
        self.channel = channel
        self.s = s
        hub = engine.controllers
    }

    var body: some View {
        Button(s.pedalTarget) { engine.selectLoopTarget(channel) }
        Button(s.looperPedalLearnMenu + " …") {
            PedalPanel.shared.open(engine, channel: channel, s: s)
        }
        if let pedal = hub.projectPedal {
            Button(s.looperPedalRemoveMenu + " (CC \(pedal.cc))") {
                engine.setLooperPedalUndoable(channel, nil, actionName: s.undoLooperPedal)
            }
        }
    }
}

private final class PedalPanel: NSObject, NSWindowDelegate {
    static let shared = PedalPanel()
    private var window: NSPanel?
    private weak var engine: SequencerEngine?
    private var session = 0

    func open(_ engine: SequencerEngine, channel: UUID, s: Str) {
        window?.close()
        guard let c = engine.rack.channel(channel), c.audioLoop != nil else { return }
        engine.learnLooperPedal(channel: channel)
        guard case .controller = engine.controllers.phase else { return }
        self.engine = engine
        session = engine.controllers.learnSession
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 290),
                            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        panel.titlebarAppearsTransparent = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.backgroundColor = NSColor(VintageTheme.panelDark)
        panel.isReleasedWhenClosed = false
        panel.title = s.looperPedalLearnMenu
        panel.level = .floating
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: PedalStatus(hub: engine.controllers, name: c.name, s: s) {
            [weak panel] in panel?.close()
        })
        window = panel
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? NSPanel, panel === window else { return }
        window = nil
        if let engine, engine.controllers.learnSession == session { engine.cancelControllerLearn(announce: false) }
    }
}

/// Lernfenster des Projektpedals (v1.20.474, Stephan: „sehr basic“): FoF-Fläche, gezeichnetes Pedal mit Lampe
/// (wartet: pulsiert bernstein; erkannt: grün), Spurname, klare Rückmeldung mit CC, Kanal und Gerät.
private struct PedalStatus: View {
    @ObservedObject var hub: ControllerHub
    let name: String
    let s: Str
    let close: () -> Void

    var body: some View {
        let found = hub.learnedPedal
        VStack(spacing: 14) {
            Text(s.looperPedalLearnMenu.uppercased())
                .font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textSecondary)
                .padding(.top, 22)
            TimelineView(.periodic(from: .now, by: 0.05)) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                let glow = found != nil ? 1 : 0.35 + 0.65 * abs(sin(t * 2.2))
                PedalGlyph(lamp: found != nil ? .green : VintageTheme.amberBright, glow: glow, pressed: found != nil)
                    .frame(width: 120, height: 92)
            }
            Text(name).font(VintageTheme.monoBold).foregroundColor(VintageTheme.textAmber).lineLimit(1)
            VStack(spacing: 4) {
                if let p = found {
                    Text(s.pedalDetected(p.cc, p.midiChannel ?? 1))
                        .font(VintageTheme.monoMedium).foregroundColor(VintageTheme.textPrimary)
                    if let source = p.sourceName {
                        Text(source).font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textSecondary).lineLimit(1)
                    }
                } else {
                    Text(s.pedalWaiting).font(VintageTheme.monoMedium).foregroundColor(VintageTheme.textPrimary)
                }
            }
            .frame(height: 36)
            Button(found == nil ? s.cancel : s.done, action: close)
                .buttonStyle(VintageSmallButtonStyle(isActive: found != nil))
                .keyboardShortcut(found == nil ? .cancelAction : .defaultAction)
                .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MetalSurface(tone: .darkMetal))
        .onValueChange(of: hub.phase) { phase in
            if phase == .idle && hub.learnedPedal == nil { close() }
        }
    }
}

/// Fußpedal von der Seite: Grundplatte, schräge Trittplatte (gedrückt flacher), Lampe vorn.
/// Sustain-Pedal in Seitenansicht (v1.20.477, Stephan): schwarzes Gummigehäuse, verchromter Klavierpedal-Hebel am
/// hinteren Scharnier, Kabel nach hinten, Leuchtdiode vorn. `pressed` legt den Hebel auf das Gehäuse.
private struct PedalGlyph: View {
    let lamp: Color
    let glow: Double
    let pressed: Bool
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            // Schatten auf dem Boden.
            ctx.fill(Path(ellipseIn: CGRect(x: w * 0.04, y: h * 0.86, width: w * 0.90, height: h * 0.10)),
                     with: .color(.black.opacity(0.45)))
            // Kabel aus der Rückseite.
            var cable = Path()
            cable.move(to: CGPoint(x: w * 0.90, y: h * 0.70))
            cable.addCurve(to: CGPoint(x: w, y: h * 0.90), control1: CGPoint(x: w * 1.02, y: h * 0.68),
                           control2: CGPoint(x: w * 0.92, y: h * 0.92))
            ctx.stroke(cable, with: .color(Color(white: 0.08)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            // Gehäuse: Keil, hinten hoch, vorn flach, gerundete Kanten.
            var body = Path()
            body.move(to: CGPoint(x: w * 0.10, y: h * 0.88))
            body.addLine(to: CGPoint(x: w * 0.06, y: h * 0.80))
            body.addQuadCurve(to: CGPoint(x: w * 0.12, y: h * 0.73), control: CGPoint(x: w * 0.06, y: h * 0.73))
            body.addLine(to: CGPoint(x: w * 0.80, y: h * 0.52))
            body.addQuadCurve(to: CGPoint(x: w * 0.92, y: h * 0.58), control: CGPoint(x: w * 0.91, y: h * 0.50))
            body.addLine(to: CGPoint(x: w * 0.92, y: h * 0.84))
            body.addQuadCurve(to: CGPoint(x: w * 0.88, y: h * 0.88), control: CGPoint(x: w * 0.92, y: h * 0.88))
            body.closeSubpath()
            ctx.fill(body, with: .linearGradient(Gradient(colors: [Color(white: 0.24), Color(white: 0.06)]),
                                                 startPoint: CGPoint(x: 0, y: h * 0.5), endPoint: CGPoint(x: 0, y: h * 0.9)))
            ctx.stroke(body, with: .color(.white.opacity(0.10)), lineWidth: 1)
            // Gummifuß.
            ctx.fill(Path(roundedRect: CGRect(x: w * 0.10, y: h * 0.87, width: w * 0.78, height: h * 0.03), cornerRadius: 1),
                     with: .color(Color(white: 0.03)))
            // Hebel um das Scharnier gedreht; vorn angehoben, getreten flach.
            let hinge = CGPoint(x: w * 0.82, y: h * 0.50)
            var lever = ctx
            lever.translateBy(x: hinge.x, y: hinge.y)
            lever.rotate(by: .degrees(pressed ? 0 : 11))
            let len = w * 0.78
            var plate = Path()
            plate.move(to: CGPoint(x: 4, y: -4))
            plate.addLine(to: CGPoint(x: -len + 10, y: -3))
            plate.addQuadCurve(to: CGPoint(x: -len - 2, y: -9), control: CGPoint(x: -len - 2, y: -2))   // Spitze leicht hoch
            plate.addQuadCurve(to: CGPoint(x: -len + 2, y: 3), control: CGPoint(x: -len - 8, y: 2))
            plate.addLine(to: CGPoint(x: 4, y: 4))
            plate.closeSubpath()
            // Neigung des Gehäuses: der Hebel folgt der Oberkante.
            lever.rotate(by: .radians(-atan2(h * 0.21, w * 0.68)))
            lever.fill(plate, with: .linearGradient(Gradient(colors: [Color(white: 0.95), Color(white: 0.62), Color(white: 0.30)]),
                                                    startPoint: CGPoint(x: 0, y: -9), endPoint: CGPoint(x: 0, y: 4)))
            lever.stroke(plate, with: .color(.black.opacity(0.55)), lineWidth: 0.8)
            var shine = Path()
            shine.move(to: CGPoint(x: -4, y: -1.5)); shine.addLine(to: CGPoint(x: -len + 12, y: -0.8))
            lever.stroke(shine, with: .color(.white.opacity(0.8)), lineWidth: 0.8)
            // Scharnier.
            let hr = CGRect(x: hinge.x - 4, y: hinge.y - 4, width: 8, height: 8)
            ctx.fill(Path(ellipseIn: hr), with: .color(Color(white: 0.45)))
            ctx.stroke(Path(ellipseIn: hr), with: .color(.black.opacity(0.6)), lineWidth: 1)
            // Leuchtdiode vorn am Gehäuse.
            let r: CGFloat = 3.5, c = CGPoint(x: w * 0.30, y: h * 0.79)
            let led = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
            ctx.fill(Path(ellipseIn: led.insetBy(dx: -6, dy: -6)), with: .color(lamp.opacity(0.28 * glow)))
            ctx.fill(Path(ellipseIn: led), with: .color(lamp.opacity(0.25 + 0.75 * glow)))
            ctx.stroke(Path(ellipseIn: led), with: .color(.black.opacity(0.6)), lineWidth: 1)
        }
        .accessibilityHidden(true)
    }
}

struct LoopTargetHeader: ViewModifier {
    let engine: SequencerEngine
    let channel: UUID?

    func body(content: Content) -> some View {
        content.contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded {
                if let channel { engine.selectLoopTarget(channel) }
            })
            .overlay(LoopTargetBorder(hub: engine.controllers, channel: channel).allowsHitTesting(false))
    }
}

private struct LoopTargetBorder: View {
    @ObservedObject var hub: ControllerHub
    let channel: UUID?
    var body: some View {
        if channel != nil && hub.pedalTarget == channel {
            RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor, lineWidth: 2)
        }
    }
}

struct LoopPedalBadge: View {
    let engine: SequencerEngine
    @ObservedObject var hub: ControllerHub
    let channel: UUID?
    let s: Str

    private var selected: Bool { channel != nil && hub.pedalTarget == channel }
    private var label: String {
        guard selected, hub.projectPedal != nil else { return s.loopBadge }
        switch hub.pedalMode {
        case .unavailable: return "—"
        case .free: return s.pedalFree
        case .closing, .ending: return s.pedalClose
        case .play: return s.pedalPlay
        case .meter(let label): return label
        case .tempo(let bpm, let bars): return s.pedalTempo(bpm, bars)
        }
    }

    var body: some View {
        Button {
            if let channel { engine.selectLoopTarget(channel) }
        } label: {
            HStack(spacing: 2) {
                if selected { Image(systemName: "checkmark") }
                Text(label)
            }
            .font(.system(size: 9, weight: .heavy, design: .monospaced))
            .lineLimit(1).fixedSize()
            .foregroundColor(selected ? .white : .black)
            .padding(.horizontal, 4).frame(height: 18)
            .background(RoundedRectangle(cornerRadius: 3).fill(selected ? Color.accentColor : Color.red.opacity(0.8)))
        }
        .buttonStyle(.fullArea)
        .help(s.pedalTarget)
        .accessibilityLabel(s.pedalTarget)
        .accessibilityValue(label == "—" ? s.pedalUnavailable : label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
