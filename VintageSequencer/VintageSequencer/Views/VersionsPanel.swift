import SwiftUI
import AppKit

// MARK: - Versionen (v1.20.78, Total Recall)
//
// Liste aller gesicherten Stände, neueste oben: Zeit, Anlass, Projekt. „Wiederherstellen“ sichert
// zuerst den jetzigen Stand und lädt dann den gewählten vollständig (Patterns, Song, Mixer,
// Instrumente mit Klang, Effekte). „Jetzt sichern“ legt den aktuellen Stand von Hand ab.

struct VersionsView: View {
    @ObservedObject var store: ProjectVersions
    let engine: SequencerEngine
    let s: Str
    @State private var selection: UUID?
    @State private var status = ""
    @State private var busy = false

    private static let time: DateFormatter = {
        let f = DateFormatter(); f.dateStyle = .short; f.timeStyle = .medium; return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.versions.isEmpty {
                Text(s.versionsEmpty).foregroundColor(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(store.versions, selection: $selection) { v in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(v.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Text("\(Self.time.string(from: v.date)) · \(v.project) · \(ByteCountFormatter.string(fromByteCount: Int64(v.bytes), countStyle: .file))")
                            .font(.system(size: 10)).foregroundColor(.secondary)
                    }
                    .tag(v.id)
                }
                .listStyle(.inset)
            }
            HStack(spacing: 8) {
                Text(status).font(.caption).foregroundColor(.secondary).lineLimit(2)
                Spacer()
                Button(s.versionsDelete) {
                    if let v = selected { store.remove(v); selection = nil }
                }
                .disabled(selected == nil || busy)
                Button(s.versionSaveNow) {
                    busy = true
                    engine.saveVersion(title: s.versionManual) { ok in
                        busy = false; status = ok ? s.versionSaved : s.versionFailed
                    }
                }
                .disabled(busy)
                Button(s.versionsRestore) {
                    guard let v = selected else { return }
                    busy = true
                    engine.restoreVersion(v) { ok in
                        busy = false
                        status = ok ? s.versionRestored(v.title) : (engine.lastErrorMessage ?? s.versionFailed)
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selected == nil || busy)
            }
            Text(s.versionsHint).font(.caption2).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(minWidth: 460, minHeight: 360)
    }

    private var selected: ProjectVersion? { store.versions.first { $0.id == selection } }
}

@MainActor
final class VersionsPanel: NSObject, NSWindowDelegate {
    static let shared = VersionsPanel()
    private var panel: NSPanel?

    func open(engine: SequencerEngine, s: Str) {
        let host = NSHostingView(rootView: VersionsView(store: engine.projectVersions, engine: engine, s: s))
        let p = panel ?? {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 460),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
            p.isFloatingPanel = true
            p.hidesOnDeactivate = true
            p.isReleasedWhenClosed = false
            p.delegate = self
            p.setFrameAutosaveName("FoFVersions")
            if p.frame.origin == .zero { p.center() }
            return p
        }()
        p.title = s.versionsTitle
        p.contentView = host
        panel = p
        p.makeKeyAndOrderFront(nil)
    }
}
