import Foundation
import Combine
import Atomics

// MARK: - Metronom und Einzähler (v1.20.333)
//
// Einstellungen je Rechner (`MetronomeState`), Klick im Renderweg (`MetronomeCore`, `InstrumentRack.installMetronome`).
// Einzähler: Startet Stephan mit scharfer Spur (lineare Audiospur, Loop-Spur, MIDI-Spur, Performance), legt `play()` den
// ersten Tick um die Länge des Einzählers in die Zukunft (`ClockSource.start(token:firstTickAt:)`); der Klick zählt die
// Zählzeiten davor. Tempo und Taktart des Einzählers: die der Startstelle. Nur mit interner Clock.

/// Metronom und Einzähler, wie in Logic: Taste für das Metronom (nur bei Aufnahme oder immer), Taste für den
/// Einzähler (1 oder 2 Takte, nur vor einer Aufnahme), Lautstärke. Gespeichert in den Einstellungen des Rechners.
final class MetronomeState: ObservableObject {
    @Published var on: Bool { didSet { changed() } }
    @Published var onlyRecording: Bool { didSet { changed() } }
    @Published var countIn: Bool { didSet { changed() } }
    @Published var countInBars: Int { didSet { changed() } }
    @Published var volume: Double { didSet { changed() } }
    var onChange: (() -> Void)?

    private static let keys = (on: "metronomeOn", only: "metronomeOnlyRecording", countIn: "metronomeCountIn",
                               bars: "metronomeCountInBars", volume: "metronomeVolume")

    init(defaults: UserDefaults = .standard) {
        on = defaults.bool(forKey: Self.keys.on)
        onlyRecording = defaults.object(forKey: Self.keys.only) as? Bool ?? true
        countIn = defaults.bool(forKey: Self.keys.countIn)
        let bars = defaults.integer(forKey: Self.keys.bars)
        countInBars = (1...2).contains(bars) ? bars : 1
        let v = defaults.object(forKey: Self.keys.volume) as? Double ?? 0.5
        volume = v.isFinite ? min(1, max(0, v)) : 0.5
    }

    private func changed() {
        let d = UserDefaults.standard
        d.set(on, forKey: Self.keys.on)
        d.set(onlyRecording, forKey: Self.keys.only)
        d.set(countIn, forKey: Self.keys.countIn)
        d.set(countInBars, forKey: Self.keys.bars)
        d.set(volume, forKey: Self.keys.volume)
        onChange?()
    }
}

extension SequencerEngine {

    /// Main, einmal beim Anlegen: Einstellungen an den Klick, Scharfschaltungen beobachten.
    func setupMetronome() {
        metronomeState.onChange = { [weak self] in self?.applyMetronome() }
        rack.linear.rows.$armed.sink { [weak self] _ in DispatchQueue.main.async { self?.refreshMetronomeArm() } }
            .store(in: &metronomeSubs)
        performance.$armed.sink { [weak self] _ in DispatchQueue.main.async { self?.refreshMetronomeArm() } }
            .store(in: &metronomeSubs)
        songState.$song.map(\.isActive).removeDuplicates()                 // Song an/aus ändert, was aufnimmt
            .sink { [weak self] _ in DispatchQueue.main.async { self?.refreshMetronomeArm() } }
            .store(in: &metronomeSubs)
        applyMetronome()
    }

    /// Main: Modus, Lautstärke und Bedarf an Audio an Klick und Rack.
    func applyMetronome() {
        let st = metronomeState
        let mode: MetronomeCore.Mode = !st.on ? .off : st.onlyRecording ? .recording : .always
        rack.metronome.mode.store(mode.rawValue, ordering: .relaxed)
        rack.metronome.volume = Float(st.volume)
        rack.metronomeWanted = st.on || st.countIn
        refreshMetronomeArm()
    }

    /// Ist irgendeine Spur zur Aufnahme scharf (lineare Audiospur, Loop-Spur, MIDI-Spur, Performance)?
    /// Zählt nur, was beim Start auch aufnimmt (Codex R75-10): lineare Spuren nur im Song (sonst fehlt die Lage im
    /// Stück), Performance nur ohne Song. Loop-Spur: der Wunsch, nicht der laufende Abschluss (R75-09: nach dem
    /// Ausschalten endet der Klick sofort, nicht erst mit der Rückmeldung des Eingangs).
    var anyRecordArmed: Bool {
        let songOn = playSong.isActive
        if (!rack.linear.rows.armed.isEmpty && songOn) || (performance.armed && !songOn)
            || _midiRecorder?.armedTrackID != nil { return true }
        return rack.channels.contains { c in
            guard c.audioLoop != nil, let core = rack.loopCore(for: c.id) else { return false }
            return core.isRecordRequested
        }
    }

    /// Main: „nur bei Aufnahme“ folgt den Scharfschaltungen.
    func refreshMetronomeArm() {
        rack.metronome.recording.store(anyRecordArmed, ordering: .relaxed)
    }

    /// Main, vor dem Start (`play`): Einzähler vorbereiten, wenn er an ist, eine Spur scharf ist und der Transport aus
    /// dem Stillstand mit interner Clock startet. Sonst keiner.
    /// Play im Lauf (vom Transport abgewiesen) lässt einen laufenden Einzähler unberührt (Codex R75-08); ein Folgestart
    /// aus dem Abschluss eines Stopps zählt nicht ein.
    func prepareCountIn() {
        refreshMetronomeArm()
        guard transportStoppedWithInternalClock else { return }
        revalidateLoopRecording()                 // Einzähler nur für eine Aufnahme, die auch stattfindet (Codex 144)
        rack.metronome.clearCountIn()
        pendingFirstTick = nil
        guard metronomeState.countIn, anyRecordArmed else { return }
        let plan = countInPlan()
        let tps = rack.hostSync.ticksPerSecond
        let tick = ClockSource.intervalMach(bpm: plan.bpm)
        let beatTicks = tick * 96 / Double(max(1, plan.meter.denominator))
        let beats = plan.meter.numerator * max(1, metronomeState.countInBars)
        // Frühester eigener Start: ein Tick plus Weckmarge und Zusatzvorlauf, dazu Reserve für den Start auf Main.
        let lead = tick + (ClockSource.emitMarginNs + clockExtraLeadNs) * tps / 1e9 + 0.05 * tps
        let first = UInt64(Double(mach_absolute_time()) + lead + Double(beats) * beatTicks)
        rack.metronome.setCountIn(first: first, beatTicks: beatTicks, beats: beats, perBar: plan.meter.numerator)
        pendingFirstTick = first
    }

    /// Tempo und Taktart an der Startstelle: im Song die des Abschnitts am Starttakt (mit Abschnittstempo), sonst
    /// die des laufenden Patterns im Projekttempo.
    func countInPlan() -> (bpm: Double, meter: TimeSignature) {
        var meter = currentPattern.timeSignature, tempo = bpm
        let song = playSong                                     // mit stillem Nachlauf (Z1a)
        if song.isActive {
            let layout = playbackLayout()
            // Wie der Start (`prepareSession`): Starttakt außerhalb des Stücks (Song gekürzt) → Anfang (R75-12).
            var p = layout.pulse(ofBar: songState.startBar)
            if layout.scene(atPulse: p) == nil { p = 0 }
            if let sec = layout.section(at: Double(p)), layout.sections.indices.contains(sec) {
                meter = layout.sections[sec].meter                // Taktart aus der Zeitkarte (L2a)
            }
            if let map = displayTempoMap(layout, song: song) { tempo = map.bpm(atPulse: Double(p)) }
        }
        return (tempo > 0 ? tempo : bpm, meter)
    }
}
