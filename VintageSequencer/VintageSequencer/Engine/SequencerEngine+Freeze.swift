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

/// Reihenfolge der Freeze-Aufträge (v1.20.154, Stephan: „mehrere Strips … arg langsam, das sollte
/// einer nach dem anderen passieren“). Genau ein Auftrag lädt und rechnet; die übrigen warten in
/// Ankunftsreihenfolge. Nur Main.
@MainActor final class FreezeTurns {
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    /// Aufträge, die auf ihren Zug warten (Tests).
    var waitingCount: Int { waiting.count }
    nonisolated init() {}
    func acquire() async {
        guard busy else { busy = true; return }
        await withCheckedContinuation { waiting.append($0) }
    }
    func release() {
        if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() }   // Zug geht direkt weiter
    }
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
        let freezeIDs = records.compactMap { id, r in r.loopPulses[p] != nil ? Self.freezeTrackID(channel: id, pattern: p) : nil }
        // Spuren eingefrorener Kanäle behalten immer ihren Slot und laufen stumm mit (v1.20.209, R9zf): ihr Ursprung
        // ist die Lage, der der Take im Tick folgt — auch nach Song-Änderungen im Lauf und beim Auftauen. Ein Take
        // braucht damit einen Slot zusätzlich; die Spurgrenze prüft das (Ablehnen bzw. Auftauen).
        return pat.tracks.map(\.id) + freezeIDs
    }

    /// Spuren eingefrorener Kanäle in einem Pattern.
    func frozenTrackIDs(_ pat: Pattern) -> Set<UUID> {
        var out = Set<UUID>()
        for id in freezeRecords.keys where rack.freezeRoute(id) != nil {
            for t in freezeTracks(pat, channel: id) { out.insert(t.id) }
        }
        return out
    }

    /// Spur klingt: aktive Steps oder MIDI-Ereignisse (nur solche Patterns bekommen einen Take, R9zh-03).
    static func laneSounds(_ l: LaneSnapshot) -> Bool {
        switch l.payload {
        case let .step(steps): return steps.contains(where: \.isActive)
        case let .midi(ev, _): return !ev.isEmpty
        default: return false
        }
    }
    /// Spur trägt zum Take bei — klingend oder ungemutete CC-Automation (R9zi-04). Dieselbe Regel für Schleifenlänge,
    /// Phasenprüfung und Ursprungsmeldung; leere Spuren zählen nirgends (R9zi-06).
    static func laneFeeds(_ l: LaneSnapshot) -> Bool {
        if case let .cc(_, _, muted) = l.payload { return !muted }
        return laneSounds(l)
    }
    func trackFeeds(_ t: TrackData, meter: TimeSignature) -> Bool {
        Self.laneFeeds(buildLaneSnapshot(t, meter: meter, cacheMIDI: false))
    }

    /// Hörbare Spuren des Kanals wie live (R29-03): ungemutet; ist eine davon solo, nur die soloen.
    func audibleFreezeTracks(_ pat: Pattern, channel: UUID) -> [TrackData] {
        let audible = freezeTracks(pat, channel: channel).filter { !$0.isMuted }
        return audible.contains(where: \.isSolo) ? audible.filter(\.isSolo) : audible
    }

    /// Kanal klingt im Pattern: eine hörbare Spur mit aktiven Steps oder MIDI-Ereignissen (nur dann entsteht ein Take).
    func freezeChannelSounds(_ pat: Pattern, channel: UUID) -> Bool {
        audibleFreezeTracks(pat, channel: channel).contains {
            Self.laneSounds(buildLaneSnapshot($0, meter: pat.timeSignature, cacheMIDI: false))
        }
    }

    /// Spuren eines Patterns, die den Kanal spielen (Noten- und CC-Spuren). Bleiben die Effekte
    /// live (v1.20.156), spielen CC-Spuren auf Effekte weiter und gehören nicht dazu.
    func freezeTracks(_ pattern: Pattern, channel: UUID, sourceOnly: Bool? = nil) -> [TrackData] {
        let effectsLive = sourceOnly ?? rack.freezeSourceOnly(channel)
        return pattern.tracks.filter { t in
            guard case .instrument(let id) = t.output, id == channel else { return false }
            if effectsLive, let ref = t.lane.ccParameter, ref.effectInstance != nil || ref.effect != nil { return false }
            return rack.resolve(t.output) != .missing
        }
    }

    private func pluginSignature(_ channel: UUID) -> Int {
        var h = Hasher()
        if let d = rack.channel(channel) {
            if let i = d.instrument { h.combine(i.componentKey); h.combine(i.bypassed) }
            // Effekte live (v1.20.156): Änderungen an der Kette tauen nicht auf.
            let effectsLive = rack.freezeSourceOnly(channel)      // auch der angeforderte Modus (R9zc-04)
            h.combine(effectsLive)
            if !effectsLive { for e in d.effects { h.combine(e.componentKey); h.combine(e.instance); h.combine(e.bypassed) } }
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
            h.combine(t.humanize.time.bitPattern); h.combine(t.humanize.velocity); h.combine(t.diceSeed)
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
            let audible = audibleFreezeTracks(pat, channel: channel)
            let audibleLanes = audible.map { buildLaneSnapshot($0, meter: pat.timeSignature, cacheMIDI: false) }
            let feeding = audibleLanes.indices.filter { Self.laneFeeds(audibleLanes[$0]) }
            let tracks = feeding.map { audible[$0] }, lanes = feeding.map { audibleLanes[$0] }
            let sounding = lanes.contains { Self.laneSounds($0) }
            guard sounding else { continue }
            let maxPulses = min(Self.maxFreezeBars * pat.timeSignature.pulsesPerBar, Int(Self.maxFreezeSeconds / pulseSeconds))
            guard let loop = Self.freezeLoopPulses(lanes, maxPulses: maxPulses) else { throw FreezeBuildError.tooLong(pi) }
            record.loopPulses[pi] = loop
            var events: [FreezeJob.Event] = []
            var notes: [LogicExport.Played] = []
            for (order, (t, lane)) in zip(tracks, lanes).enumerated() {
                let played = LogicExport.play(lane, lengthPulses: Double(loop), offsetPulses: t.timingOffset / pulseSeconds,
                                              swing: swing, rng: &rng, humanize: t.lane.kind == .step ? t.humanize.clamped : Humanize(),
                                              pulseSeconds: pulseSeconds, diceSeed: t.diceSeed)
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
                    // Spurfolge wie im Tick (Codex 133): im selben Ausgabepuls gibt die frühere Spur zuerst aus.
                    notes += played.filter { $0.pitch >= 0 }.map { var p = $0; p.dur = max(p.dur, minPulses); p.order = order; return p }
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
    /// `sourceOnly`: nur das Instrument, Effekte bleiben live (v1.20.156); nil = wie gespeichert.
    /// Erster Abschnitt des Songs, in dem der Kanal andere Spuren spielt als das Pattern des Abschnitts (dessen Take
    /// dort klänge), oder nil. Nur mit eingeschaltetem Song (sonst spielt das Pattern selbst).
    ///
    /// Der Take passt nur, wenn im Abschnitt
    /// - dieselben Spuren des Kanals klingen wie im Pattern (abweichende Quelle, `−1`, Zusatzzeilen),
    /// - alle diese Spuren dort dieselbe Clip-Phase haben — die Freeze-Spur übernimmt sie (R9zb-01, `phaseLead`),
    /// - der Abschnitt mit den Takes aller dann eingefrorenen Kanäle nicht über die Spurgrenze kommt (sonst fielen
    ///   Zusatzzeilen weg, etwa ein Solo; R9za-03, R9zb-03: mit dem konkreten Record gerechnet, ohne Record nicht).
    /// `sourceOnly`: im angeforderten Modus prüfen, ohne ihn zu setzen (R9zb-04).
    func freezeDeviatingSection(_ id: UUID, sourceOnly: Bool? = nil, assuming record: FreezeRecord? = nil) -> Int? {
        guard song.enabled, !playSong.scenes.isEmpty else { return nil }
        let layout = playbackLayout()                  // Wiedergabefassung (Codex 116-7)
        let rec = record ?? freezeRecords[id]
        for i in layout.sections.indices {
            guard let (comp, base) = compositePattern(i, layout: layout, limit: false) else { continue }
            let mine = freezeTracks(comp, channel: id, sourceOnly: sourceOnly)
            let takeTracks = freezeTracks(patterns[base], channel: id, sourceOnly: sourceOnly)
            if Set(mine.map(\.id)) != Set(takeTracks.map(\.id)) { return i }
            // Eigene Taktart des Abschnitts (L2b): der Take ist im Takt des Patterns gerechnet.
            if layout.sections[i].meter != patterns[base].timeSignature, freezeChannelSounds(comp, channel: id) { return i }
            // Abschnittstempo (Etappe 8a): Der Take ist im Wiedergabetempo gerechnet; klingt der Kanal in einem Abschnitt
            // mit anderem Tempo, passt er dort nicht.
            // Nur wenn der Kanal dort klingt (Codex 73): ein stummer Abschnitt hat keinen Take — dieselbe Regel wie beim
            // Rechnen der Takes (`freezeChannelSounds`).
            if freezeTempoDeviates(section: i, layout: layout), freezeChannelSounds(comp, channel: id) { return i }
            // Je Spur (R1c, Codex 91-8): eine Zeile kann im Abschnitt mehrere Quellen spielen.
            let leads = Dictionary(layout.cells[i].map { ($0.trackID, $0.lead) }, uniquingKeysWith: { a, _ in a })
            let cuts = Set(layout.cells[i].filter(\.cut).map(\.trackID))
            // Bereiche (L3a/L3b): der Take ist über den ganzen Abschnitt gerechnet; eine Kanalspur mit Bereichen passt nicht.
            let windowed = Set(layout.cells[i].filter { $0.windowed }.map(\.trackID))
            if mine.contains(where: { windowed.contains($0.id) }) { return i }
            let meter = comp.timeSignature
            let feeding = audibleFreezeTracks(comp, channel: id).filter { trackFeeds($0, meter: meter) }
            if Set(feeding.map { leads[$0.id] ?? 0 }).count > 1 { return i }
            // Schnitt (R1c, Codex 91-8): der Take läuft nur weiter, wenn alle Kanalspuren weiterlaufen; starten nur einige
            // neu, passt er nicht.
            if Set(mine.map { cuts.contains($0.id) }).count > 1 { return i }
            if let rec, sectionRuntimeIDs((comp, base), assuming: (id, rec)).count > Self.maxTracksPerPattern { return i }
        }
        return nil
    }

    /// Abschnitt `i` spielt unter wirksamen Szenentempi ein anderes Tempo als das, in dem Takes gerechnet werden (`bpm`).
    func freezeTempoDeviates(section i: Int, layout: ArrangementLayout) -> Bool {
        guard sceneTemposActive, layout.sections.indices.contains(i) else { return false }
        let t = playSong.tempo(at: layout.sections[i].scene)
        return t > 0 && t != bpm
    }
    func freezeTempoDeviates(section i: Int) -> Bool { freezeTempoDeviates(section: i, layout: playbackLayout()) }

    /// Nach dem Stopp: wartende Takes einsetzen (R9zk).
    /// Wartende Takes einsetzen (R9zk, R9zl): nach der Audiokante des Stopps und nur mit Transportbesitz — Umschalten
    /// des Graphen und Veröffentlichen geschehen, ohne dass ein Start (auch EXT 0xFA/0xFB) dazwischen kommt; eine
    /// vorbereitete EXT-Sitzung wird danach aus dem eingefrorenen Stand neu vorbereitet. Läuft der Transport schon
    /// wieder, warten sie auf den nächsten Stopp.
    func installParkedFreezes() {
        guard !freezeParked.isEmpty, !midiShuttingDown else { return }
        let now = mach_absolute_time()
        if now < freezeInstallNotBefore {
            let ns = Double(HostTime.machToNanos(freezeInstallNotBefore - now))
            DispatchQueue.main.asyncAfter(deadline: .now() + ns / 1e9 + 0.005) { [weak self] in self?.installParkedFreezes() }
            return
        }
        let owned = withQuiescentTransport(rearmExternal: true) {
            let parked = freezeParked
            freezeParked = [:]
            for (_, install) in parked { install() }
        }
        // Besitz kurz verweigert (Eintrittsprobe eines Ticks): im Stillstand gleich erneut, im Lauf beim Stopp.
        if !owned, !isPlaying {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in self?.installParkedFreezes() }
        }
    }

    /// Quellspuren in verschiedener Lage (vom Tick gemeldet, v1.20.209): kein Take passt — der Kanal spielt live.
    func thawMixedFreezes() {
        let bits = kernelFreezeMixed.exchange(0, ordering: .acquiring)
        guard bits != 0 else { return }
        var thawed = false
        for id in freezeRecords.keys {
            guard let fr = rack.freezeRoute(id), fr.route >= 0, fr.route < 64, bits & (1 << UInt64(fr.route)) != 0,
                  kernelFreezeMixedEpoch(fr.route) == fr.epoch else { continue }    // Meldung zur aktuellen Belegung (R9zg-04)
            thawChannel(id, announce: false); thawed = true
            showTransportHint(strings.freezeThawedMixedPhase(rack.channel(id)?.name ?? ""), beep: false)
        }
        if thawed { publishSnapshot() }
    }

    func freezeChannel(_ id: UUID, sourceOnly: Bool? = nil, restoring: Bool = false) {
        guard freezeJobs[id] == nil, freezeRecords[id] == nil else { return }
        // Während einer Performance-Aufnahme kein Einfrieren (R40-02): die Aufnahme kennt nur ungefrorene Fassungen.
        // Wiederherstellen aus der Datei: bei nur geschärfter Taste geht der gespeicherte Freeze vor, die Taste geht aus;
        // während der Mitschrift wird es danach nachgeholt (`resumeFreezes` am Ende, R41-02).
        if performance.recording || (performance.armed && !restoring) {
            if !restoring { showTransportHint(strings.freezeDuringPerformance, beep: true) }
            return
        }
        // Lineare MIDI-Spuren gehören (noch) nicht zum Take (Etappe 5): Einfrieren abgelehnt.
        if linearMIDIFeeds(channel: id) { showTransportHint(strings.linearMIDIFeedsFreeze, beep: true); return }
        // Hüllkurven auf Reglern der einzurechnenden Plug-ins (v1.20.251, Abstimmung 19): Ein Take kann sie nicht
        // abbilden. Vollständig: Instrument und Effekte; „nur Instrument“: nur das Instrument.
        if parameterAutomationBlocksFreeze(id, sourceOnly: sourceOnly ?? rack.freezeSourceOnly(id)) {
            showTransportHint(strings.freezeBlockedByAutomation(rack.channel(id)?.name ?? ""), beep: true); return
        }
        // Prüfung im angeforderten Modus, ohne ihn vorher zu setzen (R9za-05, R9zb-04).
        if let sec = freezeDeviatingSection(id, sourceOnly: sourceOnly) {
            showTransportHint(strings.freezeBlockedBySection(rack.channel(id)?.name ?? "", sec + 1, tempo: freezeTempoDeviates(section: sec)), beep: true); return
        }
        // Modus nur angefordert, bis die Anfrage angenommen ist (R9zc-04): jede Ablehnung lässt das Projekt unverändert.
        if let sourceOnly { rack.freezeModeRequest[id] = sourceOnly }
        var accepted = false
        defer { if !accepted { rack.freezeModeRequest[id] = nil } }
        guard rack.canFreeze(id), let sr = rack.outputSampleRate else { showTransportHint(strings.freezeUnavailable, beep: true); return }
        rack.closeEditors(id)                    // offener Editor ändert den Klang ohne Meldung (R29-02)
        rack.applyIdleParameterHands(id, sourceOnly: rack.freezeSourceOnly(id), blocked: ccParameterTargets())   // eben ausgeschaltete Kurven (R26-10)
        rack.captureStates()
        guard let plugins = rack.freezePlugins(id) else { return }
        let built: (FreezeJob, FreezeRecord)
        do { built = try buildFreezeJob(channel: id, plugins: plugins, sampleRate: sr) }
        catch FreezeBuildError.tooLong(let p) {
            showTransportHint(strings.freezeTooLong(patterns[p].name), beep: true); return
        } catch { return }
        // Spurgrenze im Arrangement mit dem konkreten Record (R9zb-03).
        if let sec = freezeDeviatingSection(id, assuming: built.1) {
            showTransportHint(strings.freezeBlockedBySection(rack.channel(id)?.name ?? "", sec + 1, tempo: freezeTempoDeviates(section: sec)), beep: true); return
        }
        // Spurgrenze der Patterns mit dem konkreten Record schon vor dem Rendern (R9zd-02).
        guard !patterns.indices.contains(where: { runtimeIDs(of: $0, assuming: (id, built.1)).count > Self.maxTracksPerPattern })
        else { showTransportHint(strings.freezeUnavailable, beep: true); return }
        // Speicherbudget vor dem Rendern (R29-05): fertige Takes + laufende Aufträge + dieser.
        let need = FreezeRenderer.estimatedBytes(built.0)
        // Gezählt wird, was wirklich gehalten wird (R29b-03): Takes in den Kernen bis zur Freigabe,
        // Aufträge bis zum Rücklauf ihres Renderers (auch abgebrochene).
        let used = rack.freezeHeldBytes + freezeReserved.values.reduce(0, +)
        guard used + need <= Self.maxFreezeBytes else {
            showTransportHint(strings.freezeNoMemory(rack.channel(id)?.name ?? "", need), beep: true); return
        }
        // Angenommen: der angeforderte Modus bleibt Anforderung bis zum Einsetzen des Takes (R9zd-02).
        accepted = true
        // Erst mit dem angenommenen Auftrag geht die geschärfte Taste aus (R42-03).
        if performance.armed { performance.armed = false; showTransportHint(strings.performanceFrozen, beep: false) }
        let handle = FreezeJobHandle()
        handle.fingerprints = built.1.fingerprints
        handle.document = documentEpoch
        handle.bytes = need
        freezeJobs[id] = handle
        let reservation = ObjectIdentifier(handle)
        freezeReserved[reservation] = need
        rack.freezeProgress[id] = 0
        let name = rack.channel(id)?.name ?? ""
        let turns = freezeTurns
        Task { @MainActor [weak self] in
            await turns.acquire()
            defer { turns.release() }
            // Während des Wartens aufgetaut oder abgelöst: nichts laden.
            guard !handle.cancelled.load(ordering: .relaxed), self?.freezeJobs[id] === handle else {
                self?.freezeReserved[reservation] = nil
                return
            }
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
        // Während der Wiedergabe nicht umschalten (R9zk): der Kanal spielt live weiter, der fertige Take wird beim
        // Stopp eingesetzt (dann mit allen Prüfungen). Auftauen oder ein neuer Auftrag lösen `freezeJobs` und
        // verwerfen ihn damit.
        if case .success = result, !ownsQuiescentTransport {
            guard !midiShuttingDown else { return }
            if isPlaying, freezeParked[id] == nil { showTransportHint(strings.freezeAtStop(name), beep: false) }
            freezeParked[id] = { [weak self] in self?.finishFreeze(id, handle, result: result, record: record, name: name) }
            if !isPlaying { installParkedFreezes() }
            return
        }
        freezeParked[id] = nil
        // Angeforderter Modus: nur beim Einsetzen ins Projekt geschrieben, sonst verworfen (R9zd-02).
        defer { rack.freezeModeRequest[id] = nil }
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
            // Inzwischen spielt eine lineare MIDI-Spur den Kanal (R11a-04): der Take enthält sie nicht.
            if linearMIDIFeeds(channel: id) { showTransportHint(strings.linearMIDIFeedsFreeze, beep: true); return }
            // Inzwischen eine Hüllkurve auf einem eingerechneten Plug-in-Regler (v1.20.251): nicht einsetzen.
            if parameterAutomationBlocksFreeze(id, sourceOnly: rack.freezeSourceOnly(id)) {
                showTransportHint(strings.freezeBlockedByAutomation(name), beep: true); return
            }
            // Während des Rechnens im Arrangement abweichend geworden (R9za-06): nicht einsetzen, Abschnitt nennen.
            if let sec = freezeDeviatingSection(id, assuming: record) {
                showTransportHint(strings.freezeBlockedBySection(name, sec + 1, tempo: freezeTempoDeviates(section: sec)), beep: true); return
            }
            var record = record
            record.bytes = take.bytes
            // Slots vor der Umschaltung prüfen (R29-08/R29b-04): kein Pattern über die Spurgrenze.
            guard !patterns.indices.contains(where: { runtimeIDs(of: $0, assuming: (id, record)).count > Self.maxTracksPerPattern })
            else { showTransportHint(strings.freezeUnavailable, beep: true); return }
            guard rack.canFreeze(id) else { showTransportHint(strings.freezeUnavailable, beep: true); return }
            // Slots für die Takes des laufenden Plans vor der Umschaltung (R9zh-01): kein Zwischenstand mit stummen
            // Quellen und ungebundenem Take.
            guard canBindFreeze(id, record) else { showTransportHint(strings.freezeNoSlotLive(name), beep: true); return }
            // Verdrahtung im angeforderten Modus; ins Projekt erst nach Erfolg (R9ze-04).
            guard rack.setFreeze(id, take: take) != nil else { showTransportHint(strings.freezeUnavailable, beep: true); return }
            freezeRecords[id] = record
            publishSnapshot()
            // Nach der Veröffentlichung doch ohne Slot aufgetaut (Rückfall): weder Modus noch Erfolgsmeldung.
            guard freezeRecords[id] != nil else { return }
            if let m = rack.freezeModeRequest[id] { rack.setFreezeSourceOnly(id, m) }
            showTransportHint(strings.freezeDone(name, take.bytes), beep: false)
        }
    }

    /// Kanal auftauen (Menü; automatisch bei Änderungen oder wenn das Plug-in gebraucht wird).
    func thawChannel(_ id: UUID, announce: Bool = true) {
        rack.freezeModeRequest[id] = nil
        freezeParked[id] = nil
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
        // Arrangement (v1.20.203, Entscheidung Stephan „1 mit Hinweis“): spielt ein Abschnitt für diesen Kanal andere
        // Spuren als sein Pattern (abweichende Quelle, stumme Zelle), passt der Take dort nicht — der Kanal taut auf und
        // spielt live; der Hinweis nennt den Abschnitt.
        // Bis nichts mehr auftaut (R9zb-02): ein aufgetauter Kanal belegt wieder Slots und kann einen anderen über die
        // Grenze bringen — die Reihenfolge der Schlüssel entscheidet so nichts mehr.
        // Arrangement und Spurgrenze der Patterns zusammen bis zum Fixpunkt (R9zb-02, R9zc-02): jedes Auftauen belegt
        // wieder Slots und kann einen anderen Kanal in einem Abschnitt oder Pattern über die Grenze bringen.
        var again = true
        while again {
            again = false
            for id in freezeRecords.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
                if let sec = freezeDeviatingSection(id) {
                    thawChannel(id, announce: false); thawed = true; again = true
                    showTransportHint(strings.freezeThawedForSection(rack.channel(id)?.name ?? "", sec + 1, tempo: freezeTempoDeviates(section: sec)), beep: false)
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
                thawChannel(id); thawed = true; again = true
            }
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
        freezeParked.removeAll()
        rack.freezeModeRequest.removeAll()
        rack.freezeProgress.removeAll()
        freezeRecords.removeAll()
    }

    /// Nach dem Laden: Kanäle mit `frozen`, deren Instrument bereit ist, wieder einfrieren (Wächter).
    /// Wiederherstellen nach der Mitschrift nicht im Stoppabschluss (Transportbesitz, R42-02): nächster Main-Durchlauf;
    /// `resumeFreezes` prüft jeden Kanal dort neu.
    func resumeFreezesLater() {
        DispatchQueue.main.async { [weak self] in self?.resumeFreezes() }
    }

    func resumeFreezes() {
        for d in rack.channels where d.frozen == true && freezeRecords[d.id] == nil && freezeJobs[d.id] == nil
            && !rack.isFrozen(d.id) && rack.canFreeze(d.id) && freezeDeviatingSection(d.id) == nil {
            freezeChannel(d.id, restoring: true)
        }
    }

    // MARK: Snapshot

    /// Spuren eingefrorener Kanäle stumm, je Kanal eine Freeze-Spur (Pattern `index`).
    func applyFreezes(_ tracks: inout [TrackSnapshot], pattern: Pattern, index: Int, bindRuntime: Bool) {
        for (id, r) in freezeRecords {
            guard let fr = rack.freezeRoute(id) else { continue }
            let hasTake = r.loopPulses[index] != nil
            let mine = Set(freezeTracks(pattern, channel: id).map(\.id))
            let feeding = Set(audibleFreezeTracks(pattern, channel: id).map(\.id))   // nur was der Take enthält (R9zg-03)
            var solo = false
            for (k, t) in pattern.tracks.enumerated() where mine.contains(t.id) {
                let s = tracks[k]
                if !t.isMuted && t.isSolo { solo = true }
                tracks[k] = TrackSnapshot(lane: s.lane, midiChannel: s.midiChannel, isMuted: true, isSolo: s.isSolo,
                                          timingOffset: s.timingOffset, slot: s.slot, epoch: s.epoch, route: s.route,
                                          routeEpoch: s.routeEpoch, parameter: s.parameter, ccUnresolved: s.ccUnresolved,
                                          isAudioLoop: s.isAudioLoop, recordIdent: (s.recordHi, s.recordLo),
                                          humanize: Humanize(time: s.humanTime, velocity: s.humanVelocity), diceSeed: s.diceSeed)
                tracks[k].phaseLead = s.phaseLead; tracks[k].continues = s.continues
                tracks[k].feedsFreeze = hasTake && feeding.contains(t.id) && Self.laneFeeds(s.lane)
            }
            guard hasTake else { continue }          // kein Take in diesem Pattern: keine Freeze-Spur, kein Slot
            let loop = r.loopPulses[index] ?? max(1, pattern.timeSignature.pulsesPerBar)
            let lane = LaneSnapshot(kind: .midi, stepCount: 1, direction: .forward, pulsesPerStep: Double(loop),
                                    payload: .frozen(loopPulses: loop, pattern: index, preroll: r.preroll))
            let b = bindRuntime ? runtimeBinding(forFreeze: Self.freezeTrackID(channel: id, pattern: index)) : (slot: -1, epoch: UInt32(0))
            if bindRuntime, b.slot < 0 { freezeUnbound.insert(id) }    // kein Slot frei: der Kanal muss live spielen (R9zg-01)
            var ft = TrackSnapshot(lane: lane, midiChannel: 1, isMuted: false, isSolo: solo, timingOffset: 0,
                                   slot: b.slot, epoch: b.epoch, route: fr.route, routeEpoch: fr.epoch)
            tracks.append(ft)
        }
    }
}
