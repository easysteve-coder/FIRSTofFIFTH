import SwiftUI
import Combine

/// Darstellung und Steuerleiste verwenden dieselben Aktionen, Sperren und Beschriftungen.
struct AreaControls: View {
    @ObservedObject var state: WorkspaceState
    let menu: Bool
    @AppStorage("showMixer") private var mixer = false
    @AppStorage(MixerWindowController.detachedKey) private var detached = false
    @AppStorage("showAssistant") private var assistant = false
    @AppStorage("showTooltips") private var tips = true
    @AppStorage("appLanguage") private var lang = "en"
    private var s: Str { Str(lang) }
    private var docked: Bool { mixer && !detached }

    var body: some View {
        let _ = LayoutDiag.mark() ? Self._printChanges() : ()
        Group {
            control("Arrangement", "rectangle.split.3x1", "g", state.showsArrangement,
                    state.canToggle(.arrangement, docked: docked)) { state.toggle(.arrangement, docked: docked) }
            control(s.patternArea, "square.grid.3x3", "e", state.showsEditor,
                    state.canToggle(.editor, docked: docked)) { state.toggle(.editor, docked: docked) }
            if menu {
                mixerButton
            } else {
                mixerButton.contextMenu {
                    Button(detached ? s.mixerDockBack : s.mixerOwnWindow) {
                        state.restoreWorkArea()
                        detached.toggle()
                        mixer = true
                    }
                }
            }
            control(s.assistantTitle, "bubble.left.and.bubble.right", nil, assistant && mixer, true) {
                assistant = !(assistant && mixer)
                mixer = true
            }
        }
    }

    private var mixerButton: some View {
        control(s.mixerWindowTitle, "slider.vertical.3", "x", mixer, state.layout != .mixer) {
            mixer.toggle()
        }
    }

    @ViewBuilder private func control(_ name: String, _ symbol: String, _ key: Character?,
                                      _ visible: Bool, _ enabled: Bool, action: @escaping () -> Void) -> some View {
        let title = s.areaAction(name, visible: visible)
        if menu {
            let item = Button(title) {
                if let event = NSApp.currentEvent, event.type == .keyDown {
                    // Ein Menü-Kürzel darf beim Schreiben im Chat oder beim Umbenennen kein Panel schließen.
                    if let key, event.charactersIgnoringModifiers?.lowercased() == String(key),
                       let text = NSApp.keyWindow?.firstResponder as? NSTextView, text.isEditable {
                        text.interpretKeyEvents([event])
                        return
                    }
                    if event.isARepeat { return }
                }
                action()
            }.disabled(!enabled)
            if let key { item.keyboardShortcut(KeyEquivalent(key), modifiers: []) }
            else { item }
        } else {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: 15))
                    .foregroundColor(visible ? VintageTheme.textAmber : VintageTheme.textSecondary)
                    .frame(width: 28, height: 36)
                    .background(RoundedRectangle(cornerRadius: 5).fill(VintageTheme.amber.opacity(visible ? 0.12 : 0)))
            }
            .buttonStyle(.fullArea)
            .disabled(!enabled)
            .help(tips ? title + (key.map { "  " + String($0).uppercased() } ?? "") : "")
            .accessibilityLabel(title)
            .accessibilityAddTraits(visible ? .isSelected : [])
        }
    }
}

struct DockLayout<Content: View>: View {
    @ObservedObject var state: WorkspaceState
    @ViewBuilder var content: () -> Content
    @AppStorage("showMixer") private var mixer = false
    @AppStorage(MixerWindowController.detachedKey) private var detached = false
    @AppStorage("mixerDockHeight") private var height = Double(MixerDock.maxHeight)
    @AppStorage("appLanguage") private var lang = "en"
    @EnvironmentObject private var viewport: ViewportController

    var body: some View {
        let _ = LayoutDiag.mark() ? Self._printChanges() : ()
        GeometryReader { geo in
            let only = state.layout == .mixer
            let maximum = Self.dockLimit(total: geo.size.height, split: state.layout == .split)
            let limits = min(140, maximum)...maximum
            VStack(spacing: 0) {
                if !only { content().frame(maxHeight: .infinity) }
                if only || (mixer && !detached) {
                    if !only {
                        SplitGrip(value: $height, limits: limits, standard: MixerDock.maxHeight,
                                  label: Str(lang).dockDivider, workspace: state)
                    }
                    let h = only ? Double(geo.size.height) : SplitGrip.clamp(height, limits)
                    // Auch im kleinen Fenster bleiben Fader und Ausgänge erreichbar.
                    ScrollView(.vertical, showsIndicators: h < MixerDock.minHeight) {
                        MixerDock(fillsWindow: true).frame(height: max(h, MixerDock.minHeight))
                    }
                    .frame(height: h)
                }
            }
            .onValueChange(of: only, initial: true) { active in
                if active {
                    viewport.viewportHidden()
                    state.lanesTakeScroll = false
                    if detached { state.restoreWorkArea() } else { mixer = true }
                }
            }
        }
        .frame(minHeight: mixer && !detached && state.layout == .split ? Self.splitMinimum + 140 + SplitGrip.thickness : 0)
    }

    private typealias Split = WorkspaceSwitch<EmptyView, EmptyView>
    static var splitMinimum: Double { Split.arrangementMin + Split.editorMin + Split.handle }
    static func dockLimit(total: Double, split: Bool) -> Double {
        max(0, total - (split ? splitMinimum : Split.editorMin) - SplitGrip.thickness)
    }
}

/// Maße in Punkten. Der Startwert ist stets die tatsächlich angezeigte Größe.
struct SplitGrip: View {
    static let thickness: Double = 7
    @Binding var value: Double
    let limits: ClosedRange<Double>
    let standard: Double
    let label: String
    var vertical = false
    var leading = false
    var step: Double = 12
    var workspace: WorkspaceState? = nil
    var describe: (Double) -> String = { "\(Int($0.rounded())) pt" }
    @State private var start: Double?
    @FocusState private var focused: Bool
    @State private var id = UUID()

    static func clamp(_ x: Double, _ range: ClosedRange<Double>) -> Double {
        min(range.upperBound, max(range.lowerBound, x))
    }
    static func adjusted(_ value: Double, by delta: Double, limits: ClosedRange<Double>) -> Double {
        clamp(clamp(value, limits) + delta, limits)
    }
    private func adjust(_ delta: Double) { value = Self.adjusted(value, by: delta, limits: limits) }
    private var current: Double { Self.clamp(value, limits) }
    private func set(_ x: Double) { value = Self.clamp(x, limits) }
    private func release() {
        if workspace?.dividerOwner == id { workspace?.dividerOwner = nil }
    }

    var body: some View {
        let _ = LayoutDiag.mark() ? Self._printChanges() : ()
        Rectangle().fill(VintageTheme.panelBorder)
            .frame(width: vertical ? Self.thickness : nil, height: vertical ? nil : Self.thickness)
            .overlay(Capsule().fill(VintageTheme.textSecondary.opacity(0.7))
                .frame(width: vertical ? 3 : 36, height: vertical ? 36 : 3))
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { (vertical ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).push() }
                else { NSCursor.pop() }
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    let base = start ?? current
                    start = base
                    focused = true
                    let delta = vertical ? drag.translation.width : drag.translation.height
                    set(base + (leading ? delta : -delta))
                }.onEnded { _ in start = nil })
            .onTapGesture(count: 2) { focused = true; set(standard) }
            .onTapGesture { focused = true }
            .focusable()
            .focused($focused)
            .onChange(of: focused) { active in
                if active { workspace?.dividerOwner = id } else { release() }
            }
            .onReceive(workspace?.$dividerOwner.dropFirst().eraseToAnyPublisher() ?? Empty<UUID?, Never>().eraseToAnyPublisher()) { owner in
                if owner == nil && focused { focused = false }
            }
            .onDisappear { release() }
            .onMoveCommand { dir in
                let d = leading ? step : -step
                switch dir {
                case .up where !vertical, .left where vertical: adjust(-d)
                case .down where !vertical, .right where vertical: adjust(d)
                default: break
                }
            }
            .overlay(Rectangle().stroke(VintageTheme.amber).opacity(focused ? 1 : 0))
            .help(label)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue(describe(current))
            .accessibilityAdjustableAction { dir in adjust(dir == .increment ? step : -step) }
    }
}
