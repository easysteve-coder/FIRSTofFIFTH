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
    // + zwei Send-Plätze (v1.20.158).
    static let minHeight: CGFloat = 340 + 34 + StripRail.sendsAreaHeight + StripRail.sendHeight + 2 * StripRail.spacing
    static let maxHeight: CGFloat = 420 + 34 + StripRail.sendsAreaHeight + StripRail.sendHeight + 2 * StripRail.spacing
    static let stripWidth: CGFloat = 72
    /// Platz, den der Chat dem Mixer lässt: Werkzeugleiste, Summe und ein Kanalzug (Codex 97-7).
    static let keptForStrips: CGFloat = 34 + 2 * stripWidth + 8

    @EnvironmentObject private var engine: SequencerEngine
    @AppStorage("appLanguage") private var lang: String = "en"

    @AppStorage("showAssistant") private var showAssistant = false
    /// Im eigenen Fenster (v1.20.365): füllt das Fenster statt der Höhenbegrenzung des angedockten Mixers.
    var fillsWindow = false

    /// Zusätzliche Höhe für mehr als zwei sichtbare Send-Plätze (v1.20.473).
    private var extraSends: CGFloat {
        StripRail.sendsAreaHeight(StripRail.sendRows(engine.rack.channels)) - StripRail.sendsAreaHeight
    }

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                MixerContent(rack: engine.rack, s: Str(lang))
                // KI-Chat neben den Kanalzügen (v1.20.70); klappt mit dem Mixer weg (Stephan, v1.20.71).
                if showAssistant {
                    AssistantPanel(model: AssistantHub.model(for: engine),
                                   maxWidth: geo.size.width - Self.keptForStrips)
                }
            }
        }
        .frame(minHeight: Self.minHeight + extraSends, maxHeight: fillsWindow ? .infinity : Self.maxHeight + extraSends)
        .background(fillsWindow ? VintageTheme.background : Color.clear)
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
    private var deletingLoop: Bool {
        deleting.flatMap { rack.channel($0) }?.audioLoop != nil
    }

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
                // Bus-Kanal (v1.20.158): rot wie seine Kanalzüge.
                Button {
                    rack.addBusChannel(name: SendSlotRow.nextBusName(rack, s))
                } label: {
                    Text("BUS")
                        .font(.system(size: 8, weight: .heavy))
                        .foregroundColor(.white)
                        .frame(width: 24, height: 18)
                        .background(PlasticKeyBackground(tint: MixerChrome.red, tintStrength: 0.85, cornerRadius: 3))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.fullArea)
                .disabled(!rack.canAddChannel)
                .help(s.busAddHelp)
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
                let trackIDs = engine.editedPattern.tracks.map(\.id)
                let rate = rack.outputSampleRate
                let buses = rack.busChannels.map { BusRef(id: $0.id, name: $0.name) }
                let rows = StripRail.sendRows(rack.channels)
                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(alignment: .bottom, spacing: 0) {
                        ForEach(Array(rack.channels.enumerated()), id: \.element.id) { i, ch in
                            strip(i, ch, trackIDs: trackIDs, sampleRate: rate, buses: buses, sendRows: rows)
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .bottom)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // ── Summe ──────────────────────────────────────────────────────
            SumStrip(rack: rack, s: s, sendRows: StripRail.sendRows(rack.channels))
        }
        .background(MetalSurface(tone: .darkMetal))
        .overlay(Rectangle().fill(Color.black.opacity(0.7)).frame(height: 1), alignment: .top)
        .onAppear {
            instruments = rack.availableInstruments()
            effects     = rack.availableEffects()
        }
        .onReceive(NotificationCenter.default.publisher(for: EffectCategory.changed)) { _ in
            effects = rack.availableEffects()
        }
        .alert(deletingLoop ? s.deleteLoopTitle : s.mixerDeleteTitle, isPresented: Binding(get: { deleting != nil },
                                                        set: { if !$0 { deleting = nil } })) {
            Button(s.cancel, role: .cancel) { deleting = nil }
            Button(deletingLoop ? s.deleteLoopAction : s.rackRemoveChannel, role: .destructive) {
                if let id = deleting {
                    // Lineare Spur: derselbe Weg mit Rückgängig wie im Arrangement (Codex R9b-11).
                    if rack.channel(id)?.audioLoop != nil {
                        engine.removeLoopChannelUndoable(id, actionName: s.undoDeleteTrack)
                    } else if rack.channel(id)?.source.isAudioLinear == true {
                        engine.removeLinearAudioTrackUndoable(id, actionName: s.undoRemoveLinear)
                    } else {
                        engine.removeMixerChannelUndoable(id)
                    }
                }
                deleting = nil
            }
        } message: {
            if deletingLoop {
                Text(s.deleteLoopMessage)
            } else if let id = deleting, rack.channel(id)?.source.isInstrument == true {
                Text(s.instrumentDeleteMessage(tracksPlaying(id)))
            } else {
                Text(s.mixerDeleteMessage(deleting.map(tracksPlaying) ?? 0))
            }
        }
    }

    /// Spuren (über alle Patterns), die den Kanal spielen.
    private func tracksPlaying(_ id: UUID) -> Int {
        engine.patterns.reduce(engine.linearMIDI.tracks.filter { $0.instrumentID == id }.count) { $0 + $1.tracks.filter { $0.instrumentID == id }.count }
    }

    /// Ohne Spuren auf dem Kanal wird sofort gelöscht, sonst erst nach Rückfrage.
    private func requestDelete(_ id: UUID) {
        if rack.channel(id)?.source.isBus == true { engine.removeBusUndoable(id); return }
        if rack.channel(id)?.source.isAudioLinear == true {
            // Lineare Spur: immer der Weg mit Rückgängig (R9b-11, R9d-09).
            engine.removeLinearAudioTrackUndoable(id, actionName: s.undoRemoveLinear)
        } else if tracksPlaying(id) == 0 { engine.removeMixerChannelUndoable(id) } else { deleting = id }
    }
}

// MARK: - Gemeinsames Raster

/// Eine senkrechte Schiene für alle Züge und die Summe: Platzbereich oben, darunter
/// Pan · dB · Fader/Meter · Taster · Nummer · Name. Nur der Fader gibt bei wenig Höhe nach.
private enum StripRail {
    static let spacing: CGFloat = 4
    static let slotSpacing: CGFloat = 3
    static let slotAreaHeight = MixerSlotRow.height * 5 + slotSpacing * 4
    static let sendHeight: CGFloat = 20
    /// Sichtbare Send-Plätze aller Züge gleich (v1.20.473): belegte des vollsten Kanals plus ein leerer, mindestens 2.
    static let minSendRows = 2
    static func sendRows(_ channels: [InstrumentChannelData]) -> Int {
        let used = channels.filter { !$0.source.isBus }.map(\.sends.count).max() ?? 0
        return max(minSendRows, min(InstrumentRack.maxSendsPerChannel, used + 1))
    }
    static func sendsAreaHeight(_ rows: Int) -> CGFloat { sendHeight * CGFloat(rows) + slotSpacing * CGFloat(rows - 1) }
    static let sendsAreaHeight = sendsAreaHeight(minSendRows)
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
    /// Bus-Kanäle für die Send-Plätze; bei einem Bus die Namen der Kanäle, die auf ihn senden (v1.20.158).
    let buses: [BusRef]
    let busSenders: [String]
    /// Sichtbare Send-Plätze (für alle Züge gleich).
    let sendRows: Int
    let onDelete: () -> Void

    // Nur Aktionsziel, nicht beobachtet (EngineEnvironment.swift).
    @Environment(\.sequencerEngine) private var engineRef
    private var engine: SequencerEngine {
        guard let engineRef else { fatalError("\\.sequencerEngine fehlt in der Umgebung (MainView setzt sie)") }
        return engineRef
    }
    @State private var isRenaming = false

    private var settings: SettingMenus { SettingMenus(engine: engine, id: channel.id, s: s) }

    private var outputItems: [NSMenuItem] {
        func item(_ title: String, _ bus: UUID?) -> NSMenuItem {
            ClosureMenuItem(title: title, checked: channel.out == bus) { [engine, id = channel.id] in
                engine.setChannelOutputUndoable(bus, for: id)
            }
        }
        return [item(s.channelSum, nil)] + buses.map { item($0.name, $0.id) }
    }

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
                } else if channel.audioLinear != nil {
                    // Lineare Audiospur (v1.20.175): Quelle sind die Regionen auf dem Zeitstrahl.
                    MixerSlotRow(title: s.mixerLinearSource, tint: .red, isOn: true,
                                 canToggle: false, canOpen: false, toggle: {}, open: {},
                                 choices: [], s: s)
                } else if channel.auxInput != nil {
                    // Aux-Kanal (v1.19.0): Eingang ist ein weiterer Ausgang eines Instruments.
                    AuxInputSlot(rack: rack, routing: rack.auxRouting, channel: channel, s: s)
                } else if channel.source.isBus {
                    // Bus-Kanal (v1.20.158): Eingang ist die Summe der Sends; das Menü nennt die Quellen.
                    BusSlotTitle(routing: rack.auxRouting, channelID: channel.id, s: s,
                                 base: s.busSourceCount(busSenders.count)) { title in
                    MixerSlotRow(title: title, tint: MixerChrome.red,
                                 isOn: !busSenders.isEmpty, canToggle: false, canOpen: false,
                                 toggle: {}, open: {},
                                 choices: [MixerSlotChoice(id: "bus-help", title: s.busSourcesHelp, selected: false, action: {})]
                                    + busSenders.enumerated().map { i, n in
                                        MixerSlotChoice(id: "sender-\(i)", title: "◂ " + n, selected: false, action: {}) },
                                 s: s)
                    }
                } else {
                InstrumentSlotTitle(routing: rack.auxRouting, channelID: channel.id, s: s,
                                    base: Self.title(channel.instrument?.name, instrumentStatus)
                                        + (channel.renderRate.map { " · " + s.kHz($0) } ?? "")
                                        + (sleeping ? " · " + s.mixerSleeping : "")
                                        // Eingefroren: nur die Farbe (Eisblau, v1.20.152), kein Zusatz — im
                                        // schmalen Platz war er abgeschnitten und unlesbar.
                                        ) { title in
                MixerSlotRow(title: (engine.isLiveControlled(channel: channel.id, effectInstance: nil) ? "◆ " : "") + title,
                             tint: frozen ? MixerChrome.ice : MixerChrome.purple,
                             isOn: instrumentStatus == .ready && channel.instrument?.bypassed == false,
                             canToggle: instrumentStatus == .ready,
                             canOpen: instrumentStatus == .ready,
                             toggle: { rack.setInstrumentEnabled(channel.instrument?.bypassed ?? false, for: channel.id) },
                             open: { rack.openInstrumentEditor(channel.id) },
                             choices: instrumentChoices, s: s)
                    .presetContext(settings, instrumentStatus == .ready ? PresetSlot(channel, effect: nil) : nil)
                }
                }
                ForEach(0..<InstrumentRack.maxEffectsPerChannel, id: \.self) { i in
                    let fx = channel.effects.indices.contains(i) ? channel.effects[i] : nil
                    let status = effectStatus(i)
                    MixerSlotRow(title: (fx.map { engine.isLiveControlled(channel: channel.id, effectInstance: $0.instance) ? "◆ " : "" } ?? "")
                                     + Self.title(fx?.name, status),
                                 tint: frozen ? MixerChrome.ice : MixerChrome.blue,
                                 isOn: status == .ready && fx?.bypassed == false,
                                 canToggle: status == .ready,
                                 canOpen: status == .ready,
                                 toggle: { if let fx { rack.setEffectBypassed(!fx.bypassed, at: i, in: channel.id) } },
                                 open: { rack.openEffectEditor(channel.id, index: i) },
                                 choices: effectChoices(slot: i, current: fx, status: status), s: s,
                                 dragPayload: fx == nil ? nil : { [rack, id = channel.id] in
                                     rack.effectToken(id, at: i).map { EffectSlotDrag.payload(id, i, $0) }
                                 },
                                 drop: { [rack, id = channel.id] payload, copy in
                                     EffectSlotDrag.perform(payload, rack: rack, to: id, index: i, copy: copy)
                                 })
                        .presetContext(settings, status == .ready ? PresetSlot(channel, effect: i) : nil)
                }
            }
            .frame(height: StripRail.slotAreaHeight, alignment: .top)

            // ── Sends (v1.20.158) ──────────────────────────────────────────
            VStack(spacing: StripRail.slotSpacing) {
                if !channel.source.isBus {
                    // Identität je Bus im ForEach selbst (R24-06, R25-05): rückt ein Send nach, zieht seine Zeile samt
                    // laufender Geste mit; die Geste eines entfernten Sends endet mit dessen Bus. Leere Plätze nach Nummer.
                    ForEach(SendRowID.rows(channel.sends, count: sendRows), id: \.self) { row in
                        let i = row.slot
                        SendSlotRow(rack: rack, channelID: channel.id, slot: i,
                                    send: channel.sends.indices.contains(i) ? channel.sends[i] : nil,
                                    usable: i <= channel.sends.count, buses: buses, s: s)
                    }
                }
            }
            .frame(height: StripRail.sendsAreaHeight(sendRows), alignment: .top)

            // ── Kanal-EQ (v1.18.11) ────────────────────────────────────────
            ChannelEQThumbnail(rack: rack, channelID: channel.id, eq: channel.eq, s: s)
                .frame(height: StripRail.eqHeight)

            // ── Panorama ───────────────────────────────────────────────────
            AutomatedPanKnob(display: rack.faderDisplay(channel.id), pan: Double(channel.pan),
                             setPan: { rack.setPan(channel.id, Float($0)) }, diameter: StripRail.panHeight, s: s,
                             onTouch: { [rack, id = channel.id] began in rack.panTouched(id, began: began) })
                .frame(height: StripRail.panHeight)

            // ── Pegel in dB ────────────────────────────────────────────────
            LevelLabel(position: level.wrappedValue)

            // ── Skala · Fader · Pegelanzeige ───────────────────────────────
            HStack(alignment: .bottom, spacing: 1) {
                MixerFaderScale().frame(width: 16)
                AutomatedMixerFader(display: rack.faderDisplay(channel.id), level: level, label: s.rackVolume,
                                    help: s.mixerFaderHelp, onTouch: { [rack, id = channel.id] began in rack.faderTouched(id, began: began) })
                    .frame(width: 18)
                if let meter {
                    MixerStereoMeter(meter: meter, running: audioRunning, s: s).frame(width: 26)
                }
            }
            .frame(minHeight: StripRail.faderMin, maxHeight: StripRail.faderMax)

            if channel.source.isBus {
                Color.clear.frame(height: StripRail.sendHeight)
            } else {
                MenuKey(menu: { .of(outputItems) }) {
                    Text(buses.first { $0.id == channel.out }?.name ?? s.channelSum)
                        .font(.system(size: 10, weight: .semibold)).lineLimit(1)
                        .padding(.horizontal, 2).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .foregroundColor(.white)
                        .background(PlasticKeyBackground(tint: channel.out == nil ? nil : MixerChrome.red,
                                                         tintStrength: 0.85, cornerRadius: 3, pressed: false))
                }
                .frame(height: StripRail.sendHeight)
                .help(s.channelOutputStop)
                .accessibilityLabel(s.channelOutput)
                .accessibilityValue(buses.first { $0.id == channel.out }?.name ?? s.channelSum)
            }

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
        .background(ZStack {
            MetalSurface(tone: .lightAluminium)
            // Bus rot, Aux orange eloxiert (v1.20.158); eingefroren hellblau, beim Einfrieren steigt
            // das Blau als Fortschritt (v1.20.153).
            if let c = Self.anodizing(channel.source) { AnodizedLayer(color: c, fill: 1) }
            else { AnodizedLayer(color: Mat.anodizedIce, fill: frozen ? 1 : (freezeProgress ?? 0)) }
        })
        .accessibilityValue(frozen ? s.mixerFrozen : freezeProgress.map { s.mixerFreezing($0) } ?? "")
        // Auswahlrahmen weiß auf eingefärbten Zügen, sonst orange (auf Orange nicht zu sehen).
        .overlay(Rectangle().stroke(isHighlighted ? (Self.anodizing(channel.source) != nil || frozen ? Color.white : Color.orange)
                                                  : Color.black.opacity(0.35),
                                    lineWidth: isHighlighted ? 2 : 0.5))
        .contextMenu {
            Button(s.stripSave) { settings.saveStrip() }
            Button(s.stripLoad + " ▸") { settings.openStrip() }
            Divider()
            if channel.source.isInstrument {
                // Abtastrate des Instruments (v1.18.9): ein Sampler, der selbst grob umrechnet,
                // rendert so auf der Rate seiner Samples; die Engine rechnet sauber um.
                Button(s.renderRateMenu + " …") {
                    let (id, rate, rack, s, device) = (channel.id, channel.renderRate, rack, s, outputSampleRate)
                    NSMenu.popUpAtMouse {
                        .of([ClosureMenuItem(title: s.renderRateDevice(device), checked: rate == nil) { rack.setRenderRate(nil, for: id) }]
                            + InstrumentChannelData.renderRates.map { r in
                                ClosureMenuItem(title: s.kHz(r), checked: rate == r) { rack.setRenderRate(r, for: id) }
                            })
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
            if !channel.source.isAux, !channel.source.isBus {
                Button(s.controllerAssignMenu) { engine.toggleControllerLearn(channel: channel.id) }
            }
            Divider()
            Button(s.mixerRename) { isRenaming = true }
            Button(s.mixerDuplicateChannel) { rack.duplicateChannel(channel.id, name: channel.name + " 2") }
                .disabled(!canAddChannel || channel.source.isAux || channel.audioLoop != nil)
            Divider()
            Button(channel.source.isAudioLinear ? s.deleteAudioAction :
                   channel.audioLoop != nil ? s.deleteLoopAction : s.rackRemoveChannel,
                   role: .destructive) { onDelete() }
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
                ForEach(engine.editedPattern.tracks, id: \.id) { td in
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

    static func anodizing(_ source: ChannelSource) -> Color? {
        if source.isBus { return Mat.anodizedRed }
        if source.isAux { return Mat.anodizedOrange }
        return nil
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
        if instrumentStatus == .ready, let preset = PresetSlot(channel, effect: nil) {
            out += settings.choices(preset)
        }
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
                // UADx-Effekte bleiben standardmäßig live (v1.20.156).
                out.append(.init(id: "freeze", title: s.freezeMenu, selected: false) { [engine, rack] in
                    engine.freezeChannel(id, sourceOnly: rack.prefersSourceFreeze(id))
                })
                if rack.hasActiveEffects(id) {
                    out.append(.init(id: "freeze-source", title: s.freezeSourceMenu, selected: false) { [engine] in
                        engine.freezeChannel(id, sourceOnly: true)
                    })
                }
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
        if status == .ready, let preset = PresetSlot(channel, effect: slot) {
            out += settings.choices(preset)
        }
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
            .init(id: "\(slot)-\(info.id)", title: info.ref.name,
                  selected: current.map { info.ref.isSameComponent(as: $0) } ?? false,
                  effectCategory: info.category, manufacturer: info.manufacturer, componentKey: info.id) {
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

/// Titel des Bus-Eingangs mit Zustand des Busausgleichs (v1.20.238): nur Abweichungen vom Normalfall. Eigenes
/// Blatt, damit nur dieser Platz das Routing beobachtet.
private struct BusSlotTitle<Content: View>: View {
    @ObservedObject var routing: AuxRouting
    let channelID: UUID
    let s: Str
    let base: String
    @ViewBuilder let content: (String) -> Content

    var body: some View {
        content(base + (Self.suffix(routing.busCompensation[channelID], s).map { " · " + $0 } ?? ""))
    }

    static func suffix(_ c: BusPlan.Display?, _ s: Str) -> String? {
        switch c {
        case .pending:                         return s.mixerAuxCompPending
        case .status(.unsupported):            return s.busCompUnsupported
        case .status(.tooLarge(let sec)):      return s.mixerAuxCompTooLarge(sec * 1000)
        case .status(.invalid):                return s.mixerAuxCompInvalid
        default:                               return nil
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
        MixerSlotRow(title: title, tint: MixerChrome.orange, isOn: state.isConnected && !parentOff,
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
    func strip(_ i: Int, _ ch: InstrumentChannelData, trackIDs: [UUID], sampleRate: Double?, buses: [BusRef],
               sendRows: Int) -> some View {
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
                            buses: buses,
                            busSenders: ch.source.isBus ? rack.channels.filter { $0.feeds(id) }.map(\.name) : [],
                            sendRows: sendRows,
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
            l.instruments == r.instruments && l.effects == r.effects &&
            l.buses == r.buses && l.busSenders == r.busSenders && l.sendRows == r.sendRows
    }
}

// MARK: - SumStrip

private struct SumStrip: View {
    @ObservedObject var rack: InstrumentRack
    let s: Str
    let sendRows: Int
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

            Color.clear.frame(height: StripRail.sendsAreaHeight(sendRows))
            Color.clear.frame(height: StripRail.eqHeight)     // Höhe des Kanal-EQ der Züge
            Color.clear.frame(height: StripRail.panHeight)
            LevelLabel(position: level.wrappedValue)

            HStack(alignment: .bottom, spacing: 3) {
                MixerFader(value: level, label: s.mixerSum, help: s.mixerFaderHelp).frame(width: 27)
                MixerStereoMeter(meter: rack.masterMeter, running: rack.isAudioRunning, s: s).frame(width: 26)
            }
            .frame(minHeight: StripRail.faderMin, maxHeight: StripRail.faderMax)

            Color.clear.frame(height: StripRail.sendHeight)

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
        // Master golden eloxiert (v1.20.158).
        .background(ZStack { MetalSurface(tone: .lightAluminium); AnodizedLayer(color: Mat.anodizedGold, fill: 1) })
        .overlay(Rectangle().stroke(Color.black.opacity(0.35), lineWidth: 0.5))
    }
}

// MARK: - Sends (v1.20.158)

struct BusRef: Equatable {
    let id: UUID
    let name: String
}

/// Zeilen der Send-Plätze: belegte nach Bus, leere nach Platz.
struct SendRowID: Hashable {
    let key: String
    let slot: Int
    static func == (a: Self, b: Self) -> Bool { a.key == b.key }
    func hash(into h: inout Hasher) { h.combine(key) }
    static func rows(_ sends: [ChannelSend], count: Int = InstrumentRack.maxSendsPerChannel) -> [SendRowID] {
        (0..<max(0, min(count, InstrumentRack.maxSendsPerChannel))).map { i in
            sends.indices.contains(i) ? SendRowID(key: sends[i].bus.uuidString, slot: i) : SendRowID(key: "empty-\(i)", slot: i)
        }
    }
}

/// Send-Platz: Pegelregler und Bus-Wahl. Leer „—“; das Menü bietet „Kein Send“, alle Busse und
/// „Neuer Bus“. Nur der nächste freie Platz ist wählbar.
private struct SendSlotRow: View {
    let rack: InstrumentRack
    let channelID: UUID
    let slot: Int
    let send: ChannelSend?
    let usable: Bool
    let buses: [BusRef]
    let s: Str

    static func nextBusName(_ rack: InstrumentRack, _ s: Str) -> String {
        let names = Set(rack.channels.map(\.name))
        var n = rack.busChannels.count + 1
        while names.contains(s.busName(n)) { n += 1 }
        return s.busName(n)
    }

    private var title: String {
        guard let send else { return "—" }
        return buses.first { $0.id == send.bus }?.name ?? "—"
    }

    var body: some View {
        HStack(spacing: 2) {
            AutomatedSendKnob(display: rack.faderDisplay(channelID), bus: send?.bus, level: Double(send?.level ?? 0),
                              enabled: send != nil, pre: send?.pre == true, diameter: StripRail.sendHeight - 2,
                              set: { [rack, channelID, bus = send?.bus] v in
                                  if let bus { rack.setSendLevel(bus: bus, Float(v), for: channelID) } },
                              help: s.sendLevelHelp, name: s.automationSendName(title),
                              onTouch: { [rack, channelID, bus = send?.bus] began in
                                  bus.map { rack.sendTouched(channelID, bus: $0, began: began) } ?? false })
            MenuKey(menu: { .of(items) }) {
                Text(title)
                    .font(.system(size: 9, weight: .semibold))
                    .lineLimit(1).truncationMode(.tail)
                    .padding(.horizontal, 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .foregroundColor(.white)
                    .background(PlasticKeyBackground(tint: send != nil ? MixerChrome.red : nil, tintStrength: 0.85,
                                                     cornerRadius: 3, pressed: send == nil))
            }
            .frame(height: StripRail.sendHeight)
            .help(s.sendChooseHelp)
            .disabled(!usable)
        }
        .frame(height: StripRail.sendHeight)
        .opacity(usable ? 1 : 0.5)
    }

    private var items: [NSMenuItem] {
        var out: [NSMenuItem] = []
        if send != nil {
            out.append(ClosureMenuItem(title: s.sendNone, checked: false) { [rack, slot, channelID] in
                rack.setSend(slot, bus: nil, for: channelID)
            })
            out.append(.separator())
            // Abgriff (v1.20.159, wie Logic): nach oder vor dem Fader.
            let pre = send?.pre == true
            out.append(ClosureMenuItem(title: s.sendPostFader, checked: !pre) { [rack, slot, channelID] in
                rack.setSendPre(slot, false, for: channelID)
            })
            out.append(ClosureMenuItem(title: s.sendPreFader, checked: pre) { [rack, slot, channelID] in
                rack.setSendPre(slot, true, for: channelID)
            })
            out.append(.separator())
        }
        if buses.isEmpty { out.append(.note(s.sendNoBuses)) }
        for b in buses {
            out.append(ClosureMenuItem(title: b.name, checked: send?.bus == b.id) { [rack, slot, channelID] in
                rack.setSend(slot, bus: b.id, for: channelID)
            })
        }
        out.append(.separator())
        out.append(ClosureMenuItem(title: s.sendNewBus, checked: false) { [rack, slot, channelID, s] in
            guard let bus = rack.addBusChannel(name: Self.nextBusName(rack, s)) else { return }
            rack.setSend(slot, bus: bus, for: channelID)
        }.with(enabled: rack.canAddChannel))
        return out
    }
}

/// Effektplatz als Ziehquelle und Ablageziel (v1.20.37, wie Logic): verschieben, auf belegtem
/// Platz tauschen, mit ⌥ kopieren. Nutzlast: „fofx|Kanal|Platz|Instanz“ als Text. Ziehen und
/// Ablegen laufen seit v1.20.159 beide in AppKit (`HoverTracker`).
enum EffectSlotDrag {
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
    /// Ablegen auf Platz `index` von Kanal `dst`. Ziel beim Ablegen festhalten: belegt mit welcher
    /// Instanz, oder leer (R5-08).
    static func perform(_ payload: String, rack: InstrumentRack, to dst: UUID, index j: Int, copy: Bool) {
        guard let (src, i, token) = parse(payload) else { return }
        rack.transferEffect(from: src, index: i, token: token, to: dst, index: j, copy: copy,
                            expectedTarget: .some(rack.effectToken(dst, at: j)))
    }
}
