import Foundation
import AVFoundation

// MARK: - Instrumente des KI-Assistenten (v1.20.70)
//
// Das Rezept kann Instrumentenkanäle mit einem installierten AU-Instrument belegen (neu oder
// bestehend) und den Klang einstellen: Werks-Preset und Parameter (0 … 1 des Parameterbereichs).
// Plug-in-Namen prüft der Compiler gegen die installierten Instrumente; Preset- und Parameternamen
// kennt FoF erst nach dem Laden — sie werden dann angewandt, was nicht passt, wird gemeldet.
// Nur Main (Anwenden) bzw. Main/Hintergrund (Planen), nie Tick- oder Audiopfad.

/// Ein Parameter, wie die KI ihn nennt, mit Wert 0 … 1 seines Bereichs.
struct AssistantSoundParameter: Equatable, Sendable {
    let name: String
    let value: Double
}

/// Klang eines Instruments: Werks-Preset, Klang aus dem Katalog und einzelne Parameter (alles optional).
struct AssistantSound: Equatable, Sendable {
    var preset: String?
    var parameters: [AssistantSoundParameter] = []
    /// Klang aus dem Klangkatalog (v1.20.75): Name und SysEx-Paket, das Part 1 des Plug-ins
    /// genau diesen Klang spielen lässt. Geht vor den Parametern an das Instrument.
    var catalogName: String?
    var sysex: Data?
    /// Oder der JUCE-Plug-in-Zustand des Katalogklangs (v1.20.148, `jucePluginState`), ersetzt den Klang
    /// vollständig; Parameter wirken danach.
    var pluginState: Data?
    /// Cardinal-Patch aus dem Rezept (v1.20.161), ersetzt den ganzen Patch des Kanals.
    var cardinal: CardinalPatch?
    /// Kennung für den Bericht: der Chat zeigt nur Berichte seiner eigenen Übernahmen (R26-06).
    var token = UUID()
    var isEmpty: Bool { preset == nil && parameters.isEmpty && sysex == nil && pluginState == nil && cardinal == nil }

    /// Katalogklang mit seinen Daten (SysEx oder Plug-in-Zustand, je nach Eintrag).
    mutating func setCatalog(_ s: CatalogSound, data: Data) {
        catalogName = s.name
        if s.loadsAsState { pluginState = data; sysex = nil } else { sysex = data; pluginState = nil }
    }
}

/// Belegung eines Kanals durch das Rezept.
struct AssistantInstrumentPlan: Equatable, Sendable {
    /// Bestehender Kanal oder die vorab vergebene Kennung des neuen.
    let channelID: UUID
    let channel: String
    let isNew: Bool
    let plugin: PluginRef
    /// Wie die KI das Instrument gewählt hat („Hersteller: Name“).
    let pluginLabel: String
    let sound: AssistantSound
    /// nil = Effektkette bleibt; sonst ersetzt diese Liste die Kette (ohne Klangzustand).
    var effects: [PluginRef]? = nil
    var effectLabels: [String] = []
}

/// Bus-Kanal des Rezepts (v1.20.160): bestehend (nach Namen) oder neu, optional mit Effektkette.
struct AssistantBusPlan: Equatable, Sendable {
    let channelID: UUID
    let name: String
    let isNew: Bool
    /// nil = Effektkette bleibt; sonst ersetzt diese Liste die Kette (ohne Klangzustand).
    var effects: [PluginRef]? = nil
    var effectLabels: [String] = []
}

/// Send des Rezepts (v1.20.160): Kanal → Bus mit Pegel (linear, 0 … `InstrumentRack.maxSendLevel`)
/// und Abgriff. Ein bestehender Send auf denselben Bus wird ersetzt, sonst kommt er dazu.
struct AssistantSendPlan: Equatable, Sendable {
    let channelID: UUID
    let channel: String
    let busID: UUID
    let bus: String
    let level: Float
    let pre: Bool
    var decibels: Double { level > 0 ? 20 * log10(Double(level)) : -96 }
}

/// Busse und Sends eines Rezepts (v1.20.160). Angewandt nach den Instrumentenbelegungen.
struct AssistantRouting: Equatable, Sendable {
    var busses: [AssistantBusPlan] = []
    var sends: [AssistantSendPlan] = []
    var isEmpty: Bool { busses.isEmpty && sends.isEmpty }

    /// Sends eines Kanals nach dem Rezept: gleicher Bus wird ersetzt, ein neuer kommt hinten dazu.
    /// nil = es wären mehr als `InstrumentRack.maxSendsPerChannel`.
    func sends(for channel: UUID, from existing: [ChannelSend]) -> [ChannelSend]? {
        var out = existing
        for s in sends where s.channelID == channel {
            let send = ChannelSend(bus: s.busID, level: s.level, pre: s.pre)
            if let i = out.firstIndex(where: { $0.bus == s.busID }) { out[i] = send } else { out.append(send) }
        }
        return out.count <= InstrumentRack.maxSendsPerChannel ? out : nil
    }
}

/// Was beim Einstellen des Klangs geklappt hat.
struct AssistantSoundReport: Equatable, Sendable {
    let channel: String
    var token: UUID?
    var preset: String?
    var missingPreset: String?
    /// Klang aus dem Katalog: angekommen bzw. nicht zugestellt (v1.20.75).
    var catalogSound: String?
    var failedCatalogSound: String?
    /// Cardinal-Patch angekommen bzw. nicht (v1.20.161).
    var cardinalPatch: Bool?
    /// Das Instrument des Kanals ließ sich nicht laden: der Klang wurde nicht angewandt (R27-02).
    var instrumentUnavailable = false
    var applied = 0
    var missingParameters: [String] = []
    var isClean: Bool { missingPreset == nil && missingParameters.isEmpty && failedCatalogSound == nil && !instrumentUnavailable && cardinalPatch != false }
}

enum AssistantSoundApplier {
    static func normalized(_ s: String) -> String {
        s.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Wendet den Klang auf eine geladene Einheit an: zuerst das Preset, dann die Parameter.
    static func apply(_ sound: AssistantSound, to au: AUAudioUnit, channel: String) -> AssistantSoundReport {
        var report = AssistantSoundReport(channel: channel)
        if let wanted = sound.preset {
            let presets = au.factoryPresets ?? []
            let key = normalized(wanted)
            // Nur ein eindeutiger Treffer (R26-05): genau der Name, sonst genau ein gleich geschriebener.
            let exact = presets.filter { $0.name == wanted }
            let loose = presets.filter { normalized($0.name) == key }
            if let p = exact.count == 1 ? exact[0] : (exact.isEmpty && loose.count == 1 ? loose[0] : nil) {
                au.currentPreset = p
                report.preset = au.currentPreset?.name ?? p.name
            } else {
                report.missingPreset = wanted
            }
        }
        if !sound.parameters.isEmpty {
            let all = (au.parameterTree?.allParameters ?? []).filter { $0.flags.contains(.flag_IsWritable) }
            for p in sound.parameters {
                let key = normalized(p.name)
                let exact = all.filter { $0.displayName == p.name }
                let loose = all.filter { normalized($0.displayName) == key || normalized($0.identifier) == key }
                guard let target = exact.count == 1 ? exact[0] : (exact.isEmpty && loose.count == 1 ? loose[0] : nil) else {
                    report.missingParameters.append(p.name); continue      // fehlt oder mehrdeutig
                }
                let v = Float(max(0, min(1, p.value)))
                target.value = target.minValue + v * (target.maxValue - target.minValue)
                report.applied += 1
            }
        }
        return report
    }

    /// Namen für die Anfrage: Werks-Presets und schreibbare Parameter einer geladenen Einheit (gekappt).
    static func presetNames(of au: AUAudioUnit) -> [String] {
        Array((au.factoryPresets ?? []).map(\.name).prefix(80))
    }
}
