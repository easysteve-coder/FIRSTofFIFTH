import SwiftUI
import UniformTypeIdentifiers

// MARK: - Dateien hineinziehen (v1.20.319)
//
// Die Ansichten nehmen Datei-URLs an und reichen sie mit der Lage in Pulsen an die Engine
// (`SequencerEngine+FileDrop`). Ablegen per SwiftUI-`onDrop` mit Ort (macOS 11+), wie auf der Loop-Spur (v1.20.33).

enum FileDrop {
    static let types = [UTType.fileURL]

    /// Datei-URLs aus den Anbietern laden (Reihenfolge wie gezogen), dann auf Main weiterreichen.
    static func load(_ providers: [NSItemProvider], _ done: @escaping ([URL]) -> Void) -> Bool {
        let files = providers.filter { $0.canLoadObject(ofClass: URL.self) }
        guard !files.isEmpty else { return false }
        final class Box: @unchecked Sendable { var urls: [URL?]; init(_ n: Int) { urls = Array(repeating: nil, count: n) } }
        let box = Box(files.count)
        let lock = NSLock()
        let group = DispatchGroup()
        for (i, p) in files.enumerated() {
            group.enter()
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                lock.lock(); box.urls[i] = url; lock.unlock()
                group.leave()
            }
        }
        group.notify(queue: .main) {
            let urls = box.urls.compactMap { $0 }.filter(\.isFileURL)
            if !urls.isEmpty { done(urls) }
        }
        return true
    }

    /// Bindung „diese Zeile ist Ablageziel“ für eine gemeinsame Zustandsvariable.
    static func targeted<ID: Equatable>(_ state: Binding<ID?>, _ id: ID) -> Binding<Bool> {
        Binding(get: { state.wrappedValue == id },
                set: { on in
                    if on { state.wrappedValue = id } else if state.wrappedValue == id { state.wrappedValue = nil }
                })
    }
}

/// Rahmen um ein Ablageziel, solange eine Datei darüber schwebt.
struct DropHighlight: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        content.overlay(
            RoundedRectangle(cornerRadius: 4)
                .stroke(VintageTheme.textAmber.opacity(active ? 0.9 : 0), lineWidth: 2)
                .allowsHitTesting(false)
        )
    }
}

/// Fläche unter der letzten Spur: abgelegte Dateien werden neue lineare Spuren an der Stelle des Zeigers.
struct NewTrackDropZone: View {
    let pointsPerPulse: CGFloat
    @EnvironmentObject private var engine: SequencerEngine
    @AppStorage("appLanguage") private var lang: String = "en"
    @State private var targeted = false

    static let height: CGFloat = 40

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .foregroundColor(targeted ? VintageTheme.textAmber : VintageTheme.panelBorder.opacity(0.7))
                .background(RoundedRectangle(cornerRadius: 5).fill(VintageTheme.textAmber.opacity(targeted ? 0.08 : 0)))
            Text(Str(lang).dropZoneLabel)
                .font(VintageTheme.monoSmall)
                .foregroundColor(targeted ? VintageTheme.textAmber : VintageTheme.textSecondary)
                .padding(.leading, 10)
        }
        .frame(height: Self.height)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onDrop(of: FileDrop.types, isTargeted: $targeted) { providers, loc in
            let pulse = Double(loc.x / max(0.0001, pointsPerPulse))
            let document = engine.rack.linear.document                 // Projekt beim Loslassen (R74-09)
            return FileDrop.load(providers) { urls in engine.dropFilesAsNewTracks(urls, atPulse: pulse, document: document) }
        }
    }
}
