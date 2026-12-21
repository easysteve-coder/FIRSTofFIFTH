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

    struct Note: Equatable { var tick: Int; var length: Int; var pitch: Int; var velocity: Int; var channel: Int
                             /// Puls, in dem der Tick die Note ausgibt (ohne Versatz/Humanize), −1 = unbekannt. Ausrollen ordnet
                             /// Noten darüber ihrem Abschnitt zu (Codex 94-3), nicht über die klingende Zeit.
                             var emit: Int = -1 }
    struct Control: Equatable { var tick: Int; var number: Int; var value: Int; var channel: Int }
    struct Lane { var name: String; var notes: [Note] = []; var controls: [Control] = []
                  /// Zeile der FoF-Spur und ihr tatsächlicher Ausgang (DAWproject ordnet darüber den Kanal zu, v1.20.217,
                  /// Codex 10a-02): Route des Instrumentkanals (−1 = externes MIDI), MIDI-Kanal; CC auf ein Plug-in-Ziel.
                  var row: UUID? = nil
                  var route = -1
                  var parameterBound = false
                  /// Gespielte Noten in Pulsen ab Songbeginn, vor dem Notenbuch (intern).
                  var played: [Played] = [] }
    struct Section { var name: String; var tick: Int; var meter: TimeSignature }
    /// Tempowechsel (Etappe 8a): ab `tick` gilt `bpm`. Der erste liegt immer bei 0.
    struct Tempo: Equatable { var tick: Int; var bpm: Double }
    /// Marker und Taktartwechsel als eigene Listen (Z2a-4, Codex 118 §.403): im Arrangement unabhängig von hörbaren Teilen.
    struct Marker: Equatable { var tick: Int; var name: String }
    struct MeterChange: Equatable { var tick: Int; var meter: TimeSignature }
    /// Zeitachse eines Arrangements für den Export: drei unabhängige Listen in Ticks ab 0.
    struct Timeline { var markers: [Marker]; var meters: [MeterChange]; var tempos: [Tempo] }

    static let ppq = 960
    static let tpp = Double(MIDITime.ticksPerPulse)          // 40 Ticks je Puls
    static let maxFreeBars = 16

    var lanes: [Lane] = []
    var sections: [Section] = []
    var bpm: Double = 120
    /// Tempokarte des Exports: ein Eintrag je tatsächlichem Wechsel, der erste bei Tick 0 (`bpm`).
    var tempos: [Tempo] = []
    var markers: [Marker] = []
    var meterChanges: [MeterChange] = []
    var endTick = 0

    // MARK: Berechnen

    /// `patterns`: Snapshots je Pattern (Index = Pattern), `names`/`rows`: Spurnamen und Zeilen je
    /// Pattern in Snapshot-Reihenfolge, `order`: Abschnitte (Pattern, Pulse).
    static func render(patterns: [Int: PatternSnapshot], names: [Int: [String]], rows: [Int: [UUID]],
                       patternNames: [Int: String], order: [(pattern: Int, pulses: Int)],
                       bpm: Double, swing: Double, seed: UInt64 = 0x464F46) -> LogicExport {
        var parts: [Part] = []
        var i = 0
        while i < order.count {
            // Gleiche Folgeszenen laufen ohne Neustart weiter.
            let p = order[i].pattern
            var length = order[i].pulses
            var j = i + 1
            while j < order.count, order[j].pattern == p { length += order[j].pulses; j += 1 }
            i = j
            guard let snap = patterns[p] else { parts.append(Part(snapshot: nil, pulses: length)); continue }
            parts.append(Part(snapshot: snap, names: names[p] ?? [], rows: rows[p] ?? [], leads: [],
                              pulses: length, name: patternNames[p] ?? "\(p + 1)"))
        }
        return render(parts: parts, bpm: bpm, swing: swing, seed: seed)
    }

    /// Ein Abschnitt des Exports (v1.20.200, R9x-01): die Spuren, die dort klingen (im Arrangement je Zeile aus ihrer
    /// Quelle), und je Spur der Vorlauf ihres Zyklus am Abschnittsbeginn (Clip-Phase) — wie der Tick sie spielt.
    struct Part {
        var snapshot: PatternSnapshot?
        var names: [String] = []
        var rows: [UUID] = []
        var leads: [Int] = []
        /// Spurinstanzen (Arrangement): läuft dieselbe Spur lückenlos weiter, rechnet der Export mit ihrem Zustand weiter
        /// wie der Tick (`continues`, R9z-01); sonst Einstieg über `join`.
        var trackIDs: [UUID] = []
        /// Raster je Spur (L2b, Codex R78-04): Fortsetzung nur bei gleichem Raster, wie der Tick.
        var rasters: [TimeSignature] = []
        /// Bereiche je Spur (L3b): Pulse ab Abschnittsanfang mit Zykluslage an ihrem Beginn; leer = ganzer Abschnitt
        /// (dann gilt `leads`). Gerendert wird nur in den Bereichen, wie der Tick.
        var spans: [[SectionWindow.Span]] = []
        /// Der erste Einsatz der Spur im Abschnitt beginnt einen eigenen Clip (R1c, Codex 91-7): kein Weiterlauf aus dem
        /// vorigen Abschnitt, wie `continues` im Tick.
        var cuts: [Bool] = []
        var pulses: Int
        var name: String = ""
        /// Tempo des Abschnitts (Etappe 8a); 0 = Grundtempo des Exports.
        var bpm: Double = 0
        /// Weiterlauf je Spur aus dem Plan (Z2a-4): gesetzt, entscheidet er allein (technische Grenze trotz anderem
        /// Stückmeter weiter, Neustart trennt auch bei passender Lage); leer = bisherige Regel.
        var continues: [Bool] = []
    }

    /// Lineare MIDI-Spur (Etappe 5): Ereignisse in Song-Pulsen ab Takt 1, wie der Tick sie im Song-Lauf spielt.
    struct LinearPart {
        var name: String
        var row: UUID
        var route: Int
        var channel: Int
        var events: [MIDIEventSnapshot]
        var muted: Bool
        /// Solo je Abschnitt wie im Tick (`hasSolo` des Abschnitts, R11a-06).
        var solo = false
    }

    /// `focusRow` (Clip ausrollen): nur diese Zeile klingt, ohne Rücksicht auf Stumm/Solo; die übrigen laufen stumm mit
    /// (gleiche Würfelfolge wie im Export), lineare Spuren fallen weg.
    static func render(parts: [Part], bpm: Double, swing: Double, seed: UInt64 = 0x464F46,
                       linear: [LinearPart] = [], focusRow: UUID? = nil, timeline: Timeline? = nil) -> LogicExport {
        // Lineares Solo gilt im ganzen Song (Export nur im Song-Weg), wie aufgetaut (R11b-04).
        let linearSolo = linear.contains { $0.solo }   // wie live: Solo auch bei stummer Spur (R11c-06)
        var out = LogicExport()
        // Abschnittstempi (Etappe 8a): je Abschnitt rechnet der Export mit der Pulsdauer, die der Tick dort spielt
        // (Versatz, Humanize, Mindestdauern in Sekunden). Die Tempokarte nimmt nur echte Wechsel auf.
        func tempo(_ part: Part) -> Double { part.bpm > 0 ? part.bpm : bpm }
        func seconds(_ bpm: Double) -> Double { 60.0 / (bpm * Double(MIDITime.pulsesPerQuarter)) }
        out.bpm = parts.first.map(tempo) ?? bpm
        var at0 = 0
        for part in parts {
            let b = tempo(part)
            if out.tempos.last?.bpm != b { out.tempos.append(Tempo(tick: at0 * Int(tpp), bpm: b)) }
            at0 += part.pulses
        }
        if out.tempos.isEmpty { out.tempos = [Tempo(tick: 0, bpm: bpm)] }
        if let timeline, !timeline.tempos.isEmpty { out.tempos = timeline.tempos; out.bpm = timeline.tempos[0].bpm }
        var laneIndex: [String: Int] = [:]
        var rng = RTRandom(seed: seed)
        var start = 0                                            // Pulse
        // `end` = Zykluslage am Ende, `at` = Ende in Song-Pulsen: fortgesetzt wird nur lückenlos (L3b, Codex 83-9).
        var carry: [UUID: (rt: TrackRuntime, end: Int, meter: TimeSignature, raster: TimeSignature?, at: Int)] = [:]
        var leftSeconds = 0.0                                    // Pulsdauer vor dem Abschnitt (negativer Nudge, Codex 131)
        for part in parts {
            let length = part.pulses
            let pulseSeconds = seconds(tempo(part))
            defer { leftSeconds = pulseSeconds }
            guard let snap = part.snapshot else { start += length; continue }
            out.sections.append(Section(name: part.name, tick: start * Int(tpp), meter: snap.meter))
            for (k, t) in snap.tracks.enumerated() {
                let row = k < part.rows.count ? part.rows[k] : UUID()
                // Je Zeile und Ausgang eine Spur (10a-02): spielt eine Zeile in einem Abschnitt woandershin, getrennt.
                let key = "\(row)|\(t.route)|\(t.route >= 0 ? 0 : t.midiChannel)|\(t.parameter != nil || t.ccUnresolved)"
                let li: Int
                if let x = laneIndex[key] { li = x } else {
                    li = out.lanes.count; laneIndex[key] = li
                    out.lanes.append(Lane(name: k < part.names.count ? part.names[k] : "Track \(li + 1)",
                                          row: k < part.rows.count ? part.rows[k] : nil, route: t.route,
                                          parameterBound: t.parameter != nil || t.ccUnresolved))
                }
                let muted = focusRow.map { row != $0 }
                    ?? (t.isMuted || ((snap.hasSolo || linearSolo) && !t.isSolo))   // eine Solo-Menge (R11b-04)
                guard !t.isAudioLoop else { continue }
                let channel = t.route >= 0 ? 1 : max(1, min(16, t.midiChannel))
                let offsetPulses = t.timingOffset / pulseSeconds
                let id = k < part.trackIDs.count ? part.trackIDs[k] : nil
                // Wie der Tick (`continues`): nur bei gleicher Taktart (R9za-01).
                // Und bei gleichem Raster der Spur (L2b, Codex R77-04): gleiche Zykluslänge.
                let raster: TimeSignature? = k < part.rasters.count ? part.rasters[k] : nil
                // Teilstücke: der ganze Abschnitt oder seine Bereiche (L3b).
                let own = k < part.spans.count ? part.spans[k] : []
                let pieces = own.isEmpty
                    ? [SectionWindow.Span(from: 0, to: length, lead: k < part.leads.count ? part.leads[k] : 0)] : own
                let cut = k < part.cuts.count && part.cuts[k]
                for (n, piece) in pieces.enumerated() {
                    let lead = max(0, piece.lead)
                    let from = max(0, min(length, piece.from)), len = max(0, min(length, piece.to) - from)
                    guard len > 0 else { continue }
                    // Fortsetzung: Zustand am Ende des vorigen Teilstücks, wenn derselbe Zyklus lückenlos weiterläuft.
                    // Wie der Tick (R1c, Codex 91-7): nur in den ersten Bereich ab dem Abschnittsanfang und ohne Schnitt —
                    // jeder weitere Bereich im Abschnitt ist ein eigener Einstieg.
                    var state: TrackRuntime? = nil
                    if k < part.continues.count {
                        // Entscheidung des Plans (Z2a-4): nur lückenlos und nur im ersten Teilstück ab Abschnittsanfang.
                        if part.continues[k], n == 0, from == 0, !cut, let id, let c = carry[id], c.at == start + from {
                            state = c.rt
                        }
                    } else if n == 0, from == 0, !cut, let id, let c = carry[id], c.at == start + from, c.end == lead,
                              c.meter == snap.meter, c.raster == raster { state = c.rt }
                    // Stumm (auch über Solo) läuft die Spur im Tick weiter; ihr Ergebnis fällt weg (R9z-01).
                    var scratch = Lane(name: "")
                    if muted {
                        Self.renderTrack(t.lane, startPulse: Double(start + from - lead), lengthPulses: Double(lead + len),
                                         offsetPulses: offsetPulses, swing: swing, channel: channel, rng: &rng, into: &scratch,
                                         humanize: Humanize(time: t.humanTime, velocity: t.humanVelocity),
                                         pulseSeconds: pulseSeconds, diceSeed: t.diceSeed, emitFrom: Double(lead), state: &state,
                                         muted: true, edgePulse: lead - from, leftPulseSeconds: leftSeconds)
                    } else {
                        let before = out.lanes[li].played.count
                        Self.renderTrack(t.lane, startPulse: Double(start + from - lead), lengthPulses: Double(lead + len),
                                         offsetPulses: offsetPulses, swing: swing, channel: channel, rng: &rng,
                                         into: &out.lanes[li],
                                         humanize: Humanize(time: t.humanTime, velocity: t.humanVelocity),
                                         pulseSeconds: pulseSeconds, diceSeed: t.diceSeed, emitFrom: Double(lead), state: &state,
                                         edgePulse: lead - from, leftPulseSeconds: leftSeconds)
                        for j in before..<out.lanes[li].played.count { out.lanes[li].played[j].order = k }
                    }
                    if let id, let st = state { carry[id] = (st, lead + len, snap.meter, raster, start + from + len) }
                }
            }
            start += length
        }
        out.endTick = start * Int(tpp)
        if let timeline {
            out.markers = timeline.markers
            out.meterChanges = timeline.meters
        } else {
            out.markers = out.sections.map { Marker(tick: $0.tick, name: $0.name) }
            for s in out.sections where out.meterChanges.last?.meter != s.meter {
                out.meterChanges.append(MeterChange(tick: s.tick, meter: s.meter))
            }
        }
        // Lineare MIDI-Spuren nach den Abschnitten in der Spurfolge (der Tick gibt sie vor den Spuren des Pulses aus;
        // im gemeinsamen Buch zählt der Puls zuerst).
        // Abschnittsgrenzen mit ihrer Solo-Menge (je Puls wie live).
        var soloRanges: [(from: Int, to: Int, solo: Bool, pulseSeconds: Double)] = []
        var at = 0
        for part in parts {
            soloRanges.append((at, at + part.pulses, (part.snapshot?.hasSolo ?? false) || linearSolo, seconds(tempo(part))))
            at += part.pulses
        }
        for lp in linear where !lp.muted && focusRow == nil {
            let li = out.lanes.count
            out.lanes.append(Lane(name: lp.name, row: lp.row, route: lp.route))
            var r = 0
            for e in lp.events where e.pulse < start {
                while r < soloRanges.count, soloRanges[r].to <= e.pulse { r += 1 }
                if r < soloRanges.count, soloRanges[r].solo, !lp.solo { continue }
                // Mindestdauer 5 ms im Tempo des Abschnitts, in dem das Ereignis klingt.
                let pulseSeconds = r < soloRanges.count ? soloRanges[r].pulseSeconds : seconds(bpm)
                out.lanes[li].played.append(Played(at: Double(e.pulse) + e.fraction, dur: max(e.durationPulses, 0.005 / pulseSeconds),
                                                   pitch: e.pitch, value: e.velocity, emit: Double(e.pulse), first: true,
                                                   channel: lp.channel))
            }
        }
        // Über Tempokanten (Codex 73): Der Tick plant Versatz, Humanize und Notenlängen als Zeit im Tempo des Pulses, in dem
        // er das Ereignis ausgibt — die Datei legt Beginn und Ende aber auf die stückweise Zeitachse. Daher Beginn und Ende
        // als Sekunden ab dem Ausgabepuls rechnen und auf der Zeitachse zurück in Pulse legen. Ohne Tempowechsel gleich.
        if out.tempos.count > 1 {
            let axis = TempoAxis(parts.map { (pulses: $0.pulses, pulseSeconds: seconds(tempo($0))) })
            for k in out.lanes.indices {
                out.lanes[k].played = out.lanes[k].played.map { axis.remap($0) }
            }
        }
        // Notenbuch wie live (R29-07), Ende höchstens am Songende (dort hält der Transport an).
        let end = Double(start)
        func tick(_ pulse: Double) -> Int { max(0, Int((pulse * tpp).rounded())) }
        // Controller erst nach der Umrechnung in Ticks (Codex 131).
        for k in out.lanes.indices {
            for e in out.lanes[k].played where e.pitch < 0 {
                out.lanes[k].controls.append(Control(tick: tick(e.at), number: e.number, value: e.value, channel: e.channel))
            }
            out.lanes[k].played.removeAll { $0.pitch < 0 }
        }
        // Ein Buch je Ausgang wie live (10a-05): Spuren auf dasselbe Instrument bzw. auf externes MIDI teilen es
        // (Kanal und Ton sind Teil des Schlüssels).
        var notesOf = Array(repeating: [Note](), count: out.lanes.count)
        for route in Set(out.lanes.map { max(-1, $0.route) }) {
            var shared: [Played] = []
            for k in out.lanes.indices where max(-1, out.lanes[k].route) == route {
                shared += out.lanes[k].played.map { var p = $0; p.src = k; return p }
            }
            for n in Self.noteBook(shared) {
                guard n.pitch >= 0, n.at < end else { continue }
                let a = tick(n.at)
                guard a < out.endTick else { continue }
                let b = min(max(a + 1, tick(min(end, n.at + n.dur))), out.endTick)
                notesOf[n.src].append(Note(tick: a, length: b - a, pitch: n.pitch, velocity: n.value, channel: n.channel,
                                           emit: Int((n.emit ?? n.at).rounded(.down))))
            }
        }
        for k in out.lanes.indices {
            out.lanes[k].notes = notesOf[k]
            out.lanes[k].played = []
            // Controller hinter dem Songende (Versatz, Swing) gehören nicht mehr dazu (R29b-07).
            out.lanes[k].controls.removeAll { $0.tick >= out.endTick }
        }
        return out
    }

    /// Stückweise Zeitachse der Abschnitte (Pulse ↔ Sekunden); vor dem ersten und hinter dem letzten Abschnitt mit
    /// dessen Pulsdauer fortgesetzt.
    struct TempoAxis {
        private var starts: [Double] = [], secs: [Double] = [], ps: [Double] = []

        init(_ parts: [(pulses: Int, pulseSeconds: Double)]) {
            var p = 0.0, s = 0.0
            for part in parts where part.pulses > 0 && part.pulseSeconds > 0 {
                starts.append(p); secs.append(s); ps.append(part.pulseSeconds)
                p += Double(part.pulses); s += Double(part.pulses) * part.pulseSeconds
            }
            if starts.isEmpty { starts = [0]; secs = [0]; ps = [60.0 / (120 * Double(MIDITime.pulsesPerQuarter))] }
        }

        private func segment(pulse p: Double) -> Int { max(0, (starts.lastIndex { $0 <= p }) ?? 0) }
        func pulseSeconds(at p: Double) -> Double { ps[segment(pulse: p)] }
        func seconds(atPulse p: Double) -> Double { let i = segment(pulse: p); return secs[i] + (p - starts[i]) * ps[i] }
        func pulse(atSeconds s: Double) -> Double {
            let i = max(0, (secs.lastIndex { $0 <= s }) ?? 0)
            return starts[i] + (s - secs[i]) / ps[i]
        }

        /// Ereignis aus der Rechnung im Tempo seines Ausgabepulses auf die Zeitachse legen: Versatz und Dauer gelten als
        /// Zeit ab dem Ausgabepuls (wie der Tick sie in Host-Zeit plant).
        func remap(_ e: Played) -> Played {
            let base = (e.emit ?? e.at).rounded(.down)
            let local = pulseSeconds(at: base)
            let s = seconds(atPulse: base) + (e.at - base) * local
            var out = e
            out.at = pulse(atSeconds: s)
            out.dur = max(0, pulse(atSeconds: s + e.dur * local) - out.at)
            return out
        }
    }

    /// Ein gespieltes Ereignis in Pulsen ab Abschnittsbeginn (Spurversatz und Swing eingerechnet).
    /// `pitch < 0`: Controller-Wert `value` (CC-Spur). `tie`: Drone (verlängert statt neu anzuschlagen).
    struct Played: Equatable { var at: Double; var dur: Double; var pitch: Int; var value: Int; var tie = false
                               /// Herkunftsspur im gemeinsamen Notenbuch eines Ausgangs (10a-05).
                               var src = 0
                               /// Puls, in dem der Tick das Ereignis ausgibt (ohne Versatz/Nudge/Humanize); nil = `at`.
                               /// Das Buch arbeitet in dieser Reihenfolge wie live (10b-03).
                               var emit: Double? = nil
                               /// Vor den Pattern-Spuren desselben Pulses ausgegeben (lineare Spur, R11a-07).
                               var first = false
                               var channel = 1
                               /// Lage der Spur im Snapshot ihres Abschnitts (Codex 94-4): im selben Ausgabepuls gibt der Tick
                               /// in dieser Reihenfolge aus, nicht in der Reihenfolge der ersten Verwendung der Exportspur.
                               var order = 0
                               /// Controller-Nummer eines CC-Werts (`pitch < 0`): CC laufen bis zur Umrechnung über die
                               /// Tempokanten mit (Codex 131).
                               var number = 0 }

    /// Spielt eine Spur `len` Pulse lang nach den Regeln von `TickKernel.advanceSteps` (auch für Freeze).
    static func play(_ lane: LaneSnapshot, lengthPulses len: Double, offsetPulses off: Double,
                     swing: Double, rng: inout RTRandom, humanize: Humanize = Humanize(),
                     pulseSeconds: Double = 0, diceSeed: UInt64 = 0,
                     emitFrom: Double = 0, cutAtFire: Bool = false) -> [Played] {
        // `emitFrom`: Einstieg mit Vorlauf — Zustand über `join` wie im Tick, Ausgabe ab diesem Puls. `cutAtFire`: nur
        // Pulse vor dem Ende (am Abschnittsende wechselt der Tick vor der Step-Schleife, R9x-04). Freeze lässt beides aus.
        var out: [Played] = []
        if case let .midi(events, loopPulses) = lane.payload {
            guard loopPulses > 0, !events.isEmpty else { return [] }
            var base = 0.0
            while base < len {
                for e in events {
                    let at = base + Double(e.pulse) + e.fraction
                    // Erst ab dem Einstieg (R9y-01): der Tick spielt ein Ereignis in dem Puls, in dem es liegt.
                    guard at < len, at.rounded(.down) >= emitFrom else { continue }
                    // Mindestdauer wie im Tick: 5 ms (10a-10).
                    let minDur = pulseSeconds > 0 ? 0.005 / pulseSeconds : 0
                    out.append(Played(at: at + off, dur: max(minDur, e.durationPulses), pitch: e.pitch, value: e.velocity, emit: at))
                }
                base += Double(loopPulses)
            }
            return out
        }
        var rt = TrackRuntime()
        var from = 0
        if emitFrom >= 1 {                                   // Einstieg wie im Tick: `join` bis vor den Abschnitt
            from = Int(emitFrom)
            TickKernel.join(&rt, lane: lane, lastPulse: from - 1, diceSeed: diceSeed)
        }
        out += playSteps(lane, runtime: &rt, fromPulse: from, lengthPulses: len, offsetPulses: off, swing: swing,
                         rng: &rng, humanize: humanize, pulseSeconds: pulseSeconds, diceSeed: diceSeed,
                         emitFrom: emitFrom, cutAtFire: cutAtFire)
        return out
    }

    /// Steps Puls für Puls genau wie `TickKernel.advanceSteps` (v1.20.202, R9z-01): Akkumulator, Grenzregel,
    /// `advance`, Rasterplatz und Zeitkorrektur sind dieselben Rechnungen — keine Summe über den ganzen Clip, die vom Tick
    /// abweichen könnte. `runtime` läuft weiter (Fortsetzung über Abschnitte). `cutAtFire`: nur Pulse vor dem Ende
    /// (Abschnitt); sonst auch der Puls am Ende, wenn sein Step davor liegt (Freeze-Schleife).
    static func playSteps(_ lane: LaneSnapshot, runtime rt: inout TrackRuntime, fromPulse from: Int, lengthPulses len: Double,
                          offsetPulses off: Double, swing: Double, rng: inout RTRandom, humanize: Humanize,
                          pulseSeconds: Double, diceSeed: UInt64, emitFrom: Double, cutAtFire: Bool,
                          muted: Bool = false, edgePulse: Int = -1, leftPulseSeconds: Double = 0) -> [Played] {
        var out: [Played] = []
        let ts = TrackSnapshot(lane: lane, midiChannel: 1, isMuted: false, isSolo: false, timingOffset: 0, diceSeed: diceSeed)
        let fixed = diceSeed != 0
        let last = cutAtFire ? Int(len.rounded(.up)) - 1 : Int(len.rounded(.up))
        guard from <= last else { return out }
        for p in from...last {
            if rt.armed {
                rt.armed = false
            } else {
                rt.pulseAccumulator += 1.0
                let pps = lane.pulses(ofStep: TickKernel.gridStep(rt, ts))
                guard rt.pulseAccumulator + TickKernel.boundaryEpsilon >= pps else { continue }
                rt.pulseAccumulator -= pps
            }
            let t = Double(p) - max(0, rt.pulseAccumulator)         // Zeit des Steps (Zeitkorrektur wie im Tick)
            if !cutAtFire, t >= len - TickKernel.boundaryEpsilon { break }
            let k = TickKernel.advance(&rt, snap: ts, rng: &rng)
            // Stumm (Mute/Solo): wie im Tick nach dem Advance Schluss — keine Würfe, keine Ausgabe (R9za-07).
            if muted { continue }
            let index = rt.fired &- 1
            let emit = Double(p) >= emitFrom
            // Zeitbasis wie im Tick (Codex 132): ausgegeben im Puls `p`; der Überschuss (ideale Stepzeit vor `p`) und ein
            // negativer Nudge zählen in der Pulsdauer links davon — an einer Tempokante die des vorigen Abschnitts —,
            // Swing, Versatz und Gate in der des Abschnitts. `at` ist in Pulsen des Abschnitts ab `p` gerechnet.
            let leftScale = p == edgePulse && leftPulseSeconds > 0 && pulseSeconds > 0 ? leftPulseSeconds / pulseSeconds : 1
            let tOut = Double(p) - max(0, rt.pulseAccumulator) * leftScale
            let out0 = Double(p)
            var stepRng = RTRandom.keyed(diceSeed, index, 2)
            let stepPulses = lane.pulses(ofStep: TickKernel.gridStep(rt, ts))
            let swingDelay = k % 2 == 1 ? stepPulses * ((swing / 100.0) - 0.5) * 0.66 : 0
            switch lane.payload {
            case let .cc(values, _, isMuted):
                guard !isMuted, k < values.count, emit else { continue }
                out.append(Played(at: tOut + swingDelay + off, dur: 0, pitch: -1, value: max(0, min(127, values[k])), emit: out0))
            case let .step(steps):
                guard k < steps.count else { continue }
                let step = steps[k]
                // Würfe wie im Tick verbrauchen, auch wenn der Step vor dem Einstieg liegt.
                guard step.isActive, !step.isHold,
                      (fixed ? stepRng.nextUnitDouble() : rng.nextUnitDouble()) <= step.probability else { continue }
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
                    if humanize.time > 0 {
                        human = ((fixed ? stepRng.nextUnitDouble() : rng.nextUnitDouble()) * 2 - 1) * humanize.time
                    }
                    if humanize.velocity > 0 {
                        let u = fixed ? stepRng.nextUnitDouble() : rng.nextUnitDouble()
                        vel = max(1, min(127, vel + Int(((u * 2 - 1) * Double(humanize.velocity)).rounded())))
                    }
                    // Negativer Nudge im Tempo links der Kante wie im Tick (Codex 131): am ersten Puls nach einem
                    // Tempowechsel die Pulsdauer davor, hier in Pulse des Abschnitts umgerechnet.
                    let nudgeScale = step.nudge < 0 ? leftScale : 1
                    var feel = off + step.nudge * stepPulses * nudgeScale
                    if pulseSeconds > 0 { feel = max(-TrackData.maxTimingOffset / pulseSeconds, feel + human / pulseSeconds) }
                    let on = tOut + swingDelay + feel + Double(r) * rInterval
                    guard emit else { continue }
                    for note in step.notes {
                        // Mindestdauer wie im Tick: 10 ms (10a-10), Drone ausgenommen.
                        let minDur = (pulseSeconds > 0 && !step.isDrone) ? 0.010 / pulseSeconds : 0
                        out.append(Played(at: on, dur: max(minDur, dur), pitch: note, value: vel, tie: step.isDrone, emit: out0))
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
        // Reihenfolge der Ausgabe: Puls des Ticks, darin Spurreihenfolge, dann Zeit (10b-03).
        func order(_ a: Played, _ b: Played) -> Bool {
            let ea = (a.emit ?? a.at).rounded(.down), eb = (b.emit ?? b.at).rounded(.down)
            if ea != eb { return ea < eb }
            if a.first != b.first { return a.first }
            if a.order != b.order { return a.order < b.order }
            if a.src != b.src { return a.src < b.src }
            return (a.at, a.pitch) < (b.at, b.pitch)
        }
        for n in played.filter({ $0.pitch >= 0 }).sorted(by: order) {
            let key = n.pitch * 16 + max(0, n.channel - 1)
            if let i = open[key] {
                let end = out[i].at + out[i].dur
                if n.tie, end >= n.at { out[i].dur = max(out[i].dur, n.at + n.dur - out[i].at); continue }
                if end > n.at {
                    let newEnd = max(n.at + n.dur, end)
                    var m = n; m.dur = newEnd - n.at
                    // Off auf dem neuen On (Neuanschlag); liegt die frühere Note selbst später (Versatz), endet sie mit
                    // der neuen — live trifft ihr Anschlag eine klingende Taste, das gemeinsame Off beendet beide.
                    if out[i].at <= n.at { out[i].dur = n.at - out[i].at } else { out[i].dur = newEnd - out[i].at }
                    open[key] = out.count; out.append(m); continue
                }
            }
            open[key] = out.count
            out.append(n)
        }
        return out.filter { $0.dur > 0 } + played.filter { $0.pitch < 0 }
    }

    private static func renderTrack(_ lane: LaneSnapshot, startPulse s0: Double, lengthPulses len: Double,
                                    offsetPulses off: Double, swing: Double, channel: Int,
                                    rng: inout RTRandom, into out: inout Lane,
                                    humanize: Humanize = Humanize(), pulseSeconds: Double = 0, diceSeed: UInt64 = 0,
                                    emitFrom: Double = 0, state: inout TrackRuntime?, muted: Bool = false,
                                    edgePulse: Int = -1, leftPulseSeconds: Double = 0) {
        func tick(_ pulse: Double) -> Int { max(0, Int((pulse * tpp).rounded())) }
        var number = 0
        if case let .cc(_, n, _) = lane.payload { number = max(0, min(127, n)) }
        let played: [Played]
        switch lane.payload {
        case .step, .cc:
            var rt = state ?? TrackRuntime()
            var from = Int(emitFrom)
            if state == nil, from >= 1 { TickKernel.join(&rt, lane: lane, lastPulse: from - 1, diceSeed: diceSeed) }
            if state == nil, from < 1 { from = 0 }
            played = playSteps(lane, runtime: &rt, fromPulse: from, lengthPulses: len, offsetPulses: off, swing: swing,
                               rng: &rng, humanize: humanize, pulseSeconds: pulseSeconds, diceSeed: diceSeed,
                               emitFrom: emitFrom, cutAtFire: true, muted: muted,
                               edgePulse: edgePulse, leftPulseSeconds: leftPulseSeconds)
            state = rt
        default:
            played = play(lane, lengthPulses: len, offsetPulses: off, swing: swing, rng: &rng,
                          humanize: humanize, pulseSeconds: pulseSeconds, diceSeed: diceSeed,
                          emitFrom: emitFrom, cutAtFire: true)
        }
        for e in played {
            // Auch CC über `played` (Codex 131): Ausgabepuls und Versatz bleiben bis zur Umrechnung über Tempokanten.
            var p = e; p.at = s0 + e.at; p.emit = e.emit.map { s0 + $0 }; p.channel = channel
            if e.pitch < 0 { p.number = number }
            out.played.append(p)
        }
    }

    // MARK: Standard-MIDI-Datei

    func midiFile() -> Data {
        var tracks: [Data] = []
        // Spur 0: Tempo (je Wechsel, Etappe 8a), Taktarten, Marker.
        var meta: [(Int, [UInt8])] = []
        for t in (tempos.isEmpty ? [Tempo(tick: 0, bpm: bpm)] : tempos) {
            let usq = Self.microsecondsPerQuarter(t.bpm)
            meta.append((t.tick, [0xFF, 0x51, 0x03, UInt8((usq >> 16) & 0xFF), UInt8((usq >> 8) & 0xFF), UInt8(usq & 0xFF)]))
        }
        // FF58 nur Taktarten, FF06 nur Marker (Codex 118 §.403): aus ihren eigenen Listen.
        for m in meterChanges {
            let dd = UInt8(max(0, Int(log2(Double(max(1, m.meter.denominator))))))
            meta.append((m.tick, [0xFF, 0x58, 0x04, UInt8(m.meter.numerator), dd, 24, 8]))
        }
        for m in markers {
            meta.append((m.tick, [0xFF, 0x06] + Self.vlq(m.name.utf8.count) + Array(m.name.utf8)))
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
        // SMF erlaubt höchstens vier VLQ-Bytes je Delta (Codex 131): längere Pausen mit leeren Textereignissen teilen.
        func delta(_ v: Int) -> Data {
            var v = max(0, v), out = Data()
            while v > maxDelta { out += vlq(maxDelta) + [0xFF, 0x01, 0x00]; v -= maxDelta }
            return out + vlq(v)
        }
        for (t, bytes) in sorted {
            d += delta(t - last); d += bytes; last = max(last, t)
        }
        d += delta(end - last) + [0xFF, 0x2F, 0x00]
        return d
    }

    /// Größtes Delta in vier VLQ-Bytes.
    static let maxDelta = 0x0FFF_FFFF

    /// FF 51: Mikrosekunden je Viertel, 24 Bit (1…0xFFFFFF).
    static func microsecondsPerQuarter(_ bpm: Double) -> Int {
        max(1, min(0xFF_FFFF, Int((60_000_000 / max(1, bpm)).rounded())))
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
