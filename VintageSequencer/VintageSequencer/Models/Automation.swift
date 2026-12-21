import Foundation

// MARK: - Automation, Etappe 6 (Grundbaustein, v1.20.237)
//
// Konzept `Docs/KONZEPT_LOOP_UND_LINEAR_2026-12-04.md` §4: lineare Hüllkurven für Fader, Panorama, Sends und
// Plug-in-Parameter über die Lage im Stück. Abstimmung 12 (Ardour `AutomationList` als Modellreferenz): sortierte Punkte
// als unveränderliche Daten, zunächst „Halten“ und „Linear“. Dieser Baustein ist rein (Modell, Auswertung, Grenzen);
// Wiedergabe und Bedienung folgen nach Abstimmung 18.
//
// Lage in absoluten Song-Pulsen (24 je Viertel, wie `ArrangementLayout`), Werte in der natürlichen Einheit des Ziels:
// Fader linearer Gain 0 … `InstrumentRack.maxGain`, Panorama −1 … 1, Send-Pegel 0 … 1, Plug-in-Parameter normiert 0 … 1.

/// Ziel einer Hüllkurve auf einem Kanal.
enum AutomationTarget: Equatable {
    case volume
    case pan
    case send(bus: UUID)
    case parameter(ParameterRef)
    /// MIDI-Controller an das Instrument des Kanals (Plan B3, v1.20.385): ganze Werte 0 … 127 auf ganzen Pulsen, nur
    /// Halten, Endpunkte möglich. Gespeichert unter eigenem Schlüssel `ccAutomation` (ältere Versionen laden das Projekt
    /// ohne diese Kurven, Entscheid Stephan 16.12.2026).
    case midiCC(UInt8)

    /// Zulässige Controller: 1–5, 7–31, 65–95 (ohne Bank, Data Entry, LSB, Pedal, RPN/NRPN und Kanalmodi).
    static func isAllowedCC(_ n: Int) -> Bool { (1...5).contains(n) || (7...31).contains(n) || (65...95).contains(n) }
    static let allowedCCs: [UInt8] = (0...127).filter { isAllowedCC($0) }.map { UInt8($0) }
    var ccNumber: UInt8? { if case .midiCC(let n) = self { return n }; return nil }
    var isParameter: Bool { if case .parameter = self { return true }; return false }
    var isCC: Bool { ccNumber != nil }

    /// Spur der Automationsstufe im Kanal (0 Lautstärke, 1 Panorama; v1.20.243), sonst nil.
    var stageLane: Int? {
        switch self { case .volume: return 0; case .pan: return 1; default: return nil }
    }
    static let stageTargets: [AutomationTarget] = [.volume, .pan]
    /// Ziel im Kanalzug (Lautstärke, Panorama, Send; v1.20.247): Automationsstufe statt Plug-in-Parameter.
    var isMixer: Bool {
        switch self { case .parameter, .midiCC: return false; default: return true }
    }
    var sendBus: UUID? { if case .send(let b) = self { return b }; return nil }
    /// Stabiler Schlüssel (Zeilenkennung, Hash): gleich, wenn `same(as:)`.
    var key: String {
        switch self {
        case .volume: return "volume"
        case .pan: return "pan"
        case .send(let b): return "send-\(b.uuidString)"
        case .parameter(let p):
            return "parameter-\(p.component)-\(p.address)-\(p.effectInstance?.uuidString ?? p.effect.map(String.init) ?? "i")"
        case .midiCC(let n): return "cc-\(n)"
        }
    }

    /// Wertebereich des Ziels.
    var range: ClosedRange<Double> {
        switch self {
        case .volume: return 0...Double(powf(10, 6 / 20))          // wie `InstrumentRack.maxGain`
        case .pan: return -1...1
        case .send: return 0...1
        case .parameter: return 0...1
        case .midiCC: return 0...127
        }
    }

    /// Gleiches Ziel (Parameter nach Adresse, Plug-in und Effekt-Instanz).
    func same(as o: AutomationTarget) -> Bool {
        switch (self, o) {
        case (.volume, .volume), (.pan, .pan): return true
        case let (.send(a), .send(b)): return a == b
        case let (.parameter(a), .parameter(b)):
            return a.address == b.address && a.component == b.component && a.effectInstance == b.effectInstance
                && (a.effectInstance != nil || a.effect == b.effect)
        case let (.midiCC(a), .midiCC(b)): return a == b
        default: return false
        }
    }
}

extension AutomationTarget: Codable {
    private enum CodingKeys: String, CodingKey { case kind, bus, parameter, number }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "volume": self = .volume
        case "pan": self = .pan
        case "send": self = .send(bus: try c.decode(UUID.self, forKey: .bus))
        case "parameter": self = .parameter(try c.decode(ParameterRef.self, forKey: .parameter))
        case "cc":
            let n = try c.decode(Int.self, forKey: .number)
            guard Self.isAllowedCC(n) else {
                throw DecodingError.dataCorruptedError(forKey: .number, in: c, debugDescription: "cc \(n) not allowed")
            }
            self = .midiCC(UInt8(n))
        case let k: throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "unknown target \(k)")
        }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .volume: try c.encode("volume", forKey: .kind)
        case .pan: try c.encode("pan", forKey: .kind)
        case .send(let b): try c.encode("send", forKey: .kind); try c.encode(b, forKey: .bus)
        case .parameter(let p): try c.encode("parameter", forKey: .kind); try c.encode(p, forKey: .parameter)
        case .midiCC(let n):
            // Nur zulässige Nummern schreiben: sonst entstünde eine Datei, die der eigene Leser ablehnt (Codex 107).
            guard Self.isAllowedCC(Int(n)) else {
                throw EncodingError.invalidValue(n, .init(codingPath: c.codingPath, debugDescription: "cc \(n) not allowed"))
            }
            try c.encode("cc", forKey: .kind); try c.encode(Int(n), forKey: .number)
        }
    }
}

/// Ein Punkt: ab hier gilt `value`; bis zum nächsten Punkt linear dorthin oder gehalten. `end` (nur MIDI-CC, B3): ab
/// hier gilt kein Wert mehr, bis zum nächsten Punkt (die Automation hört auf; `value` ohne Bedeutung, gespeichert 0).
struct AutomationPoint: Codable, Equatable {
    enum Curve: String, Codable { case linear, hold, end }
    var pulse: Double
    var value: Double
    var curve: Curve = .linear

    private enum CodingKeys: String, CodingKey { case pulse = "p", value = "v", curve = "c" }
    init(pulse: Double, value: Double, curve: Curve = .linear) { self.pulse = pulse; self.value = value; self.curve = curve }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pulse = try c.decode(Double.self, forKey: .pulse)
        value = try c.decode(Double.self, forKey: .value)
        curve = try c.decodeIfPresent(Curve.self, forKey: .curve) ?? .linear
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(pulse, forKey: .pulse); try c.encode(value, forKey: .value)
        if curve != .linear { try c.encode(curve, forKey: .curve) }
    }
}

/// Automationsmodus wie in Logic (v1.20.241). Aus ist `AutomationLane.enabled == false`.
/// - read: die Kurve spielt; Anfassen des Reglers übersteuert bis zum Loslassen, ohne zu schreiben.
/// - touch: wie Read, Bewegungen werden geschrieben; nach dem Loslassen gilt wieder die Kurve.
/// - latch: wie Touch, nach dem Loslassen bleibt der letzte Wert und wird bis zum Stopp geschrieben.
/// - write: ab dem Start wird der Reglerwert geschrieben, die alte Kurve im durchlaufenen Bereich ersetzt.
enum AutomationMode: String, Codable, CaseIterable { case read, touch, latch, write }

/// Hüllkurve eines Ziels: Punkte nach Lage sortiert, Lage eindeutig (ein späterer Punkt an derselben Lage ersetzt).
struct AutomationLane: Codable, Equatable {
    /// Fest je Hüllkurve: ein anderes Ziel ist eine andere Hüllkurve (die Punkte gelten im Bereich ihres Ziels).
    let target: AutomationTarget
    private(set) var points: [AutomationPoint] = []
    /// Aus: das Ziel folgt dem Fader/Regler wie ohne Hüllkurve (Logic „Read“ aus).
    var enabled = true
    /// Modus bei eingeschalteter Hüllkurve (v1.20.241, Schlüssel `mode`, fehlt = Read).
    var mode: AutomationMode = .read
    /// Plug-in-Parameter (v1.20.251, Schlüssel `hand`): eigener Reglerwert normiert 0 … 1, erfasst bevor die Kurve den
    /// Regler übernahm. Rückgabe am Stopp und nach dem Laden; nil = unbekannt (dann keine Rückgabe, kein erfundener Wert).
    var hand: Double? {
        didSet { if let h = hand { hand = h.isFinite ? min(1, max(0, h)) : nil } }
    }

    static let maxPoints = 10_000
    /// Abstand des ankommenden Punkts vor einem Sprung (zwei Punkte auf einer Lage gibt es nicht): eine Hundertstel
    /// Puls, wie die Ränder beim Schreiben (`overwrite`).
    static let jumpGap = 0.01
    /// Höchste Lage in Song-Pulsen (24 je Viertel), gleich der Grenze linearer Regionen (`MIDITime.maxLinearTicks`)
    /// — deckt das Arrangement von 64 Abschnitten zu 64 Takten in jeder Taktart.
    static let maxPulse = Double(MIDITime.maxLinearTicks / MIDITime.ticksPerPulse)

    init(target: AutomationTarget, points: [AutomationPoint] = [], enabled: Bool = true) {
        self.target = target
        self.enabled = enabled
        self.points = Self.normalized(points, target: target)
    }

    private enum CodingKeys: String, CodingKey { case target, points, enabled, mode, hand }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        target = try c.decode(AutomationTarget.self, forKey: .target)
        // Fehlt das Feld: Standard; ist es fehlerhaft: Datei abgelehnt (ein Speichern danach änderte sonst still).
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        mode = try c.decodeIfPresent(AutomationMode.self, forKey: .mode) ?? .read
        // Plug-in-Regler kennen nur Read (R26-12): ein anderer Modus aus einer Datei gilt als Read.
        if !target.isMixer { mode = .read }
        if let h = try c.decodeIfPresent(Double.self, forKey: .hand) {
            guard h.isFinite, (0...1).contains(h) else {
                throw DecodingError.dataCorruptedError(forKey: .hand, in: c, debugDescription: "hand out of range")
            }
            hand = h
        }
        let raw = try c.decode([AutomationPoint].self, forKey: .points)
        guard raw.count <= Self.maxPoints else {
            throw DecodingError.dataCorruptedError(forKey: .points, in: c, debugDescription: "too many points")
        }
        // MIDI-CC (B3): nur ganze Lagen und Werte, Halten oder Ende, Lagen streng steigend — sonst abgelehnt statt
        // geklemmt (Codex 105 B3a-1). Andere Ziele kennen kein Ende.
        if target.isCC {
            var last = -1.0
            for p in raw {
                guard p.pulse.isFinite, p.value.isFinite, p.pulse == p.pulse.rounded(), p.value == p.value.rounded(),
                      (0...Self.maxPulse).contains(p.pulse), (0...127).contains(p.value), p.curve != .linear,
                      p.curve != .end || p.value == 0,
                      p.pulse > last else {
                    throw DecodingError.dataCorruptedError(forKey: .points, in: c, debugDescription: "bad cc point")
                }
                last = p.pulse
            }
        } else if raw.contains(where: { $0.curve == .end }) {
            throw DecodingError.dataCorruptedError(forKey: .points, in: c, debugDescription: "end outside cc")
        }
        points = Self.normalized(raw, target: target)
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(target, forKey: .target); try c.encode(points, forKey: .points)
        if !enabled { try c.encode(false, forKey: .enabled) }
        if mode != .read { try c.encode(mode, forKey: .mode) }
        if let hand { try c.encode(hand, forKey: .hand) }
    }

    /// Kanonische Form eines Punkts: nil, wenn Lage oder Wert nicht endlich; sonst in die Bereiche geklemmt. MIDI-CC:
    /// Lage und Wert auf ganze Zahlen gerundet, Linear wird Halten, ein Ende trägt den Wert 0. Andere Ziele: Ende wird
    /// Halten (kommt nur aus fehlerhaften Aufrufen).
    static func canonical(_ p: AutomationPoint, target: AutomationTarget) -> AutomationPoint? {
        guard p.pulse.isFinite, p.value.isFinite else { return nil }
        let r = target.range
        var q = p
        q.pulse = min(maxPulse, max(0, p.pulse))
        q.value = min(r.upperBound, max(r.lowerBound, p.value))
        if target.isCC {
            q.pulse = q.pulse.rounded()
            if q.pulse > maxPulse { q.pulse -= 1 }
            q.value = q.curve == .end ? 0 : q.value.rounded()
            if q.curve == .linear { q.curve = .hold }
        } else if q.curve == .end {
            q.curve = .hold
        }
        return q
    }

    /// Erst kanonisch (nicht endliche verworfen, geklemmt), dann stabil nach Lage sortiert; gleiche Lage: der zuletzt
    /// übergebene gilt. Höchstens `maxPoints` (die frühesten).
    static func normalized(_ pts: [AutomationPoint], target: AutomationTarget) -> [AutomationPoint] {
        let canon = pts.compactMap { canonical($0, target: target) }
        let sorted = canon.enumerated().sorted { ($0.element.pulse, $0.offset) < ($1.element.pulse, $1.offset) }.map(\.element)
        var out: [AutomationPoint] = []
        for q in sorted {
            if let last = out.last, last.pulse == q.pulse { out[out.count - 1] = q } else { out.append(q) }
        }
        return Array(out.prefix(maxPoints))
    }

    enum SetResult: Equatable { case ok, notFinite, full }

    /// Punkt setzen (gleiche kanonische Lage ersetzt).
    @discardableResult
    mutating func set(_ p: AutomationPoint) -> SetResult {
        guard let q = Self.canonical(p, target: target) else { return .notFinite }
        if !points.contains(where: { $0.pulse == q.pulse }), points.count >= Self.maxPoints { return .full }
        points = Self.normalized(points + [q], target: target)
        return .ok
    }

    /// Gesetzter oder gezogener Punkt zu den übrigen (Ergebnis für `replaceAll`, der Punkt zuletzt, damit er bei gleicher
    /// Lage gewinnt). Landet er auf der Lage eines anderen Punkts mit anderem Wert, wird daraus ein Sprung wie in Logic:
    /// der vorhandene bleibt als ankommender Wert `jumpGap` davor (gehalten), der neue gilt ab der Lage mit der Kurvenart
    /// des vorhandenen. Am Anfang (Lage 0) oder wenn dort schon ein Sprung steht: ersetzen wie bisher.
    static func placing(_ p: AutomationPoint, among others: [AutomationPoint], target: AutomationTarget) -> [AutomationPoint] {
        var out = others
        // MIDI-CC (B3) kennt nur Stufen auf ganzen Pulsen: gleiche Lage ersetzt.
        if target.isCC { out.append(p); return out }
        if let q = canonical(p, target: target), q.pulse >= jumpGap,
           let k = out.firstIndex(where: { canonical($0, target: target)?.pulse == q.pulse }),
           canonical(out[k], target: target)?.value != q.value,
           !out.contains(where: { $0.pulse >= q.pulse - jumpGap && $0.pulse < q.pulse }) {
            var depart = p
            depart.curve = out[k].curve
            out[k].pulse = q.pulse - jumpGap
            out[k].curve = .hold
            out.append(depart)
            return out
        }
        out.append(p)
        return out
    }

    mutating func remove(atPulse pulse: Double) { points.removeAll { $0.pulse == pulse } }

    /// Abschnitt [from, to] durch geschriebene Werte ersetzen (Touch/Latch/Write, R19-04, R20-06). Ersetzt werden nur
    /// alte Punkte in [from, to]. Außerhalb bleibt die alte Kurve in Wert und Kurvenart erhalten: links ein Haltepunkt
    /// mit dem linken Grenzwert kurz vor `from`, rechts ein Punkt mit dem rechten Grenzwert kurz nach `to` und der
    /// Kurvenart des alten Abschnitts dort — jeweils nur, wenn dort nicht schon ein alter Punkt steht.
    /// Ausdünnung mit fester Fehlergrenze: Ein geschriebener Wert fällt nur weg, wenn die Gerade zwischen den behaltenen
    /// Nachbarn ihn auf `tolerance` genau trifft (Stufen und Plateaus bleiben an ihrer Stelle). Der letzte geschriebene
    /// Punkt hält bis zur Rückkehr. false: ergäbe mehr als `maxPoints` (nichts geändert).
    @discardableResult
    mutating func overwrite(from: Double, to: Double, samples: [(pulse: Double, value: Double)],
                            tolerance: Double = 0.002) -> Bool {
        guard !target.isCC else { return false }      // MIDI-CC schreibt über `mergeCC`
        guard to >= from, !samples.isEmpty else { return true }
        let eps = 0.01
        let leftEdge = max(0, from - eps), rightEdge = to + eps
        let before = from > 0 ? value(at: leftEdge) : nil
        let after = value(at: rightEdge)
        let afterCurve: AutomationPoint.Curve = points.last(where: { $0.pulse <= rightEdge })?.curve ?? .linear
        var kept = points.filter { $0.pulse < from || $0.pulse > to }
        if let b = before, !kept.contains(where: { $0.pulse >= leftEdge && $0.pulse < from }) {
            kept.append(.init(pulse: leftEdge, value: b, curve: .hold))
        }
        // Gleiche Lagen vor dem Ausdünnen zusammenführen (die spätere Abtastung gilt, R21-07).
        var unique: [(pulse: Double, value: Double)] = []
        for x in samples {
            if let l = unique.last, l.pulse == x.pulse { unique[unique.count - 1] = x } else { unique.append(x) }
        }
        let thin = Self.simplify(unique, tolerance: tolerance)
        var written = thin.map { AutomationPoint(pulse: $0.pulse, value: $0.value) }
        if !written.isEmpty { written[written.count - 1].curve = .hold }
        kept += written
        if let a = after, rightEdge <= Self.maxPulse, !kept.contains(where: { $0.pulse > to && $0.pulse <= rightEdge }) {
            kept.append(.init(pulse: rightEdge, value: a, curve: afterCurve))
        }
        let n = Self.normalized(kept, target: target)
        // An der Grenze abgeschnitten: ablehnen statt still zu verdrängen (R19-10).
        guard n.count == Set(kept.compactMap { Self.canonical($0, target: target)?.pulse }).count else { return false }
        points = n
        return true
    }

    /// Ausdünnen mit Fehlergrenze (Geradenprüfung gegen alle übersprungenen Werte, Fenster höchstens 256 Werte).
    static func simplify(_ s: [(pulse: Double, value: Double)], tolerance: Double) -> [(pulse: Double, value: Double)] {
        guard s.count > 2 else { return s }
        var out = [s[0]]
        var a = 0
        var j = 2
        while j < s.count {
            var fits = j - a <= 256
            if fits {
                let p0 = s[a], p1 = s[j]
                let dp = p1.pulse - p0.pulse
                for m in (a + 1)..<j {
                    let f = dp > 0 ? (s[m].pulse - p0.pulse) / dp : 0
                    if abs(p0.value + (p1.value - p0.value) * f - s[m].value) > tolerance { fits = false; break }
                }
            }
            if !fits { a = j - 1; out.append(s[a]) }
            j += 1
        }
        out.append(s[s.count - 1])
        return out
    }
    mutating func replaceAll(_ pts: [AutomationPoint]) { points = Self.normalized(pts, target: target) }

    /// Wert an der Lage; nil ohne Punkte. Vor dem ersten Punkt dessen Wert, nach dem letzten der letzte. MIDI-CC (B3):
    /// vor dem ersten Punkt und ab einem Endpunkt kein Wert (nil), dazwischen gehalten.
    func value(at pulse: Double) -> Double? {
        guard let first = points.first else { return nil }
        if target.isCC {
            guard let i = Self.lastIndex(atOrBefore: pulse, in: points) else { return nil }
            return points[i].curve == .end ? nil : points[i].value
        }
        if pulse <= first.pulse { return first.value }
        var lo = 0, hi = points.count - 1
        if pulse >= points[hi].pulse { return points[hi].value }
        // Letzter Punkt mit Lage ≤ pulse.
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if points[mid].pulse <= pulse { lo = mid } else { hi = mid - 1 }
        }
        let a = points[lo], b = points[lo + 1]
        guard a.curve == .linear, b.pulse > a.pulse else { return a.value }
        return a.value + (b.value - a.value) * (pulse - a.pulse) / (b.pulse - a.pulse)
    }

    /// Index des letzten Punkts mit Lage ≤ `pulse` (Binärsuche), nil davor.
    static func lastIndex(atOrBefore pulse: Double, in pts: [AutomationPoint]) -> Int? {
        guard let first = pts.first, pulse >= first.pulse else { return nil }
        var lo = 0, hi = pts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if pts[mid].pulse <= pulse { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// Ein aufgenommener Abschnitt einer MIDI-CC-Kurve (B3): halboffen [from, to) in ganzen Song-Pulsen, `values` je Puls
    /// der zuletzt empfangene Wert (Lagen in [from, to), aufsteigend, eindeutig; `from` ist der erste Empfang).
    struct CCPass: Equatable {
        var from: Int
        var to: Int
        var values: [(pulse: Int, value: UInt8)]
        static func == (a: CCPass, b: CCPass) -> Bool {
            a.from == b.from && a.to == b.to && a.values.map(\.pulse) == b.values.map(\.pulse)
                && a.values.map(\.value) == b.values.map(\.value)
        }
    }

    /// Diskretes Überschreiben einer MIDI-CC-Kurve (Codex 105 B3b-4): je Abschnitt in Aufnahmefolge werden die alten
    /// Punkte in [from, to) ersetzt; bei `to` gilt danach wieder genau der alte Wert — ein alter Punkt dort bleibt, sonst
    /// entsteht einer mit dem alten Wert oder, wo vorher nichts galt, ein Endpunkt (Entscheid Stephan: die Automation
    /// hört dort auf). Nur aufeinanderfolgende gleiche Werte werden zusammengefasst; nichts außerhalb der Abschnitte
    /// ändert sich, keine Bruchteile. false (nichts geändert): kein CC-Ziel, ungültiger Abschnitt oder mehr als
    /// `maxPoints`.
    @discardableResult
    mutating func mergeCC(_ passes: [CCPass]) -> Bool {
        guard let number = target.ccNumber, AutomationTarget.isAllowedCC(Int(number)) else { return false }
        let top = Int(Self.maxPulse)
        var pts = points
        for pass in passes {
            guard pass.from >= 0, pass.to > pass.from, pass.to <= top + 1, pass.values.first?.pulse == pass.from,
                  zip(pass.values, pass.values.dropFirst()).allSatisfy({ $0.pulse < $1.pulse }),
                  pass.values.last.map({ $0.pulse < pass.to }) ?? false,
                  pass.values.allSatisfy({ $0.value <= 127 }) else { return false }
            let a = Double(pass.from), b = Double(pass.to)
            // Wert, der bei b vorher galt (vor dem Entfernen bestimmt).
            let oldAtB: AutomationPoint? = Self.lastIndex(atOrBefore: b, in: pts).map { pts[$0] }
            let keepAtB = pts.contains { $0.pulse == b }
            var out = pts.filter { $0.pulse < a }
            var prev: UInt8? = nil
            for v in pass.values where v.value != prev {
                out.append(.init(pulse: Double(v.pulse), value: Double(v.value), curve: .hold))
                prev = v.value
            }
            if pass.to <= top, !keepAtB {
                if let o = oldAtB, o.curve != .end {
                    if Double(prev ?? 0) != o.value || prev == nil {
                        out.append(.init(pulse: b, value: o.value, curve: .hold))
                    }
                } else {
                    out.append(.init(pulse: b, value: 0, curve: .end))
                }
            }
            out += pts.filter { $0.pulse >= b }
            pts = out
        }
        guard pts.count <= Self.maxPoints else { return false }
        points = Self.normalized(pts, target: target)
        return true
    }
}
