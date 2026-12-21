import SwiftUI
import AppKit
import Combine

// MARK: - Arrangement als Zeitachse (Z2a-5a, Codex 118 §.404)
//
// Kleinste bedienbare Oberfläche des Arrangement-Modells. Von oben nach unten: Lineal mit Cycle, Startpunkt und
// Editierposition, Marker, Tempo, Taktart, lineare Spuren, Trenner, **eine** Pattern-Spur mit Clips, darunter die
// Kanalautomation. Ein horizontaler Ausschnitt mit gemeinsamer Pulskoordinate. Takte für Benutzer ab 1.
//
// Gesten (Codex 135-3): Dokument, Revision und Ausgangslage werden einmal je Geste erfasst; Escape oder ein Standwechsel
// bricht sie bis zum Loslassen ab; nur eine gültige Sitzung schreibt — beim Loslassen über `applyArrangementEdit` mit
// der erfassten Revision. Die Gestenzustände leben in Teilansichten, damit eine Mausbewegung nicht die ganze Zeitachse
// samt Wiedergabelayout neu aufbaut (Codex 135-11). Bis zur Umschaltung (§.405) erscheint die Ansicht nur bei einem
// Dokument mit Arrangement.

/// Geometrie über die Taktartkarte des Modells: Takt ↔ x.
struct TimelineGeometry {
    let model: ArrangementModel
    let ppp: CGFloat

    func x(_ bar: Int) -> CGFloat { CGFloat(model.pulse(ofBar: max(0, bar)) ?? 0) * ppp }
    private func pulse(_ x: CGFloat) -> Double { Double(max(0, x) / max(ppp, 0.0001)) }
    /// Takt, der `x` enthält (Grenze gehört nach rechts). Der Rückweg über Pulse kann bei gebrochenem Zoom um ein
    /// Rundungsbit danebenliegen; entschieden wird an den vorwärts berechneten x-Grenzen (Codex 136 zu 135-1).
    func bar(at x: CGFloat) -> Int {
        var b = model.barContaining(pulse(x))
        if b > 0, self.x(b) > x { b -= 1 }
        if model.pulse(ofBar: b + 1) != nil, self.x(b + 1) <= x { b += 1 }
        return b
    }
    /// Nächste Taktgrenze zu `x`: die beiden x-Grenzen des enthaltenden Takts (Codex 135-1).
    func nearestBar(_ x: CGFloat) -> Int {
        let b = bar(at: x)
        guard model.pulse(ofBar: b + 1) != nil else { return b }
        return x - self.x(b) <= self.x(b + 1) - x ? b : b + 1
    }
}

/// Breitenwechsel und Escape brechen Gesten direkt an den betroffenen Blättern ab.
/// Ein zweites State-Update für die gesamte Zeitachse würde alle Regionen erneut bauen.
struct TimelineCancellation: Equatable {
    let escape: Int
    let ppp: CGFloat
}

/// Erfasster Stand einer Geste.
struct TimelineSession: Equatable { let revision: Int; let document: Int }

struct ArrangementTimelineView: View {
    @ObservedObject var songState: SongState
    @EnvironmentObject private var engine: SequencerEngine
    @AppStorage("appLanguage") private var lang: String = "en"
    @AppStorage("showTooltips") private var showTooltips: Bool = true
    @AppStorage("timelineHeaderWidth") private var headerWidth = Double(VintageTheme.trackHeaderWidth)
    @AppStorage("arrangementBarWidth") private var barWidth: Double = 48
    /// Spurhöhe der Arrangement-Spuren (v1.20.440).
    @AppStorage("arrangementTrackScale") private var trackScale: Double = 1
    /// Step-Spuren als Zeilen mit Alias-Clips (v1.20.443).
    @AppStorage("arrangementShowStepRows") private var showStepRows: Bool = true
    /// Raster der Regionen (v1.20.450).
    @AppStorage(RegionSnap.key) private var regionSnap: Int = RegionSnap.sixteenth.rawValue
    @StateObject private var stepRows = StepRowsModel()

    /// Auswahl über Modellkennungen bzw. Takt (Punkte), nie über Intervallnummern.
    enum Selection: Equatable { case clip(UUID), marker(UUID), tempo(bar: Int), meter(bar: Int) }
    @State private var selection: Selection? = nil
    /// Tastaturziel der Zeitachse (Pfeile, Entf; Codex 140).
    @FocusState private var keyFocus: Bool
    /// Editierposition im sichtbaren Raster (Codex 135-4): getrennt von der begrenzten Transportposition.
    @State private var editBar = 0
    /// Escape zählt hoch; Teilansichten brechen ihre laufende Geste ab.
    @State private var cancelToken = 0
    /// Kachelzug als Referenz (vom Eltern-Body nicht beobachtet, nur von der Pattern-Spur; Codex 136 zu 135-11).
    @State private var laneBox = ArrangementView.FrameBox()
    /// Entwürfe der Textfelder, gebunden an Ziel und Stand (Codex 135-7).
    @State private var tempoText = ""
    @State private var markerText = ""
    private var barPreview: ZoomPreview { engine.workspaceState.barPreview }
    /// Jedes „Einpassen“ fährt den Anfang an (Codex 156).
    @State private var fitRequest = 0
    static let startAnchor = "arrangementStart"

    private var s: Str { Str(lang) }
    private func tip(_ t: String) -> String { showTooltips ? t : "" }
    private var model: ArrangementModel { songState.arrangement ?? ArrangementModel() }
    private var geo: TimelineGeometry { TimelineGeometry(model: model, ppp: CGFloat(barWidth) / CGFloat(Song.pulsesPerBar)) }
    private var session: TimelineSession {
        TimelineSession(revision: engine.arrangementRevision, document: engine.documentEpoch)
    }

    static let rulerHeight = ArrangementView.rulerHeight
    static let pointLaneHeight: CGFloat = 18
    static let patternLaneHeight: CGFloat = 40
    static func patternLaneHeight(_ scale: CGFloat) -> CGFloat { (patternLaneHeight * scale).rounded() }
    static let dividerHeight: CGFloat = 6
    static let markerColor = Color(red: 0.55, green: 0.8, blue: 1.0)

    /// Breite: Inhalt (auch linear), letzte Punkte, Cycle (auch aus) und einige leere Takte, mindestens 64 Takte
    /// (Codex 135-8). Verlängert die Spieldauer nicht.
    private func totalWidth() -> CGFloat {
        let tempoBar = model.tempi.last.map { model.barCovering(Double($0.pulse)) } ?? 0
        // Nur darstellbare Enden zählen; der Zusatzrand fällt weg, wo er die Karte verlässt (Codex 136 zu 135-8).
        // Endliches Projektende samt linearer Spuren über die geschriebene Karte, unabhängig von Fokus, EXT und
        // Aufnahmereserve (wie der Export, Codex 146); die Wiedergabefassung bleibt dem Abspielpunkt.
        let projectEnd = engine.arrangementExportEnd(model).map { model.barCovering($0) } ?? 0
        let ends = [model.clipsEndBar, projectEnd, model.markers.map(\.bar).max() ?? 0,
                    model.meters.map(\.bar).max() ?? 0, tempoBar, model.cycle?.endBar ?? 0, editBar + 1, 64]
        let endBar = ends.filter { model.pulse(ofBar: $0) != nil }.max() ?? 64
        let p = model.pulse(ofBar: endBar + 8) ?? model.pulse(ofBar: endBar) ?? 0
        return CGFloat(p) * geo.ppp + 48
    }

    // MARK: Befehle

    @discardableResult
    private func apply(_ op: ArrangementEdit, _ session: TimelineSession? = nil) -> Bool {
        let at = session ?? self.session
        return engine.applyArrangementEdit(op, expectedRevision: at.revision, document: at.document,
                                           actionName: s.undoSong) == .applied
    }

    private func meterAt(_ bar: Int) -> TimeSignature {
        model.meters.last { $0.bar <= bar }?.meter ?? model.meters.first?.meter ?? .common
    }
    private func tempoAt(_ pulse: Int) -> Double { model.tempi.last { $0.pulse <= pulse }?.bpm ?? engine.projectBPM }

    /// Länge eines neuen Clips (v1.20.480): ein Durchlauf des längsten Inhalts im Pattern, in ganzen Takten (1…64).
    private func patternBars(_ p: Int) -> Int {
        guard engine.patterns.indices.contains(p) else { return 1 }
        let pat = engine.patterns[p]
        let meter = pat.timeSignature
        let ppb = Double(max(1, meter.pulsesPerBar))
        let longest = pat.tracks.compactMap { t -> Double? in
            if t.isAudioLoop, let ch = t.instrumentID, let s = engine.rack.channel(ch)?.audioLoop {
                return s.meter.map { Double($0.pulses) } ?? Double(s.bars) * ppb
            }
            return ArrangementLayout.cyclePulses(t, meter: meter)
        }.max() ?? ppb
        return min(64, max(1, Int((longest / ppb - 1e-6).rounded(.up))))
    }

    private func addClip() {
        let c = ArrangementClip(startBar: editBar, bars: patternBars(engine.editedPatternIndex), pattern: engine.editedPatternIndex)
        if apply(.insertClip(c)), let n = model.clips.first(where: { $0.startBar == editBar }) { selection = .clip(n.id) }
    }
    private func addMarker() {
        let m = ArrangementMarker(bar: editBar, name: s.timelineMarkerName(model.markers.count + 1))
        if apply(.setMarker(m)) { selection = .marker(m.id) }
    }
    private func addTempo() {
        guard let p = model.pulse(ofBar: editBar) else { return }
        guard !model.tempi.contains(where: { $0.pulse == p }) else { selection = .tempo(bar: editBar); return }
        if apply(.setTempi(model.tempi + [TempoPoint(pulse: p, bpm: tempoAt(p))])) { selection = .tempo(bar: editBar) }
    }
    private func addMeter() {
        var pts = model.meters.isEmpty ? [MeterPoint(bar: 0, meter: .common)] : model.meters
        guard !pts.contains(where: { $0.bar == editBar }) else { selection = .meter(bar: editBar); return }
        pts.append(MeterPoint(bar: editBar, meter: meterAt(editBar)))
        if apply(.setMeters(pts)) { selection = .meter(bar: editBar) }
    }
    /// Auswahl erst bei Erfolg leeren (Codex 135-6).
    private func deleteSelection() {
        let ok: Bool
        switch selection {
        case .clip(let id)?: ok = apply(.deleteClip(id))
        case .marker(let id)?: ok = apply(.deleteMarker(id))
        case .tempo(let bar)?:
            let p = model.pulse(ofBar: bar)
            ok = apply(.setTempi(model.tempi.filter { $0.pulse != p }))       // letzter Punkt weg: kartenlos
        case .meter(let bar)?:
            guard bar > 0 else { return }                                       // Ausgangspunkt bleibt, Wert änderbar
            ok = apply(.setMeters(model.meters.filter { $0.bar != bar }))
        case nil: return
        }
        if ok { selection = nil }
    }

    /// Pfeiltasten (Codex 118 §.404, Tastaturzugang): Clip bzw. Marker um einen Takt; ⌥ ändert die Clip-Länge.
    private func nudgeSelection(_ dir: MoveCommandDirection) {
        let d: Int
        switch dir {
        case .left: d = -1
        case .right: d = 1
        case .up: stepSelection(-1); return
        case .down: stepSelection(1); return
        @unknown default: return
        }
        switch selection {
        case .clip(let id)?:
            guard let c = model.clips.first(where: { $0.id == id }) else { return }
            if NSEvent.modifierFlags.contains(.option) { if c.bars + d >= 1 { apply(.resizeClip(id, bars: c.bars + d)) } }
            else if c.startBar + d >= 0 { apply(.moveClip(id, toBar: c.startBar + d)) }
        case .marker(let id)?:
            guard var m = model.markers.first(where: { $0.id == id }), m.bar + d >= 0 else { return }
            m.bar += d; apply(.setMarker(m))
        default:
            editBar = max(0, editBar + d); engine.locateSong(bar: editBar)
        }
    }

    /// Alle wählbaren Elemente in Lage-Reihenfolge (Takt, dann Marker, Tempo, Taktart, Clip).
    private var orderedElements: [(bar: Int, sel: Selection)] {
        var out: [(bar: Int, kind: Int, sel: Selection)] = []
        for m in model.markers { out.append((m.bar, 0, .marker(m.id))) }
        for t in model.tempi { let b = model.bar(atBarStartPulse: t.pulse) ?? 0; out.append((b, 1, .tempo(bar: b))) }
        for m in (model.meters.isEmpty ? [MeterPoint(bar: 0, meter: .common)] : model.meters) {
            out.append((m.bar, 2, .meter(bar: m.bar)))
        }
        for c in model.clips { out.append((c.startBar, 3, .clip(c.id))) }
        return out.enumerated().sorted { ($0.element.bar, $0.element.kind, $0.offset) < ($1.element.bar, $1.element.kind, $1.offset) }
            .map { ($0.element.bar, $0.element.sel) }
    }

    /// ↑/↓ wählt das vorige/nächste Element; ohne Auswahl das erste ab der Position (Tastaturzugang, Codex 140).
    private func stepSelection(_ d: Int) {
        let all = orderedElements
        guard !all.isEmpty else { return }
        if let cur = selection, let i = all.firstIndex(where: { $0.sel == cur }) {
            let j = i + d
            guard all.indices.contains(j) else { return }
            selection = all[j].sel
        } else {
            let i = all.firstIndex { $0.bar >= editBar } ?? (all.count - 1)
            selection = all[d > 0 ? i : max(0, i - 1)].sel
        }
        if case .marker(let id)? = selection, let m = model.markers.first(where: { $0.id == id }) { editBar = m.bar }
    }

    /// Auswahl gegen das Modell prüfen (nach Undo, Laden, fremden Änderungen; Codex 135-6).
    private func validateSelection() {
        switch selection {
        case .clip(let id)?: if !model.clips.contains(where: { $0.id == id }) { selection = nil }
        case .marker(let id)?: if !model.markers.contains(where: { $0.id == id }) { selection = nil }
        case .tempo(let bar)?:
            let p = model.pulse(ofBar: bar)
            if !model.tempi.contains(where: { $0.pulse == p }) { selection = nil }
        case .meter(let bar)?: if bar != 0 && !model.meters.contains(where: { $0.bar == bar }) { selection = nil }
        case nil: break
        }
    }

    /// Entwürfe aus dem aktuellen Modell (Codex 135-7).
    private func syncDrafts() {
        switch selection {
        case .marker(let id)?: markerText = model.markers.first { $0.id == id }?.name ?? ""
        case .tempo(let bar)?:
            let p = model.pulse(ofBar: bar)
            tempoText = model.tempi.first { $0.pulse == p }.map { Self.bpmDraft($0.bpm) } ?? ""
        default: break
        }
    }

    private func openPattern(_ p: Int) {
        if engine.song.enabled { engine.showPattern(p) } else { engine.switchPattern(p) }
        if engine.workspaceState.layout == .arrangement { engine.workspaceState.layout = .split }
        engine.workspaceState.focus(.editor)
    }

    static func bpmText(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.2f", v) }
    /// Entwurf im Feld: verlustfrei rücklesbar (Codex 136 zu 135-7); die Spur zeigt kurz `bpmText`.
    static func bpmDraft(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(v) }

    // MARK: Aufbau

    var body: some View {
        let _ = LayoutDiag.mark() ? Self._printChanges() : ()
        let playback = engine.playbackLayout()
        let geo = self.geo
        let width = totalWidth()
        let session = self.session
        // Eingeklappt ruht die Vorschau (Codex 159-4); beim Aufklappen liest sie neu.
        let _ = showStepRows ? stepRows.bind(engine) : (stepRows.isBound ? stepRows.unbind() : ())
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                ScrollView(.vertical, showsIndicators: true) {
                    HStack(alignment: .top, spacing: 0) {
                        // Links ausgerichtet und beschnitten (18.12.2026): ein zu breiter Kopf darf die Spalte nie mittig
                        // verschieben und links abschneiden.
                        headerColumn
                            .frame(width: SplitGrip.clamp(headerWidth, VintageTheme.trackHeaderWidth...420), alignment: .leading)
                            .clipped()
                        SplitGrip(value: $headerWidth, limits: VintageTheme.trackHeaderWidth...420,
                                  standard: VintageTheme.trackHeaderWidth, label: s.headerDivider,
                                  vertical: true, leading: true, workspace: engine.workspaceState)
                            .background(FrameReporter { engine.workspaceState.headerGripFrame = $0 })
                        ScrollViewReader { hProxy in
                        ScrollView(.horizontal, showsIndicators: true) {
                            VStack(alignment: .leading, spacing: 0) {
                                TimelineRuler(geo: geo, startBar: songState.startBar, editBar: editBar, cycle: model.cycle,
                                              session: session, cancelToken: cancelToken, s: s, tip: tip,
                                              onLocate: { bar in editBar = bar; engine.locateSong(bar: bar) },
                                              onCycle: { c, at in apply(.setCycle(c), at) })
                                TimelineMarkerLane(geo: geo, markers: model.markers, selection: $selection,
                                                   session: session, cancelToken: cancelToken, s: s,
                                                   onMove: { m, at in apply(.setMarker(m), at) })
                                tempoLane(geo)
                                meterLane(geo)
                                LinearLanes(rows: engine.rack.linear.rows, transport: engine.transportState,
                                            pointsPerPulse: geo.ppp, startPulse: model.pulse(ofBar: songState.startBar) ?? 0,
                                            layout: playback, song: engine.playSong, selection: engine.regionSelection)
                                LinearMIDILanes(state: engine.linearMIDI, layout: playback, pointsPerPulse: geo.ppp,
                                                selection: engine.regionSelection)
                                Rectangle().fill(VintageTheme.panelBorder.opacity(0.8)).frame(height: Self.dividerHeight)
                                TimelinePatternLane(geo: geo, clips: model.clips, names: engine.patterns.map(\.name),
                                                    selection: $selection, session: session,
                                                    cancelToken: cancelToken, s: s, tip: tip,
                                                    onEdit: { op, at in apply(op, at) }, onOpen: openPattern,
                                                    onMenu: { bar in patternLaneMenu(bar: bar) },
                                                    onClipMenu: { c in clipMenu(c) },
                                                    onInvalid: { engine.showTransportHint(s.arrangementInvalid) })
                                    .background(FrameReporter { [box = laneBox] in box.frame = $0 })
                                if showStepRows {
                                    StepRowLanes(model: stepRows, geo: geo, clips: model.clips, selection: $selection,
                                                 cancelToken: cancelToken, s: s, tip: tip, onOpen: openPattern)
                                }
                                RestAutomation(placement: engine.automationPlacement, rack: engine.rack, pointsPerPulse: geo.ppp)
                                NewTrackDropZone(pointsPerPulse: geo.ppp)
                                if model.clips.isEmpty { hint(s.timelineEmptyHint) }
                            }
                            .frame(width: width, alignment: .leading)
                            .background(alignment: .topLeading) {
                                ArrangementPlayheadHost(hostSync: engine.rack.hostSync, engine: engine, layout: playback,
                                                        pointsPerPulse: geo.ppp, cycle: playback.cyclePulses(model.cycle))
                                    .allowsHitTesting(false)
                            }
                            // Anfang des Stücks als Ziel für „Einpassen“ (Codex 156).
                            .overlay(alignment: .topLeading) {
                                Color.clear.frame(width: 1, height: 1).id(Self.startAnchor).allowsHitTesting(false)
                            }
                            .modifier(ZoomTransform(preview: barPreview, box: laneBox))
                        }
                        .coordinateSpace(name: TimelineRuler.space)
                        .background(FrameReporter { [box = laneBox] in box.horizontal = $0 })
                        // Zwei-Finger-Zoom am Trackpad (v1.20.439), ausgehend von der Breite beim Gestenbeginn.
                        .modifier(TimelinePinch(barWidth: $barWidth, preview: barPreview))
                        // Nach dem Layout der neuen Breite, auch wenn die Breite gleich blieb.
                        .onChange(of: fitRequest) { _ in
                            DispatchQueue.main.async { hProxy.scrollTo(Self.startAnchor, anchor: .topLeading) }
                        }
                        }
                    }
                    .modifier(ZoomTransform(preview: engine.workspaceState.heightPreview, box: laneBox, vertical: true))
                    .background(VintageTheme.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(VintageTheme.amber.opacity(0.55), lineWidth: 1))
                    .padding(.vertical, 12)
                    .padding(.trailing, 12)
                    .padding(.leading, 4)
                }
                .background(FrameReporter { [box = laneBox] in box.vertical = $0 })
                .environment(\.arrangementTrackScale, CGFloat(trackScale))
            }
            inspector
        }
        .background(VintageTheme.background)
        .frame(minHeight: 150)
        .onAppear { editBar = songState.startBar }
        .onChange(of: songState.arrangementRevision) { _ in validateSelection(); syncDrafts() }
        .onChange(of: selection) { _ in syncDrafts() }
        .focusable()
        .focused($keyFocus)
        .onDeleteCommand { deleteSelection() }
        .onMoveCommand { dir in nudgeSelection(dir) }
        .onChange(of: selection) { s in if s != nil { keyFocus = true } }
        .onExitCommand { cancelToken &+= 1; selection = nil }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(VintageTheme.monoSmall)
            .foregroundColor(VintageTheme.textSecondary)
            .padding(.horizontal, 8).padding(.vertical, 10)
            .frame(maxWidth: 520, alignment: .leading)
    }

    // MARK: Kacheln

    /// Rechtsklick in die Patterns-Zeile (v1.20.472, ersetzt die Kachelspalte): neues Pattern, Pattern einsetzen oder zeigen.
    /// Rechtsklick auf einen Pattern-Clip (v1.20.480): dieselben Befehle wie die Leiste, dazu Umbenennen und Pattern wählen.
    private func clipMenu(_ c: ArrangementClip) {
        selection = .clip(c.id)
        NSMenu.popUpAtMouse {
            .of([
                ClosureMenuItem(title: s.timelineOpenPattern, checked: false) { openPattern(c.pattern) },
                ClosureMenuItem(title: s.patternRename, checked: false) { renamePattern(c.pattern) },
                ClosureMenuItem(title: s.timelineDuplicate, checked: false) { apply(.copyClip(c.id, toBar: c.endBar)) },
                {
                    let m = NSMenuItem(title: s.timelinePattern, action: nil, keyEquivalent: "")
                    m.submenu = .of(Pattern.slotNames.indices.map { i in
                        ClosureMenuItem(title: patternTitle(i), checked: c.pattern == i) { apply(.setPattern(c.id, pattern: i)) }
                    })
                    return m
                }(),
                .separator(),
                ClosureMenuItem(title: s.timelineDelete, checked: false) { apply(.deleteClip(c.id)) },
            ])
        }
    }

    private func patternTitle(_ i: Int) -> String {
        let n = engine.patterns.indices.contains(i) ? engine.patterns[i].name : ""
        return n.isEmpty || n == Pattern.slotNames[i] ? Pattern.slotNames[i] : "\(Pattern.slotNames[i]) · \(n)"
    }

    private func renamePattern(_ p: Int) {
        guard engine.patterns.indices.contains(p) else { return }
        let alert = NSAlert()
        alert.messageText = s.patternRenameTitle(Pattern.slotNames[p])
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = engine.patterns[p].name
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: s.cancel)
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        engine.renamePatternUndoable(p, to: field.stringValue, actionName: s.patternRename)
    }

    private func patternInsertItems(bar: Int) -> [NSMenuItem] {
        guard model.pulse(ofBar: bar + 1) != nil else { return [] }
        let all = Pattern.slotNames.indices
        let used = all.filter { i in engine.patternIsUsed(i) || model.clips.contains { $0.pattern == i } }
        func name(_ i: Int) -> String {
            let n = engine.patterns.indices.contains(i) ? engine.patterns[i].name : ""
            return n.isEmpty || n == Pattern.slotNames[i] ? Pattern.slotNames[i] : "\(Pattern.slotNames[i]) · \(n)"
        }
        func insert(_ p: Int, open: Bool) {
            let c = ArrangementClip(startBar: bar, bars: patternBars(p), pattern: p)
            guard apply(.insertClip(c)) else { return }
            if let n = model.clips.first(where: { $0.startBar == bar }) { selection = .clip(n.id) }
            if open { openPattern(p) }
        }
        func sub(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
            let m = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            m.submenu = .of(items.isEmpty ? [.note(s.patternNone)] : items)
            return m
        }
        let free = all.first { !used.contains($0) }
        return [
            ClosureMenuItem(title: s.patternNewHere, checked: false) { if let free { insert(free, open: true) } }
                .with(image: "plus.square", enabled: free != nil),
            sub(s.patternInsertHere, used.map { i in ClosureMenuItem(title: name(i), checked: false) { insert(i, open: false) } }),
            .separator(),
            sub(s.patternShow, used.map { i in
                ClosureMenuItem(title: name(i), checked: i == engine.editedPatternIndex) { openPattern(i) }
            }),
        ]
    }

    private func patternLaneMenu(bar: Int) {
        let items = patternInsertItems(bar: bar)
        guard !items.isEmpty else { return }
        NSMenu.popUpAtMouse { .of(items) }
    }

    /// Plus an der Pattern-Zeile (v1.20.483): gezeigtes, neues oder vorhandenes Pattern an der Bearbeitungsposition.
    private func addClipMenu() -> NSMenu {
        let shown = ClosureMenuItem(title: s.patternInsertShown(patternTitle(engine.editedPatternIndex)), checked: false) { addClip() }
        return .of([shown] + patternInsertItems(bar: editBar))
    }

    // MARK: Kopfspalte

    private var headerColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(s.arrangementBars).font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textSecondary)
                Spacer(minLength: 0)
                // Gesamtwiederholung (Ende des Stücks springt an den Anfang) getrennt vom Cycle.
                Button { apply(.setLoopsWholePiece(!model.loopsWholePiece)) } label: {
                    Image(systemName: "repeat").font(.system(size: 10, weight: .semibold)).frame(width: 14, height: 12)
                }
                .buttonStyle(VintageSmallButtonStyle(isActive: model.loopsWholePiece,
                                                     accent: Color(red: 0.3, green: 0.8, blue: 1.0)))
                .help(tip(model.loopsWholePiece ? s.songLoopTip : s.songEndTip))
                .accessibilityLabel(s.timelineLoopWhole)
                .accessibilityAddTraits(model.loopsWholePiece ? .isSelected : [])
                Button { toggleCycle() } label: {
                    Image(systemName: "arrow.2.squarepath").font(.system(size: 10, weight: .semibold)).frame(width: 14, height: 12)
                }
                .buttonStyle(VintageSmallButtonStyle(isActive: model.cycle?.enabled == true, accent: ArrangementView.cycleColor))
                .help(tip(model.cycle?.enabled == true ? s.arrangementCycleOnTip : s.arrangementCycleOffTip))
                .accessibilityLabel(s.arrangementCycle)
                .accessibilityAddTraits(model.cycle?.enabled == true ? .isSelected : [])
                zoomButton("minus.magnifyingglass", s.arrangementZoomOut) { setBarWidth(barWidth / 1.5) }
                zoomButton("plus.magnifyingglass", s.arrangementZoomIn) { setBarWidth(barWidth * 1.5) }
            }
            .padding(.horizontal, 10)
            .frame(height: Self.rulerHeight)
            laneHeader(s.timelineMarkers, add: addMarker, addTip: s.timelineAddMarker)
            laneHeader(s.timelineTempo, add: addTempo, addTip: s.timelineAddTempo)
            laneHeader(s.timelineMeter, add: addMeter, addTip: s.timelineAddMeter)
            LinearHeaders(rows: engine.rack.linear.rows, transport: engine.transportState)
            LinearMIDIHeaders(state: engine.linearMIDI, record: engine.midiRecorder.state, transport: engine.transportState)
            Rectangle().fill(VintageTheme.panelBorder.opacity(0.8)).frame(height: Self.dividerHeight)
            HStack(spacing: 6) {
                Button { showStepRows.toggle() } label: {
                    Image(systemName: showStepRows ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .bold)).foregroundColor(VintageTheme.textSecondary)
                        .frame(width: 20, height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tip(showStepRows ? s.arrangementHideStepRows : s.arrangementShowStepRows))
                .accessibilityLabel(showStepRows ? s.arrangementHideStepRows : s.arrangementShowStepRows)
                Text(s.timelinePatterns).font(VintageTheme.monoBold).foregroundColor(VintageTheme.textAmber)
                Spacer(minLength: 0)
                MenuKey(menu: {
                    .of([
                        ClosureMenuItem(title: s.addLinearAudioTrack, checked: false) {
                            engine.addLinearAudioTrackUndoable(actionName: s.undoAddTrack)
                        }.with(image: "waveform", enabled: engine.rack.canAddChannel),
                        InstrumentChoiceMenu.addTrack(engine, s, linear: true),
                    ])
                }) {
                    Image(systemName: "plus.circle").font(.system(size: 11)).foregroundColor(VintageTheme.textSecondary)
                        .frame(width: 20, height: 20)
                }
                .fixedSize()
                .help(tip(s.arrangementAddTrackTip))
                .accessibilityLabel(s.arrangementAddTrackTip)
                MenuKey(menu: { addClipMenu() }) {
                    Image(systemName: "plus").font(.system(size: 9, weight: .bold)).foregroundColor(VintageTheme.textSecondary)
                        .frame(width: 16, height: 14).contentShape(Rectangle())
                }
                .fixedSize()
                .help(tip(s.timelineAddClip))
                .accessibilityLabel(s.timelineAddClip)
            }
            .padding(.horizontal, 10)
            .frame(height: Self.patternLaneHeight(CGFloat(trackScale)))
            if showStepRows { StepRowHeaders(model: stepRows, s: s) }
            RestAutomation(placement: engine.automationPlacement, rack: engine.rack, pointsPerPulse: nil)
        }
    }

    private func laneHeader(_ title: String, add: @escaping () -> Void, addTip: String) -> some View {
        HStack(spacing: 4) {
            Text(title).font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textSecondary).lineLimit(1)
            Spacer(minLength: 0)
            addButton(addTip, action: add)
        }
        .padding(.horizontal, 10)
        .frame(height: Self.pointLaneHeight)
        .overlay(Rectangle().fill(VintageTheme.panelBorder.opacity(0.3)).frame(height: 1), alignment: .top)
    }

    private func addButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "plus").font(.system(size: 9, weight: .bold)).foregroundColor(VintageTheme.textSecondary)
                .frame(width: 16, height: 14).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tip(label))
        .accessibilityLabel(label)
    }

    private func zoomButton(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundColor(VintageTheme.textSecondary)
                .frame(width: 20, height: Self.rulerHeight)
        }
        .buttonStyle(.fullArea)
        .help(tip(label))
        .accessibilityLabel(label)
    }

    /// Schalter behält ausgeschaltete Grenzen; ohne Bereich vier Takte ab der Editierposition.
    private func toggleCycle() {
        if var c = model.cycle { c.enabled.toggle(); apply(.setCycle(c)) }
        else { apply(.setCycle(SongCycle(startBar: editBar, endBar: editBar + 4, enabled: true))) }
    }

    // MARK: Tempo und Taktart

    private func tempoLane(_ geo: TimelineGeometry) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(model.tempi, id: \.pulse) { t in
                let bar = model.bar(atBarStartPulse: t.pulse) ?? 0
                let selected = selection == .tempo(bar: bar)
                PointLabel(text: "♩" + Self.bpmText(t.bpm), color: VintageTheme.amberBright, selected: selected)
                    .offset(x: CGFloat(t.pulse) * geo.ppp)
                    .onTapGesture { selection = .tempo(bar: bar) }
                    .accessibilityElement()
                    .accessibilityLabel(s.timelineTempoA11y(Self.bpmText(t.bpm), bar + 1))
                    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { selection = .tempo(bar: bar) }
            }
        }
        .frame(height: Self.pointLaneHeight)
        .background(VintageTheme.panelDark.opacity(0.35))
    }

    private func meterLane(_ geo: TimelineGeometry) -> some View {
        let points = model.meters.isEmpty ? [MeterPoint(bar: 0, meter: .common)] : model.meters
        return ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(points, id: \.bar) { m in
                let selected = selection == .meter(bar: m.bar)
                PointLabel(text: m.meter.displayLabel, color: VintageTheme.textPrimary, selected: selected)
                    .offset(x: geo.x(m.bar))
                    .onTapGesture { selection = .meter(bar: m.bar) }
                    .accessibilityElement()
                    .accessibilityLabel(s.timelineMeterA11y(m.meter.displayLabel, m.bar + 1))
                    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { selection = .meter(bar: m.bar) }
            }
        }
        .frame(height: Self.pointLaneHeight)
        .background(VintageTheme.panelDark.opacity(0.5))
    }

    // MARK: Inspector

    @ViewBuilder
    private var inspector: some View {
        HStack(spacing: 10) {
            switch selection {
            case .clip(let id)?:
                if let c = model.clips.first(where: { $0.id == id }) { clipInspector(c) } else { positionInspector }
            case .marker(let id)?:
                if let m = model.markers.first(where: { $0.id == id }) { markerInspector(m) } else { positionInspector }
            case .tempo(let bar)?:
                if let p = model.pulse(ofBar: bar), let t = model.tempi.first(where: { $0.pulse == p }) {
                    tempoInspector(t, bar: bar)
                } else { positionInspector }
            case .meter(let bar)?:
                meterInspector(bar: bar)
            case nil:
                positionInspector
            }
            Spacer(minLength: 0)
            zoomControls
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(VintageTheme.panelDark)
    }

    // MARK: Zoom (v1.20.439)

    /// Setzt die Taktbreite innerhalb der Grenzen.
    private func setBarWidth(_ w: Double) {
        let r = ArrangementView.barWidthRange
        barWidth = min(r.upperBound, max(r.lowerBound, w))
    }

    /// Schieber wie die Step-Breite, logarithmisch (gleicher Weg je Verdopplung), dazu „ganzes Stück einpassen“.
    private var zoomControls: some View {
        let r = ArrangementView.barWidthRange, h = ArrangementView.trackScaleRange
        return HStack(spacing: 4) {
            Picker(s.regionSnapLabel, selection: $regionSnap) {
                ForEach(RegionSnap.allCases, id: \.rawValue) { v in Text(s.regionSnapName(v)).tag(v.rawValue) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .controlSize(.mini)
            .frame(width: 92)
            .help(tip(s.regionSnapTip))
            .accessibilityLabel(s.regionSnapLabel)
            .padding(.trailing, 6)
            Button { fitWholePiece() } label: {
                Image(systemName: "arrow.left.and.right.square").font(.system(size: 11))
                    .foregroundColor(VintageTheme.textSecondary).frame(width: 18, height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tip(s.arrangementZoomFit))
            .accessibilityLabel(s.arrangementZoomFit)
            Image(systemName: "arrow.left.and.right").font(.system(size: 9)).foregroundColor(VintageTheme.textDim)
            ZoomSlider(value: Binding(get: { log2(barWidth) }, set: { setBarWidth(exp2($0)) }),
                       range: log2(r.lowerBound)...log2(r.upperBound), label: s.arrangementZoom,
                       preview: barPreview)
                .controlSize(.mini)
                .tint(VintageTheme.textDim)
                .frame(width: 90)
                .accessibilityLabel(s.arrangementZoom)
                .help(tip(s.arrangementZoom))
            // Spurhöhe (v1.20.440), wie der senkrechte Zoom in Logic.
            Image(systemName: "arrow.up.and.down").font(.system(size: 9)).foregroundColor(VintageTheme.textDim)
                .padding(.leading, 6)
            ZoomSlider(value: Binding(get: { log2(trackScale) }, set: { setTrackScale(exp2($0)) }),
                       range: log2(h.lowerBound)...log2(h.upperBound), label: s.arrangementTrackHeight,
                       preview: engine.workspaceState.heightPreview)
                .controlSize(.mini)
                .tint(VintageTheme.textDim)
                .frame(width: 60)
                .accessibilityLabel(s.arrangementTrackHeight)
                .help(tip(s.arrangementTrackHeight))
        }
    }

    private func setTrackScale(_ v: Double) {
        let r = ArrangementView.trackScaleRange
        trackScale = min(r.upperBound, max(r.lowerBound, v))
    }

    /// Ganzes Stück (Inhalt bis zum Projektende, ohne den Zusatzrand) in die sichtbare Breite.
    private func fitWholePiece() {
        let visible = laneBox.horizontal.width
        guard visible > 40 else { return }
        let projectEnd = engine.arrangementExportEnd(model).map { model.barCovering($0) } ?? 0
        let endBar = max(1, [model.clipsEndBar, projectEnd, model.markers.map(\.bar).max() ?? 0, model.cycle?.endBar ?? 0]
            .filter { model.pulse(ofBar: $0) != nil }.max() ?? 1)
        guard let pulses = model.pulse(ofBar: endBar + 1) ?? model.pulse(ofBar: endBar), pulses > 0 else { return }
        setBarWidth(Double(visible - 60) * Double(Song.pulsesPerBar) / Double(pulses))
        fitRequest &+= 1
    }

    private func field(_ title: String) -> some View {
        Text(title).font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textSecondary)
    }

    private func barStepper(_ title: String, value: Int, range: ClosedRange<Int>, set: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 3) {
            field(title)
            Text("\(value)").font(VintageTheme.monoMedium).foregroundColor(VintageTheme.textPrimary).frame(minWidth: 24)
            Stepper("", value: Binding(get: { value }, set: { set(min(range.upperBound, max(range.lowerBound, $0))) }),
                    in: range).labelsHidden()
                .accessibilityLabel(title)
                .accessibilityValue("\(value)")
        }
    }

    /// Ohne Auswahl nur der Hinweis (v1.20.472, Stephan: „unübersichtlich und doppelt“): Position, Wiedergabestart und
    /// Cycle stehen schon in der Positionsanzeige und im Lineal (dort auch per VoiceOver einstellbar).
    private var positionInspector: some View {
        Text(s.timelineInspectorHint).font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textDim).lineLimit(1)
    }

    private func clipInspector(_ c: ArrangementClip) -> some View {
        HStack(spacing: 10) {
            barStepper(s.timelineStart, value: c.startBar + 1, range: 1...100_000) { apply(.moveClip(c.id, toBar: $0 - 1)) }
            barStepper(s.timelineLength, value: c.bars, range: 1...100_000) { apply(.resizeClip(c.id, bars: $0)) }
            field(s.timelinePattern)
            MenuKey(menu: {
                .of(Pattern.slotNames.indices.map { i in
                    ClosureMenuItem(title: Pattern.slotNames[i], checked: c.pattern == i) { apply(.setPattern(c.id, pattern: i)) }
                })
            }) { Text(ArrangementView.letter(c.pattern)).font(VintageTheme.monoBold).foregroundColor(VintageTheme.textAmber) }
                .fixedSize()
                .accessibilityLabel(s.timelinePattern)
            field(s.timelinePhase)
            MenuKey(menu: {
                .of([ClosureMenuItem(title: s.timelinePhaseLikePiece, checked: c.phase == nil) { apply(.setPhase(c.id, phase: nil)) }]
                    + ClipPhase.allCases.map { p in
                        ClosureMenuItem(title: s.clipPhaseName(p), checked: c.phase == p) { apply(.setPhase(c.id, phase: p)) }
                    })
            }) {
                Text(c.phase.map(s.clipPhaseName) ?? s.timelinePhaseLikePiece)
                    .font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textPrimary).lineLimit(1)
            }
            .fixedSize()
            .accessibilityLabel(s.timelinePhase)
            Button(s.timelineDuplicate) { apply(.copyClip(c.id, toBar: c.endBar)) }
                .buttonStyle(VintageSmallButtonStyle(isActive: false))
            Button(s.timelineDelete) { deleteSelection() }
                .buttonStyle(VintageSmallButtonStyle(isActive: false))
            Button(s.timelineOpenPattern) { openPattern(c.pattern) }
                .buttonStyle(VintageSmallButtonStyle(isActive: false))
        }
    }

    private func markerInspector(_ m: ArrangementMarker) -> some View {
        HStack(spacing: 10) {
            field(s.timelineName)
            TextField("", text: $markerText, onCommit: {
                var n = m; n.name = markerText.trimmingCharacters(in: .whitespacesAndNewlines)
                if n.name.isEmpty || n.name == m.name || !apply(.setMarker(n)) { syncDrafts() }
            })
            .textFieldStyle(.roundedBorder).frame(width: 160)
            .accessibilityLabel(s.timelineName)
            barStepper(s.timelineBar, value: m.bar + 1, range: 1...100_000) { b in
                var n = m; n.bar = b - 1; apply(.setMarker(n))
            }
            Button(s.timelineDelete) { deleteSelection() }.buttonStyle(VintageSmallButtonStyle(isActive: false))
        }
    }

    private func tempoInspector(_ t: TempoPoint, bar: Int) -> some View {
        HStack(spacing: 10) {
            field("BPM")
            TextField("", text: $tempoText, onCommit: {
                let v = Double(tempoText.replacingOccurrences(of: ",", with: "."))
                // Ungültig oder begrenzt: aus dem Modell neu zeigen, nicht die Eingabe stehen lassen.
                guard let v, let b = SongScene.validBPM(v), b == v, b != t.bpm,
                      apply(.setTempi(model.tempi.map { $0.pulse == t.pulse ? TempoPoint(pulse: t.pulse, bpm: b) : $0 }))
                else { syncDrafts(); return }
            })
            .textFieldStyle(.roundedBorder).frame(width: 64)
            .accessibilityLabel("BPM")
            barStepper(s.timelineBar, value: bar + 1, range: 1...100_000) { b in
                guard let p = model.pulse(ofBar: b - 1), !model.tempi.contains(where: { $0.pulse == p }) else { return }
                if apply(.setTempi(model.tempi.map { $0.pulse == t.pulse ? TempoPoint(pulse: p, bpm: t.bpm) : $0 })) {
                    selection = .tempo(bar: b - 1)
                }
            }
            Button(s.timelineDelete) { deleteSelection() }.buttonStyle(VintageSmallButtonStyle(isActive: false))
        }
    }

    /// Taktart: von der bestehenden ausgehen, gültige Gruppierung erhalten (Codex 135-5).
    private func meterInspector(bar: Int) -> some View {
        let current = meterAt(bar)
        func set(_ m: TimeSignature) {
            var pts = model.meters.isEmpty ? [MeterPoint(bar: 0, meter: .common)] : model.meters
            if let i = pts.firstIndex(where: { $0.bar == bar }) { pts[i].meter = m } else { pts.append(MeterPoint(bar: bar, meter: m)) }
            apply(.setMeters(pts))
        }
        func with(numerator n: Int? = nil, denominator d: Int? = nil, grouping g: [Int]?? = nil) -> TimeSignature {
            var m = current
            if let n { m.numerator = n }
            if let d { m.denominator = d }
            if let g { m.grouping = g }
            if let gr = m.grouping, !TimeSignature.isValidGrouping(gr, numerator: m.numerator) { m.grouping = nil }
            return m
        }
        return HStack(spacing: 10) {
            barStepper(s.timelineNumerator, value: current.numerator, range: TimeSignature.numeratorRange) {
                set(with(numerator: $0))
            }
            field(s.timelineDenominator)
            MenuKey(menu: {
                .of(TimeSignature.denominators.map { d in
                    ClosureMenuItem(title: "\(d)", checked: current.denominator == d) { set(with(denominator: d)) }
                })
            }) { Text("\(current.denominator)").font(VintageTheme.monoMedium).foregroundColor(VintageTheme.textPrimary) }
                .fixedSize()
                .accessibilityLabel(s.timelineDenominator)
            field(s.timelineGrouping)
            MenuKey(menu: {
                .of([ClosureMenuItem(title: "–", checked: current.grouping == nil) { set(with(grouping: .some(nil))) }]
                    + TimeSignature.groupingChoices(numerator: current.numerator).map { g in
                        ClosureMenuItem(title: TimeSignature.groupingText(g), checked: current.grouping == g) {
                            set(with(grouping: .some(g)))
                        }
                    })
            }) {
                Text(current.grouping.map(TimeSignature.groupingText) ?? "–")
                    .font(VintageTheme.monoMedium).foregroundColor(VintageTheme.textPrimary)
            }
            .fixedSize()
            .accessibilityLabel(s.timelineGrouping)
            if bar > 0 {
                barStepper(s.timelineBar, value: bar + 1, range: 2...100_000) { b in
                    guard !model.meters.contains(where: { $0.bar == b - 1 }) else { return }
                    let pts = model.meters.map { $0.bar == bar ? MeterPoint(bar: b - 1, meter: $0.meter) : $0 }
                    if apply(.setMeters(pts)) { selection = .meter(bar: b - 1) }
                }
                Button(s.timelineDelete) { deleteSelection() }.buttonStyle(VintageSmallButtonStyle(isActive: false))
            }
        }
    }
}

// MARK: - Punktbeschriftung

struct PointLabel: View {
    let text: String
    let color: Color
    let selected: Bool
    var body: some View {
        HStack(spacing: 2) {
            Rectangle().fill(color).frame(width: 2, height: ArrangementTimelineView.pointLaneHeight)
            Text(text).font(VintageTheme.monoSmall).foregroundColor(color).lineLimit(1).fixedSize()
        }
        .padding(.trailing, 4)
        .background(selected ? color.opacity(0.25) : Color.clear)
        .contentShape(Rectangle())
    }
}

// MARK: - Lineal

/// Lineal mit eigener Geste (Codex 135-11): Taktnummern ab 1, Cycle, Startpunkt (Dreieck), Editierposition (Strich).
/// Klick positioniert, Ziehen setzt einen halboffenen Cycle-Bereich.
struct TimelineRuler: View {
    let geo: TimelineGeometry
    let startBar: Int
    let editBar: Int
    let cycle: SongCycle?
    let session: TimelineSession
    let cancelToken: Int
    let s: Str
    let tip: (String) -> String
    let onLocate: (Int) -> Void
    let onCycle: (SongCycle, TimelineSession) -> Void

    static let space = "timelineScroll"
    /// Neu aufziehen, verschieben oder einen Rand ziehen (v1.20.483, wie Logic: obere Hälfte gehört dem Cycle).
    enum Mode: Equatable { case create, move, start, end }
    struct Drag: Equatable { let from: Int; var to: Int; let session: TimelineSession; var mode: Mode = .create }
    @State private var drag: Drag? = nil
    /// Maustaste unten (ab dem ersten Ereignis, auch vor der Zugschwelle).
    @State private var pressed = false
    /// Abgebrochen bis zum Loslassen dieser Mausfolge (Escape, Standwechsel; Codex 136 zu 135-3).
    @State private var cancelled = false

    private func cancel() { if pressed { drag = nil; cancelled = true } }

    /// Höhe der Cycle-Zone oben im Lineal.
    static let cycleZone: CGFloat = 11
    /// Griffbreite an den Rändern des Cycles.
    static let edgeGrip: CGFloat = 6

    /// Was ein Zug ab `x` in der Cycle-Zone tut: Ränder, Mitte oder neu.
    private func hitMode(_ x: CGFloat) -> Mode {
        guard let c = cycle, c.endBar > c.startBar else { return .create }
        let x0 = geo.x(c.startBar), x1 = geo.x(c.endBar)
        let grip = min(Self.edgeGrip, max(2, (x1 - x0) / 3))
        if abs(x - x0) <= grip { return .start }
        if abs(x - x1) <= grip { return .end }
        if x > x0, x < x1 { return .move }
        return .create
    }

    /// Bereich während des Zugs (halboffen, ganze Takte); nil = ungültig.
    private func preview(_ d: Drag) -> (Int, Int, Bool)? {
        switch d.mode {
        case .create:
            return (min(d.from, d.to), max(d.from, d.to) + 1, true)
        case .move:
            guard let c = cycle else { return nil }
            let len = c.endBar - c.startBar
            let a = max(0, c.startBar + d.to - d.from)
            return (a, a + len, true)
        case .start:
            guard let c = cycle else { return nil }
            let a = min(max(0, d.to), c.endBar - 1)
            return (a, c.endBar, true)
        case .end:
            guard let c = cycle else { return nil }
            let b = max(d.to + 1, c.startBar + 1)
            return (c.startBar, b, true)
        }
    }

    var body: some View {
        let _ = LayoutDiag.mark() ? Self._printChanges() : ()
        let model = geo.model, ppp = geo.ppp, shown = drag
        // Statische Skala getrennt: eine Cycle-Vorschau zeichnet nur die bewegliche Ebene neu (Codex 136 zu 135-11).
        GeometryReader { g in
            // Skala nur in einem Fenster um den sichtbaren Ausschnitt, in Schritten von `RulerScale.step` verschoben:
            // Aufwand je Zeichnung unabhängig von der Länge des Stücks.
            let off = max(0, -g.frame(in: .named(TimelineRuler.space)).minX)
            let from = max(0, (off / RulerScale.step).rounded(.down) * RulerScale.step - RulerScale.step)
            RulerScale(model: model, ppp: ppp, from: from).equatable()
                .frame(width: max(0, min(RulerScale.window, g.size.width - from)), height: g.size.height)
                .offset(x: from)
        }
        .overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                let range: (Int, Int, Bool)? = shown.flatMap { preview($0) } ?? cycle.map { ($0.startBar, $0.endBar, $0.enabled) }
                if let (a, b, on) = range, let pa = model.pulse(ofBar: a), let pb = model.pulse(ofBar: b) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(on ? ArrangementView.cycleColor.opacity(0.85) : VintageTheme.textDim.opacity(0.5))
                        .frame(width: max(2, CGFloat(pb - pa) * ppp), height: Self.cycleZone - 2)
                        .offset(x: CGFloat(pa) * ppp, y: 1)
                }
                Rectangle().fill(VintageTheme.amberBright.opacity(0.6))
                    .frame(width: 1, height: ArrangementTimelineView.rulerHeight - 8)
                    .offset(x: (CGFloat(model.pulse(ofBar: editBar) ?? 0) * ppp).rounded(), y: 8)
                StartTriangle().fill(VintageTheme.amberBright)
                    .frame(width: 10, height: 7)
                    .offset(x: (CGFloat(model.pulse(ofBar: startBar) ?? 0) * ppp).rounded() - 5,
                            y: ArrangementTimelineView.rulerHeight - 7)
            }
            .allowsHitTesting(false)
        }
        .frame(height: ArrangementTimelineView.rulerHeight)
        .background(VintageTheme.panelDark)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { v in
                pressed = true
                if drag == nil, !cancelled, abs(v.translation.width) >= 4 {
                    let mode = v.startLocation.y < Self.cycleZone ? hitMode(v.startLocation.x) : .create
                    drag = Drag(from: geo.bar(at: v.startLocation.x), to: geo.bar(at: v.location.x), session: session, mode: mode)
                }
                if drag != nil { drag?.to = geo.bar(at: v.location.x) }
            }
            .onEnded { v in
                let d = drag
                drag = nil
                defer { cancelled = false; pressed = false }
                guard !cancelled else { return }
                if var d {
                    d.to = geo.bar(at: v.location.x)
                    if let (a, b, _) = preview(d) { onCycle(SongCycle(startBar: a, endBar: b, enabled: true), d.session) }
                } else if abs(v.translation.width) < 4 {
                    // Obere Hälfte: Klick schaltet einen vorhandenen Cycle ein/aus (Logic). Untere: Position.
                    if v.startLocation.y < Self.cycleZone, var c = cycle {
                        c.enabled.toggle()
                        onCycle(c, session)
                    } else {
                        onLocate(geo.bar(at: v.startLocation.x))
                    }
                }
            })
        .onChange(of: TimelineCancellation(escape: cancelToken, ppp: geo.ppp)) { _ in cancel() }
        .onChange(of: session) { _ in cancel() }
        .help(tip(s.arrangementRulerTip))
        .accessibilityElement()
        .accessibilityLabel(s.timelinePosition)
        .accessibilityValue(s.timelineRulerValue(editBar + 1, startBar + 1, cycle.map { ($0.startBar + 1, $0.endBar, $0.enabled) }))
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: onLocate(editBar + 1)
            case .decrement: onLocate(max(0, editBar - 1))
            @unknown default: break
            }
        }
    }

}

/// Taktstriche und -nummern; ändert sich nur mit Karte und Zoom.
struct RulerScale: View, Equatable {
    let model: ArrangementModel
    let ppp: CGFloat
    /// Linker Rand des gezeichneten Fensters in Inhaltskoordinaten.
    let from: CGFloat
    static let step: CGFloat = 1024
    static let window: CGFloat = 8192

    var body: some View {
        Canvas { ctx, size in Self.drawBars(ctx, size: size, model: model, ppp: ppp, from: from) }
    }

    /// Takte abschnittsweise über die Karte, ab dem ersten Takt im Fenster (Sprung je Abschnitt, Codex 137 zu 135-11).
    /// Striche und Nummern in festen Abständen je Abschnitt, damit sie beim Verschieben des Fensters stehen bleiben.
    struct Mark: Equatable { let bar: Int; let x: CGFloat; let label: Bool }

    static func drawBars(_ ctx: GraphicsContext, size: CGSize, model: ArrangementModel, ppp: CGFloat, from: CGFloat) {
        for m in marks(model: model, ppp: ppp, from: from, width: size.width) {
            let lx = (m.x - from).rounded() + 0.5
            var line = Path()
            line.move(to: CGPoint(x: lx, y: size.height - 6)); line.addLine(to: CGPoint(x: lx, y: size.height))
            ctx.stroke(line, with: .color(VintageTheme.textDim), lineWidth: 1)
            if m.label {
                ctx.draw(Text("\(m.bar + 1)").font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textSecondary),
                         at: CGPoint(x: lx + 3, y: 2), anchor: .topLeading)
            }
        }
    }

    /// Striche im Fenster [from, from+width): abschnittsweise über die Karte, Sprung zum ersten Takt im Fenster
    /// (Codex 137 zu 135-11). Feste Abstände je Abschnitt, damit Striche beim Verschieben des Fensters stehen bleiben.
    static func marks(model: ArrangementModel, ppp: CGFloat, from: CGFloat, width: CGFloat) -> [Mark] {
        let points = model.meters.isEmpty ? [MeterPoint(bar: 0, meter: .common)] : model.meters
        let to = from + width
        var out: [Mark] = []
        var segPulse = 0.0
        // Letzte Nummer davor, über Abschnitte hinweg (fensterunabhängig aus dem Modell; Codex 138-3).
        var lastLabel = -CGFloat.infinity
        for (i, m) in points.enumerated() {
            let ppb = Double(max(1, m.meter.pulsesPerBar))
            let barW = CGFloat(ppb) * ppp
            let nextBar = i + 1 < points.count ? points[i + 1].bar : Int.max
            let segEndPulse = nextBar == Int.max ? Double.infinity : segPulse + Double(nextBar - m.bar) * ppb
            let segX = CGFloat(segPulse) * ppp
            let tickEvery = barW >= 3 ? 1 : Int((3 / max(barW, 0.0001)).rounded(.up))
            var labelEvery = max(tickEvery, Int((28 / max(barW, 0.0001)).rounded(.up)))
            labelEvery += (tickEvery - labelEvery % tickEvery) % tickEvery         // Nummern nur an Strichen
            let startLabeled = segX - lastLabel >= 28
            defer {
                segPulse = segEndPulse
                if nextBar != Int.max {
                    let kLast = ((nextBar - m.bar - 1) / labelEvery) * labelEvery
                    if kLast > 0 || startLabeled { lastLabel = segX + CGFloat(kLast) * barW }
                }
            }
            guard CGFloat(segEndPulse) * ppp > from else { continue }
            if segX >= to { return out }
            var k = max(0, Int(((from - segX) / barW).rounded(.down)))
            k -= k % tickEvery
            while m.bar + k < nextBar {
                let x = segX + CGFloat(k) * barW
                if x >= to { return out }
                if x >= from { out.append(Mark(bar: m.bar + k, x: x, label: k % labelEvery == 0 && (k > 0 || startLabeled))) }
                k += tickEvery
            }
        }
        return out
    }
}

// MARK: - Marker

struct TimelineMarkerLane: View {
    let geo: TimelineGeometry
    let markers: [ArrangementMarker]
    @Binding var selection: ArrangementTimelineView.Selection?
    let session: TimelineSession
    let cancelToken: Int
    let s: Str
    let onMove: (ArrangementMarker, TimelineSession) -> Void

    struct Drag: Equatable { let id: UUID; var dx: CGFloat; let session: TimelineSession }
    @State private var drag: Drag? = nil
    @State private var cancelled = false

    /// Gleichzeitige Marker gemeinsam zugänglich (Codex 135-9): ein Klick wählt reihum den nächsten am selben Takt.
    private func tap(_ m: ArrangementMarker) {
        let same = markers.filter { $0.bar == m.bar }
        if case .marker(let id)? = selection, let i = same.firstIndex(where: { $0.id == id }) {
            selection = .marker(same[(i + 1) % same.count].id)
        } else {
            selection = .marker(m.id)
        }
    }

    var body: some View {
        let _ = LayoutDiag.mark() ? Self._printChanges() : ()
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(markers) { m in
                let dx = drag?.id == m.id ? drag?.dx ?? 0 : 0
                let shownBar = dx == 0 ? m.bar : geo.nearestBar(geo.x(m.bar) + dx)
                let selected = selection == .marker(m.id)
                PointLabel(text: m.name, color: ArrangementTimelineView.markerColor, selected: selected)
                    .offset(x: geo.x(shownBar))
                    .zIndex(selected ? 1 : 0)
                    .gesture(DragGesture(minimumDistance: 3)
                        .onChanged { v in
                            guard !cancelled else { return }
                            if drag?.id != m.id { drag = Drag(id: m.id, dx: 0, session: session) }
                            drag?.dx = v.translation.width
                        }
                        .onEnded { v in
                            let d = drag
                            drag = nil
                            defer { cancelled = false }
                            guard !cancelled, let d, d.id == m.id else { return }
                            var moved = m; moved.bar = geo.nearestBar(geo.x(m.bar) + v.translation.width)
                            if moved.bar != m.bar { onMove(moved, d.session) }
                        })
                    .simultaneousGesture(TapGesture().onEnded { tap(m) })
                    .accessibilityElement()
                    .accessibilityLabel(s.timelineMarkerA11y(m.name, m.bar + 1))
                    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { selection = .marker(m.id) }
            }
        }
        .frame(height: ArrangementTimelineView.pointLaneHeight)
        .background(VintageTheme.panelDark.opacity(0.5))
        .onChange(of: TimelineCancellation(escape: cancelToken, ppp: geo.ppp)) { _ in if drag != nil { drag = nil; cancelled = true } }
        .onChange(of: session) { _ in if drag != nil { drag = nil; cancelled = true } }
    }
}

// MARK: - Pattern-Spur

struct TimelinePatternLane: View {
    @Environment(\.arrangementTrackScale) private var trackScale
    let geo: TimelineGeometry
    let clips: [ArrangementClip]
    let names: [String]
    @Binding var selection: ArrangementTimelineView.Selection?
    let session: TimelineSession
    let cancelToken: Int
    let s: Str
    let tip: (String) -> String
    let onEdit: (ArrangementEdit, TimelineSession) -> Void
    let onOpen: (Int) -> Void
    /// Rechtsklick auf eine freie Stelle: Takt unter der Maus.
    let onMenu: (Int) -> Void
    /// Rechtsklick auf einen Clip (v1.20.480).
    let onClipMenu: (ArrangementClip) -> Void
    let onInvalid: () -> Void

    struct Drag: Equatable { let id: UUID; let resize: Bool; var dx: CGFloat; let copy: Bool; let session: TimelineSession }
    @State private var drag: Drag? = nil
    @State private var cancelled = false

    static let handleWidth: CGFloat = 7

    private func overlaps(_ c: ArrangementClip, ignoring id: UUID?) -> Bool {
        clips.contains { $0.id != id && $0.startBar < c.endBar && c.startBar < $0.endBar }
    }

    /// Vorschau während der Geste (ganze Takte über die Karte).
    private func preview(_ c: ArrangementClip) -> (clip: ArrangementClip, valid: Bool) {
        guard let d = drag, d.id == c.id else { return (c, true) }
        var p = c
        if d.resize { p.bars = max(1, geo.nearestBar(geo.x(c.endBar) + d.dx) - c.startBar) }
        else { p.startBar = max(0, geo.nearestBar(geo.x(c.startBar) + d.dx)) }
        return (p, !overlaps(p, ignoring: d.copy ? nil : c.id))
    }

    var body: some View {
        let _ = LayoutDiag.mark() ? Self._printChanges() : ()
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(clips) { c in clipView(c) }
        }
        // Rechtsklick: auf einem Clip dessen Menü, sonst das Menü für freie Takte.
        .overlay(SecondaryClickCatcher(accepts: { _ in true }, action: { p in
            if let c = clips.first(where: { geo.x($0.startBar) <= p.x && p.x < geo.x($0.endBar) }) { onClipMenu(c) }
            else { onMenu(geo.bar(at: p.x)) }
        }))
        .frame(height: ArrangementTimelineView.patternLaneHeight(trackScale))
        .contentShape(Rectangle())
        .onTapGesture { selection = nil }
        .onChange(of: TimelineCancellation(escape: cancelToken, ppp: geo.ppp)) { _ in if drag != nil { drag = nil; cancelled = true } }
        .onChange(of: session) { _ in if drag != nil { drag = nil; cancelled = true } }
    }

    private func clipView(_ c: ArrangementClip) -> some View {
        let (p, valid) = preview(c)
        let selected = selection == .clip(c.id)
        let name = names.indices.contains(c.pattern) ? names[c.pattern] : ""
        // Genau die Taktgrenzen (Codex 135-9): kein Mindestmaß, das Nachbartakte überdeckt.
        let w = max(0, geo.x(p.endBar) - geo.x(p.startBar))
        // Griff nur mit Platz; sonst Länge über die Leiste (Codex 136 zu 135-9).
        let handle: CGFloat = w >= 12 ? min(Self.handleWidth, w / 3) : 0
        let tint = VintageTheme.color(forTrack: c.pattern)
        return RoundedRectangle(cornerRadius: 3)
            .fill(tint.opacity(valid ? 0.55 : 0.2))
            .overlay(RoundedRectangle(cornerRadius: 3)
                .strokeBorder(valid ? (selected ? VintageTheme.amberBright : tint) : Color.red, lineWidth: min(selected ? 2 : 1, w / 2)))
            .overlay(alignment: .topLeading) {
                HStack(spacing: 4) {
                    Text(ArrangementView.letter(c.pattern)).font(VintageTheme.monoBold).foregroundColor(.black)
                    Text(name).font(VintageTheme.monoSmall).foregroundColor(.black.opacity(0.75)).lineLimit(1)
                    if let ph = c.phase { Text(ArrangementView.phaseShort(ph)).font(VintageTheme.monoSmall).foregroundColor(.black) }
                }
                .padding(.horizontal, 5).padding(.top, 4)
                .frame(width: w, alignment: .leading)
                .clipped()
                .allowsHitTesting(false)
            }
            .frame(width: w, height: ArrangementTimelineView.patternLaneHeight(trackScale) - 8)
            .contentShape(Rectangle())
            .gesture(clipGesture(c, resize: false))
            .simultaneousGesture(TapGesture(count: 2).onEnded { onOpen(c.pattern) })
            .simultaneousGesture(TapGesture().onEnded { selection = .clip(c.id) })
            // Längengriff: Trefferfläche, Geste und Zeiger nur am schmalen rechten Rand (Codex 135-2).
            .overlay(alignment: .trailing) {
                if handle > 0 {
                Rectangle().fill(Color.white.opacity(selected ? 0.35 : 0.15))
                    .frame(width: handle)
                    .contentShape(Rectangle())
                    .gesture(clipGesture(c, resize: true))
                    .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                }
            }
            .clipped()
            .offset(x: geo.x(p.startBar), y: 4)
            .help(tip(s.timelineClipTip))
            .accessibilityElement()
            .accessibilityLabel(s.timelineClipA11y(ArrangementView.letter(c.pattern), c.startBar + 1, c.bars))
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { selection = .clip(c.id) }
    }

    /// Körper verschiebt (⌥ kopiert), rechte Kante ändert die Länge. Kein Modell-Commit je Mausbewegung: erst beim
    /// Loslassen, mit dem Stand vom Beginn; ungültige Vorschau legt nichts ab.
    private func clipGesture(_ c: ArrangementClip, resize: Bool) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { v in
                guard !cancelled else { return }
                if drag?.id != c.id {
                    drag = Drag(id: c.id, resize: resize, dx: 0, copy: !resize && NSEvent.modifierFlags.contains(.option),
                                session: session)
                    selection = .clip(c.id)
                }
                drag?.dx = v.translation.width
            }
            .onEnded { _ in
                defer { cancelled = false }
                guard !cancelled, let d = drag, d.id == c.id else { drag = nil; return }
                let (p, valid) = preview(c)
                drag = nil
                guard valid else { onInvalid(); return }
                if d.resize {
                    if p.bars != c.bars { onEdit(.resizeClip(c.id, bars: p.bars), d.session) }
                } else if d.copy {
                    onEdit(.copyClip(c.id, toBar: p.startBar), d.session)
                } else if p.startBar != c.startBar {
                    onEdit(.moveClip(c.id, toBar: p.startBar), d.session)
                }
            }
    }
}

/// Startdreieck im Lineal.
struct StartTriangle: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.closeSubpath()
        return p
    }
}


/// Eigene Beobachtungsgrenze auch für Beginn und Abbruch der Geste.
private struct TimelinePinch: ViewModifier {
    @Binding var barWidth: Double
    let preview: ZoomPreview
    /// Die Taktbreite bleibt bis zum Ende des Zwei-Finger-Zooms stabil.
    @State private var pinchID = UUID()
    @State private var pinchStarted = false
    @GestureState private var pinching = false

    private func finishPinch() {
        pinchStarted = false
        if let final = preview.end(pinchID) { barWidth = final }
    }

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(MagnificationGesture(minimumScaleDelta: 0.01)
                .updating($pinching) { _, active, _ in active = true }
                .onChanged { v in
                    if !pinchStarted { pinchStarted = true; preview.begin(pinchID) }
                    let r = ArrangementView.barWidthRange
                    let next = min(r.upperBound, max(r.lowerBound, barWidth * Double(v)))
                    preview.update(pinchID, value: next, factor: next / barWidth)
                }
                .onEnded { _ in finishPinch() })
            .onChange(of: pinching) { if !$0 { finishPinch() } }
            .onDisappear { pinchStarted = false; _ = preview.end(pinchID) }
    }
}
