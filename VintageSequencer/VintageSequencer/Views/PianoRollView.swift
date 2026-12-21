import SwiftUI
import AppKit
import Combine

// MARK: - Piano Roll (v1.20.93)
//
// Eigenes Fenster für eine Region einer MIDI-Spur, Bedienung nach Logic (Zeiger-Werkzeug):
//   - Doppelklick oder ⌘-Klick auf leere Fläche: Note in Rasterlänge; Ziehen danach verschiebt.
//   - Klick auf Note: wählen (⇧ dazu/weg); Ziehen verschiebt alle gewählten (Zeit im Raster,
//     Tonhöhe in Halbtönen); am rechten Rand ändert es die Länge; ⌥-Ziehen kopiert.
//   - Ziehen auf leerer Fläche: Auswahlrechteck.
//   - ⌫ löscht, ↑↓ transponiert (⇧ Oktave), ←→ verschiebt ums Raster, ⌘A wählt alles,
//     Q quantisiert.
//   - Untere Leiste: Anschlag zeichnen. Klaviatur links: Ton vorhören.
//   - Scrollen verschiebt, ⌘-Scrollen oder Zwei-Finger-Zoom zoomt waagerecht.
//
// Schreibweg wie die Regionsspur: `ModelCommand.setRegions`, live ohne Undo, beim Loslassen ein
// Undo-Schritt. Das Fenster zeigt immer den aktuellen Stand der Spur (Undo, Aufnahme).

enum PianoRollSnap: Int, CaseIterable, Identifiable {
    case bar, half, quarter, eighth, sixteenth, thirtySecond, eighthTriplet, sixteenthTriplet, off
    var id: Int { rawValue }
    /// Raster in Ticks (0 = aus); `bar` hängt an der Taktart.
    func ticks(barTicks: Int) -> Int {
        switch self {
        case .bar:              return barTicks
        case .half:             return 1920
        case .quarter:          return 960
        case .eighth:           return 480
        case .sixteenth:        return 240
        case .thirtySecond:     return 120
        case .eighthTriplet:    return 320
        case .sixteenthTriplet: return 160
        case .off:              return 0
        }
    }
    func label(_ s: Str) -> String {
        switch self {
        case .bar: return "1/1"
        case .half: return "1/2"
        case .quarter: return "1/4"
        case .eighth: return "1/8"
        case .sixteenth: return "1/16"
        case .thirtySecond: return "1/32"
        case .eighthTriplet: return "1/8 T"
        case .sixteenthTriplet: return "1/16 T"
        case .off: return s.pianoRollSnapOff
        }
    }
}

/// Reine Notenbearbeitung (testbar).
enum PianoRollEdit {
    static func quantize(_ notes: [MIDINote], ids: Set<UUID>, grid: Int) -> [MIDINote] {
        guard grid > 1 else { return notes }
        return quantize(notes, ids: ids) { MIDIRegionEdit.snap($0, to: grid) }
    }

    /// Quantisieren mit eigener Rasterregel (Taktraster je Takt, v1.20.232).
    static func quantize(_ notes: [MIDINote], ids: Set<UUID>, snap: (Int) -> Int) -> [MIDINote] {
        sorted(notes.map { n in
            guard ids.isEmpty || ids.contains(n.id) else { return n }
            var m = n; m.start = max(0, snap(n.start)); return m
        })
    }

    static func transpose(_ notes: [MIDINote], ids: Set<UUID>, by d: Int) -> [MIDINote] {
        let chosen = notes.filter { ids.contains($0.id) }
        guard let lo = chosen.map(\.pitch).min(), let hi = chosen.map(\.pitch).max() else { return notes }
        let d = max(-lo, min(127 - hi, d))
        return notes.map { n in var m = n; if ids.contains(n.id) { m.pitch += d }; return m }
    }

    /// Gewählte Noten um `dt` Ticks und `dp` Halbtöne versetzen (gemeinsam begrenzt).
    static func move(_ notes: [MIDINote], ids: Set<UUID>, dt: Int, dp: Int) -> [MIDINote] {
        let chosen = notes.filter { ids.contains($0.id) }
        guard let first = chosen.map(\.start).min(), let lo = chosen.map(\.pitch).min(),
              let hi = chosen.map(\.pitch).max() else { return notes }
        let dt = max(-first, dt), dp = max(-lo, min(127 - hi, dp))
        return sorted(notes.map { n in
            guard ids.contains(n.id) else { return n }
            var m = n; m.start += dt; m.pitch += dp; return m
        })
    }

    static func resize(_ notes: [MIDINote], ids: Set<UUID>, by dl: Int, minLength: Int) -> [MIDINote] {
        notes.map { n in
            guard ids.contains(n.id) else { return n }
            var m = n; m.length = max(minLength, n.length + dl); return m
        }
    }

    static func sorted(_ notes: [MIDINote]) -> [MIDINote] {
        notes.sorted { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
    }

    static func noteName(_ p: Int) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        return names[((p % 12) + 12) % 12] + "\(p / 12 - 1)"
    }
}

/// Zustand des Fensters: Spur, Region, Raster, Auswahl.
final class PianoRollModel: ObservableObject {
    @Published var snap: PianoRollSnap = .sixteenth
    @Published var selection: Set<UUID> = []
    /// Zähler für jede Änderung der Spur (Undo, Aufnahme, eigene Gesten) — die Leiste zeigt neu.
    @Published private(set) var revision = 0
    weak var track: TrackData?
    weak var engine: SequencerEngine?
    let regionID: UUID
    private var sub: AnyCancellable?
    private var meterSubs: [AnyCancellable] = []
    var onChange: (() -> Void)?

    init(track: TrackData, regionID: UUID, engine: SequencerEngine) {
        self.track = track
        self.regionID = regionID
        self.engine = engine
        sub = track.lane.changed.sink { [weak self] in
            guard let self else { return }
            self.revision &+= 1
            self.onChange?()
        }
        // Taktraster hängt am Song (Abschnitte) und an den Taktarten der Patterns (Codex R15-09).
        meterSubs = [engine.songState.$song.dropFirst().sink { [weak self] _ in
                         DispatchQueue.main.async { self?.revision &+= 1; self?.onChange?() } },
                     engine.songState.$arrangement.dropFirst().sink { [weak self] _ in
                         DispatchQueue.main.async { self?.revision &+= 1; self?.onChange?() } },
                     engine.objectWillChange.sink { [weak self] _ in
                         DispatchQueue.main.async { self?.onChange?() } }]
    }

    var s: Str { Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en") }
    var region: MIDIRegion? { track?.lane.regions.first { $0.id == regionID } }
    /// Taktraster auf der Zeitachse der Spur (v1.20.232): Spur im Pattern in der Taktart ihres
    /// Patterns (nicht des gerade gewählten), lineare Spur nach den Abschnitten des Songs.
    var meter: TickMeter {
        guard let td = track, let engine else { return TickMeter(uniform: .common) }
        if td.lane.isLinear {
            // Ohne Abschnitte 4/4 wie das Arrangement (`ArrangementLayout.pulse(ofBar:)`, Codex R15-10).
            if let a = engine.arrangementModel { return TickMeter(arrangement: a) }
            return TickMeter(song: engine.song, patterns: engine.patterns, fallback: .common)
        }
        let owner = engine.patterns.first { p in p.tracks.contains { $0 === td } } ?? engine.editedPattern
        return TickMeter(uniform: owner.timeSignature)
    }
    private var regionStart: Int { region?.start ?? 0 }
    /// Taktlänge am Beginn der Region.
    var barTicks: Int { meter.segment(at: regionStart).barTicks }
    /// Raster in Ticks an der Stelle `t` der Region („1/1“ = Länge des Takts dort).
    func gridTicks(at t: Int) -> Int { snap.ticks(barTicks: meter.segment(at: regionStart + t).barTicks) }
    var gridTicks: Int { gridTicks(at: 0) }
    /// Rasterfang einer Lage in der Region, an jedem Taktstrich neu begonnen.
    func snapped(_ t: Int, nearest: Bool = true) -> Int {
        snapped(t, meter: meter, nearest: nearest)
    }
    func snapped(_ t: Int, meter m: TickMeter, nearest: Bool = true) -> Int {
        let s = regionStart
        let g = snap.ticks(barTicks: m.segment(at: s + t).barTicks)
        return m.snap(s + t, grid: g, nearest: nearest) - s
    }

    /// Hinweise höchstens alle 2 s (eine Geste meldet nicht je Mausereignis).
    private var lastHint = Date.distantPast
    func limitReached() { hint(s.midiLimitReached) }
    func hint(_ text: String) {
        guard Date().timeIntervalSince(lastHint) > 2 else { return }
        lastHint = Date()
        engine?.showTransportHint(text)
    }
    /// Schreibautorität für eine Geste (R28-04); false: die Lane nimmt gerade auf.
    func claim() -> Bool {
        guard let lane = track?.lane else { return false }
        if lane.claimRegions(self) { return true }
        hint(s.midiTrackRecording)
        return false
    }
    func release() { track?.lane.releaseRegions(self) }

    /// Region mit neuen Noten bzw. neuer Länge — live ohne Undo. false: nicht geschrieben
    /// (Mengengrenze, R28c-02) — Auswahl, Basis und Vorschau folgen dann nicht.
    @discardableResult
    func setRegion(_ change: (inout MIDIRegion) -> Void, undo name: String? = nil) -> Bool {
        guard let td = track, let i = td.lane.regions.firstIndex(where: { $0.id == regionID }) else { return false }
        guard td.lane.regionsFree(for: self) else { hint(s.midiTrackRecording); return false }
        var regions = td.lane.regions
        change(&regions[i])
        regions[i].notes = PianoRollEdit.sorted(regions[i].notes)
        guard MIDIRegion.fitsLimits(regions) else { limitReached(); return false }
        ModelWriter().apply(.setRegions(trackID: td.id, old: td.lane.regions, new: regions, actionName: name ?? s.undoNotesEdit),
                            to: td, undoManager: name == nil ? nil : engine?.undoManager)
        return true
    }

    /// Abschluss einer Geste: ein Undo-Schritt von `old` auf den jetzigen Stand.
    func commit(from old: [MIDIRegion], name: String) {
        guard let td = track, old != td.lane.regions else { return }
        ModelWriter().apply(.setRegions(trackID: td.id, old: old, new: td.lane.regions, actionName: name),
                            to: td, undoManager: engine?.undoManager)
    }

    func quantize() {
        guard snap != .off else { return }
        let m = meter
        // Ein Rasterpunkt am oder hinter dem Regionsende ließe die Note verstummen (Codex R15-08): dann der letzte
        // Rasterpunkt davor. Noten, die schon hinter dem Ende lagen, bleiben dahinter.
        let len = region?.length ?? Int.max
        setRegion({ $0.notes = PianoRollEdit.quantize($0.notes, ids: selection) { x in
            let q = self.snapped(x, meter: m)
            return q >= len && x < len ? self.snapped(len - 1, meter: m, nearest: false) : q
        } }, undo: s.pianoRollQuantize)
    }

    func preview(_ pitch: Int, velocity: Int = 90) {
        guard let td = track else { return }
        engine?.previewNote(pitch, on: td, velocity: velocity, duration: 0.25)
    }
}

final class PianoRollWindow: NSObject, NSWindowDelegate {
    static let shared = PianoRollWindow()
    static let identifier = NSUserInterfaceItemIdentifier("FoFPianoRoll")
    private var window: NSWindow?
    private(set) var model: PianoRollModel?

    func open(track: TrackData, regionID: UUID, engine: SequencerEngine) {
        let model = PianoRollModel(track: track, regionID: regionID, engine: engine)
        self.model = model
        let root = PianoRollRoot(model: model)
            .environment(\.sequencerEngine, engine)
            .environmentObject(engine.playbackDisplay)
        let w: NSWindow
        if let existing = window {
            w = existing
        } else {
            w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 560),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.identifier = Self.identifier
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.minSize = NSSize(width: 520, height: 320)
            w.setFrameAutosaveName("FoFPianoRoll")
            if w.frame.origin == .zero { w.center() }
            window = w
        }
        w.title = "\(model.s.pianoRoll) — \(track.name) · \(model.region?.name ?? "")"
        w.contentView = NSHostingView(rootView: root)
        w.makeKeyAndOrderFront(nil)
    }

    /// Spur entfernt (lineare Spur, R11a-10): das Fenster schließt, keine Bearbeitung einer abgelösten Spur.
    func closeIfEditing(_ track: TrackData) {
        guard model?.track === track else { return }
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        window?.contentView = nil
        model = nil
    }

    #if DEBUG
    var _isOpen: Bool { window?.isVisible == true }
    #endif
}

struct PianoRollRoot: View {
    @AppStorage("pianoVelocityHeight") private var velocityHeight = 70.0
    @ObservedObject var model: PianoRollModel
    @AppStorage("appLanguage") private var lang: String = "en"
    private var s: Str { Str(lang) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(model.region?.name ?? s.pianoRollNoRegion)
                    .font(VintageTheme.monoBold)
                    .foregroundColor(VintageTheme.textAmber)
                Picker(s.pianoRollSnap, selection: $model.snap) {
                    ForEach(PianoRollSnap.allCases) { Text($0.label(s)).tag($0) }
                }
                .frame(width: 140)
                Button(s.pianoRollQuantize) { model.quantize() }
                    .help(s.pianoRollQuantizeHelp)
                    .disabled(model.snap == .off)
                lengthMenu
                Spacer()
                let _ = model.revision
                if let v = selectedVelocity { Text("\(s.pianoRollVelocity) \(v)").font(VintageTheme.monoSmall) }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(VintageTheme.panelDark)
            GeometryReader { geo in
                let limits = 40.0...max(40, min(300, Double(geo.size.height) - 120))
                let h = SplitGrip.clamp(velocityHeight, limits)
                PianoRollCanvas(model: model, velocityHeight: h)
                    .overlay(alignment: .bottom) {
                        SplitGrip(value: $velocityHeight, limits: limits, standard: 70, label: s.pianoRollVelocity)
                            .padding(.bottom, h)
                    }
            }
            Text(s.pianoRollHint)
                .font(.system(size: 9))
                .foregroundColor(VintageTheme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(VintageTheme.panelDark)
        }
    }

    private var selectedVelocity: Int? {
        guard let r = model.region else { return nil }
        let v = r.notes.filter { model.selection.contains($0.id) }.map(\.velocity)
        guard let f = v.first else { return nil }
        return v.allSatisfy { $0 == f } ? f : nil
    }

    private var lengthMenu: some View {
        // Takte nach dem Taktraster der Spur (wechselnde Taktarten im Song, v1.20.232).
        let m = model.meter
        let bars = model.region.map { r in
            let first = m.bar(at: r.start)
            let end = r.start + r.length
            let full = m.bar(at: max(r.start, end - 1)) - first + 1
            // Gerundet wie bisher: ein angebrochener letzter Takt zählt ab der Hälfte.
            let lastStart = m.tick(ofBar: first + full - 1)
            let lastLen = m.segment(at: lastStart).barTicks
            return max(1, (end - lastStart) * 2 >= lastLen ? full : full - 1)
        } ?? 1
        return Menu {
            ForEach([1, 2, 4, 8, 16], id: \.self) { n in
                Button(s.midiBars(n)) {
                    guard let td = model.track else { return }
                    let loop = td.lane.midiLoopTicks
                    let m = model.meter                         // beim Ausführen frisch (Codex R15-09)
                    model.setRegion({ r in
                        let len = m.tick(ofBar: m.bar(at: r.start) + n) - r.start
                        r.length = max(MIDITime.ticksPerSixteenth, min(len, loop - r.start))
                    }, undo: s.undoRegionEdit)
                }
            }
        } label: {
            Text("\(s.pianoRollLength): \(s.midiBarsShort(bars))")
        }
        .fixedSize()
    }
}

struct PianoRollCanvas: NSViewRepresentable {
    let model: PianoRollModel
    var velocityHeight: CGFloat = 70
    func makeNSView(context: Context) -> PianoRollNSView { PianoRollNSView(model: model) }
    func updateNSView(_ v: PianoRollNSView, context: Context) { v.velH = velocityHeight; v.needsDisplay = true }
}

/// Zeichnung und Maus der Piano Roll in einer AppKit-Fläche (eigener Bildlauf und Zoom).
final class PianoRollNSView: NSView {
    let model: PianoRollModel
    // Darstellung
    private var pxPerTick: CGFloat = 0.12
    private var rowH: CGFloat = 12
    private var scrollX: CGFloat = 0
    private var scrollY: CGFloat = 0
    private let keysW: CGFloat = 54
    private let rulerH: CGFloat = 20
    var velH: CGFloat = 70 { didSet { if velH != oldValue { clampScroll() } } }
    // Geste
    private enum Drag {
        case move(startTick: Int, startPitch: Int, copy: Bool, copied: Bool)
        case resize(startTick: Int)
        case band(CGPoint)
        case velocity
    }
    private var drag: Drag?
    private var old: [MIDIRegion]?
    private var base: [MIDINote] = []
    private var band: CGRect?
    private var lastPreview = -1
    private var playTimer: Timer?

    init(model: PianoRollModel) {
        self.model = model
        super.init(frame: .zero)
        wantsLayer = true
        model.onChange = { [weak self] in self?.needsDisplay = true }
        // Mitte auf die Noten der Region bzw. C3…C5.
        if let r = model.region, let lo = r.notes.map(\.pitch).min(), let hi = r.notes.map(\.pitch).max() {
            centerPitch = (lo + hi) / 2
        }
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.tickPlayhead() }
        RunLoop.main.add(t, forMode: .common)
        playTimer = t
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) not used") }
    deinit { playTimer?.invalidate() }

    private var centerPitch = 60
    private var didCenter = false

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
        if window == nil { playTimer?.invalidate(); playTimer = nil }
    }

    // MARK: Geometrie

    private var gridRect: CGRect {
        CGRect(x: keysW, y: rulerH, width: max(0, bounds.width - keysW), height: max(0, bounds.height - rulerH - velH - SplitGrip.thickness))
    }
    private var velRect: CGRect { CGRect(x: keysW, y: bounds.height - velH, width: max(0, bounds.width - keysW), height: velH) }
    private func x(_ tick: Int) -> CGFloat { keysW + CGFloat(tick) * pxPerTick - scrollX }
    private func tick(_ x: CGFloat) -> Int { Int(((x - keysW + scrollX) / pxPerTick).rounded(.down)) }
    private func y(_ pitch: Int) -> CGFloat { rulerH + CGFloat(127 - pitch) * rowH - scrollY }
    private func pitch(_ y: CGFloat) -> Int { max(0, min(127, 127 - Int(((y - rulerH + scrollY) / rowH).rounded(.down)))) }
    private var maxScrollY: CGFloat { max(0, 128 * rowH - gridRect.height) }
    private func clampScroll() {
        let len = CGFloat(model.region?.length ?? 3840) * pxPerTick
        scrollX = max(0, min(max(0, len + 200 - gridRect.width), scrollX))
        scrollY = max(0, min(maxScrollY, scrollY))
    }

    override func layout() {
        super.layout()
        if !didCenter, gridRect.height > 0 {
            didCenter = true
            scrollY = CGFloat(127 - centerPitch) * rowH - gridRect.height / 2
            if let r = model.region, gridRect.width > 0 {
                pxPerTick = max(0.02, min(1.0, (gridRect.width - 40) / CGFloat(max(960, r.length))))
            }
            clampScroll()
        }
    }

    // MARK: Zeichnen

    override func draw(_ dirty: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let bg = NSColor(calibratedWhite: 0.13, alpha: 1)
        bg.setFill(); bounds.fill()
        guard let region = model.region else { return }
        let g = gridRect
        let accent = model.track.map { NSColor(VintageTheme.color(for: $0)) } ?? NSColor.systemOrange

        // Zeilen (schwarze Tasten dunkler), C-Linien.
        ctx.saveGState(); ctx.clip(to: g)
        let lo = max(0, pitch(g.maxY) - 1), hi = min(127, pitch(g.minY) + 1)
        for p in lo...hi {
            let yy = y(p)
            let black = [1, 3, 6, 8, 10].contains(p % 12)
            (black ? NSColor(calibratedWhite: 0.105, alpha: 1) : NSColor(calibratedWhite: 0.16, alpha: 1)).setFill()
            CGRect(x: g.minX, y: yy, width: g.width, height: rowH).fill()
            if p % 12 == 0 {
                NSColor(calibratedWhite: 0.32, alpha: 1).setFill()
                CGRect(x: g.minX, y: yy + rowH - 1, width: g.width, height: 1).fill()
            }
        }
        // Außerhalb der Region dunkler — und hinter dem Ende der Schleife (R28-09: nach einem
        // Taktartwechsel bleibt, was dahinter liegt, erhalten, klingt aber nicht).
        let loopInRegion = (model.track?.lane.midiLoopTicks).map { $0 - region.start } ?? region.length
        let endX = x(max(0, min(region.length, loopInRegion)))
        if endX < g.maxX {
            NSColor(calibratedWhite: 0, alpha: 0.35).setFill()
            CGRect(x: max(g.minX, endX), y: g.minY, width: g.maxX - max(g.minX, endX), height: g.height).fill()
        }
        // Senkrechtes Raster: Takte, Schläge, Raster.
        let meter = model.meter
        drawVerticalGrid(in: g, region: region, meter: meter)
        // Noten.
        for n in region.notes {
            let r = CGRect(x: x(n.start), y: y(n.pitch) + 1, width: max(3, CGFloat(n.length) * pxPerTick - 1), height: rowH - 2)
            guard r.maxX >= g.minX, r.minX <= g.maxX, r.maxY >= g.minY, r.minY <= g.maxY else { continue }
            let sel = model.selection.contains(n.id)
            let v = CGFloat(n.velocity) / 127
            let fill = sel ? NSColor.white : accent.blended(withFraction: 0.55 * (1 - v), of: NSColor(calibratedWhite: 0.35, alpha: 1)) ?? accent
            let outside = n.start >= region.length || n.start >= loopInRegion
            fill.withAlphaComponent(outside ? 0.35 : 1).setFill()
            NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2).fill()
            NSColor.black.withAlphaComponent(0.55).setStroke()
            let path = NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2); path.lineWidth = 1; path.stroke()
            if r.width > 30, rowH >= 10 {
                let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 8), .foregroundColor: NSColor.black]
                (PianoRollEdit.noteName(n.pitch) as NSString).draw(at: CGPoint(x: r.minX + 3, y: r.minY), withAttributes: a)
            }
        }
        if let band {
            NSColor.white.withAlphaComponent(0.12).setFill(); band.fill()
            NSColor.white.withAlphaComponent(0.6).setStroke(); NSBezierPath(rect: band).stroke()
        }
        drawPlayhead(in: g, region: region)
        ctx.restoreGState()

        drawRuler(region: region, meter: meter)
        drawKeys(in: g)
        drawVelocity(region: region, accent: accent)
    }

    /// Taktstriche, Schläge und Raster je Takt in der Taktart dort (v1.20.232).
    private func drawVerticalGrid(in g: CGRect, region: MIDIRegion, meter m: TickMeter) {
        let from = region.start + tick(g.minX), to = region.start + tick(g.maxX)
        var lines = m.barLines(from: m.barStart(at: max(0, from)), to: to)
        if lines.isEmpty { lines = [(m.barStart(at: max(0, from)), m.bar(at: max(0, from)))] }
        for (bs, b) in lines {
            let seg = m.segment(at: bs)
            let end = m.tick(ofBar: b + 1)
            let grid = model.snap.ticks(barTicks: seg.barTicks)
            let beat = seg.beatTicks
            var step = grid > 0 && CGFloat(grid) * pxPerTick >= 6 ? grid : beat
            if CGFloat(step) * pxPerTick < 4 { step = max(1, end - bs) }   // weit weg: nur Taktstriche
            var t = bs
            while t < end, t <= to {
                if t >= from - step {
                    let a: CGFloat = t == bs ? 0.30 : (t - bs) % beat == 0 ? 0.13 : 0.06
                    NSColor(calibratedWhite: 1, alpha: a).setFill()
                    CGRect(x: x(t - region.start), y: g.minY, width: 1, height: g.height).fill()
                }
                t += step
            }
        }
    }

    private func drawRuler(region: MIDIRegion, meter m: TickMeter) {
        let r = CGRect(x: keysW, y: 0, width: bounds.width - keysW, height: rulerH)
        NSColor(calibratedWhite: 0.2, alpha: 1).setFill(); r.fill()
        let a: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 9, weight: .regular),
                                                .foregroundColor: NSColor(calibratedWhite: 0.75, alpha: 1)]
        // Taktnummer auf der Zeitachse der Spur (Schleife bzw. Song), Taktlänge je Abschnitt.
        var lastLabel = -CGFloat.infinity
        for (t, b) in m.barLines(from: max(0, region.start + tick(keysW)), to: region.start + tick(bounds.width)) {
            let xx = x(t - region.start)
            guard xx >= keysW else { continue }
            NSColor(calibratedWhite: 0.6, alpha: 1).setFill()
            CGRect(x: xx, y: rulerH - 7, width: 1, height: 7).fill()
            if xx - lastLabel >= 24 {
                ("\(b + 1)" as NSString).draw(at: CGPoint(x: xx + 3, y: 3), withAttributes: a)
                lastLabel = xx
            }
        }
    }

    private func drawKeys(in g: CGRect) {
        let r = CGRect(x: 0, y: g.minY, width: keysW, height: g.height)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: r).addClip()
        let lo = max(0, pitch(g.maxY) - 1), hi = min(127, pitch(g.minY) + 1)
        let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 8), .foregroundColor: NSColor.darkGray]
        for p in lo...hi {
            let yy = y(p)
            let black = [1, 3, 6, 8, 10].contains(p % 12)
            (black ? NSColor(calibratedWhite: 0.12, alpha: 1) : NSColor(calibratedWhite: 0.92, alpha: 1)).setFill()
            CGRect(x: 0, y: yy, width: black ? keysW * 0.62 : keysW, height: rowH).fill()
            NSColor(calibratedWhite: 0.55, alpha: 1).setFill()
            CGRect(x: 0, y: yy + rowH - 0.5, width: keysW, height: 0.5).fill()
            if p % 12 == 0, rowH >= 8 {
                (PianoRollEdit.noteName(p) as NSString).draw(at: CGPoint(x: keysW - 24, y: yy), withAttributes: a)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        NSColor(calibratedWhite: 0.2, alpha: 1).setFill()
        CGRect(x: 0, y: 0, width: keysW, height: rulerH).fill()
        CGRect(x: 0, y: bounds.height - velH, width: keysW, height: velH).fill()
        let va: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 8), .foregroundColor: NSColor(calibratedWhite: 0.7, alpha: 1)]
        (model.s.pianoRollVelocity as NSString).draw(at: CGPoint(x: 4, y: bounds.height - velH + 4), withAttributes: va)
    }

    private func drawVelocity(region: MIDIRegion, accent: NSColor) {
        let v = velRect
        NSColor(calibratedWhite: 0.1, alpha: 1).setFill(); v.fill()
        NSColor(calibratedWhite: 0.3, alpha: 1).setFill()
        CGRect(x: v.minX, y: v.minY, width: v.width, height: 1).fill()
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: v).addClip()
        for n in region.notes {
            let xx = x(n.start)
            guard xx >= v.minX - 4, xx <= v.maxX else { continue }
            let h = CGFloat(n.velocity) / 127 * (v.height - 8)
            (model.selection.contains(n.id) ? NSColor.white : accent).setFill()
            CGRect(x: xx, y: v.maxY - h, width: 2, height: h).fill()
            NSBezierPath(ovalIn: CGRect(x: xx - 2, y: v.maxY - h - 3, width: 6, height: 6)).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: Wiedergabeort

    private var playheadTick: Int?
    private func tickPlayhead() {
        guard let engine = model.engine, let td = model.track, let region = model.region else { return }
        var new: Int?
        // Lineare Spur (R11a-13): Lage im Stück wie die Arrangement-Anzeige.
        if td.lane.isLinear {
            // Lage aus dem jüngsten Taktanker des Ticks (dieselbe Song-Lage wie die Ausgabe, R11b-05).
            // Jüngster gültiger Anker (Sitzungsende beachtet; „kein Song-Lauf“ zeigt nichts, R11c-07), Fortschritt im Takt
            // aus HostSync (Tempo im Takt).
            if engine.isPlaying, engine.songRunAnchor != nil, engine.playSong.isActive {   // Song aus: sofort weg (R11d-04)
                let now = mach_absolute_time()
                let a = engine.rack.barClock.window().anchor(at: now)
                let st = engine.rack.hostSync.state(at: now)
                if a.isValid, a.songPulse >= 0, a.pulse >= 0, st.moving, st.pulse >= Double(a.pulse) {
                    let pos = Double(a.songPulse) + st.pulse - Double(a.pulse)
                    let t = Int(pos * Double(MIDITime.ticksPerPulse)) - region.start
                    if t >= 0, t <= region.length { new = t }
                }
            }
            if new != playheadTick { playheadTick = new; needsDisplay = true }
            return
        }
        let hit = engine.playbackDisplay.playhead(for: td.id).hit
        if engine.isPlaying, hit.step >= 0 {
            let loopTick = MIDIPlayheadLine.tick(hit: hit, bpm: engine.bpm, loopTicks: td.lane.midiLoopTicks)
            let t = loopTick - region.start
            if t >= 0, t <= region.length { new = t }
        }
        if new != playheadTick { playheadTick = new; needsDisplay = true }
    }
    private func drawPlayhead(in g: CGRect, region: MIDIRegion) {
        guard let t = playheadTick else { return }
        NSColor.white.withAlphaComponent(0.85).setFill()
        CGRect(x: x(t), y: g.minY, width: 1.5, height: g.height).fill()
    }

    // MARK: Maus

    private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }

    private func noteHit(_ p: CGPoint) -> (MIDINote, edge: Bool)? {
        guard let r = model.region else { return nil }
        for n in r.notes.reversed() {
            let rect = CGRect(x: x(n.start), y: y(n.pitch), width: max(3, CGFloat(n.length) * pxPerTick), height: rowH)
            if rect.contains(p) { return (n, p.x >= rect.maxX - min(6, rect.width / 3)) }
        }
        return nil
    }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        guard let region = model.region else { return }
        let p = point(e)
        old = model.track?.lane.regions
        base = region.notes
        if p.x < keysW, gridRect.contains(CGPoint(x: keysW + 1, y: p.y)) {
            model.preview(pitch(p.y)); old = nil; return
        }
        guard model.claim() else { old = nil; drag = nil; return }
        if velRect.contains(p) { drag = .velocity; paintVelocity(p); return }
        guard gridRect.contains(p) else { old = nil; return }
        let shift = e.modifierFlags.contains(.shift)
        if let (n, edge) = noteHit(p) {
            if shift {
                if model.selection.contains(n.id) { model.selection.remove(n.id) } else { model.selection.insert(n.id) }
            } else if !model.selection.contains(n.id) {
                model.selection = [n.id]
            }
            guard model.selection.contains(n.id) else { drag = nil; needsDisplay = true; return }
            model.preview(n.pitch, velocity: n.velocity); lastPreview = n.pitch
            drag = edge ? .resize(startTick: tick(p.x))
                        : .move(startTick: tick(p.x), startPitch: pitch(p.y), copy: e.modifierFlags.contains(.option), copied: false)
        } else if e.clickCount >= 2 || e.modifierFlags.contains(.command) {
            let start = max(0, model.snapped(tick(p.x), nearest: false))
            let g = model.gridTicks(at: start)
            let n = MIDINote(start: start, length: max(MIDITime.ticksPerSixteenth / 2, g > 0 ? g : MIDITime.ticksPerSixteenth),
                             pitch: pitch(p.y), velocity: 100)
            guard model.setRegion({ $0.notes.append(n) }) else { drag = nil; needsDisplay = true; return }
            model.selection = [n.id]
            base = model.region?.notes ?? []
            model.preview(n.pitch); lastPreview = n.pitch
            drag = .move(startTick: tick(p.x), startPitch: n.pitch, copy: false, copied: false)
        } else {
            if !shift { model.selection = [] }
            drag = .band(p)
        }
        needsDisplay = true
    }

    override func mouseDragged(with e: NSEvent) {
        guard let drag else { return }
        let p = point(e)
        switch drag {
        case let .move(startTick, startPitch, copy, copied):
            var dt = tick(p.x) - startTick
            if model.gridTicks > 0 { dt = Int((Double(dt) / Double(model.gridTicks)).rounded()) * model.gridTicks }
            let dp = pitch(p.y) - startPitch
            var notes = base
            var ids = model.selection
            var madeCopies = false
            if copy, !copied, dt != 0 || dp != 0 {
                // ⌥: die Originale bleiben, bewegt werden Kopien — erst übernommen, wenn der
                // Schreibweg sie annimmt (Mengengrenze, R28c-02).
                let copies = base.filter { ids.contains($0.id) }.map { n -> MIDINote in var c = n; c.id = UUID(); return c }
                notes = base + copies
                ids = Set(copies.map(\.id))
                madeCopies = true
            }
            let moved = PianoRollEdit.move(notes, ids: ids, dt: dt, dp: dp)
            guard model.setRegion({ $0.notes = moved }) else { break }
            if madeCopies {
                base = notes
                model.selection = ids
                self.drag = .move(startTick: startTick, startPitch: startPitch, copy: true, copied: true)
            }
            if let first = moved.first(where: { ids.contains($0.id) }), first.pitch != lastPreview, dp != 0 {
                lastPreview = first.pitch; model.preview(first.pitch, velocity: first.velocity)
            }
        case let .resize(startTick):
            var dl = tick(p.x) - startTick
            if model.gridTicks > 0 { dl = Int((Double(dl) / Double(model.gridTicks)).rounded()) * model.gridTicks }
            let resized = PianoRollEdit.resize(base, ids: model.selection, by: dl, minLength: max(10, model.gridTicks / 4))
            model.setRegion { $0.notes = resized }
        case let .band(start):
            let r = CGRect(x: min(start.x, p.x), y: min(start.y, p.y), width: abs(p.x - start.x), height: abs(p.y - start.y))
            band = r
            let hits = (model.region?.notes ?? []).filter { n in
                CGRect(x: x(n.start), y: y(n.pitch), width: max(3, CGFloat(n.length) * pxPerTick), height: rowH).intersects(r)
            }
            model.selection = Set(hits.map(\.id))
            needsDisplay = true
        case .velocity:
            paintVelocity(p)
        }
        autoscroll(with: e)
    }

    override func mouseUp(with e: NSEvent) {
        if let old {
            let name: String
            switch drag {
            case .resize: name = model.s.undoNotesEdit
            case .velocity: name = model.s.pianoRollVelocity
            default: name = model.s.undoNotesEdit
            }
            model.commit(from: old, name: name)
        }
        model.release()
        old = nil; drag = nil; band = nil; lastPreview = -1
        needsDisplay = true
    }

    /// Anschlag der Noten unter dem Zeiger (gewählte zuerst, sonst alle an dieser Stelle).
    private func paintVelocity(_ p: CGPoint) {
        guard let region = model.region else { return }
        let v = velRect
        let vel = max(1, min(127, Int(((v.maxY - p.y) / (v.height - 8) * 127).rounded())))
        let near = region.notes.filter { abs(x($0.start) - p.x) <= 4 }
        let chosen = near.filter { model.selection.contains($0.id) }
        let ids = Set((chosen.isEmpty ? near : chosen).map(\.id))
        guard !ids.isEmpty else { return }
        model.setRegion { r in for i in r.notes.indices where ids.contains(r.notes[i].id) { r.notes[i].velocity = vel } }
    }

    // MARK: Tasten, Scrollen, Zoom

    override func keyDown(with e: NSEvent) {
        let ids = model.selection
        let shift = e.modifierFlags.contains(.shift)
        let grid = max(MIDITime.ticksPerSixteenth / 2, model.gridTicks)
        switch e.keyCode {
        case 51, 117:   // ⌫, Entf
            guard !ids.isEmpty else { return }
            model.setRegion({ $0.notes.removeAll { ids.contains($0.id) } }, undo: model.s.undoNotesEdit)
            model.selection = []
        case 126, 125:  // ↑ ↓
            guard !ids.isEmpty else { return }
            let d = (e.keyCode == 126 ? 1 : -1) * (shift ? 12 : 1)
            model.setRegion({ $0.notes = PianoRollEdit.transpose($0.notes, ids: ids, by: d) }, undo: model.s.undoNotesEdit)
            if let n = model.region?.notes.first(where: { ids.contains($0.id) }) { model.preview(n.pitch, velocity: n.velocity) }
        case 123, 124:  // ← →
            guard !ids.isEmpty else { return }
            let dt = (e.keyCode == 124 ? 1 : -1) * grid
            model.setRegion({ $0.notes = PianoRollEdit.move($0.notes, ids: ids, dt: dt, dp: 0) }, undo: model.s.undoNotesEdit)
        default:
            let ch = e.charactersIgnoringModifiers?.lowercased()
            if e.modifierFlags.contains(.command), ch == "a" {
                model.selection = Set(model.region?.notes.map(\.id) ?? [])
            } else if ch == "q", !e.modifierFlags.contains(.command) {
                model.quantize()
            } else {
                super.keyDown(with: e); return
            }
        }
        needsDisplay = true
    }

    /// ⌘A wählt alle Noten — vor dem Menübefehl „Alle Steps markieren“ des Hauptfensters.
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if window?.firstResponder === self, e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           e.charactersIgnoringModifiers?.lowercased() == "a" {
            model.selection = Set(model.region?.notes.map(\.id) ?? [])
            needsDisplay = true
            return true
        }
        return super.performKeyEquivalent(with: e)
    }

    override func scrollWheel(with e: NSEvent) {
        if e.modifierFlags.contains(.command) {
            zoom(by: 1 + e.scrollingDeltaY * 0.01, at: point(e).x)
        } else {
            scrollX -= e.scrollingDeltaX * (e.hasPreciseScrollingDeltas ? 1 : 8)
            scrollY -= e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 8)
            clampScroll()
        }
        needsDisplay = true
    }

    override func magnify(with e: NSEvent) {
        zoom(by: 1 + e.magnification, at: point(e).x)
        needsDisplay = true
    }

    private func zoom(by f: CGFloat, at px: CGFloat) {
        let anchor = (px - keysW + scrollX) / pxPerTick
        pxPerTick = max(0.01, min(2.0, pxPerTick * f))
        scrollX = anchor * pxPerTick - (px - keysW)
        clampScroll()
    }

    #if DEBUG
    var _pxPerTick: CGFloat { pxPerTick }
    #endif
}
