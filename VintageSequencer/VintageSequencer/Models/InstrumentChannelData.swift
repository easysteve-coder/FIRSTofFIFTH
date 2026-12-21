import Foundation
import AudioToolbox

// MARK: - PluginRef

/// Verweis auf ein Audio-Unit samt gespeichertem Klangzustand.
///
/// Identität ist das Tripel aus Typ, Subtyp und Hersteller. `name` ist nur Anzeige — er
/// bleibt lesbar, wenn das Plug-in auf diesem Rechner fehlt. `state` ist der vollständige
/// AU-Zustand (`fullState`) als binäre Property-List; er wird auch dann unverändert
/// weitergespeichert, wenn das Plug-in nicht geladen werden konnte.
struct PluginRef: Codable, Equatable {
    var type:         UInt32
    var subType:      UInt32
    var manufacturer: UInt32
    var name:         String
    var state:        Data?
    /// Effekt überbrückt (v1.13.1) bzw. Instrument ausgeschaltet (v1.13.5).
    var bypassed:     Bool = false
    /// Instanz eines Effekts in der Kette (v1.17.8, Codex A17-04): bleibt beim Umordnen gleich,
    /// CC-Ziele verweisen darauf. Optionaler Schlüssel `instance`; fehlt er (ältere Dateien),
    /// vergibt das Rack beim Laden eine neue. Instrumente tragen keine.
    var instance:     UUID? = nil
    /// Drum-Gruppen eines Apple-Sampler-Instruments aus EXS (v1.18.28): Sperrgruppe und
    /// One-Shot je Taste. Optionaler Schlüssel `drumMap`; fehlt er, wirkt nichts davon.
    var drumMap:      DrumMap? = nil

    var componentDescription: AudioComponentDescription {
        AudioComponentDescription(componentType: type, componentSubType: subType,
                                  componentManufacturer: manufacturer,
                                  componentFlags: 0, componentFlagsMask: 0)
    }

    init(description d: AudioComponentDescription, name: String, state: Data? = nil) {
        type = d.componentType; subType = d.componentSubType
        manufacturer = d.componentManufacturer
        self.name = name; self.state = state
    }

    // Eigener Decoder: später hinzugekommene Felder sind optional, damit ältere Projekte laden.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type         = try c.decode(UInt32.self, forKey: .type)
        subType      = try c.decode(UInt32.self, forKey: .subType)
        manufacturer = try c.decode(UInt32.self, forKey: .manufacturer)
        name         = try c.decode(String.self, forKey: .name)
        state        = try c.decodeIfPresent(Data.self, forKey: .state)
        bypassed     = try c.decodeIfPresent(Bool.self, forKey: .bypassed) ?? false
        instance     = try? c.decodeIfPresent(UUID.self, forKey: .instance)
        drumMap      = try? c.decodeIfPresent(DrumMap.self, forKey: .drumMap)
    }

    /// Kennung des Plug-ins als Text (Typ-Subtyp-Hersteller), z. B. für Parameterbindungen.
    var componentKey: String { "\(type)-\(subType)-\(manufacturer)" }

    /// Gleiches Plug-in (ohne Blick auf den Zustand)?
    func isSameComponent(as other: PluginRef) -> Bool {
        type == other.type && subType == other.subType && manufacturer == other.manufacturer
    }
}

// MARK: - ChannelSend

/// Send eines Kanals auf einen Bus-Kanal (v1.20.158): nach Fader und Panorama, Pegel linear
/// 0 … +6 dB. Format `{"bus":"<uuid>","level":0.5}`, beide Pflicht.
/// Pre-Fader (v1.20.159): optionaler Schlüssel `pre`, nur geschrieben, wenn wahr — der Send greift
/// vor Fader und Panorama ab; Stumm und Solo wirken weiter. Ältere Versionen lesen ihn als Post.
struct ChannelSend: Codable, Equatable {
    var bus: UUID
    var level: Float
    var pre: Bool = false
    init(bus: UUID, level: Float, pre: Bool = false) { self.bus = bus; self.level = level; self.pre = pre }

    private enum CodingKeys: String, CodingKey { case bus, level, pre }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bus = try c.decode(UUID.self, forKey: .bus)
        level = try c.decode(Float.self, forKey: .level)
        pre = (try? c.decodeIfPresent(Bool.self, forKey: .pre)) ?? false
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(bus, forKey: .bus)
        try c.encode(level, forKey: .level)
        if pre { try c.encode(true, forKey: .pre) }
    }
}

// MARK: - InstrumentChannelData

/// Ein Instrumentenkanal des Projekts: ein AU-Instrument, eine geordnete Kette von
/// AU-Effekten, Pegel und Panorama. Spuren verweisen per `TrackData.instrumentID` auf
/// einen Kanal; mehrere Spuren dürfen denselben Kanal spielen.
struct InstrumentChannelData: Codable, Identifiable, Equatable {
    var id:         UUID = UUID()
    var name:       String
    /// Genau eine Quelle (v1.16.0, Codex M4): AU-Instrument oder Loop-Spieler.
    var source:     ChannelSource = .instrument(nil)
    var effects:    [PluginRef] = []
    /// Linearer Gain 0 … +6 dB (≈ 1,995; bis v1.13.4: 0 … 1)
    var volume:     Float = 0.8
    /// −1 (links) … +1 (rechts)
    var pan:        Float = 0
    var isMuted:    Bool = false
    var isSoloed:   Bool = false
    /// Abtastrate, mit der das Instrument rendert (v1.18.9); nil = Rate des Ausgabegeräts.
    /// Ein Sampler, der selbst nur grob umrechnet, rendert so auf der Rate seiner Samples —
    /// die Engine rechnet hochwertig auf die Geräterate um. Optionaler Schlüssel `renderRate`.
    var renderRate: Double? = nil
    /// Eingefroren (v1.20.113): nach dem Laden friert FoF den Kanal wieder ein, sobald das
    /// Instrument bereit ist. Optionaler Schlüssel `frozen`, nur geschrieben, wenn gesetzt.
    var frozen: Bool? = nil
    /// Nur das Instrument eingefroren, die Effekte bleiben live (v1.20.156, wie Logic „Source Only“).
    /// Optionaler Schlüssel `freezeSource`, nur bei eingefrorenem Kanal geschrieben.
    var freezeSourceOnly: Bool? = nil
    static let renderRates: [Double] = [44_100, 48_000, 88_200, 96_000]
    /// Kanal-EQ (v1.18.11). Optionaler Schlüssel `eq`, nur geschrieben, wenn er von der
    /// Grundeinstellung abweicht; ältere Projekte laden mit neutralem EQ.
    var eq = ChannelEQ()
    /// Sends auf Bus-Kanäle (v1.20.158), höchstens `InstrumentRack.maxSendsPerChannel`, je Bus einer.
    /// Optionaler Schlüssel `sends`, nur geschrieben, wenn belegt; Busse selbst senden nicht.
    var sends: [ChannelSend] = []
    /// Hauptausgang hinter Panorama und Fader. nil = Summe.
    var out: UUID?

    func feeds(_ bus: UUID) -> Bool { out == bus || sends.contains { $0.bus == bus } }
    /// Hüllkurven über das Stück (v1.20.240, Etappe 6), je Ziel höchstens eine, höchstens `maxAutomationLanes`.
    /// Optionaler Schlüssel `automation`, nur geschrieben, wenn belegt. Ältere Versionen ignorieren ihn (und verlieren
    /// ihn beim erneuten Speichern). MIDI-CC-Kurven (B3, v1.20.385) stehen in derselben Liste, werden aber unter dem
    /// eigenen Schlüssel `ccAutomation` gespeichert: ältere Versionen ignorieren ihn und laden das Projekt ohne sie
    /// (Entscheid Stephan 16.12.2026); unter `automation` ließe ihr Ziel `cc` die ganze Datei scheitern.
    var automation: [AutomationLane] = []
    static let maxAutomationLanes = 32
    /// Controller-Zuweisungen (v1.20.453): eingehende Regler steuern Parameter der Plug-ins dieses Kanals live.
    /// Optionaler Schlüssel `controls`, nur geschrieben, wenn belegt; ältere Versionen ignorieren ihn.
    var controls: [ControllerMapping] = []
    /// Altdateien ab v1.20.458. Beim Laden in das Projektpedal überführt. Optionaler Schlüssel `looperPedal`; ältere Versionen ignorieren ihn.
    var looperPedal: LooperPedal? = nil

    /// Hüllkurve eines Ziels (nil = keine).
    func automationLane(_ target: AutomationTarget) -> AutomationLane? { automation.first { $0.target.same(as: target) } }
    /// Ziele im Kanalzug (v1.20.247): Lautstärke, Panorama, je Send der Bus, dazu Hüllkurven früherer Sends.
    var mixerTargets: [AutomationTarget] {
        var buses = sends.map(\.bus)
        for l in automation { if let b = l.target.sendBus, !buses.contains(b) { buses.append(b) } }
        return AutomationTarget.stageTargets + buses.map { .send(bus: $0) }
    }

    init(name: String, source: ChannelSource = .instrument(nil)) {
        self.name = name; self.source = source
    }

    /// Instrument eines Instrumentenkanals (nil bei Loop-Kanälen). Setzen wirkt nur auf
    /// Instrumentenkanälen — ein Loop-Kanal bekommt kein Instrument.
    var instrument: PluginRef? {
        get { if case .instrument(let r) = source { return r } else { return nil } }
        set { if case .instrument = source { source = .instrument(newValue) } }
    }
    /// Einstellungen eines Audio-Loop-Kanals (nil bei Instrumentenkanälen). Setzen wirkt nur
    /// auf Loop-Kanälen; die Quelle wechselt nie über diesen Weg.
    var audioLoop: AudioLoopSettings? {
        get { if case .audioLoop(let s) = source { return s } else { return nil } }
        set { if case .audioLoop = source, let s = newValue { source = .audioLoop(s) } }
    }
    /// Eingang eines Aux-Kanals (nil bei anderen Kanälen, v1.19.0). Setzen wirkt nur auf Aux.
    var auxInput: AuxInput? {
        get { if case .aux(let a) = source { return a } else { return nil } }
        set { if case .aux = source, let a = newValue { source = .aux(a) } }
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, source, effects, volume, pan, isMuted, isSoloed, renderRate, eq, frozen
        case freezeSourceOnly = "freezeSource"
        case out, sends, automation, ccAutomation, parameterAutomation, controls, looperPedal
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(name, forKey: .name)
        try c.encode(source, forKey: .source); try c.encode(effects, forKey: .effects)
        try c.encode(volume, forKey: .volume); try c.encode(pan, forKey: .pan)
        try c.encode(isMuted, forKey: .isMuted); try c.encode(isSoloed, forKey: .isSoloed)
        if !source.isAux { try c.encodeIfPresent(renderRate, forKey: .renderRate) }   // Aux folgt dem Instrument
        if frozen == true { try c.encode(true, forKey: .frozen) }
        if frozen == true, freezeSourceOnly == true { try c.encode(true, forKey: .freezeSourceOnly) }
        if eq != ChannelEQ() { try c.encode(eq, forKey: .eq) }
        try c.encodeIfPresent(out, forKey: .out)
        if !sends.isEmpty { try c.encode(sends, forKey: .sends) }
        let mixer = automation.filter { $0.target.isMixer }, cc = automation.filter { $0.target.isCC }
        let parameters = automation.filter { $0.target.isParameter }
        if !mixer.isEmpty { try c.encode(mixer, forKey: .automation) }
        if !parameters.isEmpty { try c.encode(parameters, forKey: .parameterAutomation) }
        if !cc.isEmpty { try c.encode(cc, forKey: .ccAutomation) }
        if !controls.isEmpty { try c.encode(controls, forKey: .controls) }
        try c.encodeIfPresent(looperPedal, forKey: .looperPedal)
    }

    // `source` ist ab v1.16.0 Pflicht (ältere Presets laden nicht); die übrigen später
    // hinzugekommenen Felder bleiben optional.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id         = try c.decode(UUID.self, forKey: .id)
        name       = try c.decode(String.self, forKey: .name)
        source     = try c.decode(ChannelSource.self, forKey: .source)
        effects    = try c.decodeIfPresent([PluginRef].self, forKey: .effects) ?? []
        volume     = try c.decodeIfPresent(Float.self, forKey: .volume) ?? 0.8
        pan        = try c.decodeIfPresent(Float.self, forKey: .pan) ?? 0
        isMuted    = try c.decodeIfPresent(Bool.self, forKey: .isMuted) ?? false
        isSoloed   = try c.decodeIfPresent(Bool.self, forKey: .isSoloed) ?? false
        renderRate = source.isAux ? nil : try? c.decodeIfPresent(Double.self, forKey: .renderRate)
        frozen = (try? c.decodeIfPresent(Bool.self, forKey: .frozen)) == true && source.isInstrument ? true : nil
        freezeSourceOnly = frozen == true && (try? c.decodeIfPresent(Bool.self, forKey: .freezeSourceOnly)) == true ? true : nil
        eq         = (try? c.decodeIfPresent(ChannelEQ.self, forKey: .eq)) ?? ChannelEQ()
        // Ein unlesbares Ziel wie einen ungültigen Eigensprung beim Rack-Aufbau melden.
        do { out = try c.decodeIfPresent(UUID.self, forKey: .out) } catch { out = id }
        sends      = (try? c.decodeIfPresent([ChannelSend].self, forKey: .sends)) ?? []
        // Fehlerhafte Hüllkurve: Datei abgelehnt statt still verloren (ein Speichern danach löschte sie).
        automation = try c.decodeIfPresent([AutomationLane].self, forKey: .automation) ?? []
        // Ziele unter dem falschen Schlüssel: Datei abgelehnt (ein CC-Ziel unter `automation` bräche ältere Leser).
        if automation.contains(where: { $0.target.isCC }) {
            throw DecodingError.dataCorruptedError(forKey: .automation, in: c, debugDescription: "cc under automation")
        }
        // Ältere Projekte enthalten Regler unter automation. Neue Leser behalten deren Reihenfolge.
        let params = try c.decodeIfPresent([AutomationLane].self, forKey: .parameterAutomation) ?? []
        guard params.allSatisfy({ $0.target.isParameter }),
              params.isEmpty || (automation.count + params.count <= Self.maxAutomationLanes
                && Set((automation + params).map(\.target.key)).count == automation.count + params.count) else {
            throw DecodingError.dataCorruptedError(forKey: .parameterAutomation, in: c, debugDescription: "invalid parameter lanes")
        }
        automation += params
        let cc = try c.decodeIfPresent([AutomationLane].self, forKey: .ccAutomation) ?? []
        guard cc.allSatisfy({ $0.target.isCC }) else {
            throw DecodingError.dataCorruptedError(forKey: .ccAutomation, in: c, debugDescription: "non-cc target")
        }
        // Neues Format ohne stilles Kürzen (Codex 105 B3a-2): doppelte CC-Nummer oder mehr Kurven als erlaubt lehnen ab.
        guard Set(cc.map(\.target.key)).count == cc.count,
              automation.count + cc.count <= Self.maxAutomationLanes || cc.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .ccAutomation, in: c, debugDescription: "cc lanes over limit")
        }
        automation += cc
        controls = try c.decodeIfPresent([ControllerMapping].self, forKey: .controls) ?? []
        guard controls.count <= ControllerMapping.maxPerChannel, Set(controls.map(\.id)).count == controls.count else {
            throw DecodingError.dataCorruptedError(forKey: .controls, in: c, debugDescription: "controls over limit")
        }
        looperPedal = try c.decodeIfPresent(LooperPedal.self, forKey: .looperPedal)
    }

    mutating func clampToValidRanges() {
        volume = max(0, min(InstrumentRack.maxGain, volume))
        pan    = max(-1, min(1, pan))
        if let r = renderRate, !Self.renderRates.contains(r) || source.isAux { renderRate = nil }
        eq.clamp()
        if case .audioLoop(var s) = source { s.clamp(); source = .audioLoop(s) }
        if case .audioLinear(var s) = source { s.clamp(); source = .audioLinear(s) }
        // Sends (v1.20.158): Busse senden nicht, je Bus einer, nie auf sich selbst, Pegel begrenzt.
        if source.isBus { sends = [] }
        var seen = Set<UUID>()
        sends = sends.filter { $0.bus != id && seen.insert($0.bus).inserted && $0.level.isFinite }
            .prefix(InstrumentRack.maxSendsPerChannel)
            .map { ChannelSend(bus: $0.bus, level: max(0, min(InstrumentRack.maxSendLevel, $0.level)), pre: $0.pre) }   // wie Regler und Automation (R23-08)
        // Automation: je Ziel eine (die erste), begrenzte Zahl.
        var lanes: [AutomationLane] = []
        for l in automation where !lanes.contains(where: { $0.target.same(as: l.target) }) { lanes.append(l) }
        automation = Array(lanes.prefix(Self.maxAutomationLanes))
    }
}
