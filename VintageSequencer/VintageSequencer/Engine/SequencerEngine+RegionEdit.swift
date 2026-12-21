import Foundation

// MARK: - Regionen teilen, verbinden, wiederholen (v1.20.447, Plan kleine DAW Schritt 3)
//
// Wie in Logic: Teilen an der Startposition (⌘T), Verbinden benachbarter Regionen (⌘J), Wiederholen hinter der Auswahl
// (⌘R). Jede Operation ist ein Schreibvorgang über die bestehenden Wege (`setLinearRegionsUndoable` für Audio,
// `ModelWriter.setRegions` für MIDI) und damit genau ein Undo-Schritt. Die Rechnungen sind rein (`RegionOps`) und
// geprüft; die Engine wendet sie gegen den aktuellen Stand an (Kennungen, nie Ansichtskopien).

enum RegionOps {
    // MARK: Audio

    /// Audioregion bei Stückpuls `p` teilen. Links behält Einblendung, rechts Ausblendung; die Schnittstelle liegt auf
    /// einem ganzen Frame, beide Teile schließen lückenlos aneinander. nil, wenn `p` nicht im Inneren liegt.
    static func split(_ r: AudioRegionRef, atPulse p: Double, time: RegionTime) -> (AudioRegionRef, AudioRegionRef)? {
        guard p.isFinite, p > r.start else { return nil }
        // Im absoluten Frameraster der Wiedergabe (Codex 162-4): links spielt [S, C), rechts beginnt genau bei C.
        let rate = r.sampleRate
        let s0 = time.frame(atPulse: r.start, rate: rate), cut = time.frame(atPulse: p, rate: rate)
        guard s0.isFinite, cut.isFinite else { return nil }
        let df = Int(cut - s0)
        guard df > 0, df < r.length else { return nil }
        var left = r, right = r
        left.length = df; left.fadeOut = 0; left.fitFades()
        right.id = UUID()
        right.start = time.pulse(atFrame: cut, rate: rate)
        guard time.frame(atPulse: right.start, rate: rate) == cut else { return nil }
        right.offset = r.offset + df; right.length = r.length - df; right.fadeIn = 0; right.fitFades()
        guard left.isValid, right.isValid else { return nil }
        return (left, right)
    }

    /// Zwei Audioregionen verbinden, wenn sie dieselbe Datei lückenlos fortsetzen (rechte beginnt im Material genau am
    /// Ende der linken und im Stück dort, wo die linke endet). Sonst nil: anderes Material verbindet Logic nur über
    /// ein neues Bounce, das FoF hier nicht anlegt.
    static func join(_ a: AudioRegionRef, _ b: AudioRegionRef, time: RegionTime) -> AudioRegionRef? {
        guard a.file == b.file, a.sampleRate == b.sampleRate, b.offset == a.offset + a.length, a.gain == b.gain else { return nil }
        let end = a.start + time.pulses(Double(a.length), at: a.start, rate: a.sampleRate)
        // Lage auf einen Frame genau (eine Sechzehntel ist bei jedem Tempo viele Frames).
        guard abs(time.frames(b.start - end, at: end, rate: a.sampleRate)) < 1 else { return nil }
        var c = a
        c.length = a.length + b.length; c.fadeOut = b.fadeOut; c.fitFades()
        return c.isValid ? c : nil
    }

    /// Ende einer Audioregion in Stückpulsen.
    static func end(_ r: AudioRegionRef, time: RegionTime) -> Double {
        r.start + time.pulses(Double(r.length), at: r.start, rate: r.sampleRate)
    }

    // MARK: MIDI

    /// MIDI-Region bei Tick `t` (Stück) teilen. Noten ab der Schnittstelle wandern in die rechte Region; eine Note, die
    /// über die Schnittstelle reicht, bleibt links und endet dort wie bisher am Regionsende (wie Logic ohne „Noten
    /// teilen“). nil, wenn `t` nicht im Inneren liegt.
    /// Beide Teile mindestens eine Sechzehntel (der Schreibweg hebt kürzere an und verschöbe so das Ende, Codex 162-2).
    static func split(_ r: MIDIRegion, atTick t: Int) -> (MIDIRegion, MIDIRegion)? {
        let cut = t - r.start
        guard cut >= MIDITime.ticksPerSixteenth, r.length - cut >= MIDITime.ticksPerSixteenth else { return nil }
        var left = r, right = r
        left.length = cut
        left.notes = r.notes.filter { $0.start < cut }
        right.id = UUID()
        right.start = t; right.length = r.length - cut
        right.notes = r.notes.filter { $0.start >= cut }.map { var n = $0; n.start -= cut; return n }
        return (left, right)
    }

    /// Hörbare Noten einer Region, am Regionsende gekürzt.
    private static func audible(_ r: MIDIRegion) -> [MIDINote] {
        r.notes.compactMap { n in
            guard n.start < r.length, n.length > 0 else { return nil }
            var m = n; m.length = min(n.length, r.length - n.start); return m
        }
    }

    /// MIDI-Regionen (nach Lage sortiert) zu einer verbinden: von der ersten Lage bis zum spätesten Ende, nur hörbare
    /// Noten, am Ende ihrer Region gekürzt, wie sie klingen (Lücken bleiben still). Name und Stummschaltung der ersten.
    /// nil bei weniger als zwei Regionen oder zu vielen Noten.
    static func join(_ regions: [MIDIRegion]) -> MIDIRegion? {
        let rs = regions.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
        guard rs.count >= 2, let first = rs.first else { return nil }
        // Gemischte Stummschaltung lässt sich mit einem Schalter nicht abbilden (Codex 162-3).
        guard rs.allSatisfy({ $0.isMuted == first.isMuted }) else { return nil }
        let end = rs.map(\.end).max() ?? first.end
        var notes: [MIDINote] = []
        for r in rs {
            for n in audible(r) { var m = n; m.start += r.start - first.start; notes.append(m) }
        }
        guard notes.count <= MIDITime.maxNotesPerRegion else { return nil }
        var c = first
        c.length = end - first.start
        c.notes = notes.sorted { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
        return c
    }

    /// Kopie mit neuen Kennungen (Region und Noten), um `by` Ticks verschoben.
    static func copy(_ r: MIDIRegion, by: Int) -> MIDIRegion {
        var c = r
        c.id = UUID(); c.start = r.start + by
        c.notes = r.notes.map { var n = $0; n.id = UUID(); return n }
        return c
    }
}

extension SequencerEngine {
    /// Zeitabbildung der Regionen wie in der Ansicht (`LinearLanes`).
    var regionTime: RegionTime {
        RegionTime(bpm: transportState.bpm, map: displayTempoMap(playbackLayout(), song: playSong))
    }

    /// Startposition des Stücks in Pulsen (Ort für „Teilen“), über die Karte des Arrangements.
    var editPositionPulse: Double {
        let bar = songState.startBar
        if let a = arrangementModel, let p = a.pulse(ofBar: bar) { return Double(p) }
        return Double(arrangementLayout().pulse(ofBar: bar))
    }

    // MARK: Audio

    /// Ausgewählte Audioregionen bei `pulse` teilen; liefert die Kennungen der rechten Teile (für die Auswahl).
    @discardableResult
    func splitLinearRegions(_ id: UUID, regions ids: Set<UUID>, atPulse pulse: Double) -> [UUID] {
        guard let old = rack.channel(id)?.audioLinear?.regions else { return [] }
        let time = regionTime
        guard !old.contains(where: { ids.contains($0.id) && $0.takes != nil && $0.start < pulse && pulse < RegionOps.end($0, time: time) })
        else { showTransportHint(strings.takeEditHint); return [] }
        var out: [AudioRegionRef] = [], made: [UUID] = []
        for r in old {
            if ids.contains(r.id), let (a, b) = RegionOps.split(r, atPulse: pulse, time: time) {
                out.append(a); out.append(b); made.append(b.id)
            } else { out.append(r) }
        }
        guard !made.isEmpty else { showTransportHint(strings.regionSplitOutside); return [] }
        guard out.count <= LinearAudioSettings.maxRegions else { showTransportHint(strings.linearRegionLimitTake); return [] }
        setLinearRegionsUndoable(id, out, actionName: strings.undoSplitRegion)
        return made
    }

    /// Ausgewählte Audioregionen verbinden, soweit sie dieselbe Datei lückenlos fortsetzen; liefert die verbundene.
    @discardableResult
    func joinLinearRegions(_ id: UUID, regions ids: Set<UUID>) -> UUID? {
        guard let old = rack.channel(id)?.audioLinear?.regions else { return nil }
        let time = regionTime
        let chosen = old.filter { ids.contains($0.id) }.sorted { $0.start < $1.start }
        guard chosen.count >= 2 else { return nil }
        guard chosen.allSatisfy({ $0.takes == nil }) else { showTransportHint(strings.takeEditHint); return nil }
        var joined = chosen[0]
        for r in chosen.dropFirst() {
            guard let j = RegionOps.join(joined, r, time: time) else { showTransportHint(strings.regionJoinAudioOnlySame); return nil }
            joined = j
        }
        // Die verbundene steht an der Stelle der ersten (Überdeckungsreihenfolge), die übrigen fallen weg.
        var out: [AudioRegionRef] = []
        for r in old where !ids.contains(r.id) || r.id == joined.id { out.append(r.id == joined.id ? joined : r) }
        setLinearRegionsUndoable(id, out, actionName: strings.undoJoinRegions)
        return joined.id
    }

    /// Ausgewählte Audioregionen hinter der Auswahl wiederholen (Logic „Wiederholen“, ⌘R); liefert die Kopien.
    @discardableResult
    func repeatLinearRegions(_ id: UUID, regions ids: Set<UUID>) -> [UUID] {
        guard let old = rack.channel(id)?.audioLinear?.regions else { return [] }
        let time = regionTime
        let chosen = old.filter { ids.contains($0.id) }
        guard let lo = chosen.map(\.start).min(), let hi = chosen.map({ RegionOps.end($0, time: time) }).max() else { return [] }
        let span = hi - lo
        guard old.count + chosen.count <= LinearAudioSettings.maxRegions else {
            showTransportHint(strings.linearRegionLimitTake); return []
        }
        let copies = chosen.map { r -> AudioRegionRef in var c = r; c.id = UUID(); c.start = r.start + span; return c }
        guard copies.allSatisfy(\.isValid) else { return [] }
        setLinearRegionsUndoable(id, old + copies, actionName: strings.undoRepeatRegions)
        return copies.map(\.id)
    }

    // MARK: MIDI

    private func writeMIDIRegions(_ t: TrackData, _ new: [MIDIRegion], actionName: String) {
        ModelWriter().apply(.setRegions(trackID: t.id, old: t.lane.regions, new: new, actionName: actionName),
                            to: t, undoManager: undoManager)
    }

    /// Ausgewählte MIDI-Regionen bei `pulse` teilen; liefert die rechten Teile.
    @discardableResult
    func splitLinearMIDIRegions(_ id: UUID, regions ids: Set<UUID>, atPulse pulse: Double) -> [UUID] {
        guard let t = linearMIDITrack(id) else { return [] }
        guard t.lane.regionsFree(for: self) else { showTransportHint(strings.midiTrackRecording); return [] }
        let tick = Int((pulse * Double(MIDITime.ticksPerPulse)).rounded())
        guard !t.lane.regions.contains(where: { ids.contains($0.id) && $0.takes != nil && $0.start < tick && tick < $0.end })
        else { showTransportHint(strings.takeEditHint); return [] }
        var out: [MIDIRegion] = [], made: [UUID] = []
        for r in t.lane.regions {
            if ids.contains(r.id), let (a, b) = RegionOps.split(r, atTick: tick) {
                out.append(a); out.append(b); made.append(b.id)
            } else { out.append(r) }
        }
        guard !made.isEmpty else {
            // Liegt der Schnitt in einer gewählten Region, scheiterte er an der Mindestlänge (Codex 163).
            let inside = t.lane.regions.contains { ids.contains($0.id) && $0.start < tick && tick < $0.end }
            showTransportHint(inside ? strings.regionSplitTooShort : strings.regionSplitOutside); return []
        }
        guard out.count <= MIDITime.maxRegionsPerLane else { showTransportHint(strings.midiLimitReached); return [] }
        writeMIDIRegions(t, out, actionName: strings.undoSplitRegion)
        return made
    }

    /// Ausgewählte MIDI-Regionen zu einer verbinden (mindestens zwei).
    @discardableResult
    func joinLinearMIDIRegions(_ id: UUID, regions ids: Set<UUID>) -> UUID? {
        guard let t = linearMIDITrack(id) else { return nil }
        guard t.lane.regionsFree(for: self) else { showTransportHint(strings.midiTrackRecording); return nil }
        let chosen = t.lane.regions.filter { ids.contains($0.id) }
        guard chosen.count >= 2 else { return nil }
        guard chosen.allSatisfy({ $0.takes == nil }) else { showTransportHint(strings.takeEditHint); return nil }
        guard chosen.allSatisfy({ $0.isMuted == chosen[0].isMuted }) else { showTransportHint(strings.regionJoinMixedMute); return nil }
        guard let joined = RegionOps.join(chosen) else { showTransportHint(strings.midiLimitReached); return nil }
        var out: [MIDIRegion] = []
        for r in t.lane.regions where !ids.contains(r.id) || r.id == joined.id { out.append(r.id == joined.id ? joined : r) }
        writeMIDIRegions(t, out, actionName: strings.undoJoinRegions)
        return joined.id
    }

    /// Ausgewählte MIDI-Regionen hinter der Auswahl wiederholen; liefert die Kopien.
    @discardableResult
    func repeatLinearMIDIRegions(_ id: UUID, regions ids: Set<UUID>) -> [UUID] {
        guard let t = linearMIDITrack(id) else { return [] }
        guard t.lane.regionsFree(for: self) else { showTransportHint(strings.midiTrackRecording); return [] }
        let chosen = t.lane.regions.filter { ids.contains($0.id) }
        guard let lo = chosen.map(\.start).min(), let hi = chosen.map(\.end).max() else { return [] }
        let span = hi - lo
        guard hi + span <= MIDITime.maxLinearTicks else { showTransportHint(strings.linearMIDIBeyondEnd); return [] }
        guard t.lane.regions.count + chosen.count <= MIDITime.maxRegionsPerLane else {
            showTransportHint(strings.midiLimitReached); return []
        }
        let copies = chosen.map { RegionOps.copy($0, by: span) }
        writeMIDIRegions(t, t.lane.regions + copies, actionName: strings.undoRepeatRegions)
        return copies.map(\.id)
    }

    /// Mehrere MIDI-Regionen in einem Schritt entfernen; `true`, wenn entfernt wurde.
    @discardableResult
    func removeLinearMIDIRegions(_ id: UUID, regions ids: Set<UUID>, actionName: String) -> Bool {
        guard let t = linearMIDITrack(id) else { return false }
        guard t.lane.regionsFree(for: self) else { showTransportHint(strings.midiTrackRecording); return false }
        let new = t.lane.regions.filter { !ids.contains($0.id) }
        guard new.count != t.lane.regions.count else { return false }
        writeMIDIRegions(t, new, actionName: actionName)
        return true
    }

    /// Mehrere Audioregionen in einem Schritt entfernen; `true`, wenn entfernt wurde.
    @discardableResult
    func removeLinearRegions(_ id: UUID, regions ids: Set<UUID>) -> Bool {
        guard let settings = rack.channel(id)?.audioLinear else { return false }
        let new = settings.regions.filter { !ids.contains($0.id) }
        guard new.count != settings.regions.count else { return false }
        setLinearRegionsUndoable(id, new, actionName: strings.undoRemoveRegion)
        return true
    }

    /// Kennungen der Regionen, die auf der Spur `track` (Art `kind`) jetzt existieren; nil ohne die Spur.
    func existingRegionIDs(track: UUID, kind: RegionSelectionState.Kind) -> Set<UUID>? {
        switch kind {
        case .audio: return rack.channel(track)?.audioLinear.map { Set($0.regions.map(\.id)) }
        case .midi: return linearMIDITrack(track).map { Set($0.lane.regions.map(\.id)) }
        }
    }
}
