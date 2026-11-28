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
        searchGeneration += 1
        let g = searchGeneration
        DispatchQueue.global(qos: .userInitiated).async {
            let found = base.map { index.similar(to: $0, synth: synth, limit: 200) } ?? index.search(text, synth: synth, limit: 500)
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
                if catalog.hasPrints {
                    Button(s.soundSearchSimilar) { model.showSimilar() }
                        .controlSize(.small)
                        .disabled(model.selection == nil)
                }
                Button(s.soundSearchDone) { close() }
                    .controlSize(.small)
                    .keyboardShortcut(.defaultAction)
            }
            Text(s.soundSearchHint).font(.caption2).foregroundColor(.secondary)
        }
        .padding(12)
        .frame(minWidth: 460, minHeight: 420)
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
            let about = (sound.groups + sound.traits).joined(separator: " · ")
            Text(about.isEmpty ? sound.source : about + "   " + sound.source)
                .font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1)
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
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 560),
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
