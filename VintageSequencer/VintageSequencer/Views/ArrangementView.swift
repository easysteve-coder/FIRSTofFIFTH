import SwiftUI
import AppKit
import Combine

// MARK: - ArrangementView (v1.20.163, Etappe 1)
//
// Zeitstrahl des Stücks: Lineal, Abschnitte (die Szenen des Songs) und je Zeile die zyklischen
// Clips. Der Inhalt kommt aus `ArrangementLayout` (rein abgeleitet). Abschnitte werden wie in der
// Song-Spur bearbeitet (`engine.setSongUndoable`, Undo). Der Abspielpunkt ist eine Ebene am
// Anzeigetakt des Fensters (`MeterTicker`) und baut keine SwiftUI-Ansicht neu.

/// Arrangement oben, Pattern-Editor unten (Plan A2, v1.20.366); beobachtet nur `WorkspaceState`. Der Trenner ist
/// ziehbar und mit Pfeiltasten/VoiceOver einstellbar, der Anteil wird je Rechner gemerkt. Beide Hälften melden ihre
/// Fläche für Fokus und Scroll-Zuordnung. Reicht die Höhe nicht für beide Mindesthöhen (angedockter Mixer, kleines
/// Fenster), zeigt die Ansicht nur den Bereich mit Fokus (Codex 97-2).
struct WorkspaceSwitch<A: View, P: View>: View {
    @ObservedObject var state: WorkspaceState
    @ViewBuilder var arrangement: () -> A
    @ViewBuilder var pattern: () -> P
    @AppStorage(WorkspaceState.fractionKey) private var fraction: Double = 0.5
    @AppStorage("appLanguage") private var lang: String = "en"
    @EnvironmentObject private var viewport: ViewportController
    /// Mindesthöhen: Zeitstrahl mit Lineal und einer Zeile; Editor mit Spurfläche (150) und Scrollbalken (18).
    static var arrangementMin: CGFloat { 160 }
    static var editorMin: CGFloat { 170 }
    static var handle: CGFloat { SplitGrip.thickness }

    var body: some View {
        let _ = LayoutDiag.mark() ? Self._printChanges() : ()
        switch state.layout {
        case .mixer: EmptyView()
        case .arrangement: arrangementOnly
        case .pattern: patternOnly
        case .split:
            GeometryReader { geo in
                let total = geo.size.height
                let eMin = Self.editorMin
                if let editor = Self.editorHeight(total: total, fraction: fraction, editorMin: eMin) {
                    VStack(spacing: 0) {
                        arrangement()
                            .frame(height: max(0, total - editor - Self.handle))
                            .background(FrameReporter { state.arrangementFrame = $0 })
                        divider(total: total, editorMin: eMin)
                        pattern()
                            .frame(height: editor)
                            .background(FrameReporter { state.editorFrame = $0 })
                    }
                } else if state.focus == .editor {
                    patternOnly
                } else {
                    arrangementOnly
                }
            }
        }
    }

    private var arrangementOnly: some View {
        arrangement()
            .background(FrameReporter { state.arrangementFrame = $0; state.editorFrame = .zero })
            .onAppear { viewport.viewportHidden(); state.lanesTakeScroll = false }   // Codex 98 (97-4)
    }
    private var patternOnly: some View {
        pattern().background(FrameReporter { state.editorFrame = $0; state.arrangementFrame = .zero })
    }

    /// Höhe des Editors, nil = beide Mindesthöhen passen nicht.
    static func editorHeight(total: CGFloat, fraction: Double, editorMin: CGFloat) -> CGFloat? {
        let usable = total - handle
        guard usable >= arrangementMin + editorMin else { return nil }
        return min(usable - arrangementMin, max(editorMin, (usable * CGFloat(min(1, max(0, fraction)))).rounded()))
    }

    private func divider(total: CGFloat, editorMin: CGFloat) -> some View {
        let usable = max(1, Double(total - Self.handle))
        let size = Binding<Double>(
            get: { Self.editorHeight(total: total, fraction: fraction, editorMin: editorMin) ?? editorMin },
            set: { fraction = $0 / usable })
        return SplitGrip(value: size, limits: Double(editorMin)...max(Double(editorMin), usable - Double(Self.arrangementMin)),
                         standard: usable / 2, label: Str(lang).splitDividerLabel,
                         step: usable * 0.05, workspace: state,
                         describe: { Str(lang).splitDividerValue(Int(($0 / usable * 100).rounded())) })
    }

}

/// Meldet die Fläche einer Ansicht im Fensterraum (nur bei Änderung; beim Verschwinden leer).
struct FrameReporter: View {
    let report: (CGRect) -> Void
    var body: some View {
        GeometryReader { g in
            Color.clear
                .onValueChange(of: g.frame(in: .global), initial: true) { report($0) }
                .onDisappear { report(.zero) }
        }
    }
}

/// Arrangement-Fenster (seit Z2a-5b, v1.20.428): die Zeitachse des Arrangements. Die frühere Abschnittsansicht mit
/// Zeilen, Zellen und Zeilenclips ist mit der Umschaltung entfallen (Codex 118 §.405); ein Dokument ohne Arrangement
/// (nur Tests und der Augenblick vor `prepareLaunchDocument`) zeigt dieselbe Ansicht leer.
struct ArrangementView: View {
    @ObservedObject var songState: SongState

    final class FrameBox {
        var frame: CGRect = .zero
        /// Sichtbare Flächen der beiden Scrollansichten (Codex 98-3): nur dort darf eine Kachel landen.
        var horizontal: CGRect = .zero
        var vertical: CGRect = .zero
        func visible(_ p: CGPoint) -> Bool { horizontal.contains(p) && vertical.contains(p) }
    }

    static let rulerHeight: CGFloat = 22
    static let rowHeight: CGFloat = 34
    /// Lineare Audiospuren mit vollem Kopf (v1.20.317).
    static let linearRowHeight: CGFloat = 62
    /// Punkte je Takt (seit v1.20.439 weiter: ganze Stücke passen ins Fenster, einzelne Takte zum Feinschnitt).
    static let barWidthRange: ClosedRange<Double> = 3...480
    /// Spurhöhe im Arrangement als Faktor auf die Grundhöhen (v1.20.440, wie der senkrechte Zoom in Logic).
    static let trackScaleRange: ClosedRange<Double> = 0.75...4
    static func rowHeight(_ scale: CGFloat) -> CGFloat { (rowHeight * scale).rounded() }
    /// Nie niedriger als die Grundhöhe: darunter schnitte der Kopf die zweite Bedienreihe ab (Codex 157).
    static func linearRowHeight(_ scale: CGFloat) -> CGFloat { max(linearRowHeight, (linearRowHeight * scale).rounded()) }
    /// Sichtbare Linie für Regionen unter einem Punkt Breite; nimmt keine Treffer an (die Fläche folgt den Zeitgrenzen).
    @ViewBuilder static func thinMark(width: CGFloat, color: Color) -> some View {
        if width < 1 { Rectangle().fill(color).frame(width: 1).allowsHitTesting(false) }
    }
    static let cycleColor = Color(red: 1.0, green: 0.82, blue: 0.2)

    var body: some View { ArrangementTimelineView(songState: songState) }

    static func phaseShort(_ p: ClipPhase) -> String {
        switch p { case .clip: return "|"; case .continuous: return "→"; case .resume: return "»" }
    }

    static func letter(_ p: Int) -> String { Pattern.slotNames.indices.contains(p) ? Pattern.slotNames[p] : "?" }
}

// MARK: - Abspielpunkt

/// Senkrechte Linie an der Stelle im Stück; liest `HostSync` (Atomics) und den Song-Lauf der
/// Engine am Anzeigetakt des Fensters, schreibt nur bei geänderter Lage.
final class ArrangementPlayheadView: NSView, MeterTickable {
    var hostSync: HostSync?
    weak var engine: SequencerEngine?
    var arrangement = ArrangementLayout()
    var pointsPerPulse: CGFloat = 0
    var cycle: Range<Int>?
    /// Pattern-Ansicht (v1.20.332): nur dieser Abschnitt, auf die Breite verteilt; außerhalb unsichtbar.
    var section: PatternSectionWindow?
    /// Hörbare Stelle außerhalb des Ausschnitts (Codex 140): die Zeile wählt ihren Ausschnitt neu.
    var onOutside: ((Int) -> Void)?
    private let line = CALayer()
    private weak var ticker: MeterTicker?
    private var shownX: CGFloat? = nil

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        line.backgroundColor = NSColor(VintageTheme.amberBright).cgColor
        line.actions = ["position": NSNull(), "bounds": NSNull(), "hidden": NSNull(), "frame": NSNull()]
        line.isHidden = true
        layer?.addSublayer(line)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        ticker?.remove(self)
        ticker = nil
        if let window {
            let t = MeterTicker.ticker(for: window)
            ticker = t
            t.add(self)
        }
    }

    override func layout() { super.layout(); shownX = nil; refresh() }

    func meterResume() { refresh() }
    func meterTick(at now: CFTimeInterval) { refresh() }

    func refresh() {
        var x: CGFloat? = nil
        if let hostSync, let anchor = engine?.songRunAnchor {
            let st = hostSync.state(at: mach_absolute_time())
            if st.moving, let pos = arrangement.songPosition(anchor, pulse: st.pulse, cycle: cycle) {
                if let section {
                    let f = section.fraction(Double(pos))
                    if f >= 0, f < 1 { x = (CGFloat(f) * bounds.width).rounded() } else { onOutside?(Int(pos)) }
                } else {
                    x = (CGFloat(pos) * pointsPerPulse).rounded()
                }
            }
        }
        guard x != shownX else { return }
        shownX = x
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if let x {
            line.frame = CGRect(x: x, y: 0, width: 2, height: bounds.height)
            line.isHidden = false
        } else {
            line.isHidden = true
        }
        CATransaction.commit()
    }
}

struct ArrangementPlayheadHost: NSViewRepresentable {
    let hostSync: HostSync
    let engine: SequencerEngine
    let layout: ArrangementLayout
    let pointsPerPulse: CGFloat
    let cycle: Range<Int>?
    var window: PatternSectionWindow? = nil
    var onOutside: ((Int) -> Void)? = nil

    func makeNSView(context: Context) -> ArrangementPlayheadView {
        let v = ArrangementPlayheadView(frame: .zero)
        update(v)
        return v
    }
    func updateNSView(_ v: ArrangementPlayheadView, context: Context) { update(v) }

    private func update(_ v: ArrangementPlayheadView) {
        v.hostSync = hostSync
        v.engine = engine
        v.cycle = cycle
        v.onOutside = onOutside
        if v.arrangement != layout || v.pointsPerPulse != pointsPerPulse || v.section != window {
            v.arrangement = layout
            v.pointsPerPulse = pointsPerPulse
            v.section = window
            v.needsLayout = true
        }
    }
}


// MARK: - Lineare Audiospuren (v1.20.175)

/// Kopfzeilen der linearen Spuren: Name, Rechtsklick Import und Entfernen.
struct LinearHeaders: View {
    @ObservedObject var rows: LinearRowsState
    /// Läuft der Transport: scharf heißt dann „nimmt auf“ (Lampe und Taste rot).
    @ObservedObject var transport: TransportState
    @EnvironmentObject private var engine: SequencerEngine
    @AppStorage("appLanguage") private var lang: String = "en"
    @AppStorage("showTooltips") private var showTooltips: Bool = true

    var body: some View {
        let _ = LayoutDiag.mark() ? Self._printChanges() : ()
        let _ = LayoutDiag.mark() ? Self._printChanges() : ()
        let s = Str(lang)
        ForEach(rows.rows) { row in
            // Automation unter der Spur (Plan B2, v1.20.381): Schlüssel ist der Kanal der Spur.
            HStack(spacing: 0) {
                LinearAudioHeaderRow(row: row, armed: rows.armed.contains(row.id), playing: transport.isPlaying)
                AutomationDisclosure(state: engine.workspaceState, placement: engine.automationPlacement, row: row.id,
                                     tip: showTooltips ? s.automationShowTip : "", label: s.automationShowTip)
                    .padding(.trailing, 6)
            }
            RowAutomation(state: engine.workspaceState, placement: engine.automationPlacement, rack: engine.rack,
                          row: row.id, pointsPerPulse: nil)
        }
    }
}

/// Kopf einer linearen Audiospur (v1.20.317; seit v1.20.318 auch in der Pattern-Ansicht), wie bei der Loop-Spur
/// (Stephan: „es fehlen alle Elemente, die die Loop-Audiospur hat“): Zeile 1 Farbe, Name, Aufnahmelampe, M/S;
/// Zeile 2 Aufnahmetaste, Eingang, Datei; rechts der Eingangspegel.
struct LinearAudioHeaderRow: View {
    let row: LinearRowsState.Row
    let armed: Bool
    /// Läuft der Transport: scharf heißt dann „nimmt auf“ (Lampe und Taste rot).
    let playing: Bool
    @Environment(\.arrangementTrackScale) private var trackScale
    @EnvironmentObject private var engine: SequencerEngine
    @AppStorage("appLanguage") private var lang: String = "en"
    @AppStorage("showTooltips") private var showTooltips: Bool = true
    @State private var showGate = false
    private var s: Str { Str(lang) }
    private func tip(_ t: String) -> String { showTooltips ? t : "" }

    var body: some View {
        let phase: RecordPhase = armed ? (playing ? .recording : .armed) : .idle
        HStack(spacing: 6) {
            // Farbe der Spur (15.12.2026): Klick öffnet die Farbfelder.
            Button { pickColor() } label: {
                RoundedRectangle(cornerRadius: 2)
                    .fill(row.color)
                    .frame(width: 6)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tip(s.trackColorMenu))
            .accessibilityLabel(s.trackColorMenu)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "waveform")
                        .font(.system(size: 10))
                        .foregroundColor(VintageTheme.textSecondary)
                        .frame(width: 14)
                    Text(row.name)
                        .font(VintageTheme.monoMedium)
                        .foregroundColor(VintageTheme.textPrimary)
                        .lineLimit(1)
                    RecordLamp(phase: phase, s: s)
                    Spacer(minLength: 0)
                    // Datei laden (18.12.2026): als kleine Taste in der oberen Zeile, damit der Kopf in die Spalte passt.
                    Button { engine.importLinearAudio(into: row.id) } label: {
                        Image(systemName: "folder").font(.system(size: 9, weight: .semibold)).frame(width: 12, height: 12)
                    }
                    .buttonStyle(VintageSmallButtonStyle(isActive: false))
                    .help(tip(s.linearImport))
                    .accessibilityLabel(s.linearImport)
                    Button(row.isMuted ? "M" : "m") { engine.rack.setMuted(row.id, !row.isMuted) }
                        .buttonStyle(VintageSmallButtonStyle(isActive: row.isMuted, accent: .orange))
                        .help(tip(s.muteTooltip))
                        .accessibilityLabel(s.muteTooltip)
                    Button(row.isSoloed ? "S" : "s") { engine.rack.setSoloed(row.id, !row.isSoloed) }
                        .buttonStyle(VintageSmallButtonStyle(isActive: row.isSoloed,
                                                             accent: Color(red: 0.9, green: 0.9, blue: 0.1)))
                        .help(tip(s.soloTooltip))
                        .accessibilityLabel(s.soloTooltip)
                }
                HStack(spacing: 4) {
                    RecordKey(phase: phase, s: s) { engine.toggleLinearArm(row.id) }
                        .help(tip(s.linearArmTip))
                    MenuKey(menu: { inputMenu(row) }) {
                        Text(s.loopInputChannel(row.input, stereo: row.stereo))
                            .font(VintageTheme.monoSmall).lineLimit(1)
                            .foregroundColor(VintageTheme.textPrimary)
                            .padding(.horizontal, 6).frame(height: 20)
                            .background(PlasticKeyBackground(cornerRadius: 3))
                    }
                    .fixedSize()
                    .help(tip(s.loopInputTip))
                    // Mithören und Gate wie auf der Loop-Spur (v1.20.321).
                    Button(s.loopMonLabel) { engine.setLinearMonitor(row.id, !row.monitor) }
                        .buttonStyle(VintageSmallButtonStyle(isActive: row.monitor))
                        .lineLimit(1).fixedSize()
                        .help(tip(s.linearMonitorTip))
                    gateSlot(row)
                    Spacer(minLength: 0)
                }
            }
            LinearInputMeter(source: armed || row.monitor ? engine.rack.linear.inputMeter(row.id) : nil, s: s)
        }
        .padding(.leading, 6).padding(.trailing, 8).padding(.vertical, 6)
        .frame(height: ArrangementView.linearRowHeight(trackScale), alignment: .top)
        .overlay(Rectangle().fill(VintageTheme.panelBorder.opacity(0.3)).frame(height: 1), alignment: .top)
        .contentShape(Rectangle())
        .contextMenu {
            Button(s.linearImport) { engine.importLinearAudio(into: row.id) }
            Divider()
            Button(s.trackColorMenu + " …") { pickColor() }
            Divider()
            Button(s.linearRemoveTrack, role: .destructive) { engine.removeLinearAudioTrackUndoable(row.id, actionName: s.undoRemoveLinear) }
        }
    }

    /// Farbfelder der Spur (15.12.2026; seit v1.20.439 auch im Rechtsklick-Menü).
    private func pickColor() {
        TrackColorPalette.shared.open(title: row.name, current: row.colorIndex, s: s) { idx in
            engine.setLinearColor(row.id, idx)
        }
    }

    /// Gate wie ein Effektplatz: links Ein/Aus, Mitte Einstellungen, rechts Ort (wie im Loop-Kopf, v1.20.37).
    private func gateSlot(_ row: LinearRowsState.Row) -> some View {
        let g = row.gate
        let pos = g.isOn ? g.position : (g.resume ?? .input)
        return MixerSlotRow(title: "\(s.loopGateLabel) \(s.gatePositionShort(pos))",
                            tint: Color(red: 0.2, green: 0.6, blue: 0.85),
                            isOn: g.isOn, canToggle: true, canOpen: true,
                            toggle: { var n = g; n.toggle(); engine.setLinearGate(row.id, n) },
                            open: { showGate = true },
                            choices: [GatePosition.input, .preFader, .postFader].map { p in
                                MixerSlotChoice(id: p.rawValue, title: s.gatePosition(p), selected: g.position == p) {
                                    var n = g; n.position = p; n.resume = nil; engine.setLinearGate(row.id, n)
                                }
                            }, s: s, height: 19)
            .frame(minWidth: 60, maxWidth: 80)
            .help(tip(s.linearGateTip))
            .popover(isPresented: $showGate, arrowEdge: .bottom) {
                GatePopover(gate: g, s: s) { engine.setLinearGate(row.id, $0) }
            }
    }

    private func inputMenu(_ row: LinearRowsState.Row) -> NSMenu {
        var items: [NSMenuItem] = (0..<8).map { i in
            ClosureMenuItem(title: s.linearInputMono(i + 1), checked: row.input == i && !row.stereo) {
                engine.setLinearInput(row.id, input: i, stereo: false)
            }
        }
        items.append(.separator())
        items += stride(from: 0, to: 8, by: 2).map { i in
            ClosureMenuItem(title: s.linearInputStereo(i + 1), checked: row.input == i && row.stereo) {
                engine.setLinearInput(row.id, input: i, stereo: true)
            }
        }
        return .of(items)
    }
}

/// Eingangspegel der linearen Spur: misst, solange sie scharf ist; sonst gedimmt.
private struct LinearInputMeter: View {
    let source: InputPeakSource?
    let s: Str
    var body: some View {
        Group {
            if let source { InputMeterLayerHost(core: source) }
            else { RoundedRectangle(cornerRadius: 2).fill(Color.black.opacity(0.25)) }
        }
        .frame(width: 6)
        .frame(maxHeight: .infinity)
        .help(s.loopInputLevelTip)
    }
}

/// Zeilen der linearen Spuren: Regionen an ihrer Lage im Stück (Länge beim aktuellen Tempo).
struct LinearLanes: View {
    @ObservedObject var rows: LinearRowsState
    @ObservedObject var transport: TransportState
    let pointsPerPulse: CGFloat
    let startPulse: Int
    /// Abschnitte und Song für die Lage der Regionen unter Abschnittstempi (v1.20.314).
    let layout: ArrangementLayout
    let song: Song
    @Environment(\.arrangementTrackScale) private var trackScale
    @EnvironmentObject private var engine: SequencerEngine
    @AppStorage("appLanguage") private var lang: String = "en"
    @AppStorage("showTooltips") private var showTooltips: Bool = true
    private var s: Str { Str(lang) }

    static let color = Color(red: 0.35, green: 0.75, blue: 0.7)
    /// Auswahl (v1.20.447 gemeinsam mit MIDI und dem Menü „Region“): Klick wählt, ⇧/⌘-Klick ergänzt; Tastatur: ⌫ entfernt
    /// die Auswahl, ← → verschieben eine einzelne Region um eine Sechzehntel.
    @ObservedObject var selection: RegionSelectionState
    /// Zeile, über der gerade eine Datei schwebt (v1.20.319).
    @State private var dropTarget: UUID?

    var body: some View {
        let _ = LayoutDiag.mark() ? Self._printChanges() : ()
        // Beobachtet `transport` (Projekttempo): die Karte rechnet nicht gesetzte Abschnitte mit dem Projekttempo.
        let time = RegionTime(bpm: transport.bpm, map: engine.displayTempoMap(layout, song: song))
        ForEach(rows.rows) { row in
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .help(showTooltips ? s.linearEmptyTip : "")
                    .contextMenu { Button(s.linearImport) { engine.importLinearAudio(into: row.id) } }
                ForEach(row.regions) { reg in
                    LinearRegionView(rowID: row.id, reg: reg, time: time, pointsPerPulse: pointsPerPulse,
                                     selected: selection.contains(reg.id), color: row.color,
                                     groupShift: selection.groupShift(reg.id, track: row.id),
                                     inGroupDrag: selection.inGroupDrag(reg.id, track: row.id),
                                     onSelect: { click in
                                         if click { selection.click(reg.id, track: row.id, kind: .audio, extend: RegionSelectionState.extendKey) }
                                         else { selection.ensure(reg.id, track: row.id, kind: .audio) }
                                     })
                }
                if rows.armed.contains(row.id) {
                    LinearLiveTakeHost(wave: engine.rack.linear.liveTake(row.id),
                                       time: engine.liveTakeTime(bpm: transport.bpm, stored: time), pointsPerPulse: pointsPerPulse,
                                       color: row.color)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, minHeight: ArrangementView.linearRowHeight(trackScale),
                   maxHeight: ArrangementView.linearRowHeight(trackScale),
                   alignment: .topLeading)
            .overlay(Rectangle().fill(VintageTheme.panelBorder.opacity(0.3)).frame(height: 1), alignment: .top)
            .modifier(DropHighlight(active: dropTarget == row.id))
            .onDrop(of: FileDrop.types, isTargeted: FileDrop.targeted($dropTarget, row.id)) { providers, loc in
                let pulse = Double(loc.x / max(0.0001, pointsPerPulse))
                let document = engine.rack.linear.document           // Projekt beim Loslassen (R74-09)
                return FileDrop.load(providers) { engine.dropFiles($0, onAudioTrack: row.id, atPulse: pulse, document: document) }
            }
            .focusable()
            .onDeleteCommand {
                guard selection.track == row.id else { return }
                engine.removeSelectedRegions()
            }
            .onMoveCommand { dir in
                // Nur vorhandene Kennungen zählen (nach Undo bleibt sonst eine verschwundene mitgezählt, Codex 163).
                guard let sc = engine.regionScope(), sc.track == row.id, sc.ids.count == 1, let r = sc.ids.first,
                      let reg = row.regions.first(where: { $0.id == r }) else { return }
                switch dir {
                case .left:  LinearRegionView.nudge(engine, row: row.id, reg, by: -1, s: s)
                case .right: LinearRegionView.nudge(engine, row: row.id, reg, by: 1, s: s)
                default: break
                }
            }
            RowAutomation(state: engine.workspaceState, placement: engine.automationPlacement, rack: engine.rack,
                          row: row.id, pointsPerPulse: pointsPerPulse)
        }
    }
}

/// Lage einer Region in Pulsen und Frames ihrer Datei (v1.20.314). Ohne Karte linear mit dem Projekttempo; mit Karte
/// (wirksame Abschnittstempi) wie die Wiedergabe: ein Puls liegt bei Kartenzeit mal Abtastrate, eine Region beginnt
/// dort und läuft ihre Frames ab, über Tempowechsel hinweg. Ohne Karte rechnen alle Wege wie vor v1.20.314.
struct RegionTime {
    let bpm: Double
    let map: TempoMap?

    private func fpp(_ rate: Double) -> Double { rate * 2.5 / max(1, bpm) }
    /// Frames für `dp` Pulse ab Puls `p`.
    func frames(_ dp: Double, at p: Double, rate: Double) -> Double {
        guard let map else { return dp * fpp(rate) }
        return (map.seconds(atPulse: p + dp) - map.seconds(atPulse: p)) * rate
    }
    /// Pulse für `n` Frames ab Puls `p`.
    func pulses(_ n: Double, at p: Double, rate: Double) -> Double {
        guard let map else { return n / fpp(rate) }
        return map.pulse(atSeconds: map.seconds(atPulse: p) + n / rate) - p
    }
    /// Zeit des Pulses ab Stückbeginn (VoiceOver).
    func seconds(atPulse p: Double) -> Double { map?.seconds(atPulse: p) ?? p * 2.5 / max(1, bpm) }
    /// Umkehrung von `seconds(atPulse:)`.
    func pulse(atSeconds s: Double) -> Double { map?.pulse(atSeconds: s) ?? s * max(1, bpm) / 2.5 }
    /// Absoluter Ausgabeframe des Pulses, gerundet und gerechnet wie die Wiedergabe: mit Karte `TempoMap.frame`, ohne
    /// `songFrames(framesPerPulse:)` mit `rate · 2,5 / bpm` (die Reihenfolge der Rechnung entscheidet über halbe Frames,
    /// Codex 163).
    func frame(atPulse p: Double, rate: Double) -> Double {
        guard let map else { return (p * fpp(rate)).rounded() }
        return (map.seconds(atPulse: p) * rate).rounded()
    }
    /// Kleinster Puls, dessen gerundeter Frame `f` ist (Rückrechnung ohne Rundungsfehler, Codex 162-4).
    func pulse(atFrame f: Double, rate: Double) -> Double {
        var q = pulse(atSeconds: f / rate)
        var step = max(1e-12, abs(q) * 1e-15)
        for _ in 0..<64 where frame(atPulse: q, rate: rate) < f { q += step; step *= 2 }
        return q
    }
}

/// Eine Region im Arrangement (Etappe 3b-3, v1.20.183): Ziehen am Körper verschiebt (Sechzehntelraster, ⌥ ohne),
/// Ziehen an einer Kante kürzt bzw. verlängert bis zur Dateigrenze. Während der Geste nur lokale Vorschau; beim
/// Loslassen ein Schreibvorgang über die Engine (Kennungen, aktueller Stand, ein Undo-Schritt nur für diese Region).
struct LinearRegionView: View {
    let rowID: UUID
    let reg: AudioRegionRef
    let time: RegionTime
    let pointsPerPulse: CGFloat
    let selected: Bool
    var color: Color = LinearLanes.color
    /// Verschiebung während eines Gruppenzugs einer anderen gewählten Region (v1.20.450).
    var groupShift: Double = 0
    /// Gruppenzug läuft: die eigene Verschiebungsvorschau ruht, es gilt `groupShift` (Codex 164-4).
    var inGroupDrag = false
    /// `true` = Klick (ersetzt oder ergänzt die Auswahl), `false` = Gestenbeginn (behält eine Mehrfachauswahl).
    let onSelect: (Bool) -> Void
    @Environment(\.arrangementTrackScale) private var trackScale
    @EnvironmentObject private var engine: SequencerEngine
    @AppStorage("appLanguage") private var lang: String = "en"
    @AppStorage("showTooltips") private var showTooltips: Bool = true
    private var s: Str { Str(lang) }
    /// Vorschau der Geste: setzt sich beim Abbruch von selbst zurück (R9i-05).
    @GestureState private var drag: Drag?
    /// Belegung der Spur beim Gestenbeginn: ein Loslassen nach einem Projektwechsel schreibt nichts (R9i-04).
    @State private var startToken: UInt64?

    enum Part { case body, left, right, fadeIn, fadeOut }
    struct Drag { var part: Part; var dx: CGFloat; var snap: Bool }
    /// Raster: eine Sechzehntel in Pulsen.
    static let grid = 6.0
    static let handle: CGFloat = 6
    /// Breite der Trefferfläche eines Blendgriffs (6 pt Punkt plus Rand).
    static let fadeHit: CGFloat = 12

    /// Nächster Rasterpunkt in Richtung `steps` (±1): von Puls 8 rechts 12, links 6; auf dem Raster ±6.
    static func nudgeTarget(_ start: Double, by steps: Int) -> Double {
        let i = steps > 0 ? (start / grid + 1e-9).rounded(.down) + 1 : (start / grid - 1e-9).rounded(.up) - 1
        return max(0, i * grid)
    }

    /// Um ein Raster verschieben (Tastatur, VoiceOver, Menü).
    static func nudge(_ engine: SequencerEngine, row: UUID, _ reg: AudioRegionRef, by steps: Int, s: Str) {
        engine.editLinearRegion(row, region: reg.id, .init(start: nudgeTarget(reg.start, by: steps)), actionName: s.undoMoveRegion)
    }

    /// Ergebnis einer Geste als Änderung der Region (Vorschau und Schreibvorgang rechnen gleich). Verschieben:
    /// Lage im Raster, nie vor 0. Linke Kante: Lage und Dateianfang gemeinsam, höchstens bis zum Dateianfang
    /// zurück, mindestens ein Frame bleibt. Rechte Kante: Länge bis zum Dateiende, mindestens ein Frame.
    /// Unter Abschnittstempi (v1.20.314) rechnen Pulse und Frames über die Karte an der Stelle, an der sie liegen.
    static func gestureEdit(_ reg: AudioRegionRef, part: Part, dx: CGFloat, snap: Bool, time: RegionTime,
                            pointsPerPulse: CGFloat, fileFrames: Int?, grid snapGrid: RegionSnap = .sixteenth,
                            model: ArrangementModel? = nil) -> SequencerEngine.LinearRegionEdit {
        let rate = reg.sampleRate
        let dp = Double(dx / max(0.0001, pointsPerPulse))
        func snapped(_ p: Double) -> Double { snap ? snapGrid.snap(p, model: model) : p }
        func frames(_ dp: Double, at p: Double) -> Double { time.frames(dp, at: p, rate: rate) }
        func pulse(after n: Int) -> Double { reg.start + time.pulses(Double(n), at: reg.start, rate: rate) }
        switch part {
        case .body:
            return .init(start: max(0, snapped(reg.start + dp)))
        case .left:
            let want = max(0, snapped(reg.start + dp))
            let df = min(max(Int(frames(want - reg.start, at: reg.start).rounded()), -reg.offset), reg.length - 1)
            return .init(start: max(0, pulse(after: df)), offset: reg.offset + df, length: reg.length - df)
        case .fadeIn:                                              // frei, ohne Raster; bis zum Beginn der Ausblendung
            let f = Int((Double(reg.fadeIn) + frames(dp, at: pulse(after: reg.fadeIn))).rounded())
            return .init(fadeIn: min(max(0, f), reg.length - reg.fadeOut))
        case .fadeOut:
            let f = Int((Double(reg.fadeOut) - frames(dp, at: pulse(after: reg.length - reg.fadeOut))).rounded())
            return .init(fadeOut: min(max(0, f), reg.length - reg.fadeIn))
        case .right:
            let room = (fileFrames ?? (reg.offset + reg.length)) - reg.offset
            guard room >= 1 else { return .init() }                // Datei kürzer als der Dateianfang: nichts (R9i-07)
            let end = pulse(after: reg.length)
            let len = Int(frames(snapped(end + dp) - reg.start, at: reg.start).rounded())
            return .init(length: min(max(1, len), room))
        }
    }

    /// Ohne Karte (Tests und Aufrufer vor v1.20.314).
    static func gestureEdit(_ reg: AudioRegionRef, part: Part, dx: CGFloat, snap: Bool, bpm: Double,
                            pointsPerPulse: CGFloat, fileFrames: Int?) -> SequencerEngine.LinearRegionEdit {
        gestureEdit(reg, part: part, dx: dx, snap: snap, time: RegionTime(bpm: bpm, map: nil),
                    pointsPerPulse: pointsPerPulse, fileFrames: fileFrames)
    }

    private func edit(_ d: Drag) -> SequencerEngine.LinearRegionEdit {
        Self.gestureEdit(reg, part: d.part, dx: d.dx, snap: d.snap, time: time, pointsPerPulse: pointsPerPulse,
                         fileFrames: d.part == .right ? engine.linearFileFrames(reg.file) : nil,
                         grid: RegionSnap.current, model: engine.arrangementModel)
    }

    /// Pegel in dB, auf eine Stelle gerundet.
    /// Betrag in dB (ein negativer Faktor kehrt nur die Polarität um, R9v-01).
    /// Für 0 (Stille) −∞; `gainLabel` zeigt dann „stumm“ (R9w-02).
    static func gainDB(_ g: Float) -> Float { g == 0 ? -.infinity : (20 * log10(abs(g)) * 10).rounded() / 10 }
    static func gainLabel(_ g: Float, silent: String = "−∞ dB") -> String {
        g == 0 ? silent : String(format: "%+.1f dB", gainDB(g)) + (g < 0 ? " Ø" : "")
    }
    /// Ein Menüschritt: innerhalb von −60 … +12 dB, aber nie gegen die Richtung (ein geladener Wert außerhalb bleibt
    /// beim Schritt nach außen stehen und wandert beim Schritt nach innen um 1 dB, R9u-04).
    /// Gerechnet auf dem Betrag, das Vorzeichen (Polarität) bleibt; aus 0 führt „+1 dB“ an die untere Grenze (R9v-01).
    static func gainStep(_ g: Float, dB: Float) -> Float {
        let range = AudioRegionRef.gainRange
        let sign: Float = g < 0 ? -1 : 1, m = abs(g)
        if m == 0 { return dB > 0 ? range.lowerBound : 0 }
        let n = m * powf(10, dB / 20)
        return sign * (dB > 0 ? min(n, max(m, range.upperBound)) : max(n, min(m, range.lowerBound)))
    }

    /// Dauer in ms; unter 10 ms mit zwei Stellen, damit eine kurze Blende nie wie keine klingt (R9w-01).
    static func msLabel(_ frames: Int, rate: Double) -> String {
        let ms = Double(frames) / rate * 1000
        return frames == 0 ? "0 ms" : String(format: ms < 10 ? "%.2f ms" : "%.0f ms", ms)
    }

    /// Blende per Menü/VoiceOver um eine Sechzehntel ändern (R9u-05), in den Grenzen der Geste.
    static func fadeStep(_ reg: AudioRegionRef, part: Part, by steps: Int, bpm: Double) -> SequencerEngine.LinearRegionEdit {
        fadeStep(reg, part: part, by: steps, time: RegionTime(bpm: bpm, map: nil))
    }
    /// Eine Sechzehntel an der Stelle der Blende (unter Abschnittstempi in deren Tempo).
    static func fadeStep(_ reg: AudioRegionRef, part: Part, by steps: Int, time: RegionTime) -> SequencerEngine.LinearRegionEdit {
        let at = part == .fadeIn ? reg.start : reg.start + time.pulses(Double(reg.length), at: reg.start, rate: reg.sampleRate) - grid
        let d = Int(time.frames(grid, at: max(reg.start, at), rate: reg.sampleRate).rounded()) * steps
        switch part {
        case .fadeIn: return .init(fadeIn: min(max(0, reg.fadeIn + d), reg.length - reg.fadeOut))
        default:      return .init(fadeOut: min(max(0, reg.fadeOut + d), reg.length - reg.fadeIn))
        }
    }

    var body: some View {
        let e = inGroupDrag ? nil : drag.map(edit)
        let start = (e?.start ?? reg.start) + groupShift
        let length = e?.length ?? reg.length
        let fitted = reg.fades(forLength: length)                  // wie beim Schreiben (R9u-03)
        let fadeIn = e?.fadeIn ?? fitted.fadeIn, fadeOut = e?.fadeOut ?? fitted.fadeOut
        // Breite aus der Lage des Endes (unter Abschnittstempi über die Karte, v1.20.314).
        // Trefferfläche genau aus Anfang und Ende (Codex 157); sehr kurze Regionen zeigt eine Linie ohne Treffer.
        let w = max(0, CGFloat(time.pulses(Double(length), at: start, rate: reg.sampleRate)) * pointsPerPulse)
        let baseWidth = CGFloat(time.pulses(Double(reg.length), at: reg.start, rate: reg.sampleRate)) * pointsPerPulse
        // Blenden als Anteil der Breite über die Lage in Pulsen (unter Abschnittstempi nicht linear, Codex 73).
        let fr = Self.fadeFractions(time, start: start, length: length, fadeIn: fadeIn, fadeOut: fadeOut, rate: reg.sampleRate)
        let fileName = URL(fileURLWithPath: reg.file).deletingPathExtension().lastPathComponent
        let name = s.takeTitle(fileName, w < 36 ? reg.takes : nil)
        accessible(RoundedRectangle(cornerRadius: 4)
            .fill(color.opacity(drag == nil ? 0.35 : 0.5))
            .overlay(RoundedRectangle(cornerRadius: 4)
                .stroke(selected ? VintageTheme.textPrimary : color.opacity(0.9), lineWidth: selected ? 2 : 1))
            // Wellenform des sichtbaren Dateiausschnitts mit Pegel und Blenden (v1.20.233).
            .overlay(RegionWaveform(file: reg.file, offset: e?.offset ?? reg.offset, length: length, gain: reg.gain,
                                    fadeIn: fadeIn, fadeOut: fadeOut)
                .allowsHitTesting(false))
            // Blenden als abgedunkelte Dreiecke über der Region.
            .overlay(FadeShape(fadeIn: fr.fadeIn, fadeOut: fr.fadeOut)
                .fill(Color.black.opacity(0.35)).allowsHitTesting(false))
            .overlay(alignment: .topLeading) {
                Text(reg.gain == 1 ? name : name + " " + Self.gainLabel(reg.gain, silent: s.linearGainSilent))
                    .font(VintageTheme.monoSmall)
                    .foregroundColor(VintageTheme.textPrimary)
                    .lineLimit(1)
                    .padding(.horizontal, 4).padding(.top, 2)
                    .padding(.trailing, reg.takes == nil ? 0 : w >= 140 ? 110 : w >= 36 ? 34 : 0)
            }
            .frame(width: w, height: ArrangementView.linearRowHeight(trackScale) - 6)
            .clipped()
            .overlay(alignment: .leading) { ArrangementView.thinMark(width: w, color: color) }
            .contentShape(Rectangle())
            .gesture(dragGesture(.body))
            .simultaneousGesture(TapGesture().onEnded { onSelect(true) })
            // Kanten nur, wenn neben ihnen noch Körper bleibt (sonst nur Verschieben; zum Kürzen heranzoomen, R9i-09).
            // Entscheidung nach der Breite vor der Geste; der benutzte Griff bleibt bis zum Gestenende (R9j-04).
            .overlay(alignment: .leading) { if baseWidth >= Self.handle * 4 || drag?.part == .left { edgeHandle(.left) } }
            .overlay(alignment: .trailing) { if baseWidth >= Self.handle * 4 || drag?.part == .right { edgeHandle(.right) } }
            // Blendgriffe an den oberen Ecken, innerhalb der Kantengriffe; nur bei genug Breite.
            .overlay(alignment: .topLeading) { fadeCorner(.fadeIn, fr.fadeIn, width: w, base: baseWidth) }
            .overlay(alignment: .topTrailing) { fadeCorner(.fadeOut, fr.fadeOut, width: w, base: baseWidth) }
            .help(showTooltips ? s.linearRegionTip(URL(fileURLWithPath: reg.file).lastPathComponent,
                                                   Double(reg.length) / reg.sampleRate) + "\n" + s.linearRegionEditTip : "")
            .contextMenu { menu }, name: s.takeTitle(fileName, reg.takes))
            .overlay(alignment: .topTrailing) { if w >= 140 { takeItems.badge } else if w >= 36 { takeItems.compactBadge } }
            .offset(x: CGFloat(start) * pointsPerPulse, y: 3)
            // Beginn und Ende (auch Abbruch) der Geste: Undo-Sperre und Belegungsbeleg (R9i-04/05).
            .onChange(of: drag != nil) { active in
                engine.rack.linear.gestureActive = active
                // Abbruch (Escape, Verschwinden): Gruppenvorschau zurück.
                if !active, engine.regionSelection.groupDrag?.dragger == reg.id { engine.regionSelection.groupDrag = nil }
                if active {
                    startToken = engine.rack.linear.bindingToken(rowID)
                    _ = engine.linearFileFrames(reg.file, fresh: true)   // Cache auf die aktuelle Datei (R9k-02)
                    onSelect(false)
                }
            }
            .onDisappear {
                if drag != nil { engine.rack.linear.gestureActive = false }
                if engine.regionSelection.groupDrag?.dragger == reg.id { engine.regionSelection.groupDrag = nil }
            }
    }

    /// VoiceOver: Name, Lage und Dauer, Blenden und Pegel als Wert; Verschieben, Entfernen und Blenden als Aktionen
    /// (Codex R9b-12, R9e-09, R9u-05, R9v-03).
    private func accessible<V: View>(_ v: V, name: String) -> some View {
        v.accessibilityElement(children: .ignore)
            .accessibilityLabel(s.linearRegionA11y(name, time.seconds(atPulse: reg.start), Double(reg.length) / reg.sampleRate))
            .accessibilityValue(a11yValue)                            // Blenden und Pegel ablesbar (R9v-03)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityAction(named: Text(s.linearMoveLeft)) { Self.nudge(engine, row: rowID, reg, by: -1, s: s) }
            .accessibilityAction(named: Text(s.linearMoveRight)) { Self.nudge(engine, row: rowID, reg, by: 1, s: s) }
            .accessibilityAction(named: Text(s.linearRemoveRegion)) { engine.removeLinearRegion(rowID, region: reg.id) }
            .accessibilityAction(named: Text(s.linearFadeInLonger)) { fade(.fadeIn, 1) }
            .accessibilityAction(named: Text(s.linearFadeInShorter)) { fade(.fadeIn, -1) }
            .accessibilityAction(named: Text(s.linearFadeOutLonger)) { fade(.fadeOut, 1) }
            .accessibilityAction(named: Text(s.linearFadeOutShorter)) { fade(.fadeOut, -1) }
    }

    private var takeItems: TakeCommandItems<AudioRegionRef> {
        TakeCommandItems(engine: engine, target: RegionTarget(track: rowID, id: reg.id, kind: .audio), region: reg, s: s)
    }

    @ViewBuilder private var menu: some View {
        takeItems
        Button(s.linearMoveLeft) { Self.nudge(engine, row: rowID, reg, by: -1, s: s) }
        Button(s.linearMoveRight) { Self.nudge(engine, row: rowID, reg, by: 1, s: s) }
        Divider()
        RegionCommandItems(engine: engine, selection: engine.regionSelection, s: s,
                           target: RegionTarget(track: rowID, id: reg.id, kind: .audio))
        Divider()
        Button(s.linearGainUp) { setGain(Self.gainStep(reg.gain, dB: 1)) }
        Button(s.linearGainDown) { setGain(Self.gainStep(reg.gain, dB: -1)) }
        Button(s.linearGainReset) { setGain(1) }.disabled(reg.gain == 1)
        Button(s.linearFadeInLonger) { fade(.fadeIn, 1) }
        Button(s.linearFadeInShorter) { fade(.fadeIn, -1) }.disabled(reg.fadeIn == 0)
        Button(s.linearFadeOutLonger) { fade(.fadeOut, 1) }
        Button(s.linearFadeOutShorter) { fade(.fadeOut, -1) }.disabled(reg.fadeOut == 0)
        Button(s.linearFadeReset) {
            engine.editLinearRegion(rowID, region: reg.id, .init(fadeIn: 0, fadeOut: 0), actionName: s.undoFadeRegion)
        }.disabled(reg.fadeIn == 0 && reg.fadeOut == 0)
        Divider()
        // Werkzeuge (v1.20.466): AppKit-Folgemenü wie „Take wählen“ (kein SwiftUI-Menu im Kontextmenü, macOS 12).
        Button(s.toolsMenu + " ▸") {
            let tools = engine.audioTools
            let row = rowID, id = reg.id
            NSMenu.popUpAtMouse {
                var items: [NSMenuItem] = tools.map { t in
                    ClosureMenuItem(title: t.title(s), checked: false) { engine.runTool(t, onRegion: id, track: row) }
                }
                if items.isEmpty { items = [.note(s.toolsNone)] }
                items.append(.separator())
                items.append(ClosureMenuItem(title: s.toolsOpenFolder, checked: false) { ToolSetup.openFolder() })
                items.append(ClosureMenuItem(title: s.toolsSetup, checked: false) { ToolSetup.show(s) })
                return .of(items)
            }
        }
        Divider()
        Button(s.linearRemoveRegion, role: .destructive) { engine.removeLinearRegion(rowID, region: reg.id) }
    }

    /// Lage eines Blendgriffs aus dem Anteil der Blende an der Breite: in seiner Hälfte (R9u-02).
    static func fadeHandleX(_ fraction: CGFloat, width w: CGFloat) -> CGFloat {
        min(handle + fraction * w, max(handle, w / 2 - fadeHit))
    }

    /// Anteile der Blenden an der gezeichneten Breite: Ende der Einblendung und Beginn der Ausblendung über ihre Lage in
    /// Pulsen — dieselbe Abbildung wie Breite und Geste (unter Abschnittstempi nicht proportional zu den Frames).
    static func fadeFractions(_ time: RegionTime, start: Double, length: Int, fadeIn: Int, fadeOut: Int,
                              rate: Double) -> (fadeIn: CGFloat, fadeOut: CGFloat) {
        let total = time.pulses(Double(length), at: start, rate: rate)
        guard total > 0 else { return (0, 0) }
        let inP = time.pulses(Double(fadeIn), at: start, rate: rate)
        let outStart = time.pulses(Double(length - fadeOut), at: start, rate: rate)
        return (CGFloat(min(1, max(0, inP / total))), CGFloat(min(1, max(0, 1 - outStart / total))))
    }

    private var a11yValue: String {
        s.linearRegionA11yValue(Self.msLabel(reg.fadeIn, rate: reg.sampleRate), Self.msLabel(reg.fadeOut, rate: reg.sampleRate),
                                Self.gainLabel(reg.gain, silent: s.linearGainSilent))
    }

    /// Blendgriff einer Ecke: nur wenn die Region vor und während der Geste breit genug ist (R9v-02), sonst nur der
    /// gerade benutzte; jeder bleibt in seiner Hälfte (R9u-02).
    @ViewBuilder
    private func fadeCorner(_ part: Part, _ fraction: CGFloat, width w: CGFloat, base: CGFloat) -> some View {
        if (base >= Self.handle * 6 && w >= Self.handle * 6) || drag?.part == part {
            let x = Self.fadeHandleX(fraction, width: w)
            fadeHandle(part).offset(x: part == .fadeIn ? x : -x)
        }
    }

    private func fade(_ part: Part, _ steps: Int) {
        let time = time
        engine.editLinearRegion(rowID, region: reg.id, actionName: s.undoFadeRegion) { r, _ in
            Self.fadeStep(r, part: part, by: steps, time: time)
        }
    }

    private func setGain(_ g: Float) {
        engine.editLinearRegion(rowID, region: reg.id, .init(gain: g), actionName: s.undoGainRegion)
    }

    private func fadeHandle(_ part: Part) -> some View {
        Rectangle()
            .fill(VintageTheme.textPrimary.opacity(0.8))
            .frame(width: 6, height: 6)
            .padding(3)
            .contentShape(Rectangle())
            .gesture(dragGesture(part))
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
    }

    private func edgeHandle(_ part: Part) -> some View {
        Color.clear
            .frame(width: Self.handle)
            .contentShape(Rectangle())
            .gesture(dragGesture(part))
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
    }

    /// Verschiebung der gezogenen Region in Pulsen (wie die Vorschau, mit Raster).
    private func groupDelta(_ dx: CGFloat) -> Double {
        let e = Self.gestureEdit(reg, part: .body, dx: dx, snap: !NSEvent.modifierFlags.contains(.option), time: time,
                                 pointsPerPulse: pointsPerPulse, fileFrames: nil, grid: RegionSnap.current,
                                 model: engine.arrangementModel)
        return engine.clampedGroupMove((e.start ?? reg.start) - reg.start)
    }

    private func dragGesture(_ part: Part) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .updating($drag) { v, state, _ in
                state = Drag(part: part, dx: v.translation.width, snap: !NSEvent.modifierFlags.contains(.option))
            }
            .onChanged { v in
                // Mehrfachauswahl: die übrigen gewählten Regionen ziehen mit (v1.20.450).
                guard part == .body, engine.regionSelection.movesGroup(reg.id, track: rowID) else { return }
                let d = groupDelta(v.translation.width)
                if engine.regionSelection.groupDrag?.pulses != d {
                    engine.regionSelection.groupDrag = RegionGroupDrag(track: rowID, dragger: reg.id, pulses: d)
                }
            }
            .onEnded { v in
                let d = Drag(part: part, dx: v.translation.width, snap: !NSEvent.modifierFlags.contains(.option))
                engine.rack.linear.gestureActive = false
                let group = part == .body && engine.regionSelection.movesGroup(reg.id, track: rowID)
                if engine.regionSelection.groupDrag?.dragger == reg.id { engine.regionSelection.groupDrag = nil }
                // Nur in derselben Belegung der Spur (kein Projektwechsel, keine Version dazwischen).
                guard let t = startToken, engine.rack.linear.bindingToken(rowID) == t else { return }
                if group { engine.moveSelectedRegions(byPulses: groupDelta(v.translation.width)); return }
                // Ergebnis aus der aktuellen Datei: die Engine liest einmal frisch, rechnet und prüft damit (R9m-03).
                let (time, ppp, grid, model) = (time, pointsPerPulse, RegionSnap.current, engine.arrangementModel)
                let action = part == .body ? s.undoMoveRegion : (part == .fadeIn || part == .fadeOut) ? s.undoFadeRegion : s.undoTrimRegion
                engine.editLinearRegion(rowID, region: reg.id, actionName: action) {
                    r, frames in
                    Self.gestureEdit(r, part: d.part, dx: d.dx, snap: d.snap, time: time, pointsPerPulse: ppp,
                                     fileFrames: d.part == .right ? frames : nil, grid: grid, model: model)
                }
            }
    }
}

/// Ein- und Ausblendung als Fläche über der Region (Anteile der Breite).
/// Wellenform einer Audio-Region (v1.20.233): Blatt-View, beobachtet nur den Änderungszähler ihrer Datei (R16-10).
/// Je Bildspalte Min/Max aus `WaveformSummary`, je Eintrag mit Pegel und Blenden der Region gewichtet — dieselbe
/// Hüllkurve wie der Audioleser (`AudioStream`), an der lautesten Stelle des Eintrags (R16-08).
struct RegionWaveform: View {
    let file: String
    let offset: Int
    let length: Int
    let gain: Float
    let fadeIn: Int
    let fadeOut: Int

    var body: some View { Inner(state: WaveformStore.shared.state(for: file), file: file, offset: offset, length: length,
                                gain: gain, fadeIn: fadeIn, fadeOut: fadeOut) }

    /// Höchstzahl der Spalten (sehr breite Regionen bei starkem Zoom zeichnen gröber).
    static let maxColumns = 4096

    /// Pegelfaktor bei Frame `k` der Region (wie `AudioStream.Piece.shape`).
    static func envelope(_ k: Int, length: Int, fadeIn: Int, fadeOut: Int) -> Float {
        var g: Float = 1
        if fadeIn > 0, k < fadeIn { g *= (Float(k) + 0.5) / Float(fadeIn) }
        if fadeOut > 0, k >= length - fadeOut { g *= (Float(length - k) - 0.5) / Float(fadeOut) }
        return max(0, g)
    }

    /// Größter Pegelfaktor in Frames `[a, b)`: die Hüllkurve steigt, bleibt und fällt — geprüft an den Rändern und an
    /// den Knicken innerhalb des Bereichs.
    static func maxEnvelope(_ a: Int, _ b: Int, length: Int, fadeIn: Int, fadeOut: Int) -> Float {
        guard b > a else { return envelope(a, length: length, fadeIn: fadeIn, fadeOut: fadeOut) }
        // Im Plateau ist der Spitzenwert bekannt. Keine temporären Arrays pro
        // Summary-Eintrag, auch wenn nur ein kurzer Teil der Region eine Blende hat.
        if a < length - fadeOut, b > fadeIn, fadeIn < length - fadeOut { return 1 }
        var pts = [a, b - 1]
        if fadeIn > 0, fadeIn - 1 > a, fadeIn - 1 < b - 1 { pts.append(fadeIn - 1) }
        if fadeIn < b, fadeIn > a { pts.append(fadeIn) }
        let tail = length - fadeOut
        if fadeOut > 0, tail > a, tail < b { pts.append(tail) }
        if tail - 1 > a, tail - 1 < b { pts.append(tail - 1) }
        return pts.map { envelope($0, length: length, fadeIn: fadeIn, fadeOut: fadeOut) }.max() ?? 1
    }

    private struct Inner: View {
        @ObservedObject var state: WaveformFileState
        let file: String
        let offset: Int
        let length: Int
        let gain: Float
        let fadeIn: Int
        let fadeOut: Int

        var body: some View {
            let _ = state.revision
            let summary = WaveformStore.shared.summary(for: file)
            WideCanvas { ctx, size in
                guard let summary, length > 0, size.width >= 1 else { return }
                let count = max(1, min(RegionWaveform.maxColumns, Int(size.width.rounded(.up))))
                let (len, fi, fo, g) = (length, fadeIn, fadeOut, gain)
                let cols = summary.columns(from: offset, length: length, count: count) { a, b in
                    g * RegionWaveform.maxEnvelope(a, b, length: len, fadeIn: fi, fadeOut: fo)
                }
                let colW = size.width / CGFloat(count)
                let mid = size.height / 2, half = size.height / 2 - 1
                var path = Path()
                for (c, v) in cols.enumerated() {
                    let top = mid - CGFloat(max(-1, min(1, v.max))) * half
                    let bottom = mid - CGFloat(max(-1, min(1, v.min))) * half
                    path.addRect(CGRect(x: CGFloat(c) * colW, y: top, width: max(1, colW), height: max(1, bottom - top)))
                }
                ctx.fill(path, with: .color(VintageTheme.textPrimary.opacity(0.45)))
            }
        }
    }
}

private struct FadeShape: Shape {
    var fadeIn: CGFloat
    var fadeOut: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path()
        if fadeIn > 0 {
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.minX + fadeIn * r.width, y: r.minY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.closeSubpath()
        }
        if fadeOut > 0 {
            p.move(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - fadeOut * r.width, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.closeSubpath()
        }
        return p
    }
}


/// Faktor der Spurhöhe im Arrangement (v1.20.440); außerhalb des Arrangements 1.
private struct ArrangementTrackScaleKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }

extension EnvironmentValues {
    var arrangementTrackScale: CGFloat {
        get { self[ArrangementTrackScaleKey.self] }
        set { self[ArrangementTrackScaleKey.self] = newValue }
    }
}
