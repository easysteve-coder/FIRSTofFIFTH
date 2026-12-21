import Foundation

// MARK: - MIDI-Regionen (v1.20.93)
//
// Stephan: „es soll midi spuren in FoF geben und eine entsprechende piano roll … an logic
// orientieren … also midi regionen … sollen auch wie audio spuren aufgezeichnet werden können.“
//
// Eine MIDI-Spur (`LaneKind.midi`) läuft wie jede Spur in ihrer eigenen Schleife. Ihre Länge
// steht wie bei einem langen Step als ein Step der Länge `stepLengthNumerator` Sechzehntel
// (`stepCount` 1, Nenner 1) — so rechnen Song, Spur-1-Ende, Synchroneinstieg und Scrollbreite
// ohne Sonderfall. In der Schleife liegen Regionen, in den Regionen Noten mit freier Lage und
// Länge in Ticks (960 je Viertel, wie Logic). Der Tick-Pfad bekommt die Noten vorberechnet und
// nach Zeit sortiert im Snapshot (`LaneSnapshotPayload.midi`).

enum MIDITime {
    /// Auflösung der Noten (Logic: 960 Ticks je Viertel).
    static let ticksPerQuarter = 960
    /// Takt-Pulse des Sequencers je Viertel (`TimeSignature.pulsesPerBar` rechnet mit 24).
    static let pulsesPerQuarter = 24
    static let ticksPerPulse = ticksPerQuarter / pulsesPerQuarter        // 40
    static let ticksPerSixteenth = ticksPerQuarter / 4                   // 240
    /// Ticks eines Takts in `meter`.
    static func ticksPerBar(_ meter: TimeSignature) -> Int { max(1, meter.pulsesPerBar) * ticksPerPulse }
    /// Schleifenlänge einer MIDI-Spur: höchstens 64 Takte 4/4.
    static let maxLoopSixteenths = 64 * 16
    /// Fachliche Wertgrenzen (Codex R28-02): jede Lage und Länge liegt in einer Schleife, jede
    /// Summe `Regionsbeginn + Notenbeginn + Notenlänge` bleibt damit weit unter `Int.max`.
    /// Gilt beim Dekodieren, beim Klemmen und auf dem Schreibweg `setRegions`.
    static let maxLoopTicks = maxLoopSixteenths * ticksPerSixteenth          // 245.760
    /// Mengen (Codex R28b-03): so groß, dass alles bis v1.20.93 Erzeugbare passt („Schleife
    /// füllen“ mit Sechzehntel-Regionen über 64 Takte = 1024). Eine Datei darüber wird abgelehnt,
    /// eine Bearbeitung darüber nicht ausgeführt (Hinweis) — nie still gekürzt.
    static let maxRegionsPerLane = maxLoopSixteenths
    static let maxNotesPerRegion = 16384
    /// Budget des Ticks je Puls und MIDI-Spur (R28-05, v1.20.115): mehr klingende Noten auf
    /// einem Puls werden beim Snapshot-Bau ausgelassen (gemeldet), gleiche Töne zusammengelegt.
    static let maxNotesPerPulse = 64
    /// Höchstzahl der Ereignisse einer MIDI-Spur im Snapshot.
    static let maxEventsPerLane = 32_768
    /// Höchstzahl der beim Bau gesammelten Noten einer Spur (Arbeitsgrenze, R29-10).
    static let maxRawEventsPerLane = 131_072
    /// Höchstzahl der beim Bau besuchten Noten einer Spur (Arbeitsgrenze auf Main, R29c-04).
    static let maxScanNotesPerLane = 1_048_576
    /// Lineare MIDI-Spur (Etappe 5, v1.20.220): Regionen über das ganze Stück — 64 Szenen zu 64 Takten der längsten
    /// Taktart (16/2 = 32 Viertel, R11a-11).
    static let maxLinearSixteenths = 64 * 64 * 32 * 4
    static let maxLinearTicks = maxLinearSixteenths * ticksPerSixteenth                 // 125.829.120 (131.072 Viertel)
    /// Ereignisse einer linearen Spur im Snapshot (das ganze Stück statt einer Schleife).
    static let maxEventsPerLinearLane = 262_144
}

/// Eine Note in einer Region: Beginn ab Regionsanfang und Länge in Ticks.
struct MIDINote: Equatable, Identifiable, Sendable {
    var id = UUID()
    var start: Int
    var length: Int
    var pitch: Int
    var velocity: Int

    init(id: UUID = UUID(), start: Int, length: Int, pitch: Int, velocity: Int) {
        self.id = id; self.start = start; self.length = length; self.pitch = pitch; self.velocity = velocity
    }

    var end: Int { start + length }

    mutating func clamp(maxTicks: Int = MIDITime.maxLoopTicks) {
        start = max(0, min(maxTicks, start))
        length = max(1, min(maxTicks, length))
        pitch = max(0, min(127, pitch))
        velocity = max(1, min(127, velocity))
    }
}

/// Eine Region: Lage in der Schleife der Spur und Länge in Ticks, dazu ihre Noten.
struct MIDIRegion: Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var start: Int
    var length: Int
    var notes: [MIDINote]
    var takes: RegionTakes<MIDIRegion>?
    var isMuted = false

    init(id: UUID = UUID(), name: String, start: Int, length: Int, notes: [MIDINote] = [], isMuted: Bool = false) {
        self.id = id; self.name = name; self.start = start; self.length = length; self.notes = notes; self.isMuted = isMuted
    }

    var end: Int { start + length }

    /// `maxTicks`: Schleife (64 Takte) bzw. lineare Spur (`maxLinearTicks`).
    mutating func clamp(maxTicks: Int = MIDITime.maxLoopTicks) {
        start = max(0, min(maxTicks, start))
        length = max(MIDITime.ticksPerSixteenth, min(maxTicks, length))
        name = String(name.prefix(40))
        for i in notes.indices { notes[i].clamp(maxTicks: maxTicks) }
        notes.sort { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
    }

    /// Lage und Länge in den fachlichen Grenzen; die Mengen bleiben (siehe `fitsLimits`).
    static func clamped(_ regions: [MIDIRegion], maxTicks: Int = MIDITime.maxLoopTicks) -> [MIDIRegion] {
        var out = regions
        for i in out.indices { out[i].clamp(maxTicks: maxTicks) }
        return out
    }

    /// Hält die Liste die Mengengrenzen ein (Regionen je Spur, Noten je Region)?
    static func fitsLimits(_ regions: [MIDIRegion]) -> Bool {
        regions.count <= MIDITime.maxRegionsPerLane && regions.allSatisfy { $0.notes.count <= MIDITime.maxNotesPerRegion }
    }
}

// Dateiformat: kompakt, Noten als [Beginn, Länge, Ton, Anschlag].
extension MIDIRegion: Codable {
    enum CodingKeys: String, CodingKey { case id, name, start, length, notes, muted, takes }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(takes, forKey: .takes)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(start, forKey: .start)
        try c.encode(length, forKey: .length)
        try c.encode(notes.map { [$0.start, $0.length, $0.pitch, $0.velocity] }, forKey: .notes)
        if isMuted { try c.encode(true, forKey: .muted) }
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        start = try c.decode(Int.self, forKey: .start)
        length = try c.decode(Int.self, forKey: .length)
        let raw = try c.decode([[Int]].self, forKey: .notes)
        guard raw.count <= MIDITime.maxNotesPerRegion else {
            throw DecodingError.dataCorruptedError(forKey: .notes, in: c,
                                                   debugDescription: "more than \(MIDITime.maxNotesPerRegion) notes in one region")
        }
        notes = try raw.map { a in
            guard a.count == 4 else {
                throw DecodingError.dataCorruptedError(forKey: .notes, in: c, debugDescription: "note needs 4 numbers")
            }
            return MIDINote(start: a[0], length: a[1], pitch: a[2], velocity: a[3])
        }
        isMuted = ((try? c.decodeIfPresent(Bool.self, forKey: .muted)) ?? nil) ?? false
        try readTakes(.takes, from: c, decoder: decoder)
    }
}

extension LaneData {
    /// Schreibautorität für die Regionen während einer laufenden Bearbeitung (Codex R28-04, Main):
    /// eine Geste der Regionsspur bzw. der Piano Roll oder ein Aufnahme-Take. Nicht im Format;
    /// schwach gehalten — ein verschwundener Besitzer gibt die Lane frei.
    func claimRegions(_ who: AnyObject) -> Bool {
        if let o = regionsOwner, o !== who { return false }
        regionsOwner = who
        return true
    }
    func releaseRegions(_ who: AnyObject) { if regionsOwner === who { regionsOwner = nil } }
    /// Darf `who` jetzt schreiben (frei oder eigener Besitz)?
    func regionsFree(for who: AnyObject) -> Bool { regionsOwner == nil || regionsOwner === who }
    /// Gehört die Lane gerade einem Aufnahme-Take?
    var regionsRecording: Bool { regionsOwner is MIDIRecorder.Take }

    /// Schleifenlänge der MIDI-Spur in Ticks.
    var midiLoopTicks: Int { max(1, stepLengthNumerator) * MIDITime.ticksPerSixteenth / max(1, stepLengthDenominator) }

    /// Ereignisse für den Tick-Pfad (Main): jede klingende Note einmal, auf die Region und die
    /// Schleife begrenzt, nach Beginn sortiert. `loopPulses` = Länge der Schleife in Pulsen.
    func midiEvents() -> (events: [MIDIEventSnapshot], loopPulses: Int) {
        let r = midiEventsBudgeted()
        return (r.events, r.loopPulses)
    }

    /// Wie `midiEvents`, mit Budget (R28-05): gleiche Töne auf derselben Zeit einmal (der längste),
    /// je Puls höchstens `maxNotesPerPulse` (die frühesten, bei Gleichstand tiefere Töne zuerst),
    /// insgesamt höchstens `maxEventsPerLane`. `dropped` = ausgelassene Noten.
    /// Ergebnis zwischengespeichert bis zur nächsten Änderung der Regionen oder der Schleifenlänge
    /// (R29d-05): Fingerabdrücke und Veröffentlichungen bauen nicht jedes Mal neu.
    /// `cache: false` (Export): baut ohne den Zwischenspeicher zu füllen (R29e-04) — er hält nur,
    /// was Wiedergabe und Freeze-Prüfung ohnehin brauchen; das Array teilt sich mit dem Snapshot.
    func midiEventsBudgeted(cache: Bool = true) -> (events: [MIDIEventSnapshot], loopPulses: Int, dropped: Int, scanCapped: Bool) {
        let key = [regionsRevision, midiLoopTicks]
        if let c = midiBudgetCache, c.key == key { return c.value }
        let v = midiEventsBudgetedUncached()
        if cache { midiBudgetCache = (key, v) } else { midiBudgetCache = nil }
        return v
    }

    private func midiEventsBudgetedUncached() -> (events: [MIDIEventSnapshot], loopPulses: Int, dropped: Int, scanCapped: Bool) {
        let (raw, loopPulses, rawDropped, scanCapped) = midiEventsRaw()
        var out: [MIDIEventSnapshot] = []
        let maxEvents = isLinear ? MIDITime.maxEventsPerLinearLane : MIDITime.maxEventsPerLane
        out.reserveCapacity(min(raw.count, maxEvents))
        var dropped = rawDropped
        var i = 0
        while i < raw.count {
            var j = i
            while j < raw.count, raw[j].pulse == raw[i].pulse { j += 1 }
            // Ein Puls: nach Zeit und Ton, gleiche (Zeit, Ton) zusammenlegen.
            let group = raw[i..<j].sorted { ($0.fraction, $0.pitch, -$0.durationPulses) < ($1.fraction, $1.pitch, -$1.durationPulses) }
            var kept = 0
            var last: MIDIEventSnapshot?
            for e in group {
                if let l = last, l.fraction == e.fraction, l.pitch == e.pitch { dropped += 1; continue }
                last = e
                guard kept < MIDITime.maxNotesPerPulse, out.count < maxEvents else { dropped += 1; continue }
                out.append(e); kept += 1
            }
            i = j
        }
        return (out, loopPulses, dropped, scanCapped)
    }

    private func midiEventsRaw() -> (events: [MIDIEventSnapshot], loopPulses: Int, dropped: Int, scanCapped: Bool) {
        let loop = midiLoopTicks
        var out: [MIDIEventSnapshot] = []
        var dropped = 0
        // Arbeit beim Bau begrenzt (R29-10): Regionen hinter dem Ende zählen nicht, höchstens
        // `maxRawEventsPerLane` Noten werden gesammelt (in Regionsfolge, deterministisch).
        // Zwei Grenzen (R29c-04): gesammelte Noten und besuchte Noten. Verworfen zählt nur, was
        // sichtbar wäre; nach `maxScanNotesPerLane` Besuchen endet der Bau — eigens gemeldet
        // (`scanCapped`), nicht als Notenzahl (R29d-05).
        // Ab v1.20.121 (R29e-03): verdeckte Noten (hinter Regions- oder Schleifenende) kosten nur
        // einen Vergleich und zählen nicht zur Lesegrenze — sie verdrängen keine sichtbare Note.
        // Die Lesegrenze zählt sichtbare Noten. Der Bau läuft einmal je Änderung (Cache).
        var visits = 0
        var scanCapped = false
        scan: for r in regions where !r.isMuted && r.start < loop {
            let regionEnd = min(r.end, loop)
            let limit = min(r.length, regionEnd - r.start)          // sichtbar: Beginn < limit
            for n in r.notes {
                guard n.start < limit, n.length > 0 else { continue }
                visits += 1
                guard visits <= MIDITime.maxScanNotesPerLane else { scanCapped = true; break scan }
                guard out.count < (isLinear ? MIDITime.maxEventsPerLinearLane * 4 : MIDITime.maxRawEventsPerLane) else { dropped += 1; continue }
                let on = r.start + n.start
                let off = min(on + n.length, regionEnd)
                out.append(MIDIEventSnapshot(pulse: on / MIDITime.ticksPerPulse,
                                             fraction: Double(on % MIDITime.ticksPerPulse) / Double(MIDITime.ticksPerPulse),
                                             durationPulses: Double(off - on) / Double(MIDITime.ticksPerPulse),
                                             pitch: n.pitch, velocity: n.velocity))
            }
        }
        out.sort { ($0.pulse, $0.fraction) < ($1.pulse, $1.fraction) }
        return (out, max(1, loop / MIDITime.ticksPerPulse), dropped, scanCapped)
    }

    /// Hat die Spur etwas zu spielen?
    var hasMIDINotes: Bool { regions.contains { !$0.isMuted && !$0.notes.isEmpty } }
}
