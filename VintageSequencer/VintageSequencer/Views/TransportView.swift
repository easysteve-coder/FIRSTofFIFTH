import SwiftUI

struct TransportView: View {
    @EnvironmentObject var engine: SequencerEngine
    @EnvironmentObject private var ts: TransportState
    @EnvironmentObject private var pes: PresetEditorState
    @EnvironmentObject private var mls: MIDILearnState
    @EnvironmentObject private var stepWidthState: StepWidthState
    @EnvironmentObject private var notesStore: NotesStore
    @State private var showQuickCapture = false
    @State private var showNotesReader  = false

    @AppStorage("showTooltips")  private var showTooltips: Bool   = true
    @AppStorage("appLanguage")   private var lang:         String = "en"
    private var s: Str { Str(lang) }
    private func tip(_ text: String) -> String { showTooltips ? text : "" }

    /// GUI-01-R1: Außenhöhe der Positionsanzeige (BPM seit v1.18.22 in der Anzeige, Swing seit v1.18.34 als kleiner Regler ohne Platte).
    private static let plateHeight: CGFloat = 84

    // Maps internal 50–75 range to display 0–100%
    private var swingBinding: Binding<Double> {
        Binding(
            get: { (pes.swing - 50.0) * 4.0 },
            set: { pes.swing = ($0 / 4.0) + 50.0 }
        )
    }

    @State private var compact = false

    var body: some View {
        let _ = LayoutDiag.mark() ? Self._printChanges() : ()
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                transport
                if compact { Spacer(minLength: 0) } else { tools }
            }
            if compact {
                HStack(spacing: 0) { tools }
                    .padding(.horizontal, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: compact ? 148 : 100)
        .background(GeometryReader { geo in
            Color.clear.onValueChange(of: geo.size.width < 1440, initial: true) { compact = $0 }
        })
        .background(MetalSurface(tone: .darkMetal))
        .overlay(
            Rectangle()
                .fill(Color.black.opacity(0.7))
                .frame(height: 1),
            alignment: .bottom
        )
    }

    @ViewBuilder private var transport: some View {
        Group {
            // ── Logo ─────────────────────────────────────────────────────
            VStack(alignment: .leading, spacing: 1) {
                // GUI-01-R1: Produktname hat Vorrang vor Untertitel/Dateiname und wird nie gekürzt.
                Text("FIRSTofFIFTH")
                    .font(VintageTheme.monoTitle)
                    .foregroundColor(VintageTheme.textAmber)
                    .lineLimit(1)
                    .fixedSize()
                    .layoutPriority(3)
                Text("Polyrhythmic Step Sequencer  v\(VintageTheme.appVersion)")
                    .font(VintageTheme.monoSmall)
                    .foregroundColor(VintageTheme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                // Dateiname + Unsaved-Indicator
                HStack(spacing: 3) {
                    if pes.hasUnsavedChanges {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 5, height: 5)
                    }
                    Text(pes.currentPresetURL?.lastPathComponent ?? "—")
                        .font(VintageTheme.monoMedium)
                        .foregroundColor(pes.hasUnsavedChanges
                            ? Color.orange.opacity(0.9)
                            : VintageTheme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 160, alignment: .leading)
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, 8)
            .layoutPriority(3)

            sep

            // ── Play / Stop ───────────────────────────────────────────────
            HStack(spacing: 10) {
                Button {
                    ts.isPlaying ? engine.stop() : engine.play()
                } label: {
                    Image(systemName: ts.isPlaying ? "stop.fill" : "play.fill")
                        .font(.system(size: 15, weight: .bold))
                        .frame(width: 36, height: 36)
                        .foregroundColor(ts.isPlaying ? .black : VintageTheme.textAmber)
                        .background(
                            ZStack {
                                PlasticKeyBackground(tint: nil, cornerRadius: 5, pressed: ts.isPlaying)
                                if ts.isPlaying {
                                    RoundedRectangle(cornerRadius: 5)
                                        .fill(LinearGradient(colors: [VintageTheme.amberBright, VintageTheme.amber],
                                                             startPoint: .top, endPoint: .bottom))
                                        .padding(1)
                                }
                            }
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.fullArea)
                .help(tip(ts.isPlaying ? s.stopTooltip : s.playTooltip))
                // Slice 12b: XCUI-Smoke-Test-Anker.
                // accessibilityValue spiegelt isPlaying für XCUIElement.value-Assertions.
                .accessibilityIdentifier("playStopButton")
                .accessibilityValue(ts.isPlaying ? "playing" : "stopped")

                // Running LED
                Circle()
                    .fill(ts.isPlaying ? VintageTheme.amberBright : VintageTheme.amberDim)
                    .frame(width: 10, height: 10)
                    .shadow(color: VintageTheme.amber.opacity(ts.isPlaying ? 0.9 : 0),
                            radius: 7)
                    .animation(.easeInOut(duration: 0.12), value: ts.isPlaying)

                // Im Arrangement gibt es die Performance-Aufnahme noch nicht: ausblenden statt dauerhaft grau (v1.20.480).
                if engine.arrangementModel == nil {
                    PerformanceRecordButton(recorder: engine.performance, engine: engine, tip: tip(s.performanceTip))
                }
                PunchButton(state: engine.songState, engine: engine, s: s, tip: tip(s.punchTip))
                MetronomeButtons(state: engine.metronomeState, s: s, tip: tip)
            }
            .padding(.horizontal, 8)

            sep

            // ── Position, Taktart, Tempo wie in Logic (v1.18.21/22) ───────
            PositionDisplayView(hostSync: engine.rack.hostSync)
                .frame(height: Self.plateHeight)
                .padding(.horizontal, 6)

            sep

            // ── Swing: kleiner Drehregler auf der Leiste, ohne Alu-Platte (v1.18.34) ──
            KnobView(label: "SWING", value: swingBinding, range: 0...100, size: 22,
                     accentColor: VintageTheme.amber, resetValue: 0)
                .fixedSize()
                .help(tip(s.swingTooltip))
                .padding(.horizontal, 6)

            sep
        }
    }

    @ViewBuilder private var tools: some View {
        Group {
            // ── Patterns ──────────────────────────────────────────────────
            VStack(spacing: 3) {
                // Wechsel ohne Song: nächster Taktstrich oder Ende Spur 1 (v1.18.24, E3).
                MenuKey(menu: {
                    .of([NSMenuItem.note(s.patternSwitchMenu),
                         ClosureMenuItem(title: s.patternSwitchOnBar, checked: ts.switchOnBar) {
                             engine.setSwitchOnBarUndoable(true, actionName: s.patternSwitchMenu)
                         },
                         ClosureMenuItem(title: s.patternSwitchTrack1, checked: !ts.switchOnBar) {
                             engine.setSwitchOnBarUndoable(false, actionName: s.patternSwitchMenu)
                         }])
                }) {
                    Text("PATTERN " + (ts.switchOnBar ? "▸|" : "▸1"))
                        .font(VintageTheme.monoSmall)
                        .foregroundColor(VintageTheme.textSecondary)
                }
                .fixedSize()
                .help(tip(s.patternSwitchHelp))
                // 16 Patterns (v1.14.0) in zwei Reihen A–H / I–P.
                VStack(spacing: 2) {
                    ForEach(0..<2, id: \.self) { row in
                        HStack(spacing: 2) {
                            ForEach(0..<8, id: \.self) { col in
                                let i = row * 8 + col
                                let name = Pattern.slotNames[i]
                                Button(name) { engine.switchPattern(i) }
                                    .buttonStyle(VintagePatternButtonStyle(
                                        isActive: ts.editedPatternIndex == i,   // gezeigtes Pattern (Plan A1)
                                        isQueued: ts.queuedPatternIndex == i,
                                        compact: true))
                                    .help(tip(ts.queuedPatternIndex == i
                                          ? s.patternQueuedTip(name)
                                          : (i < 9 ? s.patternSwitchTip(name, i + 1)
                                                   : s.patternSwitchTipNoKey(name))))
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 6)

            sep

            // ── MIDI Learn ────────────────────────────────────────────────
            VStack(spacing: 3) {
                Text("LEARN")
                    .font(VintageTheme.monoSmall)
                    .foregroundColor(VintageTheme.textSecondary)
                    .fixedSize()
                Button(mls.learnMode ? "ON" : "OFF") {
                    mls.learnMode.toggle()
                    if !mls.learnMode { mls.learnTarget = nil }
                }
                .buttonStyle(VintageSmallButtonStyle(
                    isActive: mls.learnMode,
                    accent: Color(red: 1.0, green: 1.0, blue: 0.3)))
                .fixedSize()
                // Blinkt, solange Learn an ist (v1.20.37); Animation der Darstellung, kein Neuaufbau.
                .modifier(LearnBlink(active: mls.learnMode))
                .help(tip(mls.learnMode ? s.learnActiveTooltip : s.learnInactiveTooltip))
            }
            .padding(.horizontal, 6)

            Spacer()

            PlayModeLabel(songState: engine.songState, engine: engine)
            AreaControls(state: engine.workspaceState, menu: false)
            sep

            // ── Step-Breite: dezenter Schieber rechts (v1.13.10) ─────────────
            // Gleiche Binding-Strecke wie zuvor: StepWidthState.size, 16…120.
            HStack(spacing: 4) {
                Image(systemName: "arrow.left.and.right")
                    .font(.system(size: 14))
                    .foregroundColor(VintageTheme.textSecondary)
                ZoomSlider(value: $stepWidthState.size, range: StepWidthState.range,
                           label: s.stepWidthLabel, preview: stepWidthState.preview, viewport: engine.viewportController)
                    .controlSize(.mini)
                    .tint(VintageTheme.textDim)
                    .frame(width: 64)
                    .accessibilityLabel(s.stepWidthLabel)
            }
            .padding(.trailing, 10)
            .help(tip(s.stepWidthLabel))

            // ── Notes: Quick Capture ──────────────────────────────────────
            Button {
                showQuickCapture.toggle()
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 15))
                    .foregroundColor(showQuickCapture
                        ? VintageTheme.textAmber
                        : VintageTheme.textSecondary)
                    .frame(width: 28, height: 36)
            }
            .buttonStyle(.fullArea)
            .accessibilityLabel(s.quickNoteButton)
            .help(tip(s.quickNoteButton))
            .popover(isPresented: $showQuickCapture, arrowEdge: .bottom) {
                QuickCaptureView(store: notesStore)
            }

            // ── Notes: Reader ─────────────────────────────────────────────
            Button {
                showNotesReader = true
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "note.text")
                        .font(.system(size: 15))
                        .foregroundColor(showNotesReader ? VintageTheme.textAmber : VintageTheme.textSecondary)
                        .frame(width: 28, height: 36)
                    if !notesStore.entries.isEmpty {
                        Text("\(min(notesStore.entries.count, 99))")
                            .font(.system(size: 7, weight: .bold, design: .monospaced))
                            .foregroundColor(.black)
                            .padding(.horizontal, 3)
                            .padding(.vertical, 1)
                            .background(VintageTheme.amber)
                            .clipShape(Capsule())
                            .offset(x: 4, y: 2)
                    }
                }
            }
            .buttonStyle(.fullArea)
            .padding(.trailing, 4)
            .accessibilityLabel(s.notesButton)
            .help(tip(s.notesButton))
            .sheet(isPresented: $showNotesReader) {
                NotesReaderView(store: notesStore)
            }

            sep

            // ── Settings ──────────────────────────────────────────────────
            Button {
                SettingsWindow.shared.open(engine: engine)
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 15))
                    .foregroundColor(VintageTheme.textSecondary)
                    .frame(width: 28, height: 36)
            }
            .buttonStyle(.fullArea)
            .padding(.trailing, 8)
            .accessibilityLabel(s.settingsMenuItem)
            .help(tip(s.settingsTooltip + "  ⌘,"))
            // App-Menü „Einstellungen …" (⌘,) öffnet dasselbe Fenster (v1.20.227: eigenes Fenster statt Blatt).
            .onReceive(NotificationCenter.default.publisher(for: .fofOpenSettings)) { _ in
                SettingsWindow.shared.open(engine: engine)
            }
        }
    }

    // MARK: - Helpers

    private var sep: some View {
        // Gravur: dunkle Rille mit heller Kante rechts (Licht links oben)
        HStack(spacing: 0) {
            Rectangle().fill(Color.black.opacity(0.6)).frame(width: 1)
            Rectangle().fill(Color.white.opacity(0.10)).frame(width: 1)
        }
        .frame(height: 52)
        .padding(.horizontal, 1)
    }
}

extension Notification.Name {
    /// App-Menü → Einstellungen öffnen.
    static let fofOpenSettings = Notification.Name("fofOpenSettings")
}

/// Langsames Blinken (1 Hz) als wiederholte Deckkraft-Animation — läuft in Core Animation,
/// die Transportleiste baut dafür nicht neu (v1.20.37).
private struct LearnBlink: ViewModifier {
    let active: Bool
    @State private var dim = false
    func body(content: Content) -> some View {
        content
            .opacity(active && dim ? 0.35 : 1)
            .onAppear { if active { start() } }
            .onValueChange(of: active) { on in if on { start() } else { withAnimation(.default) { dim = false } } }
    }
    private func start() {
        dim = false
        withAnimation(.easeInOut(duration: 0.5).repeatForever(autoreverses: true)) { dim = true }
    }
}

/// Taste „Performance aufnehmen“ (v1.20.258, Etappe 7): vorgemerkt rot umrandet, während der Mitschrift rot gefüllt.
/// Metronom und Einzähler (v1.20.333): zwei Tasten, Einstellungen per Rechtsklick.
private struct MetronomeButtons: View {
    @ObservedObject var state: MetronomeState
    let s: Str
    let tip: (String) -> String

    var body: some View {
        HStack(spacing: 2) {
            Button { state.on.toggle() } label: {
                Image(systemName: "metronome")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(state.on ? VintageTheme.amberBright : VintageTheme.textAmber.opacity(0.55))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.fullArea)
            .help(tip(s.metronomeTip))
            .accessibilityLabel(s.metronomeLabel)
            .accessibilityValue(state.on ? s.stateOn : s.stateOff)
            .contextMenu {
                check(s.metronomeOnlyRecording, state.onlyRecording) { state.onlyRecording = true }
                check(s.metronomeAlways, !state.onlyRecording) { state.onlyRecording = false }
                Divider()
                check(s.metronomeQuiet, abs(state.volume - 0.25) < 0.01) { state.volume = 0.25 }
                check(s.metronomeMedium, abs(state.volume - 0.5) < 0.01) { state.volume = 0.5 }
                check(s.metronomeLoud, abs(state.volume - 1) < 0.01) { state.volume = 1 }
            }
            Button { state.countIn.toggle() } label: {
                Text("1234")
                    .font(.system(size: 9, weight: .heavy, design: .monospaced))
                    .foregroundColor(state.countIn ? VintageTheme.amberBright : VintageTheme.textAmber.opacity(0.55))
                    .frame(width: 30, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.fullArea)
            .help(tip(s.countInTip))
            .accessibilityLabel(s.countInLabel)
            .accessibilityValue(state.countIn ? s.stateOn : s.stateOff)
            .contextMenu {
                ForEach([1, 2], id: \.self) { n in check(s.countInBars(n), state.countInBars == n) { state.countInBars = n } }
            }
        }
    }

    @ViewBuilder private func check(_ title: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if on { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }
}

private struct PunchButton: View {
    @ObservedObject var state: SongState
    let engine: SequencerEngine
    let s: Str
    let tip: String

    var body: some View {
        Button(s.punch) {
            if !state.punch, (state.arrangement?.cycle ?? state.song.cycle) == nil {
                engine.showTransportHint(s.punchMissing)
                return
            }
            state.punch.toggle()
            engine.rack.linear.refresh()
        }
        .buttonStyle(VintageSmallButtonStyle(isActive: state.punch, accent: .red))
        .accessibilityAddTraits(state.punch ? .isSelected : [])
        .help(tip)
    }
}

private struct PerformanceRecordButton: View {
    @ObservedObject var recorder: PerformanceRecorder
    let engine: SequencerEngine
    let tip: String
    var body: some View {
        let s = engine.strings
        Button { engine.setPerformanceArmed(!recorder.armed) } label: {
            Image(systemName: recorder.recording ? "record.circle.fill" : "record.circle")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(recorder.armed || recorder.recording ? .red : VintageTheme.textAmber.opacity(0.7))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.fullArea)
        // Im Arrangement erst mit dem Pattern-Teil (Z2a-3a, Codex 118 §.400).
        .disabled(engine.arrangementModel != nil)
        .help(engine.arrangementModel != nil ? s.arrangementLinearOnly : tip)
        .accessibilityLabel(s.performanceLabel)
        .accessibilityValue(recorder.recording ? s.performanceStateRecording : recorder.armed ? s.performanceStateOn : s.performanceStateOff)
    }
}


/// Was Play spielt (Plan A3): „SONG“ mit Fokus im Arrangement (und mindestens einem Abschnitt), sonst „PATTERN X“ —
/// das gezeigte Pattern in Schleife.
private struct PlayModeLabel: View {
    @ObservedObject var songState: SongState
    let engine: SequencerEngine
    @EnvironmentObject private var ts: TransportState
    @AppStorage("appLanguage") private var lang: String = "en"
    @AppStorage("showTooltips") private var showTooltips: Bool = true
    var body: some View {
        let s = Str(lang)
        let song = songState.song.enabled && engine.playSong.isActive   // auch rein lineare Projekte (Z1a)
        Text(song ? s.playModeSong : s.playModePattern(Pattern.slotNames[ts.currentPatternIndex]))
            .font(VintageTheme.monoSmall)
            .foregroundColor(song ? VintageTheme.textAmber : VintageTheme.textSecondary)
            .frame(minWidth: 74)
            .help(showTooltips ? s.playModeTip : "")
            .accessibilityLabel(s.playModeTip)
    }
}
