import Atomics
import Foundation

// MARK: - Looper-Pedal (v1.20.458, Stephan 19.12.2026)
//
// „1. Tap → Rec, 2. Tap → Play, 3. Tap → Overdub, 4. Tap wieder Play, Doppel-Tap → Stop/Pause, Halten → Löschen.“
//
// Der Keyboard-Empfangsthread meldet Tritt/Loslassen des Pedals mit Eingangszeit (`LooperEventRing`); Main erkennt die
// Gesten. Ein Tippen wirkt sofort (kein Warten auf ein mögliches zweites, sonst schlösse jede Schleife zu spät); kommt
// binnen `doubleTap` ein zweites, wird das erste zurückgenommen, soweit möglich, und der Transport hält an (wie Boss
// RC). Halten ab `holdTime` löscht die Schleife (Undo). Bei Projekttempo quantisiert der Eingang
// die erste Aufnahme auf Schläge bzw. die vorgegebene Länge. Overdub folgt den Trittzeiten.

/// Gestenzustand je Loop-Kanal (Main).
struct LooperGesture {
    /// Zeit (Host) und Wirkung des letzten Tippens, für das Doppeltippen.
    var lastTap: (time: UInt64, action: LooperTapAction)?
    var hold: DispatchWorkItem?
    /// Eingangszeit des gehaltenen Tritts (Codex 170-5: Halten nach Eingangszeit, nicht nach Main).
    var pressTime: UInt64 = 0
    /// Im Stillstand mit gefüllter Schleife wirkt das Tippen erst beim Loslassen (Codex 170-4: Halten zum Löschen
    /// startet nicht erst die Wiedergabe).
    var tapOnRelease = false
    /// Freie erste Aufnahme läuft seit dieser Eingangszeit (Looper Schritt 2), mit Bruchzähler und Eingangsfassung
    /// beim Start (Codex 171-1/2).
    var freeStart: UInt64?
    var freeBreaks = 0
    var freeGen = 0
    /// Tempo vor der freien Aufnahme (Doppeltippen nach dem Schließen verwirft Schleife und Tempo, Codex 171-4).
    var freeBPMBefore: Double?
    /// Zuweisung beim Tritt (Codex 171-3): ändert sie sich, verfällt die Geste.
    var pedal: LooperPedal?
}

/// Was ein Tippen getan hat (für die Rücknahme beim Doppeltippen).
enum LooperTapAction: Equatable {
    case none
    case startedPlayback
    case startedRecording
    case armedOverdub
    case endedRecording
    case startedFree
    case closedFree
}

extension SequencerEngine {
    static let looperDoubleTap: Double = 0.4
    static let looperHoldTime: Double = 1.5

    /// Einmal beim Aufbau: Tritte vom Empfangsthread lesen.
    func installLooperPedals() {
        rack.loops.refreshPedal = { [weak self] in
            guard let self, self.controllers.projectPedal != nil else { return }
            self.refreshLooperFreeCapture(startPolling: false)
        }
        liveKeys.controls.looperEvents.onEvents = { [weak self] in
            guard let self else { return }
            let ring = self.liveKeys.controls.looperEvents
            let drops = ring.dropped.load(ordering: .acquiring)
            if drops != self.controllers.droppedPedalEdges {
                self.controllers.droppedPedalEdges = drops
                self.resetPedalInputs()
                self.showTransportHint(self.strings.pedalOverflow)
            }
            ring.drainStamped { slot, down, time, input in
                guard let route = self.controllers.looperSlots[slot], route.input == input else { return }
                self.looperPedal(route.channel, down: down, at: time)
            }
        }
    }

    /// Tritt oder Loslassen des Looper-Pedals der Loop-Spur `channel` (Main). `time`: Eingangszeit (Host).
    func looperPedal(_ channel: UUID, down: Bool, at time: UInt64) {
        rack.diagnostics.event("looperPedal", ["channel": rack.channel(channel)?.name ?? "?", "down": down])
        var g = controllers.looperGesture[channel] ?? LooperGesture()
        defer { controllers.looperGesture[channel] = g; refreshLooperFreeCapture() }
        guard down else {
            guard let w = g.hold else { return }
            w.cancel(); g.hold = nil
            // Lange gehalten, aber Main war beschäftigt: die Eingangszeiten entscheiden.
            if time > g.pressTime, Self.seconds(time - g.pressTime) >= Self.looperHoldTime {
                g.tapOnRelease = false
                g.lastTap = nil
                if g.freeStart != nil { g.freeStart = nil; return }
                if let b = g.freeBPMBefore { g.freeBPMBefore = nil; discardFreeTake(channel, bpm: b); return }
                controllers.looperGesture[channel] = g
                looperHold(channel)
                g = controllers.looperGesture[channel] ?? g
                return
            }
            if g.tapOnRelease {
                g.tapOnRelease = false
                let action = looperTap(channel, at: time)
                if let last = g.lastTap { g.lastTap = (last.time, action) }
            }
            return
        }
        // Ohne Spur im laufenden Pattern wirkt das Pedal gar nicht (Codex 170-3).
        guard controllers.projectPedal != nil, controllers.pedalTarget == channel, looperTrack(channel) != nil else {
            showTransportHint(strings.looperNoTrack); return
        }
        if let last = g.lastTap, time > last.time, Self.seconds(time - last.time) < Self.looperDoubleTap {
            g.lastTap = nil
            g.hold?.cancel(); g.hold = nil; g.tapOnRelease = false
            if g.freeStart != nil {          // freie Aufnahme verwerfen
                g.freeStart = nil
                showTransportHint(strings.looperFreeCancelled, beep: false)
                return
            }
            if last.action == .closedFree {  // gerade geschlossen: Schleife und Tempo verwerfen
                discardFreeTake(channel, bpm: g.freeBPMBefore)
                g.freeBPMBefore = nil
                return
            }
            looperDoubleTap(channel, revert: last.action)
            return
        }
        // Freie erste Aufnahme: zweites Tippen schließt die Schleife (Looper Schritt 2).
        if let start = g.freeStart {
            g.freeStart = nil
            g.hold?.cancel(); g.hold = nil
            g.freeBPMBefore = projectBPM
            g.lastTap = (time, .closedFree)
            g.pressTime = time
            g.pedal = controllers.projectPedal
            controllers.looperGesture[channel] = g
            finishFreeTake(channel, from: start, to: time, breaks: g.freeBreaks, gen: g.freeGen)
            g = controllers.looperGesture[channel] ?? g
            // Halten nach dem Schließen verwirft die Schleife wie ein Doppeltippen (Codex 171-4).
            let bpmBefore = g.freeBPMBefore
            let w = DispatchWorkItem { [weak self] in
                guard let self, self.controllers.looperGesture[channel]?.hold != nil else { return }
                self.controllers.looperGesture[channel]?.hold = nil
                self.controllers.looperGesture[channel]?.lastTap = nil
                self.discardFreeTake(channel, bpm: bpmBefore)
            }
            g.hold = w
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.looperHoldTime, execute: w)
            return
        }
        if !transportState.isPlaying, freeTakeReady(channel) {
            // Eingang dieser Spur in den Ring (Codex 171-1); gilt ab dem nächsten Block.
            if let s = rack.channel(channel)?.audioLoop {
                rack.loops.freeCapture.setEnabled(true, channel: s.inputChannel, stereo: s.stereo)
            }
            g.freeGen = rack.loops.freeCapture.configGeneration
            g.freeBreaks = rack.loops.freeCapture.breaks
            g.pedal = controllers.projectPedal
            g.freeStart = time
            g.lastTap = (time, .startedFree)
            g.pressTime = time
            g.tapOnRelease = false
            showTransportHint(strings.looperFreeRecording, beep: false)
            let w = DispatchWorkItem { [weak self] in
                guard let self, self.controllers.looperGesture[channel]?.hold != nil else { return }
                self.controllers.looperGesture[channel]?.hold = nil
                self.controllers.looperGesture[channel]?.freeStart = nil
                self.refreshPedalMode()
                self.showTransportHint(self.strings.looperFreeCancelled, beep: false)
            }
            g.hold?.cancel(); g.hold = w
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.looperHoldTime, execute: w)
            return
        }
        g.pressTime = time
        g.pedal = controllers.projectPedal
        g.freeBPMBefore = nil
        let stoppedWithMaterial = !transportState.isPlaying && rack.loopCore(for: channel)?.hasMaterial == true
        g.tapOnRelease = stoppedWithMaterial
        g.lastTap = (time, stoppedWithMaterial ? .none : looperTap(channel, at: time))
        g.hold?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.controllers.looperGesture[channel]?.hold != nil else { return }
            self.controllers.looperGesture[channel]?.hold = nil
            self.controllers.looperGesture[channel]?.tapOnRelease = false
            self.looperHold(channel)
        }
        g.hold = w
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.looperHoldTime, execute: w)
    }

    static func seconds(_ ticks: UInt64) -> Double { Double(HostTime.machToNanos(ticks)) / 1e9 }

    /// Pedal entfernt oder Struktur geändert: laufende Gesten verwerfen (Codex 170-2).
    func looperPedalsDidChange() {
        for (ch, g) in controllers.looperGesture
        where controllers.pedalTarget != ch || looperTrack(ch) == nil || controllers.projectPedal != g.pedal {
            g.hold?.cancel()
            controllers.looperGesture[ch] = nil
        }
    }

    /// Loop-Spur des Kanals im laufenden Pattern.
    func looperTrack(_ channel: UUID) -> TrackData? {
        currentPattern.tracks.first { $0.isAudioLoop && $0.instrumentID == channel }
    }

    private func looperRecording(_ channel: UUID) -> Bool {
        guard let core = rack.loopCore(for: channel) else { return false }
        return core.isRecordRequested || core.state == .recording
    }

    /// Ein Tippen: Stillstand → abspielen (leer: aufnehmen), Wiedergabe → Overdub, Aufnahme → beenden.
    @discardableResult
    func looperTap(_ channel: UUID, at time: UInt64 = 0) -> LooperTapAction {
        guard let core = rack.loopCore(for: channel) else { return .none }
        guard let track = looperTrack(channel) else { showTransportHint(strings.looperNoTrack); return .none }
        if !transportState.isPlaying {
            let empty = !core.hasMaterial
            play()
            guard transportState.isPlaying else { return .none }
            if empty, !looperRecording(channel) { toggleAudioLoopRecording(track, punchIn: time); return .startedRecording }
            return .startedPlayback
        }
        // Overdub auf den Tritt (Schritt 3): Beginn und Ende zur Eingangszeit des Pedals, nicht am Takt.
        if looperRecording(channel) {
            if core.punchIn != 0, time != 0 { core.punchOut(at: time) } else { toggleAudioLoopRecording(track) }
            return .endedRecording
        }
        toggleAudioLoopRecording(track, punchIn: time)
        return looperRecording(channel) ? .armedOverdub : .none
    }

    /// Doppeltippen: erstes Tippen zurücknehmen, soweit möglich, und anhalten.
    func looperDoubleTap(_ channel: UUID, revert: LooperTapAction) {
        if looperRecording(channel), let track = looperTrack(channel),
           revert == .armedOverdub || revert == .startedRecording || revert == .none || revert == .startedPlayback {
            if let core = rack.loopCore(for: channel), core.punchIn != 0 { core.punchOut(at: mach_absolute_time()) }
            toggleAudioLoopRecording(track)
            // Gerade begonnenes Overdub zurücknehmen (Codex 172-2): Doppeltippen ist Stopp, kein Material.
            if revert == .armedOverdub, let core = rack.loopCore(for: channel) {
                revertOverdubWhenQuiet(channel, serial: core.takeSerial, attempts: 60)
            }
        }
        if transportState.isPlaying { stop() }
    }

    /// Halten: Aufnahme beenden, anhalten, Schleife löschen (Undo), sobald der Kern ruht.
    func looperHold(_ channel: UUID) {
        controllers.looperGesture[channel]?.lastTap = nil
        guard controllers.projectPedal != nil, controllers.pedalTarget == channel, looperTrack(channel) != nil else { return }
        if looperRecording(channel), let track = looperTrack(channel) { toggleAudioLoopRecording(track) }
        if transportState.isPlaying { stop() }
        clearLoopWhenQuiet(channel, attempts: 60)
    }

    func clearLoopWhenQuiet(_ channel: UUID, attempts: Int) {
        guard let core = rack.loopCore(for: channel) else { return }
        if core.isQuiescent {
            if core.hasMaterial {
                clearAudioLoopUndoable(channel, actionName: strings.looperCleared)
                showTransportHint(strings.looperCleared, beep: false)
                refreshLooperFreeCapture()
            }
            return
        }
        guard attempts > 0 else { return }
        let epoch = core.occupancyEpoch, document = documentEpoch
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self, weak core] in
            guard let self, let core, self.documentEpoch == document, self.rack.loopCore(for: channel) === core,
                  core.occupancyEpoch == epoch else { return }
            self.clearLoopWhenQuiet(channel, attempts: attempts - 1)
        }
    }

    // MARK: Freie erste Aufnahme (Looper Schritt 2)

    /// Rote Taste im Loop-Kopf und Taste R (v1.20.480): auf der ersten, leeren Loop-Spur im Stillstand dieselbe freie
    /// Aufnahme wie mit dem Pedal (erster Druck beginnt, zweiter schließt die Schleife); sonst Aufnahme im Projekttempo.
    func loopRecordKey(_ td: TrackData) {
        guard let ch = td.instrumentID else { toggleAudioLoopRecording(td); return }
        var g = controllers.looperGesture[ch] ?? LooperGesture()
        if let start = g.freeStart {
            g.freeStart = nil
            g.freeBPMBefore = projectBPM
            controllers.looperGesture[ch] = g
            finishFreeTake(ch, from: start, to: mach_absolute_time(), breaks: g.freeBreaks, gen: g.freeGen)
            refreshLooperFreeCapture()
            return
        }
        guard !transportState.isPlaying, freeKeyCandidate(ch), let s = rack.channel(ch)?.audioLoop else {
            toggleAudioLoopRecording(td); return
        }
        selectLoopTarget(ch)
        lastAudioLoopTrack = td.id
        // Eingang an, ein kurzer Vorlauf füllt den Ring; dann beginnt die Schleife.
        freeKeyWarmup = ch
        rack.loops.freeCapture.setEnabled(true, channel: s.inputChannel, stereo: s.stereo)
        refreshLooperFreeCapture()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self else { return }
            self.freeKeyWarmup = nil
            guard self.freeTakeReady(ch) else {
                self.refreshLooperFreeCapture()
                self.toggleAudioLoopRecording(td); return
            }
            var g = self.controllers.looperGesture[ch] ?? LooperGesture()
            g.freeGen = self.rack.loops.freeCapture.configGeneration
            g.freeBreaks = self.rack.loops.freeCapture.breaks
            g.freeStart = mach_absolute_time()
            self.controllers.looperGesture[ch] = g
            self.refreshLooperFreeCapture()
            self.showTransportHint(self.strings.looperFreeKey, beep: false)
        }
    }

    /// Wie `freeTakeReady`, ohne laufenden Eingang vorauszusetzen (den schaltet die Taste selbst ein).
    private func freeKeyCandidate(_ channel: UUID) -> Bool {
        guard rack.channel(channel)?.audioLoop?.meter == nil, let core = rack.loopCore(for: channel),
              core.isQuiescent, !core.hasMaterial, (rack.loopSampleRate ?? 0) > 0 else { return false }
        return !rack.loopChannels.contains { $0.id != channel && rack.loopCore(for: $0.id)?.hasMaterial == true }
    }

    /// Darf das nächste Tippen frei aufnehmen? Stillstand, Spur leer, keine andere Loop-Spur mit Material (sonst gibt es
    /// ein Tempo, dem die Schleife folgt), Eingang läuft mit der Rate der Ausgabe und schreibt in den Ring.
    func freeTakeReady(_ channel: UUID) -> Bool {
        guard rack.channel(channel)?.audioLoop?.meter == nil, let core = rack.loopCore(for: channel),
              core.isQuiescent, !core.hasMaterial else { return false }
        guard !rack.loopChannels.contains(where: { $0.id != channel && rack.loopCore(for: $0.id)?.hasMaterial == true })
        else { return false }
        let cap = rack.loops.freeCapture
        guard cap.isEnabled, let now = cap.frame(at: mach_absolute_time()), now.sampleRate > 0,
              now.sampleRate == rack.loopSampleRate else { return false }
        return true
    }

    /// Eingang für die freie Aufnahme offen halten, solange ein Pedal auf eine leere Spur wartet oder eine freie
    /// Aufnahme über die Taste läuft bzw. anläuft (Main).
    func refreshLooperFreeCapture(startPolling: Bool = true) {
        let keyFree = freeKeyWarmup ?? controllers.looperGesture.first { $0.value.freeStart != nil }?.key
        let waiting = keyFree.flatMap { rack.channel($0) } ?? controllers.pedalTarget.flatMap { id -> InstrumentChannelData? in
            guard controllers.projectPedal != nil, !controllers.looperSlots.isEmpty, looperTrack(id) != nil,
                  rack.loopCore(for: id)?.hasMaterial == false else { return nil }
            return rack.channel(id)
        }
        let loops = rack.loops
        if let c = waiting, let s = c.audioLoop {
            loops.freeCapture.setEnabled(true, channel: s.inputChannel, stereo: s.stereo)
            let needsTimer = startPolling && !loops.freeCaptureNeeded
            loops.freeCaptureNeeded = true
            if needsTimer { loops.kickDisplays() }
        } else {
            loops.freeCapture.setEnabled(false, channel: 0, stereo: false)
            loops.freeCaptureNeeded = false
        }
        refreshPedalMode()
    }

    /// Main prüft dieselben Voraussetzungen wie beim Tritt. Nur Änderungen erreichen die Kopfzeilen.
    func refreshPedalMode() {
        let mode = nextPedalMode()
        if controllers.pedalMode != mode { controllers.pedalMode = mode }
        let free = controllers.looperGesture.first { $0.value.freeStart != nil }?.key
        if controllers.freeRecording?.channel != free {
            controllers.freeRecording = free.map { ControllerHub.FreeRecording(channel: $0, since: Date()) }
        }
    }

    func nextPedalMode() -> ControllerHub.PedalMode {
        guard let id = controllers.pedalTarget, !controllers.looperSlots.isEmpty,
              looperTrack(id) != nil, let core = rack.loopCore(for: id),
              let settings = rack.channel(id)?.audioLoop else { return .unavailable }
        if controllers.looperGesture[id]?.freeStart != nil { return .closing }
        if !transportState.isPlaying {
            if core.hasMaterial { return .play }
            if freeTakeReady(id) { return .free }
        }
        if looperRecording(id) { return .ending }
        if let meter = settings.meter { return .meter(meter.label) }
        return .tempo(Int(projectBPM.rounded()), settings.bars)
    }

    /// Wahl der Taktzahl: Potenz von 2, sodass das Tempo in 70 … 140 BPM liegt (eine Oktave, daher eindeutig).
    /// Takte, Tempo und Wiederholungen der Phrase (v1.20.469): Takte als Zweierpotenz, Tempo 70–140. Ist die Phrase
    /// kürzer als ein Takt bei 140 BPM, füllt sie den Takt 2- oder 4-mal hintereinander (statt 175 BPM bei 1,4 s).
    static func freeTakeBars(seconds d: Double, quartersPerBar q: Double) -> (bars: Int, bpm: Double, repeats: Int) {
        var best = (bars: 1, bpm: 60 * q / d, repeats: 1)
        for r in [1, 2, 4] {
            for n in (r == 1 ? [1, 2, 4, 8, 16] : [1]) {
                let bpm = 60 * q * Double(n) / (d * Double(r))
                if (70...140).contains(bpm) { return (n, bpm, r) }
                if abs(log(bpm / 100)) < abs(log(best.bpm / 100)) { best = (n, bpm, r) }
            }
        }
        return best
    }

    /// Zweites Tippen: Strecke zwischen beiden Tritten aus dem Ring schneiden, Tempo daraus setzen, Schleife einsetzen
    /// (ein Undo-Schritt) und sofort abspielen.
    func finishFreeTake(_ channel: UUID, from t1: UInt64, to t2: UInt64, breaks: Int? = nil, gen: Int? = nil,
                        attempts: Int = 40) {
        guard channel == controllers.pedalTarget, controllers.projectPedal != nil,
              looperTrack(channel) != nil else { return }
        let cap = rack.loops.freeCapture
        let lat = HostTime.nanosToMachTime(UInt64(Double(rack.loops.inputEngine.latencyFrames)
            / max(1, rack.loops.inputEngine.sampleRate) * 1e9))
        let breaks = breaks ?? cap.breaks
        let gen = gen ?? cap.configGeneration
        guard cap.isEnabled, cap.configGeneration == gen, cap.breaks == breaks, t2 > t1, let a = cap.frame(at: t1 &+ lat), let b = cap.frame(at: t2 &+ lat), a.sampleRate > 0,
              let sr = rack.loopSampleRate, sr == a.sampleRate else {
            showTransportHint(strings.looperFreeFailed); return
        }
        let d = Self.seconds(t2 - t1)
        let (bars, _, reps) = Self.freeTakeBars(seconds: d, quartersPerBar: timeSignature.quartersPerBar)
        // Erst ab dem Frame, ab dem der Eingang dieser Spur im Ring steht.
        func retry() {
            let document = documentEpoch
            guard let route = controllers.looperSlots.first, route.value.channel == channel else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in
                guard let self, self.documentEpoch == document,
                      self.controllers.looperSlots[route.key]?.input == route.value.input else { return }
                self.finishFreeTake(channel, from: t1, to: t2, breaks: breaks, gen: gen, attempts: attempts - 1)
            }
        }
        let applied = cap.frameWhereApplied(gen)
        guard let applied else {
            guard attempts > 0 else { showTransportHint(strings.looperFreeFailed); return }
            retry()
            return
        }
        let start = max(Int(a.frame.rounded()), applied)
        let total = Int(b.frame.rounded()) - start               // Phrase
        let bf = total * reps / bars
        let tempo = 60 * timeSignature.quartersPerBar * sr / Double(max(bf, 1))
        guard bf > 0, d <= AudioLoopSettings.maxSeconds else { showTransportHint(strings.looperFreeFailed); return }
        // Projekttempo reicht von 20 bis 300 BPM (Codex 171-5): kürzere Phrasen nicht übernehmen.
        guard (20...300).contains(tempo) else { showTransportHint(strings.looperFreeTooShort); return }
        // Noch nicht alles geschrieben (Eingangslatenz): kurz warten.
        if cap.written < start + total {
            guard attempts > 0 else { showTransportHint(strings.looperFreeFailed); return }
            retry()
            return
        }
        guard cap.breaks == breaks else { showTransportHint(strings.looperFreeFailed); return }
        let q = timeSignature.quartersPerBar
        let bpm = 60 * q * sr / Double(bf)       // genau: barFrames(bpm) == bf
        guard let core = rack.loopCore(for: channel), core.isQuiescent, !core.hasMaterial,
              AudioLoopStorage.fits(frames: bf * bars),
              let st = AudioLoopStorage(bars: bars, sampleRate: sr, bpm: bpm, barFrames: bf)
        else { showTransportHint(strings.looperFreeFailed); return }
        // Phrase (ganzzahlig auf die Schleife verteilt: Rest der Teilung bleibt außen vor).
        let phrase = st.frames / reps
        let l = UnsafeMutablePointer<Float>.allocate(capacity: phrase)
        let r = UnsafeMutablePointer<Float>.allocate(capacity: phrase)
        defer { l.deallocate(); r.deallocate() }
        guard cap.copy(start: start, count: phrase, left: l, right: r) else {
            showTransportHint(strings.looperFreeFailed); return
        }
        // Kurze Blenden an der Naht gegen Knacken (2 ms); bei Wiederholung liegt dieselbe Naht zwischen den Kopien.
        let fade = min(phrase / 4, Int(sr * 0.002))
        for i in 0..<fade {
            let g = Float(i) / Float(max(1, fade))
            l[i] *= g; r[i] *= g
            l[phrase - 1 - i] *= g; r[phrase - 1 - i] *= g
        }
        for k in 0..<reps {
            st.left.write(from: l, at: k * phrase, count: phrase)
            st.right.write(from: r, at: k * phrase, count: phrase)
        }
        let before = rack.loopMaterial(channel)
        let bpmBefore = projectBPM
        guard rack.exchangeLoop(channel, expected: before, with: st, keepUndo: false) else {
            showTransportHint(strings.looperFreeFailed); return
        }
        setBPM(bpm)
        let bpmAfter = projectBPM
        hasUnsavedChanges = true
        if let um = undoManager {
            registerReversibleUndo(um: um, target: self, actionName: strings.undoLoopTake,
                forward: { e in if e.rack.exchangeLoop(channel, expected: before, with: st, keepUndo: false) { e.setBPM(bpmAfter) } },
                backward: { e in if e.rack.exchangeLoop(channel, expected: st, with: before, keepUndo: false) { e.setBPM(bpmBefore) } })
        }
        refreshLooperFreeCapture()
        play()
        showTransportHint(strings.looperFreeDone(bars, bpm), beep: false)
    }

    /// Gerade geschlossene freie Aufnahme verwerfen: anhalten, Schleife leeren (Undo), Tempo zurück.
    func discardFreeTake(_ channel: UUID, bpm: Double?) {
        if transportState.isPlaying { stop() }
        if let bpm { setBPM(bpm) }
        controllers.looperGesture[channel]?.freeBPMBefore = nil
        clearLoopWhenQuiet(channel, attempts: 60)
        showTransportHint(strings.looperFreeCancelled, beep: false)
    }

    /// Wartet, bis der Kern ruht und das Overdub als Take gebucht ist, und nimmt dessen Durchlauf zurück.
    private func revertOverdubWhenQuiet(_ channel: UUID, serial: Int, attempts: Int) {
        guard let core = rack.loopCore(for: channel) else { return }
        if core.isQuiescent {
            if core.takeSerial != serial, core.passUndoState.available {
                undoAudioLoopPassUndoable(channel, actionName: strings.looperFreeCancelled)
            }
            return
        }
        guard attempts > 0 else { return }
        let epoch = core.occupancyEpoch, document = documentEpoch
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self, weak core] in
            guard let self, let core, self.documentEpoch == document, self.rack.loopCore(for: channel) === core,
                  core.occupancyEpoch == epoch else { return }
            self.revertOverdubWhenQuiet(channel, serial: serial, attempts: attempts - 1)
        }
    }
}
