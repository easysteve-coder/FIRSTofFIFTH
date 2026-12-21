import Combine
import AVFoundation
import Atomics
import SwiftUI

struct PluginSection {
    let path: [String]
    var parameters: [AUParameter]

    static func sections(_ tree: AUParameterTree?) -> [Self] {
        var result: [Self] = []
        func visit(_ nodes: [AUParameterNode], path: [String]) {
            for node in nodes {
                if let group = node as? AUParameterGroup {
                    visit(group.children, path: path + [group.displayName])
                } else if let p = node as? AUParameter, p.flags.contains(.flag_IsWritable),
                          p.minValue.isFinite, p.maxValue.isFinite, p.maxValue > p.minValue {
                    if result.last?.path != path { result.append(Self(path: path, parameters: [])) }
                    result[result.count - 1].parameters.append(p)
                }
            }
        }
        visit(tree?.children ?? [], path: [])
        return result
    }
}

struct PluginScale {
    let low: Double
    let high: Double
    let indexed: Bool

    init(_ p: AUParameter) {
        low = Double(p.minValue)
        high = Double(p.maxValue)
        indexed = p.unit == .indexed || p.unit == .boolean || !(p.valueStrings ?? []).isEmpty
    }

    func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return low }
        return min(high, max(low, indexed ? low + (value - low).rounded() : value))
    }

    func position(_ value: Double) -> Double { (clamp(value) - low) / (high - low) }
    func value(_ position: Double) -> Double { clamp(low + position * (high - low)) }
}

// One observer per visible control. The callback owns only an atomic flag, never a
// view or parameter. Main reads the latest value once per frame, even after a burst.
final class PluginControlValue: ObservableObject {
    let parameter: AUParameter
    let scale: PluginScale
    private let dirty = ManagedAtomic(false)
    private var token: AUParameterObserverToken?
    @Published private(set) var value: Double

    init(_ p: AUParameter) {
        parameter = p
        scale = PluginScale(p)
        value = scale.low
    }

    func start() {
        guard token == nil else { return }
        token = parameter.token(byAddingParameterObserver: { [dirty] _, _ in
            dirty.store(true, ordering: .releasing)
        })
        refresh()
    }

    func stop() {
        if let token { parameter.removeParameterObserver(token) }
        token = nil
    }

    deinit { stop() }

    func poll() {
        if dirty.exchange(false, ordering: .acquiring) { refresh() }
    }

    private func refresh() {
        guard parameter.flags.contains(.flag_IsReadable) else { return }
        let current = scale.clamp(Double(parameter.value))
        if current != value { value = current }
    }

    func write(_ proposed: Double) {
        guard let token, proposed.isFinite else { return }
        let next = Float(scale.clamp(proposed))
        guard Double(next) != value || !parameter.flags.contains(.flag_IsReadable) else { return }
        parameter.setValue(next, originator: token)
        value = Double(next)
    }

    // AUParameter has no default property. Query the AUv2 bridge only for a
    // representable global ID, and reject mismatched metadata.
    func defaultValue(_ unit: AudioUnit) -> Double? {
        guard let id = UInt32(exactly: parameter.address) else { return nil }
        var info = AudioUnitParameterInfo()
        var bytes = UInt32(MemoryLayout.size(ofValue: info))
        guard AudioUnitGetProperty(unit, kAudioUnitProperty_ParameterInfo, kAudioUnitScope_Global,
                                   id, &info, &bytes) == noErr else { return nil }
        defer {
            if info.flags.contains(.flag_CFNameRelease) {
                info.cfNameString?.release()
                info.unitName?.release()
            }
        }
        guard bytes == MemoryLayout<AudioUnitParameterInfo>.size, info.minValue == parameter.minValue,
              info.maxValue == parameter.maxValue, info.defaultValue.isFinite,
              (info.minValue...info.maxValue).contains(info.defaultValue) else { return nil }
        return Double(info.defaultValue)
    }
}

struct PluginControls: View {
    let unit: AVAudioUnit
    @AppStorage("appLanguage") private var language = "en"
    @State private var sections: [PluginSection] = []
    @State private var observation: NSKeyValueObservation?
    @State private var changed = ManagedAtomic(false)
    @State private var generation = UUID()
    private let ticks = Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()
    private var s: Str { Str(language) }

    private func reload() {
        sections = PluginSection.sections(unit.auAudioUnit.parameterTree)
        generation = UUID()
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 134), spacing: 8)], spacing: 8) {
                ForEach(sections.indices, id: \.self) { i in
                    let section = sections[i]
                    Section(header: Text(section.path.isEmpty ? s.auGeneral : section.path.joined(separator: " › "))
                        .font(.headline).foregroundColor(VintageTheme.textAmber)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)) {
                        ForEach(section.parameters, id: \.address) { p in
                            PluginTile(control: PluginControlValue(p), unit: unit, ticks: ticks, s: s)
                        }
                    }
                }
            }
            .id(generation)
            .padding(12)
        }
        .overlay { if sections.isEmpty { Text(s.auEmpty) } }
        .foregroundColor(VintageTheme.textPrimary)
        .background(VintageTheme.background)
        .frame(minWidth: 200, minHeight: 160)
        .onAppear {
            let flag = changed
            observation = unit.auAudioUnit.observe(\.parameterTree) { _, _ in
                flag.store(true, ordering: .releasing)
            }
            reload()
        }
        .onDisappear { observation = nil }
        .onReceive(ticks) { _ in
            if changed.exchange(false, ordering: .acquiring) { reload() }
        }
    }
}

private struct PluginTile: View {
    @StateObject var control: PluginControlValue
    let unit: AVAudioUnit
    let ticks: Publishers.Autoconnect<Timer.TimerPublisher>
    let s: Str
    @State private var drag: (y: CGFloat, position: Double)?
    @FocusState private var focused: Bool
    @State private var reset: Double?
    private var p: AUParameter { control.parameter }
    private var scale: PluginScale { control.scale }
    private var position: Double { scale.position(control.value) }

    private var display: String {
        var v = Float(control.value)
        let text = p.string(fromValue: &v)
        let number = text.isEmpty ? String(format: "%.5g", v) : text
        guard let suffix = p.unitName, !suffix.isEmpty, !number.localizedCaseInsensitiveContains(suffix),
              !number.contains(where: { $0.isLetter || $0 == "%" }) else { return number }
        return number + " " + suffix
    }

    var body: some View {
        VStack(spacing: 5) {
            Text(p.displayName).font(.system(size: 12, weight: .semibold))
                .lineLimit(2).multilineTextAlignment(.center).frame(height: 32)
            if p.unit == .boolean {
                let on = position >= 0.5
                Button { control.write(on ? scale.low : scale.high) } label: {
                    Text(s.auSwitch(on)).frame(maxWidth: .infinity).frame(height: 30)
                        .background(PlasticKeyBackground(tint: on ? VintageTheme.amber : nil,
                                                        tintStrength: 0.85, cornerRadius: 4, pressed: on))
                }
                .buttonStyle(.fullArea).accessibilityLabel(p.displayName).accessibilityValue(s.auSwitch(on))
            } else if let names = p.valueStrings, !names.isEmpty {
                let index = Int(exactly: (control.value - scale.low).rounded()) ?? -1
                let title = names.indices.contains(index) ? names[index] : display
                MenuKey(menu: {
                    .of(names.enumerated().compactMap { i, name in
                        let value = scale.low + Double(i)
                        guard value <= scale.high else { return nil }
                        return ClosureMenuItem(title: name, checked: i == index) { control.write(value) }
                    })
                }) {
                    HStack { Text(title).lineLimit(2); Image(systemName: "chevron.down") }
                        .frame(maxWidth: .infinity).frame(height: 40).background(VintageTheme.panelDark)
                }
                .accessibilityLabel(p.displayName).accessibilityValue(title)
            } else {
                knob
                Text(display).font(.system(size: 12, design: .monospaced))
                    .foregroundColor(VintageTheme.textAmber).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .padding(6).frame(maxWidth: .infinity).frame(height: 124)
        .background(RoundedRectangle(cornerRadius: 6).fill(VintageTheme.panel))
        .help(p.displayName)
        .onAppear { control.start() }
        .onDisappear { control.stop(); drag = nil }
        .onReceive(ticks) { _ in control.poll() }
    }

    private func step(_ direction: Double) {
        control.write(control.value + direction * (scale.indexed ? 1 : (scale.high - scale.low) / 100))
    }

    private var knob: some View {
        // KnobFace is drawing-only and disables hit testing.
        Circle().fill(VintageTheme.panelDark)
            .frame(width: 50, height: 50)
            .overlay {
                KnobFace(size: 44, indicatorDeg: -135 + position * 270, accent: VintageTheme.amber, dragging: drag != nil)
            }
            .overlay(Circle().stroke(focused ? VintageTheme.amber : VintageTheme.amberDim, lineWidth: 2))
            .contentShape(Circle())
            .focusable().focused($focused)
            .onMoveCommand { direction in
                step(direction == .up || direction == .right ? 1 : -1)
            }
            .gesture(DragGesture(minimumDistance: 1).onChanged { event in
                focused = true
                let previous = drag ?? (event.startLocation.y, position)
                let travel = NSEvent.modifierFlags.contains(.option) ? 1400.0 : 140.0
                let next = min(1, max(0, previous.1 + (previous.0 - event.location.y) / travel))
                drag = (event.location.y, next)
                control.write(scale.value(next))
            }.onEnded { _ in drag = nil })
            .onTapGesture(count: 2) { if let reset { control.write(reset) } }
            .onAppear { reset = control.defaultValue(unit.audioUnit) }
            .help([p.displayName, s.auFine, reset == nil ? nil : s.auReset].compactMap { $0 }.joined(separator: " · "))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(p.displayName).accessibilityValue(display)
            .accessibilityAdjustableAction { step($0 == .increment ? 1 : -1) }
    }
}
