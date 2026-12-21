import SwiftUI
import AppKit

// MARK: - Automationsspuren im Arrangement (v1.20.240, Etappe 6)
//
// Je Kanal mit Lautstärke-Hüllkurve eine Zeile unter den Spuren (auch Busse und Aux, die keine eigene Arrangementzeile
// haben). Bedienung: Klick in die leere Fläche setzt einen Punkt, Ziehen verschiebt (Raster eine Sechzehntel, mit ⌥
// frei), Doppelklick auf einen Punkt löscht ihn, Rechtsklick wählt für den zuletzt berührten Punkt Linear/Halten.
// Eine Geste ist ein Undo-Schritt; die Vorschau während des Ziehens bleibt lokal.

enum AutomationLaneMetrics {
    static let titleHeight: CGFloat = 26
    static let laneHeight: CGFloat = 52
    /// Raster beim Setzen/Ziehen: eine Sechzehntel (6 Song-Pulse).
    static let gridPulses: Double = 6
    static let pointRadius: CGFloat = 4
    static let color = Color(red: 0.98, green: 0.72, blue: 0.25)
    static let panColor = Color(red: 0.35, green: 0.80, blue: 0.85)
    static let sendColor = Color(red: 0.95, green: 0.42, blue: 0.38)
    static let parameterColor = Color(red: 0.72, green: 0.55, blue: 0.98)
    static let ccColor = Color(red: 0.45, green: 0.85, blue: 0.45)
    static func color(_ t: AutomationTarget) -> Color {
        switch t {
        case .pan: return panColor; case .send: return sendColor; case .parameter: return parameterColor
        case .midiCC: return ccColor
        default: return color
        }
    }
    /// Name des Ziels; ein Send trägt den Namen seines Busses (v1.20.247).
    static func name(_ t: AutomationTarget, _ s: Str, rack: InstrumentRack) -> String {
        guard let b = t.sendBus else { return s.automationTargetName(t) }
        return s.automationSendName(rack.channel(b)?.name ?? "—")
    }

    /// Wert ↔ Höhe. Lautstärke (linearer Gain) nach der Faderkennlinie wie der Fader im Mixer; Panorama linear,
    /// oben rechts, Mitte in der Mitte (v1.20.243); Send-Pegel nach der Kennlinie des Send-Reglers, oben 0 dB.
    static func y(_ v: Double, target: AutomationTarget = .volume, height: CGFloat) -> CGFloat {
        let pos: Double
        switch target {
        case .pan: pos = (v + 1) / 2
        case .parameter: pos = v                                   // Plug-in-Regler linear 0 … 100 % (v1.20.251)
        case .midiCC: pos = v / 127                                // MIDI-CC linear 0 … 127 (B3)
        case .send: pos = FaderLaw.position(forGain: v) / sendTop
        default: pos = FaderLaw.position(forGain: v)
        }
        return CGFloat(1 - pos) * (height - 8) + 4
    }
    static func value(_ y: CGFloat, target: AutomationTarget = .volume, height: CGFloat) -> Double {
        let pos = max(0, min(1, 1 - Double((y - 4) / max(1, height - 8))))
        if target == .pan { return pos * 2 - 1 }
        if case .parameter = target { return pos }
        if target.isCC { return (pos * 127).rounded() }
        if case .send = target {
            return pos <= 0 ? 0 : min(Double(InstrumentRack.maxSendLevel), FaderLaw.gain(forPosition: pos * sendTop))
        }
        return min(Double(InstrumentRack.maxGain), FaderLaw.gain(forPosition: pos))
    }
    private static let sendTop = max(0.01, FaderLaw.position(forGain: Double(InstrumentRack.maxSendLevel)))
    /// Bezugslinie: 0 dB bzw. Mitte; beim Send −6 dB (Startwert eines neuen Sends).
    static func reference(_ t: AutomationTarget) -> Double {
        switch t {
        case .pan: return 0
        case .send: return Double(InstrumentRack.defaultSendLevel)
        case .parameter: return 0.5
        case .midiCC: return 64
        default: return 1
        }
    }
}

/// Eine Automationszeile: Kanal und Ziel (v1.20.243).
struct AutomationRow: Identifiable {
    let channel: InstrumentChannelData
    let target: AutomationTarget
    var id: String { "\(channel.id.uuidString)-\(target.key)" }
    static func channels(_ all: [InstrumentChannelData], only: Set<UUID>?) -> [InstrumentChannelData] {
        guard let only else { return all }
        return all.filter { only.contains($0.id) }
    }
    /// Höhe eines Automationsblocks: Titelzeile und je Hüllkurve eine Zeile (für die Zeilenlage im Arrangement).
    static func blockHeight(_ channels: [InstrumentChannelData]) -> CGFloat {
        AutomationLaneMetrics.titleHeight + CGFloat(rows(channels).count) * AutomationLaneMetrics.laneHeight
    }
    static func rows(_ channels: [InstrumentChannelData]) -> [AutomationRow] {
        channels.flatMap { c in
            c.mixerTargets.compactMap { t in c.automationLane(t) != nil ? AutomationRow(channel: c, target: t) : nil }
                + c.automation.filter { !$0.target.isMixer }.map { AutomationRow(channel: c, target: $0.target) }
        }
    }
}

/// Kopfspalte: Titel mit „+“ und je Kanal ein Kopf.
struct AutomationHeaders: View {
    @ObservedObject var rack: InstrumentRack
    /// Nur diese Kanäle (nil = alle). Unter einer Spur (Plan B2) genau ihr Kanal, im Restblock die übrigen.
    var only: Set<UUID>? = nil
    /// Unter einer Spur: eingerückte Titelzeile ohne Kanalnamen in den Köpfen.
    var underTrack = false
    /// Zeile, unter der der Block steht: vor dem Anlegen wird geprüft, dass ihr Kanal noch derselbe ist (Codex 103-1).
    var row: UUID? = nil
    @EnvironmentObject private var engine: SequencerEngine
    @AppStorage("appLanguage") private var lang: String = "en"
    @AppStorage("showTooltips") private var showTooltips: Bool = true
    /// Kanal, für den die Auswahl der Plug-in-Regler offen ist (v1.20.251).
    @State private var pickChannel: UUID?
    /// Kanal, für den die Auswahl der MIDI-Controller offen ist (B3).
    @State private var pickCC: UUID?
    private var s: Str { Str(lang) }

    var body: some View {
        let channels = AutomationRow.channels(rack.channels, only: only)
        let shown = AutomationRow.rows(channels)
        // Plug-in-Regler: Kanäle mit Instrument oder Effekten, solange die Zahl der Hüllkurven es zulässt.
        let pluginChannels = channels.filter { c in
            c.source.isInstrument && c.auxInput == nil && !rack.parameterSources(for: c.id).isEmpty
        }
        // MIDI-CC (B3): Instrumentkanäle, solange eine zulässige Nummer frei ist.
        let ccChannels = channels.filter { c in
            c.source.isInstrument && c.automation.count < InstrumentChannelData.maxAutomationLanes
                && AutomationTarget.allowedCCs.contains { c.automationLane(.midiCC($0)) == nil }
        }
        // Sends nur, solange der Send besteht (eine verwaiste Hüllkurve bleibt sichtbar, ohne Wirkung).
        let free = channels.filter { $0.automation.count < InstrumentChannelData.maxAutomationLanes }.flatMap { c in
            (AutomationTarget.stageTargets + c.sends.map { AutomationTarget.send(bus: $0.bus) })
                .compactMap { t in c.automationLane(t) == nil ? (c, t) : nil }
        }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(underTrack ? s.automationSection.capitalized : (only == nil ? s.automationSection : s.automationOtherChannels))
                    .font(underTrack ? VintageTheme.monoSmall : VintageTheme.monoBold)
                    .foregroundColor(VintageTheme.textSecondary)
                Spacer(minLength: 0)
                MenuKey(menu: {
                    .of(free.map { c, t in
                        ClosureMenuItem(title: underTrack ? AutomationLaneMetrics.name(t, s, rack: rack)
                                            : "\(c.name) · \(AutomationLaneMetrics.name(t, s, rack: rack))", checked: false) { add(c, t) }
                    } + (pluginChannels.isEmpty ? [] : [.separator()]) + pluginChannels.flatMap { parameterMenus($0) } + ccChannels.map { c in
                        ClosureMenuItem(title: underTrack ? s.automationAddCC : "\(c.name) · \(s.automationAddCC)",
                                        checked: false) { pickCC = c.id }
                    })
                }) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(free.isEmpty && pluginChannels.isEmpty && ccChannels.isEmpty ? VintageTheme.textSecondary.opacity(0.4) : VintageTheme.textSecondary)
                        .frame(width: 18, height: 16)
                }
                .fixedSize()
                .disabled(free.isEmpty && pluginChannels.isEmpty && ccChannels.isEmpty)
                .help(showTooltips ? s.automationAddTip : "")
                .accessibilityLabel(s.automationAddTip)
                .popover(isPresented: Binding(get: { pickChannel != nil }, set: { if !$0 { pickChannel = nil } }),
                         arrowEdge: .bottom) {
                    if let id = pickChannel, let c = rack.channel(id) {
                        CCTargetPicker(channelID: id, current: nil, ccNumber: 0,
                                       initialSource: rack.parameterSources(for: id).first?.id ?? "", s: s,
                                       showMIDI: false, readableOnly: true) { ref in
                            pickChannel = nil
                            if let ref { addParameter(c, ref) }
                        }
                        .environmentObject(engine)
                    }
                }
                .popover(isPresented: Binding(get: { pickCC != nil }, set: { if !$0 { pickCC = nil } }),
                         arrowEdge: .bottom) {
                    if let id = pickCC, let c = rack.channel(id) {
                        CCNumberPicker(taken: Set(c.automation.compactMap(\.target.ccNumber)), s: s) { n in
                            pickCC = nil
                            addCC(c, n)
                        }
                    }
                }
            }
            .padding(.leading, underTrack ? 28 : 10)
            .padding(.trailing, 10)
            .frame(height: AutomationLaneMetrics.titleHeight)
            .overlay(Rectangle().fill(VintageTheme.panelBorder.opacity(underTrack ? 0.3 : 0.5)).frame(height: 1), alignment: .top)
            ForEach(shown) { row in header(row.channel, row.target) }
        }
    }

    /// Steht der Block noch unter der Zeile mit diesem Kanal? Frisch gerechnet, nicht aus der Anzeige.
    private func stillOwned(_ c: InstrumentChannelData) -> Bool {
        guard let row else { return true }
        return engine.automationOwners().channel(forKey: row) == c.id
    }

    private func add(_ c: InstrumentChannelData, _ t: AutomationTarget) {
        guard stillOwned(c) else { return }
        let start: Float
        switch t {
        case .pan: start = c.pan
        case .send(let b): start = c.sends.first { $0.bus == b }?.level ?? InstrumentRack.defaultSendLevel
        default: start = c.volume
        }
        let lane = AutomationLane(target: t, points: [.init(pulse: 0, value: Double(start))])
        engine.setChannelAutomation(c.id, target: t, lane: lane, ifCurrent: .some(nil), actionName: s.undoAutomation)
    }

    private func parameterMenus(_ c: InstrumentChannelData) -> [NSMenuItem] {
        let prefix = underTrack ? "" : c.name + " · "
        guard c.automation.count < InstrumentChannelData.maxAutomationLanes else { return [.note(prefix + s.paramLimit)] }
        var menus: [NSMenuItem] = []
        for source in rack.parameterSources(for: c.id) {
            let name = source.effectIndex.map { s.ccTargetEffect($0 + 1, source.name) } ?? s.ccTargetInstrument(source.name)
            let root = NSMenuItem(title: prefix + name, action: nil, keyEquivalent: "")
            var items: [NSMenuItem] = []
            for p in rack.parameters(for: c.id, source: source) where source.ready && p.readable && p.independent {
                let ref = InstrumentRack.parameterRef(p, of: source)
                let exists = c.automationLane(.parameter(ref)) != nil
                let title = (p.group.isEmpty ? "" : p.group + " · ") + p.name + (p.rampable && !p.discrete ? "" : " · " + s.paramSteps)
                items.append(ClosureMenuItem(title: title, checked: exists) { addParameter(c, ref) }
                    .with(enabled: !exists, toolTip: s.paramProtected))
            }
            root.submenu = .of(items.isEmpty ? [.note(source.ready ? s.paramUnavailable : s.ccTargetNotLoaded)] : items)
            menus.append(root)
        }
        menus.append(ClosureMenuItem(title: prefix + s.ccTargetSearch + "…", checked: false) { pickChannel = c.id })
        return menus
    }

    /// Neue Hüllkurve auf einem Plug-in-Regler: Start- und Handwert = aktueller Reglerwert (vor jeder Übernahme).
    private func addParameter(_ c: InstrumentChannelData, _ ref: ParameterRef) {
        guard stillOwned(c) else { return }
        let t = AutomationTarget.parameter(ref)
        guard c.automationLane(t) == nil else { return }
        // Ohne lesbaren Anfangswert keine Kurve: Handwert und Startpunkt wären erfunden (R26-07).
        guard let now = rack.parameterValue(ref, in: c.id) else { engine.showTransportHint(s.paramUnavailable); return }
        var lane = AutomationLane(target: t, points: [.init(pulse: 0, value: now)])
        lane.hand = now
        engine.setChannelAutomation(c.id, target: t, lane: lane, ifCurrent: .some(nil), actionName: s.undoAutomation)
    }

    /// Neue MIDI-CC-Kurve ohne Punkte: vor dem ersten Punkt gilt kein Wert, es wird nichts erfunden (B3).
    private func addCC(_ c: InstrumentChannelData, _ n: UInt8) {
        guard stillOwned(c), c.automationLane(.midiCC(n)) == nil else { return }
        engine.setChannelAutomation(c.id, target: .midiCC(n), lane: AutomationLane(target: .midiCC(n)),
                                    ifCurrent: .some(nil), actionName: s.undoAutomation)
        if engine.ccAutomationBlocked().contains(InstrumentRack.ccConflictKey(c.id, Int(n))) {
            engine.showTransportHint(s.ccAutomationPatternWins)
        }
    }

    private func setMode(_ c: InstrumentChannelData, _ t: AutomationTarget, _ lane: AutomationLane?, _ m: AutomationMode?) {
        guard var l = lane else { return }
        if let m { l.enabled = true; l.mode = m } else { l.enabled = false }
        engine.setChannelAutomation(c.id, target: t, lane: l, ifCurrent: lane, actionName: s.undoAutomation)
    }

    private func parameterLabel(_ c: InstrumentChannelData, _ t: AutomationTarget) -> String {
        let name = AutomationLaneMetrics.name(t, s, rack: rack)
        guard case .parameter(let ref) = t, let source = rack.parameterSource(of: ref, in: c.id) else { return name }
        let prefix = source.effectIndex.map { "FX \($0 + 1)" } ?? s.logicExportInstrument
        return prefix + " · " + name
    }

    private func header(_ c: InstrumentChannelData, _ t: AutomationTarget) -> some View {
        let lane = c.automationLane(t)
        let on = lane?.enabled ?? false
        return HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2)
                .fill(AutomationLaneMetrics.color(t))
                .frame(width: 4, height: AutomationLaneMetrics.laneHeight - 18)
            VStack(alignment: .leading, spacing: 2) {
                if !underTrack {
                    Text(c.name)
                        .font(VintageTheme.monoMedium)
                        .foregroundColor(VintageTheme.textPrimary)
                        .lineLimit(1)
                }
                Text(parameterLabel(c, t))
                    .help(t.isParameter ? s.paramProtected : AutomationLaneMetrics.name(t, s, rack: rack))
                    .font(VintageTheme.monoSmall)
                    .foregroundColor(VintageTheme.textSecondary)
                    .lineLimit(1)
                // Plug-in-Regler, die gerade nicht wirken (fehlt, eingefroren, CC-Konflikt, Grenze).
                if t.isCC, let st = rack.ccAutomationStates[c.id]?[t.key], let text = s.ccAutomationState(st) {
                    Text(text)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(.orange)
                        .lineLimit(1)
                        .help(showTooltips && st == .conflict ? s.ccAutomationPatternWins : "")
                }
                if let st = rack.paramAutomationStates[c.id]?[t.key], let text = s.automationParameterState(st) {
                    Text(text)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(.orange)
                        .lineLimit(1)
                        .help(showTooltips ? s.automationParameterStateTip : "")
                }
            }
            Spacer(minLength: 0)
            // Modus wie Logic (v1.20.241): Aus, Read, Touch, Latch, Write.
            MenuKey(menu: {
                .of([ClosureMenuItem(title: s.automationOff, checked: !on) { setMode(c, t, lane, nil) }]
                    // Plug-in-Regler zunächst nur Aus/Read (Abstimmung 19): Plug-in-Editoren melden keine Griffe.
                    + (t.isMixer ? AutomationMode.allCases : [.read]).map { m in
                        ClosureMenuItem(title: s.automationModeName(m), checked: on && lane?.mode == m) { setMode(c, t, lane, m) }
                    })
            }) {
                Text(on ? s.automationModeName(t.isMixer ? lane?.mode ?? .read : .read) : s.automationOff)
                    .font(VintageTheme.monoSmall)
                    .foregroundColor(on ? (lane?.mode == .read || !t.isMixer ? AutomationLaneMetrics.color(t) : .red) : VintageTheme.textSecondary)
                    .frame(minWidth: 40)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 3).stroke(VintageTheme.panelBorder, lineWidth: 1))
            }
            .fixedSize()
            .help(showTooltips ? s.automationModeTip : "")
            .accessibilityLabel(s.automationModeTip)
        }
        .padding(.leading, underTrack ? 24 : 10)
        .padding(.trailing, 10)
        .frame(height: AutomationLaneMetrics.laneHeight)
        .overlay(Rectangle().fill(VintageTheme.panelBorder.opacity(0.3)).frame(height: 1), alignment: .top)
        .contentShape(Rectangle())
        .contextMenu {
            Button(s.automationRemove) {
                engine.setChannelAutomation(c.id, target: t, lane: nil, ifCurrent: lane, actionName: s.undoAutomation)
            }
        }
    }
}

/// Zeitstrahl-Seite: je Kanal die Hüllkurve.
struct AutomationLanes: View {
    @ObservedObject var rack: InstrumentRack
    let pointsPerPulse: CGFloat
    var only: Set<UUID>? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Color.clear)
                .frame(height: AutomationLaneMetrics.titleHeight)
                .overlay(Rectangle().fill(VintageTheme.panelBorder.opacity(0.5)).frame(height: 1), alignment: .top)
            ForEach(AutomationRow.rows(AutomationRow.channels(rack.channels, only: only))) { row in
                if let lane = row.channel.automationLane(row.target) {
                    AutomationLaneView(channelID: row.channel.id, lane: lane, pointsPerPulse: pointsPerPulse)
                }
            }
        }
    }
}

struct AutomationLaneView: View {
    let channelID: UUID
    let lane: AutomationLane
    let pointsPerPulse: CGFloat
    @EnvironmentObject private var engine: SequencerEngine
    @AppStorage("appLanguage") private var lang: String = "en"
    private var s: Str { Str(lang) }

    /// Vorschau während einer Geste (unsortiert, Index des gezogenen Punkts bleibt fest).
    @State private var preview: [AutomationPoint]?
    @State private var dragIndex: Int?
    @State private var grab: CGSize = .zero
    /// Zuletzt berührter Punkt (Lage) für das Kontextmenü.
    @State private var selected: Double?
    @State private var lastClick: (pulse: Double, time: Date)?
    /// Stand der Kurve beim Gestenbeginn (Architektur 12/2026 C1): die Übernahme gilt nur auf ihm.
    @State private var base: AutomationLane?
    /// Geste nach einem Konflikt abgebrochen: bleibt bis mouseUp gesperrt (Codex 106-1), sonst setzte die nächste
    /// Bewegung auf der neuen Kurve neu an.
    @State private var cancelled = false

    /// Modellpunkte sind schon geordnet (`replaceAll`/`set` normalisieren); sortiert wird nur die Vorschau (C4).
    private var shownPoints: [AutomationPoint] { preview.map { $0.sorted { $0.pulse < $1.pulse } } ?? lane.points }
    private var target: AutomationTarget { lane.target }
    /// Diskrete Regler und CC als Stufen. Kontinuierliche Regler interpolieren auch im Pulsraster.
    private var stepsOnly: Bool {
        guard !target.isMixer else { return false }
        if target.isCC { return true }
        return engine.rack.paramInterpolates[channelID]?[target.key] != true
    }
    private func y(_ v: Double, _ h: CGFloat) -> CGFloat { AutomationLaneMetrics.y(v, target: target, height: h) }

    var body: some View {
        let h = AutomationLaneMetrics.laneHeight
        WideCanvas { ctx, size in
            draw(ctx, size: size)
        }
        .frame(height: h)
        .frame(maxWidth: .infinity)
        .overlay(Rectangle().fill(VintageTheme.panelBorder.opacity(0.3)).frame(height: 1), alignment: .top)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged(changed).onEnded(ended))
        .contextMenu {
            if let p = selected, let pt = lane.points.first(where: { $0.pulse == p }) {
                if !stepsOnly {
                    Button((pt.curve == .linear ? "✓ " : "") + s.automationLinear) { setCurve(p, .linear) }
                    Button((pt.curve == .hold ? "✓ " : "") + s.automationHold) { setCurve(p, .hold) }
                }
                if target.isCC {
                    Button((pt.curve == .end ? "✓ " : "") + s.automationEndHere) {
                        setCurve(p, pt.curve == .end ? .hold : .end)
                    }
                    .help(s.automationEndHereTip)
                }
                if lane.points.count > 1 || target.isCC {
                    Divider()
                    Button(s.automationDeletePoint) { delete(p) }
                }
            }
            if lane.points.count > 1 || (target.isCC && !lane.points.isEmpty) { Button(s.automationClear) {
                var l = lane
                // MIDI-CC (Codex 107-3): zurück auf die leere Kurve wie bei der Anlage — nichts erfinden.
                l.replaceAll(target.isCC ? []
                             : [.init(pulse: 0, value: lane.value(at: 0) ?? AutomationLaneMetrics.reference(target))])
                commit(l)
            } }
        }
        // Kurve während der Geste von außen geändert (Undo, Schreibdurchgang): Vorschau verwerfen.
        .onChange(of: lane) { now in
            if preview != nil, now != base {
                preview = nil; dragIndex = nil; base = nil; lastClick = nil; cancelled = true
                engine.showTransportHint(s.automationChangedMeanwhile)
            }
        }
        .opacity(lane.enabled ? 1 : 0.45)
        .accessibilityElement()
        .accessibilityLabel(AutomationLaneMetrics.name(target, s, rack: engine.rack))
        .accessibilityValue(target.isCC ? s.ccAutomationSummary(lane.points.map { ($0.pulse, $0.curve == .end ? nil : $0.value) })
                            : s.automationPoints(lane.points.count))
    }

    private func x(_ pulse: Double) -> CGFloat { CGFloat(pulse) * pointsPerPulse }

    private func draw(_ ctx: GraphicsContext, size: CGSize) {
        let pts = shownPoints
        let h = size.height
        // Bezugslinie 0 dB.
        let unity = y(AutomationLaneMetrics.reference(target), h)
        ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: unity)); $0.addLine(to: CGPoint(x: size.width, y: unity)) },
                   with: .color(VintageTheme.panelBorder.opacity(0.5)), style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
        guard let first = pts.first else { return }
        if target.isCC { drawCC(ctx, pts: pts, size: size); return }
        // Zwischenwerte im Gain-Raum (wie die Stufe), dann auf die Faderhöhe projiziert (R18-07): lineare Segmente
        // werden in Schritten von höchstens 3 pt abgetastet.
        var path = Path()
        path.move(to: CGPoint(x: 0, y: y(first.value, h)))
        for (i, p) in pts.enumerated() {
            if i > 0 {
                let a = pts[i - 1]
                if a.curve == .hold || stepsOnly {
                    path.addLine(to: CGPoint(x: x(p.pulse), y: y(a.value, h)))
                } else {
                    let x0 = x(a.pulse), x1 = x(p.pulse)
                    let steps = max(1, min(400, Int((x1 - x0) / 3)))
                    for k in 1..<steps {
                        let f = Double(k) / Double(steps)
                        path.addLine(to: CGPoint(x: x0 + (x1 - x0) * CGFloat(f),
                                                 y: y(a.value + (p.value - a.value) * f, h)))
                    }
                }
            }
            path.addLine(to: CGPoint(x: x(p.pulse), y: y(p.value, h)))
        }
        path.addLine(to: CGPoint(x: size.width, y: y(pts.last!.value, h)))
        var fill = path
        fill.addLine(to: CGPoint(x: size.width, y: h)); fill.addLine(to: CGPoint(x: 0, y: h)); fill.closeSubpath()
        ctx.fill(fill, with: .color(AutomationLaneMetrics.color(target).opacity(0.12)))
        ctx.stroke(path, with: .color(AutomationLaneMetrics.color(target)), lineWidth: 1.5)
        let r = AutomationLaneMetrics.pointRadius
        for p in pts {
            let c = CGPoint(x: x(p.pulse), y: y(p.value, h))
            let rect = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
            ctx.fill(Path(ellipseIn: rect), with: .color(p.pulse == selected ? .white : AutomationLaneMetrics.color(target)))
            ctx.stroke(Path(ellipseIn: rect), with: .color(.black.opacity(0.5)), lineWidth: 0.5)
        }
    }

    /// MIDI-CC (B3): Stufen ab dem ersten Punkt, Lücke ab jedem Endpunkt bis zum nächsten Punkt; Endpunkte hohl.
    private func drawCC(_ ctx: GraphicsContext, pts: [AutomationPoint], size: CGSize) {
        let h = size.height
        let col = AutomationLaneMetrics.color(target)
        for (i, p) in pts.enumerated() where p.curve != .end {
            let x0 = x(p.pulse), x1 = i + 1 < pts.count ? x(pts[i + 1].pulse) : size.width
            let yv = y(p.value, h)
            var seg = Path()
            seg.move(to: CGPoint(x: x0, y: yv)); seg.addLine(to: CGPoint(x: x1, y: yv))
            if i + 1 < pts.count, pts[i + 1].curve != .end { seg.addLine(to: CGPoint(x: x1, y: y(pts[i + 1].value, h))) }
            var fill = Path(CGRect(x: x0, y: yv, width: max(0, x1 - x0), height: max(0, h - yv)))
            fill.closeSubpath()
            ctx.fill(fill, with: .color(col.opacity(0.12)))
            ctx.stroke(seg, with: .color(col), lineWidth: 1.5)
        }
        let r = AutomationLaneMetrics.pointRadius
        for p in pts {
            let yv = p.curve == .end ? h - 6 : y(p.value, h)
            let rect = CGRect(x: x(p.pulse) - r, y: yv - r, width: 2 * r, height: 2 * r)
            if p.curve == .end {
                ctx.stroke(Path(ellipseIn: rect), with: .color(p.pulse == selected ? .white : col), lineWidth: 1.5)
            } else {
                ctx.fill(Path(ellipseIn: rect), with: .color(p.pulse == selected ? .white : col))
                ctx.stroke(Path(ellipseIn: rect), with: .color(.black.opacity(0.5)), lineWidth: 0.5)
            }
        }
    }

    private func pulse(at px: CGFloat, free: Bool) -> Double {
        let raw = max(0, Double(px / max(pointsPerPulse, 0.0001)))
        // MIDI-CC: frei heißt ganzer Puls (B3).
        if free { return target.isMixer ? raw : raw.rounded() }
        return (raw / AutomationLaneMetrics.gridPulses).rounded() * AutomationLaneMetrics.gridPulses
    }

    private func hit(_ loc: CGPoint, in pts: [AutomationPoint]) -> Int? {
        let h = AutomationLaneMetrics.laneHeight
        let y: (Double, CGFloat) -> CGFloat = { v, h in self.y(v, h) }
        if target.isCC {
            let r = AutomationLaneMetrics.pointRadius + 3
            let py: (AutomationPoint) -> CGFloat = { $0.curve == .end ? h - 6 : y($0.value, h) }
            return pts.indices.filter { hypot(x(pts[$0].pulse) - loc.x, py(pts[$0]) - loc.y) <= r }
                .min { hypot(x(pts[$0].pulse) - loc.x, py(pts[$0]) - loc.y) < hypot(x(pts[$1].pulse) - loc.x, py(pts[$1]) - loc.y) }
        }
        let r = AutomationLaneMetrics.pointRadius + 3
        return pts.indices.min { a, b in
            hypot(x(pts[a].pulse) - loc.x, y(pts[a].value, h) - loc.y)
                < hypot(x(pts[b].pulse) - loc.x, y(pts[b].value, h) - loc.y)
        }.flatMap { i in
            hypot(x(pts[i].pulse) - loc.x, y(pts[i].value, h) - loc.y) <= r ? i : nil
        }
    }

    private func changed(_ v: DragGesture.Value) {
        let h = AutomationLaneMetrics.laneHeight
        let free = NSEvent.modifierFlags.contains(.option)
        guard !cancelled else { return }
        if preview == nil {
            base = lane
            var pts = lane.points
            if let i = hit(v.startLocation, in: pts) {
                dragIndex = i
                grab = CGSize(width: x(pts[i].pulse) - v.startLocation.x,
                              height: y(pts[i].value, h) - v.startLocation.y)
            } else {
                // Neuer Punkt auf der Kurve unter dem Klick (Höhe der Maus).
                let p = AutomationPoint(pulse: pulse(at: v.startLocation.x, free: free),
                                        value: AutomationLaneMetrics.value(v.startLocation.y, target: target, height: h),
                                        curve: target.isCC ? .hold : .linear)
                pts.append(p)
                dragIndex = pts.count - 1
                grab = .zero
            }
            preview = pts
        }
        guard var pts = preview, let i = dragIndex, pts.indices.contains(i) else { return }
        let moved = abs(v.translation.width) > 2 || abs(v.translation.height) > 2
        guard moved || lane.points.count != pts.count else { return }
        // Rein senkrecht: Lage bleibt (kein erneutes Rastern eines frei gesetzten Punkts, R18-07).
        if abs(v.translation.width) > 2 || lane.points.count != pts.count {
            pts[i].pulse = pulse(at: v.location.x + grab.width, free: free)
        }
        let value = AutomationLaneMetrics.value(v.location.y + grab.height, target: target, height: h)
        pts[i].value = target.isParameter && engine.rack.paramInterpolates[channelID]?[target.key] == false
            ? value.rounded() : value
        preview = pts
        selected = pts[i].pulse
    }

    private func ended(_ v: DragGesture.Value) {
        let start = base
        defer { preview = nil; dragIndex = nil; base = nil; cancelled = false }
        guard let pts = preview, let i = dragIndex, pts.indices.contains(i), let start, start == lane else { return }
        let isClick = abs(v.translation.width) <= 2 && abs(v.translation.height) <= 2
        let added = pts.count != lane.points.count
        if isClick, !added {
            // Doppelklick auf einen Punkt löscht ihn.
            let p = pts[i].pulse
            if let last = lastClick, last.pulse == p, Date().timeIntervalSince(last.time) < 0.35 {
                lastClick = nil
                delete(p)
            } else {
                lastClick = (p, Date()); selected = p
            }
            return
        }
        lastClick = nil
        // Gezogener Punkt gewinnt bei gleicher Lage (zuletzt übergeben, R18-07); an der Punktgrenze keine Verdrängung.
        var ordered = pts
        let moved = ordered.remove(at: i)
        // Sprung wie in Logic: auf der Lage eines anderen Punkts mit anderem Wert entsteht eine Stufe statt Ersetzen.
        ordered = AutomationLane.placing(moved, among: ordered, target: target)
        var l = lane
        l.replaceAll(ordered)
        // An der Grenze abgeschnitten (mehr eindeutige Lagen als erlaubt): ablehnen statt still zu verdrängen.
        let distinct = Set(ordered.compactMap { AutomationLane.canonical($0, target: target)?.pulse }).count
        guard l.points.count == distinct else { engine.showTransportHint(s.automationTooManyPoints); return }
        selected = AutomationLane.canonical(moved, target: target)?.pulse
        commit(l, on: start)
    }

    /// Übernahme nur auf dem Stand, auf dem bearbeitet wurde (`on`, sonst der gezeigte).
    private func commit(_ l: AutomationLane, on start: AutomationLane? = nil) {
        let done = engine.setChannelAutomation(channelID, target: target, lane: l, ifCurrent: .some(start ?? lane),
                                               actionName: s.undoAutomation)
        // Entscheid Stephan (B3): die Pattern-CC-Spur gewinnt — beim Bearbeiten sagen, dass die Kurve stumm bleibt.
        if done, let n = target.ccNumber,
           engine.ccAutomationBlocked().contains(InstrumentRack.ccConflictKey(channelID, Int(n))) {
            engine.showTransportHint(s.ccAutomationPatternWins)
        }
    }
    private func delete(_ p: Double) {
        // Eine Hüllkurve behält mindestens einen Punkt; MIDI-CC darf leer werden (davor gilt kein Wert).
        guard lane.points.count > 1 || target.isCC else { return }
        var l = lane
        l.remove(atPulse: p)
        if selected == p { selected = nil }
        commit(l)
    }
    private func setCurve(_ p: Double, _ c: AutomationPoint.Curve) {
        guard var pt = lane.points.first(where: { $0.pulse == p }) else { return }
        pt.curve = c
        var l = lane
        l.set(pt)
        commit(l)
    }
}

// MARK: - Automation unter der Spur (Plan B2, v1.20.377)

/// Dreieck im Spurkopf des Arrangements: klappt die Automation des Kanals dieser Zeile auf. Nur bei eindeutigem Kanal.
struct AutomationDisclosure: View {
    @ObservedObject var state: WorkspaceState
    @ObservedObject var placement: AutomationPlacementState
    let row: UUID
    let tip: String
    let label: String

    var body: some View {
        if placement.owners.channel(forKey: row) != nil {
            let open = state.automationOpen.contains(row)
            Button {
                if open { state.automationOpen.remove(row) } else { state.automationOpen.insert(row) }
            } label: {
                Image(systemName: open ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(open ? AutomationLaneMetrics.color : VintageTheme.textSecondary)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tip)
            .accessibilityLabel(label)
            .accessibilityAddTraits(open ? .isSelected : [])
        }
    }
}

/// Aufgeklappte Automation einer Zeile: Kopfseite (`pointsPerPulse` nil) oder Zeitstrahlseite. Kanal aus der
/// beobachteten Zuordnung (Codex 103-1): wechselt der Ausgang, folgt der Block sofort oder verschwindet.
struct RowAutomation: View {
    @ObservedObject var state: WorkspaceState
    @ObservedObject var placement: AutomationPlacementState
    let rack: InstrumentRack
    let row: UUID
    let pointsPerPulse: CGFloat?

    var body: some View {
        if state.automationOpen.contains(row), let ch = placement.owners.channel(forKey: row) {
            if let ppp = pointsPerPulse {
                AutomationLanes(rack: rack, pointsPerPulse: ppp, only: [ch])
            } else {
                AutomationHeaders(rack: rack, only: [ch], underTrack: true, row: row)
            }
        }
    }
}

/// Block am Ende: alle Kanäle ohne eindeutige Spur (Codex 103-2: neue Kanäle erscheinen sofort).
struct RestAutomation: View {
    @ObservedObject var placement: AutomationPlacementState
    let rack: InstrumentRack
    let pointsPerPulse: CGFloat?

    var body: some View {
        if let ppp = pointsPerPulse {
            AutomationLanes(rack: rack, pointsPerPulse: ppp, only: Set(placement.owners.rest))
        } else {
            AutomationHeaders(rack: rack, only: Set(placement.owners.rest))
        }
    }
}

/// Auswahl einer MIDI-CC-Nummer für eine neue Kurve (B3): zulässige Nummern, belegte ausgeblendet.
struct CCNumberPicker: View {
    let taken: Set<UInt8>
    let s: Str
    let pick: (UInt8) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(AutomationTarget.allowedCCs.filter { !taken.contains($0) }, id: \.self) { n in
                    Button { pick(n) } label: {
                        Text(s.automationCCName(n))
                            .font(VintageTheme.monoSmall)
                            .foregroundColor(VintageTheme.textPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10).padding(.vertical, 3)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 6)
        }
        .frame(width: 220, height: 320)
    }
}
