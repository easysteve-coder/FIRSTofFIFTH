import Foundation

/// Akkordnamen im Zusammenhang des Patterns (v1.20.89, Stephan: „die Akkordbezeichnungen stimmen
/// nicht (enharmonische Verwechslung)“).
///
/// - Vorzeichen nach der Tonart: Eine eingestellte Skala der Spur gilt; sonst die Dur-Tonart,
///   in der die meisten Töne aller Notenspuren des Patterns liegen. Danach heißen die schwarzen
///   Tasten mit b (As, Des …) oder mit # (Fis, Cis …).
/// - Grundton vom Bass: Eine tiefere Spur (bevorzugt mit „Bass“ im Namen) liefert ihren Ton beim
///   Anschlag des Akkords und den Ton auf der Eins des Takts. Ergeben die Akkordtöne mit einem
///   dieser Töne als Grundton einen bekannten Akkord, heißt er so (Klavier ohne Grundton: As C Es G
///   über F = Fm9). Sonst der Name aus den Akkordtönen, mit „/Bass“, wenn der Bass etwas anderes spielt.
///
/// Rein und ohne Zustand; die Engine rechnet auf Main nach jeder Veröffentlichung.
enum ChordNamer {
    static let sharpNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    static let flatNames  = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"]
    /// C-Dur und Unklares: die üblichen Namen der Leadsheets.
    static let neutralNames = ["C", "Db", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
    /// Kennung für „keine eindeutige Tonart“ (Gleichstand zwischen Kreuz- und B-Tonart).
    static let neutralKey = -1

    /// Akkordarten (Abstände vom Grundton). Ein fehlender Quint-Ton zählt nicht als Unterschied.
    static let types: [(Set<Int>, String)] = [
        ([0, 4, 7, 11, 2, 9], "maj13"), ([0, 4, 7, 10, 2, 9], "13"), ([0, 3, 7, 10, 2, 9], "m13"),
        ([0, 3, 7, 10, 2, 5], "m11"), ([0, 4, 7, 10, 2, 5], "11"), ([0, 4, 7, 11, 2, 6], "maj9♯11"),
        ([0, 4, 7, 11, 2], "maj9"), ([0, 4, 7, 10, 2], "9"), ([0, 3, 7, 10, 2], "m9"),
        ([0, 3, 7, 11, 2], "m(maj9)"), ([0, 5, 7, 10, 2], "9sus4"), ([0, 4, 7, 9, 2], "6/9"),
        ([0, 3, 7, 9, 2], "m6/9"), ([0, 4, 7, 10, 1], "7♭9"), ([0, 4, 7, 10, 3], "7♯9"),
        ([0, 4, 7, 10, 6], "7♯11"), ([0, 4, 7, 11, 6], "maj7♯11"),
        ([0, 4, 7, 11], "maj7"), ([0, 4, 7, 10], "7"), ([0, 3, 7, 10], "m7"), ([0, 3, 7, 11], "m(maj7)"),
        ([0, 3, 6, 10], "m7♭5"), ([0, 3, 6, 9], "dim7"), ([0, 4, 8, 10], "7♯5"), ([0, 4, 8, 11], "maj7♯5"),
        ([0, 5, 7, 10], "7sus4"), ([0, 4, 6, 10], "7♭5"),
        ([0, 4, 7, 9], "6"), ([0, 3, 7, 9], "m6"), ([0, 4, 7, 2], "add9"), ([0, 3, 7, 2], "madd9"),
        ([0, 4, 8], "aug"), ([0, 3, 6], "dim"), ([0, 4, 7], ""), ([0, 3, 7], "m"),
        ([0, 2, 7], "sus2"), ([0, 5, 7], "sus4"), ([0, 7], "5"),
    ]

    // MARK: Tonart

    private static let major: Set<Int> = [0, 2, 4, 5, 7, 9, 11]
    /// Vorrang bei Gleichstand: wenige Vorzeichen zuerst.
    private static let keyOrder = [0, 5, 7, 10, 2, 3, 9, 8, 4, 1, 11, 6]
    private static let flatKeys: Set<Int> = [5, 10, 3, 8, 1, 6]   // Ges-Dur; Fis nur über die Skala der Spur

    /// Dur-Tonart (Grundton 0–11), in der die meisten gewichteten Tonklassen liegen. Passen eine
    /// Kreuz- und eine B-Tonart gleich gut: `neutralKey`.
    static func key(weights: [Double]) -> Int {
        let scores = keyOrder.map { k in (k, (0..<12).reduce(0.0) { $0 + (major.contains(($1 - k + 12) % 12) ? weights[$1] : 0) }) }
        guard let top = scores.map(\.1).max() else { return 0 }
        let best = scores.filter { abs($0.1 - top) < 1e-9 }.map(\.0)
        let flats = best.contains { flatKeys.contains($0) }, sharps = best.contains { $0 != 0 && !flatKeys.contains($0) }
        return flats && sharps ? neutralKey : best[0]
    }

    /// Dur-Tonart einer Skala (Grundton + Abstände): die, die die meisten ihrer Töne enthält.
    static func key(scaleRoot: Int, intervals: [Int]) -> Int {
        var w = [Double](repeating: 0, count: 12)
        for i in intervals { w[(scaleRoot + i) % 12] = 1 }
        return key(weights: w)
    }

    static func names(forKey k: Int) -> [String] {
        if k == 0 || k == neutralKey { return neutralNames }
        return flatKeys.contains(k) ? flatNames : sharpNames
    }

    // MARK: Name

    /// Akkordart mit genau diesem Grundton, wenn alle Töne passen (Quinte darf fehlen).
    static func quality(_ pcs: Set<Int>, root: Int) -> String? {
        let norm = Set(pcs.map { ($0 - root + 12) % 12 })
        guard norm.contains(0) else { return nil }
        for (set, name) in types {
            if norm == set { return name }
            if set.contains(7), !norm.contains(7), norm.union([7]) == set, set.count >= 4 { return name }
        }
        return nil
    }

    /// Bester Grundton nur aus den Akkordtönen (meiste Töne erklärt, dann vollständig).
    static func bestGuess(_ pcs: Set<Int>) -> (root: Int, quality: String)? {
        var best: (root: Int, quality: String, score: Int)?
        for root in 0..<12 {
            let norm = Set(pcs.map { ($0 - root + 12) % 12 })
            for (set, name) in types where set.isSubset(of: norm) {
                let score = set.count * 10 + (norm == set ? 1 : 0)
                if best == nil || score > best!.score { best = (root, name, score) }
            }
        }
        return best.map { ($0.root, $0.quality) }
    }

    /// Name eines Akkords. `basses`: Töne des Basses in der Reihenfolge, in der sie als Grundton
    /// versucht werden; der erste ist der wichtigste. Durchgangstöne des Basses, die zum Akkord
    /// gehören, ändern den Namen nicht.
    static func name(notes: [Int], basses: [Int], names: [String]) -> String? {
        let pcs = Set(notes.map { (($0 % 12) + 12) % 12 })
        guard pcs.count >= 2 || !basses.isEmpty else { return nil }
        for b in basses {
            let r = ((b % 12) + 12) % 12
            if let q = quality(pcs.union([r]), root: r) { return names[r] + q }
        }
        guard pcs.count >= 2, let g = bestGuess(pcs) else { return nil }
        var text = names[g.root] + g.quality
        // Schrägstrich nur für einen Basston außerhalb des Akkords.
        if let sounding = basses.first.map({ (($0 % 12) + 12) % 12 }), !pcs.contains(sounding) { text += "/" + names[sounding] }
        return text
    }

    // MARK: Pattern

    /// Beschriftung aller Akkord-Steps eines Patterns: Spur → (Step → Name). Nur Spuren mit
    /// mindestens einem Akkord-Step; Einzeltöne behalten ihren Notennamen.
    static func labels(for pattern: Pattern) -> [UUID: [Int: String]] {
        let meter = pattern.timeSignature
        let melodic = pattern.tracks.filter { $0.lane.kind == .step && !$0.isDrum && !$0.isAudioLoop }
        var weights = [Double](repeating: 0, count: 12)
        for t in melodic {
            for s in t.lane.steps.prefix(t.lane.stepCount) where s.isActive && !s.isHold {
                for n in s.notes { weights[((n % 12) + 12) % 12] += 1 }
            }
        }
        let patternKey = key(weights: weights)
        var out: [UUID: [Int: String]] = [:]
        for t in melodic {
            let steps = Array(t.lane.steps.prefix(t.lane.stepCount))
            guard steps.contains(where: { $0.isActive && !$0.isHold && Set($0.notes).count > 1 }) || t.lane.fixedNotes.map({ Set($0).count > 1 }) == true
            else { continue }
            let k = t.scaleIndex > 0 && t.scaleIndex < TrackData.scales.count
                ? key(scaleRoot: t.scaleRoot, intervals: TrackData.scales[t.scaleIndex].intervals) : patternKey
            // Skala auf Fis: Kreuze (die Spur nennt ihren Grundton „F#“).
            let spelled = t.scaleIndex > 0 && t.scaleRoot == 6 && k == 6 ? sharpNames : names(forKey: k)
            let bass = bassTrack(for: t, in: melodic)
            let starts = startTimes(t.lane, meter: meter)
            var labels: [Int: String] = [:]
            for (i, s) in steps.enumerated() where s.isActive && !s.isHold {
                let notes = t.lane.fixedNotes ?? s.notes
                guard Set(notes).count > 1 else { continue }
                var basses: [Int] = []
                if let b = bass {
                    let bar = Double(meter.sixteenthsPerBar)
                    let at = starts[i], downbeat = (at / bar).rounded(.down) * bar
                    // Derselbe Akkord wie auf der Eins: dort steht sein Grundton im Bass. Ein neuer
                    // Akkord mitten im Takt: der Bass bei seinem Anschlag zuerst.
                    let sameAsDownbeat = soundingNotes(t, at: downbeat, meter: meter).map(Set.init) == Set(notes)
                    let order = sameAsDownbeat ? [downbeat, at] : [at, downbeat]
                    for time in order { if let n = sounding(b, at: time, meter: meter), !basses.contains(n) { basses.append(n) } }
                    // Nur Töne unter dem Akkord sind Bass.
                    let low = notes.min() ?? 0
                    basses = basses.filter { $0 < low }
                }
                if let n = name(notes: notes, basses: basses, names: spelled) { labels[i] = n }
            }
            if !labels.isEmpty { out[t.id] = labels }
        }
        return out
    }

    /// Bass zu einer Akkordspur: zuerst eine andere Spur mit „bass“ im Namen, sonst die Spur mit
    /// dem tiefsten mittleren Ton, wenn er unter dem tiefsten Akkordton liegt.
    static func bassTrack(for chords: TrackData, in tracks: [TrackData]) -> TrackData? {
        let others = tracks.filter { $0 !== chords && $0.lane.fixedNotes == nil }
        func active(_ t: TrackData) -> [Step] { t.lane.steps.prefix(t.lane.stepCount).filter { $0.isActive && !$0.isHold } }
        if let named = others.first(where: { $0.name.lowercased().contains("bass") && !active($0).isEmpty }) { return named }
        let chordLow = active(chords).flatMap(\.notes).min() ?? 0
        let ranked = others.compactMap { t -> (TrackData, Double)? in
            let ns = active(t).compactMap { $0.notes.min() }
            guard !ns.isEmpty else { return nil }
            return (t, Double(ns.reduce(0, +)) / Double(ns.count))
        }.filter { $0.1 < Double(chordLow) }
        return ranked.min { $0.1 < $1.1 }?.0
    }

    /// Anfang jedes Steps in Sechzehnteln ab Spuranfang; letzter Eintrag = Länge der Schleife.
    static func startTimes(_ lane: LaneData, meter: TimeSignature) -> [Double] {
        var t = 0.0, out: [Double] = []
        for k in 0..<lane.stepCount { out.append(t); t += lane.sixteenths(ofStep: k, meter: meter) }
        out.append(t)
        return out
    }

    /// Tiefster Ton, der auf der Spur zur Zeit `time` (Sechzehntel ab Patternanfang) klingt: der
    /// letzte Anschlag bis dahin innerhalb der Schleife (gehaltene Steps verlängern ihn).
    static func sounding(_ track: TrackData, at time: Double, meter: TimeSignature) -> Int? {
        soundingNotes(track, at: time, meter: meter)?.min()
    }

    /// Alle Töne des letzten Anschlags bis `time` (fester Akkord der Spur, wenn sie einen hat).
    static func soundingNotes(_ track: TrackData, at time: Double, meter: TimeSignature) -> [Int]? {
        let lane = track.lane
        guard lane.stepCount > 0 else { return nil }
        let starts = startTimes(lane, meter: meter)
        let loop = starts[lane.stepCount]
        guard loop > 0 else { return nil }
        let t = time.truncatingRemainder(dividingBy: loop)
        guard var i = starts.lastIndex(where: { $0 <= t + 1e-9 }) else { return nil }
        i = min(i, lane.stepCount - 1)
        for back in 0..<lane.stepCount {
            let k = (i - back + lane.stepCount) % lane.stepCount
            let s = lane.steps[k]
            if s.isActive && !s.isHold { return lane.fixedNotes ?? s.notes }
        }
        return nil
    }
}
