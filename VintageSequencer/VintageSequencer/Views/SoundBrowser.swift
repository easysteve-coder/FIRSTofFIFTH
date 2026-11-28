import SwiftUI
import AppKit
import Combine

// MARK: - Klangsuche (v1.20.75)
//
// Schwebendes Fenster für einen Instrumentenkanal: Suchfeld, Treffer aus dem Klangkatalog
// (`SoundCatalog`), Auswahl lädt den Klang über das Rack auf den Kanal. Mit den Pfeiltasten klingt
// jeder Treffer an; ein Ladeauftrag zur Zeit, der zuletzt gewählte gewinnt. Kein Undo (Rack-Weg).

@MainActor
final class SoundBrowserModel: ObservableObject {
    @Published var query = "" { didSet { if query != oldValue { similarBase = nil; refresh() } } }
    @Published var onlyThisSynth = true { didSet { if onlyThisSynth != oldValue { refresh() } } }
    @Published private(set) var results: [CatalogSound] = []
    @Published var selection: Int? { didSet { if selection != oldValue { choose(selection) } } }
    @Published private(set) var status = ""
    @Published private(set) var similarBase: CatalogSound?
    /// Schieber (v1.20.146).
    @Published var filter = SoundFilter() { didSet { if filter != oldValue { refresh() } } }
    /// Karte statt Liste (v1.20.146), gemerkt.
    @Published var showMap: Bool = UserDefaults.standard.bool(forKey: "soundBrowserMap") {
        didSet { guard showMap != oldValue else { return }; UserDefaults.standard.set(showMap, forKey: "soundBrowserMap"); refresh() }
    }
    /// Lage, Zoom und Verschiebung der Karte bleiben beim Neuzeichnen erhalten.
    @Published var mapZoom: CGFloat = 1
    @Published var mapOffset: CGSize = .zero

    let channelID: UUID
    private weak var rack: InstrumentRack?
    let catalog: SoundCatalog
    private var s: Str
    private var wanted: CatalogSound?
    private var playing: Int?
    private var waiting: (token: UUID, sound: CatalogSound)?
    private var waitGeneration = 0
    private var sinks: Set<AnyCancellable> = []

    init(rack: InstrumentRack, channelID: UUID, catalog: SoundCatalog, s: Str) {
        self.rack = rack; self.channelID = channelID; self.catalog = catalog; self.s = s
        rack.soundReports.receive(on: DispatchQueue.main).sink { [weak self] r in self?.report(r) }.store(in: &sinks)
        catalog.$index.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refresh() }.store(in: &sinks)
        catalog.load()
    }

    /// Synth des Plug-ins auf dem Kanal, wenn der Katalog Klänge dafür hat.
    var channelSynth: String? {
        guard let key = rack?.channel(channelID)?.instrument?.componentKey else { return nil }
        return catalog.sounds.first { $0.componentKey == key }?.synth
    }

    private var searchGeneration = 0

    /// Suche im Hintergrund auf dem unveränderlichen Katalog; nur das jüngste Ergebnis zählt.
    func refresh() {
        let index = catalog.index, synth = onlyThisSynth ? channelSynth : nil, base = similarBase, text = query
        let filter = filter, many = showMap
        searchGeneration += 1
        let g = searchGeneration
        DispatchQueue.global(qos: .userInitiated).async {
            // Karte: alle passenden Klänge leuchten; Liste: die besten 500 (ähnliche: 200).
            let found = base.map { index.similar(to: $0, synth: synth, filter: filter, limit: many ? 1000 : 200) }
                ?? index.search(text, synth: synth, filter: filter, limit: many ? Int.max : 500)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { [weak self] in
                    guard let self, self.searchGeneration == g else { return }
                    self.results = found
                }
            }
        }
    }

    func showSimilar() {
        guard let id = selection, catalog.sounds.indices.contains(id) else { return }
        similarBase = catalog.sounds[id]
        refresh()
    }

    func backToSearch() { similarBase = nil; refresh() }

    func resetFilter() { filter = SoundFilter() }

    /// Klick auf der Karte: wählen wie in der Liste.
    func pick(_ id: Int) { selection = id }

    private func choose(_ id: Int?) {
        guard let id, catalog.sounds.indices.contains(id) else { return }
        wanted = catalog.sounds[id]
        pump()
    }

    /// Nächsten Ladeauftrag starten, wenn keiner läuft.
    private func pump() {
        guard waiting == nil, let want = wanted, want.id != playing, let rack else { return }
        wanted = nil
        guard want.isLoadable else { status = "\(want.name): \(s.soundSearchOnlySearch)"; return }
        guard let data = catalog.loadData(for: want) else { status = s.soundSearchFailed(want.name); return }
        guard let token = rack.loadCatalogSound(want, data: data, into: channelID) else {
            status = s.soundSearchNotInstalled(want.synth); return
        }
        waiting = (token, want)
        status = s.soundSearchLoading
        waitGeneration += 1
        let g = waitGeneration
        // Sicherung: bleibt der Bericht aus (Kanal entfernt), geht es nach 10 s weiter.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, self.waitGeneration == g, self.waiting != nil else { return }
            self.waiting = nil; self.status = ""; self.pump()
        }
    }

    private func report(_ r: AssistantSoundReport) {
        guard let w = waiting, r.token == w.token else { return }
        waiting = nil
        if r.catalogSound != nil { playing = w.sound.id; status = s.soundSearchLoaded(w.sound.name) }
        else { status = s.soundSearchFailed(w.sound.name) }
        if onlyThisSynth { refresh() }                 // anderes Plug-in auf dem Kanal: Liste folgt
        pump()
    }
}

struct SoundBrowserView: View {
    @ObservedObject var model: SoundBrowserModel
    @ObservedObject var catalog: SoundCatalog
    let s: Str
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField(s.soundSearchPlaceholder, text: $model.query)
                    .textFieldStyle(.roundedBorder)
                Picker("", selection: $model.onlyThisSynth) {
                    Text(model.channelSynth.map { "\(s.soundSearchThisSynth) (\($0))" } ?? s.soundSearchThisSynth).tag(true)
                    Text(s.soundSearchAllSynths).tag(false)
                }
                .labelsHidden()
                .frame(width: 170)
            }
            SoundFilterView(model: model, s: s, hasValues: catalog.sounds.contains { $0.values != nil })
            if let base = model.similarBase {
                HStack {
                    Text(s.soundSearchSimilarTo(base.name)).font(.caption.weight(.semibold))
                    Spacer()
                    Button(s.soundSearchBack) { model.backToSearch() }.controlSize(.small)
                }
            }
            if !catalog.isLoaded {
                Text(s.soundSearchLoading).foregroundColor(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !catalog.isAvailable {
                Text(s.soundSearchNoCatalog).foregroundColor(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.showMap && catalog.hasMap {
                SoundMapView(model: model, sounds: catalog.sounds, s: s)
            } else if model.results.isEmpty {
                Text(s.soundSearchNoResults).foregroundColor(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.results, selection: $model.selection) { sound in
                    SoundBrowserRow(sound: sound, s: s).tag(sound.id)
                }
                .listStyle(.inset)
            }
            HStack(spacing: 8) {
                Text(model.status.isEmpty ? s.soundSearchCount(model.results.count) : model.status)
                    .font(.caption).foregroundColor(.secondary).lineLimit(1)
                Spacer()
                if catalog.hasMap {
                    Picker("", selection: $model.showMap) {
                        Text(s.soundSearchList).tag(false)
                        Text(s.soundSearchMap).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 130)
                }
                if catalog.hasPrints {
                    Button(s.soundSearchSimilar) { model.showSimilar() }
                        .controlSize(.small)
                        .disabled(model.selection == nil)
                }
                Button(s.soundSearchDone) { close() }
                    .controlSize(.small)
                    .keyboardShortcut(.defaultAction)
            }
            Text(model.showMap && catalog.hasMap ? s.soundSearchMapHint : s.soundSearchHint).font(.caption2).foregroundColor(.secondary)
        }
        .padding(12)
        .frame(minWidth: 460, minHeight: 520)
    }
}

private struct SoundBrowserRow: View {
    let sound: CatalogSound
    let s: Str

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                Text(sound.name).font(.system(size: 12, weight: .semibold))
                Text(sound.synth).font(.system(size: 11)).foregroundColor(.secondary)
                if !sound.isLoadable { Text(s.soundSearchOnlySearch).font(.system(size: 10)).foregroundColor(.orange) }
            }
            let about = (sound.groups + sound.traits.filter { !sound.structure.contains($0) }).joined(separator: " · ")
            Text(about.isEmpty ? sound.source : about + "   " + sound.source)
                .font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1)
            if !sound.structure.isEmpty {
                Text(sound.structure.joined(separator: " · "))
                    .font(.system(size: 10)).foregroundColor(.secondary.opacity(0.8)).lineLimit(1)
            }
        }
        .padding(.vertical, 1)
    }
}

/// Ein Fenster für die Klangsuche; öffnet sich neu für den gewählten Kanal.
@MainActor
final class SoundBrowserPanel: NSObject, NSWindowDelegate {
    static let shared = SoundBrowserPanel()
    private var panel: NSPanel?
    private(set) var model: SoundBrowserModel?

    func open(rack: InstrumentRack, channelID: UUID, channelName: String, s: Str, catalog: SoundCatalog = .shared) {
        let m = SoundBrowserModel(rack: rack, channelID: channelID, catalog: catalog, s: s)
        model = m
        let view = SoundBrowserView(model: m, catalog: catalog, s: s, close: { [weak self] in self?.close() })
        let host = NSHostingView(rootView: view)
        let p = panel ?? {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 720),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
            p.isFloatingPanel = true
            p.hidesOnDeactivate = true
            p.isReleasedWhenClosed = false
            p.delegate = self
            p.setFrameAutosaveName("FoFSoundBrowser")
            if p.frame.origin == .zero { p.center() }
            return p
        }()
        p.title = "\(s.soundSearchTitle) — \(channelName)"
        p.contentView = host
        panel = p
        p.makeKeyAndOrderFront(nil)
    }

    func close() { panel?.orderOut(nil); model = nil }

    func windowWillClose(_ notification: Notification) { model = nil }
}

// MARK: - Schieber (v1.20.146)

/// Sechs Bereichsschieber über die gemessenen Werte; zugeklappt nur eine Zeile.
struct SoundFilterView: View {
    @ObservedObject var model: SoundBrowserModel
    let s: Str
    let hasValues: Bool
    @AppStorage("soundBrowserFilterOpen") private var open = true

    var body: some View {
        if hasValues {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Button { open.toggle() } label: {
                        Label(s.soundFilterTitle, systemImage: open ? "chevron.down" : "chevron.right")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    if model.filter.isActive {
                        Button(s.soundFilterReset) { model.resetFilter() }.controlSize(.small)
                    }
                }
                if open {
                    ForEach(SoundValue.allCases, id: \.rawValue) { k in
                        HStack(spacing: 6) {
                            Text(s.soundValueLow(k)).font(.caption2).foregroundColor(.secondary)
                                .frame(width: 62, alignment: .trailing)
                            RangeSlider(range: Binding(get: { model.filter[k] }, set: { model.filter[k] = $0 }))
                                .frame(height: 16)
                            Text(s.soundValueHigh(k)).font(.caption2).foregroundColor(.secondary)
                                .frame(width: 62, alignment: .leading)
                        }
                        .help(s.soundValueHelp(k))
                    }
                }
            }
        }
    }
}

/// Schieber mit zwei Griffen (von–bis), Schritte von 5 %.
struct RangeSlider: View {
    @Binding var range: ClosedRange<Float>
    private let knob: CGFloat = 12

    var body: some View {
        GeometryReader { g in
            let w = max(g.size.width - knob, 1)
            let x0 = CGFloat(range.lowerBound) * w, x1 = CGFloat(range.upperBound) * w
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.25)).frame(height: 4).padding(.horizontal, knob / 2)
                Capsule().fill(range == 0...1 ? Color.secondary.opacity(0.5) : Color.accentColor)
                    .frame(width: max(x1 - x0, 2), height: 4).offset(x: x0 + knob / 2)
                thumb.offset(x: x0).gesture(drag(w) { v in range = min(v, range.upperBound)...range.upperBound })
                thumb.offset(x: x1).gesture(drag(w) { v in range = range.lowerBound...max(v, range.lowerBound) })
            }
            .frame(height: g.size.height)
            .coordinateSpace(name: "range")
        }
    }

    private var thumb: some View {
        Circle().fill(Color.white).frame(width: knob, height: knob)
            .shadow(color: .black.opacity(0.3), radius: 1)
            .contentShape(Rectangle().inset(by: -4))
    }

    private func drag(_ w: CGFloat, _ set: @escaping (Float) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("range"))
            .onChanged { g in set(Float((min(max((g.location.x - knob / 2) / w, 0), 1) * 20).rounded() / 20)) }
    }
}

// MARK: - Klangkarte (v1.20.146)

/// Alle Klänge mit Platz auf der Karte; Treffer der Suche und Schieber farbig nach Gruppe, die übrigen
/// grau. Klick wählt den nächsten Treffer (lädt ihn wie in der Liste), Ziehen verschiebt, Zwei-Finger-
/// Zoomen oder +/− vergrößert.
struct SoundMapView: View {
    @ObservedObject var model: SoundBrowserModel
    let sounds: [CatalogSound]
    let s: Str
    @State private var pinch: CGFloat = 1
    @State private var pan: CGSize = .zero

    static let colors: [String: Color] = [
        "Lead": Color(red: 0.90, green: 0.31, blue: 0.24), "Bass": Color(red: 0.24, green: 0.47, blue: 0.90),
        "Pad": Color(red: 0.31, green: 0.78, blue: 0.47), "Atmosphäre": Color(red: 0.16, green: 0.67, blue: 0.67),
        "Arp/Sequenz": Color(red: 0.94, green: 0.71, blue: 0.16), "Effekt": Color(red: 0.67, green: 0.35, blue: 0.86),
        "Drums": Color(white: 0.94), "Pluck": Color(red: 0.94, green: 0.47, blue: 0.78),
        "Keys": Color(red: 0.71, green: 0.55, blue: 0.35), "Orgel": Color(red: 0.62, green: 0.40, blue: 0.20),
        "Streicher": Color(red: 0.47, green: 0.86, blue: 0.24), "Bläser": Color(red: 0.98, green: 0.55, blue: 0.16),
        "Stimme": Color(red: 0.78, green: 0.78, blue: 0.35), "Glocke": Color(red: 0.59, green: 0.78, blue: 0.98),
    ]
    static let other = Color(white: 0.55)

    private var zoom: CGFloat { model.mapZoom * pinch }
    private var offset: CGSize { CGSize(width: model.mapOffset.width + pan.width, height: model.mapOffset.height + pan.height) }

    private func place(_ p: SIMD2<Float>, in size: CGSize) -> CGPoint {
        let side = min(size.width, size.height) - 16
        return CGPoint(x: size.width / 2 + (CGFloat(p.x) - 0.5) * side * zoom + offset.width,
                       y: size.height / 2 - (CGFloat(p.y) - 0.5) * side * zoom + offset.height)
    }

    var body: some View {
        let hits = Set(model.results.map(\.id))
        GeometryReader { g in
            ZStack(alignment: .topTrailing) {
                Canvas { ctx, size in
                    var grey = Path(); var groups: [String: Path] = [:]
                    let r: CGFloat = zoom > 3 ? 3 : 2
                    for snd in sounds {
                        guard let p = snd.mapPoint else { continue }
                        let c = place(p, in: size)
                        guard c.x > -4, c.y > -4, c.x < size.width + 4, c.y < size.height + 4 else { continue }
                        if hits.contains(snd.id) {
                            let rr = r + 0.6
                            groups[snd.groups.first ?? "", default: Path()].addEllipse(in: CGRect(x: c.x - rr, y: c.y - rr, width: 2 * rr, height: 2 * rr))
                        } else {
                            grey.addRect(CGRect(x: c.x - 0.75, y: c.y - 0.75, width: 1.5, height: 1.5))
                        }
                    }
                    ctx.fill(grey, with: .color(Color.secondary.opacity(0.35)))
                    for (k, path) in groups { ctx.fill(path, with: .color(Self.colors[k] ?? Self.other)) }
                    if let id = model.selection, sounds.indices.contains(id), let p = sounds[id].mapPoint {
                        let c = place(p, in: size)
                        ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 7, y: c.y - 7, width: 14, height: 14)), with: .color(.white), lineWidth: 2)
                        let label = ctx.resolve(Text("\(sounds[id].name)  \(sounds[id].synth)").font(.caption.weight(.semibold)).foregroundColor(.white))
                        ctx.draw(label, at: CGPoint(x: c.x + 10, y: c.y - 10), anchor: .leading)
                    }
                }
                .background(Color.black.opacity(0.85))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in pan = v.translation }
                    .onEnded { v in
                        if abs(v.translation.width) < 3 && abs(v.translation.height) < 3 {
                            pan = .zero; tap(v.startLocation, size: g.size, hits: hits)
                        } else {
                            model.mapOffset.width += v.translation.width; model.mapOffset.height += v.translation.height; pan = .zero
                        }
                    })
                .simultaneousGesture(MagnificationGesture()
                    .onChanged { pinch = $0 }
                    .onEnded { v in model.mapZoom = min(max(model.mapZoom * v, 1), 40); pinch = 1 })
                HStack(spacing: 4) {
                    Button { zoomBy(1.5) } label: { Image(systemName: "plus.magnifyingglass") }
                    Button { zoomBy(1 / 1.5) } label: { Image(systemName: "minus.magnifyingglass") }
                    Button { model.mapZoom = 1; model.mapOffset = .zero } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                        .help(s.soundMapFit)
                }
                .controlSize(.small)
                .padding(6)
            }
            .overlay(alignment: .bottomLeading) { legend.padding(6) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func zoomBy(_ f: CGFloat) {
        let z = min(max(model.mapZoom * f, 1), 40)
        let k = z / model.mapZoom
        model.mapOffset = CGSize(width: model.mapOffset.width * k, height: model.mapOffset.height * k)
        model.mapZoom = z
    }

    /// Nächster Treffer im Umkreis von 10 Punkten.
    private func tap(_ at: CGPoint, size: CGSize, hits: Set<Int>) {
        var best: (CGFloat, Int)?
        for snd in sounds where hits.contains(snd.id) {
            guard let p = snd.mapPoint else { continue }
            let c = place(p, in: size)
            let d = hypot(c.x - at.x, c.y - at.y)
            if d < 10, best == nil || d < best!.0 { best = (d, snd.id) }
        }
        if let id = best?.1 { model.pick(id) }
    }

    private var legend: some View {
        let shown = Array(Set(model.results.compactMap { $0.groups.first })).sorted()
        return HStack(spacing: 8) {
            ForEach(shown.prefix(15), id: \.self) { k in
                HStack(spacing: 3) {
                    Circle().fill(Self.colors[k] ?? Self.other).frame(width: 7, height: 7)
                    Text(s.soundGroupName(k)).font(.system(size: 9)).foregroundColor(.white.opacity(0.85))
                }
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.5)))
    }
}
