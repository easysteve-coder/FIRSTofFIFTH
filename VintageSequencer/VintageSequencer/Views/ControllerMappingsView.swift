import SwiftUI
import AppKit

/// Fenster „Controller-Zuweisungen“ (v1.20.453): alle Zuweisungen mit Regler, Ziel, Verhalten, Werten und
/// Weiterreichen; Lernen, Bearbeiten, Löschen. Jede Änderung ist ein Undo-Schritt (`setChannelControls`).
@MainActor
final class ControllerWindowController: NSObject, NSWindowDelegate {
    static let shared = ControllerWindowController()
    private static let autosaveName = "FoFControllerWindow"
    private var window: NSWindow?

    func show(engine: SequencerEngine, lang: String) {
        let s = Str(lang)
        if let w = window { w.title = s.controllerWindowTitle; w.makeKeyAndOrderFront(nil); return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: ControllerMappingsView.minWidth + 60, height: 320),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.title = s.controllerWindowTitle
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: ControllerMappingsView(engine: engine, hub: engine.controllers)
            .environment(\.documentUndo, engine.documentUndo)
            .preferredColorScheme(.dark))
        w.contentMinSize = NSSize(width: ControllerMappingsView.minWidth, height: 200)   // alle Spalten sichtbar (Codex 166-11)
        w.delegate = self
        w.appearance = NSAppearance(named: .darkAqua)
        if !w.setFrameUsingName(Self.autosaveName) { w.center() }
        w.setFrameAutosaveName(Self.autosaveName)
        w.makeKeyAndOrderFront(nil)
        window = w
    }

    func windowWillClose(_ notification: Notification) {
        window?.contentView = nil
        window = nil
    }
}

struct ControllerMappingsView: View {
    @ObservedObject var engine: SequencerEngine
    @ObservedObject var hub: ControllerHub
    @AppStorage("appLanguage") private var lang: String = "en"
    private var s: Str { Str(lang) }
    /// Spalten 230 + 180 + 110 + 190 + 60 + 60, Abstände 5 × 8, Rand 2 × 12.
    static let minWidth: CGFloat = 230 + 180 + 110 + 190 + 60 + 60 + 40 + 24

    private var rows: [(key: ControlKey, channel: InstrumentChannelData, mapping: ControllerMapping)] {
        engine.rack.channels.flatMap { c in c.controls.map { (ControlKey(channel: c.id, id: $0.id), c, $0) } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button(hub.phase == .idle ? s.controllerLearn : s.controllerLearnStop) { engine.toggleControllerLearn() }
                    .buttonStyle(VintageSmallButtonStyle(isActive: hub.phase != .idle))
                Text(phaseText).font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textSecondary).lineLimit(2)
                Spacer(minLength: 0)
            }
            if let pedal = hub.projectPedal {
                HStack(spacing: 8) {
                    Text("\(s.looperPedalName) · CC \(pedal.cc)")
                        .font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textPrimary)
                    Button(s.controllerDelete) { engine.setLooperPedalUndoable(nil, nil, actionName: s.undoLooperPedal) }
                        .buttonStyle(VintageSmallButtonStyle(isActive: false))
                    Spacer(minLength: 0)
                }
            }
            if rows.isEmpty {
                Text(s.controllerEmpty).font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textDim)
                Spacer(minLength: 0)
            } else {
                header
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(rows, id: \.key) { r in
                            ControllerMappingRow(engine: engine, channel: r.channel, mapping: r.mapping,
                                                 resolved: hub.resolved.contains(r.key), s: s)
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(VintageTheme.panelDark)
    }

    private var phaseText: String {
        switch hub.phase {
        case .idle: return s.controllerLearnHelp
        case .parameter: return s.controllerLearnMoveParameter
        case .controller(let name): return s.controllerLearnPress(name)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(s.controllerColController).frame(width: 230, alignment: .leading)
            Text(s.controllerColTarget).frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
            Text(s.controllerColMode).frame(width: 110, alignment: .leading)
            Text(s.controllerColValues).frame(width: 190, alignment: .leading)
            Text(s.controllerColPass).frame(width: 60, alignment: .leading).help(s.controllerPassHelp)
            Spacer().frame(width: 60)
        }
        .font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textDim)
    }
}

private struct ControllerMappingRow: View {
    let engine: SequencerEngine
    let channel: InstrumentChannelData
    let mapping: ControllerMapping
    let resolved: Bool
    let s: Str

    private func set(_ change: (inout ControllerMapping) -> Void) {
        var m = mapping
        change(&m)
        engine.updateControl(m, in: channel.id)
    }

    var body: some View {
        let range = engine.controlRange(mapping, channel: channel.id)
        HStack(spacing: 8) {
            controllerCell.frame(width: 230, alignment: .leading)
            HStack(spacing: 4) {
                Text(engine.controlTargetText(mapping, channel: channel)).lineLimit(1).truncationMode(.middle)
                    .foregroundColor(resolved ? VintageTheme.textPrimary : VintageTheme.textDim)
                if !resolved { Text(s.controllerNoTarget).foregroundColor(.orange) }
            }
            .frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
            Picker("", selection: Binding(get: { mapping.mode }, set: { v in set { $0.mode = v } })) {
                ForEach(ControllerMode.allCases, id: \.self) { Text(s.controllerModeName($0)).tag($0) }
            }
            .labelsHidden().frame(width: 110)
            .accessibilityLabel(s.controllerColMode)
            valuesCell(range).frame(width: 190, alignment: .leading)
            Toggle("", isOn: Binding(get: { mapping.passThrough }, set: { v in set { $0.passThrough = v } }))
                .labelsHidden().frame(width: 60, alignment: .leading)
                .help(s.controllerPassHelp)
                .accessibilityLabel(s.controllerColPass)
            Button(s.controllerDelete) { engine.removeControl(mapping.id, in: channel.id) }
                .buttonStyle(VintageSmallButtonStyle(isActive: false)).frame(width: 60)
        }
        .font(VintageTheme.monoSmall)
        .padding(.vertical, 3)
    }

    private var controllerCell: some View {
        HStack(spacing: 4) {
            Text("CC").foregroundColor(VintageTheme.textSecondary)
            Stepper("\(mapping.cc)", value: Binding(get: { mapping.cc }, set: { v in set { $0.cc = min(127, max(0, v)) } }),
                    in: 0...127)
                .accessibilityLabel("CC")
            Picker("", selection: Binding(get: { mapping.midiChannel ?? 0 },
                                          set: { v in set { $0.midiChannel = v == 0 ? nil : v } })) {
                Text(s.controllerAllChannels).tag(0)
                ForEach(1...16, id: \.self) { Text("\($0)").tag($0) }
            }
            .labelsHidden().frame(width: 70)
            .accessibilityLabel(s.controllerChannel)
            Picker("", selection: Binding(get: { mapping.source ?? 0 }, set: { v in
                set { m in
                    m.source = v == 0 ? nil : v
                    m.sourceName = v == 0 ? nil : sources.first { $0.id == v }?.name
                }
            })) {
                Text(s.controllerAllSources).tag(Int32(0))
                ForEach(sources, id: \.id) { Text($0.name).tag($0.id) }
                if let u = mapping.source, !sources.contains(where: { $0.id == u }) {
                    Text(mapping.sourceName ?? "?").tag(u)
                }
            }
            .labelsHidden().frame(width: 90)
            .accessibilityLabel(s.controllerSource)
        }
    }

    /// Angeschlossene Eingänge mit dauerhafter Kennung.
    private var sources: [(id: Int32, name: String)] {
        let ids = SequencerEngine.uniqueIDs(engine.midi.inputs.map(\.ref))
        return engine.midi.inputs.compactMap { i in ids.first { $0.value == i.ref }.map { ($0.key, i.name) } }
    }

    @ViewBuilder
    private func valuesCell(_ range: (min: Float, max: Float, names: [String])?) -> some View {
        if mapping.mode == .button {
            Text("Max / Min").foregroundColor(VintageTheme.textSecondary)
        } else if let r = range {
            HStack(spacing: 4) {
                valueField("A", value: mapping.a, range: r) { v in set { $0.a = v } }
                valueField("B", value: mapping.b, range: r) { v in set { $0.b = v } }
            }
        } else {
            Text("\(Self.number(mapping.a)) / \(Self.number(mapping.b))").foregroundColor(VintageTheme.textDim)
        }
    }

    /// Auswahlparameter: Werte als Namen; sonst eine Zahl im Bereich des Parameters.
    @ViewBuilder
    private func valueField(_ label: String, value: Float, range r: (min: Float, max: Float, names: [String]),
                            set: @escaping (Float) -> Void) -> some View {
        if !r.names.isEmpty, Int(r.max - r.min) + 1 == r.names.count {
            Picker("", selection: Binding(get: { Int((value - r.min).rounded()) },
                                          set: { set(r.min + Float($0)) })) {
                ForEach(r.names.indices, id: \.self) { Text(r.names[$0]).tag($0) }
            }
            .labelsHidden().frame(width: 90)
            .accessibilityLabel(label)
        } else {
            ControllerNumberField(value: value, range: r.min...r.max, commit: set)
                .frame(width: 90)
                .accessibilityLabel(label)
        }
    }

    static func number(_ v: Float) -> String { String(format: v == v.rounded() ? "%.0f" : "%.2f", v) }
}

private struct ControllerNumberField: View {
    let value: Float
    let range: ClosedRange<Float>
    let commit: (Float) -> Void
    @State private var text = ""

    var body: some View {
        TextField("", text: $text, onCommit: {
            if let v = Float(text.replacingOccurrences(of: ",", with: ".")), v.isFinite {
                commit(min(range.upperBound, max(range.lowerBound, v)))
            }
            text = ControllerMappingRow.number(value)
        })
        .textFieldStyle(.roundedBorder)
        .onAppear { text = ControllerMappingRow.number(value) }
        .onValueChange(of: value, initial: false) { v in text = ControllerMappingRow.number(v) }
    }
}
