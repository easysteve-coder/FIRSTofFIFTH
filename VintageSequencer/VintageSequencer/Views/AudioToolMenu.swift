import Combine
import SwiftUI
import AppKit

/// Der Katalog wird nach der Rückkehr aus Finder oder Terminal aktualisiert.
/// Das Regionsmenü liest weder Dateien noch beobachtet es den ganzen Sequencer.
final class AudioToolList: ObservableObject {
    static let shared = AudioToolList()
    @Published private(set) var tools: [ToolDescriptor] = []
    private var revision = 0
    private init() {
        NotificationCenter.default.addObserver(self, selector: #selector(refresh(_:)),
                                                name: NSApplication.didBecomeActiveNotification, object: nil)
        refresh()
    }
    @objc func refresh(_ notification: Notification? = nil) {
        revision &+= 1
        let request = revision, root = FoFFolders.root()
        DispatchQueue.global(qos: .userInitiated).async {
            let tools = ToolCatalog.scan(root: root).filter { $0.accepts.contains("audio") }
            DispatchQueue.main.async {
                guard self.revision == request, self.tools != tools else { return }
                self.tools = tools
            }
        }
    }
}

struct AudioToolMenu: View {
    let engine: SequencerEngine
    let s: Str
    @ObservedObject var selection: RegionSelectionState
    @ObservedObject private var catalog = AudioToolList.shared

    var body: some View {
        Menu(s.toolsMenu) {
            if selection.kind != .audio || selection.ids.count != 1 { Text(s.toolsSelectOne) }
            if catalog.tools.isEmpty { Text(s.toolsNone) }
            ForEach(catalog.tools) { tool in
                Button(tool.title(s)) {
                    guard let scope = engine.regionScope(), scope.kind == .audio,
                          scope.ids.count == 1, let id = scope.ids.first else { return }
                    guard engine.audioTools.contains(tool) else {
                        catalog.refresh()
                        engine.showTransportHint(s.toolFailed(s.toolMissing))
                        return
                    }
                    engine.runTool(tool, onRegion: id, track: scope.track)
                }.disabled(selection.kind != .audio || selection.ids.count != 1)
            }
            Divider()
            Button(s.toolsOpenFolder) { ToolSetup.openFolder() }
            Button(s.toolsSetup) { ToolSetup.show(s) }
        }
    }
}

enum ToolSetup {
    private static var window: NSWindow?
    static var folder: URL { FoFFolders.root().appendingPathComponent("Tools", isDirectory: true) }
    static func openFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
    static func show(_ s: Str) {
        AudioToolList.shared.refresh()
        let w = window ?? NSWindow(contentRect: NSRect(x: 0, y: 0, width: 530, height: 480),
                                   styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = s.toolsSetup
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: ToolSetupView(s: s))
        if window == nil { w.center() }
        window = w
        w.makeKeyAndOrderFront(nil)
    }
    static func installCommand(_ name: String, root: URL) -> String {
        let path = root.appendingPathComponent(name).path.replacingOccurrences(of: "'", with: "'\\''")
        return "cd '\(path)' && ./install.sh && ./test.sh"
    }
}

private struct ToolSetupView: View {
    let s: Str
    @ObservedObject private var catalog = AudioToolList.shared
    @State private var copied = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(s.toolSetupHelp).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(catalog.tools) { tool in
                        Label(tool.title(s), systemImage: "checkmark.circle").font(.headline)
                        Text(tool.detail(s)).foregroundColor(.secondary)
                    }
                    ForEach(["demucs", "drumsep", "drums2midi", "liveBPM"], id: \.self) { name in
                        let found = catalog.tools.first { $0.id.lowercased().hasSuffix("." + name.lowercased()) }
                        Divider()
                        Text(name + " · " + (found == nil ? s.toolMissing : s.toolDetected)).font(.headline)
                        Text(s.toolNeeds(name)).fixedSize(horizontal: false, vertical: true)
                        if name != "liveBPM" {
                            let command = ToolSetup.installCommand(found?.folder.lastPathComponent ?? name, root: found?.folder.deletingLastPathComponent() ?? ToolSetup.folder)
                            Text(command).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            Button(copied == name ? s.toolCopied : s.toolCopyCommand) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(command, forType: .string)
                                copied = name
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 10)
            }
            HStack {
                Button(s.toolsOpenFolder) { ToolSetup.openFolder() }
                Button(s.toolRefresh) { catalog.refresh(); copied = "" }
            }
        }.padding(18).frame(minWidth: 450, minHeight: 350)
    }
}
