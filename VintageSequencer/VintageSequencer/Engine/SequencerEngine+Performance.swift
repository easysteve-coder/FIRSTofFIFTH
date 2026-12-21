import Foundation
import Combine
import Atomics

// MARK: - Performance aufnehmen (v1.20.258, Etappe 7; Mitschrift aus dem Takt-Thread seit v1.20.264)
//
// Ablauf: Taste an → `perfListen` = Sitzung. Der Takt-Thread meldet den Beginn am nächsten Taktstrich (beim Start
// Puls 0), danach jeden Wechsel des klingenden Patterns und jeden neuen Stumm-/Solo-Stand (`perfStamp`). Main führt zu
// jeder Kennung den Stand aller Patterns (`performanceStates`). Ende im Stoppabschluss (`completeStop`) nach bewiesener
// Ruhe, unter Transportbesitz und vor der Vorbereitung einer neuen Sitzung: Meldungen lesen, Endlage an der wirksamen
// Audio-Stoppkante (höchstens Ende des letzten bestätigten Pulses), Aufnahme bauen, übernehmen. Eingaben nach dem Stopp
// erreichen die Aufnahme nicht; hat der Nutzer eine umgeschaltete Zeile danach verändert, wird verweigert.

/// Stumm-/Solo-Stand aller Patterns zu einer Kennung.
struct PerformanceState: Equatable {
    var muted: [Int: Set<UUID>]
    var solo: Set<Int>
    /// Aufbau je Pattern: Spuren (Identität und Zeile, in Reihenfolge) und volle Taktart. Die Übernahme rechnet mit dem
    /// Modell und verlangt, dass jede gespielte Fassung dem Ziel entspricht (R37-02, R38-01).
    var structure: [Int: PatternStructure] = [:]
    /// Eingefrorene oder einfrierende Kanäle (Probe ohne Freeze, R39-03): jede gehörte Fassung muss ohne sein.
    var frozen = false
}

struct PatternStructure: Equatable {
    var tracks: [UUID]
    var rows: [UUID]
    var meter: TimeSignature
}

extension SequencerEngine {
    /// Stumme Zeilen je Pattern.
    func mutedRows() -> [Int: Set<UUID>] {
        var out: [Int: Set<UUID>] = [:]
        for (i, p) in patterns.enumerated() {
            let m = Set(p.tracks.filter(\.isMuted).map(\.row))
            if !m.isEmpty { out[i] = m }
        }
        return out
    }

    /// Kennung des aktuellen Stumm-/Solo-Stands für die Veröffentlichung; neu nur bei Änderung.
    func performanceStamp() -> UInt32 {
        let st = currentPerformanceState()
        guard st != performanceLastState || performanceStates[performanceStampCounter] == nil else { return performanceStampCounter }
        // Obergrenze während einer Mitschrift: darüber ist sie verloren (Hinweis beim Stopp), keine weiteren Stände.
        if performance.recording, performanceStates.count >= Self.performanceStateBudget {
            performance.overflowed = true
            return performanceStampCounter
        }
        performanceStampCounter &+= 1
        performanceStates[performanceStampCounter] = st
        performanceLastState = st
        // Ohne Mitschrift: die jüngsten 64 bleiben (ein Tick kann eine ältere Fassung noch halten, R37-05).
        if !performance.recording, performanceStates.count > 64 {
            let cut = performanceStampCounter &- 64
            performanceStates = performanceStates.filter { $0.key > cut }
        }
        return performanceStampCounter
    }
    static let performanceStateBudget = 4096

    func currentPerformanceState() -> PerformanceState {
        var structure: [Int: PatternStructure] = [:]
        for (i, p) in patterns.enumerated() {
            structure[i] = PatternStructure(tracks: p.tracks.map(\.id), rows: p.tracks.map(\.row), meter: p.timeSignature)
        }
        return PerformanceState(muted: mutedRows(),
                                solo: Set(patterns.indices.filter { patterns[$0].tracks.contains(where: \.isSolo) }),
                                structure: structure, frozen: !freezeRecords.isEmpty || !freezeJobs.isEmpty)
    }

    /// Ohne Mitschrift nur die jüngsten 64 Kennungen (vor einem neuen Auftrag und nach dem Abschluss, R37-05).
    func trimPerformanceStates() {
        let cut = performanceStampCounter &- 64
        performanceStates = performanceStates.filter { $0.key > cut }
        if performanceStates[performanceStampCounter] == nil, let last = performanceLastState {
            performanceStates[performanceStampCounter] = last
        }
    }

    /// Beim Übernehmen einer Sitzung: Taste an und kein Song aktiv → Mitschrift ab dem ersten Taktstrich.
    func beginPerformanceIfArmed(session: UInt32) {
        guard performance.armed, !performance.recording else { return }
        // Im Arrangement erst mit dem Pattern-Teil (Z2a-3a, Codex 118 §.400).
        guard arrangementModel == nil else { performance.armed = false; showTransportHint(strings.arrangementLinearOnly); return }
        guard !playSong.isActive else { showTransportHint(strings.performanceSongActive); return }
        guard freezeRecords.isEmpty, freezeJobs.isEmpty else { performance.armed = false; showTransportHint(strings.performanceFrozen); return }
        listenPerformance(session: session)
    }

    /// Neuer Auftrag mit eigener Kennung (R37-01): Meldungen anderer Aufträge zählen nicht.
    private func listenPerformance(session s: UInt32) {
        _ = perfReports.drain()                     // Reste früherer Aufträge
        performanceTakeCounter &+= 1
        if performanceTakeCounter == 0 { performanceTakeCounter = 1 }
        let key = UInt64(s) << 32 | UInt64(performanceTakeCounter)
        trimPerformanceStates()
        performance.begin(session: s, document: documentEpoch, key: key)
        perfListen.store(key, ordering: .releasing)
    }

    /// Taste: an im Lauf beginnt am nächsten Taktstrich des klingenden Abschnitts (vom Takt-Thread gemeldet). Aus verwirft.
    /// Stopp-Befehl für die Mitschrift festhalten (R36-03, R39-01, R41-01): Kennungsstand und die Zeit, die auch
    /// Sitzungsende und MIDI-Aufnahme bekommen. Nur der erste Befehl der Sitzung zählt.
    func markPerformanceStop(session s: UInt32, at host: UInt64) {
        guard performance.recording, performance.session == s, performance.stampAtStop == nil else { return }
        performance.stampAtStop = performanceStampCounter
        performance.hostAtStop = host
    }

    func setPerformanceArmed(_ on: Bool) {
        if on, arrangementModel != nil { performance.armed = false; showTransportHint(strings.arrangementLinearOnly); return }
        // Mit eingefrorenen Kanälen bleibt die Taste aus (R40-02).
        if on, !freezeRecords.isEmpty || !freezeJobs.isEmpty { performance.armed = false; showTransportHint(strings.performanceFrozen); return }
        performance.armed = on
        if !on {
            if performance.recording {
                perfListen.store(0, ordering: .releasing)
                performance.cancel()
                showTransportHint(strings.performanceDiscarded, beep: false)
            }
            resumeFreezesLater()               // zurückgestellte Wiederherstellung aus der Datei (R41-02)
            return
        }
        guard isPlaying, !performance.recording, let s = currentUISession else { return }
        guard !playSong.isActive else { showTransportHint(strings.performanceSongActive); return }
        guard freezeRecords.isEmpty, freezeJobs.isEmpty else { showTransportHint(strings.performanceFrozen); return }
        listenPerformance(session: s)
    }

    /// Song eingeschaltet oder Abbruch: Takt-Thread hört auf zu melden.
    func stopPerformanceListening() { perfListen.store(0, ordering: .releasing) }

    /// Endlage der Sitzung `s` an der wirksamen Stoppkante (im Stoppabschluss vor `rack.transportStopped`).
    func performanceEndPulse(session s: UInt32, at host: UInt64) -> Double? {
        guard performance.recording, performance.session == s else { return nil }
        // Nach der Ruhe des Takt-Threads (Stoppabschluss): alle Anker stehen fest. Gelesen an der früheren der beiden
        // Kanten — Audio-Stopp oder Stopp-Befehl (R40-01) —, höchstens bis zum Ende des dort zuletzt bestätigten
        // Pulses: `HostSync` rechnet sonst über einen verspätet geplanten Puls hinaus (R34-02).
        let at = min(host, performance.hostAtStop ?? host)
        let st = rack.hostSync.state(at: at)
        return st.session == s ? min(st.pulse, Double(st.anchorPulse + 1)) : 0
    }

    /// Abschluss im Stoppabschluss nach bewiesener Ruhe, unter Transportbesitz, vor der Vorbereitung einer neuen Sitzung.
    func finishPerformance(session s: UInt32, endPulse: Double?) {
        guard performance.recording, performance.session == s else { return }
        perfListen.store(0, ordering: .releasing)
        if performance.stampAtStop == nil { performance.stampAtStop = performanceStampCounter }
        let key = performance.key
        let reports = perfReports.drain().filter { $0.key == key }
        let lost = perfReports.lostKey.load(ordering: .acquiring) == key || performance.overflowed
        let doc = performance.document, stopStamp = performance.stampAtStop, stopHost = performance.hostAtStop
        performance.finish()
        defer { resumeFreezesLater() }       // nach der Mitschrift zurückgestellte Freezes wiederherstellen (R41-02, R42-02)
        defer { trimPerformanceStates() }
        guard let end = endPulse else { return }
        guard !lost else { showTransportHint(strings.performanceDiscarded, beep: false); return }
        // Eingefrorene oder einfrierende Kanäle: Ausgabe und Bestand hängen an Freeze-Bindungen (R38, Probe ohne Freeze).
        guard freezeRecords.isEmpty, freezeJobs.isEmpty else { showTransportHint(strings.performanceFrozen); return }
        // Meldungen, deren Puls erst nach dem Stopp-Befehl fällig war, sind nicht gehört (R40-01).
        let heardReports = stopHost.map { h in reports.filter { $0.host < h } } ?? reports
        switch Self.buildTake(heardReports, endPulse: end, states: performanceStates, stampAtStop: stopStamp) {
        case .none: return                                   // vor dem ersten Taktstrich gestoppt
        case .unknown: showTransportHint(strings.performanceDiscarded, beep: false)   // Zuordnung fehlt (R37-05)
        case .changed: showTransportHint(strings.performanceChangedAfterStop)        // Aufbau geändert (R38-01, R36-03)
        case .frozen: showTransportHint(strings.performanceFrozen)                    // gefroren gehört (R40-02)
        case .take(let built):
            commitPerformance(built.take, document: doc, soloSeen: built.solo, heard: built.heard, structure: built.structure)
        }
    }

    /// Aufnahme aus den Meldungen: Beginn, Wechsel, Stumm-Änderungen des klingenden Patterns, Solo-Merker und der
    /// zuletzt gehörte Stumm-Stand je Pattern. Meldungen ab der Endlage zählen nicht (nicht mehr gehört).
    struct BuiltTake {
        var take: PerformanceTake
        var solo: Set<Int>
        var heard: [Int: Set<UUID>]
        /// Aufbau je gespieltem Pattern (in allen gespielten Fassungen gleich).
        var structure: [Int: PatternStructure]
    }
    enum BuildResult { case none, unknown, changed, frozen, take(BuiltTake) }

    /// `stampAtStop`: letzte Kennung beim Stopp-Befehl; eine spätere Fassung im aufgeschobenen Abschluss ist eine
    /// Eingabe nach dem Stopp (R36-03).
    static func buildTake(_ reports: [PerformanceReport], endPulse: Double, states: [UInt32: PerformanceState],
                          stampAtStop: UInt32? = nil) -> BuildResult {
        guard let i0 = reports.firstIndex(where: \.start), Double(reports[i0].pulse) < endPulse else { return .none }
        guard let s0 = states[reports[i0].stamp] else { return .unknown }
        let first = reports[i0]
        if let limit = stampAtStop, first.stamp > limit { return .changed }     // auch der Beginn (R39-01)
        guard !s0.frozen else { return .frozen }
        var structure: [Int: PatternStructure] = [:]
        // Aufbau des gespielten Patterns muss in jeder seiner Fassungen gleich sein (R38-01).
        func play(_ p: Int, _ st: PerformanceState) -> Bool {
            guard let s = st.structure[p] else { return false }
            if let known = structure[p] { return known == s }
            structure[p] = s; return true
        }
        guard play(first.pattern, s0) else { return .changed }
        var take = PerformanceTake(startPattern: first.pattern, startMuted: s0.muted, startPulse: Double(first.pulse))
        take.tempo = first.bpm > 0 ? first.bpm : nil
        var heard = s0.muted
        var solo: Set<Int> = s0.solo.contains(first.pattern) ? [first.pattern] : []
        var cur = first.pattern
        for r in reports[(i0 + 1)...] where Double(r.pulse) < endPulse {
            guard let st = states[r.stamp] else { return .unknown }
            if let limit = stampAtStop, r.stamp > limit { return .changed }
            guard !st.frozen else { return .frozen }
            guard play(r.pattern, st) else { return .changed }
            let p = Double(r.pulse)
            if r.bpm != first.bpm { take.tempo = nil }          // Tempo im Take geändert oder EXT (Codex 45)
            if r.pattern != cur { take.events.append((p, .pattern(r.pattern))); cur = r.pattern }
            let old = heard[cur] ?? [], now = st.muted[cur] ?? []
            for row in now.subtracting(old) { take.events.append((p, .mute(pattern: cur, row: row, muted: true))) }
            for row in old.subtracting(now) { take.events.append((p, .mute(pattern: cur, row: row, muted: false))) }
            heard[cur] = now.isEmpty ? nil : now
            if st.solo.contains(cur) { solo.insert(cur) }
        }
        take.endPulse = max(take.startPulse, endPulse)
        return .take(BuiltTake(take: take, solo: solo, heard: heard, structure: structure))
    }

    /// Übernahme: nur im Projekt der Aufnahme; ein umkehrbarer Schritt.
    /// `heard`: zuletzt gehörter Stumm-Stand je Pattern (nil = aktueller Modellstand, für Tests).
    func commitPerformance(_ take: PerformanceTake, document: Int, soloSeen: Set<Int> = [], heard: [Int: Set<UUID>]? = nil,
                           structure: [Int: PatternStructure]? = nil) {
        guard document == documentEpoch else { showTransportHint(strings.performanceDiscarded, beep: false); return }
        guard arrangementModel == nil else { showTransportHint(strings.arrangementLinearOnly); return }   // Z2a-3a
        let pats = patterns
        let current = mutedRows()
        let s = strings
        // Gespielte Patterns: Stumm aller Zeilen, Spuren und Taktart wie zuletzt gehört — sonst wurde nach dem Gehörten
        // etwas geändert (nach dem Stopp oder im verlassenen Pattern): Eingabe bleibt, Aufnahme verweigert (R36-03, R37-02).
        if let heard {
            let now = currentPerformanceState()
            for p in take.playedPatterns {
                let changed = (heard[p] ?? []) != (current[p] ?? [])
                    || (structure.map { $0[p] != now.structure[p] } ?? false)
                if changed { showTransportHint(s.performanceChangedAfterStop); return }
            }
        }
        let r = take.apply(to: songState.song, currentMuted: current,
                           pulsesPerBar: { pats.indices.contains($0) ? pats[$0].timeSignature.pulsesPerBar : Song.pulsesPerBar })
        guard r.appended > 0 else {
            if r.dropped > 0 { showTransportHint(s.performanceDropped(r.dropped)) }
            return
        }
        // Solo in einem beteiligten Pattern (während der Aufnahme gespielt oder jetzt gesetzt): verweigert (R34-03, R36-06).
        let touched = r.patterns.union(r.unmute.keys)
        guard !touched.contains(where: { soloSeen.contains($0) || (pats.indices.contains($0) && pats[$0].tracks.contains(where: \.isSolo)) }) else {
            showTransportHint(s.performanceSoloActive); return
        }
        var tracks: [TrackData] = []
        for (p, rows) in r.unmute where pats.indices.contains(p) {
            tracks += pats[p].tracks.filter { rows.contains($0.row) && $0.isMuted }
        }
        let old = songState.song
        var new = r.song
        // Tempo des Anhangs (Codex 44/45): trägt der Song schon Abschnittstempi, bekommt der erste angehängte Abschnitt
        // ausdrücklich das gehörte Tempo — sonst erbte er den letzten Wert.
        if old.scenes.contains(where: { $0.bpm != nil }), new.scenes.indices.contains(new.scenes.count - r.appended) {
            // Das im Tick gehörte, feste INT-Tempo; geändert oder EXT: keine Übernahme (Codex 45).
            guard let t = take.tempo else { showTransportHint(s.performanceTempoUnknown); return }
            new.scenes[new.scenes.count - r.appended].bpm = t
        }
        // Bestandsschutz (R35-02, R36-02): klingende Zeilen je bisherigem Abschnitt gleich, keine Spurgrenze berührt.
        let unmuted = Set(tracks.map(\.id))
        guard let before = Self.audibleSections(old, pats, upTo: old.scenes.count, muted: { $0.isMuted }),
              let after = Self.audibleSections(new, pats, upTo: old.scenes.count, muted: { $0.isMuted && !unmuted.contains($0.id) }),
              before == after else {
            showTransportHint(s.performanceWouldChangeArrangement); return
        }
        // Offene Verschachtelung: keine eigene Undo-Einheit möglich → vor jeder Änderung verweigern (R39-02).
        if let um = undoManager, um.groupingLevel > 1 { showTransportHint(s.performanceDiscarded, beep: false); return }
        applyPerformance(song: new, unmute: tracks, muted: false)
        registerPerformanceUndo(old: old, new: new, unmute: tracks)
        showTransportHint(r.dropped > 0 ? s.performanceDropped(r.dropped) : s.performanceAppended(r.appended), beep: false)
    }

    /// Eigener Schritt, synchron mit der Übernahme (R36-05, R37-04): eine schon belegte Ereignisgruppe (etwa mit einem im
    /// selben Stoppabschluss eingetragenen MIDI-Take) wird davor geschlossen, die eigene danach. Kennzeichen „nur im Stillstand“:
    /// Stumm und Song ändern sich zusammen unter Besitz des ruhenden Transports.
    private func registerPerformanceUndo(old: Song, new: Song, unmute tracks: [TrackData]) {
        guard let um = undoManager else { return }
        (um as? DocumentUndoManager)?.closeUsedEventGroup()
        registerReversibleUndo(um: um, target: self, actionName: strings.undoPerformance, tag: .quiet,
                               forward: { $0.applyPerformance(song: new, unmute: tracks, muted: false) },
                               backward: { $0.applyPerformance(song: old, unmute: tracks, muted: true) })
        (um as? DocumentUndoManager)?.sealGroup()              // danach: die nächste Aktion bekommt eine eigene (R37-04)
        performanceRegistrations += 1
    }

    /// Klingende Zeilen der ersten `upTo` Abschnitte: Zeile, Spur und Zyklusstand am Abschnittsbeginn.
    /// nil: ein Abschnitt hat mehr Zeilen, als gleichzeitig spielen können (die Wiedergabe kürzt dann; Bestand nicht belegt).
    static func audibleSections(_ song: Song, _ patterns: [Pattern], upTo n: Int, muted: (TrackData) -> Bool) -> [Set<String>]? {
        let layout = ArrangementLayout.build(song: song, patterns: patterns, fallbackPattern: 0)
        var byID: [UUID: TrackData] = [:]
        for p in patterns { for t in p.tracks { byID[t.id] = t } }
        var out: [Set<String>] = []
        for i in 0..<min(n, layout.cells.count) {
            guard layout.cells[i].count <= maxTracksPerPattern else { return nil }
            out.append(Set(layout.cells[i].compactMap { c in
                guard let t = byID[c.trackID], !muted(t) else { return nil }
                return "\(c.row)|\(c.trackID)|\(c.lead)"
            }))
        }
        return out
    }

    /// Erst Stumm (Spuridentität), dann Song: `applySong` bereitet danach den EXT-Start mit dem vollständigen Stand vor.
    func applyPerformance(song: Song, unmute tracks: [TrackData], muted: Bool) {
        guard arrangementModel == nil else { return }       // Z2a-3a: Undo eines Altschritts schreibt keinen Song
        for t in tracks where t.isMuted != muted { t.isMuted = muted; t.changed.send() }
        applySongForPerformance(song)
    }

    /// Projekt ersetzen (Neu, Öffnen, Version, Assistent, Beenden) während einer Mitschrift: verweigert (R36-04).
    /// Vor dem Ersetzen des Dokuments (Frage „Sichern?“, Rückwegsicherung einer Version; Codex 106/D5): die laufende
    /// MIDI-Aufnahme wird wie vor Undo bis jetzt eingeordnet und geschrieben, damit der gerade gehaltene Ton im alten
    /// Projekt und in seiner Sicherung steht, bevor das Laden ihn verwirft. false (mit Hinweis): ein Stopp oder Take ist
    /// noch unterwegs — dann nichts ersetzen.
    func settleMIDIRecordingForReplacement() -> Bool {
        guard let r = _midiRecorder, r.armedTrackID != nil || r.openTakes > 0 else { return true }
        guard r.settle() else { showTransportHint(strings.replaceWhileRecordingSettles); return false }
        return true
    }

    func performanceBlocksReplacement() -> Bool {
        guard performance.recording else { return false }
        showTransportHint(strings.performanceBlocksReplace)
        return true
    }
}
