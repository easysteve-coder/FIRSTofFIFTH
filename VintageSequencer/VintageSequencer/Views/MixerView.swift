import SwiftUI
import UniformTypeIdentifiers

// MARK: - MixerDock

/// Mischpult am unteren Fensterrand, ein-/ausblendbar über die Transportleiste.
///
/// Kanalzüge nebeneinander (horizontal scrollbar), Summe fest ganz rechts. Aufbau und
/// Bedienung der Züge folgen Planarium (seit v1.13.5 Element für Element, vgl.
/// `MixerControls.swift`); die Flächen sind FoF-Materialbausteine (`VintageMaterials`).
///
/// **Beobachtung.** Das Dock beobachtet nur das `InstrumentRack`. Pegelanzeigen und
/// Regler im Zug sind Blatt-Views mit eigenem Zustand — sie invalidieren weder Züge noch Lanes.
struct MixerDock: View {
    // + Kanal-EQ-Bild (v1.18.11), damit der Fader nicht kürzer wird.
    static let minHeight: CGFloat = 340 + 34
    static let maxHeight: CGFloat = 420 + 34
    static let stripWidth: CGFloat = 72

    @EnvironmentObject private var engine: SequencerEngine
    @AppStorage("appLanguage") private var lang: String = "en"

    @AppStorage("showAssistant") private var showAssistant = false

    var body: some View {
        HStack(spacing: 0) {
            MixerContent(rack: engine.rack, s: Str(lang))
            // KI-Chat neben den Kanalzügen (v1.20.70); klappt mit dem Mixer weg (Stephan, v1.20.71).
            if showAssistant {
                Divider()
                AssistantPanel(model: AssistantHub.model(for: engine))
            }
        }
        .frame(minHeight: Self.minHeight, maxHeight: Self.maxHeight)
    }
}

private struct MixerContent: View {
    @ObservedObject var rack: InstrumentRack
    let s: Str
    @EnvironmentObject private var engine: SequencerEngine

    /// Einmal beim Einblenden gelesen — die Systemabfrage ist nicht billig.
    @State private var instruments: [InstrumentRack.ComponentInfo] = []
    @State private var effects:     [InstrumentRack.ComponentInfo] = []
    @State private var deleting: UUID?

    var body: some View {
        HStack(spacing: 0) {
            // ── Linke Leiste: Titel, Kanal hinzufügen ──────────────────────
            VStack(spacing: 8) {
                Button {
                    rack.addChannel(name: s.rackDefaultChannelName(rack.channels.count + 1))
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(VintageTheme.textAmber)
                        .frame(width: 24, height: 24)
                        .background(PlasticKeyBackground())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.fullArea)
                .disabled(!rack.canAddChannel)
                .help(s.rackAddChannelHelp)
                Text("MIXER")
                    .font(VintageTheme.monoSmall)
                    .foregroundColor(VintageTheme.textSecondary)
                    .rotationEffect(.degrees(-90))
                    .fixedSize()
                    .frame(width: 26, height: 52)
                Spacer()
            }
            .padding(.top, 10)
            .frame(width: 34)

            // ── Kanalzüge ──────────────────────────────────────────────────
            if rack.channels.isEmpty {
                Text(s.rackEmptyHint)
                    .font(VintageTheme.monoSmall)
                    .foregroundColor(VintageTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let trackIDs = engine.currentPattern.tracks.map(\.id)
                let rate = rack.outputSampleRate
                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(alignment: .bottom, spacing: 0) {
                        ForEach(Array(rack.channels.enumerated()), id: \.element.id) { i, ch in
                            strip(i, ch, trackIDs: trackIDs, sampleRate: rate)
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .bottom)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // ── Summe ──────────────────────────────────────────────────────
            SumStrip(rack: rack, s: s)
        }
        .background(MetalSurface(tone: .darkMetal))
        .overlay(Rectangle().fill(Color.black.opacity(0.7)).frame(height: 1), alignment: .top)
        .onAppear {
            instruments = rack.availableInstruments()
            effects     = rack.availableEffects()
        }
        .alert(s.mixerDeleteTitle, isPresented: Binding(get: { deleting != nil },
                                                        set: { if !$0 { deleting = nil } })) {
            Button(s.cancel, role: .cancel) { deleting = nil }
            Button(s.rackRemoveChannel, role: .destructive) {
                if let id = deleting { rack.removeChannel(id) }
                deleting = nil
            }
        } message: {
            Text(s.mixerDeleteMessage(deleting.map(tracksPlaying) ?? 0))
        }
    }

    /// Spuren (über alle Patterns), die den Kanal spielen.
    private func tracksPlaying(_ id: UUID) -> Int {
        engine.patterns.reduce(0) { $0 + $1.tracks.filter { $0.instrumentID == id }.count }
    }

    /// Ohne Spuren auf dem Kanal wird sofort gelöscht, sonst erst nach Rückfrage.
    private func requestDelete(_ id: UUID) {
        if tracksPlaying(id) == 0 { rack.removeChannel(id) } else { deleting = id }
    }
}

// MARK: - Gemeinsames Raster

/// Eine senkrechte Schiene für alle Züge und die Summe: Platzbereich oben, darunter
/// Pan · dB · Fader/Meter · Taster · Nummer · Name. Nur der Fader gibt bei wenig Höhe nach.
private enum StripRail {
    static let spacing: CGFloat = 4
    static let slotSpacing: CGFloat = 3
    static let slotAreaHeight = MixerSlotRow.height * 5 + slotSpacing * 4
    static let eqHeight = ChannelEQThumbnail.height
    static let panHeight: CGFloat = 32
    static let levelHeight: CGFloat = 18
    static let faderMin: CGFloat = 80
    static let faderMax: CGFloat = 150
    static let actionsHeight: CGFloat = 22
    static let numberHeight: CGFloat = 10
    static let nameHeight: CGFloat = 22
}

// MARK: - ChannelStrip

private struct ChannelStrip: View {
    let rack: InstrumentRack
    let channel: InstrumentChannelData
    let number: Int
    let s: Str
    let instruments: [InstrumentRack.ComponentInfo]
    let effects:     [InstrumentRack.ComponentInfo]
    let isHighlighted: Bool
    // Rack-Zustand dieses Kanals als Werte (v1.20.13): der Zug vergleicht seine Eingänge und
    // läuft nur neu, wenn sich etwas für IHN ändert — nicht bei jedem Fader eines anderen.
    let instrumentStatus: InstrumentRack.SlotStatus
    /// Ruht (v1.20.109): Instrument rechnet nicht, bis eine Spur es braucht.
    let sleeping: Bool
    /// Eingefroren bzw. Fortschritt des Einfrierens (v1.20.113).
    let frozen: Bool
    let freezeProgress: Double?
    let effectStatuses: [InstrumentRack.SlotStatus]?
    let audioRunning: Bool
    let auxAvailability: InstrumentRack.AuxAddAvailability?
    let outputSampleRate: Double?
    let canAddChannel: Bool
    /// Pegel des Kanals (erst da, wenn der Kanal im Graphen lebt).
    let meter: LevelMeter?
    /// Spuren des Patterns (Farbstreifen der zugeordneten Spuren).
    let trackIDs: [UUID]
    let onDelete: () -> Void

    // Nur Aktionsziel, nicht beobachtet (EngineEnvironment.swift).
    @Environment(\.sequencerEngine) private var engineRef
    private var engine: SequencerEngine {
        guard let engineRef else { fatalError("\\.sequencerEngine fehlt in der Umgebung (MainView setzt sie)") }
        return engineRef
    }
    @State private var isRenaming = false

    var body: some View {
        #if DEBUG
        let _ = BodyRunCounter.shared.count("ChannelStrip")
        #endif
        VStack(spacing: StripRail.spacing) {
            // ── Plätze: Instrument, vier Inserts in Signalfolge ────────────
            VStack(spacing: StripRail.slotSpacing) {
                if channel.audioLoop != nil {
                    // Audio-Loop-Kanal (v1.15.0): Quelle ist der Loop, keine Instrumentwahl.
                    MixerSlotRow(title: s.mixerAudioLoopSource, tint: .red, isOn: true,
                                 canToggle: false, canOpen: false, toggle: {}, open: {},
                                 choices: [], s: s)
                } else if channel.auxInput != nil {
                    // Aux-Kanal (v1.19.0): Eingang ist ein weiterer Ausgang eines Instruments.
                    AuxInputSlot(rack: rack, routing: rack.auxRouting, channel: channel, s: s)
                } else {
                InstrumentSlotTitle(routing: rack.auxRouting, channelID: channel.id, s: s,
                                    base: Self.title(channel.instrument?.name, instrumentStatus)
                                        + (channel.renderRate.map { " · " + s.kHz($0) } ?? "")
                                        + (sleeping ? " · " + s.mixerSleeping : "")
                                        + (frozen ? " · " + s.mixerFrozen : "")
                                        + (freezeProgress.map { " · " + s.mixerFreezing($0) } ?? "")) { title in
                MixerSlotRow(title: title,
                             tint: MixerChrome.purple,
                             isOn: instrumentStatus == .ready && channel.instrument?.bypassed == false,
                             canToggle: instrumentStatus == .ready,
                             canOpen: instrumentStatus == .ready,
                             toggle: { rack.setInstrumentEnabled(channel.instrument?.bypassed ?? false, for: channel.id) },
                             open: { rack.openInstrumentEditor(channel.id) },
                             choices: instrumentChoices, s: s)
                }
                }
                ForEach(0..<InstrumentRack.maxEffectsPerChannel, id: \.self) { i in
                    let fx = channel.effects.indices.contains(i) ? channel.effects[i] : nil
                    let status = effectStatus(i)
                    MixerSlotRow(title: Self.title(fx?.name, status),
                                 tint: MixerChrome.blue,
                                 isOn: status == .ready && fx?.bypassed == false,
                                 canToggle: status == .ready,
                                 canOpen: status == .ready,
                                 toggle: { if let fx { rack.setEffectBypassed(!fx.bypassed, at: i, in: channel.id) } },
                                 open: { rack.openEffectEditor(channel.id, index: i) },
                                 choices: effectChoices(slot: i, current: fx, status: status), s: s,
                                 dragPayload: fx == nil ? nil : { [rack, id = channel.id] in
                                     rack.effectToken(id, at: i).map { EffectSlotDrag.payload(id, i, $0) }
                                 })
                    .modifier(EffectSlotDrag(rack: rack, channelID: channel.id, index: i, occupied: fx != nil))
                }
            }
            .frame(height: StripRail.slotAreaHeight, alignment: .top)

            // ── Kanal-EQ (v1.18.11) ────────────────────────────────────────
            ChannelEQThumbnail(rack: rack, channelID: channel.id, eq: channel.eq, s: s)
                .frame(height: StripRail.eqHeight)

            // ── Panorama ───────────────────────────────────────────────────
            MixerPanKnob(pan: Double(channel.pan), setPan: { rack.setPan(channel.id, Float($0)) },
                         diameter: StripRail.panHeight, s: s)
                .frame(height: StripRail.panHeight)

            // ── Pegel in dB ────────────────────────────────────────────────
            LevelLabel(position: level.wrappedValue)

            // ── Skala · Fader · Pegelanzeige ───────────────────────────────
            HStack(alignment: .bottom, spacing: 1) {
                MixerFaderScale().frame(width: 16)
                MixerFader(value: level, label: s.rackVolume, help: s.mixerFaderHelp).frame(width: 18)
                if let meter {
                    MixerStereoMeter(meter: meter, running: audioRunning, s: s).frame(width: 26)
                }
            }
            .frame(minHeight: StripRail.faderMin, maxHeight: StripRail.faderMax)

            // ── Mute · Solo ────────────────────────────────────────────────
            HStack(spacing: 4) {
                MixerChannelButton(symbol: "speaker.slash", isOn: channel.isMuted, activeColor: .orange,
                                   label: "Mute", help: s.rackMuteHelp) {
                    rack.setMuted(channel.id, !channel.isMuted)
                }
                MixerChannelButton(symbol: "headphones", isOn: channel.isSoloed, activeColor: .yellow,
                                   label: "Solo", help: s.mixerSoloHelp) {
                    rack.setSoloed(channel.id, !channel.isSoloed)
                }
                // Multi-Out (v1.19.0, wie Logic): Instrument mit weiteren Ausgängen. Ohne freien
                // Ausgang oder bei vollem Mixer ausgegraut mit Grund (Codex M5-04).
                if let avail = auxAvailability {
                    MixerChannelButton(symbol: "plus", isOn: false, activeColor: MixerChrome.teal,
                                       label: s.mixerAuxAdd, help: auxAddHelp(avail)) {
                        rack.addAuxChannel(for: channel.id)
                    }
                    .disabled(avail.bus == nil)
                }
            }
            .frame(height: StripRail.actionsHeight)
            .padding(.top, 4)

            // ── Nummer · Name ──────────────────────────────────────────────
            Text(String(format: "%02d", number))
                .font(.system(size: 9, weight: .semibold).monospacedDigit())
                .foregroundColor(Mat.inkOnLightSecondary)
                .frame(height: StripRail.numberHeight)
            nameField
        }
        .padding(.horizontal, 5)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .frame(width: MixerDock.stripWidth)
        .background(MetalSurface(tone: .lightAluminium))
        .overlay(Rectangle().stroke(isHighlighted ? Color.orange : Color.black.opacity(0.35),
                                    lineWidth: isHighlighted ? 2 : 0.5))
        .contextMenu {
            if channel.source.isInstrument {
                // Abtastrate des Instruments (v1.18.9): ein Sampler, der selbst grob umrechnet,
                // rendert so auf der Rate seiner Samples; die Engine rechnet sauber um.
                Menu(s.renderRateMenu) {
                    Button((channel.renderRate == nil ? "✓ " : "   ")
                           + s.renderRateDevice(outputSampleRate)) { rack.setRenderRate(nil, for: channel.id) }
                    ForEach(InstrumentChannelData.renderRates, id: \.self) { r in
                        Button((channel.renderRate == r ? "✓ " : "   ") + s.kHz(r)) { rack.setRenderRate(r, for: channel.id) }
                    }
                }
            }
            if channel.source.isInstrument, channel.auxInput == nil, SoundCatalog.shared.exists {
                Button(s.soundSearchMenu) {
                    SoundBrowserPanel.shared.open(rack: rack, channelID: channel.id, channelName: channel.name, s: s)
                }
            }
            if AppleSampler.isSampler(channel.instrument) {
                Button(s.samplerLoad) { SamplerPanels.chooseAndLoad(channel: channel.id, rack: rack, s: s) }
            }
            Button(s.samplerGrantFolders) { SamplerPanels.grantFolder(suggesting: nil, s: s) }
            Button(s.mixerRename) { isRenaming = true }
            Button(s.mixerDuplicateChannel) { rack.duplicateChannel(channel.id, name: channel.name + " 2") }
                .disabled(!canAddChannel || channel.source.isAux)
            Button(s.rackRemoveChannel) { onDelete() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(s.mixerChannel) \(number): \(channel.name)")
    }

    // Name auf Glas, darunter die Farben der Spuren, die den Kanal spielen.
    // Doppelklick benennt um; das Kontextmenü des Zugs ebenso.
    private var nameField: some View {
        Group {
            if isRenaming {
                RenameEntryField(initial: channel.name,
                                 commit: { rack.rename(channel.id, to: $0) },
                                 end: { isRenaming = false })
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.center)
            } else {
                Text(channel.name).lineLimit(1).frame(maxWidth: .infinity)
            }
        }
        .font(.system(size: MixerChrome.labelSize, weight: .semibold))
        .foregroundColor(.white)
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity)
        .frame(height: StripRail.nameHeight)
        .background(GlassDisplayBackground(cornerRadius: 3))
        .overlay(alignment: .bottom) {
            HStack(spacing: 0) {
                ForEach(engine.currentPattern.tracks, id: \.id) { td in
                    RoutedTrackColor(track: engine.viewModel(for: td), channelID: channel.id)
                }
            }
            .frame(height: 2)
            .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { isRenaming = true }
        .help(s.mixerNameHelp)
    }

    private func auxAddHelp(_ a: InstrumentRack.AuxAddAvailability) -> String {
        switch a {
        case .available(_, let name): return s.mixerAuxAddHelp(name)
        case .allTaken:               return s.mixerAuxAllTaken
        case .rackFull:               return s.mixerAuxRackFull
        }
    }

    private var level: Binding<Double> {
        Binding(get: { FaderLaw.position(forGain: Double(channel.volume)) },
                set: { rack.setVolume(channel.id, Float(FaderLaw.gain(forPosition: $0))) })
    }

    private func effectStatus(_ i: Int) -> InstrumentRack.SlotStatus {
        guard channel.effects.indices.contains(i) else { return .empty }
        return effectStatuses.flatMap { $0.indices.contains(i) ? $0[i] : nil } ?? .loading
    }

    /// „—" leer, „Name …" lädt, „Name !" nicht ladbar.
    private static func title(_ name: String?, _ status: InstrumentRack.SlotStatus) -> String {
        guard let name else { return "—" }
        switch status {
        case .loading: return name + " …"
        case .missing: return name + " !"
        case .ready, .empty: return name
        }
    }

    private var instrumentChoices: [MixerSlotChoice] {
        let current = channel.instrument
        let installed = current.map { c in instruments.contains { $0.ref.isSameComponent(as: c) } } ?? true
        var out: [MixerSlotChoice] = []
        if let current, !installed {
            out.append(.init(id: "unavailable", title: s.mixerUnavailable(current.name), selected: true, action: {}))
        }
        // Klangsuche im Katalog (v1.20.75), nur mit Katalog.
        if SoundCatalog.shared.exists {
            out.append(.init(id: "sound-search", title: s.soundSearchMenu, selected: false) { [rack, channel, s] in
                SoundBrowserPanel.shared.open(rack: rack, channelID: channel.id, channelName: channel.name, s: s)
            })
        }
        out.append(.init(id: "empty", title: s.mixerEmpty, selected: current == nil) {
            rack.setInstrument(nil, for: channel.id)
        })
        // Apple Sampler mit Instrumentdatei (v1.18.16).
        out.append(.init(id: "apple-sampler-load", title: s.samplerLoad, selected: false) { [rack, channel, s] in
            SamplerPanels.chooseAndLoad(channel: channel.id, rack: rack, s: s)
        })
        // Freeze wie in Logic (v1.20.113).
        if current != nil, instrumentStatus == .ready {
            let id = channel.id
            if freezeProgress != nil {
                out.append(.init(id: "freeze-cancel", title: s.freezeCancelMenu, selected: false) { [engine] in engine.thawChannel(id, announce: false) })
            } else if frozen {
                out.append(.init(id: "thaw", title: s.thawMenu, selected: false) { [engine] in engine.thawChannel(id); engine.publishSnapshot() })
            } else if rack.canFreeze(id) {
                out.append(.init(id: "freeze", title: s.freezeMenu, selected: false) { [engine] in engine.freezeChannel(id) })
            }
        }
        if let current, installed {
            let inProc = PluginLifecycle.runsInProcess(current)
            out.append(.init(id: "in-process", title: s.mixerInProcess, selected: inProc) { [rack, channel] in
                rack.setRunsInProcess(!inProc, channel: channel.id, effect: nil)
            })
        }
        out += instruments.map { info in
            .init(id: info.id, title: "\(info.manufacturer) · \(info.ref.name)",
                  selected: current.map { info.ref.isSameComponent(as: $0) } ?? false) {
                rack.setInstrument(info.ref, for: channel.id)
                rack.openInstrumentEditorWhenLoaded(channel.id)
            }
        }
        return out
    }

    private func effectChoices(slot: Int, current: PluginRef?, status: InstrumentRack.SlotStatus) -> [MixerSlotChoice] {
        let installed = current.map { c in effects.contains { $0.ref.isSameComponent(as: c) } } ?? true
        var out: [MixerSlotChoice] = []
        if let current, !installed {
            out.append(.init(id: "unavailable-\(slot)", title: s.mixerUnavailable(current.name), selected: true, action: {}))
        }
        out.append(.init(id: "empty-\(slot)", title: s.mixerEmpty, selected: current == nil) {
            rack.assignEffect(nil, at: slot, in: channel.id)
        })
        if let current, installed {
            let inProc = PluginLifecycle.runsInProcess(current)
            out.append(.init(id: "in-process-\(slot)", title: s.mixerInProcessEffect, selected: inProc) { [rack, channel] in
                rack.setRunsInProcess(!inProc, channel: channel.id, effect: slot)
            })
        }
        out += effects.map { info in
            .init(id: "\(slot)-\(info.id)", title: "\(info.manufacturer) · \(info.ref.name)",
                  selected: current.map { info.ref.isSameComponent(as: $0) } ?? false) {
                rack.assignEffect(info.ref, at: slot, in: channel.id)
            }
        }
        return out
    }
}

/// Eingang eines Aux-Kanals (v1.19.0): „Instrument ▸ Out 1“ oder der Grund, warum keiner anliegt.
/// Auswahl: alle Ausgänge (ab Bus 1) aller Instrumentenkanäle; nach einem Fehler „Erneut verbinden“.
/// Titel des Instrument-Platzes mit Zustand des Zweigausgleichs (v1.19.1): nur Abweichungen vom
/// Normalfall (ausstehend, nicht möglich). Eigenes Blatt, damit nur dieser Platz das Routing beobachtet.
private struct InstrumentSlotTitle<Content: View>: View {
    @ObservedObject var routing: AuxRouting
    let channelID: UUID
    let s: Str
    let base: String
    @ViewBuilder let content: (String) -> Content

    var body: some View {
        content(base + (Self.suffix(routing.compensation[channelID], s).map { " · " + $0 } ?? ""))
    }

    static func suffix(_ c: AuxRouting.Compensation?, _ s: Str) -> String? {
        switch c {
        case .pending:            return s.mixerAuxCompPending
        case .tooLarge(let sec):  return s.mixerAuxCompTooLarge(sec * 1000)
        case .invalid:            return s.mixerAuxCompInvalid
        default:                  return nil
        }
    }
}

private struct AuxInputSlot: View {
    let rack: InstrumentRack
    @ObservedObject var routing: AuxRouting
    let channel: InstrumentChannelData
    let s: Str

    private var state: AuxRouting.State { routing.states[channel.id] ?? .noInstrument }

    /// Elterninstrument ausgeschaltet (Codex M5-03): Verbindung steht, aber keine neuen Noten.
    private var parentOff: Bool {
        channel.auxInput.flatMap { rack.channel($0.channel)?.instrument?.bypassed } ?? false
    }

    var body: some View {
        MixerSlotRow(title: title, tint: MixerChrome.teal, isOn: state.isConnected && !parentOff,
                     canToggle: false, canOpen: false, toggle: {}, open: {},
                     choices: choices, s: s)
    }

    private var title: String {
        guard let input = channel.auxInput else { return "—" }
        let parent = rack.channel(input.channel)
        let bus = rack.auxInfo(parent: input.channel).map { AuxRouting.busName(input.bus, info: $0) } ?? "Out \(input.bus)"
        guard state.isConnected, let parent else { return s.mixerAuxState(state) }
        var t = "\(parent.name) ▸ \(bus)"
        if parentOff { t += " · " + s.mixerAuxParentOff }
        // Zweigausgleich (Schritt 4): nur Abweichungen vom Normalfall zeigen.
        if let c = InstrumentSlotTitle<EmptyView>.suffix(routing.compensation[input.channel], s) { t += " · " + c }
        return t
    }

    private var choices: [MixerSlotChoice] {
        var out: [MixerSlotChoice] = []
        if case .failed = state {
            out.append(.init(id: "retry", title: s.mixerAuxRetry, selected: false) { [rack, channel] in
                rack.retryAuxInput(channel.id)
            })
        }
        // Nur freie Busse und der eigene Eingang (Codex M5-02): kein Wechsel verdrängt einen Aux.
        for choice in rack.auxInputChoices(for: channel.id) {
            out.append(.init(id: "\(choice.input.channel)-\(choice.input.bus)", title: choice.title,
                             selected: channel.auxInput == choice.input) { [rack, channel] in
                rack.setAuxInput(choice.input, for: channel.id)
            })
        }
        return out
    }
}

/// dB-Anzeige des Faders auf Glas.
private struct LevelLabel: View {
    let position: Double
    var body: some View {
        Text(FaderLaw.decibelLabel(forPosition: position))
            .font(.system(size: MixerChrome.labelSize, weight: .semibold).monospacedDigit())
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .frame(height: StripRail.levelHeight)
            .background(GlassDisplayBackground(cornerRadius: 3))
    }
}

/// Farbsegment einer Spur unter dem Kanalnamen, wenn sie diesen Kanal spielt. Beobachtet das
/// TrackViewModel, damit die Anzeige einer Routing-Änderung (auch per Undo) folgt.
private struct RoutedTrackColor: View {
    @ObservedObject var track: TrackViewModel
    let channelID: UUID
    var body: some View {
        if track.instrumentID == channelID {
            VintageTheme.color(for: track.data)
        }
    }
}

extension MixerContent {
    func strip(_ i: Int, _ ch: InstrumentChannelData, trackIDs: [UUID], sampleRate: Double?) -> some View {
        let id = ch.id
        return ChannelStrip(rack: rack, channel: ch, number: i + 1, s: s,
                            instruments: instruments, effects: effects,
                            isHighlighted: rack.highlightedChannel == id,
                            instrumentStatus: rack.instrumentStatus[id] ?? .empty,
                            sleeping: rack.sleepingChannels.contains(id),
                            frozen: rack.frozenChannels.contains(id),
                            freezeProgress: rack.freezeProgress[id],
                            effectStatuses: rack.effectStatus[id],
                            audioRunning: rack.isAudioRunning,
                            auxAvailability: rack.auxAddAvailability(for: id),
                            outputSampleRate: sampleRate,
                            canAddChannel: rack.canAddChannel,
                            meter: rack.meter(for: id),
                            trackIDs: trackIDs,
                            onDelete: { requestDelete(id) })
            .equatable()
    }
}

/// Vergleichsgrenze (v1.20.13): ein Faderzug ändert `rack.channels` und weckt den Mixer;
/// ohne sie lief jeder Kanalzug neu (Messung 16 Kanäle: 16 Züge, ~60 ms je Bild, Debug).
/// Closures (`onDelete`) zählen nicht; sie fangen nur die Kanal-ID ein.
extension ChannelStrip: Equatable {
    static func == (l: ChannelStrip, r: ChannelStrip) -> Bool {
        guard l.rack === r.rack, l.channel == r.channel, l.number == r.number, l.s.de == r.s.de,
              l.isHighlighted == r.isHighlighted, l.instrumentStatus == r.instrumentStatus,
              l.effectStatuses == r.effectStatuses, l.audioRunning == r.audioRunning,
              l.sleeping == r.sleeping, l.frozen == r.frozen, l.freezeProgress == r.freezeProgress else { return false }
        return l.auxAvailability == r.auxAvailability && l.outputSampleRate == r.outputSampleRate &&
            l.canAddChannel == r.canAddChannel && l.meter === r.meter && l.trackIDs == r.trackIDs &&
            l.instruments == r.instruments && l.effects == r.effects
    }
}

// MARK: - SumStrip

private struct SumStrip: View {
    @ObservedObject var rack: InstrumentRack
    let s: Str
    @EnvironmentObject private var engine: SequencerEngine

    private var level: Binding<Double> {
        Binding(get: { FaderLaw.position(forGain: Double(rack.masterVolume)) },
                set: { rack.setMasterVolume(Float(FaderLaw.gain(forPosition: $0))) })
    }

    var body: some View {
        VStack(spacing: StripRail.spacing) {
            VStack(spacing: 6) {
                Text(s.mixerSum)
                    .font(.system(size: MixerChrome.labelSize, weight: .semibold))
                    .foregroundColor(Mat.inkOnLight)
                if rack.engineError != nil {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(.red)
                        .help(s.rackEngineError(rack.engineError ?? ""))
                }
            }
            .frame(height: StripRail.slotAreaHeight, alignment: .top)

            Color.clear.frame(height: StripRail.eqHeight)     // Höhe des Kanal-EQ der Züge
            Color.clear.frame(height: StripRail.panHeight)
            LevelLabel(position: level.wrappedValue)

            HStack(alignment: .bottom, spacing: 3) {
                MixerFader(value: level, label: s.mixerSum, help: s.mixerFaderHelp).frame(width: 27)
                MixerStereoMeter(meter: rack.masterMeter, running: rack.isAudioRunning, s: s).frame(width: 26)
            }
            .frame(minHeight: StripRail.faderMin, maxHeight: StripRail.faderMax)

            // PANIC an der Stelle von Mute/Solo: beendet alle Noten, intern und extern.
            Button { engine.panic() } label: {
                Image(systemName: "exclamationmark.octagon.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: StripRail.actionsHeight)
                    .background(PlasticKeyBackground(tint: .red, tintStrength: 0.85, cornerRadius: 3))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.fullArea)
            .padding(.top, 4)
            .help(s.mixerPanicHelp)
            .accessibilityLabel("PANIC")

            Color.clear.frame(height: StripRail.numberHeight)
            Text("Master")
                .font(.system(size: MixerChrome.labelSize))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: StripRail.nameHeight)
                .background(GlassDisplayBackground(cornerRadius: 3))
        }
        .padding(.horizontal, 5)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .frame(width: MixerDock.stripWidth)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .background(MetalSurface(tone: .lightAluminium))
        .overlay(Rectangle().stroke(Color.black.opacity(0.35), lineWidth: 0.5))
    }
}

/// Effektplatz als Ziehquelle und Ablageziel (v1.20.37, wie Logic): verschieben, auf belegtem
/// Platz tauschen, mit ⌥ kopieren. Nutzlast: „fofx|Kanal|Platz“ als Text.
private struct EffectDropDelegate: DropDelegate {
    let rack: InstrumentRack
    let channelID: UUID
    let index: Int
    @Binding var targeted: Bool

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [UTType.text]) }
    func dropEntered(info: DropInfo) { targeted = true }
    func dropExited(info: DropInfo) { targeted = false }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: NSEvent.modifierFlags.contains(.option) ? .copy : .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        targeted = false
        guard let p = info.itemProviders(for: [UTType.text]).first else { return false }
        let copy = NSEvent.modifierFlags.contains(.option)
        let rack = rack, dst = channelID, j = index
        // Ziel beim Ablegen festhalten: belegt mit welcher Instanz, oder leer (R5-08).
        let target = rack.effectToken(dst, at: j)
        let type = p.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .text) == true } ?? UTType.plainText.identifier
        p.loadItem(forTypeIdentifier: type, options: nil) { item, _ in
            let str: String? = (item as? String) ?? (item as? NSString).map { $0 as String }
                ?? (item as? Data).flatMap { String(data: $0, encoding: .utf8) }
            guard let str, let (src, i, token) = EffectSlotDrag.parse(str) else { return }
            DispatchQueue.main.async {
                rack.transferEffect(from: src, index: i, token: token, to: dst, index: j, copy: copy,
                                    expectedTarget: .some(target))
            }
        }
        return true
    }
}

private struct EffectSlotDrag: ViewModifier {
    let rack: InstrumentRack
    let channelID: UUID
    let index: Int
    let occupied: Bool
    @State private var targeted = false

    // Nutzlast mit Token des Effekts (v1.20.38, Codex R2-10): stimmt die Kette beim Ablegen nicht
    // mehr, wird der Effekt über sein Token gesucht statt über die Platznummer.
    static func payload(_ id: UUID, _ i: Int, _ token: UUID?) -> String {
        "fofx|\(id.uuidString)|\(i)|\(token?.uuidString ?? "-")"
    }
    /// Strikt (v1.20.44, Codex R5-08): ohne gültige Instanzkennung kein Transfer.
    static func parse(_ s: String) -> (UUID, Int, UUID)? {
        let p = s.split(separator: "|", omittingEmptySubsequences: false)
        guard p.count == 4, p[0] == "fofx", let id = UUID(uuidString: String(p[1])), let i = Int(p[2]),
              let token = UUID(uuidString: String(p[3])) else { return nil }
        return (id, i, token)
    }

    func body(content: Content) -> some View {
        // Ziehen beginnt in AppKit (`HoverTracker`, v1.20.107); hier nur das Ablageziel.
        content
            // Eigener Ablage-Vertreter (v1.20.42, Stephan: „FX verschieben geht nicht, es wird ein
            // Plus angezeigt“): meldet Verschieben, mit ⌥ Kopieren; liest die Nutzlast in jeder
            // Textform (macOS 12 liefert sie je nach Quelle als Daten oder Zeichenkette).
            .onDrop(of: [UTType.text], delegate: EffectDropDelegate(rack: rack, channelID: channelID,
                                                                    index: index, targeted: $targeted))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.white.opacity(targeted ? 0.8 : 0), lineWidth: 1.5)
                        .allowsHitTesting(false))
    }
}
