import Foundation

// MARK: - Export für Logic (v1.20.112)
//
// Stephan: „kannst du das projekt in eine logic datei überführen?“ — `.logicx` ist nicht
// offengelegt. Der Export schreibt, was Logic lesen kann:
//   - eine Standard-MIDI-Datei (Typ 1, 960 Ticks je Viertel): Tempo, Taktart je Abschnitt,
//     Patternnamen als Marker, je FoF-Spurzeile eine benannte Spur mit Noten bzw. CC;
//   - je Plug-in den gespeicherten Zustand als `.aupreset` (dieselbe Property-List wie `fullState`);
//   - die Audio-Loops als CAF (Apple Lossless, wie in der Projektdatei);
//   - eine Übersicht (Kanäle, Plug-ins, Fader, Panorama, Spuren, CC-Ziele).
//
// Die Noten entstehen aus denselben Snapshots, die der Tick spielt, nach seinen Regeln
// (TickKernel.advanceSteps): Steplänge bzw. Gruppen, Richtung, Swing auf ungeraden Steps,
// Spurversatz, Ratchets, Gate (Akkord ≥ 0,5, Ratchet ≤ 1), Halten, Drone (gebunden), MIDI-Regionen,
// Stumm/Solo. Zufall und Wahrscheinlichkeit werden einmal mit festem Startwert ausgewürfelt.
// Reihenfolge: Song-Szenen (gleiche Folgeszenen laufen weiter) oder ohne Song jedes Pattern mit
// Inhalt, bis alle Spuren einmal durch sind (höchstens 16 Takte).

struct LogicExport {

    struct Note: Equatable { var tick: Int; var length: Int; var pitch: Int; var velocity: Int; var channel: Int }
    struct Control: Equatable { var tick: Int; var number: Int; var value: Int; var channel: Int }
    struct Lane { var name: String; var notes: [Note] = []; var controls: [Control] = []
                  /// Gespielte Noten in Pulsen ab Songbeginn, vor dem Notenbuch (intern).
                  var played: [Played] = [] }
    struct Section { var name: String; var tick: Int; var meter: TimeSignature }

    static let ppq = 960
    static let tpp = Double(MIDITime.ticksPerPulse)          // 40 Ticks je Puls
    static let maxFreeBars = 16

    var lanes: [Lane] = []
    var sections: [Section] = []
    var bpm: Double = 120
    var endTick = 0

    // MARK: Berechnen

    /// `patterns`: Snapshots je Pattern (Index = Pattern), `names`/`rows`: Spurnamen und Zeilen je
    /// Pattern in Snapshot-Reihenfolge, `order`: Abschnitte (Pattern, Pulse).
    static func render(patterns: [Int: PatternSnapshot], names: [Int: [String]], rows: [Int: [UUID]],
                       patternNames: [Int: String], order: [(pattern: Int, pulses: Int)],
                       bpm: Double, swing: Double, seed: UInt64 = 0x464F46) -> LogicExport {
        var out = LogicExport()
        out.bpm = bpm
        var laneIndex: [UUID: Int] = [:]
        var rng = RTRandom(seed: seed)
        let pulseSeconds = 60.0 / (bpm * Double(MIDITime.pulsesPerQuarter))
        var start = 0                                            // Pulse
        var i = 0
        while i < order.count {
            // Gleiche Folgeszenen laufen ohne Neustart weiter.
            let p = order[i].pattern
            var length = order[i].pulses
            var j = i + 1
            while j < order.count, order[j].pattern == p { length += order[j].pulses; j += 1 }
            i = j
            guard let snap = patterns[p] else { start += length; continue }
            out.sections.append(Section(name: patternNames[p] ?? "\(p + 1)", tick: start * Int(tpp), meter: snap.meter))
            for (k, t) in snap.tracks.enumerated() {
                let row = rows[p]?[k] ?? UUID()
                let li: Int
                if let x = laneIndex[row] { li = x } else {
                    li = out.lanes.count; laneIndex[row] = li
                    out.lanes.append(Lane(name: names[p]?[k] ?? "Track \(li + 1)"))
                }
                let muted = t.isMuted || (snap.hasSolo && !t.isSolo)
                guard !muted, !t.isAudioLoop else { continue }
                let channel = t.route >= 0 ? 1 : max(1, min(16, t.midiChannel))
                let offsetPulses = t.timingOffset / pulseSeconds
                Self.renderTrack(t.lane, startPulse: Double(start), lengthPulses: Double(length), offsetPulses: offsetPulses,
                                 swing: swing, channel: channel, rng: &rng, into: &out.lanes[li],
                                 humanize: Humanize(time: t.humanTime, velocity: t.humanVelocity), pulseSeconds: pulseSeconds)
            }
            start += length
        }
        out.endTick = start * Int(tpp)
        // Notenbuch wie live (R29-07), Ende höchstens am Songende (dort hält der Transport an).
        let end = Double(start)
        func tick(_ pulse: Double) -> Int { max(0, Int((pulse * tpp).rounded())) }
        for k in out.lanes.indices {
            out.lanes[k].notes = Self.noteBook(out.lanes[k].played).compactMap { n in
                guard n.pitch >= 0, n.at < end else { return nil }
                let a = tick(n.at)
                guard a < out.endTick else { return nil }
                let b = min(max(a + 1, tick(min(end, n.at + n.dur))), out.endTick)
                return Note(tick: a, length: b - a, pitch: n.pitch, velocity: n.value, channel: n.channel)
            }
            out.lanes[k].played = []
            // Controller hinter dem Songende (Versatz, Swing) gehören nicht mehr dazu (R29b-07).
            out.lanes[k].controls.removeAll { $0.tick >= out.endTick }
        }
        return out
    }

    /// Ein gespieltes Ereignis in Pulsen ab Abschnittsbeginn (Spurversatz und Swing eingerechnet).
    /// `pitch < 0`: Controller-Wert `value` (CC-Spur). `tie`: Drone (verlängert statt neu anzuschlagen).
    struct Played: Equatable { var at: Double; var dur: Double; var pitch: Int; var value: Int; var tie = false
                               var channel = 1 }

    /// Spielt eine Spur `len` Pulse lang nach den Regeln von `TickKernel.advanceSteps` (auch für Freeze).
    static func play(_ lane: LaneSnapshot, lengthPulses len: Double, offsetPulses off: Double,
                     swing: Double, rng: inout RTRandom, humanize: Humanize = Humanize(),
                     pulseSeconds: Double = 0) -> [Played] {
        var out: [Played] = []
        if case let .midi(events, loopPulses) = lane.payload {
            guard loopPulses > 0, !events.isEmpty else { return [] }
            var base = 0.0
            while base < len {
                for e in events {
                    let at = base + Double(e.pulse) + e.fraction
                    guard at < len else { continue }
                    out.append(Played(at: at + off, dur: e.durationPulses, pitch: e.pitch, value: e.velocity))
                }
                base += Double(loopPulses)
            }
            return out
        }
        let n = lane.stepCount
        var current = -1, forward = true
        var t = 0.0
        while t < len {
            // Nächster Step wie `TickKernel.advance`.
            switch lane.direction {
            case .forward:  current = (current + 1) % n
            case .reverse:  current = current <= 0 ? n - 1 : current - 1
            case .pingPong:
                if forward { if current >= n - 1 { forward = false; current = max(0, n - 2) } else { current += 1 } }
                else { if current <= 0 { forward = true; current = min(1, n - 1) } else { current -= 1 } }
            case .random:   current = rng.nextInt(bound: n)
            }
            let k = current
            let stepPulses = lane.pulses(ofStep: k)
            defer { t += stepPulses }
            let swingDelay = k % 2 == 1 ? stepPulses * ((swing / 100.0) - 0.5) * 0.66 : 0
            switch lane.payload {
            case let .cc(values, _, isMuted):
                guard !isMuted, k < values.count else { continue }
                out.append(Played(at: t + swingDelay + off, dur: 0, pitch: -1, value: max(0, min(127, values[k]))))
            case let .step(steps):
                guard k < steps.count else { continue }
                let step = steps[k]
                guard step.isActive, !step.isHold, rng.nextUnitDouble() <= step.probability else { continue }
                let ratchets = (step.isDrone || step.holdSpan > 0) ? 1 : step.ratchet.rawValue
                let rInterval = stepPulses / Double(ratchets)
                var held = 0.0
                if step.holdSpan > 0 { for j in 1...step.holdSpan { held += lane.pulses(ofStep: k + j) } }
                for r in 0..<ratchets {
                    let gate = ratchets > 1 ? min(step.gate, 1) : (step.notes.count > 1 ? max(step.gate, 0.5) : step.gate)
                    let dur = step.isDrone ? lane.cyclePulses() + stepPulses * 0.5
                        : step.holdSpan > 0 ? held + rInterval * min(gate, 1) : rInterval * gate
                    // Human Feel wie im Tick: Nudge, Humanize (einmal ausgewürfelt), Vorlaufgrenze.
                    var human = 0.0, vel = step.velocity
                    if humanize.time > 0 { human = (rng.nextUnitDouble() * 2 - 1) * humanize.time }
                    if humanize.velocity > 0 {
                        vel = max(1, min(127, vel + Int(((rng.nextUnitDouble() * 2 - 1) * Double(humanize.velocity)).rounded())))
                    }
                    var feel = off + step.nudge * stepPulses
                    if pulseSeconds > 0 { feel = max(-TrackData.maxTimingOffset / pulseSeconds, feel + human / pulseSeconds) }
                    let on = t + swingDelay + feel + Double(r) * rInterval
                    for p in step.notes {
                        out.append(Played(at: on, dur: dur, pitch: p, value: vel, tie: step.isDrone))
                    }
                }
            case .midi, .frozen:
                return out
            }
        }
        return out
    }

    /// Notenbuch-Regel auf gespielten Noten, gleich `NoteOutput.sendNote` (R29-07):
    /// - Drone (`tie`) über einer noch klingenden Note derselben Taste: nur deren Ende verlängern.
    /// - Neuanschlag, während die vorige noch klingt: die vorige endet am neuen On, die neue klingt
    ///   bis zum späteren der beiden Enden.
    /// Noten ohne Dauer (zwei Ons zugleich) fallen weg. CC-Werte (`pitch < 0`) bleiben unverändert.
    static func noteBook(_ played: [Played]) -> [Played] {
        var out: [Played] = []
        var open: [Int: Int] = [:]
        for n in played.filter({ $0.pitch >= 0 }).sorted(by: { ($0.at, $0.pitch) < ($1.at, $1.pitch) }) {
            let key = n.pitch * 16 + max(0, n.channel - 1)
            if let i = open[key] {
                let end = out[i].at + out[i].dur
                if n.tie, end >= n.at { out[i].dur = max(out[i].dur, n.at + n.dur - out[i].at); continue }
                if end > n.at {
                    out[i].dur = n.at - out[i].at
                    var m = n; m.dur = max(n.dur, end - n.at)
                    open[key] = out.count; out.append(m); continue
                }
            }
            open[key] = out.count
            out.append(n)
        }
        return out.filter { $0.dur > 0 } + played.filter { $0.pitch < 0 }
    }
    static func mergeTied(_ played: [Played]) -> [Played] { noteBook(played) }

    private static func renderTrack(_ lane: LaneSnapshot, startPulse s0: Double, lengthPulses len: Double,
                                    offsetPulses off: Double, swing: Double, channel: Int,
                                    rng: inout RTRandom, into out: inout Lane,
                                    humanize: Humanize = Humanize(), pulseSeconds: Double = 0) {
        func tick(_ pulse: Double) -> Int { max(0, Int((pulse * tpp).rounded())) }
        var number = 0
        if case let .cc(_, n, _) = lane.payload { number = max(0, min(127, n)) }
        for e in play(lane, lengthPulses: len, offsetPulses: off, swing: swing, rng: &rng,
                      humanize: humanize, pulseSeconds: pulseSeconds) {
            if e.pitch < 0 {
                out.controls.append(Control(tick: tick(s0 + e.at), number: number, value: e.value, channel: channel))
            } else {
                var p = e; p.at = s0 + e.at; p.channel = channel
                out.played.append(p)
            }
        }
    }

    // MARK: Standard-MIDI-Datei

    func midiFile() -> Data {
        var tracks: [Data] = []
        // Spur 0: Tempo, Taktarten, Marker.
        var meta: [(Int, [UInt8])] = []
        let usq = Int((60_000_000 / max(1, bpm)).rounded())
        meta.append((0, [0xFF, 0x51, 0x03, UInt8((usq >> 16) & 0xFF), UInt8((usq >> 8) & 0xFF), UInt8(usq & 0xFF)]))
        var lastMeter: TimeSignature?
        for s in sections {
            if s.meter != lastMeter {
                let dd = UInt8(max(0, Int(log2(Double(max(1, s.meter.denominator))))))
                meta.append((s.tick, [0xFF, 0x58, 0x04, UInt8(s.meter.numerator), dd, 24, 8]))
                lastMeter = s.meter
            }
            meta.append((s.tick, [0xFF, 0x06] + Self.vlq(s.name.utf8.count) + Array(s.name.utf8)))
        }
        tracks.append(Self.track(meta, name: "FIRSTofFIFTH", end: endTick))
        for lane in lanes {
            var ev: [(Int, [UInt8])] = []
            for c in lane.controls {
                ev.append((c.tick, [0xB0 | UInt8(c.channel - 1), UInt8(c.number), UInt8(c.value)]))
            }
            for n in lane.notes {
                let ch = UInt8(n.channel - 1)
                ev.append((n.tick + n.length, [0x80 | ch, UInt8(n.pitch), 0]))
                ev.append((n.tick, [0x90 | ch, UInt8(n.pitch), UInt8(max(1, min(127, n.velocity)))]))
            }
            tracks.append(Self.track(ev, name: lane.name, end: endTick))
        }
        var d = Data("MThd".utf8)
        d += Self.be32(6) + Self.be16(1) + Self.be16(tracks.count) + Self.be16(Self.ppq)
        for t in tracks { d += Data("MTrk".utf8) + Self.be32(t.count) + t }
        return d
    }

    /// Ereignisse nach Zeit; bei gleicher Zeit Offs vor Ons (stabile Folge sonst).
    private static func track(_ events: [(Int, [UInt8])], name: String, end: Int) -> Data {
        func rank(_ b: [UInt8]) -> Int { b[0] == 0xFF ? 0 : (b[0] & 0xF0 == 0x80 ? 1 : (b[0] & 0xF0 == 0xB0 ? 2 : 3)) }
        let sorted = events.enumerated().sorted { a, b in
            a.element.0 != b.element.0 ? a.element.0 < b.element.0
                : rank(a.element.1) != rank(b.element.1) ? rank(a.element.1) < rank(b.element.1) : a.offset < b.offset
        }.map(\.element)
        var d = Data()
        let title = Array(name.utf8.prefix(120))
        d += [0x00, 0xFF, 0x03] + vlq(title.count) + title
        var last = 0
        for (t, bytes) in sorted {
            d += vlq(max(0, t - last)); d += bytes; last = max(last, t)
        }
        d += vlq(max(0, end - last)) + [0xFF, 0x2F, 0x00]
        return d
    }

    static func vlq(_ v: Int) -> [UInt8] {
        var v = max(0, v), out: [UInt8] = [UInt8(v & 0x7F)]
        v >>= 7
        while v > 0 { out.insert(UInt8(v & 0x7F) | 0x80, at: 0); v >>= 7 }
        return out
    }
    private static func be32(_ v: Int) -> Data { Data([UInt8((v >> 24) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)]) }
    private static func be16(_ v: Int) -> Data { Data([UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)]) }

    // MARK: Plug-in-Zustand

    /// `.aupreset`: der gespeicherte Zustand als XML-Property-List (Logic: Plug-in-Kopf ▸ Laden).
    static func aupreset(_ state: Data?) -> Data? {
        guard let state, let plist = try? PropertyListSerialization.propertyList(from: state, options: [], format: nil)
        else { return nil }
        return try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }

    /// `base.ext`, bei Kollision `base 2.ext`, `base 3.ext` … (ohne Rücksicht auf Groß/klein, wie APFS).
    static func uniqueName(_ base: String, ext: String, used: inout Set<String>) -> String {
        var name = "\(base).\(ext)", n = 2
        while used.contains(name.lowercased()) { name = "\(base) \(n).\(ext)"; n += 1 }
        used.insert(name.lowercased())
        return name
    }

    /// Dateiname ohne Zeichen, die Finder oder Logic stören.
    static func safe(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = s.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "-" : String(cleaned.prefix(80))
    }
}
