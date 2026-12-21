import Foundation

// MARK: - Bestehendes Pattern in Rezeptform (v1.20.78)
//
// Für „Pattern erweitern“: die KI liest die vorhandenen Spuren so, wie sie sie selbst schreiben
// würde. Nur zum Lesen — übernommen werden die Spuren beim Erweitern unverändert aus dem Modell,
// nicht aus diesem Text. Was das Rezept nicht kennt (lange Steps, Gruppen, Drones, Loop-Spuren),
// steht als Hinweis dabei. Main oder Hintergrund, nie Tick- oder Audiopfad.

enum AssistantPatternExport {
    static let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    static func noteName(_ n: Int) -> String {
        let v = max(0, min(127, n))
        return "\(noteNames[v % 12])\(v / 12 - 1)"
    }

    /// Spuren als JSON-Liste (gekappt auf `maxTracks`), Kanäle mit ihrem Namen.
    static func tracks(of p: Pattern, channelNames: [UUID: String]) -> String {
        let list = p.tracks.prefix(RecipeCompiler.maxTracks).map { track($0, channelNames: channelNames) }
        guard let d = try? JSONSerialization.data(withJSONObject: list, options: [.sortedKeys]),
              let text = String(data: d, encoding: .utf8) else { return "[]" }
        // Eine Spur je Zeile: lesbar und kurz.
        return text.replacingOccurrences(of: "},{\"", with: "},\n{\"")
    }

    static func track(_ t: TrackData, channelNames: [UUID: String]) -> [String: Any] {
        let lane = t.lane
        var o: [String: Any] = ["name": t.name, "steps": lane.stepCount]
        switch t.output {
        case .midi: o["output"] = "midi"; o["midiChannel"] = t.midiChannel
        case .instrument(let id): o["output"] = channelNames[id] ?? "?"
        case .audioLoop: o["output"] = "audio loop"; o["remark"] = "audio loop track (not editable by recipe)"
        }
        let f = TrackData.wholeFraction(num: lane.stepLengthNumerator, den: lane.stepLengthDenominator)
        o["stepLength"] = f.q == 1 ? "\(f.p)" : "\(f.p)/\(f.q)"
        if lane.direction != .forward {
            o["direction"] = RecipeCompiler.directions.first { $0.value == lane.direction }?.key ?? "forward"
        }
        if lane.kind == .midi {
            // MIDI-Spur (v1.20.93): Regionen, im Rezept nicht beschreibbar.
            o["type"] = "midi regions"
            o["remark"] = "MIDI region track (not editable by recipe): \(lane.regions.count) regions, \(lane.regions.reduce(0) { $0 + $1.notes.count }) notes"
            return o
        }
        if lane.kind == .cc {
            o["type"] = "cc"
            if let ref = lane.ccParameter { o["parameter"] = ref.name } else { o["controller"] = lane.ccNumber }
            o["values"] = Array(lane.ccValues.prefix(lane.stepCount))
            return o
        }
        o["type"] = t.isDrum ? "drums" : "notes"
        let steps = Array(lane.steps.prefix(lane.stepCount))
        // Anschläge in drei Klassen wie im Rezept (v1.20.324): X = 127, x = Spuranschlag, g = leise (unter 64);
        // Spuranschlag und Ghost-Anschlag sind die häufigsten Werte ihrer Klasse, Abweichungen stehen als Ereignis.
        func mostCommon(_ values: [Int], _ fallback: Int) -> Int {
            var c: [Int: Int] = [:]
            for v in values { c[v, default: 0] += 1 }
            return c.max { ($0.value, -$0.key) < ($1.value, -$1.key) }?.key ?? fallback
        }
        let struck = steps.filter { $0.isActive && !$0.isHold }
        let velocity = mostCommon(struck.map(\.velocity).filter { $0 >= 64 && $0 < 127 }, 100)
        let ghost = mostCommon(struck.map(\.velocity).filter { $0 < 64 }, 35)
        func expected(_ s: Step) -> Int { s.velocity >= 127 ? 127 : s.velocity < 64 ? ghost : velocity }
        let hits = steps.map { s -> Character in
            guard s.isActive else { return "." }
            if s.isHold { return "-" }
            return s.velocity >= 127 ? "X" : s.velocity < 64 ? "g" : "x"
        }
        if velocity != 100 { o["velocity"] = velocity }
        if struck.contains(where: { $0.velocity < 64 }), ghost != 35 { o["ghost"] = ghost }
        if t.timingOffset != 0 { o["offsetMs"] = (t.timingOffset * 1000 * 10).rounded() / 10 }
        if t.humanize.time > 0 { o["humanizeMs"] = (t.humanize.time * 1000 * 10).rounded() / 10 }
        if t.humanize.velocity > 0 { o["humanizeVelocity"] = t.humanize.velocity }
        // In Vierergruppen wie in der Anleitung (v1.20.82).
        o["hits"] = stride(from: 0, to: hits.count, by: 4).map { String(hits[$0..<min($0 + 4, hits.count)]) }.joined(separator: " ")
        let played = steps.filter { $0.isActive && !$0.isHold }
        // Häufigste Note als Spurnote, abweichende Steps als Ereignisse.
        var counts: [[Int]: Int] = [:]
        for s in played { counts[s.notes, default: 0] += 1 }
        var common: [Int] = played.first?.notes ?? [60]
        var best = 0
        for s in played {                               // Reihenfolge der Steps: bei Gleichstand der erste
            let n = counts[s.notes] ?? 0
            if n > best { best = n; common = s.notes }
        }
        if common.count == 1 { o["note"] = noteName(common[0]) }
        var events: [[String: Any]] = []
        for (i, s) in steps.enumerated() where s.isActive && !s.isHold {
            var e: [String: Any] = [:]
            if s.notes != common || common.count > 1 { e["notes"] = s.notes.map(noteName) }
            if s.probability < 1 { e["probability"] = Int((s.probability * 100).rounded()) }
            if s.ratchet != .x1 { e["ratchet"] = s.ratchet.rawValue }
            if s.velocity != expected(s) { e["velocity"] = s.velocity }
            if s.nudge != 0 { e["nudge"] = Int((s.nudge * 100).rounded()) }
            if !e.isEmpty { e["step"] = i + 1; events.append(e) }
        }
        if !events.isEmpty { o["events"] = events }
        if t.scaleIndex > 0, RecipeCompiler.scaleKeys.indices.contains(t.scaleIndex) {
            o["scale"] = ["root": noteNames[max(0, min(11, t.scaleRoot))], "mode": RecipeCompiler.scaleKeys[t.scaleIndex]]
        }
        var notes: [String] = []
        if lane.isLongStep { notes.append("long steps") }
        if steps.contains(where: { $0.isDrone }) { notes.append("drone steps") }
        if !notes.isEmpty { o["remark"] = "also uses " + notes.joined(separator: ", ") + " (kept when the track is not rewritten)" }
        return o
    }
}
