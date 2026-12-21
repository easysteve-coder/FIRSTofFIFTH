import SwiftUI
import AppKit
import Combine

// MARK: - MIDI-Spur: Kopf und Regionsspur (v1.20.93)
//
// Bedienung nach Logic: Regionen liegen in der Schleife der Spur; Doppelklick auf leere Fläche
// legt eine Region über einen Takt an, Doppelklick auf eine Region öffnet die Piano Roll. Ziehen
// verschiebt (auf Takte, mit ⌘ auf Sechzehntel, mit ⌥ als Kopie), der rechte Rand ändert die
// Länge. Rechtsklick: Menü der Region bzw. „Neue Region“.
//
// Schreibweg: `ModelCommand.setRegions` über `ModelWriter` — live ohne Undo, beim Loslassen ein
// Undo-Schritt (wie die Step-Gesten). Gezeichnet wird in einem Canvas; die Maus läuft über eine
// AppKit-Fläche (`MIDIMouseCatcher`, Klickzahl und Tasten direkt vom Ereignis).

enum MIDIGeometry {
    /// Bildpunkte je Sechzehntel bei Step-Breite `size` — dieselbe Teilung wie die Step-Spuren.
    static func slot(_ size: Double) -> CGFloat { CGFloat(size) + VintageTheme.stepSpacing }
    static func x(tick: Int, slot: CGFloat) -> CGFloat {
        VintageTheme.stepGridLeadingPad + CGFloat(tick) / CGFloat(MIDITime.ticksPerSixteenth) * slot
    }
    static func tick(x: CGFloat, slot: CGFloat) -> Int {
        guard slot > 0 else { return 0 }
        return Int(((x - VintageTheme.stepGridLeadingPad) / slot * CGFloat(MIDITime.ticksPerSixteenth)).rounded(.down))
    }
}

/// Reine Bearbeitungsschritte der Regionen (testbar).
enum MIDIRegionEdit {
    static func snap(_ t: Int, to grid: Int) -> Int {
        guard grid > 1 else { return t }
        return Int((Double(t) / Double(grid)).rounded()) * grid
    }

    /// Neue Region über den Takt an `tick` (in der Schleife).
    static func newRegion(at tick: Int, barTicks: Int, loopTicks: Int, name: String) -> MIDIRegion? {
        let start = max(0, tick) / barTicks * barTicks
        guard start < loopTicks else { return nil }
        return MIDIRegion(name: name, start: start, length: min(barTicks, loopTicks - start))
    }

    /// Region `id` um `delta` Ticks verschieben, in der Schleife gehalten.
    static func move(_ regions: [MIDIRegion], id: UUID, to start: Int, loopTicks: Int) -> [MIDIRegion] {
        var r = regions
        guard let i = r.firstIndex(where: { $0.id == id }) else { return r }
        r[i].start = max(0, min(max(0, loopTicks - MIDITime.ticksPerSixteenth), start))
        return r
    }

    /// Länge der Region `id` (mindestens eine Sechzehntel, höchstens bis zum Schleifenende).
    static func resize(_ regions: [MIDIRegion], id: UUID, length: Int, loopTicks: Int) -> [MIDIRegion] {
        var r = regions
        guard let i = r.firstIndex(where: { $0.id == id }) else { return r }
        r[i].length = max(MIDITime.ticksPerSixteenth, min(loopTicks - r[i].start, length))
        return r
    }

    /// Kopie der Region `id` mit frischen Kennungen an `start`.
    static func copy(_ region: MIDIRegion, to start: Int) -> MIDIRegion {
        var c = region
        c.id = UUID()
        c.start = max(0, start)
        c.notes = region.notes.map { var n = $0; n.id = UUID(); return n }
        return c
    }
}

// MARK: - Kopf

struct MIDITrackHeaderView: View {
    @ObservedObject var track: TrackViewModel
    @ObservedObject var record: MIDIRecordState
    var accentColor: Color
    var onDelete: (() -> Void)?

    @Environment(\.sequencerEngine) private var engineRef
    private var engine: SequencerEngine {
        guard let engineRef else { fatalError("\\.sequencerEngine fehlt in der Umgebung (MainView setzt sie)") }
        return engineRef
    }
    @Environment(\.projectMeter) private var projectMeter
    @AppStorage("appLanguage") private var lang: String = "en"
    @AppStorage("showTooltips") private var showTooltips: Bool = true
    private var s: Str { Str(lang) }
    private func tip(_ t: String) -> String { showTooltips ? t : "" }

    static let barChoices = [1, 2, 4, 8, 16, 32, 64]

    private var bars: Int {
        max(1, track.lane.stepLengthNumerator / max(1, track.lane.stepLengthDenominator) / max(1, projectMeter.sixteenthsPerBar))
    }

    var body: some View {
        let armed = record.armedTrackID == track.id
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                if onDelete != nil { Spacer().frame(width: 14) }
                Circle().fill(accentColor).frame(width: 6, height: 6)
                TrackNameField(track: track, accentColor: accentColor, placeholder: s.namePlaceholder)
                TrackMuteSoloButtons(track: track, s: s, tip: tip)
            }
            HStack(spacing: 4) {
                Button {
                    // Auftauen nur für eine Spur, die aufnehmen darf (Codex 96-1).
                    if case .instrument(let ch) = track.data.output, engine.rack.isFrozen(ch),
                       engine.recordableTrack(track.id) != nil { engine.frozenChannelNeeded(ch) }
                    engine.midiRecorder.toggle(track.id, actionName: s.undoMIDIRecording, regionName: s.midiRecordingName)
                    engine.stepSelection.laneFocus.set(track.id)     // das Keyboard spielt diese Spur
                } label: {
                    Image(systemName: armed ? "record.circle.fill" : "record.circle")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(armed ? Color(red: 0.95, green: 0.22, blue: 0.18) : VintageTheme.textPrimary)
                        .frame(width: 26, height: 20)
                }
                .buttonStyle(.fullArea)
                .help(tip(s.midiRecordHelp))

                Menu {
                    ForEach(Self.barChoices, id: \.self) { n in
                        Button(s.midiBars(n)) { setBars(n) }
                    }
                } label: {
                    Text(s.midiBarsShort(bars)).font(VintageTheme.monoSmall)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(tip(s.midiLengthHelp))

                Spacer()
                TrackOutputMenu(track: track, directory: engine.rack.directory, accent: accentColor, s: s)
            }
            Text(s.midiLaneHint)
                .font(.system(size: 8))
                .foregroundColor(VintageTheme.textSecondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .overlay(alignment: .topLeading) {
            // Löschen wie bei Step- und CC-Spuren (Platz oben links ist freigehalten).
            if let onDelete {
                Button(action: onDelete) {
                    Text("×")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(VintageTheme.textSecondary)
                }
                .buttonStyle(.fullArea)
                .padding(.top, 7)
                .padding(.leading, 8)
            }
        }
    }

    private func setBars(_ n: Int) {
        let sixteenths = min(MIDITime.maxLoopSixteenths, n * max(1, projectMeter.sixteenthsPerBar))
        let lane = track.lane
        ModelWriter().apply(.setRatio(trackID: track.id, oldNum: lane.stepLengthNumerator, oldDen: lane.stepLengthDenominator,
                                      newNum: sixteenths, newDen: 1),
                            to: track.data, undoManager: engine.undoManager)
    }
}

// MARK: - Regionsspur

final class MIDILaneController: ObservableObject {
    @Published var selected: UUID?
    weak var track: TrackData?
    weak var engine: SequencerEngine?
    var slot: CGFloat = 34
    var barTicks = 3840
    var s = Str("en")

    private var old: [MIDIRegion]?
    private enum Drag { case move(UUID, grab: Int, copy: Bool), resize(UUID) }
    private var drag: Drag?
    private var copyID: UUID?

    private var loopTicks: Int { track?.lane.midiLoopTicks ?? 1 }
    private var scroll: CGFloat { engine?.scrollState.hScrollOffset ?? 0 }

    private func hit(_ p: CGPoint) -> (MIDIRegion, edge: Bool)? {
        guard let regions = track?.lane.regions else { return nil }
        let x = p.x + scroll
        // Oben liegende (später angelegte) Regionen zuerst.
        for r in regions.reversed() {
            let x0 = MIDIGeometry.x(tick: r.start, slot: slot), x1 = MIDIGeometry.x(tick: r.end, slot: slot)
            if x >= x0 && x <= x1 { return (r, x >= x1 - 6) }
        }
        return nil
    }

    /// Live-Schritt einer Geste. false: nicht geschrieben (Mengengrenze, R28c-02) — Auswahl und
    /// Kopie folgen dann nicht; Hinweis höchstens alle 2 s.
    @discardableResult
    private func apply(_ new: [MIDIRegion]) -> Bool {
        guard let td = track else { return false }
        guard td.lane.regionsFree(for: self) else { hint(s.midiTrackRecording); return false }
        guard MIDIRegion.fitsLimits(new) else { limitReached(); return false }
        ModelWriter().apply(.setRegions(trackID: td.id, old: td.lane.regions, new: new, actionName: s.undoRegionEdit), to: td)
        return true
    }

    private var lastHint = Date.distantPast
    private func limitReached() { hint(s.midiLimitReached) }
    /// Hinweis in der Statusleiste, höchstens alle 2 s (eine Geste meldet nicht je Mausereignis).
    private func hint(_ text: String) {
        guard Date().timeIntervalSince(lastHint) > 2 else { return }
        lastHint = Date()
        engine?.showTransportHint(text)
    }

    private func commit(_ name: String) {
        defer { old = nil; drag = nil; copyID = nil; track?.lane.releaseRegions(self) }
        guard let td = track, let old, old != td.lane.regions else { return }
        ModelWriter().apply(.setRegions(trackID: td.id, old: old, new: td.lane.regions, actionName: name),
                            to: td, undoManager: engine?.undoManager)
    }

    func mouseDown(_ p: CGPoint, event: NSEvent) {
        guard let td = track else { return }
        engine?.stepSelection.laneFocus.set(td.id)
        old = td.lane.regions
        let tick = MIDIGeometry.tick(x: p.x + scroll, slot: slot)
        // Schreibautorität für die ganze Geste (R28-04); öffnen geht immer.
        let owns = td.lane.claimRegions(self)
        if let (r, edge) = hit(p) {
            selected = r.id
            if event.clickCount >= 2 { old = nil; td.lane.releaseRegions(self); openPianoRoll(r.id); return }
            guard owns else { old = nil; hint(s.midiTrackRecording); return }
            drag = edge ? .resize(r.id) : .move(r.id, grab: tick - r.start, copy: event.modifierFlags.contains(.option))
        } else {
            selected = nil
            guard owns else { old = nil; if event.clickCount >= 2 { hint(s.midiTrackRecording) }; return }
            if event.clickCount >= 2, let r = MIDIRegionEdit.newRegion(at: tick, barTicks: barTicks, loopTicks: loopTicks, name: s.midiRegionName) {
                if apply(td.lane.regions + [r]) {
                    selected = r.id
                    commit(s.midiNewRegion)
                } else {
                    old = nil
                }
            }
        }
    }

    func mouseDragged(_ p: CGPoint, event: NSEvent) {
        guard let drag, let base = old else { return }
        let tick = MIDIGeometry.tick(x: p.x + scroll, slot: slot)
        let grid = event.modifierFlags.contains(.command) ? MIDITime.ticksPerSixteenth : barTicks
        switch drag {
        case let .move(id, grab, copy):
            let start = max(0, MIDIRegionEdit.snap(tick - grab, to: grid))
            if copy {
                guard let src = base.first(where: { $0.id == id }) else { return }
                if copyID == nil, start != src.start { copyID = UUID() }
                guard let cid = copyID else { return }
                var c = MIDIRegionEdit.copy(src, to: start); c.id = cid
                if apply(MIDIRegionEdit.move(base + [c], id: cid, to: start, loopTicks: loopTicks)) { selected = cid }
            } else {
                apply(MIDIRegionEdit.move(base, id: id, to: start, loopTicks: loopTicks))
            }
        case let .resize(id):
            guard let r = base.first(where: { $0.id == id }) else { return }
            let end = MIDIRegionEdit.snap(tick, to: grid)
            apply(MIDIRegionEdit.resize(base, id: id, length: end - r.start, loopTicks: loopTicks))
        }
    }

    func mouseUp(_ p: CGPoint, event: NSEvent) {
        commit(s.undoRegionEdit)
    }

    func menu(_ p: CGPoint) -> NSMenu? {
        guard let td = track else { return nil }
        let menu = NSMenu()
        let tick = MIDIGeometry.tick(x: p.x + scroll, slot: slot)
        if let (r, _) = hit(p) {
            selected = r.id
            menu.addItem(ClosureMenuItem(title: s.midiOpenPianoRoll, checked: false) { [weak self] in self?.openPianoRoll(r.id) })
            menu.addItem(ClosureMenuItem(title: s.midiDuplicateRegion, checked: false) { [weak self] in
                guard let self, let td = self.track else { return }
                self.edit(td.lane.regions + [MIDIRegionEdit.copy(r, to: min(r.end, max(0, self.loopTicks - r.length)))], self.s.midiDuplicateRegion)
            })
            menu.addItem(ClosureMenuItem(title: s.midiLoopRegion, checked: false) { [weak self] in
                guard let self, let td = self.track else { return }
                // Region über die ganze Schleife wiederholen (Logic: Loop bis zum Ende).
                var out = td.lane.regions
                var at = r.end
                while at + MIDITime.ticksPerSixteenth <= self.loopTicks, out.count < MIDITime.maxRegionsPerLane {
                    var c = MIDIRegionEdit.copy(r, to: at)
                    c.length = min(c.length, self.loopTicks - at)
                    out.append(c); at += r.length
                }
                // Bis zur Grenze füllen ist gewollt; ohne eine einzige Ergänzung kein Schreibweg,
                // kein Undo-Schritt, keine Änderungsmarke (R28d-02).
                if out.count > td.lane.regions.count { self.edit(out, self.s.midiLoopRegion) }
                if out.count >= MIDITime.maxRegionsPerLane, at + MIDITime.ticksPerSixteenth <= self.loopTicks {
                    self.limitReached()
                }
            })
            menu.addItem(ClosureMenuItem(title: r.isMuted ? s.midiUnmuteRegion : s.midiMuteRegion, checked: false) { [weak self] in
                guard let self, let td = self.track else { return }
                var out = td.lane.regions
                if let i = out.firstIndex(where: { $0.id == r.id }) { out[i].isMuted.toggle() }
                self.edit(out, r.isMuted ? self.s.midiUnmuteRegion : self.s.midiMuteRegion)
            })
            menu.addItem(.separator())
            menu.addItem(ClosureMenuItem(title: s.midiDeleteRegion, checked: false) { [weak self] in
                guard let self, let td = self.track else { return }
                self.edit(td.lane.regions.filter { $0.id != r.id }, self.s.midiDeleteRegion)
            })
        } else {
            menu.addItem(ClosureMenuItem(title: s.midiNewRegion, checked: false) { [weak self] in
                guard let self, let td = self.track,
                      let r = MIDIRegionEdit.newRegion(at: tick, barTicks: self.barTicks, loopTicks: self.loopTicks, name: self.s.midiRegionName)
                else { return }
                self.edit(td.lane.regions + [r], self.s.midiNewRegion)
                self.selected = r.id
            })
        }
        _ = td
        return menu
    }

    func deleteSelected() {
        guard let td = track, let id = selected else { return }
        edit(td.lane.regions.filter { $0.id != id }, s.midiDeleteRegion)
        selected = nil
    }

    private func edit(_ new: [MIDIRegion], _ name: String) {
        guard let td = track else { return }
        guard td.lane.regionsFree(for: self) else { hint(s.midiTrackRecording); return }
        guard MIDIRegion.fitsLimits(new) else { limitReached(); return }
        ModelWriter().apply(.setRegions(trackID: td.id, old: td.lane.regions, new: new, actionName: name),
                            to: td, undoManager: engine?.undoManager)
    }

    func openPianoRoll(_ id: UUID) {
        guard let td = track, let engine else { return }
        PianoRollWindow.shared.open(track: td, regionID: id, engine: engine)
    }
}

struct MIDIRegionLaneView: View {
    @ObservedObject var track: TrackViewModel
    var accentColor: Color

    @Environment(\.sequencerEngine) private var engineRef
    private var engine: SequencerEngine {
        guard let engineRef else { fatalError("\\.sequencerEngine fehlt in der Umgebung (MainView setzt sie)") }
        return engineRef
    }
    @Environment(\.projectMeter) private var projectMeter
    @EnvironmentObject private var stepWidthState: StepWidthState
    @AppStorage("appLanguage") private var lang: String = "en"
    @StateObject private var controller = MIDILaneController()

    var body: some View {
        let slot = MIDIGeometry.slot(stepWidthState.size)
        let lane = track.lane
        let loop = lane.midiLoopTicks
        // Regionen hinter dem Schleifenende (R28-09, z. B. nach einem Taktartwechsel) bleiben sichtbar.
        let extent = max(loop, lane.regions.map(\.end).max() ?? 0)
        let width = MIDIGeometry.x(tick: extent, slot: slot) + VintageTheme.stepGridLeadingPad + VintageTheme.cornerHandlesWidth
        let barTicks = MIDITime.ticksPerBar(projectMeter)
        let beatTicks = MIDITime.ticksPerSixteenth * max(1, projectMeter.sixteenthsPerBeat)
        let selected = controller.selected
        let regions = lane.regions
        let color = accentColor
        let _ = configure(slot: slot, barTicks: barTicks)
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    Self.draw(ctx, size: size, regions: regions, loop: loop, slot: slot, barTicks: barTicks,
                              beatTicks: beatTicks, selected: selected, color: color)
                }
                .frame(width: width, height: geo.size.height)
                .laneScrollShift(stepWidthState.preview)
                .allowsHitTesting(false)

                PlayheadReader(trackID: track.id) { hit in
                    if let hit {
                        MIDIPlayheadLine(hit: hit, slot: slot, loopTicks: loop, bpm: { engine.bpm })
                            .frame(width: width, height: geo.size.height)
                            .laneScrollShift(stepWidthState.preview)
                            .allowsHitTesting(false)
                    }
                }

                MIDIMouseCatcher(down: { controller.mouseDown($0, event: $1) },
                                 dragged: { controller.mouseDragged($0, event: $1) },
                                 up: { controller.mouseUp($0, event: $1) },
                                 menu: { controller.menu($0) },
                                 key: { e in
                                     guard e.keyCode == 51 || e.keyCode == 117 else { return false }
                                     controller.deleteSelected(); return true
                                 })
            }
            .clipped()
        }
    }

    private func configure(slot: CGFloat, barTicks: Int) {
        controller.track = track.data
        controller.engine = engine
        controller.slot = slot
        controller.barTicks = barTicks
        controller.s = Str(lang)
    }

    static func draw(_ ctx: GraphicsContext, size: CGSize, regions: [MIDIRegion], loop: Int, slot: CGFloat,
                     barTicks: Int, beatTicks: Int, selected: UUID?, color: Color) {
        let h = size.height
        // Raster: Schläge schwach, Takte deutlicher.
        var t = 0
        while t <= loop {
            let x = MIDIGeometry.x(tick: t, slot: slot)
            let bar = t % barTicks == 0
            ctx.fill(Path(CGRect(x: x, y: 0, width: 1, height: h)),
                     with: .color(Color.white.opacity(bar ? 0.16 : 0.05)))
            if bar {
                ctx.draw(Text("\(t / barTicks + 1)").font(.system(size: 8, design: .monospaced))
                            .foregroundColor(VintageTheme.textSecondary),
                         at: CGPoint(x: x + 3, y: 2), anchor: .topLeading)
            }
            t += beatTicks
        }
        let top: CGFloat = 13, bottom = h - 5
        for r in regions {
            let x0 = MIDIGeometry.x(tick: r.start, slot: slot)
            let x1 = MIDIGeometry.x(tick: r.end, slot: slot)
            guard x1 > x0 + 1 else { continue }
            let rect = CGRect(x: x0, y: top, width: x1 - x0 - 1, height: bottom - top)
            let shape = Path(roundedRect: rect, cornerRadius: 3)
            ctx.fill(shape, with: .color(r.isMuted ? Color.gray.opacity(0.18) : color.opacity(0.30)))
            ctx.fill(Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 11)),
                     with: .color(r.isMuted ? Color.gray.opacity(0.35) : color.opacity(0.75)))
            ctx.stroke(shape, with: .color(r.id == selected ? Color.white : color.opacity(0.9)),
                       lineWidth: r.id == selected ? 1.5 : 1)
            var inner = ctx
            inner.clip(to: Path(rect))
            inner.draw(Text(r.name).font(.system(size: 8, weight: .semibold)).foregroundColor(.black),
                       at: CGPoint(x: rect.minX + 3, y: rect.minY), anchor: .topLeading)
            // Noten klein, Tonbereich der Region auf die Höhe verteilt.
            guard !r.notes.isEmpty else { continue }
            let lo = r.notes.map(\.pitch).min()!, hi = r.notes.map(\.pitch).max()!
            let span = max(12, hi - lo + 1)
            let base = lo - (span - (hi - lo + 1)) / 2
            let area = CGRect(x: rect.minX, y: rect.minY + 13, width: rect.width, height: max(4, rect.height - 16))
            let noteH = max(1.5, min(4, area.height / CGFloat(span)))
            for n in r.notes where n.start < r.length {
                let nx0 = MIDIGeometry.x(tick: r.start + n.start, slot: slot)
                let nx1 = MIDIGeometry.x(tick: min(r.end, r.start + n.end), slot: slot)
                let y = area.maxY - CGFloat(n.pitch - base + 1) / CGFloat(span) * area.height
                inner.fill(Path(CGRect(x: nx0, y: y, width: max(1.5, nx1 - nx0 - 0.5), height: noteH)),
                           with: .color(r.isMuted ? Color.white.opacity(0.35) : Color.white.opacity(0.85)))
            }
        }
        // Hinter dem Schleifenende: abgedunkelt, mit Endlinie — bleibt erhalten, klingt nicht (R28-09).
        let end = MIDIGeometry.x(tick: loop, slot: slot)
        if size.width > end + 1 {
            ctx.fill(Path(CGRect(x: end, y: 0, width: size.width - end, height: h)), with: .color(Color.black.opacity(0.55)))
            ctx.fill(Path(CGRect(x: end, y: 0, width: 1.5, height: h)), with: .color(Color.white.opacity(0.5)))
        }
    }
}

/// Wiedergabeort der MIDI-Spur: der Tick meldet jedes Viertel (`TickKernel`, MIDI-Zweig), die
/// Linie läuft dazwischen nach Uhr. Nur solange etwas gespielt wird.
struct MIDIPlayheadLine: View {
    let hit: TrackPlayhead.Hit
    let slot: CGFloat
    let loopTicks: Int
    let bpm: () -> Double

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { _ in
            Canvas { ctx, size in
                let t = MIDIPlayheadLine.tick(hit: hit, bpm: bpm(), loopTicks: loopTicks)
                let x = MIDIGeometry.x(tick: t, slot: slot)
                ctx.fill(Path(CGRect(x: x, y: 0, width: 1.5, height: size.height)), with: .color(Color.white.opacity(0.85)))
            }
        }
    }

    /// Lage in der Schleife jetzt: gemeldetes Viertel plus verstrichene Zeit, höchstens bis zum
    /// nächsten Viertel (die nächste Meldung setzt fort).
    static func tick(hit: TrackPlayhead.Hit, bpm: Double, loopTicks: Int, now: UInt64 = mach_absolute_time()) -> Int {
        let base = hit.step * MIDITime.ticksPerQuarter
        guard hit.start > 0, now > hit.start, bpm > 0 else { return min(base, loopTicks) }
        let seconds = Double(HostTime.machToNanos(now - hit.start)) / 1e9
        let ticks = Int(seconds * bpm / 60.0 * Double(MIDITime.ticksPerQuarter))
        return min(loopTicks, base + min(MIDITime.ticksPerQuarter, ticks))
    }
}

// MARK: - Maus über AppKit

/// Durchsichtige Fläche, die Mausereignisse mit Klickzahl und Tasten weitergibt. Scrollen und
/// Zoomen gehen an die Fenster darunter weiter.
struct MIDIMouseCatcher: NSViewRepresentable {
    var down: (CGPoint, NSEvent) -> Void
    var dragged: (CGPoint, NSEvent) -> Void
    var up: (CGPoint, NSEvent) -> Void
    var menu: (CGPoint) -> NSMenu?
    var key: (NSEvent) -> Bool = { _ in false }

    func makeNSView(context: Context) -> MouseView { MouseView() }
    func updateNSView(_ v: MouseView, context: Context) {
        v.down = down; v.dragged = dragged; v.up = up; v.menuFor = menu; v.key = key
    }

    final class MouseView: NSView {
        var down: (CGPoint, NSEvent) -> Void = { _, _ in }
        var dragged: (CGPoint, NSEvent) -> Void = { _, _ in }
        var up: (CGPoint, NSEvent) -> Void = { _, _ in }
        var menuFor: (CGPoint) -> NSMenu? = { _ in nil }
        var key: (NSEvent) -> Bool = { _ in false }
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
        override func mouseDown(with e: NSEvent) { window?.makeFirstResponder(self); down(point(e), e) }
        override func mouseDragged(with e: NSEvent) { dragged(point(e), e) }
        override func mouseUp(with e: NSEvent) { up(point(e), e) }
        override func menu(for event: NSEvent) -> NSMenu? { menuFor(point(event)) }
        override func keyDown(with e: NSEvent) { if !key(e) { super.keyDown(with: e) } }
    }
}
