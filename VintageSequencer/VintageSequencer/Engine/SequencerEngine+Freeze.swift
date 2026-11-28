import Foundation
import AVFoundation
import Atomics

// MARK: - Freeze wie in Logic (v1.20.113) — Engine-Seite
//
// Main baut aus den Spuren eines Instrumentkanals je Pattern die Ereignisse einer Schleife (nach
// den Regeln der Wiedergabe, `LogicExport.play`), lässt sie offline rendern (`FreezeRenderer`)
// und setzt den Take im Rack ein. Ab dann sind die Spuren des Kanals im Snapshot stumm und eine
// Freeze-Spur je Pattern meldet dem Tick den Schleifenbeginn.
//
// Gültigkeit: je Pattern ein Fingerabdruck aus allem, was den Klang des Kanals bestimmt (Spuren,
// Tempo, Swing, Taktart, Abtastrate, Plug-in-Kette). Weicht er ab — jede Änderung über jeden
// Schreibweg —, taut der Kanal vor dem nächsten Snapshot auf (`validateFreezes`). Was das Plug-in
// selbst braucht (Editor, Vorhören, Learn, KI-Klang), weckt es über `InstrumentRack.wake` und taut
// ebenfalls auf. Kein Undo (wie Ruhen; der Schalter `frozen` reist mit dem Projekt).

struct FreezeRecord {
    var fingerprints: [Int: Int]
    var loopPulses: [Int: Int]
    var preroll: Double
    /// Speicher des Takes (Budget, R29-05).
    var bytes = 0
}

final class FreezeJobHandle {
    let cancelled = ManagedAtomic<Bool>(false)
    var fingerprints: [Int: Int] = [:]
    /// Dokument beim Start (R29-02): ein Auftrag aus einem abgelösten Dokument setzt nichts ein.
    var document = 0
    /// Geschätzter Höchstbedarf (Budget, R29-05).
    var bytes = 0
}

private final class UnitBox: @unchecked Sendable { let units: [AVAudioUnit]; init(_ u: [AVAudioUnit]) { units = u } }
private final class JobBox: @unchecked Sendable { let job: FreezeJob; init(_ j: FreezeJob) { job = j } }

extension SequencerEngine {

    static let maxFreezeBars = 64
    static let maxFreezeSeconds = 180.0
    static let maxFreezePreroll = 0.05
    /// Mindestdauer wie im Tick (R29b-06): MIDI-Regionen 5 ms, Steps 10 ms.
    static let minMIDIGate = 0.005
    static let minStepGate = 0.010
    /// Speicher aller Takes und laufenden Aufträge zusammen (R29-05).
    static let maxFreezeBytes = 1_500_000_000

    // MARK: Identität und Eingaben

    /// Runtime-Identität der Freeze-Spur eines Kanals in einem Pattern (stabil, ohne Speicher).
    static func freezeTrackID(channel: UUID, pattern: Int) -> UUID {
        var u = channel.uuid
        u.15 ^= UInt8(truncatingIfNeeded: pattern &+ 1); u.14 ^= 0xF7; u.13 ^= 0x3C
        return UUID(uuid: u)
    }

    /// Track- und Freeze-Identitäten eines Patterns (Runtime-Slots). Spuren eines eingefrorenen
    /// Kanals brauchen keinen Slot (stumm), eine Freeze-Spur nur, wo es einen Take gibt (R29-08):
    /// die Zahl der Slots wächst durch Freeze nie.
    /// `assuming`: ein Kanal mit diesem Record zählt als eingefroren (Prüfung vor dem Einsetzen, R29b-04).
    func runtimeIDs(of p: Int, assuming extra: (UUID, FreezeRecord)? = nil, without: UUID? = nil) -> [UUID] {
        guard patterns.indices.contains(p) else { return [] }
        let pat = patterns[p]
        var records = freezeRecords.filter { rack.freezeRoute($0.key) != nil }
        if let extra { records[extra.0] = extra.1 }
        if let without { records[without] = nil }
        guard !records.isEmpty else { return pat.tracks.map(\.id) }
        var frozen = Set<UUID>()
        for id in records.keys { for t in freezeTracks(pat, channel: id) { frozen.insert(t.id) } }
        // Spur 1 behält ihren Slot (Patternwechsel „Ende von Spur 1“ braucht ihre Runtime).
        return pat.tracks.enumerated().filter { $0.offset == 0 || !frozen.contains($0.element.id) }.map(\.element.id)
            + records.compactMap { id, r in r.loopPulses[p] != nil ? Self.freezeTrackID(channel: id, pattern: p) : nil }
    }

    /// Spuren eingefrorener Kanäle in einem Pattern.
    func frozenTrackIDs(_ pat: Pattern) -> Set<UUID> {
        var out = Set<UUID>()
        for id in freezeRecords.keys where rack.freezeRoute(id) != nil {
            for t in freezeTracks(pat, channel: id) { out.insert(t.id) }
        }
        return out
    }

    /// Hörbare Spuren des Kanals wie live (R29-03): ungemutet; ist eine davon solo, nur die soloen.
    func audibleFreezeTracks(_ pat: Pattern, channel: UUID) -> [TrackData] {
        let audible = freezeTracks(pat, channel: channel).filter { !$0.isMuted }
        return audible.contains(where: \.isSolo) ? audible.filter(\.isSolo) : audible
    }

    /// Spuren eines Patterns, die den Kanal spielen (Noten- und CC-Spuren).
    func freezeTracks(_ pattern: Pattern, channel: UUID) -> [TrackData] {
        pattern.tracks.filter { t in
            guard case .instrument(let id) = t.output, id == channel else { return false }
            return rack.resolve(t.output) != .missing
        }
    }

    private func pluginSignature(_ channel: UUID) -> Int {
        var h = Hasher()
        if let d = rack.channel(channel) {
            if let i = d.instrument { h.combine(i.componentKey); h.combine(i.bypassed) }
            for e in d.effects { h.combine(e.componentKey); h.combine(e.instance); h.combine(e.bypassed) }
            h.combine(d.renderRate?.bitPattern ?? 0)
        }
        h.combine(rack.soundRevision[channel] ?? 0)          // Editor, KI-Klang (R29-02)
        h.combine(rack.canFreeze(channel))                   // Aux hinzugefügt, Rate (R29-04/13)
        return h.finalize()
    }

    /// Fingerabdruck des Kanals in Pattern `p` (rein: liest nur Modell und Rack-Daten).
    func freezeFingerprint(channel: UUID, pattern p: Int) -> Int {
        var h = Hasher()
        let pat = patterns[p]
        h.combine(bpm.bitPattern); h.combine(swing.bitPattern)
        h.combine(pat.timeSignature.numerator); h.combine(pat.timeSignature.denominator)
        h.combine(rack.outputSampleRate?.bitPattern ?? 0)
        h.combine(pluginSignature(channel))
        // Hörbare Auswahl wie live (Solo innerhalb des Kanals, R29-03): die IDs gehen unten ein.
        for t in audibleFreezeTracks(pat, channel: channel) {
            h.combine(t.id); h.combine(t.timingOffset.bitPattern)
            h.combine(t.humanize.time.bitPattern); h.combine(t.humanize.velocity)
            if let ref = t.lane.ccParameter { h.combine(ref.address); h.combine(ref.component); h.combine(ref.effectInstance); h.combine(ref.effect) }
            if t.lane.kind == .midi {
                // MIDI (R29f-04): Inhalt über Lane-Identität, Regionsrevision und Schleifenlänge —
                // ohne die Ereignisse zu bauen oder im Cache festzuhalten.
                h.combine(ObjectIdentifier(t.lane)); h.combine(t.lane.regionsRevision); h.combine(t.lane.midiLoopTicks)
            } else {
                Self.hashLane(buildLaneSnapshot(t, meter: pat.timeSignature), into: &h)
            }
        }
        return h.finalize()
    }

    static func hashLane(_ l: LaneSnapshot, into h: inout Hasher) {
        h.combine(l.stepCount); h.combine(l.direction.rawValue); h.combine(l.pulsesPerStep.bitPattern)
        for k in 0..<l.stepCount { h.combine(l.pulses(ofStep: k).bitPattern) }
        switch l.payload {
        case let .step(steps):
            h.combine(0)
            for s in steps {
                h.combine(s.isActive); h.combine(s.notes); h.combine(s.velocity); h.combine(s.gate.bitPattern)
                h.combine(s.probability.bitPattern); h.combine(s.ratchet.rawValue); h.combine(s.isDrone)
                h.combine(s.isHold); h.combine(s.holdSpan); h.combine(s.nudge.bitPattern)
            }
        case let .cc(values, number, muted):
            h.combine(1); h.combine(values); h.combine(number); h.combine(muted)
        case let .midi(events, loop):
            h.combine(2); h.combine(loop)
            for e in events { h.combine(e.pulse); h.combine(e.fraction.bitPattern); h.combine(e.durationPulses.bitPattern)
                              h.combine(e.pitch); h.combine(e.velocity) }
        case .frozen:
            h.combine(3)
        }
    }

    /// Periode einer Spur in Pulsen (Richtung Pingpong: hin und zurück).
    static func periodPulses(_ l: LaneSnapshot) -> Double {
        if case let .midi(_, loop) = l.payload { return Double(loop) }
        let n = l.stepCount
        guard l.direction == .pingPong, n > 1 else { return l.cyclePulses() }
        var sum = 0.0
        for j in 0..<(2 * n - 2) { sum += l.pulses(ofStep: j < n ? j : 2 * n - 2 - j) }
        return sum
    }

    /// Schleifenlänge in ganzen Pulsen: kleinstes gemeinsames Vielfaches der Perioden (in 1/240
    /// Puls gerechnet). nil = zu lang oder nicht ganzzahlig darstellbar.
    static func freezeLoopPulses(_ lanes: [LaneSnapshot], maxPulses: Int) -> Int? {
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        var l = 240
        for lane in lanes {
            let x = periodPulses(lane) * 240
            let r = Int(x.rounded())
            guard r > 0, abs(x - Double(r)) < 1e-6 else { return nil }
            let (m, o) = (l / gcd(l, r)).multipliedReportingOverflow(by: r)
            guard !o, m / 240 <= maxPulses else { return nil }
            l = m
        }
        return l / 240
    }

    // MARK: Auftrag

    enum FreezeBuildError: Error { case tooLong(Int), noChannel }

    /// Baut den Offline-Auftrag des Kanals für alle Patterns (Main). Plug-in-Zustände vorher sichern.
    func buildFreezeJob(channel: UUID, plugins: (instrument: PluginRef, effects: [PluginRef]),
                        sampleRate sr: Double) throws -> (FreezeJob, FreezeRecord) {
        let pulseSeconds = 60.0 / (bpm * Double(MIDITime.pulsesPerQuarter))
        let fpp = sr * pulseSeconds
        var minOffset = 0.0
        // Vorlauf aus dem frühesten Feel (Versatz, negativer Nudge, Humanize; R29-07), höchstens 50 ms.
        for p in patterns {
            for t in audibleFreezeTracks(p, channel: channel) {
                minOffset = min(minOffset, earliestFeel(of: t, meter: p.timeSignature))
            }
        }
        let preroll = min(Self.maxFreezePreroll, -minOffset)
        let prerollFrames = Int((preroll * sr).rounded())
        var jobs: [FreezeJob.PatternJob] = []
        var record = FreezeRecord(fingerprints: [:], loopPulses: [:], preroll: preroll)
        var rng = RTRandom(seed: 0x46524545)
        for (pi, pat) in patterns.enumerated() {
            record.fingerprints[pi] = freezeFingerprint(channel: channel, pattern: pi)
            let tracks = audibleFreezeTracks(pat, channel: channel)
            let lanes = tracks.map { buildLaneSnapshot($0, meter: pat.timeSignature, cacheMIDI: false) }
            let sounding = zip(tracks, lanes).contains { t, l in
                switch l.payload {
                case let .step(steps): return steps.contains(where: \.isActive)
                case let .midi(ev, _): return !ev.isEmpty
                default: return false
                }
            }
            guard sounding else { continue }
            let maxPulses = min(Self.maxFreezeBars * pat.timeSignature.pulsesPerBar, Int(Self.maxFreezeSeconds / pulseSeconds))
            guard let loop = Self.freezeLoopPulses(lanes, maxPulses: maxPulses) else { throw FreezeBuildError.tooLong(pi) }
            record.loopPulses[pi] = loop
            var events: [FreezeJob.Event] = []
            var notes: [LogicExport.Played] = []
            for (t, lane) in zip(tracks, lanes) {
                let played = LogicExport.play(lane, lengthPulses: Double(loop), offsetPulses: t.timingOffset / pulseSeconds,
                                              swing: swing, rng: &rng, humanize: t.lane.kind == .step ? t.humanize.clamped : Humanize(),
                                              pulseSeconds: pulseSeconds)
                switch lane.payload {
                case let .cc(_, number, _):
                    let target = freezeTarget(t, channel: channel, enabled: plugins.effects)
                    if t.lane.ccParameter != nil && target == nil { continue }      // Ziel fehlt: sendet nichts
                    for e in played where e.pitch < 0 {
                        let f = prerollFrames + Int((e.at * fpp).rounded())
                        if let target {
                            events.append(.init(frame: max(0, f), midi: nil, target: target.0, address: target.1, value127: e.value))
                        } else {
                            events.append(.init(frame: max(0, f), midi: (0xB0, UInt8(max(0, min(127, number))), UInt8(e.value))))
                        }
                    }
                default:
                    let minPulses = (lane.kind == .midi ? Self.minMIDIGate : Self.minStepGate) / pulseSeconds
                    notes += played.filter { $0.pitch >= 0 }.map { var p = $0; p.dur = max(p.dur, minPulses); return p }
                }
            }
            var noteEnd = 0
            var offs: [FreezeJob.Event] = []
            // Notenbuch auf den wirksamen Gates (Mindestdauer je Spurart wie im Tick) — danach nur
            // noch auf Frames abbilden, eine Kürzung durch Neuanschlag bleibt (R29b-06).
            for n in LogicExport.noteBook(notes) where n.pitch >= 0 {
                let on = max(0, prerollFrames + Int((n.at * fpp).rounded()))
                let off = max(on + 1, prerollFrames + Int(((n.at + n.dur) * fpp).rounded()))
                events.append(.init(frame: on, midi: (0x90, UInt8(n.pitch), UInt8(max(1, min(127, n.value))))))
                offs.append(.init(frame: off, midi: (0x80, UInt8(n.pitch), 0)))
                noteEnd = max(noteEnd, off)
            }
            // Gleicher Zeitpunkt: Offs vor Ons (Notenbuch), sonst stabil.
            let all = (offs.map { (0, $0) } + events.map { (1, $0) }).enumerated()
                .sorted { a, b in (a.element.1.frame, a.element.0, a.offset) < (b.element.1.frame, b.element.0, b.offset) }
                .map(\.element.1)
            jobs.append(.init(index: pi, loopFrames: Int((Double(loop) * fpp).rounded()), events: all,
                              meter: pat.timeSignature, noteEnd: noteEnd))
        }
        let job = FreezeJob(instrument: plugins.instrument, effects: plugins.effects, sampleRate: sr, bpm: bpm,
                            prerollFrames: prerollFrames, framesPerPulse: fpp, patterns: jobs)
        return (job, record)
    }

    /// Parameterziel einer CC-Spur im Offline-Auftrag: Instrument oder Index unter den eingeschalteten Effekten.
    private func freezeTarget(_ t: TrackData, channel: UUID, enabled: [PluginRef]) -> (FreezeJob.Target, UInt64)? {
        guard let ref = t.lane.ccParameter, let d = rack.channel(channel) else { return nil }
        if ref.effectInstance == nil, ref.effect == nil {
            if let c = ref.component, d.instrument?.componentKey != c { return nil }
            return (.instrument, ref.address)
        }
        let fx: PluginRef?
        if let inst = ref.effectInstance { fx = d.effects.first { $0.instance == inst } }
        else {
            let same = d.effects.filter { ref.component == nil || $0.componentKey == ref.component }
            fx = ref.effect.flatMap { same.indices.contains($0) ? same[$0] : nil }
        }
        guard let fx, !fx.bypassed, let i = enabled.firstIndex(where: { $0.instance == fx.instance && $0.componentKey == fx.componentKey })
        else { return nil }
        return (.effect(i), ref.address)
    }

    // MARK: Einfrieren / Auftauen

    var isFreezing: (UUID) -> Bool { { [weak self] in self?.freezeJobs[$0] != nil } }

    /// Kanal einfrieren (Menü im Kanalzug; nach dem Laden für Kanäle mit `frozen`).
    func freezeChannel(_ id: UUID) {
        guard freezeJobs[id] == nil, freezeRecords[id] == nil else { return }
        guard rack.canFreeze(id), let sr = rack.outputSampleRate else { showTransportHint(strings.freezeUnavailable, beep: true); return }
        rack.closeEditors(id)                    // offener Editor ändert den Klang ohne Meldung (R29-02)
        rack.captureStates()
        guard let plugins = rack.freezePlugins(id) else { return }
        let built: (FreezeJob, FreezeRecord)
        do { built = try buildFreezeJob(channel: id, plugins: plugins, sampleRate: sr) }
        catch FreezeBuildError.tooLong(let p) {
            showTransportHint(strings.freezeTooLong(patterns[p].name), beep: true); return
        } catch { return }
        // Speicherbudget vor dem Rendern (R29-05): fertige Takes + laufende Aufträge + dieser.
        let need = FreezeRenderer.estimatedBytes(built.0)
        // Gezählt wird, was wirklich gehalten wird (R29b-03): Takes in den Kernen bis zur Freigabe,
        // Aufträge bis zum Rücklauf ihres Renderers (auch abgebrochene).
        let used = rack.freezeHeldBytes + freezeReserved.values.reduce(0, +)
        guard used + need <= Self.maxFreezeBytes else {
            showTransportHint(strings.freezeNoMemory(rack.channel(id)?.name ?? "", need), beep: true); return
        }
        let handle = FreezeJobHandle()
        handle.fingerprints = built.1.fingerprints
        handle.document = documentEpoch
        handle.bytes = need
        freezeJobs[id] = handle
        let reservation = ObjectIdentifier(handle)
        freezeReserved[reservation] = need
        rack.freezeProgress[id] = 0
        let name = rack.channel(id)?.name ?? ""
        Task { @MainActor [weak self] in
            var units: [AVAudioUnit] = []
            for ref in [plugins.instrument] + plugins.effects {
                guard let u = await FreezeRenderer.instantiate(ref) else {
                    self?.freezeReserved[reservation] = nil
                    self?.finishFreeze(id, handle, result: .failure(FreezeRenderError.load(ref.name)), record: built.1, name: name)
                    return
                }
                units.append(u)
            }
            let ub = UnitBox(units), jb = JobBox(built.0)
            let progressBox = ManagedAtomic<Int>(0)
            let result: Result<FreezeTake, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    let take = try FreezeRenderer.render(jb.job, units: ub.units, progress: { p in
                        let pc = Int(p * 100)
                        guard pc > progressBox.load(ordering: .relaxed) else { return }
                        progressBox.store(pc, ordering: .relaxed)
                        DispatchQueue.main.async { [weak self] in
                            if self?.freezeJobs[id] === handle { self?.rack.freezeProgress[id] = Double(pc) / 100 }
                        }
                    }, cancelled: { handle.cancelled.load(ordering: .relaxed) })
                    return .success(take)
                } catch { return .failure(error) }
            }.value
            self?.freezeReserved[reservation] = nil          // Renderer zurück: Puffer im Take oder frei
            self?.finishFreeze(id, handle, result: result, record: built.1, name: name)
        }
    }

    private func finishFreeze(_ id: UUID, _ handle: FreezeJobHandle, result: Result<FreezeTake, Error>,
                              record: FreezeRecord, name: String) {
        guard freezeJobs[id] === handle, handle.document == documentEpoch else { return }
        freezeJobs[id] = nil
        rack.freezeProgress[id] = nil
        switch result {
        case .failure(FreezeRenderError.cancelled):
            return
        case .failure(let e):
            showTransportHint(strings.freezeFailed(name, e.localizedDescription), beep: true)
            if rack.channel(id)?.frozen == true { rack.setFreeze(id, take: nil) }
        case .success(let take):
            // Während des Rechnens geändert: nicht einsetzen.
            guard patterns.indices.allSatisfy({ freezeFingerprint(channel: id, pattern: $0) == record.fingerprints[$0] }) else {
                showTransportHint(strings.freezeChanged(name), beep: true); return
            }
            var record = record
            record.bytes = take.bytes
            // Slots vor der Umschaltung prüfen (R29-08/R29b-04): kein Pattern über die Spurgrenze.
            guard !patterns.indices.contains(where: { runtimeIDs(of: $0, assuming: (id, record)).count > Self.maxTracksPerPattern })
            else { showTransportHint(strings.freezeUnavailable, beep: true); return }
            guard rack.canFreeze(id), rack.setFreeze(id, take: take) != nil else { showTransportHint(strings.freezeUnavailable, beep: true); return }
            freezeRecords[id] = record
            publishSnapshot()
            showTransportHint(strings.freezeDone(name, take.bytes), beep: false)
        }
    }

    /// Kanal auftauen (Menü; automatisch bei Änderungen oder wenn das Plug-in gebraucht wird).
    func thawChannel(_ id: UUID, announce: Bool = true) {
        if let h = freezeJobs[id] { h.cancelled.store(true, ordering: .relaxed); freezeJobs[id] = nil; rack.freezeProgress[id] = nil }
        let was = freezeRecords.removeValue(forKey: id) != nil
        rack.setFreeze(id, take: nil)
        guard was else { return }
        if announce { showTransportHint(strings.freezeThawed(rack.channel(id)?.name ?? ""), beep: false) }
    }

    /// Vor jedem Snapshot: eingefrorene Kanäle, deren Fingerabdruck sich geändert hat, tauen auf.
    @discardableResult
    func validateFreezes() -> Bool {
        guard !freezeRecords.isEmpty, !validatingFreezes else { return false }
        validatingFreezes = true                       // Rack meldet Auftauen synchron zurück
        defer { validatingFreezes = false }
        var thawed = false
        for (id, r) in freezeRecords {
            guard rack.isFrozen(id) else { thawChannel(id, announce: false); thawed = true; continue }
            if patterns.indices.contains(where: { freezeFingerprint(channel: id, pattern: $0) != r.fingerprints[$0] }) {
                thawChannel(id); thawed = true
            }
        }
        // Gemeinsame Spurgrenze vor jedem Snapshot (R29c-02): Verschieben, Undo, Redo, Einfügen —
        // würde ein Pattern mehr Runtime-Slots brauchen als erlaubt, taut ein Kanal auf; die
        // Bearbeitung bleibt.
        // Gezielt (R29d-04): je überzogenem Pattern der Kanal, dessen Auftauen dort am meisten spart.
        while let p = patterns.indices.first(where: { runtimeIDs(of: $0).count > Self.maxTracksPerPattern }) {
            let now = runtimeIDs(of: p).count
            let best = freezeRecords.keys.map { ($0, runtimeIDs(of: p, without: $0).count) }
                .filter { $0.1 < now }.min { ($0.1, $0.0.uuidString) < ($1.1, $1.0.uuidString) }
            guard let id = best?.0 else { break }
            thawChannel(id); thawed = true
        }
        return thawed
    }

    /// Eingefrorenes Plug-in wird gebraucht (Editor, Vorhören, Abtastrate): auftauen, Snapshot danach.
    func frozenChannelNeeded(_ id: UUID) {
        guard freezeRecords[id] != nil || freezeJobs[id] != nil || rack.isFrozen(id) else { return }
        thawChannel(id)
        DispatchQueue.main.async { [weak self] in self?.publishSnapshot() }
    }

    /// Dokumentwechsel (Laden, Neu; R29-02): alle Aufträge abbrechen, alle Freezes vergessen.
    func dropAllFreezes() {
        for h in freezeJobs.values { h.cancelled.store(true, ordering: .relaxed) }
        freezeJobs.removeAll()
        rack.freezeProgress.removeAll()
        freezeRecords.removeAll()
    }

    /// Nach dem Laden: Kanäle mit `frozen`, deren Instrument bereit ist, wieder einfrieren (Wächter).
    func resumeFreezes() {
        for d in rack.channels where d.frozen == true && freezeRecords[d.id] == nil && freezeJobs[d.id] == nil
            && !rack.isFrozen(d.id) && rack.canFreeze(d.id) {
            freezeChannel(d.id)
        }
    }

    // MARK: Snapshot

    /// Spuren eingefrorener Kanäle stumm, je Kanal eine Freeze-Spur (Pattern `index`).
    func applyFreezes(_ tracks: inout [TrackSnapshot], pattern: Pattern, index: Int, bindRuntime: Bool) {
        for (id, r) in freezeRecords {
            guard let fr = rack.freezeRoute(id) else { continue }
            let hasTake = r.loopPulses[index] != nil
            let mine = Set(freezeTracks(pattern, channel: id).map(\.id))
            var solo = false
            for (k, t) in pattern.tracks.enumerated() where mine.contains(t.id) {
                let s = tracks[k]
                if !t.isMuted && t.isSolo { solo = true }
                tracks[k] = TrackSnapshot(lane: s.lane, midiChannel: s.midiChannel, isMuted: true, isSolo: s.isSolo,
                                          timingOffset: s.timingOffset, slot: s.slot, epoch: s.epoch, route: s.route,
                                          routeEpoch: s.routeEpoch, parameter: s.parameter, ccUnresolved: s.ccUnresolved,
                                          isAudioLoop: s.isAudioLoop, recordIdent: (s.recordHi, s.recordLo),
                                          humanize: Humanize(time: s.humanTime, velocity: s.humanVelocity))
            }
            guard hasTake else { continue }          // kein Take in diesem Pattern: keine Freeze-Spur, kein Slot
            let loop = r.loopPulses[index] ?? max(1, pattern.timeSignature.pulsesPerBar)
            let lane = LaneSnapshot(kind: .midi, stepCount: 1, direction: .forward, pulsesPerStep: Double(loop),
                                    payload: .frozen(loopPulses: loop, pattern: index, preroll: r.preroll))
            let b = bindRuntime ? runtimeBinding(forFreeze: Self.freezeTrackID(channel: id, pattern: index)) : (slot: -1, epoch: UInt32(0))
            tracks.append(TrackSnapshot(lane: lane, midiChannel: 1, isMuted: false, isSolo: solo, timingOffset: 0,
                                        slot: b.slot, epoch: b.epoch, route: fr.route, routeEpoch: fr.epoch))
        }
    }
}
