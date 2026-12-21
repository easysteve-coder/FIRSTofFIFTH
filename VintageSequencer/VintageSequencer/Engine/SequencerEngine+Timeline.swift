import Foundation
import Combine

// MARK: - Zeitachse Z1a (v1.20.388, Nachbesserung Codex 109 in v1.20.389)
//
// Die Wiedergabe im Arrangement liest eine abgeleitete Fassung des Songs (`playSong`): reicht der Inhalt der linearen
// Spuren über die Abschnitte hinaus (oder gibt es gar keine Abschnitte), folgt ein stiller Abschnitt bis zum Taktstrich
// nach dem Inhaltsende. Dort klingt kein Pattern; Zeit, lineare Spuren, Automation und Klick laufen weiter. Das
// gespeicherte Modell (`song`) bleibt unverändert und wird nie mit stillen Abschnitten geschrieben.
//
// Plan und Fassung gehören zusammen (Codex 109): das Inhaltsende wird nur bei einer echten Änderung neu berechnet
// (`timelineInputsChanged`, gemerkt in `contentEndCache`); im Stillstand bereitet die Änderung eine EXT-Sitzung neu vor.
// Eine vorbereitete oder laufende Sitzung hält ihr Ende fest (`timelinePinned`, ab `prepareSession` bis `endUI`); im
// Lauf wächst es nur, wenn ein schnelleres Tempo (Eingabe, EXT-Schätzung) die Audioregionen länger in Pulsen macht.

extension SequencerEngine {

    /// Wiedergabefassung des Songs mit stillem Nachlauf (Main).
    var playSong: Song {
        if let bouncePlan { return bouncePlan.song }
        let model = song
        guard model.enabled else { return model }
        // Festgehaltenes Ende nur für eine laufende oder unter EXT vorbereitete Sitzung (Codex 110-4: eine verworfene
        // Vorbereitung gilt nicht weiter).
        let pinned = isPlaying || transportSourceIsExt ? timelinePinned : nil
        let end = pinned ?? cachedContentEnd(model)
        // Eine Fassung je Eingabestand (Codex 117, Main-Last: Leser fragen je Zelle).
        // Marker bestimmen die Fassung nicht (Codex 123-4).
        let key = PlaySongKey(song: model, arrangement: arrangementModel.map { var a = $0; a.markers = []; return a }, contentEnd: end,
                              meters: patterns.map(\.timeSignature), projectMeter: timeSignature,
                              tracks: arrangementModel == nil ? [] : patterns.map { $0.tracks.flatMap { [$0.id, $0.row] } },
                              implicitPattern: arrangementModel.flatMap(implicitLoopPattern) ?? -1)
        if let c = playSongCache, c.key == key { return c.song }
        let out: Song
        var plan: LivePlan?
        if let a = arrangementModel {
            (out, plan) = arrangementPlayback(a, contentEnd: end)
        } else {
            // Zeitkarte ohne Spurauflösung: Länge und Taktart des letzten Abschnitts.
            let time = Timeline(song: model, patterns: patterns)
            out = model.withTail(contentEnd: end, scenesEnd: time.totalPulses, meter: time.meters.last?.meter ?? timeSignature)
        }
        playSongCache = (key, out, plan)
        return out
    }

    /// Wiedergabefassung eines Arrangements (Z2a-2b): Länge bis zum Taktstrich nach dem Inhaltsende (Toleranz wie
    /// `Song.withTail`), Cycle-Art aus dem Modell. Ohne Clips und Inhalt leer (Pattern-Schleife, Entscheid 14.12.).
    /// Kennung des gedachten Clips ohne Pattern-Clips (fest, damit Fassung und Plan stabil bleiben).
    static let implicitClipID = UUID(uuidString: "F0F00000-0000-4000-8000-00000000C11F")!

    /// Pattern des gedachten Clips: nur ohne Pattern-Clips und wenn das aktuelle Pattern eine Loop-Spur hat.
    func implicitLoopPattern(_ a: ArrangementModel) -> Int? {
        guard a.clips.isEmpty, patterns.indices.contains(currentPatternIndex),
              patterns[currentPatternIndex].tracks.contains(where: { $0.isAudioLoop }) else { return nil }
        return currentPatternIndex
    }

    func arrangementPlayback(_ a: ArrangementModel, contentEnd: Double) -> (Song, LivePlan?) {
        // Bis zum Taktstrich nach dem Inhaltsende über die ganze Taktartkarte (Codex 116-5).
        let clipsEnd = a.clipsEndBar
        let tol = clipsEnd > 0 ? Song.tailTolerance : 0
        let bars = contentEnd.isFinite ? max(clipsEnd, a.barCovering(contentEnd - tol)) : clipsEnd
        guard bars > 0 else { var s = Song(); s.enabled = true; return (s, nil) }
        // Noch kein Pattern-Clip (v1.20.480, Stephan): ein Pattern mit Loop-Spur läuft über das ganze Stück neben den
        // linearen Spuren mit (Jammen zur Begleitspur). Reine Step-Patterns nicht: ein lineares Stück bleibt ohne
        // ungefragte Steps (Entscheid 14.12.). Mit dem ersten Clip gilt das Arrangement.
        var a = a
        if let p = implicitLoopPattern(a) {
            a.clips = [ArrangementClip(id: Self.implicitClipID, startBar: 0, bars: bars, pattern: p)]
        }
        let plan = LivePlan(model: a, patterns: patterns, contentBars: bars)
        return (plan.playbackSong(), plan)
    }

    /// Zeitstrahl der Wiedergabe (mit Nachlauf).
    func playbackLayout() -> ArrangementLayout {
        if let bouncePlan { return bouncePlan.layout }
        let ps = playSong
        // Arrangement: aus dem Plan (Codex 118 .399), dieselben Indizes wie die Fassung.
        if arrangementModel != nil, let plan = playSongCache?.plan, ps.isActive { return plan.layout(patterns: patterns) }
        return ArrangementLayout.build(song: ps, patterns: patterns, fallbackPattern: currentPatternIndex)
    }

    /// Takte des offenen Laufs: mit scharfer linearer Aufnahme läuft die Zeit bis Stop.
    static let openRunBars = 9999

    private func cachedContentEnd(_ model: Song) -> Double {
        if let c = contentEndCache { return c }
        let e = sessionContentEnd(model)
        contentEndCache = e
        return e
    }

    /// Ende, bis zu dem eine Sitzung läuft (Pulse des Stücks): der lineare Inhalt; offen (praktisch bis Stop), wenn eine
    /// lineare Spur zur Aufnahme scharf ist (Aufnahme ab leerem Projekt und über das bisherige Ende, Codex 108). Ein ganz
    /// leeres Arrangement bleibt bei der Pattern-Schleife mit Hinweis (Entscheid Stephan 14.12.2026).
    func sessionContentEnd(_ model: Song) -> Double { contentEnd(timelineInputs(), model) }

    /// Zeitbestimmende Eingaben der Zeitachse (Codex 110-3): beim Sitzungsbeginn festgehalten, damit ein Tempowechsel im
    /// Lauf nur diese umrechnet, nie Bearbeitungen oder die Aufnahmebereitschaft danach übernimmt.
    struct TimelineInputs: Equatable {
        var midiEnd = 0.0
        /// Audioregionen: Lage im Stück (Pulse) und Dauer (Sekunden).
        var audio: [AudioSpan] = []
        var recordOpen = false
        struct AudioSpan: Equatable { var start: Double; var seconds: Double }
    }

    func timelineInputs() -> TimelineInputs {
        var t = TimelineInputs()
        for tr in linearMIDI.tracks where tr.lane.isLinear {
            for r in tr.lane.regions { t.midiEnd = max(t.midiEnd, Double(r.end) / Double(MIDITime.ticksPerPulse)) }
        }
        for ch in rack.channels {
            guard case .audioLinear(let st) = ch.source else { continue }
            for r in st.regions where r.sampleRate.isFinite && r.sampleRate >= 1 && r.start.isFinite && r.length > 0 {
                t.audio.append(.init(start: r.start, seconds: Double(r.length) / r.sampleRate))
            }
        }
        t.recordOpen = linearRecordArmed
        return t
    }

    /// Ende aus den Eingaben: Audio über die Tempokarte, ohne Karte im Wiedergabetempo. Unter EXT ist das künftige Tempo
    /// unbekannt (Codex 110-2): Audio wird mit dem höchsten zulässigen Tempo umgerechnet, so endet es nie vor dem letzten
    /// Sample, höchstens mit stillen Takten danach.
    /// `useMap: false` (Wachsen im Lauf ohne Sitzungskarte, Codex 111-3): Audio im Wiedergabetempo, wie die laufende
    /// Sitzung es spielt, nicht nach inzwischen gesetzten Abschnittstempi.
    /// `candidate`: statt des installierten Arrangements (Prüfung eines Befehls vor dem Tausch, Codex 123-2).
    /// `internalTempo`: wie unter INT im Projekttempo samt Karte, ohne EXT-Reserve (dauerhafte Prüfungen, Codex 124).
    func contentEnd(_ t: TimelineInputs, _ model: Song, useMap: Bool = true, candidate: ArrangementModel? = nil,
                    internalTempo: Bool = false) -> Double {
        let external = clockMode == .external && !internalTempo
        let arrangementModel = candidate ?? self.arrangementModel
        var end = t.midiEnd
        if !t.audio.isEmpty {
            // Arrangement (Codex 116-5): die Karte aus allen Tempopunkten des Modells, auch ohne Clips.
            // Geschriebene Karte (Codex 131).
            let arrangementMap = arrangementModel.flatMap { arrangementTempoMap($0, internalTempo: internalTempo) }
            let map = external || !useMap ? nil
                : arrangementModel != nil ? arrangementMap
                : displayTempoMap(ArrangementLayout.build(song: model, patterns: patterns, fallbackPattern: currentPatternIndex),
                                  song: model)
            let tempo = external ? SongScene.bpmRange.upperBound : max(1, internalTempo ? projectBPM : bpm)
            for a in t.audio {
                let e = map.map { $0.pulse(atSeconds: $0.seconds(atPulse: a.start) + a.seconds) }
                    ?? a.start + a.seconds / TempoMap.secondsPerPulse(bpm: tempo)
                if e.isFinite { end = max(end, e) }
            }
        }
        guard t.recordOpen else { return end }
        if let a = arrangementModel {
            // Offener Lauf in Takten der Karte ab dem Takt nach Clip- bzw. Inhaltsende (Codex 117-1).
            let b = max(a.clipsEndBar, a.barCovering(end)) + Self.openRunBars
            return Double(a.pulse(ofBar: b) ?? Int(Int32.max))
        }
        let time = Timeline(song: model, patterns: patterns)
        let ppb = max(1, (time.meters.last?.meter ?? timeSignature).pulsesPerBar)
        return max(end, Double(time.totalPulses)) + Double(Self.openRunBars * ppb)
    }

    /// Eine lineare Spur (Audio oder MIDI) nimmt beim nächsten Start auf.
    var linearRecordArmed: Bool {
        if !rack.linear.rows.armed.isEmpty { return true }
        if let id = _midiRecorder?.armedTrackID, linearMIDITrack(id) != nil { return true }
        return false
    }

    /// Ende des linearen Inhalts in Pulsen des Stücks (exklusiv): letzte Audio-Region (Sekunden über die Tempokarte
    /// zurückgerechnet) und letzte MIDI-Region, stummgeschaltete eingeschlossen. 0 ohne Inhalt. Keine Dateizugriffe.
    func linearContentEnd(_ model: Song) -> Double {
        var t = timelineInputs()
        t.recordOpen = false
        return contentEnd(t, model)
    }

    /// Fingerabdruck der linearen Audioregionen (Lage, Länge, Rate): nur dessen Änderung verwirft das Inhaltsende, nicht
    /// jede Kanaländerung (Fader, Effekte).
    func linearAudioSignature() -> Int {
        var h = Hasher()
        for ch in rack.channels {
            guard case .audioLinear(let st) = ch.source else { continue }
            h.combine(ch.id)
            for r in st.regions { h.combine(r.start); h.combine(r.length); h.combine(r.sampleRate) }
        }
        return h.finalize()
    }

    /// Eingaben der Zeitachse geändert (lineare Regionen, Aufnahmebereitschaft, Song, Tempo): Inhaltsende neu. Im
    /// Stillstand gilt kein festgehaltenes Ende mehr; eine vorbereitete EXT-Sitzung wird mit der neuen Fassung neu
    /// vorbereitet (Codex 109: Plan und Layout zusammen). Im Lauf bleibt das Ende der Sitzung (nur Wachsen beim Tempo).
    func timelineInputsChanged() {
        contentEndCache = nil
        guard !isPlaying else { return }
        timelinePinned = nil
        republishOnTakeOver = true
        armExternalStart()
        DispatchQueue.main.async { [weak self] in self?.refreshFocusModeForTimeline() }   // v1.20.476
    }

    /// Zeitbestimmende Änderung (Regionen, Scharfschalten): im Stillstand unter Besitz des ruhenden Transports samt
    /// EXT-Neuvorbereitung (Codex 111-1) — ein Master-Start übernimmt entweder den alten oder den neuen Stand ganz.
    func timelineEdit(_ body: () -> Void) {
        if isPlaying || ownsQuiescentTransport { body(); contentEndCache = nil; return }
        if !withQuiescentTransport(rearmExternal: true, body) { body() }
        contentEndCache = nil
    }

    /// Beobachtung der Eingaben, die nicht schon selbst neu vorbereiten (Aufbau im `init`). Kanäle synchron nach dem
    /// Schreiben (Codex 110-1): kein Fenster, in dem ein Master-Start den alten Plan ohne Neuvorbereitung übernimmt.
    func observeTimelineInputs() {
        lastLinearAudioSignature = linearAudioSignature()
        rack.onChannelsChanged = { [weak self] in
            guard let self else { return }
            let sig = self.linearAudioSignature()
            guard sig != self.lastLinearAudioSignature else { return }
            self.lastLinearAudioSignature = sig
            self.timelineInputsChanged()
        }
        rack.linear.rows.$armed.dropFirst().removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.timelineInputsChanged() }
        }.store(in: &timelineSubs)
    }
}
