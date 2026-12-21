import SwiftUI

/// Befehle für die gewählten Regionen (v1.20.447): im Menü „Region“ mit Tastenkürzeln (wie Logic: ⌘T, ⌘J, ⌘R) und im
/// Rechtsklick-Menü der Regionen. Im Rechtsklick wirken sie auf die Auswahl, wenn sie die angeklickte Region enthält,
/// sonst nur auf diese (Codex 162-1). Freigaben aus der wirksamen Auswahl ohne verschwundene Regionen (Codex 162-5).
struct RegionCommandItems: View {
    let engine: SequencerEngine
    @ObservedObject var selection: RegionSelectionState
    let s: Str
    var target: RegionTarget? = nil
    var shortcuts = false

    var body: some View {
        let n = engine.regionScope(target: target)?.ids.count ?? 0
        item(s.regionSplitAtStart, "t", enabled: n > 0) { engine.splitSelectedRegions(target: target) }
        item(s.regionJoin, "j", enabled: n >= 2) { engine.joinSelectedRegions(target: target) }
        item(s.regionRepeat, "r", enabled: n > 0) { engine.repeatSelectedRegions(target: target) }
        if !shortcuts {
            Divider()
            Button(s.regionCopy) { engine.selectTarget(target); engine.copySelectedRegions() }.disabled(n == 0)
            Button(s.regionCut) { engine.selectTarget(target); engine.cutSelectedRegions() }.disabled(n == 0)
            Button(s.regionPaste) { engine.pasteRegions(target: target) }.disabled(engine.pasteTarget(target) == nil)
        }
    }

    @ViewBuilder
    private func item(_ title: String, _ key: Character, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        if shortcuts {
            Button(title, action: action).keyboardShortcut(KeyEquivalent(key), modifiers: .command).disabled(!enabled)
        } else {
            Button(title, action: action).disabled(!enabled)
        }
    }
}

/// AppKit follow-up menu, like the MIDI output selector on macOS 12.
struct TakeCommandItems<R: TakeRegion>: View {
    let engine: SequencerEngine
    let target: RegionTarget
    let region: R
    let s: Str

    private func choices(_ takes: RegionTakes<R>) -> NSMenu {
        .of((0..<takes.count).map { i in
            ClosureMenuItem(title: s.takeNumber(i + 1), checked: i == takes.selected) {
                engine.changeTake(target, index: i, actionName: s.chooseTake)
            }
        })
    }

    /// Schmale Region (v1.20.483): nur „3/5“, ohne Abstand für den Griff; die Wahl bleibt anklickbar.
    @ViewBuilder var compactBadge: some View {
        if let takes = region.takes {
            MenuKey(menu: { choices(takes) }) {
                Text("\(takes.selected + 1)/\(takes.count)")
                    .font(VintageTheme.monoSmall)
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 2)
                    .frame(height: 16)
                    .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 3))
            }
            .help(s.chooseTake)
            .accessibilityLabel(s.chooseTake + " " + s.takeCounter(takes))
            .padding(.trailing, 2)
        }
    }

    @ViewBuilder var badge: some View {
        if let takes = region.takes {
            MenuKey(menu: { choices(takes) }) {
                Text(s.takeCounter(takes))
                    .font(VintageTheme.monoSmall)
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
                    .frame(height: 18)
                    .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 3))
            }
            .help(s.chooseTake)
            .padding(.trailing, 16)
        }
    }

    var body: some View {
        if let takes = region.takes {
            Button(s.chooseTake + " ▸") {
                NSMenu.popUpAtMouse { choices(takes) }
            }
            Button(s.deleteOtherTakes) {
                engine.changeTake(target, index: nil, actionName: s.deleteOtherTakes, expectedCount: takes.count)
            }
            Divider()
        }
    }
}
