import Foundation

// MARK: - Automation (v1.20.240, Etappe 6)
//
// Schreibweg (ENGINEERING „Schreibwege und Undo-Vertrag“): Hüllkurven gehören dem Kanal im Rack. Jede abgeschlossene
// Geste (Punkt setzen, verschieben, löschen, Kurvenart) ist ein Undo-Schritt mit der ganzen Hüllkurve vorher/nachher,
// gebunden an Kanal-ID und Ziel. Während der Wiedergabe zulässig; der Snapshot folgt über `onAutomationChange`.

extension SequencerEngine {
    /// Hüllkurve eines Kanalziels setzen (nil = entfernen) mit Undo.
    ///
    /// `ifCurrent` (Architektur 12/2026 C1): Stand, auf dem die Bearbeitung beruht. Weicht die Kurve inzwischen davon ab
    /// (Undo, Schreibdurchgang, anderes Fenster), wird nichts übernommen — eine alte Vorschau ersetzt nie eine neuere
    /// Kurve. Rückgabe false = abgelehnt. `nil` = ohne Prüfung (programmatische Wege mit eigenem Stand).
    @discardableResult
    func setChannelAutomation(_ id: UUID, target: AutomationTarget, lane: AutomationLane?, ifCurrent: AutomationLane?? = nil,
                              actionName: String) -> Bool {
        guard let c0 = rack.channel(id) else { return false }
        if let expected = ifCurrent, c0.automationLane(target) != expected {
            showTransportHint(strings.automationChangedMeanwhile)
            return false
        }
        if case .parameter(let ref) = target, lane != nil,
           let t = rack.resolveParameter(ref, in: id),
           ccParameterTargets().contains(InstrumentRack.paramConflictKey(id, t)) {
            showTransportHint(strings.paramCCWins)
        }
        var lane = lane
        // Offener Schreibdurchgang dieses Ziels bei Moduswechsel, Aus oder Entfernen: zuerst gegen die bisherige Kurve
        // übernehmen, den Wechsel dann auf die übernommene Kurve anwenden (R20-03). Take und Wechsel fallen in dasselbe
        // Bedienereignis und sind damit ein gemeinsamer Undo-Schritt. Eine Punktänderung lässt den Durchgang offen; er
        // ersetzt beim Abschluss nur seinen eigenen Bereich (R22-07).
        let key = AutomationKey(id, target)
        if target.isMixer, let sess = automationSessions[key], let before = c0.automationLane(target),
           lane == nil || lane?.points == before.points {
            sampleAutomation(sess, at: automationPosition())
            commitAutomationSessions([key])
            if var l = lane, let now = rack.channel(id)?.automationLane(target) {
                let mode = l.mode, enabled = l.enabled
                l = now; l.mode = mode; l.enabled = enabled
                lane = l
            }
        }
        guard let c = rack.channel(id) else { return false }
        let old = c.automationLane(target)
        guard old != lane else { return true }
        rack.setAutomation(lane, target: target, for: id)
        // Nur tatsächlich übernommene Änderungen bekommen Undo (R18-08).
        guard rack.channel(id)?.automationLane(target) == lane else { return false }
        if let um = undoManager {
            registerReversibleUndo(um: um, target: self, actionName: actionName,
                                   forward: { e in e.rack.setAutomation(lane, target: target, for: id) },
                                   backward: { e in e.rack.setAutomation(old, target: target, for: id) })
        }
        return true
    }
}

// MARK: - Touch, Latch, Write (v1.20.241, Nachbesserung Codex 19 in v1.20.242)
//
// Wie Logic. Während das Arrangement spielt (Song-Lauf mit Lage) und der Kanal eine Lautstärkestufe hat, gilt:
// - Read: Ein Griff am Fader übersteuert bis zum Loslassen, nichts wird geschrieben, der Handwert bleibt.
// - Touch: Ein Griff schreibt; beim Loslassen wird der Abschnitt übernommen, danach gilt die Kurve.
// - Latch: wie Touch, nach dem Loslassen bleibt der letzte Wert und wird bis zum Stopp geschrieben.
// - Write: vom Eintritt in den Song-Lauf bis zum Stopp wird der Faderwert geschrieben.
// Nur ein Griff (Ziehen mit Anfang und Ende) übersteuert und schreibt (R19-01); Scrollrad, Pfeiltasten und
// Doppelklick ändern den Handwert. Beim Griff gilt sofort der gerade gehörte Wert, geschrieben wird ab derselben Lage.
// Die Lage kommt aus `HostSync` (wie der Abspielpunkt), 25 Hz plus jede Faderbewegung. Ein Abschnitt endet bei jedem
// Sprung (vor oder zurück, gemessen gegen den Tempoverlauf), Cycle, Song-Loop und an der Stoppkante (R19-03).
// Ende einer Sitzung (Übernahme in die Kurve): Loslassen in Touch, Stopp, Song aus, Moduswechsel oder Wegfall der
// Hüllkurve, Projektwechsel (R19-02/05). Alle beim selben Ereignis übernommenen Kanäle bilden einen Undo-Schritt.

/// Schlüssel einer Schreibsitzung: Kanal und Ziel im Kanalzug (Lautstärke, Panorama v1.20.243, Send v1.20.247).
struct AutomationKey: Hashable {
    let id: UUID
    let target: AutomationTarget
    init(_ id: UUID, _ target: AutomationTarget) { self.id = id; self.target = target }
    static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.target.same(as: b.target) }
    func hash(into h: inout Hasher) { h.combine(id); h.combine(target.key) }
}

final class AutomationWriteSession {
    let mode: AutomationMode
    /// Abschnitte (je Durchlauf ohne Sprung) mit Stützpunkten (Lage, Wert in der Einheit des Ziels).
    var segments: [[(pulse: Double, value: Double)]] = [[]]
    var value: Double
    /// Letzte Abtastung: Hostzeit, Pulsrate und Song-Lauf (Sprungerkennung).
    var lastHost: UInt64 = 0
    var lastRate: Double = 0
    var lastRun: SongRunAnchor.Run?
    init(mode: AutomationMode, value: Double) { self.mode = mode; self.value = value }
}

/// Lage im Stück zu einem Zeitpunkt, einmal je Abtastung für alle Ziele bestimmt (R20-11).
struct AutomationPosition {
    let pulse: Double
    let rate: Double
    let host: UInt64
    let run: SongRunAnchor.Run
}

extension SequencerEngine {

    private static let hostTicksPerSecond: Double = {
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
        return 1_000_000_000.0 * Double(tb.denom) / Double(tb.numer)
    }()

    /// Hörbare Lage im Stück zur Hostzeit (nil ohne Song-Lauf). `beforeEnd`: an einer Stoppkante die Lage kurz davor,
    /// fortgeschrieben auf die Kante (dort meldet `HostSync` schon Stillstand, R20-02).
    func automationPosition(at host: UInt64 = mach_absolute_time(), beforeEnd: Bool = false) -> AutomationPosition? {
        guard let anchor = songRunAnchor else { return nil }
        let back: UInt64 = beforeEnd ? UInt64(0.002 * Self.hostTicksPerSecond) : 0
        let q = host > back ? host - back : host
        let st = rack.hostSync.state(at: q)
        guard st.moving else { return nil }
        let layout = playbackLayout()
        let rate = st.tempo * Double(MIDITime.pulsesPerQuarter) / 60
        let pulse = st.pulse + (beforeEnd ? 0.002 * rate : 0)
        guard let p = layout.songPosition(anchor, pulse: pulse, cycle: layout.cyclePulses(playSong.cycle)) else { return nil }
        let run = anchor.entryPulse.map { pulse < Double($0) } == true ? (anchor.previous ?? anchor.run) : anchor.run
        return AutomationPosition(pulse: p, rate: rate, host: host, run: run)
    }

    /// Hüllkurve, die gerade wirkt: eingeschaltet, mit Punkten, Stufe eingebaut (R19-06).
    private func activeLane(_ k: AutomationKey) -> AutomationLane? {
        guard let lane = rack.channel(k.id)?.automationLane(k.target), lane.enabled, !lane.points.isEmpty,
              rack.automationValue(k.id, target: k.target) != nil else { return nil }
        return lane
    }
    /// Handwert des Ziels (Fader bzw. Panoramaknopf).
    private func handValue(_ k: AutomationKey) -> Float {
        guard let c = rack.channel(k.id) else { return k.target == .pan ? 0 : 1 }
        switch k.target {
        case .volume: return c.volume
        case .pan: return c.pan
        case .send(let b): return c.sends.first { $0.bus == b }?.level ?? 0
        case .parameter, .midiCC: return 0
        }
    }

    /// Verdrahtung mit dem Rack (einmal beim Anlegen der Engine).
    func installAutomationHooks() {
        rack.faderInterceptor = { [weak self] id, target, v in self?.automationControlMoved(AutomationKey(id, target), value: v) ?? false }
        rack.onFaderTouch = { [weak self] id, target, began in self?.automationControlTouched(AutomationKey(id, target), began: began) ?? false }
        rack.onAutomationTargetsEnding = { [weak self] targets, commit, at in
            self?.automationTargetsEnding(targets.map { AutomationKey($0.0, $0.1) }, commit: commit, at: at)
        }
        rack.onAutomationGripsLost = { [weak self] targets in
            guard let self else { return }
            let keys = targets.map { AutomationKey($0.0, $0.1) }
            for k in keys { self.releaseTouch(k); self.automationWriteAtStart.remove(k) }
            self.orphanGrips(keys)
        }
    }

    /// Ziele fallen weg (Send entfernt/umgehängt, Bus oder Kanal gelöscht, R23-03): ein offener Durchgang wird an der
    /// aktuellen Lage übernommen — der Zeitraum ohne Send kommt nicht in die Kurve —, Übersteuerung und Griff enden.
    /// Ein Wiederanlegen im Lauf wirkt bis zum nächsten Stopp mit dem Handpegel (Stufenumbau nur im Stillstand).
    /// Auch beim Verlust einer Send-Stufe durch einen Anschlussfehler (R24-04). `commit` false: Kanal wird gelöscht.
    func automationTargetsEnding(_ keys: [AutomationKey], commit: Bool = true, at host: UInt64? = nil) {
        let open = keys.filter { automationSessions[$0] != nil }
        if !commit { for k in open { automationSessions[k] = nil } }
        if commit, !open.isEmpty {
            // Lage am Verlust (R25-04); Proben danach gehören nicht mehr in den Take.
            let pos = host.map { automationPosition(at: $0) } ?? automationPosition()
            if let pos {                                       // nur der laufende Abschnitt kann über den Verlust reichen
                for k in open { if let sess = automationSessions[k], let last = sess.segments.indices.last {
                    sess.segments[last].removeAll { $0.pulse > pos.pulse }
                } }
            }
            for k in open { if let sess = automationSessions[k] { sampleAutomation(sess, at: pos) } }
            commitAutomationSessions(open)
            for k in open { automationSessions[k] = nil }        // auch ein abgelehnter Take endet hier
        }
        for k in keys { releaseTouch(k); automationWriteAtStart.remove(k) }
        orphanGrips(keys)
    }

    /// Reglerzug während der Automation. true: übernommen (Handwert bleibt). Nur innerhalb eines Griffs (R19-01).
    func automationControlMoved(_ k: AutomationKey, value: Float) -> Bool {
        // Griff, den die Engine schon beendet hat (Stopp, Moduswechsel, Song aus): späte Ausgaben der Geste und der
        // Esc-Rücksetzer verpuffen, statt den Handwert zu verstellen (R22-03).
        if automationOrphanGrips.contains(k) { return true }
        // Angenommener Griff: immer der Automation zugeordnet, auch wenn gerade keine Lage bestimmbar ist (R22-02).
        guard automationGrips.contains(k), activeLane(k) != nil else { return false }
        rack.setAutomationTouch(k.id, target: k.target, value: value)
        if let sess = automationSessions[k] {
            sess.value = Double(value)
            sampleAutomation(sess, at: automationPosition())
        }
        return true
    }

    /// Die Engine beendet Griffe, die der Regler noch hält.
    private func orphanGrips(_ keys: some Sequence<AutomationKey>) {
        for k in keys where automationGrips.remove(k) != nil { automationOrphanGrips.insert(k) }
    }

    @discardableResult
    func automationControlTouched(_ k: AutomationKey, began: Bool) -> Bool {
        if began {
            guard let lane = activeLane(k), isPlaying, let pos = automationPosition() else { return false }
            automationGrips.insert(k)
            // Sofort der gehörte Wert (kein Sprung beim bloßen Greifen), geschrieben ab derselben Lage.
            let heard = rack.automationValue(k.id, target: k.target) ?? handValue(k)
            rack.setAutomationTouch(k.id, target: k.target, value: heard)
            if lane.mode != .read, !automationWritingBlocked {
                let sess = automationSessions[k] ?? startAutomationSession(k, mode: lane.mode, value: Double(heard), at: pos)
                sess.value = Double(heard)
                sampleAutomation(sess, at: pos)
            }
            return true
        }
        // Loslassen (auch Abbruch, Esc, Schließen des Mixers).
        if automationOrphanGrips.remove(k) != nil { return false }
        guard automationGrips.remove(k) != nil else { return false }
        let mode = automationSessions[k]?.mode ?? rack.channel(k.id)?.automationLane(k.target)?.mode ?? .read
        switch mode {
        case .read:
            releaseTouch(k)
        case .touch:
            if let sess = automationSessions[k] { sampleAutomation(sess, at: automationPosition()) }
            commitAutomationSessions([k])
            releaseTouch(k)
        case .latch, .write:
            break                                             // schreibt mit dem letzten Wert weiter bis zum Stopp
        }
        return true
    }

    private func releaseTouch(_ k: AutomationKey) { rack.setAutomationTouch(k.id, target: k.target, value: nil) }

    /// Neue Sitzung; Write beginnt am Einstieg des laufenden Song-Laufs, wenn der gerade erst begonnen hat (R20-02).
    @discardableResult
    private func startAutomationSession(_ k: AutomationKey, mode: AutomationMode, value: Double,
                                        at pos: AutomationPosition) -> AutomationWriteSession {
        let n = AutomationWriteSession(mode: mode, value: value)
        automationSessions[k] = n
        if mode == .write, automationWriteAtStart.remove(k) != nil, let entry = automationRunEntry(pos), entry < pos.pulse {
            n.segments[0].append((entry, value))
        }
        n.lastRun = pos.run
        ensureAutomationTimer()
        return n
    }

    /// Lage am Einstieg des Laufs von `pos`, sofern er weniger als zwei Viertel zurückliegt.
    private func automationRunEntry(_ pos: AutomationPosition) -> Double? {
        let layout = playbackLayout()
        let startPulse = Double(pos.run.startPulse + max(0, pos.run.offset))
        guard let p = layout.songPosition(runScene: pos.run.scene, runStartPulse: pos.run.startPulse, pulse: startPulse,
                                          runOffset: pos.run.offset, cycle: layout.cyclePulses(playSong.cycle)),
              pos.pulse >= p, pos.pulse - p < 48 else { return nil }
        return p
    }

    /// Transport läuft: Übersteuerungen der vorigen Sitzung lösen; Write ist vom ersten Song-Puls an mit dem Handwert
    /// hörbar (die Stufe übersteuert ab dem ersten Stützpunkt des Laufs, R20-02).
    func automationTransportStarted() {
        automationWritingBlocked = false
        orphanGrips(automationGrips)
        automationWriteAtStart.removeAll()
        for c in rack.channels {
            for t in c.mixerTargets {
                let k = AutomationKey(c.id, t)
                automationLastMode[k] = c.automationLane(t).flatMap { $0.enabled ? $0.mode : nil }
                if let lane = c.automationLane(t), lane.enabled, lane.mode == .write {
                    automationWriteAtStart.insert(k)            // nur diese beginnen rückwirkend am Laufeinstieg (R21-02)
                    rack.setAutomationTouch(c.id, target: t, value: handValue(k))
                } else {
                    releaseTouch(k)
                }
            }
        }
        ensureAutomationTimer()
    }

    /// Stoppkante `host`, vor dem Löschen des Songplans (R20-02): letzte Lage kurz vor der Kante, auf sie fortgeschrieben.
    func automationTransportStopping(at host: UInt64) {
        guard !automationSessions.isEmpty, let pos = automationPosition(at: host, beforeEnd: true) else { return }
        for sess in automationSessions.values { sampleAutomation(sess, at: pos) }
    }
    func automationTransportStopped() {
        automationTimer?.invalidate(); automationTimer = nil
        orphanGrips(automationGrips)
        commitAutomationSessions(Array(automationSessions.keys))
    }

    /// Vor dem Speichern (`keepOpen`: der Durchgang schreibt nahtlos weiter) und vor jedem Projektwechsel bzw. Beenden
    /// (Durchgänge enden, Übersteuerung gelöst, bis zum nächsten Start beginnt kein neuer Durchgang — die Speicherfrage
    /// sieht damit alles, R19-05/R20-04).
    func flushAutomationSessions(keepOpen: Bool) {
        if !keepOpen, isPlaying { automationWritingBlocked = true }
        guard !automationSessions.isEmpty || !automationGrips.isEmpty else { return }
        // Speichern übernimmt nur bisher Abgetastetes (die nächste Abtastung schließt nahtlos an): wiederholte Flushes an
        // derselben Speichergrenze ändern nichts mehr (R21-06).
        if !keepOpen {
            let pos = automationPosition()
            for sess in automationSessions.values { sampleAutomation(sess, at: pos) }
        }
        let keys = Array(automationSessions.keys)
        commitAutomationSessions(keys, keepOpen: keepOpen)
        guard !keepOpen else { return }
        for k in Set(keys).union(automationGrips) { releaseTouch(k) }
        orphanGrips(automationGrips)
    }

    /// Hüllkurve von außen geändert (Undo/Redo, Laden): ein Durchgang im alten Modus endet ohne Übernahme (der
    /// Bedienweg `setChannelAutomation` hat ihn vorher übernommen); Griffe bei jedem Wechsel gelöst (R20-03).
    func automationLaneChanged(_ id: UUID) {
        // Learn auf diesem Kanal: die Ausschlussliste galt für die alten Kurven (R26-11).
        cancelParameterAssignmentIfNeeded(id)
        if let t = parameterLearn.trackID, track(withID: t)?.instrumentID == id { parameterLearn.cancel() }
        // Auch Ziele eines gerade entfernten Sends (deren Durchgang endet).
        let targets = (rack.channel(id)?.mixerTargets ?? AutomationTarget.stageTargets)
            + automationSessions.keys.filter { $0.id == id }.map(\.target)
            + automationGrips.filter { $0.id == id }.map(\.target)
        var seen = Set<AutomationKey>()
        for t in targets where seen.insert(AutomationKey(id, t)).inserted {
            let k = AutomationKey(id, t)
            let lane = rack.channel(id)?.automationLane(t)
            let mode: AutomationMode? = lane?.enabled == true ? lane?.mode : nil
            let previous: AutomationMode? = automationLastMode[k] ?? mode     // unbekannt: kein Wechsel
            automationLastMode[k] = mode
            if let sess = automationSessions[k], mode != sess.mode {
                automationSessions[k] = nil
            }
            // Anderer Modus (auch Aus/entfernt): Griff und Übersteuerung enden, auch ohne Sitzung (R21-03). Write
            // übersteuert im Lauf wieder mit dem Handwert.
            if mode != previous {
                orphanGrips([k])
                if mode != .write { automationWriteAtStart.remove(k) }   // Write → Read → Write schreibt nicht rückwirkend
                if mode == .write, isPlaying { rack.setAutomationTouch(id, target: t, value: handValue(k)) }
                else { releaseTouch(k) }
            }
        }
    }

    private func ensureAutomationTimer() {
        guard automationTimer == nil else { return }
        let t = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.automationTick() }
        }
        RunLoop.main.add(t, forMode: .common)
        automationTimer = t
    }

    private func automationTick() {
        guard isPlaying else { automationTimer?.invalidate(); automationTimer = nil; return }
        // Song aus (oder Song-Lauf zu Ende): Sitzungen übernehmen, Übersteuerung lösen (R19-02).
        guard let pos = automationPosition() else {
            // Kurz ohne Lage (Main hat den nächsten Lauf schon übernommen, die hörbare Zeit liegt noch davor): weiter,
            // solange der Song läuft (R21-02). Nur Song aus beendet die Durchgänge.
            if songRunAnchor != nil, playSong.isActive { return }
            if !automationSessions.isEmpty {
                let keys = Array(automationSessions.keys)
                commitAutomationSessions(keys)
                for k in keys { releaseTouch(k) }
            }
            for k in automationGrips { releaseTouch(k) }
            orphanGrips(automationGrips)
            return
        }
        // Write: Sitzung ab Eintritt in den Song-Lauf mit dem Handwert.
        if !automationWritingBlocked {
            for c in rack.channels {
                for t in c.mixerTargets {
                    let k = AutomationKey(c.id, t)
                    guard let lane = activeLane(k), lane.mode == .write, automationSessions[k] == nil else { continue }
                    let v = handValue(k)
                    rack.setAutomationTouch(c.id, target: t, value: v)
                    startAutomationSession(k, mode: .write, value: Double(v), at: pos)
                }
            }
        }
        for sess in automationSessions.values { sampleAutomation(sess, at: pos) }
    }

    /// Abtastung an `pos`. Ein neuer Abschnitt beginnt bei neuem Song-Lauf (Sprung, Einstieg), Rücksprung (Cycle,
    /// Song-Loop) oder einer Lage, die nicht zum Tempo passt.
    private func sampleAutomation(_ sess: AutomationWriteSession, at pos: AutomationPosition?) {
        guard let pos else { return }
        var seg = sess.segments[sess.segments.count - 1]
        if let last = seg.last {
            // Ein normaler Szenenwechsel läuft musikalisch durch (R21-02): getrennt wird bei Rücksprung oder einer Lage,
            // die nicht zum Tempo passt. Bei neuem Song-Lauf ist die Toleranz eng, damit auch ein kurzer Sprung trennt
            // (R22-02).
            var split = pos.pulse < last.pulse - 0.5
            if !split, sess.lastHost > 0, pos.host > sess.lastHost {
                let dt = Double(pos.host - sess.lastHost) / Self.hostTicksPerSecond
                let r = max(pos.rate, sess.lastRate)
                let newRun = sess.lastRun.map { $0 != pos.run } ?? false
                let tol = newRun ? 0.5 + dt * 0.05 * r : 2 + dt * 0.1 * r
                split = abs(pos.pulse - (last.pulse + dt * r)) > tol
            }
            if split { sess.segments.append([]); seg = [] }
        }
        seg.append((pos.pulse, sess.value))
        sess.segments[sess.segments.count - 1] = seg
        sess.lastHost = pos.host; sess.lastRate = pos.rate; sess.lastRun = pos.run
    }

    /// Sitzungen übernehmen: je Ziel alle Abschnitte in die Kurve, zusammen ein Undo-Schritt (R19-09).
    /// `keepOpen`: Die Sitzung schreibt danach nahtlos weiter (ab der letzten Abtastung, R20-01). Scheitert die Übernahme
    /// (Punktgrenze), bleibt die Kurve unverändert und es gibt einen Hinweis.
    func commitAutomationSessions(_ keys: [AutomationKey], keepOpen: Bool = false) {
        var changes: [(AutomationKey, AutomationLane?, AutomationLane)] = []
        for k in keys {
            guard let sess = automationSessions[k] else { continue }
            let segments = sess.segments
            guard let old = rack.channel(k.id)?.automationLane(k.target) else { automationSessions[k] = nil; continue }
            var lane = old
            var ok = true
            for seg in segments where seg.count >= 2 {          // eine einzelne Abtastung ist noch kein Abschnitt
                let sorted = seg.sorted { $0.pulse < $1.pulse }
                // Nahe der Punktgrenze gröber ausdünnen, bevor abgelehnt wird (R22-01).
                let fits = [0.002, 0.01, 0.03, 0.1].contains { tol in
                    lane.overwrite(from: sorted.first!.pulse, to: sorted.last!.pulse, samples: sorted, tolerance: tol)
                }
                if !fits { ok = false }
            }
            // Punktgrenze: Kurve unverändert, Hinweis. Beim Speichern bleibt der Take vollständig in der Sitzung
            // (nächster Versuch beim Stopp); erst das Ende des Durchgangs gibt ihn auf (R21-01).
            guard ok else {
                showTransportHint(strings.automationTooManyPoints)
                if !keepOpen { automationSessions[k] = nil }
                continue
            }
            if keepOpen {
                let tail = segments.last?.last
                sess.segments = [tail.map { [$0] } ?? []]
            } else {
                automationSessions[k] = nil
            }
            if lane != old { changes.append((k, old, lane)) }
        }
        guard !changes.isEmpty else { return }
        for (k, _, lane) in changes { rack.setAutomation(lane, target: k.target, for: k.id) }
        let applied = changes.filter { rack.channel($0.0.id)?.automationLane($0.0.target) == $0.2 }
        guard !applied.isEmpty else { return }
        guard let um = undoManager else { return }
        registerReversibleUndo(um: um, target: self, actionName: strings.undoAutomationWrite,
                               forward: { e in for (k, _, l) in applied { e.rack.setAutomation(l, target: k.target, for: k.id) } },
                               backward: { e in for (k, o, _) in applied { e.rack.setAutomation(o, target: k.target, for: k.id) } })
    }
}

// MARK: - Plug-in-Parameter (v1.20.251, Abstimmung 19)

extension SequencerEngine {
    /// Aufgelöste Parameterziele aller CC-Spuren (alle Patterns): eine Hüllkurve auf demselben Regler wirkt nicht,
    /// die CC-Spur spielt weiter (Stephan 2026-12-08: Konflikt anzeigen).
    func ccParameterTargets() -> Set<String> {
        var out = Set<String>()
        for c in rack.channels {
            for mapping in c.controls {
                if let target = rack.resolveParameter(mapping.target, in: c.id) {
                    out.insert(InstrumentRack.paramConflictKey(c.id, target))
                }
            }
        }
        for pattern in patterns {
            for t in pattern.tracks where t.lane.kind == .cc {
                guard let ref = t.lane.ccParameter, let ch = t.instrumentID,
                      let target = rack.resolveParameter(ref, in: ch) else { continue }
                out.insert(InstrumentRack.paramConflictKey(ch, target))
            }
        }
        return out
    }

    /// Kanal und Nummer aller Pattern-CC-Spuren, die echte MIDI-CC an ein Instrument senden (alle Patterns, auch stumme
    /// und im Song unbenutzte): eine MIDI-CC-Kurve auf derselben Nummer wirkt nicht (Plan B3, Entscheid Stephan 16.12.2026:
    /// das Pattern gewinnt, Hinweis beim Bearbeiten).
    func ccAutomationBlocked() -> Set<String> {
        var out = Set<String>()
        for pattern in patterns {
            for t in pattern.tracks where t.lane.kind == .cc && t.lane.ccParameter == nil {
                guard let ch = t.instrumentID else { continue }
                out.insert(InstrumentRack.ccConflictKey(ch, t.lane.ccNumber))
            }
        }
        return out
    }

    /// Blockiert eine wirksame Hüllkurve auf einem einzurechnenden Plug-in den Freeze (R26-10)? Dieselbe Auflösung wie
    /// die Wiedergabe (frisch veröffentlicht): Konflikt, Grenze, überbrückte Effekte und nicht auflösbare Ziele
    /// blockieren nicht; „nur Instrument“ nur Kurven auf dem Instrument. Auch im Stillstand (sie wirkte im nächsten Lauf).
    func parameterAutomationBlocksFreeze(_ id: UUID, sourceOnly: Bool) -> Bool {
        guard rack.channel(id)?.automation.contains(where: { !$0.target.isMixer }) == true else { return false }
        publishSnapshot()
        // MIDI-CC-Kurven gehen immer an das Instrument (B3): wirksam blockieren sie jedes Einfrieren.
        if rack.activeCCChannels.contains(id) { return true }
        for lane in rack.channel(id)?.automation ?? [] where rack.paramAutomationStates[id]?[lane.target.key] == .pending {
            if case .parameter(let ref) = lane.target, !sourceOnly || ref.effectInstance == nil { return true }
        }
        return (rack.activeParamQueues[id] ?? []).contains { !sourceOnly || $0 < 0 }
    }
}
