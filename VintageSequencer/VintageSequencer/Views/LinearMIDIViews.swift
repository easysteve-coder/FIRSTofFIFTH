import SwiftUI
import AppKit

// MARK: - Lineare MIDI-Spuren im Arrangement (Etappe 5, v1.20.220)
//
// Kopf: Name, Stumm, Solo; Rechtsklick: Ausgang, neue Region, umbenennen, entfernen.
// Zeile: Regionen an ihrer Lage im Stück. Doppelklick auf leere Fläche legt eine Region (vier Takte) am Takt an;
// Ziehen am Körper verschiebt (Sechzehntelraster, ⌥ ohne), an der rechten Kante ändert es die Länge; Doppelklick
// öffnet die Piano Roll; ⌫ entfernt die gewählte Region. Während der Geste nur lokale Vorschau, beim Loslassen ein
// Schreibvorgang mit einem Undo-Schritt.

struct LinearMIDIHeaders: View {
    @ObservedObject var state: LinearMIDIState
    @ObservedObject var record: MIDIRecordState
    @ObservedObject var transport: TransportState

    @EnvironmentObject private var engine: SequencerEngine
    @AppStorage("appLanguage") private var lang: String = "en"
    @AppStorage("showTooltips") private var showTooltips: Bool = true

    var body: some View {
        let s = Str(lang)
        ForEach(state.tracks, id: \.id) { t in
            // Automation unter der Spur (Plan B2, v1.20.381): Schlüssel ist die Spur, Kanal ihr Ausgang.
            HStack(spacing: 0) {
                LinearMIDIHeaderRow(t: t, armed: record.armedTrackID == t.id, playing: transport.isPlaying)
                AutomationDisclosure(state: engine.workspaceState, placement: engine.automationPlacement, row: t.id,
                                     tip: showTooltips ? s.automationShowTip : "", label: s.automationShowTip)
                    .padding(.trailing, 6)
            }
            RowAutomation(state: engine.workspaceState, placement: engine.automationPlacement, rack: engine.rack,
                          row: t.id, pointsPerPulse: nil)
        }
    }
}

private struct LinearOutputButton: View {
    @ObservedObject var directory: ChannelDirectory
    let instrument: UUID?
    let channel: Int
    let s: Str
    let outputMenu: () -> NSMenu

    var body: some View {
        let outputName = instrument.map { id in
            directory.entries.first(where: { $0.id == id })?.name ?? s.missingOutput
        } ?? "MIDI \(channel)"
        MenuKey(menu: outputMenu) {
            HStack(spacing: 2) {
                Text(outputName).lineLimit(1).truncationMode(.tail)
                Image(systemName: "chevron.down")
            }
            .font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textAmber)
            .frame(minWidth: 42, maxWidth: 96, minHeight: 20)
        }
        .help(s.linearMIDIOutput + " · " + outputName)
        .accessibilityLabel(s.linearMIDIOutput)
        .accessibilityValue(outputName)
    }
}

/// Kopf einer linearen MIDI-Spur (v1.20.220; seit v1.20.318 auch in der Pattern-Ansicht).
struct LinearMIDIHeaderRow: View {
    let t: TrackData
    let armed: Bool
    /// Läuft der Transport: scharf heißt dann „nimmt auf“.
    let playing: Bool
    @Environment(\.arrangementTrackScale) private var trackScale
    @EnvironmentObject private var engine: SequencerEngine
    @AppStorage("appLanguage") private var lang: String = "en"
    private var s: Str { Str(lang) }

    private var phase: RecordPhase { armed ? (playing ? .recording : .armed) : .idle }

    var body: some View {
        HStack(spacing: 6) {
            // Farbe der Spur (v1.20.439): Klick öffnet die Farbfelder, wie bei der linearen Audiospur.
            Button { pickColor() } label: {
                RoundedRectangle(cornerRadius: 2)
                    .fill(LinearMIDILanes.color(t))
                    .frame(width: 6, height: ArrangementView.rowHeight(trackScale) - 10)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(s.trackColorMenu)
            .accessibilityLabel(s.trackColorMenu)
            Text(t.name)
                .font(VintageTheme.monoMedium)
                .foregroundColor(VintageTheme.textPrimary)
                .lineLimit(1)
            LinearOutputButton(directory: engine.rack.directory, instrument: t.instrumentID, channel: t.midiChannel,
                               s: s, outputMenu: outputMenu)
            RecordLamp(phase: phase, s: s)
            Spacer(minLength: 0)
            // Aufnahme vom Keyboard (Etappe 5b): nimmt auf, solange der Song läuft; das Keyboard spielt die Spur.
            // Taste wie bei den Audiospuren (v1.20.318).
            RecordKey(phase: phase, s: s) {
                if case .instrument(let ch) = t.output, engine.rack.isFrozen(ch) { engine.frozenChannelNeeded(ch) }
                engine.midiRecorder.toggle(t.id, actionName: s.undoMIDIRecording, regionName: s.midiRecordingName)
                engine.stepSelection.laneFocus.set(t.id)
            }
            .help(s.linearMIDIRecordTip)
            Button("M") { engine.toggleLinearMIDIMute(t.id) }
                .buttonStyle(VintageSmallButtonStyle(isActive: t.isMuted))
                .accessibilityLabel("Mute")
            Button("S") { engine.toggleLinearMIDISolo(t.id) }
                .buttonStyle(VintageSmallButtonStyle(isActive: t.isSolo, accent: .yellow))
                .accessibilityLabel("Solo")
        }
        .padding(.horizontal, 10)
        .frame(height: ArrangementView.rowHeight(trackScale))
        .clipped()
        .overlay(Rectangle().fill(VintageTheme.panelBorder.opacity(0.3)).frame(height: 1), alignment: .top)
        .contentShape(Rectangle())
        .contextMenu {
            // Folgemenü statt SwiftUI-`Menu` im Kontextmenü (Absturz unter macOS 12).
            Button(s.linearMIDIOutput + " …") {
                NSMenu.popUpAtMouse { outputMenu() }
            }
            Button(s.linearMIDINewRegion) {
                engine.addLinearMIDIRegion(t.id, atBar: engine.songState.startBar, actionName: s.linearMIDINewRegion)
            }
            Divider()
            Button(s.trackColorMenu + " …") { pickColor() }
            Button(s.mixerRename) { rename(t) }
            Divider()
            Button(s.linearMIDIRemoveTrack, role: .destructive) { engine.removeLinearMIDITrackUndoable(t.id, actionName: s.undoLinearMIDI) }
        }

    }

    private func outputMenu() -> NSMenu {
        let (engine, s, id, output, channel) = (engine, s, t.id, t.output, t.midiChannel)
        let ext = NSMenu.of((1...16).map { c in
            ClosureMenuItem(title: s.linearMIDIChannel(c), checked: output == .midi && channel == c) {
                engine.setLinearMIDIOutput(id, .midi, midiChannel: c, actionName: s.undoLinearMIDI)
            }
        })
        let extItem = NSMenuItem(title: s.linearMIDIExternal, action: nil, keyEquivalent: "")
        extItem.submenu = ext
        let inst = engine.rack.channels.filter { if case .instrument = $0.source { return true } else { return false } }
        return .of([extItem] + inst.map { ch in
            ClosureMenuItem(title: ch.name, checked: output == .instrument(ch.id)) {
                engine.setLinearMIDIOutput(id, .instrument(ch.id), actionName: s.undoLinearMIDI)
            }
        })
    }

    private func pickColor() { LinearMIDILanes.pickColor(t, engine: engine, s: s) }

    private func rename(_ t: TrackData) {
        let alert = NSAlert()
        alert.messageText = s.undoRename
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = t.name
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: s.cancel)
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        engine.renameLinearMIDITrack(t.id, field.stringValue, actionName: s.undoRename)
    }
}

struct LinearMIDILanes: View {
    @ObservedObject var state: LinearMIDIState
    let layout: ArrangementLayout
    let pointsPerPulse: CGFloat
    @Environment(\.arrangementTrackScale) private var trackScale
    @EnvironmentObject private var engine: SequencerEngine
    @AppStorage("appLanguage") private var lang: String = "en"
    @AppStorage("showTooltips") private var showTooltips: Bool = true
    private var s: Str { Str(lang) }
    /// Auswahl, gemeinsam mit Audio und dem Menü „Region“ (v1.20.447).
    @ObservedObject var selection: RegionSelectionState
    /// Spur, über der gerade eine Datei schwebt (v1.20.319).
    @State private var dropTarget: UUID?

    static let color = Color(red: 0.45, green: 0.6, blue: 1.0)
    /// Farbe einer linearen MIDI-Spur (wählbar seit v1.20.439).
    static func color(_ t: TrackData) -> Color { VintageTheme.color(for: t) }
    /// Farbfelder für die Spur, nur solange sie im Projekt ist (Codex 156): eine gelöschte Spur lebt für Undo weiter, eine
    /// Farbwahl darauf schriebe einen unsichtbaren Undo-Schritt.
    static func pickColor(_ t: TrackData, engine: SequencerEngine, s: Str) {
        TrackColorPalette.shared.open(for: t, undoManager: engine.undoManager, s: s,
                                      isLive: { [weak engine, weak t] in
                                          guard let engine, let t else { return false }
                                          return engine.linearMIDI.tracks.contains { $0 === t }
                                      })
    }

    var body: some View {
        ForEach(state.tracks, id: \.id) { t in
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .help(showTooltips ? s.linearMIDIEmptyTip : "")
                    .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                        // Doppelklick (macOS 12: ohne SpatialTapGesture) an der Stelle des Zeigers.
                        guard (NSApp.currentEvent?.clickCount ?? 0) >= 2, abs(v.translation.width) < 3 else { return }
                        newRegion(t, x: v.location.x)
                    })
                ForEach(t.lane.regions) { r in
                    LinearMIDIRegionView(track: t, region: r, pointsPerPulse: pointsPerPulse,
                                         selected: selection.contains(r.id),
                                         groupShift: selection.groupShift(r.id, track: t.id),
                                         inGroupDrag: selection.inGroupDrag(r.id, track: t.id), onSelect: { click in
                                             if click { selection.click(r.id, track: t.id, kind: .midi, extend: RegionSelectionState.extendKey) }
                                             else { selection.ensure(r.id, track: t.id, kind: .midi) }
                                         })
                }
            }
            .frame(maxWidth: .infinity, minHeight: ArrangementView.rowHeight(trackScale),
                   maxHeight: ArrangementView.rowHeight(trackScale),
                   alignment: .topLeading)
            .overlay(Rectangle().fill(VintageTheme.panelBorder.opacity(0.3)).frame(height: 1), alignment: .top)
            .modifier(DropHighlight(active: dropTarget == t.id))
            .onDrop(of: FileDrop.types, isTargeted: FileDrop.targeted($dropTarget, t.id)) { providers, loc in
                let pulse = Double(loc.x / max(0.0001, pointsPerPulse))
                let document = engine.rack.linear.document           // Projekt beim Loslassen (R74-09)
                return FileDrop.load(providers) { engine.dropFiles($0, onMIDITrack: t.id, atPulse: pulse, document: document) }
            }
            .focusable()
            .onDeleteCommand {
                guard selection.track == t.id else { return }
                engine.removeSelectedRegions()
            }
            RowAutomation(state: engine.workspaceState, placement: engine.automationPlacement, rack: engine.rack,
                          row: t.id, pointsPerPulse: pointsPerPulse)
        }
    }

    /// Neue Region am Takt unter dem Zeiger, vier Takte der Taktart dort.
    private func newRegion(_ t: TrackData, x: CGFloat) {
        let pulse = Double(x / max(0.0001, pointsPerPulse))
        let bar = engine.arrangementModel.map { TimelineGeometry(model: $0, ppp: pointsPerPulse).bar(at: x) }
            ?? layout.bar(atPulse: pulse)
        if let id = engine.addLinearMIDIRegion(t.id, atBar: bar, actionName: s.linearMIDINewRegion) {
            selection.set([id], track: t.id, kind: .midi)
        }
    }
}

struct LinearMIDIRegionView: View {
    let track: TrackData
    let region: MIDIRegion
    let pointsPerPulse: CGFloat
    let selected: Bool
    /// Verschiebung (Pulse) während eines Gruppenzugs einer anderen gewählten Region (v1.20.450).
    var groupShift: Double = 0
    /// Gruppenzug läuft: die eigene Verschiebungsvorschau ruht (Codex 164-4).
    var inGroupDrag = false
    /// `true` = Klick, `false` = Gestenende (behält eine Mehrfachauswahl).
    let onSelect: (Bool) -> Void
    @Environment(\.arrangementTrackScale) private var trackScale
    @EnvironmentObject private var engine: SequencerEngine
    @AppStorage("appLanguage") private var lang: String = "en"
    @AppStorage("showTooltips") private var showTooltips: Bool = true
    private var s: Str { Str(lang) }

    enum Part { case body, right }
    struct Drag { var part: Part; var dx: CGFloat }
    @GestureState private var drag: Drag?
    /// Schreibautorität für die ganze Geste (R11c-08, wie MIDI-Spuren R28-04).
    final class GestureOwner {}
    @State private var owner = GestureOwner()

    /// Raster: eine Sechzehntel in Ticks.
    static let grid = MIDITime.ticksPerSixteenth
    /// Mindestbreite für den Griff am rechten Rand (6 pt Griff, Rest Körper zum Verschieben).
    static let minWidthForHandle: CGFloat = 14

    private var ppt: CGFloat { pointsPerPulse / CGFloat(MIDITime.ticksPerPulse) }   // Punkte je Tick

    /// Lage und Länge nach der Geste (Ticks).
    static func edited(_ r: MIDIRegion, part: Part, dTicks: Int, snap: Bool, grid snapGrid: RegionSnap = .sixteenth,
                       model: ArrangementModel? = nil) -> (start: Int, length: Int) {
        let tpp = Double(MIDITime.ticksPerPulse)
        func snapped(_ v: Int) -> Int {
            snap ? Int((snapGrid.snap(Double(v) / tpp, model: model) * tpp).rounded()) : v
        }
        switch part {
        case .body:  return (max(0, snapped(r.start + dTicks)), r.length)
        case .right: return (r.start, max(grid, snapped(r.start + r.length + dTicks) - r.start))
        }
    }

    var body: some View {
        let d = inGroupDrag ? nil : drag.map { Self.edited(region, part: $0.part, dTicks: Int(($0.dx / ppt).rounded()),
                                       snap: !NSEvent.modifierFlags.contains(.option), grid: RegionSnap.current,
                                       model: engine.arrangementModel) }
        let start = (d?.start ?? region.start) + Int((groupShift * Double(MIDITime.ticksPerPulse)).rounded())
        let length = d?.length ?? region.length
        // Breite aus den echten Zeitgrenzen (Codex 156): bei kleinem Zoom keine Überdeckung der Nachbarn; den Griff zum
        // Kürzen gibt es wie bei den Pattern-Clips nur mit genug Platz für Körper und Griff.
        let w = max(0, CGFloat(length) * ppt)
        let takeItems = TakeCommandItems(engine: engine, target: RegionTarget(track: track.id, id: region.id, kind: .midi),
                                         region: region, s: s)
        // Entscheidung nach der Breite vor der Geste; der benutzte Griff bleibt bis zum Loslassen (Codex 157).
        let hasHandle = CGFloat(region.length) * ppt >= Self.minWidthForHandle || drag?.part == .right
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 3)
                .fill(LinearMIDILanes.color(track).opacity(region.isMuted ? 0.15 : 0.35))
            RoundedRectangle(cornerRadius: 3)
                .stroke(selected ? Color.white : LinearMIDILanes.color(track), lineWidth: selected ? 1.5 : 1)
            notes(width: w)
            Text(s.takeTitle(region.name, w < 36 ? region.takes : nil))
                .padding(.trailing, region.takes == nil ? 0 : w >= 140 ? 110 : w >= 36 ? 34 : 0)
                .font(VintageTheme.monoSmall)
                .foregroundColor(VintageTheme.textPrimary)
                .lineLimit(1)
                .padding(.horizontal, 3)
                .allowsHitTesting(false)
            if hasHandle {
                Rectangle().fill(Color.clear).frame(width: 6).contentShape(Rectangle())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                    .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                    .gesture(dragGesture(.right))
            }
        }
        .frame(width: w, height: ArrangementView.rowHeight(trackScale) - 6)
        .clipped()
        .overlay(alignment: .leading) { ArrangementView.thinMark(width: w, color: LinearMIDILanes.color(track)) }
        .contentShape(Rectangle())
        .onChange(of: drag == nil) { ended in
            guard ended else { return }
            if engine.regionSelection.groupDrag?.dragger == region.id { engine.regionSelection.groupDrag = nil }
            DispatchQueue.main.async { track.lane.releaseRegions(owner) }
        }
        .onTapGesture(count: 2) { PianoRollWindow.shared.open(track: track, regionID: region.id, engine: engine) }
        .onTapGesture { onSelect(true) }
        .gesture(dragGesture(.body))
        // Rechtsklick (v1.20.231): Region als Zyklus ins Arrangement, Entfernen.
        .contextMenu {
            takeItems
            // Im Arrangement wie Logic „Cycle auf Region“ (v1.20.480), ganze Takte um die Region.
            if let a = engine.arrangementModel {
                Button(s.cycleToRegion) {
                    let tpp = Double(MIDITime.ticksPerPulse)
                    let start = a.barContaining(Double(region.start) / tpp)
                    let end = max(start + 1, a.barCovering(Double(region.end) / tpp))
                    _ = engine.applyArrangementEdit(.setCycle(SongCycle(startBar: start, endBar: end, enabled: true)),
                                                    expectedRevision: engine.arrangementRevision,
                                                    document: engine.documentEpoch, actionName: s.cycleToRegion)
                }
            } else {
                Button(s.regionToCycle) {
                    engine.regionToCycle(track: track.id, region: region.id, actionName: s.undoRegionToCycle)
                }
                .help(showTooltips ? s.regionToCycleTip : "")
            }
            Divider()
            RegionCommandItems(engine: engine, selection: engine.regionSelection, s: s,
                               target: RegionTarget(track: track.id, id: region.id, kind: .midi))
            Divider()
            Button(s.linearRemoveRegion, role: .destructive) {
                engine.removeLinearMIDIRegion(track.id, region: region.id, actionName: s.undoRemoveRegion)
            }
        }
        .overlay(alignment: .topTrailing) { if w >= 140 { takeItems.badge } else if w >= 36 { takeItems.compactBadge } }
        .offset(x: CGFloat(start) * ppt, y: 3)
        .help(showTooltips ? s.linearMIDIRegionTip : "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(s.takeTitle(region.name, region.takes))
    }

    /// Verschiebung der gezogenen Region in Ticks (wie die Vorschau, mit Raster).
    private func groupDeltaTicks(_ dx: CGFloat) -> Int {
        let raw = Self.edited(region, part: .body, dTicks: Int((dx / ppt).rounded()), snap: !NSEvent.modifierFlags.contains(.option),
                              grid: RegionSnap.current, model: engine.arrangementModel).start - region.start
        let tpp = Double(MIDITime.ticksPerPulse)
        return Int((engine.clampedGroupMove(Double(raw) / tpp) * tpp).rounded())
    }

    private func dragGesture(_ part: Part) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .updating($drag) { v, st, _ in st = Drag(part: part, dx: v.translation.width) }
            .onChanged { v in
                // Mehrfachauswahl: die übrigen gewählten Regionen ziehen mit (v1.20.450).
                let sel = engine.regionSelection
                if part == .body, sel.movesGroup(region.id, track: track.id) {
                    let p = Double(groupDeltaTicks(v.translation.width)) / Double(MIDITime.ticksPerPulse)
                    if sel.groupDrag?.pulses != p { sel.groupDrag = RegionGroupDrag(track: track.id, dragger: region.id, pulses: p) }
                }
                if !track.lane.regionsFree(for: owner) { return }
                if track.lane.regionsOwner == nil, !track.lane.claimRegions(owner) { engine.showTransportHint(s.midiTrackRecording) }
            }
            .onEnded { v in
                let sel = engine.regionSelection
                let group = part == .body && sel.movesGroup(region.id, track: track.id)
                if sel.groupDrag?.dragger == region.id { sel.groupDrag = nil }
                if group {
                    track.lane.releaseRegions(owner)
                    engine.moveSelectedRegions(byPulses: Double(groupDeltaTicks(v.translation.width)) / Double(MIDITime.ticksPerPulse))
                    return
                }
                onSelect(false)
                defer { track.lane.releaseRegions(owner) }
                guard track.lane.claimRegions(owner) else { engine.showTransportHint(s.midiTrackRecording); return }
                let e = Self.edited(region, part: part, dTicks: Int((v.translation.width / ppt).rounded()),
                                    snap: !NSEvent.modifierFlags.contains(.option), grid: RegionSnap.current,
                                    model: engine.arrangementModel)
                engine.editLinearMIDIRegion(track.id, region: region.id,
                                            start: e.start == region.start ? nil : e.start,
                                            length: e.length == region.length ? nil : e.length,
                                            actionName: s.undoRegionEdit, owner: owner)
            }
    }

    /// Noten als Striche (Tonhöhe auf die Höhe der Region verteilt).
    private func notes(width: CGFloat) -> some View {
        WideCanvas { ctx, size in
            let visible = region.notes.filter { $0.start < region.length }
            guard let lo = visible.map(\.pitch).min(), let hi = visible.map(\.pitch).max() else { return }
            let span = CGFloat(max(12, hi - lo + 1))
            let h = size.height - 12
            for n in visible {
                let x = CGFloat(n.start) * ppt
                let len = max(1, CGFloat(min(n.length, region.length - n.start)) * ppt)
                let y = 10 + h - CGFloat(n.pitch - lo + 1) / span * h
                ctx.fill(Path(CGRect(x: x, y: y, width: len, height: 2)), with: .color(.white.opacity(0.8)))
            }
        }
        .frame(width: width, height: ArrangementView.rowHeight(trackScale) - 6)
        .allowsHitTesting(false)
    }
}
