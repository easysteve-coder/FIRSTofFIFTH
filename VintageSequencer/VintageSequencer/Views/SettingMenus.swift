import AppKit
import AudioToolbox
import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

@MainActor
struct SettingMenus {
    let engine: SequencerEngine
    let id: UUID
    let s: Str

    private var rack: InstrumentRack { engine.rack }
    private var strips: URL? { FoFFolders.folder(.strips, german: s.de) }

    private func alert(_ text: String) {
        let alert = NSAlert()
        alert.messageText = text
        alert.runModal()
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() }
        catch SettingError.component { alert(s.presetMismatch) }
        catch SettingError.unavailable { alert(s.presetUnavailable) }
        catch SettingError.running { alert(s.channelOutputStop) }
        catch SettingError.output { alert(s.channelOutputFailed) }
        catch is SettingError { alert(s.presetInvalid) }
        catch is DecodingError { alert(s.presetInvalid) }
        catch { alert(error.localizedDescription) }
    }

    private func item(_ title: String, _ action: @escaping () throws -> Void) -> NSMenuItem {
        ClosureMenuItem(title: title, checked: false) { perform(action) }
    }

    private func branch(_ title: String, _ children: [NSMenuItem]) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        entry.submenu = .of(children)
        return entry
    }

    private func save(_ folder: URL?, ext: String, name: String, data: (String) throws -> Data) {
        perform {
            guard let folder else { throw SettingError.unavailable }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let panel = NSSavePanel()
            panel.directoryURL = folder
            panel.canCreateDirectories = true
            panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
            panel.nameFieldStringValue = safe(name) + "." + ext
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try data(url.deletingPathExtension().lastPathComponent).write(to: url, options: .atomic)
        }
    }

    private func files(_ folder: URL, ext: String, load: @escaping (URL) throws -> Void) -> [NSMenuItem] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                                  options: .skipsHiddenFiles)) ?? []
        return urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .compactMap { url in
                guard let info = try? url.resourceValues(forKeys: keys), info.isSymbolicLink != true else { return nil }
                if info.isDirectory == true {
                    let children = files(url, ext: ext, load: load)
                    return children.isEmpty ? nil : branch(url.lastPathComponent, children)
                }
                guard info.isRegularFile == true, url.pathExtension.lowercased() == ext else { return nil }
                return item(url.deletingPathExtension().lastPathComponent) { try load(url) }
            }
    }

    private func browser(_ folders: [URL], ext: String, load: @escaping (URL) throws -> Void) -> [NSMenuItem] {
        var items = [item(s.presetFile) {
            let panel = NSOpenPanel()
            panel.directoryURL = folders.first
            panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
            if panel.runModal() == .OK, let url = panel.url { try load(url) }
        }]
        if let folder = folders.first {
            items.append(item(s.presetFolder) {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                NSWorkspace.shared.open(folder)
            })
        }
        for folder in folders {
            let children = files(folder, ext: ext, load: load)
            if !children.isEmpty { items += [.separator()] + children }
        }
        return items
    }

    func saveStrip() {
        save(strips, ext: "fofstrip", name: rack.channel(id)?.name ?? s.mixerChannel) { _ in
            try JSONEncoder().encode(ChannelStripSetting(rack: rack, id: id))
        }
    }

    func openStrip() {
        NSMenu.popUpAtMouse {
            .of(browser([strips].compactMap { $0 }, ext: "fofstrip") { url in
                let setting = try ChannelStripSetting.read(Data(contentsOf: url))
                let partial = setting.instrumentChannel && rack.channel(id)?.source.isInstrument == false
                let missing = try engine.loadStrip(setting, into: id)
                var notes = partial ? [s.stripPartial] : []
                if !missing.isEmpty { notes += [s.stripBusWarning, missing.joined(separator: ", ")] }
                if !notes.isEmpty { alert(notes.joined(separator: "\n")) }
            })
        }
    }

    private func safe(_ name: String) -> String {
        let part = name.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        return ["", ".", ".."].contains(part) ? "_" : part
    }

    private func folders(_ slot: PresetSlot) -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let component = AVAudioUnitComponentManager.shared().components(matching: slot.ref.componentDescription).first
        let name = component?.name ?? slot.ref.name
        let short = safe(name.components(separatedBy: ": ").last ?? name)
        let maker = safe(component?.manufacturerName ?? "_")
        let roots = [home.appendingPathComponent("Music/Audio Music Apps/Plug-In Settings"),
                     home.appendingPathComponent("Library/Audio/Presets").appendingPathComponent(maker)]
        return roots.flatMap { root in
            (short == safe(name) ? [short] : [short, safe(name)]).map { root.appendingPathComponent($0) }
        }
    }

    func savePreset(_ slot: PresetSlot) {
        save(folders(slot).first, ext: "aupreset", name: slot.ref.name) { name in
            try AUPreset.export(slot.state(rack), ref: slot.ref, name: name)
        }
    }

    func openPreset(_ slot: PresetSlot) {
        NSMenu.popUpAtMouse {
            var items = browser(folders(slot), ext: "aupreset") { url in
                try engine.loadPreset(Data(contentsOf: url), slot: slot)
            }
            if let au = slot.target(rack)?.unit?.auAudioUnit {
                for (title, presets) in [(s.presetFactory, au.factoryPresets ?? []), (s.presetUser, au.supportsUserPresets ? au.userPresets : [])] where !presets.isEmpty {
                    items.append(branch(title, presets.map { preset in
                        item(preset.name) {
                            try engine.changePreset(slot) { $0.auAudioUnit.currentPreset = preset }
                        }
                    }))
                }
            }
            return .of(items)
        }
    }

    func choices(_ slot: PresetSlot) -> [MixerSlotChoice] {
        [.init(id: "preset-save", title: s.auPresetSave, selected: false) { savePreset(slot) },
         .init(id: "preset-load", title: s.auPresetLoad + " ▸", selected: false) { openPreset(slot) }]
    }
}

extension View {
    @MainActor @ViewBuilder func presetContext(_ menus: SettingMenus, _ slot: PresetSlot?) -> some View {
        if let slot {
            contextMenu {
                Button(menus.s.auPresetSave) { menus.savePreset(slot) }
                Button(menus.s.auPresetLoad + " ▸") { menus.openPreset(slot) }
            }
        } else { self }
    }
}
