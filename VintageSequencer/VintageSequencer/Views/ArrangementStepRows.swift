import SwiftUI
import AppKit
import Combine

// MARK: - Step-Spuren als Zeilen im Arrangement (v1.20.443, Plan kleine DAW Schritt 2)
//
// Wie in Logic steht jede Step-Spur als eigene Zeile im Arrangement. Eine Zeile ist eine Zeilenidentität
// (`TrackData.row`) über alle Patterns. Jeder Pattern-Clip der Pattern-Spur erscheint in jeder Zeile, deren Spur das
// Pattern enthält, als Alias: gestrichelter Rahmen, Vorschau der Anschläge ab Clipbeginn. Die Aliase sind Anzeige; das
// Arrangement selbst ändert sich nur über die Pattern-Spur (ein Befehlsweg, `ArrangementEdit`). Klick wählt den Clip,
// Doppelklick öffnet das Pattern im Editor.
//
// Last (Codex 159-4): je Zeile eine Zeichenfläche statt einer Ansicht je Alias, Clipgrenzen einmal je Aufbau,
// Striche je Alias begrenzt; eingeklappt ist das Modell nicht gebunden.

/// Eine Zeile über alle Patterns: Name und Farbe aus der ersten Spur dieser Zeile (Patternfolge, dann Spurfolge).
struct StepRowInfo: Identifiable, Equatable {
    let id: UUID
    var name: String
    var color: Color
    var kind: LaneKind
    var isAudioLoop: Bool
    var loopChannel: UUID? = nil
}

/// Inhalt einer Zeile in einem Pattern: Schleifenlänge und Anschlagslagen in Stückpulsen ab Schleifenbeginn, ungerundet
/// (Codex 159-1: gebrochene Steplängen dürfen sich über die Umläufe nicht aufsummieren).
/// `loop == 0`: ohne darstellbare Anschläge (CC, Audio-Loop, leere Schleife) – nur Fläche.
struct StepRowContent: Equatable {
    var loop: Double
    var hits: [Double]
    var color: Color
    var loopMuted = false

    /// Lagen der Striche in Pulsen ab Clipbeginn innerhalb `[from, to)` (Clip-relativ), höchstens `limit` Stück.
    /// Jede Lage wird aus Umlauf und Anschlag neu berechnet, nie fortlaufend addiert. Lagen bis `epsilon` vor `to`
    /// gelten als `to` (Rundungsrest gebrochener Längen, Codex 160 zu 159-1).
    static let epsilon = 1e-6
    func marks(from: Double, to: Double, limit: Int) -> [Double] {
        guard loop > 0, !hits.isEmpty, to > from else { return [] }
        var out: [Double] = []
        var k = max(0, Int((from / loop).rounded(.down)))
        while out.count < limit {
            let base = Double(k) * loop
            if base >= to - Self.epsilon { break }
            for h in hits {
                let p = base + h
                if p >= to - Self.epsilon { break }
                if p >= from { out.append(p); if out.count >= limit { break } }
            }
            k += 1
        }
        return out
    }
}

final class StepRowsModel: ObservableObject {
    @Published private(set) var rows: [StepRowInfo] = []
    /// Zeile → Pattern-Index → Inhalt.
    @Published private(set) var content: [UUID: [Int: StepRowContent]] = [:]
    private weak var engine: SequencerEngine?
    private var token: [ObjectIdentifier] = []
    private var subs: Set<AnyCancellable> = []
    /// Bindungsgeneration: ein eingeplantes Erstlesen einer älteren Bindung verfällt (Codex 160).
    private var generation = 0

    /// Pulse je Sechzehntel (96 je 4/4-Takt).
    static let pulsesPerSixteenth = Double(Song.pulsesPerBar) / 16
    /// Obergrenze der verschiedenen Anschlagslagen je Spur in der Vorschau.
    static let maxHits = 1024
    /// Obergrenze der untersuchten sichtbaren MIDI-Noten je Spur (getrennt von den Lagen, Codex 159-4).
    static let maxScannedNotes = 8192

    var isBound: Bool { engine != nil }

    /// Neu binden nur bei geändertem Spur- oder Patternbestand (Struktur baut die Ansicht ohnehin neu).
    func bind(_ engine: SequencerEngine) {
        let tracks = engine.patterns.flatMap(\.tracks)
        let t = engine.patterns.map(ObjectIdentifier.init) + tracks.map(ObjectIdentifier.init)
            + tracks.map { ObjectIdentifier($0.lane) }
        guard engine !== self.engine || t != token else { return }
        self.engine = engine; token = t; subs = []; generation &+= 1
        let gen = generation
        // Taktart je Pattern (Codex 159-3): Gruppen-Steps hängen an der Gruppierung.
        Publishers.MergeMany(tracks.map(\.changed) + tracks.map(\.lane.changed) + engine.patterns.map(\.meterChanged))
            // Wie die Kacheln (Codex 101): höchstens alle 100 ms, mit dem letzten Stand.
            .throttle(for: .milliseconds(100), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] in self?.refresh() }
            .store(in: &subs)
        // Nicht während des Ansichtsaufbaus veröffentlichen.
        DispatchQueue.main.async { [weak self] in if self?.generation == gen { self?.refresh() } }
    }

    func unbind() { subs = []; token = []; engine = nil; generation &+= 1 }

    func refresh() {
        guard let e = engine else { return }
        let (r, c) = Self.compute(e.patterns)
        if r != rows { rows = r }
        if c != content { content = c }
    }

    /// Zeilen und Inhalte aus den Patterns (rein, prüfbar).
    static func compute(_ patterns: [Pattern]) -> ([StepRowInfo], [UUID: [Int: StepRowContent]]) {
        var rows: [StepRowInfo] = []
        var known = Set<UUID>()
        var content: [UUID: [Int: StepRowContent]] = [:]
        for (p, pattern) in patterns.enumerated() {
            for t in pattern.tracks {
                if known.insert(t.row).inserted {
                    rows.append(StepRowInfo(id: t.row, name: t.name, color: VintageTheme.color(for: t),
                                            kind: t.lane.kind, isAudioLoop: t.isAudioLoop,
                                            loopChannel: t.isAudioLoop ? t.instrumentID : nil))
                }
                // Zwei Spuren derselben Zeile in einem Pattern (nur aus alten Dateien): die erste zählt.
                guard content[t.row]?[p] == nil else { continue }
                content[t.row, default: [:]][p] = Self.content(of: t, meter: pattern.timeSignature)
            }
        }
        return (rows, content)
    }

    /// Anschläge einer Spur in einer Schleife, vorwärts gelesen.
    static func content(of t: TrackData, meter: TimeSignature) -> StepRowContent {
        let lane = t.lane
        let color = VintageTheme.color(for: t)
        guard !t.isAudioLoop else { return StepRowContent(loop: 0, hits: [], color: color, loopMuted: t.isMuted) }
        switch lane.kind {
        case .step:
            // Gleich lange Steps: Lage aus Index mal Länge (keine Summe gebrochener Längen); Gruppen sind ganze
            // Sechzehntel, ihre Summe ist exakt.
            let n = max(0, min(lane.stepCount, lane.steps.count))
            let len = lane.stepSixteenths * pulsesPerSixteenth
            var at = 0.0, hits: [Double] = []
            for k in 0..<n {
                let pos = lane.stepGroup ? at : Double(k) * len
                if lane.steps[k].isActive, hits.count < maxHits { hits.append(pos) }
                at += lane.sixteenths(ofStep: k, meter: meter) * pulsesPerSixteenth
            }
            return StepRowContent(loop: lane.stepGroup ? at : Double(n) * len, hits: hits, color: color)
        case .midi:
            // Dieselben Sichtgrenzen wie die Wiedergabe (`midiEventsBudgeted`, Codex 159-2): stumme Regionen, Noten hinter
            // Regions- oder Schleifenende und Noten ohne Länge zählen nicht. Verdeckte Noten kosten wie dort nur einen
            // Vergleich und zählen nicht zur Grenze (Codex 161: sonst verdrängen sie eine hörbare Note).
            let loopTicks = lane.midiLoopTicks
            let tpp = Double(MIDITime.ticksPerPulse)
            var ticks = Set<Int>(), visits = 0
            scan: for r in lane.regions where !r.isMuted && r.start < loopTicks {
                let regionEnd = min(r.end, loopTicks)
                let limit = min(r.length, regionEnd - r.start)
                for n in r.notes {
                    guard n.start < limit, n.length > 0 else { continue }
                    visits += 1
                    guard visits <= maxScannedNotes else { break scan }
                    ticks.insert(r.start + n.start)
                    if ticks.count >= maxHits { break scan }
                }
            }
            return StepRowContent(loop: Double(loopTicks) / tpp, hits: ticks.sorted().map { Double($0) / tpp }, color: color)
        case .cc:
            return StepRowContent(loop: 0, hits: [], color: color)
        }
    }
}

extension ArrangementTimelineView {
    static let stepRowHeight: CGFloat = 24
    static func stepRowHeight(_ scale: CGFloat) -> CGFloat { (stepRowHeight * scale).rounded() }
}

/// Köpfe der Step-Zeilen (links), gleiche Höhen wie `StepRowLanes`.
struct StepRowHeaders: View {
    @Environment(\.sequencerEngine) private var engine
    @Environment(\.arrangementTrackScale) private var trackScale
    @ObservedObject var model: StepRowsModel
    let s: Str

    /// Vorlesefunktion (v1.20.483): Zustand und Länge einer Loop-Zeile, nicht nur der Name.
    private func loopValue(_ r: StepRowInfo) -> String {
        guard let id = r.loopChannel, let d = engine?.rack.loopDisplay(id) else { return "" }
        guard d.status.hasMaterial else { return s.loopA11yEmpty }
        return s.loopA11yLength(d.settings.meter?.label ?? s.midiBars(d.settings.bars))
    }

    var body: some View {
        let _ = LayoutDiag.mark() ? Self._printChanges() : ()
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.rows) { r in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 1.5).fill(r.color).frame(width: 4)
                        .padding(.vertical, 3)
                    Image(systemName: Self.icon(r))
                        .font(.system(size: 9)).foregroundColor(VintageTheme.textSecondary).frame(width: 12)
                    if let id = r.loopChannel, let engine {
                        LoopPedalBadge(engine: engine, hub: engine.controllers, channel: id, s: s)
                        if let display = engine.rack.loopDisplay(id) {
                            ArrangementLoopLength(display: display)
                        }
                    }
                    Text(r.name).font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textPrimary).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 14).padding(.trailing, 8)
                .frame(height: ArrangementTimelineView.stepRowHeight(trackScale))
                .overlay(Rectangle().fill(VintageTheme.panelBorder.opacity(0.3)).frame(height: 1), alignment: .top)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(s.arrangementStepRowA11y(r.name))
                .accessibilityValue(loopValue(r))
                .contentShape(Rectangle())
                .onTapGesture { if let id = r.loopChannel { engine?.selectLoopTarget(id) } }
                .contextMenu {
                    if let id = r.loopChannel, let engine {
                        PedalMenuItems(engine: engine, channel: id, s: s)
                        Divider()
                    }
                    Button(r.isAudioLoop ? s.loopDeleteAll : s.deleteTrack, role: .destructive) {
                        engine?.removeRowsUndoable([r.id], actionName: s.undoDeleteTrack)
                    }
                }
                .accessibilityAction(named: Text(r.isAudioLoop ? s.loopDeleteAll : s.deleteTrack)) {
                    engine?.removeRowsUndoable([r.id], actionName: s.undoDeleteTrack)
                }
            }
        }
    }

    static func icon(_ r: StepRowInfo) -> String {
        if r.isAudioLoop { return "waveform" }
        switch r.kind {
        case .step: return "square.grid.4x3.fill"
        case .midi: return "pianokeys"
        case .cc: return "dial.min"
        }
    }
}

/// Lage eines Clips in Punkten, einmal je Aufbau bestimmt (Codex 159-4).
struct AliasSpan: Equatable {
    let id: UUID
    let pattern: Int
    let startBar: Int
    let bars: Int
    let x0: CGFloat
    let x1: CGFloat
    /// Musikalische Dauer in Pulsen aus der Karte (Grenze der Striche, nicht aus x zurückgerechnet; Codex 160 zu 159-1).
    let pulses: Double
    var occurrences = 1
}

/// Spuren der Step-Zeilen (rechts): je Zeile eine Zeichenfläche mit den Aliasen der Pattern-Clips.
struct StepRowLanes: View {
    @Environment(\.sequencerEngine) private var engine
    @Environment(\.arrangementTrackScale) private var trackScale
    @ObservedObject var model: StepRowsModel
    let geo: TimelineGeometry
    let clips: [ArrangementClip]
    @Binding var selection: ArrangementTimelineView.Selection?
    /// Escape und Standwechsel brechen einen laufenden Klick ab.
    var cancelToken = 0
    let s: Str
    let tip: (String) -> String
    let onOpen: (Int) -> Void

    /// Laufender Mausdruck in einer Zeile (Codex 160-1): Ziel beim Drücken, größte Auslenkung, Abbruch.
    struct Press: Equatable { let row: UUID; let start: UUID?; var maxDev: CGFloat; var cancelled: Bool }
    @State private var press: Press? = nil
    /// Zuletzt per Klick gewählter Alias (Zeile, Clip): ein Doppelklick öffnet nur, wenn beide Klicks ihn trafen.
    @State private var clicks = ClickSequence()

    /// Clipgrenzen aufsteigend (Clips überlappen nicht und sind sortiert).
    static func spans(_ clips: [ArrangementClip], _ geo: TimelineGeometry) -> [AliasSpan] {
        let counts = clips.reduce(into: [Int: Int]()) { $0[$1.pattern, default: 0] += 1 }
        return clips.map { c in
            let p0 = geo.model.pulse(ofBar: c.startBar) ?? 0, p1 = geo.model.pulse(ofBar: c.endBar) ?? p0
            return AliasSpan(id: c.id, pattern: c.pattern, startBar: c.startBar, bars: c.bars,
                             x0: geo.x(c.startBar), x1: geo.x(c.endBar), pulses: Double(max(0, p1 - p0)), occurrences: counts[c.pattern] ?? 1)
        }
    }

    /// Schwelle, ab der ein Druck kein Klick mehr ist (wie die Kacheln).
    static let clickSlop: CGFloat = 4

    enum ClickResult: Equatable { case ignore, select(UUID?) }
    /// Ein Klick zählt nur ohne Abbruch, ohne Auslenkung über die Schwelle und mit gleichem Ziel bei Druck und
    /// Loslassen (auch „kein Alias“ in beiden Fällen leert die Auswahl).
    static func click(start: UUID?, end: UUID?, maxDev: CGFloat, cancelled: Bool) -> ClickResult {
        guard !cancelled, maxDev < clickSlop, start == end else { return .ignore }
        return .select(end)
    }
    /// Doppelklick öffnet nur bei genau zwei Klicks auf demselben Alias derselben Zeile.
    static func opens(clickCount: Int, previous: (row: UUID, clip: UUID)?, row: UUID, clip: UUID) -> Bool {
        clickCount == 2 && previous?.row == row && previous?.clip == clip
    }

    /// Klickfolge einer Zeilengruppe (rein, prüfbar; Codex 161): jedes verworfene Loslassen beendet sie.
    struct ClickSequence {
        private(set) var last: (row: UUID, clip: UUID)? = nil
        enum Outcome: Equatable { case none, select(UUID?), open(UUID) }
        mutating func reset() { last = nil }
        /// Loslassen in Zeile `row`: `start`/`end` = Alias beim Druck bzw. Loslassen, `inRow` = Loslassen in der Zeile.
        mutating func release(row: UUID, start: UUID?, end: UUID?, inRow: Bool, maxDev: CGFloat, cancelled: Bool,
                              clickCount: Int) -> Outcome {
            guard inRow, case .select(let id) = StepRowLanes.click(start: start, end: end, maxDev: maxDev,
                                                                    cancelled: cancelled) else { last = nil; return .none }
            guard let id else { last = nil; return .select(nil) }
            let open = StepRowLanes.opens(clickCount: clickCount, previous: last, row: row, clip: id)
            last = (row, id)
            return open ? .open(id) : .select(id)
        }
    }

    /// Alias unter `x` (nur mit Fläche ab 1 pt, wie `thinMark`).
    static func hit(_ spans: [AliasSpan], x: CGFloat, present: (Int) -> Bool) -> AliasSpan? {
        var lo = 0, hi = spans.count
        while lo < hi { let m = (lo + hi) / 2; if spans[m].x1 <= x { lo = m + 1 } else { hi = m } }
        guard lo < spans.count, spans[lo].x0 <= x, spans[lo].x1 - spans[lo].x0 >= 1, present(spans[lo].pattern) else { return nil }
        return spans[lo]
    }

    private func muteTitle(_ a: AliasSpan, _ muted: Bool) -> String {
        s.loopPatternMute(ArrangementView.letter(a.pattern), muted: muted,
                          count: a.occurrences)
    }

    private func toggle(_ r: StepRowInfo, _ a: AliasSpan, _ muted: Bool) {
        guard let engine, let channel = r.loopChannel,
              engine.arrangementModel?.clips.contains(where: { $0.id == a.id && $0.pattern == a.pattern }) == true else { return }
        engine.setPatternLoopMute(row: r.id, pattern: a.pattern, channel: channel,
                                  muted: !muted, action: muteTitle(a, muted))
    }

    @ViewBuilder private func loopControls(_ r: StepRowInfo, _ spans: [AliasSpan], _ selected: UUID?) -> some View {
        if r.isAudioLoop {
            let content = model.content[r.id] ?? [:]
            SecondaryClickCatcher(accepts: { p in Self.hit(spans, x: p.x) { content[$0] != nil } != nil },
                                  action: { p in
                guard let a = Self.hit(spans, x: p.x, present: { content[$0] != nil }), let c = content[a.pattern] else { return }
                selection = .clip(a.id)
                NSMenu.popUpAtMouse {
                    .of([ClosureMenuItem(title: muteTitle(a, c.loopMuted), checked: false) { toggle(r, a, c.loopMuted) }])
                }
            })
            if let selected, let a = spans.first(where: { $0.id == selected }), let c = content[a.pattern], a.x1 - a.x0 >= 26 {
                Button { toggle(r, a, c.loopMuted) } label: {
                    Image(systemName: c.loopMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .frame(width: 22, height: 18).background(VintageTheme.panel).cornerRadius(3)
                }.buttonStyle(.plain)
                 .help(muteTitle(a, c.loopMuted)).accessibilityLabel(muteTitle(a, c.loopMuted))
                 .offset(x: a.x0 + 2)
            }
        }
    }

    var body: some View {
        let _ = LayoutDiag.mark() ? Self._printChanges() : ()
        let spans = Self.spans(clips, geo)
        let selected: UUID? = { if case .clip(let id)? = selection { return id }; return nil }()
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.rows) { r in
                let h = ArrangementTimelineView.stepRowHeight(trackScale)
                let rowContent = model.content[r.id] ?? [:]
                AliasRow(spans: spans, content: rowContent, ppp: geo.ppp, selected: selected)
                    .frame(height: h)
                    .overlay(Rectangle().fill(VintageTheme.panelBorder.opacity(0.3)).frame(height: 1), alignment: .top)
                    .contentShape(Rectangle())
                    // Ein Klick wählt den Alias unter der Maus (oder leert die Auswahl), ein Doppelklick öffnet sein
                    // Pattern. Ohne SpatialTapGesture (macOS 12): Lage aus dem Zug ohne Mindestweg, Klickzahl vom Ereignis.
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            if press?.row != r.id {
                                let start = Self.hit(spans, x: v.startLocation.x) { rowContent[$0] != nil }?.id
                                press = Press(row: r.id, start: start, maxDev: 0, cancelled: false)
                            }
                            press?.maxDev = max(press?.maxDev ?? 0, hypot(v.translation.width, v.translation.height))
                        }
                        .onEnded { v in
                            let p = press
                            press = nil
                            guard let p, p.row == r.id else { clicks.reset(); return }
                            // Loslassen außerhalb der eigenen Zeile ist kein Klick (Codex 161).
                            let inRow = v.location.y >= 0 && v.location.y < h
                            let end = inRow ? Self.hit(spans, x: v.location.x) { rowContent[$0] != nil } : nil
                            let dev = max(p.maxDev, hypot(v.translation.width, v.translation.height))
                            switch clicks.release(row: r.id, start: p.start, end: end?.id, inRow: inRow, maxDev: dev,
                                                  cancelled: p.cancelled, clickCount: NSApp.currentEvent?.clickCount ?? 1) {
                            case .none: break
                            case .select(let id): selection = id.map { .clip($0) }
                            case .open(let id):
                                selection = .clip(id)
                                if let end { onOpen(end.pattern) }
                            }
                        })
                    .help(tip(r.isAudioLoop ? s.loopAliasHelp : s.arrangementAliasTip))
                    .overlay(alignment: .leading) {
                        ZStack(alignment: .leading) { loopControls(r, spans, selected) }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(s.arrangementStepRowA11y(r.name))
                    .accessibilityChildren {
                        // Virtuelle Kinder an der Lage ihres Alias (Codex 160-2), mindestens 1 pt breit.
                        ZStack(alignment: .topLeading) {
                        Color.clear
                        ForEach(spans.filter { rowContent[$0.pattern] != nil }, id: \.id) { a in
                            let isSel = selected == a.id
                            Rectangle()
                                .frame(width: max(1, a.x1 - a.x0), height: max(1, h - 6))
                                .offset(x: a.x0, y: 3)
                                .accessibilityLabel(s.arrangementAliasA11y(r.name, ArrangementView.letter(a.pattern),
                                                                           a.startBar + 1, a.bars))
                                .accessibilityAddTraits(isSel ? [.isButton, .isSelected] : .isButton)
                                .accessibilityAction { selection = .clip(a.id) }
                                .accessibilityAction(named: Text(s.arrangementOpenPattern)) { onOpen(a.pattern) }
                                .modifier(LoopMuteAction(title: r.isAudioLoop ? muteTitle(a, rowContent[a.pattern]?.loopMuted ?? false) : nil) {
                                    if let c = rowContent[a.pattern] { toggle(r, a, c.loopMuted) }
                                })
                        }
                        }
                        .frame(height: h)
                    }
            }
        }
        .onChange(of: TimelineCancellation(escape: cancelToken, ppp: geo.ppp)) { _ in press?.cancelled = true; clicks.reset() }
        .onChange(of: clips) { _ in press?.cancelled = true; clicks.reset() }
    }
}

/// Eine Zeile Aliase: Fläche in Spurfarbe, gestrichelter Rahmen, Anschläge als Striche ab Clipbeginn.
struct AliasRow: View {
    let spans: [AliasSpan]
    let content: [Int: StepRowContent]
    let ppp: CGFloat
    let selected: UUID?

    /// Obergrenze der gezeichneten Striche je Alias.
    static let maxMarks = 4096
    /// Striche erst ab dieser Umlaufbreite; darunter genügt die Fläche.
    static let minLoopWidth: CGFloat = 2

    var body: some View {
        let _ = LayoutDiag.mark() ? Self._printChanges() : ()
        WideCanvas { ctx, size in
            for a in spans {
                guard let c = content[a.pattern] else { continue }
                let w = a.x1 - a.x0
                let isSel = selected == a.id
                // Unter einem Punkt nur eine Linie (wie die Regionen, Codex 157).
                guard w >= 1 else {
                    ctx.fill(Path(CGRect(x: a.x0, y: 3, width: 1, height: max(0, size.height - 6))),
                             with: .color(c.color.opacity(0.6)))
                    continue
                }
                let rect = CGRect(x: a.x0, y: 3, width: w, height: max(0, size.height - 6))
                ctx.fill(RoundedRectangle(cornerRadius: 3).path(in: rect), with: .color(c.color.opacity(0.28)))
                if c.loopMuted {
                    var hatch = Path()
                    let spacing = max(7, rect.width / CGFloat(Self.maxMarks))
                    var x = rect.minX - rect.height
                    while x < rect.maxX {
                        let left = max(x, rect.minX), right = min(rect.maxX, x + rect.height)
                        hatch.move(to: CGPoint(x: left, y: rect.maxY - (left - x)))
                        hatch.addLine(to: CGPoint(x: right, y: rect.maxY - (right - x)))
                        x += spacing
                    }
                    ctx.stroke(hatch, with: .color(c.color.opacity(0.9)), lineWidth: 1)
                }
                if CGFloat(c.loop) * ppp >= Self.minLoopWidth, ppp > 0 {
                    var marks = Path()
                    for p in c.marks(from: 0, to: a.pulses, limit: Self.maxMarks) {
                        let x = a.x0 + CGFloat(p) * ppp
                        // Am rechten Rand nur bis zur Clipgrenze (Codex 160-3).
                        let mw = min(1, a.x1 - x)
                        guard mw > 0 else { continue }
                        marks.addRect(CGRect(x: x, y: rect.minY + 3, width: mw, height: max(0, rect.height - 6)))
                    }
                    ctx.fill(marks, with: .color(c.color.opacity(0.95)))
                }
                let lw: CGFloat = isSel ? 2 : 1
                ctx.stroke(RoundedRectangle(cornerRadius: 3).path(in: rect.insetBy(dx: lw / 2, dy: lw / 2)),
                           with: .color(isSel ? VintageTheme.amberBright : c.color),
                           style: StrokeStyle(lineWidth: min(lw, w / 2), dash: isSel ? [] : [3, 2]))
            }
        }
    }
}

private struct ArrangementLoopLength: View {
    @ObservedObject var display: AudioLoopDisplay
    var body: some View {
        if let m = display.settings.meter {
            Text(m.label).font(VintageTheme.monoSmall).fixedSize()
        }
    }
}


private struct LoopMuteAction: ViewModifier {
    let title: String?
    let perform: () -> Void
    @ViewBuilder func body(content: Content) -> some View {
        if let title { content.accessibilityAction(named: Text(title), perform) }
        else { content }
    }
}
