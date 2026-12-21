import AVFoundation
import AudioToolbox
import CoreAudioKit
import AppKit
import Combine
import Atomics
import os

// MARK: - LevelMeter

/// Spitzenpegel links/rechts des zuletzt gemessenen Blocks (0 … 1+), lock-frei zwischen
/// Mess-Tap (Audio-Hilfsthread) und Anzeige (Main). Haltezeit und Abfall rechnet die Anzeige.
final class LevelMeter {
    let bounce = BouncePort()
    private let left  = ManagedAtomic<UInt32>(0)
    private let right = ManagedAtomic<UInt32>(0)
    func store(left l: Float, right r: Float) {
        left.store(l.bitPattern, ordering: .relaxed); right.store(r.bitPattern, ordering: .relaxed)
    }
    func load() -> (left: Float, right: Float) {
        (Float(bitPattern: left.load(ordering: .relaxed)), Float(bitPattern: right.load(ordering: .relaxed)))
    }
    /// Anzeige: holt die höchste Spitze seit der letzten Abholung und setzt zurück, damit
    /// zwischen zwei Bildern kein Block verloren geht.
    func take() -> (left: Float, right: Float) {
        (Float(bitPattern: left.exchange(0, ordering: .relaxed)), Float(bitPattern: right.exchange(0, ordering: .relaxed)))
    }
    func reset() { store(left: 0, right: 0) }

    // Wächter (v1.13.11): Lebenszeichen des Renderwegs und ungültige Samples.
    private let blocks    = ManagedAtomic<Int>(0)
    private let nonFinite = ManagedAtomic<Bool>(false)
    /// Zahl der bisher gemessenen Blöcke — steht sie, rendert die Engine nicht mehr.
    var blockCount: Int { blocks.load(ordering: .relaxed) }
    /// true, wenn seit der letzten Abfrage NaN/∞ im Signal lag (setzt zurück).
    func takeNonFinite() -> Bool { nonFinite.exchange(false, ordering: .relaxed) }
    /// Wie `takeNonFinite`, ohne zurückzusetzen.
    var hasNonFinite: Bool { nonFinite.load(ordering: .relaxed) }

    // Audio-Diagnose (v1.13.14): Rohwerte, unabhängig von der Anzeige abgeholt (die Anzeige
    // nimmt per `take`, die Diagnose per `takeDiagnostics` — keiner verbraucht die Werte des
    // anderen).
    struct Diagnostics {
        /// Höchster endlicher Betrag seit der letzten Abholung (darf weit über 1 liegen).
        var peak: Float
        /// Samples mit Betrag über 1,0 bzw. über 16 (+24 dBFS) und NaN/∞-Samples.
        var over: Int, over16: Int, nonFinite: Int
        /// Gleichanteil (größter Betrag der Kanal-Mittelwerte) und RMS des letzten Blocks.
        var dc: Float, rms: Float
    }
    private let diagPeak      = ManagedAtomic<UInt32>(0)
    private let diagOver      = ManagedAtomic<Int>(0)
    private let diagOver16    = ManagedAtomic<Int>(0)
    private let diagNonFinite = ManagedAtomic<Int>(0)
    private let diagDC        = ManagedAtomic<UInt32>(0)
    private let diagRMS       = ManagedAtomic<UInt32>(0)
    func takeDiagnostics() -> Diagnostics {
        Diagnostics(peak: Float(bitPattern: diagPeak.exchange(0, ordering: .relaxed)),
                    over: diagOver.exchange(0, ordering: .relaxed),
                    over16: diagOver16.exchange(0, ordering: .relaxed),
                    nonFinite: diagNonFinite.exchange(0, ordering: .relaxed),
                    dc: Float(bitPattern: diagDC.load(ordering: .relaxed)),
                    rms: Float(bitPattern: diagRMS.load(ordering: .relaxed)))
    }

    /// Liest einen Tap-Puffer aus (Kanal 0 = links, Kanal 1 = rechts; Mono → beide gleich).
    func feed(_ buffer: AVAudioPCMBuffer) {
        guard let ch = buffer.floatChannelData else { return }
        let n = Int(buffer.frameLength), channels = Int(buffer.format.channelCount)
        var l: Float = 0, r: Float = 0, finitePeak: Float = 0
        var over = 0, over16 = 0, bad = 0
        var dc: Double = 0, sq: Double = 0, counted = 0
        for c in 0..<min(channels, 2) {
            var m: Float = 0, sum: Double = 0
            for i in 0..<n {
                let x = ch[c][i], v = abs(x)
                if v.isFinite {
                    if v > m { m = v }
                    if v > 1 { over += 1; if v > 16 { over16 += 1 } }
                    sum += Double(x); sq += Double(x) * Double(x); counted += 1
                } else { bad += 1 }
            }
            if c == 0 { l = m } else { r = m }
            finitePeak = max(finitePeak, m)
            if n > 0 { dc = max(dc, abs(sum / Double(n))) }
        }
        if channels < 2 { r = l }
        diagDC.store(Float(dc).bitPattern, ordering: .relaxed)
        diagRMS.store(Float(counted > 0 ? (sq / Double(counted)).squareRoot() : 0).bitPattern, ordering: .relaxed)
        if over > 0 { diagOver.wrappingIncrement(by: over, ordering: .relaxed) }
        if over16 > 0 { diagOver16.wrappingIncrement(by: over16, ordering: .relaxed) }
        if finitePeak > Float(bitPattern: diagPeak.load(ordering: .relaxed)) {
            diagPeak.store(finitePeak.bitPattern, ordering: .relaxed)
        }
        if bad > 0 {
            diagNonFinite.wrappingIncrement(by: bad, ordering: .relaxed)
            nonFinite.store(true, ordering: .relaxed); l = 0; r = 0
        }
        blocks.wrappingIncrement(ordering: .relaxed)
        // Einziger Schreiber ist der Tap; die Anzeige nimmt per exchange. Überschneidet sich
        // beides, wird schlimmstenfalls eine alte Spitze ein zweites Mal gezeigt.
        let old = load()
        store(left: max(l, old.left), right: max(r, old.right))
    }
}

// MARK: - ChannelDirectory

/// Namen und IDs der Instrumentenkanäle in Rack-Reihenfolge (Main-Thread). Veröffentlicht
/// nur, wenn sich diese Liste ändert.
final class ChannelDirectory: ObservableObject {
    struct Entry: Identifiable, Equatable {
        let id: UUID
        let name: String
        /// `PluginRef.componentKey` des Instruments, sobald es geladen ist; sonst nil.
        var readyInstrument: String? = nil
        /// Audio-Loop-Kanal (v1.15.0).
        var isAudioLoop = false
        /// Aux-Kanal (v1.19.0): kein Ziel für Spuren.
        var isAux = false
        /// `componentKey` je Effekt der Kette, sobald geladen; sonst nil (v1.17.1: Effekt als
        /// Ziel einer CC-Lane — der Kopf zeigt „?" bis zum Laden).
        var readyEffects: [String?] = []
    }
    @Published private(set) var entries: [Entry] = []

    fileprivate func update(_ channels: [InstrumentChannelData], status: [UUID: InstrumentRack.SlotStatus],
                            effects: [UUID: [InstrumentRack.SlotStatus]]) {
        let new = channels.map { c -> Entry in
            let st = effects[c.id] ?? []
            return Entry(id: c.id, name: c.name,
                         readyInstrument: status[c.id] == .ready ? c.instrument?.componentKey : nil,
                         isAudioLoop: c.audioLoop != nil,
                         isAux: c.source.isAux || c.source.isBus || c.source.isAudioLinear,   // kein Spurziel (Bus v1.20.158, linear v1.20.175)
                         readyEffects: c.effects.indices.map { st.indices.contains($0) && st[$0] == .ready
                                                               ? c.effects[$0].componentKey : nil })
        }
        if new != entries { entries = new }
    }
}

// MARK: - InstrumentRack

/// AU-Host der App (v1.13.0): Instrumentenkanäle mit je einem AU-Instrument, einer
/// geordneten Effektkette, Pegel und Panorama, gemischt auf den Standard-Audioausgang.
///
/// ```
/// Tick-Pfad ──▶ AUEventQueue[slot] ──▶ Render-Observer ──▶ Instrument ─▶ Effekte ─▶ Kanal-Mixer ─▶ Main-Mixer ─▶ Ausgang
/// ```
///
/// **Besitz.** Alles hier gehört dem Main-Thread — mit zwei Ausnahmen:
///   - `queues` ist ein fester, in `init` angelegter Block von `maxChannels` Warteschlangen.
///     Der Tick-Pfad schreibt über den Slot-Index hinein (`TrackSnapshot.route`), ohne das
///     Rack zu berühren. Slots werden nie freigegeben, nur neu vergeben. Jede neue Belegung
///     (Instrument geladen, getauscht, Kanal angelegt/entfernt) beginnt mit
///     `beginOccupancy()`; Ereignisse tragen die Belegung, für die sie geplant wurden
///     (`TrackSnapshot.routeEpoch`), und erreichen eine spätere Belegung nie (v1.13.13).
///   - Der Render-Observer eines Instruments läuft auf dessen Audio-Thread und fasst
///     ausschließlich seine Warteschlange und den MIDI-Schedule-Block des AUs an.
///
/// **Audio-Engine.** Wird erst angelegt, wenn der erste Kanal entsteht, und läuft nur,
/// solange mindestens ein Instrument geladen ist. Ohne Kanäle öffnet die App kein
/// Audiogerät (reiner MIDI-Betrieb wie bisher).
///
/// **Plug-ins** werden ausschließlich außerhalb des App-Prozesses geladen
/// (`.loadOutOfProcess`, seit v1.13.7 ohne Rückfall in den App-Prozess, der in der Sandbox
/// einen Systemdialog auslöst). Was so nicht lädt, gilt als nicht ladbar (`.missing`).
///
/// **Fehlende Plug-ins** behalten Identität, Namen und gespeicherten Zustand; der Kanal
/// bleibt stumm und zeigt den Status `.missing`. Nichts wird stillschweigend ersetzt.
final class InstrumentRack: ObservableObject {

    /// v1.17.3: 64 (vorher 16). Je Kanal fest angelegt: Instrument-Warteschlange (~100 KB),
    /// Loop-Kern, Notenbuch-Port, vier Effekt-Warteschlangen (je ~25 KB).
    static let maxChannels = 64
    static let maxEffectsPerChannel = 4
    /// Sends je Kanal (v1.20.158: 2; v1.20.473: 8 wie in Logic). Der Mixer zeigt nur belegte Plätze und einen leeren.
    static let maxSendsPerChannel = 8
    /// Höchster Sendpegel: 0 dB (`AVAudioMixingDestination.volume` reicht bis 1).
    static let maxSendLevel: Float = 1
    /// Pegel eines neuen Sends (−6 dB).
    static let defaultSendLevel: Float = 0.5
    /// Fader reichen bis +6 dB (wie Planarium). Pegel werden als linearer Gain gespeichert.
    static let maxGainDecibels: Float = 6
    static let maxGain: Float = powf(10, maxGainDecibels / 20)

    /// Fader (0 … maxGain) → Lautstärke der Mischstufe hinter der festen Reserve von +6 dB.
    static func mixerVolume(_ gain: Float) -> Float { max(0, min(1, gain / maxGain)) }

    /// Linearer Gain → dB für die Gain-Stufe (−96 dB = stumm).
    static func decibels(_ gain: Float) -> Float {
        gain > 0 ? max(-96, min(maxGainDecibels, 20 * log10f(gain))) : -96
    }

    enum SlotStatus: Equatable { case empty, loading, ready, missing }

    // MARK: - Beobachtbarer Zustand (Main)

    @Published private(set) var channels: [InstrumentChannelData] = [] {
        didSet {
            directory.update(channels, status: instrumentStatus, effects: effectStatus)
            linear.rows.update(channels)
            // Nur bei Änderung der Aux-Topologie neu auflösen, nicht bei jedem Fader (Codex M4).
            let topology = channels.map { AuxTopology(id: $0.id, instrument: $0.source.isInstrument, input: $0.auxInput) }
            if topology != lastAuxTopology { lastAuxTopology = topology; refreshAux() }
            onChannelsChanged?()
        }
    }
    /// Nach jeder Änderung der Kanalliste, synchron auf Main (Zeitachse, Codex 110-1).
    var onChannelsChanged: (() -> Void)?
    /// Aux-Eingänge (v1.19.0): Soll-Zustand, bestehende Verbindungen, Sperren nach Fehlern.
    let auxRouting = AuxRouting()
    fileprivate struct AuxTopology: Equatable { let id: UUID; let instrument: Bool; let input: AuxInput? }
    fileprivate var lastAuxTopology: [AuxTopology] = []
    /// Elternkanäle nach einem gescheiterten Aux-Anschluss: Abgänge prüfen (`repairAuxParents`).
    fileprivate var auxParentsToRepair: Set<UUID> = []
    /// Ein äußerer Reparaturdurchlauf leert die Menge; innere Aufrufe merken nur vor (Codex M6-02).
    fileprivate var isRepairingAux = false
    /// Kanalliste (ID + Name) für die Ausgangswahl der Spuren. Eigenes Objekt, damit
    /// Spurköpfe nur Anlegen/Löschen/Umbenennen sehen — nicht jede Faderbewegung.
    let directory = ChannelDirectory()
    @Published private(set) var instrumentStatus: [UUID: SlotStatus] = [:] {
        didSet { directory.update(channels, status: instrumentStatus, effects: effectStatus); updateRouteLatencies() }
    }
    @Published private(set) var effectStatus: [UUID: [SlotStatus]] = [:] {
        didSet { directory.update(channels, status: instrumentStatus, effects: effectStatus); updateRouteLatencies() }
    }

    // MARK: - Routenlatenz (v1.15.2, Codex T7)

    /// Deklarierte Latenz je Kanal (Instrument + Effekte + Gates, `AUAudioUnit.latency`) in
    /// Sekunden. AVAudioEngine gleicht Plug-in-Latenzen nicht aus; ohne Ausgleich klänge ein
    /// Kanal mit Lookahead-Effekt um dessen Latenz später als ein trockener.
    private(set) var routeLatency: [UUID: Double] = [:]
    /// Größte Routenlatenz (Sekunden): so weit muss die Clock zusätzlich vorausplanen.
    private(set) var maxRouteLatency: Double = 0
    /// Obergrenze des Ausgleichs (darüber wird nur bis hier ausgeglichen). v1.20.231: 250 ms statt 100 ms — CHIMERA
    /// meldet im Beatbox-Modus 180 ms (Anlauf der Mundgeräusche), dahinter brauchen Effekte Luft; gleich der Grenze des
    /// Zweigausgleichs (`BranchPlan`, 250 ms). Queue, Loop- und Linearvorlauf nehmen jeden Wert; die Clock plant um die
    /// größte Routenlatenz voraus (INT `extraLeadNs`, EXT-Vorlauf).
    static let maxRouteCompensation: Double = 0.25

    /// Liest die deklarierten Latenzen neu, setzt den Ausgleich je Slot und meldet eine
    /// geänderte Höchstlatenz an die Clock (Main; billig, auch aus dem Wächter).
    func updateRouteLatencies() {
        let outer = passLatencies == nil
        if outer { passLatencies = [:] }
        defer { if outer { passLatencies = nil } }
        var lat: [UUID: Double] = [:]
        // Instrumente mit Aux (v1.19.0): Zweigplan statt einfacher Summe.
        let planned = updateBranchPlans(&lat)
        updateBusPlan()
        for (id, l) in live where !planned.contains(id) {
            if l.busInput != nil {
                // Bus: keine Ereignisse; Effektparameter um Restkette plus Busverzögerung früher (Codex R17-05).
                lat[id] = 0
                setEffectAdvances(l, after: appliedBusPlan.busDelaySeconds(id))
                continue
            }
            if l.frozen {
                // Take ist um die Latenz der gerenderten Plug-ins vorgezogen; bleiben die Effekte live
                // (v1.20.156), startet er um deren Latenz früher (Warteschlange des Freeze-Kerns).
                let v = freezeSourceOnly(id) ? min(Self.maxRouteCompensation, chainLatency(l, cleaned: true)) : 0
                lat[id] = v
                let host = UInt64(v * Self.hostTicksPerSecond)
                if freezeCore(l.slot).queue.latencyAdvance != host { freezeCore(l.slot).queue.setLatencyAdvance(host) }
                if v > 0 { setEffectAdvances(l, after: 0) }
                continue
            }
            lat[id] = applySimpleAdvance(id, l)
        }
        routeLatency = lat
        // Ohne Aux und mit eingesetztem Plan ohne Aux-Zweige: Stufe abbauen, dann neu rechnen.
        if dropUnneededParentDelays() { updateRouteLatencies(); return }
        // Send-Stufen ziehen ihre Punkte um den Busweg vor: der Clock-Vorlauf muss ihn abdecken (R24-01).
        var m = max(lat.values.max() ?? 0, applySendAdvances())
        // Im Lauf sinkt der Clock-Vorlauf nicht (R25-03): fällt die maßgebliche Stufe weg, lägen neue Zeitstempel vor
        // bereits verplanten. Der kleinere Wert gilt ab dem Stopp (`transportStopped` rechnet neu).
        if transportRunning { m = max(m, maxRouteLatency) }
        if abs(m - maxRouteLatency) > 0.000_5 {
            maxRouteLatency = m
            onOutputConfigChange?()
        }
    }

    /// Einfacher Weg (ohne Zweigplan, nicht eingefroren): Vorlauf = eigene Kette + Instrument (gekappt) plus
    /// zusätzlicher Vorlauf des eingesetzten Busplans (v1.20.238). Setzt Notenqueue, Loop-/Linearvorlauf und
    /// Effektvorläufe (deren Restweg enthält die trockene Verzögerung). Liefert den Vorlauf (Sekunden).
    @discardableResult
    private func applySimpleAdvance(_ id: UUID, _ l: Live) -> Double {
        let chain = chainLatency(l, cleaned: true)
        let sum = chain + BranchPlan.clean(l.instrument.map(latency(of:)) ?? 0)
        let extra = appliedBusPlan.extraSeconds(id)
        let v = min(Self.maxRouteCompensation, min(Self.maxRouteCompensation, sum) + extra)
        let host = UInt64(v * Self.hostTicksPerSecond)
        if queue(l.slot).latencyAdvance != host { queue(l.slot).setLatencyAdvance(host) }
        // Loop-Quelle: Instrument gibt es nicht, die Kette hinter der Quelle zählt.
        if l.source != nil, loopCore(l.slot).outputAdvanceHost != host { loopCore(l.slot).setOutputAdvance(host) }
        if l.linearNode != nil { linear.setOutputAdvance(slot: l.slot, host: host) }
        setEffectAdvances(l, after: extra)
        // Automationsstufe: hinter ihr liegt nur noch die trockene Busstufe.
        let behind = UInt64(extra * Self.hostTicksPerSecond)
        for k in 0..<2 where automationRing(l.slot, lane: k).advanceHost.load(ordering: .relaxed) != behind {
            automationRing(l.slot, lane: k).advanceHost.store(behind, ordering: .relaxed)
        }
        return v
    }

    /// Vorlauf aller Send-Stufen, jeder Senderart (einfach, Zweigplan, eingefroren; R24-01): hinter der Stufe liegt der
    /// eingesetzte Busweg (Kette plus Busverzögerung, R23-05). Liefert den größten Wert (Sekunden) für den Clock-Vorlauf.
    @discardableResult
    private func applySendAdvances() -> Double {
        var m = 0.0
        for l in live.values {
            for (bus, st) in l.sendStages {
                let h = sendStageBehind(bus)
                let r = automationRing(l.slot, lane: st.lane)
                if r.advanceHost.load(ordering: .relaxed) != h { r.advanceHost.store(h, ordering: .relaxed) }
                m = max(m, Double(h) / Self.hostTicksPerSecond)
            }
        }
        return m
    }

    // MARK: - Automation (v1.20.240)

    /// Snapshot neu veröffentlichen: Hüllkurven haben sich geändert (Engine).
    var onAutomationChange: (() -> Void)?
    /// Ziele, die gleich wegfallen (Send entfernt/umgehängt, Bus oder Kanal gelöscht): die Engine schließt deren
    /// Durchgänge an der aktuellen Lage ab und beendet Griffe, solange das Ziel noch besteht (R23-03).
    /// `commit` false: das Ziel verschwindet samt Kanal, der Durchgang wird verworfen (kein Kurven-Undo für einen
    /// gelöschten Kanal, R24-05).
    /// `at`: Hostzeit des Verlusts (Lage dort), nil = jetzt.
    var onAutomationTargetsEnding: (([(UUID, AutomationTarget)], _ commit: Bool, _ at: UInt64?) -> Void)?
    /// Route einer Send-Stufe verloren (R25-04): Griffe und Übersteuerung sofort beenden, ohne Modelländerung — die
    /// Übernahme des Takes folgt nach dem Umbau.
    var onAutomationGripsLost: (([(UUID, AutomationTarget)]) -> Void)?

    /// Braucht der Kanal die Automationsstufe: eingeschaltete Lautstärke-Hüllkurve mit Punkten.
    /// Die Stufe bleibt, solange die Hüllkurve besteht (auch „Aus“): Ein-/Ausschalten baut nicht um (R18-05).
    /// Auch für ein Gate nach dem Fader (v1.20.323, Codex R74-07): die Stufe trägt dann den Fader, das Gate sitzt dahinter.
    func wantsAutoStage(_ data: InstrumentChannelData) -> Bool {
        AutomationTarget.stageTargets.contains { !(data.automationLane($0)?.points.isEmpty ?? true) }
            || data.audioLoop?.gate.position == .postFader || data.audioLinear?.gate.position == .postFader
    }

    /// Steigt mit jeder Änderung an Hüllkurven (Schnitt im Tick, R18-02).
    private(set) var automationRevision: UInt32 = 0
    /// Revision je Kanal (R19-08): nur die geänderte Kurve ist im Tick ein Schnitt.
    /// Revision je Kanal und Spur der Stufe (R20-07): eine Panoramaänderung schneidet nicht die Lautstärke.
    private var automationRevisions: [AutomationKey: UInt32] = [:]
    /// Engine: Hüllkurve eines Kanals geändert (Sitzungen im alten Modus beenden, R19-02).
    var onAutomationLaneChange: ((UUID) -> Void)?

    /// `data`: Daten der Belegung, die gerade eingebaut wird (beim Laden steht in `channels` noch der alte Stand, R19-06).
    private func attachAutoStage(_ l: Live, data: InstrumentChannelData) {
        let u = AVAudioUnitEffect(audioComponentDescription: AutomationStageUnit.componentDescription)
        guard let unit = u.auAudioUnit as? AutomationStageUnit else { return }
        // Ring an diese Belegung binden (R18-03): Epoche, frischer Renderzustand, Vorlauf und Faktoren vor dem ersten
        // Render.
        for t in AutomationTarget.stageTargets {
            prepareRing(automationRing(l.slot, lane: t.stageLane!), l, data: data,
                        hand: t == .volume ? Self.mixerVolume(data.volume) : data.pan, enabled: data.automationLane(t)?.enabled ?? false)
        }
        unit.ring = automationRing(l.slot, lane: 0)
        unit.panRing = automationRing(l.slot, lane: 1)
        guard graph.attach(u) else { return }
        l.autoStage = u
    }

    /// Ring an die Belegung binden (R18-03): Epoche, frischer Renderzustand, Vorlauf, Handwert vor dem ersten Render.
    private func prepareRing(_ r: AutomationRing, _ l: Live, data: InstrumentChannelData, hand: Float, enabled: Bool) {
        r.epoch.store(queue(l.slot).occupancyEpoch, ordering: .releasing)
        r.reset.wrappingIncrement(ordering: .releasing)
        // Stoppkante bleibt: sie gilt nur für ihre (alte) Sitzung und sortiert deren späte Punkte aus (R20-09).
        r.touching.store(false, ordering: .relaxed)
        r.advanceHost.store(UInt64(appliedBusPlan.extraSeconds(data.id) * Self.hostTicksPerSecond), ordering: .relaxed)
        r.hand.store(hand.bitPattern, ordering: .relaxed)
        r.enabled.store(enabled, ordering: .relaxed)
    }

    // MARK: Send-Stufen (v1.20.247)
    //
    // Je Send mit Hüllkurve eine eigene Automationsstufe im Abzweig (Codex Abstimmung 18: der Send-Pegel gehört in den
    // einzelnen Zweig, damit der trockene Weg und der andere Send unabhängig bleiben): Kanalmixer (Post) bzw.
    // Pre-Fader-Stufe → Send-Stufe → Summierer des Busses. Die Stufe trägt den Pegel (Handwert oder Kurve), der
    // Eingang am Bus steht auf 1. Ein-/Ausbau nur im Stillstand wie die Kanalstufe; im Lauf fällt nur eine Stufe weg,
    // deren Send entfernt wurde.

    final class SendStage {
        let node: AVAudioUnit
        let lane: Int
        init(node: AVAudioUnit, lane: Int) { self.node = node; self.lane = lane }
    }

    /// Vorlauf einer Send-Stufe (Host-Ticks): Restweg ab dem Eingang des Busses bis zur Summe, gekappt (R23-05).
    private func sendStageBehind(_ bus: UUID) -> UInt64 {
        guard let b = live[bus] else { return 0 }
        let v = min(Self.maxRouteCompensation, chainLatency(b, cleaned: true) + appliedBusPlan.busDelaySeconds(bus))
        return UInt64(max(0, v) * Self.hostTicksPerSecond)
    }

    /// Braucht der Send auf `bus` eine Stufe: Send vorhanden, Hüllkurve mit Punkten (auch „Aus“, R18-05).
    func wantsSendStage(_ data: InstrumentChannelData, bus: UUID) -> Bool {
        !data.source.isBus && data.sends.contains { $0.bus == bus }
            && !(data.automationLane(.send(bus: bus))?.points.isEmpty ?? true)
    }
    private func sendStagesDiffer(_ l: Live, _ data: InstrumentChannelData) -> Bool {
        let want = Set(data.sends.map(\.bus).filter { wantsSendStage(data, bus: $0) })
        return want != Set(l.sendStages.keys)
    }

    /// Stufen angleichen. Abgelöste Stufen kommen nach `retiringStages` (R25-02): gelöst erst von `finishSendRewire`,
    /// wenn der neue Fan-out bestätigt nicht mehr auf sie zeigt; bis dahin behalten sie ihre Ringspur.
    private func reconcileSendStages(_ l: Live, data: InstrumentChannelData) {
        for (bus, st) in l.sendStages {
            let keep = data.sends.contains { $0.bus == bus } && (transportRunning || wantsSendStage(data, bus: bus))
            if !keep { l.sendStages[bus] = nil; l.retiringStages.append((bus, st.node, st.lane)) }
        }
        guard !transportRunning else { return }
        for s in data.sends where l.sendStages[s.bus] == nil && wantsSendStage(data, bus: s.bus) {
            // Zurückgehaltene Stufen behalten ihre Ringspur, bis sie gelöst sind (R25-01).
            let used = Set(l.sendStages.values.map(\.lane)).union(l.retiringStages.map(\.lane))
            guard let lane = (2..<Self.automationLaneCount).first(where: { !used.contains($0) }) else { continue }
            let u = AVAudioUnitEffect(audioComponentDescription: AutomationStageUnit.componentDescription)
            guard let unit = u.auAudioUnit as? AutomationStageUnit else { continue }
            let r = automationRing(l.slot, lane: lane)
            // Ringspur kann eben noch einem anderen Bus gehört haben (R23-06): dessen Punkte tragen dieselbe Kanalepoche
            // und dürfen die neue Stufe nicht erreichen. Leeren ist hier sicher — Transport steht (kein Erzeuger), die
            // Spur hat keine rechnende Stufe (abgelöste Stufen hängen nicht mehr am Zweig bzw. der Weg ist angehalten).
            r.drain()
            prepareRing(r, l, data: data, hand: s.level, enabled: data.automationLane(.send(bus: s.bus))?.enabled ?? false)
            r.advanceHost.store(sendStageBehind(s.bus), ordering: .relaxed)
            unit.ring = r
            guard graph.attach(u) else { break }
            l.sendStages[s.bus] = SendStage(node: u, lane: lane)
        }
    }

    /// Ziel eines Sends: der Summierer des Busses oder (mit Hüllkurve) die Send-Stufe, die selbst an ihm hängt.
    private func sendPoint(_ l: Live, bus busID: UUID, input: AVAudioMixerNode, current: [AVAudioConnectionPoint],
                           e: AVAudioEngine) -> (point: AVAudioConnectionPoint, bus: AVAudioNodeBus) {
        if let st = l.sendStages[busID] {
            let out = graph.outputPoints(st.node, bus: 0)
            if out.count == 1, let o = out.first, o.node === input { return (AVAudioConnectionPoint(node: st.node, bus: 0), o.bus) }
            // Über die Fehlergrenze des Graphen (R23-04). Scheitert der Anschluss, fällt der Send auf den direkten Weg mit
            // Handpegel zurück: Stufe weg, Snapshot ohne ihre Spur.
            // Der Knoten wird hier nicht gelöst (R24-02): die Quelle kann noch auf ihn zeigen; `finishSendRewire` löst ihn
            // nach dem neuen Fan-out.
            let bus = input.nextAvailableInputBus
            let detached = out.isEmpty || graph.disconnectOutput(st.node)
            if detached, graph.connect(st.node, to: [AVAudioConnectionPoint(node: input, bus: bus)], format: mixFormat()) == nil {
                return (AVAudioConnectionPoint(node: st.node, bus: 0), bus)
            }
            diagnostics.event("sendStageFault", ["channel": liveID(l).flatMap { channel($0)?.name } ?? "?"])
            l.sendStages[busID] = nil
            l.retiringStages.append((busID, st.node, st.lane))
        }
        let bus = current.first { $0.node === input }?.bus ?? input.nextAvailableInputBus
        return (AVAudioConnectionPoint(node: input, bus: bus), bus)
    }

    /// Stufen ohne wirksame Route ablösen (R24-02/04): gescheiterter Anschluss Stufe → Bus, oder die Quelle speist sie
    /// nicht mehr (Fan-out fiel auf den trockenen Weg zurück, Bus weg). Gelöst wird nur, was keine Quelle mehr speist.
    /// Wie das Entfernen des Sends: Durchgang endet, Griff verwaist, Anzeige und Snapshot ohne die Stufe — gemeldet
    /// nach dem Umbau, damit die Übernahme keinen Graphumbau unterbricht.
    private func finishSendRewire(_ l: Live) {
        guard let id = liveID(l) else { return }
        let sources = [l.mixer, l.preSend].compactMap { $0 }
        // Gespeist? Eine gescheiterte Abfrage liefert [] wie ein leerer Fan-out: dann unbekannt, also als gespeist
        // behandeln und nichts lösen (R25-02).
        func fed(_ n: AVAudioNode) -> Bool {
            let faults = graph.outputQueryFaults
            let hit = sources.contains { graph.outputPoints($0, bus: 0).contains { $0.node === n } }
            return hit || graph.outputQueryFaults != faults
        }
        // Verlust einer wirksamen Route (R24-04, R25-04): Zeitpunkt sofort festhalten, Griffe sofort beenden.
        let lostAt = mach_absolute_time()
        var lost: [UUID] = l.retiringStages.map(\.bus)
        // Stufen, die nicht (mehr) gespeist werden, obwohl der Kanal hängt: ebenfalls ablösen.
        if l.hooked {
            for (bus, st) in l.sendStages where !fed(st.node) {
                l.sendStages[bus] = nil
                l.retiringStages.append((bus, st.node, st.lane))
                lost.append(bus)
            }
        }
        guard !l.retiringStages.isEmpty else { return }
        onAutomationGripsLost?(lost.map { (id, AutomationTarget.send(bus: $0)) })
        // Gelöst wird nur, was bestätigt ungespeist ist und sich trennen ließ; der Rest behält Knoten und Ringspur.
        l.retiringStages.removeAll { item in
            guard !fed(item.node), graph.disconnectOutput(item.node) else { return false }
            graph.detach(item.node)
            return true
        }
        let ended = Array(Set(lost))
        guard !ended.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.onAutomationTargetsEnding?(ended.map { (id, AutomationTarget.send(bus: $0)) }, true, lostAt)
            self.updateFaderDisplayTimer()
            if self.faderDisplayTimer != nil { self.refreshFaderDisplays() }
            self.onAutomationChange?()
        }
    }

    /// Ring eines Ziels im Kanalzug (nil ohne Stufe).
    private func stageRing(_ l: Live, _ t: AutomationTarget) -> AutomationRing? {
        switch t {
        case .volume, .pan: return l.autoStage != nil ? automationRing(l.slot, lane: t.stageLane!) : nil
        case .send(let b): return l.sendStages[b].map { automationRing(l.slot, lane: $0.lane) }
        case .parameter, .midiCC: return nil
        }
    }
    /// Spuren mit eingebauter Stufe.
    private func stagedLanes(_ l: Live) -> [(target: AutomationTarget, lane: Int)] {
        (l.autoStage != nil ? [(AutomationTarget.volume, 0), (.pan, 1)] : [])
            + l.sendStages.map { (AutomationTarget.send(bus: $0.key), $0.value.lane) }
    }
    func _sendStage(_ id: UUID, bus: UUID) -> AutomationStageUnit? {
        live[id]?.sendStages[bus]?.node.auAudioUnit as? AutomationStageUnit
    }
    func _sendStageFeeds(_ id: UUID, bus: UUID) -> Bool {
        guard let l = live[id], let st = l.sendStages[bus], let input = live[bus]?.busInput else { return false }
        let src = channel(id)?.sends.first { $0.bus == bus }?.pre == true ? l.preSend : l.mixer
        guard let src else { return false }
        return graph.outputPoints(src, bus: 0).contains { $0.node === st.node }
            && graph.outputPoints(st.node, bus: 0).contains { $0.node === input }
    }

    /// Stufe einsetzen bzw. entfernen (Hüllkurve kam oder ging): Fader-Verdrahtung bei angehaltenem Renderweg neu.
    private func syncAutoStage(_ l: Live, id: UUID) {
        guard graph.faulted == nil, let e = engineStorage, let data = channel(id) else { return }
        let wanted = wantsAutoStage(data)
        guard wanted != (l.autoStage != nil) else { return }
        let old = l.autoStage
        graph.paused(if: true) {
            guard graph.faulted == nil else { return }             // gescheiterte Pause: nichts umbauen
            removeMeterTap(l)
            defer { installMeterTap(l) }
            if let p = l.preSend { _ = graph.disconnectOutput(p); l.preBusses = [:] }
            e.disconnectNodeOutput(faderFeed(l))
            if let gp = l.gatePost { e.disconnectNodeOutput(gp) }      // sitzt mit der Stufe an anderer Stelle
            if let old {
                guard graph.disconnectOutput(old) else { return }
                l.autoStage = nil
            }
            if wanted { attachAutoStage(l, data: data) }
            wireFader(l)
            applySendLevels(l)
            applyMix(data, to: l)                                   // Faktoren vor dem Wiederanlauf (R18-05)
        }
        if let old, l.autoStage !== old, graph.faulted == nil { graph.detach(old) }
        if let u = l.autoStage { adoptNewNodes([u]) }
        applyMix(data, to: l)
        updateFaderDisplayTimer()
    }

    /// Hüllkurve eines Ziels setzen (nil = entfernen); Undo führt die Engine.
    func setAutomation(_ lane: AutomationLane?, target: AutomationTarget, for id: UUID) {
        mutate(id) { d in
            d.automation.removeAll { $0.target.same(as: target) }
            if let lane, d.automation.count < InstrumentChannelData.maxAutomationLanes { d.automation.append(lane) }
        }
    }

    /// Controller-Zuweisungen eines Kanals (v1.20.453), höchstens `ControllerMapping.maxPerChannel`.
    func setControls(_ list: [ControllerMapping], for id: UUID) {
        mutate(id) { d in d.controls = Array(list.prefix(ControllerMapping.maxPerChannel)) }
    }

    /// Lautstärke-Hüllkurven für den Snapshot: Slot und Punkte (Faktor der Stufe), nur Kanäle mit Stufe.
    func automationSnapshots() -> [AutomationSnapshot] {
        channels.flatMap { c -> [AutomationSnapshot] in
            guard let l = live[c.id] else { return [] }
            return stagedLanes(l).compactMap { t, k in
                guard let lane = c.automationLane(t), lane.enabled, !lane.points.isEmpty else { return nil }
                return AutomationSnapshot(slot: l.slot, lane: k,
                                          epoch: automationRing(l.slot, lane: k).epoch.load(ordering: .relaxed),
                                          revision: automationRevisions[AutomationKey(c.id, t)] ?? 0,
                                          pulses: lane.points.map(\.pulse),
                                          values: lane.points.map { t == .volume ? Self.mixerVolume(Float($0.value)) : Float($0.value) },
                                          hold: lane.points.map { $0.curve == .hold })
            }
        }
    }
    // MARK: Plug-in-Parameter (v1.20.251, Abstimmung 19)

    /// Höchstens so viele gleichzeitig automatisierte Regler je Plug-in (fester Eingang, gemessen erweitern).
    static var maxParamTargets: Int { ParamAutomationInput.targets }

    /// Zustand einer Parameter-Hüllkurve für die Anzeige.
    enum ParamAutomationState: Equatable { case active, unresolved, frozen, conflict, limit, bypassed, pending, offGrid }

    /// Kennung eines aufgelösten Ziels (Kanal, Warteschlange, Adresse) für die Konfliktprüfung mit CC-Spuren.
    static func paramConflictKey(_ id: UUID, _ t: ParameterTarget) -> String { "\(id)-\(t.queue)-\(t.address)" }

    /// Zustand je Parameter-Hüllkurve (Schlüssel `AutomationTarget.key`) nach der letzten Veröffentlichung.
    @Published private(set) var paramAutomationStates: [UUID: [String: ParamAutomationState]] = [:]

    /// Bindung eines Platzes im Automationseingang eines Plug-ins (Main-Spiegel der Befehle, R26-03, R27-06).
    private let parameterHands = ParameterHandState()
    /// Gespeicherter Klang einer AU: bei laufender Parameter-Automation der Handklang, sonst der aktuelle Zustand.
    func storedState(of unit: AVAudioUnit) -> Data? { parameterHands.capture(unit) }
    private struct ParamSlot {
        weak var owner: AVAudioUnit?
        var key: String; var lane: String; var gen: UInt32; var epoch: UInt32; var address: UInt64; var hand: Float?
        var tree: UInt32
    }
    /// Je Plug-in-Warteschlange („r<slot>“ Instrument, „q<n>“ Effekt) die gebundenen Plätze. Plätze bleiben je Ziel,
    /// Kurve, Instanz und Parameterbaum stabil; eine Änderung der Kurvenpunkte ist keine Neubindung.
    private var paramSlots: [String: [Int: ParamSlot]] = [:]
    /// Warteschlangen wirksamer Ziele je Kanal (-1 = Instrument), für Freeze und Weckliste (R26-10, R27-07).
    private(set) var activeParamQueues: [UUID: [Int]] = [:]
    /// Kontinuierliche Ziele können auch bei pulsweiser Zustellung linear ausgewertet werden.
    @Published private(set) var paramInterpolates: [UUID: [String: Bool]] = [:]
    /// Ein Bindungsbefehl fand keinen Platz im Ring: erneut veröffentlichen (R27-05).
    var onParameterTreeChange: (() -> Void)?
    var onParamBindRetry: (() -> Void)?
    private var paramRetryScheduled = false

    /// Wirksame Hüllkurven von Plug-in-Parametern: aufgelöst, lesbar, nicht eingefroren, nicht überbrückt, ohne Konflikt
    /// mit einer CC-Spur (`blocked`, Stephan 2026-12-08) oder einer zweiten Kurve auf demselben Regler (Gewinner bleibt
    /// die gebundene), höchstens `maxParamTargets` je Plug-in. Bindet Plätze über Befehle an die Eingänge, bevor der
    /// Stand veröffentlicht wird: verlorene Ziele enden jetzt mit ihrem Handwert, neue beginnen jetzt (im Stillstand mit
    /// ihrem Handwert). Im Stand steht ein Ziel nur mit bestätigter Bindung (R27-05).
    func paramAutomationSnapshots(blocked: Set<String>) -> [ParamAutomationSnapshot] {
        struct Want { let c: InstrumentChannelData; let lane: AutomationLane; let t: ParameterTarget; let unit: String
                      let key: String; let hand: Float?; let rampable: Bool; let epoch: UInt32; let route: Int
                      let tree: UInt32; let owner: AVAudioUnit; let discrete: Bool }
        var candidates: [Want] = []
        var unitCounts: [String: Int] = [:]
        var states: [UUID: [String: ParamAutomationState]] = [:]
        for c in channels {
            guard let l = live[c.id] else { continue }
            for lane in c.automation {
                guard case .parameter(let ref) = lane.target, lane.enabled, !lane.points.isEmpty else { continue }
                let laneKey = lane.target.key
                func mark(_ st: ParamAutomationState) { states[c.id, default: [:]][laneKey] = st }
                guard c.source.isInstrument, c.auxInput == nil, ref.component != nil,
                      ref.effect == nil || ref.effectInstance != nil,
                      let t = catalog.resolve(ref, in: c.id) else { mark(.unresolved); continue }
                // Eingefroren: die gerenderten Plug-ins sind nicht im Weg (nur Instrument: Effekte bleiben live).
                if t.queue < 0, l.preparingSysEx { mark(.pending); continue }
                if l.frozen, t.queue < 0 || !freezeSourceOnly(c.id) { mark(.frozen); continue }
                if t.queue < 0 ? c.instrument?.bypassed == true : effectBypassed(c, ref: ref) { mark(.bypassed); continue }
                if blocked.contains(Self.paramConflictKey(c.id, t)) { mark(.conflict); continue }
                guard let info = parameterInfo(c.id, ref: ref, queue: t.queue, address: t.address), info.readable, info.independent,
                      let owner = parameterUnit(ref, in: c.id),
                      (t.max - t.min).isFinite else { mark(.unresolved); continue }
                let unit = t.queue >= 0 ? "q\(t.queue)" : "r\(l.slot)"
                guard !lane.points.contains(where: { $0.pulse != $0.pulse.rounded() }) else {
                    mark(.offGrid); continue
                }
                guard unitCounts[unit, default: 0] < Self.maxParamTargets else {
                    mark(.limit); continue
                }
                guard let hand = parameterHands.acquire(owner, address: t.address) else { mark(.unresolved); continue }
                let tree = catalog.treeGenerations[treeKey(c.id, ref: ref, queue: t.queue) ?? c.id] ?? 0
                unitCounts[unit, default: 0] += 1
                candidates.append(Want(c: c, lane: lane, t: t, unit: unit, key: "\(unit)-\(t.address)",
                                       hand: hand, rampable: info.rampable && !info.discrete,
                                       epoch: t.queue >= 0 ? t.epoch : queue(l.slot).occupancyEpoch, route: l.slot, tree: tree, owner: owner, discrete: info.discrete))
            }
        }
        // Zwei Kurven auf demselben Regler: die schon gebundene gewinnt, sonst die erste (R27-06).
        var wants: [Want] = []
        var taken = Set<String>()
        let boundLane: [String: String] = Dictionary(paramSlots.values.flatMap { $0.values.map { ($0.key, $0.lane) } },
                                                     uniquingKeysWith: { a, _ in a })
        let preferred = candidates.filter { boundLane[$0.key] == "\($0.c.id)-\($0.lane.target.key)" }
        for w in preferred + candidates where !taken.contains(w.key) {
            taken.insert(w.key); wants.append(w)
        }
        for w in candidates where !wants.contains(where: { $0.c.id == w.c.id && $0.lane.target == w.lane.target }) {
            states[w.c.id, default: [:]][w.lane.target.key] = .conflict
        }
        // Plätze: bestehende Ziele behalten ihren Platz; weggefallene enden; neue bekommen einen freien.
        let applyNow = !transportRunning
        var assigned: [String: (slot: Int, gen: UInt32)] = [:]
        var limited = Set<String>(), waiting = Set<String>()
        var retry = false
        let units = Set(paramSlots.keys).union(wants.map(\.unit))
        for unit in units {
            guard let q = paramQueue(unit) else { paramSlots[unit] = nil; continue }
            var slots = paramSlots[unit] ?? [:]
            let mine = wants.filter { $0.unit == unit }
            let keys = Set(mine.map(\.key))
            var releaseWaiting = false
            for (s, b) in slots where !keys.contains(b.key) {
                let gen = q.paramAuto.makeGeneration()
                if q.bindAutomation(slot: s, gen: gen, epoch: b.epoch, address: nil, hand: nil, applyNow: false) {
                    if let owner = b.owner {
                        parameterHands.release(owner, address: b.address, input: q.paramAuto, generation: gen)
                    }
                    slots[s] = nil
                } else { retry = true; releaseWaiting = true }
            }
            for w in mine {
                let laneID = "\(w.c.id)-\(w.lane.target.key)"
                let desired = ParamSlot(owner: w.owner, key: w.key, lane: laneID, gen: 0, epoch: w.epoch, address: w.t.address, hand: w.hand,
                                        tree: w.tree)
                let existing = slots.first(where: { $0.value.key == w.key })
                if let (s, b) = existing, b.owner === desired.owner, b.epoch == desired.epoch, b.hand == desired.hand, b.tree == desired.tree,
                   b.lane == desired.lane {
                    assigned[w.key] = (s, b.gen); continue
                }
                guard let s = existing?.key ?? (0..<Self.maxParamTargets).first(where: { slots[$0] == nil }) else {
                    // Platz erst nach einer noch ausstehenden Freigabe frei: verbinden, nicht Grenze (R28-07).
                    if releaseWaiting { waiting.insert(w.key) } else { limited.insert(w.key) }
                    continue
                }
                let gen = q.paramAuto.makeGeneration()
                if q.bindAutomation(slot: s, gen: gen, epoch: w.epoch, address: w.t.address, hand: w.hand, applyNow: applyNow) {
                    var nb = desired; nb.gen = gen; slots[s] = nb; assigned[w.key] = (s, gen)
                } else {
                    // Nicht bestätigt: nicht in den Stand (alte Generation mit neuer Belegung wäre unzustellbar).
                    waiting.insert(w.key); retry = true
                }
            }
            paramSlots[unit] = slots.isEmpty ? nil : slots
        }
        if retry, !paramRetryScheduled {
            paramRetryScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(20)) { [weak self] in
                self?.paramRetryScheduled = false; self?.onParamBindRetry?()
            }
        }
        var out: [ParamAutomationSnapshot] = []
        var active: [UUID: [Int]] = [:]
        var interpolates: [UUID: [String: Bool]] = [:]
        for w in wants {
            let laneKey = w.lane.target.key
            if waiting.contains(w.key) { states[w.c.id, default: [:]][laneKey] = .pending; continue }
            guard !limited.contains(w.key), let a = assigned[w.key] else { states[w.c.id, default: [:]][laneKey] = .limit; continue }
            let revision = automationRevisions[AutomationKey(w.c.id, w.lane.target)] ?? 0
            var snap = ParamAutomationSnapshot(
                curve: AutomationSnapshot(slot: w.route, lane: a.slot, epoch: w.epoch, revision: revision,
                                          pulses: w.lane.points.map(\.pulse), values: w.lane.points.map { Float($0.value) },
                                          hold: w.lane.points.map { $0.curve == .hold || w.discrete }),
                queue: w.t.queue, route: w.route, epoch: w.epoch, target: a.slot, address: w.t.address,
                min: w.t.min, max: w.t.max, rampable: w.rampable, hand: w.hand)
            snap.gen = a.gen; snap.discrete = w.discrete
            out.append(snap)
            active[w.c.id, default: []].append(w.t.queue)
            states[w.c.id, default: [:]][laneKey] = .active
            interpolates[w.c.id, default: [:]][laneKey] = !w.discrete
        }
        activeParamQueues = active
        if interpolates != paramInterpolates { paramInterpolates = interpolates }
        if states != paramAutomationStates { paramAutomationStates = states }
        return out
    }
    // MARK: MIDI-CC-Kurven (Plan B3, v1.20.386)

    enum CCAutomationState: Equatable { case active, noInstrument, bypassed, frozen, conflict, limit }
    /// Zustand je MIDI-CC-Kurve (Schlüssel `AutomationTarget.key`) nach der letzten Veröffentlichung.
    @Published private(set) var ccAutomationStates: [UUID: [String: CCAutomationState]] = [:]
    /// Kanäle mit wirksamer CC-Kurve (Weckliste, Freeze).
    private(set) var activeCCChannels: Set<UUID> = []
    /// Zahl der Kurven über der Grenze (Summe, Codex 107-4); Änderung meldet `onCCLimit`.
    private(set) var ccLimitedCount = 0
    var onCCLimit: ((Int) -> Void)?
    struct CCSlot: Equatable { var index: Int; var bind: UInt32; var route: Int; var epoch: UInt32
                               var pulses: [Int]; var values: [Int16] }
    /// Stabile Plätze je Kanal und Nummer (Codex 105 B3a-4): unveränderte Kurven behalten Platz und Bindung über
    /// fachfremde Veröffentlichungen; jede Änderung bekommt eine neue Bindung.
    private var ccSlots: [String: CCSlot] = [:]
    /// Kurve, aus der die Arrays eines Platzes gebaut wurden (Wiederverwendung ohne Neubau, Codex 107-5).
    private var ccSources: [String: AutomationLane] = [:]
    private var ccBindCounter: UInt32 = 0
    static func ccConflictKey(_ id: UUID, _ number: Int) -> String { "\(id)-cc\(number)" }

    /// Wirksame MIDI-CC-Kurven: eingeschaltet, mit Punkten, Instrumentkanal mit bereitem, nicht überbrücktem Instrument,
    /// nicht eingefroren, ohne Pattern-CC-Spur auf derselben Nummer desselben Kanals (`blocked`, Entscheid Stephan: Pattern
    /// gewinnt, auch stumm oder unbenutzt). Auswahl reproduzierbar (Codex 107-4): Kanalreihenfolge, dann Nummer; die
    /// ersten `CCAutomationSnapshot.maxEntries` spielen, unabhängig vom bisherigen Bestand. Arrays nur für die Auswahl,
    /// unveränderte wiederverwendet.
    func ccAutomationSnapshots(blocked: Set<String>) -> [CCAutomationSnapshot] {
        var states: [UUID: [String: CCAutomationState]] = [:]
        var chosen: [(key: String, c: UUID, lane: AutomationLane, route: Int, epoch: UInt32, number: UInt8)] = []
        var limited = 0
        for c in channels {
            let lanes = c.automation.filter { $0.target.isCC && $0.enabled }
                .sorted { ($0.target.ccNumber ?? 0) < ($1.target.ccNumber ?? 0) }
            for lane in lanes {
                guard let n = lane.target.ccNumber else { continue }
                func mark(_ st: CCAutomationState) { states[c.id, default: [:]][lane.target.key] = st }
                // Grund auch für eine noch leere Kurve (Hinweis im Kopf, bevor der erste Punkt gesetzt ist).
                if blocked.contains(Self.ccConflictKey(c.id, Int(n))) { mark(.conflict); continue }
                guard let ref = c.instrument, instrumentStatus[c.id] == .ready, let l = live[c.id] else {
                    mark(.noInstrument); continue
                }
                if ref.bypassed { mark(.bypassed); continue }
                if l.frozen { mark(.frozen); continue }
                guard AutomationTarget.isAllowedCC(Int(n)), !lane.points.isEmpty else { continue }
                guard chosen.count < CCAutomationSnapshot.maxEntries else { mark(.limit); limited += 1; continue }
                chosen.append(("\(c.id)-\(n)", c.id, lane, l.slot, queue(l.slot).occupancyEpoch, n))
            }
        }
        var wanted: [(key: String, slot: CCSlot)] = []
        var sources: [String: AutomationLane] = [:]
        for w in chosen {
            var slot = CCSlot(index: -1, bind: 0, route: w.route, epoch: w.epoch, pulses: [], values: [])
            if let old = ccSlots[w.key], ccSources[w.key] == w.lane {
                slot.pulses = old.pulses; slot.values = old.values
            } else {
                slot.pulses = w.lane.points.map { Int($0.pulse) }
                slot.values = w.lane.points.map { $0.curve == .end ? -1 : Int16($0.value) }
            }
            wanted.append((w.key, slot)); sources[w.key] = w.lane
        }
        let next = Self.assignCCSlots(old: ccSlots, wanted: wanted, counter: &ccBindCounter)
        var out: [CCAutomationSnapshot] = [], active = Set<UUID>()
        for w in chosen {
            guard let s = next[w.key] else { continue }       // Auswahl ≤ Tabelle: kommt nicht vor
            out.append(CCAutomationSnapshot(index: s.index, route: s.route, epoch: s.epoch, number: w.number,
                                            bind: s.bind, pulses: s.pulses, values: s.values))
            active.insert(w.c)
            states[w.c, default: [:]][w.lane.target.key] = .active
        }
        ccSlots = next; ccSources = sources
        activeCCChannels = active
        if states != ccAutomationStates { ccAutomationStates = states }
        if limited != ccLimitedCount { ccLimitedCount = limited; if limited > 0 { onCCLimit?(limited) } }
        return out
    }

    /// Platzvergabe (rein): bestehende Schlüssel behalten ihren Platz (Bindung nur bei Änderung neu), neue nehmen den
    /// kleinsten freien, Überschuss bekommt keinen. Bindungen aus `counter`, global eindeutig.
    static func assignCCSlots(old: [String: CCSlot], wanted: [(key: String, slot: CCSlot)],
                              counter: inout UInt32) -> [String: CCSlot] {
        var used = Set<Int>(), next: [String: CCSlot] = [:]
        for w in wanted.filter({ old[$0.key] != nil }) + wanted.filter({ old[$0.key] == nil }) where next[w.key] == nil {
            var s = w.slot
            if let o = old[w.key], !used.contains(o.index) {
                s.index = o.index
                var probe = s; probe.bind = o.bind
                if probe == o { s.bind = o.bind } else { counter &+= 1; if counter == 0 { counter = 1 }; s.bind = counter }
            } else if let free = (0..<CCAutomationSnapshot.maxEntries).first(where: { !used.contains($0) }) {
                s.index = free; counter &+= 1; if counter == 0 { counter = 1 }; s.bind = counter
            } else { continue }
            used.insert(s.index); next[w.key] = s
        }
        return next
    }

    /// Schlüssel des Parameterbaums: Kanal (Instrument) bzw. Effekt-Token.
    private func treeKey(_ id: UUID, ref: ParameterRef, queue: Int) -> UUID? {
        guard queue >= 0 else { return id }
        guard let i = catalog.source(of: ref, in: id)?.effectIndex else { return nil }
        let fx = catalogEffects(id)
        return fx.indices.contains(i) ? fx[i].token : nil
    }
    /// Handwerte nicht wirksamer Plug-in-Kurven direkt am Plug-in setzen (Main, vor dem Sichern eines Freeze-Klangs,
    /// R26-10): eine eben ausgeschaltete Kurve hinterließe sonst ihren letzten Read-Wert im Take.
    /// Nur ausgeschaltete oder leere Kurven (ohne Zustand in der Auflösung), nur auf Plug-ins, die der Take enthält,
    /// je Regler höchstens einmal und nie neben einer anderen Kurve auf demselben Regler (R28-08).
    /// Nicht auf überbrückte Effekte (nicht im Take) und nicht auf Regler, die eine CC-Spur schreibt (R29-06).
    func applyIdleParameterHands(_ id: UUID, sourceOnly: Bool, blocked: Set<String>) {
        guard let c = channel(id) else { return }
        let states = paramAutomationStates[id] ?? [:]
        var done = Set<String>()
        let resolvedOthers = c.automation.compactMap { lane -> String? in
            guard case .parameter(let ref) = lane.target, states[lane.target.key] != nil,
                  let t = catalog.resolve(ref, in: id) else { return nil }
            return "\(t.queue)-\(t.address)"
        }
        for lane in c.automation {
            guard case .parameter(let ref) = lane.target, states[lane.target.key] == nil,
                  let t = catalog.resolve(ref, in: id), !sourceOnly || t.queue < 0,
                  !effectBypassed(c, ref: ref), !blocked.contains(Self.paramConflictKey(id, t)) else { continue }
            let target = "\(t.queue)-\(t.address)"
            guard !resolvedOthers.contains(target), done.insert(target).inserted else { continue }
            let unit: AVAudioUnit?
            if t.queue >= 0 {
                guard let i = catalog.source(of: ref, in: id)?.effectIndex else { continue }
                let fx = catalogEffects(id); unit = fx.indices.contains(i) ? fx[i].unit : nil
            } else { unit = live[id]?.instrument }
            if let unit, let hand = parameterHands.hand(unit, address: t.address) {
                unit.auAudioUnit.parameterTree?.parameter(withAddress: t.address)?.value = hand
            }
        }
    }
    private func parameterUnit(_ ref: ParameterRef, in id: UUID) -> AVAudioUnit? {
        guard let source = catalog.source(of: ref, in: id), source.component == ref.component else { return nil }
        guard let i = source.effectIndex else { return live[id]?.instrument }
        let effects = catalogEffects(id)
        return effects.indices.contains(i) ? effects[i].unit : nil
    }

    func returningParameters(_ id: UUID) -> [(String, UInt64)] {
        var excluded: [(String, UInt64)] = []
        for source in parameterSources(for: id) {
            for p in parameters(for: id, source: source) where p.independent {
                let ref = Self.parameterRef(p, of: source)
                if let unit = parameterUnit(ref, in: id), parameterHands.hand(unit, address: p.address) != nil {
                    excluded.append((source.id, p.address))
                }
            }
        }
        return excluded
    }

    private func paramQueue(_ unit: String) -> AUEventQueue? {
        guard let n = Int(unit.dropFirst()) else { return nil }
        if unit.hasPrefix("q") { return n < Self.effectQueueCount ? effectQueue(n) : nil }
        return n < Self.maxChannels ? queue(n) : nil
    }
    private func parameterInfo(_ id: UUID, ref: ParameterRef, queue: Int, address: UInt64) -> ParameterInfo? {
        if queue < 0 { return catalog.parameters(for: id).first { $0.address == address } }
        guard let src = catalog.source(of: ref, in: id), let i = src.effectIndex else { return nil }
        return catalog.effectParameters(for: id, at: i).first { $0.address == address }
    }
    private func effectBypassed(_ c: InstrumentChannelData, ref: ParameterRef) -> Bool {
        guard let i = catalog.source(of: ref, in: c.id)?.effectIndex, c.effects.indices.contains(i) else { return false }
        return c.effects[i].bypassed
    }

    func _mixerPan(_ id: UUID) -> Float? { live[id]?.mixer.pan }
    func _autoStage(_ id: UUID) -> AutomationStageUnit? { live[id]?.autoStage?.auAudioUnit as? AutomationStageUnit }
    func _slot(_ id: UUID) -> Int? { live[id]?.slot }

    // MARK: - Busausgleich (v1.20.238, Abstimmung 17)

    /// Eingesetzter Busplan: gilt für Stufen und Vorläufe, bis ein neuer im Stillstand eingesetzt wird.
    private(set) var appliedBusPlan = BusPlan()

    /// Quellen mit bestätigten Sends (angeschlossener Kanal, belegte Eingänge am Bus).
    private func busSources() -> [BusPlan.Source] {
        var out: [BusPlan.Source] = []
        for (id, l) in live where l.busInput == nil && l.hooked
            && (l.instrument != nil || l.source != nil || l.linearNode != nil || l.freezeNode != nil || auxHasSource(l)) {
            let buses = connectedBuses(l)
            guard !buses.isEmpty else { continue }
            let multiOut = channel(id)?.auxInput != nil || hasAux(parent: id)
            // Ohne trockene Stufe könnte der Vorlauf nicht ausgeglichen werden: dann bisheriger Modus.
            // Eingesetzte Quelle zählt (R17-05): ein aufgetauter Kanal behält seinen Freeze-Knoten, spielt aber live.
            let eligible = !multiOut && !l.frozen && l.dryDelay != nil
            let inst = l.instrument.map { latency(of: $0) } ?? 0
            let base = BranchPlan.valid(inst) ? inst + chainLatency(l) : .nan
            out.append(.init(id: id, base: base, buses: buses, eligible: eligible))
        }
        return out
    }

    /// Rechnet den Busplan und setzt einen geänderten nur bei ruhendem Transport ein (Stufen und Vorläufe in
    /// einem Schritt unter Transportbesitz; ein EXT-Start wartet, bis er steht, und spielt sonst mit dem alten
    /// Plan — Stephan 08.12.2026). Während der Wiedergabe bleibt der alte Plan vollständig, die Anzeige meldet
    /// „ausstehend“.
    private func updateBusPlan() {
        let rate = mixFormat()?.sampleRate ?? 48_000
        let sources = busSources()
        var busLat: [UUID: Double] = [:]
        for (id, l) in live where l.busInput != nil { busLat[id] = chainLatency(l) }
        let wanted = BusPlan.compute(sources: sources, buses: busLat, rate: rate,
                                     capacityFrames: BranchDelayUnit.capacityFrames, maxTotal: Self.maxRouteCompensation)
        // EXT (R17-01, Stephan: alter Plan spielt weiter): ein Einsetzen im scharfgeschalteten Stillstand nähme
        // `mainBusy` und könnte den ersten Master-Puls kosten. Dort nur an der Stoppkante (Abschluss hält den
        // Besitz bereits), sonst bleibt der Plan ausstehend.
        let mayInstall = !(externalClock?() ?? false) || (ownsTransportEdge?() ?? false)
        if wanted != appliedBusPlan, !transportRunning, mayInstall {
            let install = {
                self.appliedBusPlan = wanted
                self.applyBusStages()
                for (id, l) in self.live where l.busInput == nil && !l.frozen
                    && self.channel(id)?.auxInput == nil && !self.hasAux(parent: id) {
                    self.applySimpleAdvance(id, l)
                }
                for (id, l) in self.live where l.busInput != nil {
                    self.setEffectAdvances(l, after: wanted.busDelaySeconds(id))
                }
                self.applySendAdvances()
                // Clock-Horizont unter demselben Besitz (R17-01): die nächste Sitzung plant mit dem neuen Vorlauf.
                self.publishMaxRouteLatency()
            }
            if withQuiescentTransport?(install) ?? { install(); return true }() {
                diagnostics.event("busPlan", ["extra": wanted.extra.values.sorted(), "delays": wanted.busDelays.values.sorted()])
            }
        }
        // Anzeige je Bus: Abweichung des Wunschs vom eingesetzten Plan = ausstehend.
        // Weicht irgendetwas ab, gilt für jeden beteiligten Bus „ausstehend“ (R17-06): auch ein entfernter
        // Sender oder eine neue Rate ändert den hörbaren Weg, bevor der Plan folgt.
        let differs = wanted != appliedBusPlan
        var shown: [UUID: BusPlan.Display] = [:]
        for b in busLat.keys {
            let involved = wanted.status[b] != .idle || (appliedBusPlan.status[b] ?? .idle) != .idle
            shown[b] = differs && involved ? .pending : .status(appliedBusPlan.status[b] ?? .idle)
        }
        auxRouting.setBusCompensation(shown)
    }

    /// Neue Geräterate (R17-04): die eingesetzten Frames gelten für die alte Rate. Gleiche Zeit in der neuen Rate,
    /// damit trockener Weg, Returns und Vorlauf (Sekunden) weiter zusammenpassen; der neue Plan folgt im Stillstand.
    private func rescaleBusPlan() {
        guard let rate = mixFormat()?.sampleRate, rate > 0, appliedBusPlan.rate > 0, rate != appliedBusPlan.rate else { return }
        let f = rate / appliedBusPlan.rate
        let cap = BranchDelayUnit.capacityFrames
        appliedBusPlan.extra = appliedBusPlan.extra.mapValues { min(cap, Int((Double($0) * f).rounded())) }
        appliedBusPlan.busDelays = appliedBusPlan.busDelays.mapValues { min(cap, Int((Double($0) * f).rounded())) }
        appliedBusPlan.rate = rate
        applyBusStages()
    }

    /// EXT-Clock gewählt (Engine) bzw. Main hält den Transportbesitz schon (Stoppabschluss, Planinstallation).
    var externalClock: (() -> Bool)?
    var ownsTransportEdge: (() -> Bool)?

    /// Größter wirksamer Vorlauf aus den Warteschlangen (einfacher Weg, Zweigplan, Freeze) an die Clock.
    private func publishMaxRouteLatency() {
        var m = 0.0
        for l in live.values {
            m = max(m, Double(queue(l.slot).latencyAdvance) / Self.hostTicksPerSecond)
            if l.frozen { m = max(m, Double(freezeCore(l.slot).queue.latencyAdvance) / Self.hostTicksPerSecond) }
            for st in l.sendStages.values {       // Send-Stufen (R24-01)
                m = max(m, Double(automationRing(l.slot, lane: st.lane).advanceHost.load(ordering: .relaxed)) / Self.hostTicksPerSecond)
            }
        }
        if transportRunning { m = max(m, maxRouteLatency) }      // im Lauf nicht senken (R25-03)
        if abs(m - maxRouteLatency) > 0.000_5 { maxRouteLatency = m; onOutputConfigChange?() }
    }

    /// Verzögerungen des eingesetzten Plans in die Stufen (Bus vor dem Fader, trockener Abgang der Sender).
    private func applyBusStages() {
        for (id, l) in live {
            if l.busInput != nil {
                (l.branchDelay?.auAudioUnit as? BranchDelayUnit)?.delayFrames.store(appliedBusPlan.busDelays[id] ?? 0, ordering: .relaxed)
            } else {
                (l.dryDelay?.auAudioUnit as? BranchDelayUnit)?.delayFrames.store(outputDelay(id), ordering: .relaxed)
            }
        }
    }

    // Der bisherige trockene Abgang isoliert Hauptausgang und Post-Send selbst am
    // selben Bus. Nur auf dem direkten Weg zur Summe braucht er die Gruppenverzögerung.
    private func outputDelay(_ id: UUID) -> Int {
        channel(id)?.out == nil ? (appliedBusPlan.extra[id] ?? 0) : 0
    }

    /// Auch die Eingänge der Verteiler freihalten. Beim Umbau kann nextAvailableInputBus
    /// einen noch von einem Send belegten Platz liefern.
    private func outputInputBus(_ target: AVAudioMixerNode) -> AVAudioNodeBus {
        var slot = target.nextAvailableInputBus
        guard let bus = live.first(where: { $0.value.busInput === target })?.key else { return slot }
        var used = Set<AVAudioNodeBus>()
        for l in live.values {
            if let b = l.sendBusses[bus] { used.insert(b) }
            if let b = l.preBusses[bus] { used.insert(b) }
            if let d = l.dryDelay, let p = graph.outputPoints(d).first(where: { $0.node === target }) { used.insert(p.bus) }
        }
        while used.contains(slot) { slot += 1 }
        return slot
    }

    private func outputMixer(_ id: UUID, _ e: AVAudioEngine) -> AVAudioMixerNode {
        if let bus = channel(id)?.out, let input = live[bus]?.busInput, input.engine === e { return input }
        return e.mainMixerNode
    }

    private func connectedBuses(_ l: Live) -> Set<UUID> {
        var result = Set(l.sendBusses.keys).union(l.preBusses.keys)
        if let d = l.dryDelay, let id = liveID(l), let bus = channel(id)?.out, let input = live[bus]?.busInput,
           graph.outputPoints(d).contains(where: { $0.node === input }) { result.insert(bus) }
        return result
    }

    private func wantsDryStage(_ id: UUID, e: AVAudioEngine) -> Bool {
        guard let data = channel(id), !data.source.isBus else { return false }
        if data.out != nil || (appliedBusPlan.extra[id] ?? 0) > 0 { return true }
        return data.sends.contains { live[$0.bus]?.busInput?.engine === e }
    }

    /// Trockene Stufe einsetzen bzw. entfernen, am angeschlossenen Mixer (Fan-out ganz ersetzt). Bei angehaltenem
    /// Renderweg (Codex R17-03: erster Strukturumbau nachweislich ohne laufenden Durchlauf): erst der Mixer auf
    /// die neuen Ziele, dann die Stufe an die Summe bzw. ab. Scheitert das Einsetzen, bleibt der direkte Weg.
    private func setDryStage(_ l: Live, id: UUID, wanted: Bool, e: AVAudioEngine) {
        guard graph.faulted == nil, l.hooked else { return }
        let main = outputMixer(id, e)
        let name = channel(id)?.name ?? "?"
        if wanted, l.dryDelay == nil {
            let u = AVAudioUnitEffect(audioComponentDescription: BranchDelayUnit.componentDescription)
            guard graph.attach(u) else { return }
            (u.auAudioUnit as? BranchDelayUnit)?.delayFrames.store(outputDelay(id), ordering: .relaxed)
            // Ein Vorgang bei angehaltenem Renderweg (R17-03): Einsetzen, bei Fehler bestätigter Rückbau auf den
            // direkten Weg — erst danach darf die Stufe abgelöst werden; ohne bestätigten Rückbau bleibt sie
            // angehängt (nie ein abgelöstes Ziel einer Mehrfachverbindung).
            var detachable = false
            graph.paused(if: true) {
                removeMeterTap(l)
                defer { installMeterTap(l) }
                l.dryDelay = u
                var fault = graph.connect(l.mixer, to: outputPoints(l, e: e), format: mixFormat())
                if fault == nil {
                    fault = graph.connect(u, to: [AVAudioConnectionPoint(node: main, bus: outputInputBus(main))], format: mixFormat())
                }
                guard let fault else { return }
                diagnostics.event("dryStageFault", ["channel": name, "fault": fault])
                l.dryDelay = nil
                if graph.connect(l.mixer, to: outputPoints(l, e: e), format: mixFormat()) == nil,
                   !graph.outputPoints(l.mixer).contains(where: { $0.node === u }) {
                    detachable = graph.disconnectOutput(u)
                } else {
                    diagnostics.event("dryStageRollbackFault", ["channel": name])
                    l.sendBusses = [:]; l.hooked = false
                    detachable = graph.disconnectOutput(l.mixer) && graph.disconnectOutput(u)
                }
            }
            if l.dryDelay === u { adoptNewNodes([u]) } else if detachable { graph.detach(u) }
        } else if !wanted, let u = l.dryDelay {
            var detachable = false
            graph.paused(if: true) {
                removeMeterTap(l)
                defer { installMeterTap(l) }
                l.dryDelay = nil
                if graph.connect(l.mixer, to: outputPoints(l, e: e), format: mixFormat()) == nil,
                   !graph.outputPoints(l.mixer).contains(where: { $0.node === u }) {
                    detachable = graph.disconnectOutput(u)
                } else {
                    // Rückbau gescheitert: Stufe bleibt im Weg, nur wenn der Mixer sie bestätigt speist.
                    diagnostics.event("dryStageFault", ["channel": name, "fault": "remove"])
                    l.dryDelay = u
                    if graph.connect(l.mixer, to: outputPoints(l, e: e), format: mixFormat()) != nil {
                        l.sendBusses = [:]; l.hooked = false
                        _ = graph.disconnectOutput(l.mixer)
                    }
                }
            }
            if detachable { graph.detach(u) }
        }
    }

    /// Latenzen je Durchlauf von `updateRouteLatencies` (v1.20.15): ein Plug-in außerhalb des
    /// Prozesses beantwortet jede Abfrage über XPC (gemessen ~40 µs, unter Last mehr); der
    /// Wächter fragt viermal je Sekunde, und Kette, Effektvorlauf und Zweigplan lasen dieselbe
    /// Einheit bis zu dreimal. Jetzt höchstens einmal je Durchlauf; außerhalb davon frisch.
    private var passLatencies: [ObjectIdentifier: Double]?
    private func latency(of unit: AVAudioUnit) -> Double {
        guard passLatencies != nil else { return unit.auAudioUnit.latency }
        let key = ObjectIdentifier(unit)
        if let v = passLatencies?[key] { return v }
        let v = unit.auAudioUnit.latency
        passLatencies?[key] = v
        return v
    }

    /// Deklarierte Latenz der Kette hinter der Quelle (Effekte, Gates; ohne Instrument und ohne
    /// Zweigausgleich, der `latency = 0` meldet).
    private func chainLatency(_ l: Live, cleaned: Bool = false) -> Double {
        var units: [AVAudioUnit] = l.effects.compactMap { $0 }
        if let g = l.gatePre { units.append(g) }
        if let g = l.gatePost { units.append(g) }
        // Zweigplan: jede Einzelangabe geprüft (Codex M9-03) — eine ungültige macht die Summe
        // NaN, `BranchPlan` meldet `.invalid`; Überlauf der Summe ebenso. Einfacher Weg: je
        // Einheit bereinigt (wie bisher).
        if cleaned { return BranchPlan.clean(units.reduce(0.0) { $0 + BranchPlan.clean(latency(of: $1)) }) }
        let values = units.map { latency(of: $0) }
        guard values.allSatisfy(BranchPlan.valid) else { return .nan }
        return values.reduce(0, +)
    }

    /// Effekt-Parameter (v1.17.1): Audio am Ausgang hat diesen Effekt um die Latenz von ihm
    /// selbst, allen späteren Effekten und dem nachgelagerten Zweigausgleich (`after`, v1.19.0)
    /// früher durchlaufen.
    private func setEffectAdvances(_ l: Live, after: Double) {
        var later = after
        for (i, unit) in l.effects.enumerated().reversed() {
            later += BranchPlan.clean(unit.map(latency(of:)) ?? 0)
            guard let q = l.effectQueueSlots[l.effectTokens[i]] else { continue }
            let h = UInt64(min(Self.maxRouteCompensation, later) * Self.hostTicksPerSecond)
            if effectQueue(q).latencyAdvance != h { effectQueue(q).setLatencyAdvance(h) }
        }
    }

    /// Transport läuft (Main-Spiegel aus `transportStarted`/`transportStopped`): schneller
    /// Vorabtest. Ob ein Plan eingesetzt werden darf, entscheidet allein der Transportbesitzer
    /// über `withQuiescentTransport` (Codex M7-01).
    private var transportRunning = false
    /// Vom Transportbesitzer (Engine): führt den Block aus, solange der Transport nachweislich
    /// ruht, und hält dabei den EXT-Start zurück. false: nicht ruhend. nil (Tests ohne Engine):
    /// es gilt der Main-Spiegel.
    var withQuiescentTransport: ((() -> Void) -> Bool)?
    /// Eingesetzte Zweigpläne je Elternkanal.
    private var appliedBranchPlans: [UUID: BranchPlan] = [:]
    /// Verhindert, dass das Abbauen nicht mehr gebrauchter Stufen sich selbst wieder anstößt.
    private var isDroppingParentDelays = false

    /// Aufgeschobenes Aufräumen des Transports ist fertig: ausstehende Pläne jetzt.
    func transportQuiesced() { updateRouteLatencies() }

    /// Braucht der Hauptzweig dieses Instruments seine Stufe? Mit Aux ja; ohne Aux, solange
    /// noch ein Plan mit Aux-Zweigen eingesetzt ist (bis zum Stopp, Codex M7-02).
    private func wantsParentDelay(_ id: UUID) -> Bool {
        hasAux(parent: id) || (appliedBranchPlans[id].map { $0.delays.count > 1 } ?? false)
    }

    /// Berechnet die Zweigpläne aller Instrumente mit Zweigausgleich und setzt geänderte nur bei
    /// ruhendem Transport ein: alle Verzögerungen, Vorlauf der Notenqueue und Effekt-Vorläufe in
    /// einem Main-Schritt (keine Render-Transaktion: einzelne Atomics greifen je Block; bei
    /// ruhendem Transport höchstens als zugelassener Knackser hörbar). Sonst bleibt der alte Plan
    /// (oder der unausgeglichene Zustand) vollständig in Kraft. Liefert die vom Plan behandelten
    /// Kanäle (Eltern und Aux des eingesetzten Plans).
    private func updateBranchPlans(_ lat: inout [UUID: Double]) -> Set<UUID> {
        let rate = mixFormat()?.sampleRate ?? 48_000
        var wanted: [(parent: UUID, live: Live, plan: BranchPlan)] = []
        for c in channels where c.source.isInstrument {
            guard let l = live[c.id], let inst = l.instrument, l.branchDelay != nil else { continue }
            // Verbundene Aux dieses Instruments mit eigener Stufe; nicht verbundene laufen den
            // einfachen Weg.
            let auxIDs = auxRouting.links.filter { $0.value.parent == c.id }.map(\.key).filter { live[$0]?.branchDelay != nil }
            var aux: [UUID: Double] = [:]
            for a in auxIDs { if let al = live[a] { aux[a] = chainLatency(al) } }
            let plan = BranchPlan.compute(parent: c.id, instrument: latency(of: inst), main: chainLatency(l),
                                          aux: aux, rate: rate, capacityFrames: BranchDelayUnit.capacityFrames,
                                          maxAdvance: Self.maxRouteCompensation)
            wanted.append((c.id, l, plan))
        }
        let changed = wanted.filter { appliedBranchPlans[$0.parent] != $0.plan }
        if !changed.isEmpty, !transportRunning {
            // Ein Stapel über alle Instrumente (Codex M8-02): erst Zweige auf 0, die nach dem
            // Stapel keinem Plan mehr gehören, dann alle Zielwerte. Ein umgehängter Aux wird so
            // nie vom Aufräumen seines alten Instruments überschrieben.
            let install = {
                var final = self.appliedBranchPlans
                for w in changed { final[w.parent] = w.plan }
                let owned = Set(final.values.flatMap { $0.delays.keys })
                for w in changed {
                    for id in self.appliedBranchPlans[w.parent]?.delays.keys ?? [:].keys where !owned.contains(id) {
                        (self.live[id]?.branchDelay?.auAudioUnit as? BranchDelayUnit)?.delayFrames.store(0, ordering: .relaxed)
                    }
                }
                for w in changed { self.applyBranchPlan(w.plan, parent: w.live) }
                self.appliedBranchPlans = final
            }
            if withQuiescentTransport?(install) ?? { install(); return true }() {
                for w in changed {
                    diagnostics.event("branchPlan", ["channel": channel(w.parent)?.name ?? "?",
                                                     "delays": w.plan.delays.values.sorted(),
                                                     "advanceMs": w.plan.advance * 1000, "status": "\(w.plan.status)"])
                }
            }
        }
        var handled = Set<UUID>()
        var comp: [UUID: AuxRouting.Compensation] = [:]
        for w in wanted {
            let now = appliedBranchPlans[w.parent]
            if w.plan != now {
                comp[w.parent] = .pending
            } else {
                switch w.plan.status {
                case .aligned:          comp[w.parent] = .aligned(total: w.plan.total)
                case .tooLarge(let s):  comp[w.parent] = .tooLarge(seconds: s)
                case .invalid:          comp[w.parent] = .invalid
                }
            }
            let adv = Double(queue(w.live.slot).latencyAdvance) / Self.hostTicksPerSecond
            handled.insert(w.parent); lat[w.parent] = adv
            for a in now?.delays.keys ?? [:].keys where a != w.parent && live[a] != nil {
                handled.insert(a); lat[a] = adv
            }
        }
        // Instrumente ohne Stufe: alter Plan verfällt (einfacher Weg übernimmt).
        let present = Set(wanted.map(\.parent))
        for id in appliedBranchPlans.keys where !present.contains(id) { appliedBranchPlans[id] = nil }
        auxRouting.setCompensation(comp)
        return handled
    }

    /// Stufen, die nach eingesetztem Plan ohne Aux nicht mehr gebraucht werden, abbauen (ruhender
    /// Transport: der Plan ohne Aux ist dann schon in Kraft).
    private func dropUnneededParentDelays() -> Bool {
        guard !isDroppingParentDelays, graph.faulted == nil else { return false }
        let drop = channels.filter { c in
            c.source.isInstrument && live[c.id]?.branchDelay != nil && !wantsParentDelay(c.id)
                && appliedBranchPlans[c.id] != nil
        }
        guard !drop.isEmpty else { return false }
        isDroppingParentDelays = true
        defer { isDroppingParentDelays = false }
        for c in drop { if let l = live[c.id] { rewire(l) } }
        return true
    }

    /// Setzt die Zielwerte eines Plans: Verzögerung je Zweig, Vorlauf des Instruments,
    /// Effekt-Vorläufe je Zweig (mit dessen Verzögerung). Ausgeschiedene Zweige räumt der
    /// Stapel in `updateBranchPlans` vorher auf.
    private func applyBranchPlan(_ plan: BranchPlan, parent: Live) {
        for (id, frames) in plan.delays {
            guard let l = live[id] else { continue }
            (l.branchDelay?.auAudioUnit as? BranchDelayUnit)?.delayFrames.store(frames, ordering: .relaxed)
            setEffectAdvances(l, after: Double(frames) / plan.rate)
        }
        let host = UInt64(plan.advance * Self.hostTicksPerSecond)
        if queue(parent.slot).latencyAdvance != host { queue(parent.slot).setLatencyAdvance(host) }
    }

    /// Letzter Fehler der Audio-Engine (Start fehlgeschlagen o. Ä.), sonst nil.
    @Published private(set) var engineError: String?
    /// Läuft die Audio-Engine? (Pegelanzeigen stehen sonst still.)
    @Published private(set) var isAudioRunning = false
    /// Summenpegel als linearer Gain 0 … `maxGain`, Teil des Projekts.
    @Published private(set) var masterVolume: Float = 1
    /// Nur Anzeige (nicht gespeichert): Kanal, den die zuletzt angefasste Spur spielt.
    @Published var highlightedChannel: UUID?

    /// Pegelmessung der Summe (nach dem Master-Fader).
    let masterMeter = LevelMeter()

    /// Aufnahme fertig (v1.20.37): Engine legt den Dokument-Undo an.
    var onLoopTake: ((UUID, AudioLoopStorage?, AudioLoopStorage) -> Void)?
    /// Projektinhalt hat sich geändert (Kanal, Plug-in, Pegel …) → „ungespeichert".
    var onProjectChange: (() -> Void)?
    /// Slot-Zuordnung hat sich geändert → Playback-Snapshot neu publizieren.
    var onRoutingChange: (() -> Void)?
    /// Kanal wurde entfernt → Spuren, die ihn spielten, auf externe MIDI-Ausgabe zurückstellen.
    var onChannelRemoved: ((UUID) -> Void)?

    // MARK: - Tick-Pfad-Zugang

    /// Fester Block von `maxChannels` Warteschlangen (retained für die Lebensdauer des Racks).
    let queues: UnsafeMutablePointer<Unmanaged<AUEventQueue>>

    @inline(__always)
    func queue(_ slot: Int) -> AUEventQueue { queues[slot].takeUnretainedValue() }

    // MARK: - Audio-Loops (v1.15.0)

    /// Loop-Kerne, Taktanker, Material, Eingang, Anzeigen (eigener Besitzer, v1.18.4).
    let loops = AudioLoopController(count: InstrumentRack.maxChannels)
    /// Lineare Audiospuren (Etappe 3b, v1.20.175): Lese-Thread, Dateien, Wiedergabequellen.
    lazy var linear = LinearAudioController(barClock: loops.barClock)
    /// Lineare Controller, deren Graph beim Abbau nicht nachweislich stand (bis Prozessende gehalten).
    private static var quarantine: [AnyObject] = []
    /// Taktanker vom Tick-Thread für die Loop-Kerne.
    var barClock: BarClock { loops.barClock }
    /// Fester Block von Loop-Kernen, einer je Slot (Zugang aus Tick-, Eingangs- und
    /// Ausgangs-Render über den Slot-Index, wie `queues`).
    var loopCores: UnsafeMutablePointer<Unmanaged<AudioLoopCore>> { loops.cores }
    func loopCore(_ slot: Int) -> AudioLoopCore { loops.core(slot) }
    /// Was der Tick-Pfad vom Rack erreicht (v1.16.1, Codex V16-6): feste Blöcke und Taktanker.
    var tickOutputs: TickOutputs {
        TickOutputs(queues: queues, effectQueues: effectQueues, loopCores: loopCores, freezeCores: freezeCores, barClock: barClock,
                    hostSync: hostSync, automationRings: automationRings, owner: self)
    }

    /// Stützpunkte der Automation je Slot (v1.20.240): feste Ringe für die Lebensdauer des Racks (Tick schreibt,
    /// Automationsstufe liest).
    let automationRings: UnsafeMutablePointer<Unmanaged<AutomationRing>>
    /// Spuren je Slot (v1.20.247): 0 Lautstärke, 1 Panorama, 2 … je Send-Stufe eine.
    static let automationLaneCount = 2 + maxSendsPerChannel
    /// Ring je Slot und Spur der Stufe: Index `lane * maxChannels + slot`.
    func automationRing(_ slot: Int, lane: Int = 0) -> AutomationRing {
        automationRings[lane * Self.maxChannels + slot].takeUnretainedValue()
    }

    // MARK: - Effekt-Warteschlangen (v1.17.1)

    /// Ein Platz je möglichem Effekt (`maxChannels × maxEffectsPerChannel`). Ein geladener
    /// Effekt belegt einen Platz, solange er geladen ist; der Tick-Pfad erreicht ihn über
    /// `ParameterTarget.queue` und die Belegung `ParameterTarget.epoch`, wie die Kanäle.
    static let effectQueueCount = maxChannels * maxEffectsPerChannel
    let effectQueues: UnsafeMutablePointer<Unmanaged<AUEventQueue>>
    /// Freeze-Kerne je Slot (v1.20.113), dauerhaft wie die Loop-Kerne.
    let freezeCores: UnsafeMutablePointer<Unmanaged<FreezeCore>>
    @inline(__always)
    func effectQueue(_ i: Int) -> AUEventQueue { effectQueues[i].takeUnretainedValue() }
    private var freeEffectQueues: [Int] = Array((0..<InstrumentRack.effectQueueCount).reversed())

    // MARK: - Host-Takt für Plug-ins (v1.17.2)

    /// Tempo, Position, Transport für `musicalContextBlock`/`transportStateBlock` aller
    /// Instrumente und Effekte. Der Tick-Pfad schreibt (`TickOutputs.hostSync`). Liegt beim
    /// Loop-Controller (v1.18.13): die Zeitdehnung der Loops liest dieselbe Position.
    var hostSync: HostSync { loops.hostSync }
    /// Parameterkataloge und Zielauflösung (eigener Besitzer, v1.18.0).
    let catalog = ParameterCatalog()
    /// Laden, Klangzustand, Host-Bindung, Render-Observer, Editoren (eigener Besitzer, v1.18.5).
    private lazy var plugins = PluginLifecycle(hostSync: hostSync, recorder: diagnostics)

    /// Nutzung der Host-Blöcke je geladenem Plug-in (Diagnose, Tests).
    func hostBindingCalls(_ id: UUID) -> (instrument: Int, effects: [Int])? {
        guard let l = live[id] else { return nil }
        let inst = l.hostBinding.map { $0.musicCalls.load(ordering: .relaxed) + $0.transportCalls.load(ordering: .relaxed) } ?? 0
        let fx = l.effectTokens.map { t in
            l.effectHostBindings[t].map { $0.musicCalls.load(ordering: .relaxed) + $0.transportCalls.load(ordering: .relaxed) } ?? 0
        }
        return (inst, fx)
    }
    /// Loop-Kern eines Audio-Loop-Kanals (nil bei anderen Kanälen).
    func loopCore(for id: UUID?) -> AudioLoopCore? { loops.core(for: id) }
    func preencodeIdleLoops() { loops.preencodeIdle() }
    #if DEBUG
    var _preencodedCount: Int { loops.assets._preencodedCount }
    var _encodingCount: Int { loops.assets._encodingCount }
    var _loopStatusPolling: Bool { loops._statusPolling }
    #endif
    var inputEngine: AudioInputEngine { loops.inputEngine }
    func loopDisplay(_ id: UUID?) -> AudioLoopDisplay? { loops.display(id) }
    @discardableResult
    func refreshLoopDisplays() -> Bool { loops.refreshDisplays() }

    /// Aufrufer: `SequencerEngine.setIOBuffer` unter `withQuiescentTransport` (Codex R6-05).
    /// Puffergröße wählen (v1.20.53, im Stillstand): die Wahl wird gespeichert und einmal auf die
    /// aktiven Geräte angewendet. Kein Bestätigungsauftrag, keine Rückstellautomatik — was das
    /// Gerät tatsächlich nimmt, meldet `ioBufferWatch`; Vorlauf und Anzeige folgen dem Istwert.
    func setIOBuffer(_ frames: Int) {
        UserDefaults.standard.set(frames, forKey: AudioDevices.ioBufferKey)
        let wasRunning = graph.isRunning
        if wasRunning { graph.stop() }
        loops.suspendInputForReconfigure()
        if engineStorage != nil { graph.applyIOBuffer() }
        else if let o = AudioDevices.systemDefault(input: false) { AudioDevices.applyIOBuffer(frames, to: o) }
        loops.resumeInputAfterReconfigure()                 // Eingang setzt sein Gerät beim Start
        if wasRunning { graph.start() } else { ioBufferObserved() }
        loops.ioBufferChanged()
        diagnostics.event("ioBuffer", ["wanted": frames, "frames": currentIOBuffer?.frames ?? -1])
    }

    /// Istwert der Puffergröße hat sich geändert (oder Geräte neu): beobachtete Geräte nachführen,
    /// Vorlauf neu, Anzeige benachrichtigen. Main.
    private func ioBufferObserved() {
        ioBufferWatch.watch([outputDeviceNow, loops.inputDevice])
        onOutputConfigChange?()
        NotificationCenter.default.post(name: Self.ioBufferDidChange, object: self)
    }
    static let ioBufferDidChange = Notification.Name("FoFIOBufferDidChange")
    private var outputDeviceNow: AudioDeviceID? {
        engineStorage.flatMap { AudioDevices.current(of: $0.outputNode.audioUnit) } ?? AudioDevices.systemDefault(input: false)
    }
    private lazy var ioBufferWatch: IOBufferWatch = {
        let w = IOBufferWatch()
        w.onChange = { [weak self] in self?.ioBufferObserved() }
        return w
    }()

    /// Abtastrate des Ausgabegeräts und die angebotenen Raten (Einstellungen, v1.20.482).
    var deviceRates: (current: Double?, available: [Double]) {
        guard let d = outputDeviceNow else { return (nil, []) }
        return (AudioDevices.nominalRate(d), AudioDevices.availableRates(d))
    }

    /// Aufrufer: `SequencerEngine.setSampleRate` unter `withQuiescentTransport`. Setzt Ausgang und, wenn getrennt und
    /// möglich, Eingang auf dieselbe Rate; die Neuverdrahtung folgt dem Konfigurationswechsel des Geräts.
    func setSampleRate(_ rate: Double) {
        guard let out = outputDeviceNow else { return }
        let ok = AudioDevices.setNominalRate(rate, on: out)
        if let input = loops.inputDevice, input != out, AudioDevices.availableRates(input).contains(rate) {
            AudioDevices.setNominalRate(rate, on: input)
        }
        diagnostics.event("sampleRate", ["wanted": rate, "ok": ok, "now": AudioDevices.nominalRate(out) ?? -1])
        NotificationCenter.default.post(name: Self.ioBufferDidChange, object: self)
    }

    /// Tatsächliche Puffergröße des Ausgabegeräts (Anzeige).
    var currentIOBuffer: (frames: Int, rate: Double)? {
        guard let d = outputDeviceNow, let f = AudioDevices.ioBufferFrames(d) else { return nil }
        return (f, AudioDevices.nominalRate(d) ?? 48_000)
    }
    /// Beendete Aufnahmen jetzt als Schritte abschließen (vor Undo/Redo).
    func settleLoopTakes() { loops.settleTakes() }
    func kickLoopDisplays() { loops.kickDisplays() }

    // MARK: - Live-Zustand (Main)

    private final class Live {
        let slot: Int
        /// Gain-Stufe des Faders (−96 … +6 dB); der Mixer dahinter macht Panorama und Stumm.
        /// Trägt auch den Kanal-EQ (v1.18.11): Bänder nach `ChannelEQ.unitBands`.
        let gain = AVAudioUnitEQ(numberOfBands: ChannelEQ.unitBandCount)
        let mixer = AVAudioMixerNode()
        /// Pegel des Kanals nach Fader/Mute (vor dem Panorama).
        let meter = LevelMeter()
        var tapInstalled = false
        /// Projektladen (v1.20.155): erst an die Summe, wenn Instrument und alle Effekte geladen sind.
        /// Bis dahin läuft durch die Kette kein Ton, Umverdrahten trennt kein rechnendes Plug-in
        /// (Absturz iMac 21:35 in `AUAudioUnit_XPC internalDeallocateRenderResources`).
        var holdHook = false
        /// Kanalausgang hängt an Summe oder Bus (siehe `hook`).
        var hooked = false
        /// Bus-Kanal (v1.20.158): Summierer der eingehenden Ausgänge und Sends, Kopf der Kette.
        var busInput: AVAudioMixerNode?
        /// Sends dieses Kanals: Bus-Kanal → belegter Eingang an dessen Summierer.
        var sendBusses: [UUID: AVAudioNodeBus] = [:]
        /// Pre-Fader-Stufe (v1.20.159): nur mit Pre-Send, zwischen Gain (bzw. Gate danach) und
        /// Kanalmixer; speist den Mixer und die Pre-Sends. Ausgangspegel 1, stumm bei Mute/Solo.
        var preSend: AVAudioMixerNode?
        /// Pre-Sends: Bus-Kanal → belegter Eingang an dessen Summierer.
        var preBusses: [UUID: AVAudioNodeBus] = [:]
        var instrument: AVAudioUnit?
        /// Ruht (v1.20.109): Instrument und Kette hängen nicht im Renderweg, das Plug-in rechnet nicht.
        var sleeping = false
        /// Eingefroren (v1.20.113): statt Instrument und Effekten spielt `freezeNode` den Take.
        var frozen = false
        var freezeNode: AVAudioSourceNode?
        /// Steigt mit jeder Installation eines Instruments (v1.19.0): Aux-Verbindungen binden
        /// sich an sie, ein verspäteter Abschluss verbindet nie die alte Instanz.
        var instrumentGeneration: UInt64 = 0
        /// Knoten, an dessen Eingang Bus 0 des Instruments hängt (v1.19.0): mit Aux wird der
        /// Hauptzweig dort getrennt statt über alle Ausgänge des Instruments.
        weak var mainLink: AVAudioNode?
        /// Umrechnung von der eigenen Rate des Instruments auf die Geräterate (v1.18.9),
        /// nur wenn `renderRate` von ihr abweicht.
        var rateStage: AVAudioMixerNode?
        /// Quelle eines Audio-Loop-Kanals (statt eines Instruments).
        var source: AVAudioSourceNode?
        /// Quelle einer linearen Audiospur (v1.20.175).
        var linearNode: AVAudioSourceNode?
        /// Zweigausgleich (v1.19.0): letzte Stufe vor dem Gain, im Hauptzweig eines Instruments
        /// mit Aux und in jedem Aux-Zweig (`BranchDelayUnit`). Bus-Kanäle (v1.20.238): immer, Verzögerung
        /// des Busausgleichs `L − L_b` vor dem Bus-Fader.
        var branchDelay: AVAudioUnit?
        /// Trockener Abgang (v1.20.238, Busausgleich): `BranchDelayUnit` zwischen Kanalmixer und Summe, nur auf
        /// dem Weg zur Summe — Post-Sends zweigen am Mixer davor ab. Nur bei Kanälen mit Send (oder solange der
        /// eingesetzte Plan ihn noch verzögert).
        var dryDelay: AVAudioUnit?
        /// Automationsstufe (v1.20.240): zwischen Pre-Abgriff und Kanalmixer, nur mit aktiver Lautstärke-Hüllkurve.
        /// Dann trägt sie den Fader (Handwert bzw. Kurve), der Mixer nur Stumm/Solo und Panorama.
        var autoStage: AVAudioUnit?
        /// Send-Stufen (v1.20.247): Bus → Stufe im Abzweig, nur für Sends mit Hüllkurve.
        var sendStages: [UUID: SendStage] = [:]
        /// Send-Stufen, deren Anschluss scheiterte (R24-02): schon aus `sendStages` (der Send läuft direkt mit Handpegel),
        /// der Knoten wird erst gelöst, wenn der neue Fan-out der Quelle bestätigt nicht mehr auf ihn zeigt.
        var retiringStages: [(bus: UUID, node: AVAudioUnit, lane: Int)] = []
        /// Gate vor bzw. nach dem Fader (Audio-Loop-Kanäle, v1.15.0).
        var gatePre:  AVAudioUnit?
        var gatePost: AVAudioUnit?
        /// Laufender Ladeauftrag des Instruments. Nie wiederverwendet: ein verspäteter
        /// Abschluss trifft weder einen späteren Auftrag noch eine neue Live-Instanz
        /// desselben Kanals (H4, v1.13.13).
        var instrumentRequest: UUID?
        /// KI-Klang genau dieses Ladeauftrags (R26-02): stirbt mit Auftrag, Austausch und Kanal.
        var pendingSound: AssistantSound?
        var preparingSysEx = false
        var observerToken: Int?
        /// Parallel zu `InstrumentChannelData.effects`.
        var effects: [AVAudioUnit?] = []
        var effectTokens: [UUID] = []
        /// Je geladenem Effekt (nach Token): Platz im Block `effectQueues`, Render-Observer,
        /// Parameterliste (v1.17.1).
        var effectQueueSlots: [UUID: Int] = [:]
        var effectObserverTokens: [UUID: Int] = [:]
        /// Host-Takt-Bindung je Installation (v1.17.6): Instrument und Effekte (Token).
        var hostBinding: HostBinding?
        var effectHostBindings: [UUID: HostBinding] = [:]
        /// Editor nach dem Laden öffnen (ausdrückliche Wahl im Kanalzug).
        var openInstrumentWhenLoaded = false
        var openEffectWhenLoaded: Set<UUID> = []
        init(slot: Int) { self.slot = slot }
    }

    private var live: [UUID: Live] = [:]
    private var freeSlots: [Int] = Array((0..<InstrumentRack.maxChannels).reversed())
    /// Audio-Engine, Summe, Format, Lauf (eigener Besitzer, v1.18.3).
    private lazy var graph: AudioGraph = {
        let g = AudioGraph(masterMeter: masterMeter)
        g.onStarted = { [weak self] in self?.graphStarted() }
        g.onWillStart = { [weak self] in self?.reaffirmHostBindings(force: true) }
        g.onDiagnostic = { [weak self] name, text in self?.diagnostics.event(name, ["fault": text]) }
        g.onFault = { [weak self] reason in self?.graphFaulted(reason) }
        g.onConfigurationChange = { [weak self] e in
            guard let self else { return }
            self.diagnostics.event("config", ["running": e.isRunning,
                                              "output": Self.describe(e.outputNode.outputFormat(forBus: 0)),
                                              "device": AudioDiagnostics.defaultOutputDevice()])
            self.rebuildGraphUnlessRecovering()
        }
        return g
    }()
    /// Die Engine für Umbauten; nil, solange keine angelegt ist oder der Graph außer Betrieb ist
    /// (`AudioGraph.faulted`, v1.18.38): danach baut kein Weg des Racks mehr um (Codex R38-R2-01).
    private var engineStorage: AVAudioEngine? { graph.faulted == nil ? graph.engineIfCreated : nil }
    private var invalidationObserver: NSObjectProtocol?
    /// Audio-Diagnose (Aufzeichnung im Betrieb, Menü „Hilfe").
    let diagnostics = AudioDiagnostics()
    /// Messproben und Plug-in-Beobachtung (eigener Besitzer, v1.18.1).
    private lazy var rackDiagnostics = RackDiagnostics(recorder: diagnostics)
    /// Zeitachse des Sequencers für die Diagnose (von der Engine gesetzt, v1.20.44).
    var diagnosticsTimeline: (() -> [String: Any])? {
        get { rackDiagnostics.timeline } set { rackDiagnostics.timeline = newValue }
    }

    private static let hostTicksPerSecond: Double = {
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
        return 1_000_000_000.0 * Double(tb.denom) / Double(tb.numer)
    }()

    // MARK: - Init

    init() {
        queues = .allocate(capacity: Self.maxChannels)
        for i in 0..<Self.maxChannels { (queues + i).initialize(to: .passRetained(AUEventQueue())) }
        effectQueues = .allocate(capacity: Self.effectQueueCount)
        for i in 0..<Self.effectQueueCount { (effectQueues + i).initialize(to: .passRetained(
            AUEventQueue(ringCapacity: 256, pendingCapacity: 128))) }
        freezeCores = .allocate(capacity: Self.maxChannels)
        automationRings = .allocate(capacity: Self.automationLaneCount * Self.maxChannels)
        for i in 0..<Self.automationLaneCount * Self.maxChannels { (automationRings + i).initialize(to: .passRetained(AutomationRing())) }
        catalog.host = self
        for i in 0..<Self.maxChannels { (freezeCores + i).initialize(to: .passRetained(FreezeCore(barClock: loops.barClock))) }
        loops.host = self
        loops.devices.probe = { [weak self] in
            guard let self else { return (.init(), .init()) }
            let inp = self.loops.inputEngine
            let input = AudioDeviceState.endpoint(unit: inp.inputUnit, running: inp.isRunning, format: inp.format,
                                                  input: true, error: inp.isRunning ? nil : inp.lastError)
            let e = self.engineStorage
            let output = AudioDeviceState.endpoint(unit: e?.outputNode.audioUnit, running: self.graph.isRunning,
                                                   format: e?.outputNode.outputFormat(forBus: 0), input: false,
                                                   error: self.graph.isRunning ? nil : self.graph.startError)
            return (input, output)
        }
        loops.devices.refresh()
        // Aufnahme der linearen Spuren (v1.20.176): gleicher Eingang wie die Loops.
        loops.inputEngine.linearHub = linear.hub
        loops.extraInputNeed = { [weak self] in self?.linear.isInputNeeded ?? false }
        linear.outputLatencyFrames = { [weak self] in self?.loopOutputLatencyFrames ?? 0 }
        linear.inputRunning = { [weak self] in self?.loops.inputEngine.isRunning ?? false }
        // Eingang steht ohne Meldung (R9e-07): anhalten — danach läuft kein Block mehr —, offene Takes beenden,
        // bei weiterem Bedarf neu starten.
        linear.onInputStalled = { [weak self] in
            guard let self else { return }
            self.diagnostics.event("linearInputStalled")
            self.loops.inputEngine.stop()
            self.linear.inputQuiesced()
            self.loops.updateInputNeeded()
        }
        linear.onDiagnostic = { [weak self] fields in self?.diagnostics.event("linear", fields) }
        loops.extraInputResult = { [weak self] ok in
            guard let self else { return }
            if ok { self.linear.refresh() } else { self.linear.inputLost() }
        }
        linear.onInputNeedChanged = { [weak self] in self?.loops.updateInputNeeded() }
        linear.channelName = { [weak self] id in self?.channel(id)?.name }
        catalog.onChange = { [weak self] in
            self?.onParameterTreeChange?()
            self?.onRoutingChange?()
        }
        GateAudioUnit.register()
        BranchDelayUnit.register()
        AutomationStageUnit.register()
        diagnostics.header = { [weak self] in
            guard let self else { return [:] }
            return self.rackDiagnostics.header(self.diagnosticProbe())
        }
        diagnostics.onRecordingChange = { [weak self] _ in
            guard let self else { return }
            self.updateWatchdog(needed: self.live.values.contains { $0.instrument != nil })
        }
        // Ein ausgelagertes Plug-in hat seinen Prozess verloren (Absturz des AU-Hosts).
        // Nie `queue: .main` (v1.18.20, iMac-Hänger): mit Warteschlange wartet der Absender, bis
        // Main den Block ausgeführt hat. Absender ist die XPC-Warteschlange des Plug-ins — dieselbe,
        // die einem synchronen Aufruf von Main (z. B. `detach` beim Instrumentwechsel) antworten
        // müsste. Beide warten aufeinander. Darum hier sofort zurückkehren, Main bekommt es später.
        invalidationObserver = NotificationCenter.default.addObserver(
            forName: Self.invalidationName, object: nil, queue: nil
        ) { [weak self] note in
            let object = note.object as AnyObject?
            DispatchQueue.main.async { self?.pluginInvalidated(object) }
        }
    }

    deinit {
        // Erst die Engine anhalten: Render-Observer und Loop-Quellen lesen Warteschlangen und
        // Kerne, die danach freigegeben werden (Rack-Block hier, Loop-Kerne mit `loops`).
        graph.stop()
        loops.inputEngine.stop()
        // Steht der Graph nicht nachweislich (Anhalten gescheitert, Fehlerzustand), bleiben die linearen Quellen
        // samt Lese-Thread bis zum Prozessende erhalten: ein Render-Aufruf erreicht nie freigegebenen Speicher
        // (R9f-06). Normalfall: der Graph steht, nichts wird zurückgehalten.
        // Ebenso Loop-Kerne und AU-Warteschlangen: sie werden dann nicht freigegeben (R9g-06).
        let quiet = !(graph.isRunning || graph.faulted != nil)
        if !quiet { Self.quarantine.append(contentsOf: [linear, loops, graph] as [AnyObject]) }
        if let o = invalidationObserver { NotificationCenter.default.removeObserver(o) }
        for l in live.values {
            removeObserver(l)
            for (token, t) in l.effectObserverTokens {
                plugins.removeObserver(t, from: l.effectTokens.firstIndex(of: token).flatMap { l.effects[$0] })
            }
        }
        guard quiet else { return }
        for i in 0..<Self.maxChannels { queues[i].release() }
        queues.deinitialize(count: Self.maxChannels); queues.deallocate()
        for i in 0..<Self.maxChannels { freezeCores[i].release() }
        freezeCores.deinitialize(count: Self.maxChannels); freezeCores.deallocate()
        for i in 0..<Self.automationLaneCount * Self.maxChannels { automationRings[i].release() }
        automationRings.deinitialize(count: Self.automationLaneCount * Self.maxChannels); automationRings.deallocate()
        for i in 0..<Self.effectQueueCount { effectQueues[i].release() }
        effectQueues.deinitialize(count: Self.effectQueueCount); effectQueues.deallocate()
    }

    // MARK: - Abfragen

    var canAddChannel: Bool { channels.count < Self.maxChannels }

    /// Slot-Index für den Tick-Pfad; −1 = kein Kanal (externe MIDI-Ausgabe).
    func route(for channelID: UUID?) -> Int {
        guard let id = channelID, let l = live[id] else { return -1 }
        return l.slot
    }

    func channel(_ id: UUID) -> InstrumentChannelData? { channels.first { $0.id == id } }

    var bounceDevice: AudioDeviceID? { outputDeviceNow }
    var bounceEngine: AVAudioEngine? { graph.masterTapInstalled ? engineStorage : nil }
    func bounceMeter(_ id: UUID) -> LevelMeter? {
        guard let l = live[id], l.hooked, l.tapInstalled else { return nil }
        return l.meter
    }

    /// Pegelmessung eines Kanals (nil, wenn es den Kanal nicht gibt).
    func meter(for id: UUID) -> LevelMeter? { live[id]?.meter }

    struct ComponentInfo: Identifiable, Equatable {
        let ref: PluginRef
        let manufacturer: String
        var category: EffectCategory = .other
        var id: String { "\(ref.type)-\(ref.subType)-\(ref.manufacturer)" }
    }

    /// Installierte AU-Instrumente, nach Hersteller und Name sortiert.
    func availableInstruments() -> [ComponentInfo] { components(types: [kAudioUnitType_MusicDevice]) }
    /// Installierte AU-Effekte (Audio- und MIDI-gesteuerte Effekte).
    func availableEffects() -> [ComponentInfo] {
        components(types: [kAudioUnitType_Effect, kAudioUnitType_MusicEffect])
    }

    private func components(types: [OSType]) -> [ComponentInfo] {
        var out: [ComponentInfo] = []
        // Dasselbe Plug-in kann mehrfach installiert sein (System- und Benutzerordner); das
        // System meldet es dann je Kopie. Geladen wird ohnehin über die Kennung — ein Eintrag.
        var seen = Set<String>()
        for t in types {
            let d = AudioComponentDescription(componentType: t, componentSubType: 0,
                                              componentManufacturer: 0, componentFlags: 0, componentFlagsMask: 0)
            for c in AVAudioUnitComponentManager.shared().components(matching: d) {
                var info = ComponentInfo(ref: PluginRef(description: c.audioComponentDescription, name: c.name),
                                         manufacturer: c.manufacturerName)
                if t != kAudioUnitType_MusicDevice {
                    info.category = .classify(manufacturer: info.ref.manufacturer, subtype: info.ref.subType,
                                              tags: c.allTagNames + c.userTagNames, typeName: c.typeName, name: c.name,
                                              key: info.id)
                }
                if seen.insert(info.id).inserted { out.append(info) }
            }
        }
        return out.sorted { ($0.manufacturer, $0.ref.name) < ($1.manufacturer, $1.ref.name) }
    }

    // MARK: - KI-Assistent (v1.20.70)

    /// Klänge für das unmittelbar folgende `replaceAll` (neues KI-Projekt), dort synchron je Kanal an
    /// den Ladeauftrag übergeben und geleert (R26-02). Nie über einen Main-Durchlauf hinaus gültig.
    var soundsForNextReplace: [UUID: AssistantSound] = [:]
    /// Ergebnis jedes angewandten Klangs (Anzeige im Assistenten).
    let soundReports = PassthroughSubject<AssistantSoundReport, Never>()
    private var installedCache: [ComponentInfo]?

    /// Installierte Instrumente, einmal erfasst; `refresh` liest neu (beim Öffnen des Assistenten).
    func installedInstruments(refresh: Bool = false) -> [ComponentInfo] {
        observeRegistrations()
        if refresh || installedCache == nil { installedCache = availableInstruments() }
        return installedCache ?? []
    }

    /// Werks-Presets des geladenen Instruments eines Kanals.
    func assistantPresetNames(_ id: UUID) -> [String] {
        guard instrumentStatus[id] == .ready, let au = live[id]?.instrument?.auAudioUnit else { return [] }
        return AssistantSoundApplier.presetNames(of: au)
    }

    private var installedEffectsCache: [ComponentInfo]?
    private var registrationObserver: NSObjectProtocol?
    /// Installierte Effekte, wie `installedInstruments`.
    func installedEffects(refresh: Bool = false) -> [ComponentInfo] {
        observeRegistrations()
        if refresh || installedEffectsCache == nil { installedEffectsCache = availableEffects() }
        return installedEffectsCache ?? []
    }
    /// Neu installierte oder entfernte Plug-ins (macOS meldet es): Listen beim nächsten Lesen neu.
    private func observeRegistrations() {
        guard registrationObserver == nil else { return }
        registrationObserver = NotificationCenter.default.addObserver(
            forName: AVAudioUnitComponentManager.registrationsChangedNotification,
            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.installedCache = nil; self?.installedEffectsCache = nil }
        }
    }

    /// Effektkette ersetzen (Assistent): alte Effekte heraus, neue der Reihe nach hinein.
    func replaceEffects(_ refs: [PluginRef], in id: UUID) {
        guard let count = channel(id)?.effects.count else { return }
        for i in stride(from: count - 1, through: 0, by: -1) { removeEffect(at: i, from: id) }
        for ref in refs { addEffect(ref, to: id) }
    }

    /// Klang auf das geladene Instrument eines Kanals — nur, wenn dort genau diese Komponente bereit ist.
    /// false: nicht bereit oder anderes Plug-in (der Aufrufer lädt dann mit dem Klang neu).
    @discardableResult
    /// Belegt einen Kanal für den KI-Assistenten (R27-02). Entscheidend ist die Komponente, nicht
    /// der Ladezustand: dasselbe Plug-in behält seinen gespeicherten Zustand (Kit, Drum-Zuordnung,
    /// Aus-Schalter) und wird nie aus dem zustandslosen Katalogeintrag neu geladen.
    /// - bereit: Klang sofort;
    /// - lädt noch: Klang an genau diesen Ladeauftrag gebunden (ersetzt einen älteren Klangauftrag);
    /// - Laden gescheitert / außer Betrieb: Zustand bleibt, ein Klangauftrag wird als nicht
    ///   angewandt gemeldet.
    /// Anderes Plug-in (oder keins): laden wie bisher, Klang an den neuen Auftrag gebunden.
    func assignAssistantInstrument(_ ref: PluginRef, sound: AssistantSound, to id: UUID) {
        guard let current = channel(id)?.instrument, current.componentKey == ref.componentKey, let l = live[id] else {
            setInstrument(ref, for: id, sound: sound.isEmpty ? nil : sound)
            return
        }
        switch instrumentStatus[id] {
        case .ready?:
            _ = applyAssistantSound(sound, component: ref.componentKey, to: id)
        case .loading? where l.instrumentRequest != nil:
            if !sound.isEmpty { l.pendingSound = sound }
        default:
            guard !sound.isEmpty else { return }
            var report = AssistantSoundReport(channel: channel(id)?.name ?? "")
            report.token = sound.token
            report.instrumentUnavailable = true
            soundReports.send(report)
        }
    }

    func applyAssistantSound(_ sound: AssistantSound, component: String, to id: UUID) -> Bool {
        guard instrumentStatus[id] == .ready, channel(id)?.instrument?.componentKey == component,
              let unit = live[id]?.instrument else { return false }
        guard !sound.isEmpty else { return true }
        // Klangwechsel unter Read bekommt eine eigene AU-Belegung, einschließlich SysEx.
        if parameterHands.owns(unit), var ref = channel(id)?.instrument {
            ref.state = parameterHands.capture(unit)
            setInstrument(ref, for: id, sound: sound)
            return true
        }
        soundWillChange(id)                            // eingefroren/friert ein: auftauen, ruhend: wecken
        if sound.sysex != nil { deliverCatalogSound(sound, to: id); return true }   // Bericht nach der Zustellung
        var report = Self.applySound(sound, to: unit, channel: channel(id)?.name ?? "")
        keepState(of: unit, in: id)
        soundReports.send(report)
        onProjectChange?()
        return true
    }

    // MARK: - Klang aus dem Katalog (v1.20.75)

    /// Klang ohne SysEx anwenden (Main): zuerst ein Plug-in-Zustand aus dem Katalog (v1.20.148), dann
    /// Preset und Parameter. Der Bericht nennt den Katalogklang oder meldet ihn als gescheitert.
    static func applySound(_ sound: AssistantSound, to unit: AVAudioUnit, channel: String) -> AssistantSoundReport {
        var stateOK = true
        if let state = sound.pluginState { stateOK = PluginLifecycle.applyPluginState(state, to: unit) }
        let cardinalOK = sound.cardinal.map { PluginLifecycle.applyCardinalPatch($0.json, to: unit) }
        var rest = sound
        rest.pluginState = nil; rest.catalogName = nil; rest.cardinal = nil
        var report = rest.isEmpty ? AssistantSoundReport(channel: channel)
                                  : AssistantSoundApplier.apply(rest, to: unit.auAudioUnit, channel: channel)
        if sound.pluginState != nil, let name = sound.catalogName {
            if stateOK { report.catalogSound = name } else { report.failedCatalogSound = name }
        }
        report.cardinalPatch = cardinalOK
        report.token = sound.token
        return report
    }

    /// Wartezeit auf die Zustellung im Renderweg (Schritte à 20 ms) und danach für das Plug-in,
    /// das Paket zu verarbeiten, bevor sein Zustand gesichert wird.
    static let sysExPollSteps = 150
    static let sysExSettle: TimeInterval = 0.3

    /// Schickt das SysEx-Paket eines Katalogklangs an das bereite Instrument und wendet danach die
    /// übrigen Teile des Klangs an (Parameter nach dem Paket, sonst überschreibt es sie). Bericht und
    /// gesicherter Zustand erst, wenn das Paket im Renderweg ankam; gilt nur für diese Belegung.
    private func deliverCatalogSound(_ sound: AssistantSound, to id: UUID) {
        guard let l = live[id], l.instrument != nil, let data = sound.sysex else { return }
        let q = queue(l.slot)
        let generation = l.instrumentGeneration
        let name = sound.catalogName ?? "?"
        var report = AssistantSoundReport(channel: channel(id)?.name ?? "")
        report.token = sound.token
        guard let ticket = q.offerSysEx([UInt8](data)) else {
            report.failedCatalogSound = name
            soundReports.send(report)
            return
        }
        l.preparingSysEx = true
        let current: () -> AVAudioUnit? = { [weak self, weak l] in
            guard let self, let l, self.live[id] === l, l.instrumentGeneration == generation else { return nil }
            return l.instrument
        }
        func finish(_ delivered: Bool) {
            guard let unit = current() else { return }
            guard delivered else {
                l.preparingSysEx = false
                onRoutingChange?()
                report.failedCatalogSound = name
                soundReports.send(report)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.sysExSettle) { [weak self] in
                guard let self, let unit = current() else { return }
                var rest = sound
                rest.sysex = nil; rest.catalogName = nil
                if !rest.isEmpty {
                    report = AssistantSoundApplier.apply(rest, to: unit.auAudioUnit, channel: report.channel)
                    report.token = sound.token
                }
                // Klang hat sich jetzt geändert (SysEx + Parameter): ein inzwischen begonnenes
                // Einfrieren bricht ab, ein Take taut auf (R29b-05).
                self.soundWillChange(id)
                l.preparingSysEx = false
                report.catalogSound = name
                self.keepState(of: unit, in: id)
                self.soundReports.send(report)
                self.onRoutingChange?()
                self.onProjectChange?()
            }
        }
        func poll(_ left: Int) {
            // Nach der Wartezeit (kein Renderdurchlauf: Engine steht, Instrument weg) zurückziehen.
            switch left > 0 ? q.sysExState(ticket) : q.withdrawSysEx(ticket) {
            case .delivered: finish(true)
            case .dropped, .idle: finish(false)
            case .pending: DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { poll(max(0, left - 1)) }
            }
        }
        poll(Self.sysExPollSteps)
    }

    /// Klang aus dem Katalog auf einen Instrumentenkanal (Klangsuche): auf das geladene Plug-in, wenn
    /// es das richtige ist, sonst lädt der Kanal dieses Plug-in mit dem Klang. Liefert die Kennung
    /// des Berichts (`soundReports`), nil wenn das Plug-in nicht installiert ist.
    @discardableResult
    func loadCatalogSound(_ s: CatalogSound, data: Data, into id: UUID) -> UUID? {
        guard let key = s.componentKey, live[id] != nil, channel(id)?.source.isInstrument == true,
              channel(id)?.auxInput == nil else { return nil }
        var sound = AssistantSound()
        sound.setCatalog(s, data: data)
        if applyAssistantSound(sound, component: key, to: id) { return sound.token }
        guard let info = installedInstruments().first(where: { $0.ref.componentKey == key }) else { return nil }
        var ref = info.ref
        ref.state = nil; ref.instance = nil
        setInstrument(ref, for: id, sound: sound)
        return sound.token
    }

    #if DEBUG
    /// KI-Klang des laufenden Ladeauftrags eines Kanals (Tests, R26-02).
    func _pendingSound(_ id: UUID) -> AssistantSound? { live[id]?.pendingSound }
    #endif

    /// Angewandten Klang ins Modell: ein Wiederanlauf nach Absturz stellt ihn wieder her (R26-02).
    private func keepState(of unit: AVAudioUnit, in id: UUID) {
        guard let i = channels.firstIndex(where: { $0.id == id }), let s = parameterHands.capture(unit) else { return }
        channels[i].instrument?.state = s
    }

    // MARK: - Parameter (Fassade über `ParameterCatalog`, v1.18.0)

    typealias ParameterInfo = ParameterCatalog.Info
    typealias ParameterSource = ParameterCatalog.Source

    func parameters(for id: UUID) -> [ParameterInfo] { catalog.parameters(for: id) }
    func effectParameters(for id: UUID, at index: Int) -> [ParameterInfo] {
        catalog.effectParameters(for: id, at: index)
    }
    func parameterRange(_ address: UInt64, in id: UUID) -> (min: Float, max: Float)? {
        catalog.parameterRange(address, in: id)
    }
    func parameterSources(for id: UUID) -> [ParameterSource] { catalog.sources(for: id) }
    func parameters(for id: UUID, source: ParameterSource) -> [ParameterInfo] {
        catalog.parameters(for: id, source: source)
    }
    static func parameterRef(_ p: ParameterInfo, of source: ParameterSource) -> ParameterRef {
        ParameterCatalog.ref(p, of: source)
    }
    func parameterSource(of ref: ParameterRef, in id: UUID) -> ParameterSource? { catalog.source(of: ref, in: id) }

    /// Aktueller Wert eines Plug-in-Parameters, normiert 0 … 1 im Bereich des Katalogs (Startwert und Handwert einer
    /// neuen Hüllkurve, v1.20.251). nil, wenn das Ziel nicht auflöst.
    func parameterValue(_ ref: ParameterRef, in id: UUID) -> Double? {
        guard let t = catalog.resolve(ref, in: id), t.max > t.min else { return nil }
        let unit: AVAudioUnit?
        if t.queue >= 0 {
            guard let src = catalog.source(of: ref, in: id), let i = src.effectIndex else { return nil }
            let fx = catalogEffects(id)
            unit = fx.indices.contains(i) ? fx[i].unit : nil
        } else {
            unit = live[id]?.instrument
        }
        guard let unit, ref.component != nil, ref.effect == nil || ref.effectInstance != nil,
              let info = parameterInfo(id, ref: ref, queue: t.queue, address: t.address), info.readable, info.independent,
              let p = unit.auAudioUnit.parameterTree?.parameter(withAddress: t.address) else { return nil }
        let value = parameterHands.hand(unit, address: t.address) ?? p.value
        guard value.isFinite, (t.max - t.min).isFinite else { return nil }
        return Double(max(0, min(1, (value - t.min) / (t.max - t.min))))
    }

    /// Geladene Plug-ins eines Kanals mit Parameterbaum für Learn (v1.20.108).
    func learnSources(_ id: UUID) -> [ParameterLearn.Source] {
        guard let l = live[id] else { return [] }
        return parameterSources(for: id).compactMap { src in
            guard src.ready else { return nil }
            let unit = src.effectIndex.map { l.effects.indices.contains($0) ? l.effects[$0] : nil } ?? l.instrument
            guard let unit else { return nil }
            return ParameterLearn.Source(source: src, tree: unit.auAudioUnit.parameterTree,
                                         parameters: parameters(for: id, source: src), unit: ObjectIdentifier(unit))
        }
    }

    /// Ist irgendein Editor eines Plug-ins dieses Kanals offen?
    func anyEditorOpen(_ id: UUID) -> Bool {
        guard let l = live[id] else { return false }
        if plugins.window(.instrument(id))?.isVisible == true { return true }
        return l.effectTokens.contains { plugins.window(.effect($0))?.isVisible == true }
    }
    func bindEffectInstance(_ ref: ParameterRef, in id: UUID) -> ParameterRef { catalog.bindEffectInstance(ref, in: id) }
    func resolveParameter(_ ref: ParameterRef, in id: UUID) -> ParameterTarget? { catalog.resolve(ref, in: id) }

    /// Kennung des geladenen Instruments eines Kanals (für neue Parameterbindungen).
    func readyInstrumentKey(_ id: UUID) -> String? {
        instrumentStatus[id] == .ready ? channel(id)?.instrument?.componentKey : nil
    }

    // MARK: - Kanäle

    @discardableResult
    func addChannel(name: String, id: UUID? = nil) -> UUID? {
        guard canAddChannel, id.map({ channel($0) == nil }) ?? true, let slot = freeSlots.popLast() else { return nil }
        var data = InstrumentChannelData(name: name)
        if let id { data.id = id }
        install(data, slot: slot)
        channels.append(data)
        onRoutingChange?(); onProjectChange?()
        return data.id
    }

    func removeChannel(_ id: UUID, preserveTrackOutputs: Bool = false) {
        HangWatchdog.mark("Kanal entfernen: \(channel(id)?.name ?? "?")"); defer { HangWatchdog.mark("Kanal entfernen fertig") }
        // Durchgänge und Griffe, die mit dem Kanal bzw. Bus wegfallen, vorher abschließen (R23-03).
        if let c = channel(id) {
            let senders = channels.filter { $0.sends.contains { $0.bus == id } }.map { ($0.id, AutomationTarget.send(bus: id)) }
            onAutomationTargetsEnding?(senders, true, nil)
            onAutomationTargetsEnding?(c.mixerTargets.map { (id, $0) }, false, nil)
        }
        let parent = channel(id)?.auxInput?.channel
        // Bus: das Ablösen trennt die Sends aller Kanäle, die auf ihn senden.
        let senders = channels.filter { $0.sends.contains { $0.bus == id } }.map(\.id)
        let pause = channels.contains { $0.out == id } || (parent.map { rendersInHelperProcess($0) } ?? false)
            || senders.contains { rendersInHelperProcess($0) }
        graph.paused(if: pause) { removeChannelNow(id, preserveTrackOutputs: preserveTrackOutputs) }
    }

    private func removeChannelNow(_ id: UUID, preserveTrackOutputs: Bool) {
        guard let idx = channels.firstIndex(where: { $0.id == id }) else { return }
        // Vor dem Ablösen auch bei gleichzeitigen Sends den Hauptweg wieder zur Summe führen.
        for source in channels.filter({ $0.out == id }) {
            mutate(source.id) {
                $0.out = nil
                $0.sends.removeAll { $0.bus == id }
            }
        }
        uninstall(id)
        channels.remove(at: idx)
        // Bus gelöscht (v1.20.158): Sends dorthin entfallen (Verbindungen trennte das Ablösen).
        for i in channels.indices where channels[i].sends.contains(where: { $0.bus == id }) {
            channels[i].sends.removeAll { $0.bus == id }
            if live[channels[i].id]?.preSend != nil { syncSends(channels[i].id) }   // Stufe ohne Pre-Send weg
        }
        // Stufe eines Senders, dessen Quellbuch den Bus nicht mehr führte (R24-02): sie geht mit.
        for (sid, s) in live {
            guard let st = s.sendStages[id] else { continue }
            s.sendStages[id] = nil
            s.retiringStages.append((id, st.node, st.lane))
            if s.hooked { syncSends(sid) } else { finishSendRewire(s) }   // Fan-out zuerst neu, dann lösen
        }
        reconcileAux()           // ein doppelter Aux kann nachrücken, Aux des Kanals verlieren den Eingang
        applyMixToAll()          // war es der letzte Solo-Kanal, werden die übrigen wieder hörbar
        if faderDisplayTimer != nil { refreshFaderDisplays() }   // Stufen der Sender auf den Bus sind weg (R23-07)
        if !preserveTrackOutputs { onChannelRemoved?(id) }
        onRoutingChange?(); onProjectChange?()
        updateEngineRunning()
    }

    /// Legt eine Kopie des Kanals an: gleiches Instrument samt aktuellem Klang, gleiche
    /// Effekte und Einstellungen, eigene Plug-in-Instanzen. Spuren bleiben beim Original.
    @discardableResult
    func duplicateChannel(_ id: UUID, name: String) -> UUID? {
        // Aux nicht duplizierbar (ein Aux je Bus, v1.19.0); die Kopie eines Instrumentenkanals
        // bekommt keine Aux.
        guard canAddChannel, channel(id)?.source.isAux == false else { return nil }
        captureStates()
        guard var copy = channel(id), let slot = freeSlots.popLast() else { return nil }
        copy.looperPedal = nil
        copy.id = UUID(); copy.name = name; copy.isSoloed = false
        copy.controls = copy.controls.map { var m = $0; m.id = UUID(); return m }   // Kopien mit eigener Identität (Codex 166-2)
        channels.append(copy)                             // vor dem Anschluss: der liest die Sends (v1.20.162)
        install(copy, slot: slot, holdHook: true)
        if copy.audioLoop != nil {
            loops.copyMaterial(from: id, to: copy.id)
            if loops.assets[id] != nil && loops.assets[copy.id] == nil {
                removeChannel(copy.id)
                return nil
            }
        }
        if let ref = copy.instrument { loadInstrument(ref, into: copy.id) }
        for (i, ref) in copy.effects.enumerated() { loadEffect(ref, into: copy.id, at: i) }
        onRoutingChange?(); onProjectChange?()
        return copy.id
    }

    func setMasterVolume(_ v: Float) {
        let clamped = max(0, min(Self.maxGain, v))
        guard clamped != masterVolume else { return }
        masterVolume = clamped
        applyMasterVolume()
        onProjectChange?()
    }

    private func applyMasterVolume() { graph.applyMasterVolume(masterVolume) }

    /// Ersetzt das gesamte Rack (Laden / Neues Projekt). Lädt alle Plug-ins neu.
    func replaceAll(_ new: [InstrumentChannelData], masterVolume master: Float = 1) {
        linear.newDocument()                               // Takes des alten Dokuments landen nicht im neuen (R9d-03)
        let sounds = soundsForNextReplace
        soundsForNextReplace = [:]
        masterVolume = max(0, min(Self.maxGain, master))
        applyMasterVolume()
        highlightedChannel = nil
        // Quellen vor den Bussen lösen, damit kein Hauptausgang auf einen abgelösten Eingang zeigt.
        for id in live.compactMap({ $0.value.busInput == nil ? $0.key : nil }) { uninstall(id) }
        for id in Array(live.keys) { uninstall(id) }
        channels = []
        var accepted: [InstrumentChannelData] = []
        for var data in new.prefix(Self.maxChannels) {
            guard let slot = freeSlots.popLast() else { break }
            data.clampToValidRanges()
            data.effects = Array(data.effects.prefix(Self.maxEffectsPerChannel))
            // Effekt-Instanzen: fehlende (ältere Dateien) und doppelte neu vergeben.
            var seen = Set<UUID>()
            for i in data.effects.indices {
                if let inst = data.effects[i].instance, seen.insert(inst).inserted { continue }
                let fresh = UUID(); data.effects[i].instance = fresh; seen.insert(fresh)
            }
            install(data, slot: slot, holdHook: true)
            accepted.append(data)
        }
        // Sends nur auf vorhandene Busse (v1.20.158); verdrahtet erst jetzt, da alle Busse leben.
        let busIDs = Set(accepted.filter { $0.source.isBus }.map(\.id))
        for i in accepted.indices {
            accepted[i].sends.removeAll { !busIDs.contains($0.bus) }
            if let bus = accepted[i].out, accepted[i].source.isBus || !busIDs.contains(bus) { accepted[i].out = nil }
        }
        channels = accepted
        syncAllSends()
        applyMixToAll()
        reconcileAux()
        applyMixToAll()
        PluginLifecycle.loadLog.notice("""
            project channels=\(accepted.count) instruments=\(accepted.filter { $0.instrument != nil }.count) \
            effects=\(accepted.reduce(0) { $0 + $1.effects.count })
            """)
        // Kanal für Kanal (v1.20.155): Instrument, dann seine Effekte; der Kanal hängt erst danach an
        // der Summe (`holdHook`). Der Hilfsprozess lädt der Reihe nach (v1.20.151).
        for data in accepted {
            if let ref = data.instrument { loadInstrument(ref, into: data.id, sound: sounds[data.id]) }
            for (i, ref) in data.effects.enumerated() { loadEffect(ref, into: data.id, at: i) }
        }
        onRoutingChange?()
        updateEngineRunning()
    }

    /// `holdHook`: Kanal erst nach seiner geladenen Kette an die Summe (v1.20.155; Laden, Duplizieren).
    private func install(_ data: InstrumentChannelData, slot: Int, holdHook: Bool = false) {
        let l = Live(slot: slot)
        l.holdHook = holdHook && data.instrument != nil && !data.effects.isEmpty
        l.effects      = Array(repeating: nil, count: data.effects.count)
        l.effectTokens = data.effects.map { _ in UUID() }
        live[data.id] = l
        instrumentStatus[data.id] = data.instrument == nil ? .empty : .loading
        effectStatus[data.id]     = data.effects.map { _ in .loading }
        let q = queue(slot)
        q.prefault()                                      // Puffer des Kanals real belegen (Main)
        q.setActive(false); q.invalidate(); q.beginOccupancy()
        // Loop-Kern folgt derselben Belegung.
        loops.occupy(slot: slot, epoch: q.occupancyEpoch, loop: data.audioLoop.map { (data.id, $0) })
        if let e = engine() {
            e.attach(l.gain); e.attach(l.mixer)
            if data.source.isBus { let m = AVAudioMixerNode(); e.attach(m); l.busInput = m }
            if wantsAutoStage(data) { attachAutoStage(l, data: data) }    // Automation (v1.20.240) schon beim Laden
            wireFader(l)
            hook(l)                                           // setzt die Pegelanzeige, sobald angeschlossen
            if l.busInput != nil { rewire(l) }                // Summierer → Effekte → Gain (v1.20.158)
        }
        Self.apply(data.eq, to: l.gain)
        applyMix(data, to: l)
        if let settings = data.audioLoop {
            // Slice-Spur (v1.20.32): Step-Spuren mit diesem Kanal als Ausgang liefern Noten.
            q.setActive(true)
            installLoopSource(l)
            installingChannel = data.id                       // Stufe ist nach `data` gebaut (R74-07, R19-06)
            loops.configure(data.id, settings)
            installingChannel = nil
        }
        if let settings = data.audioLinear {
            installLinearSource(l)
            linear.occupy(data.id, slot: slot, settings: settings)
            configureLinearGate(l, id: data.id, settings.gate, syncStage: false)   // Stufe schon nach `data` gebaut
        }
    }

    private func uninstall(_ id: UUID) {
        guard let l = live.removeValue(forKey: id) else { return }
        sleepingChannels.remove(id); lastSound[id] = nil
        if l.frozen || l.freezeNode != nil { clearFreeze(l, id: id, rewire: false) }
        if let n = l.freezeNode, let e = engineStorage { e.detach(n); l.freezeNode = nil }
        auxRouting.dropLinks(parent: id)
        auxRouting.forget(id)
        l.instrumentRequest = nil
        let q = queue(l.slot)
        q.setActive(false); q.invalidate(); q.beginOccupancy()
        removeObserver(l)
        for token in l.effectTokens {
            releaseEffectQueue(l, token: token); plugins.closeEditor(.effect(token))
            finishEffectLoad(token, ok: false)          // laufender Transfer bricht ab (R3-05)
        }
        plugins.closeEditor(.instrument(id))
        removeMeterTap(l)
        loops.vacate(id, slot: l.slot, epoch: q.occupancyEpoch)
        linear.vacate(id)
        // Sends (v1.20.158): Ablösen eines Knotens, der Ziel oder Quelle einer Mehrfachverbindung ist,
        // ließ AVAudioEngine abstürzen (UpdateGraphAfterReconfig, gemessen). Erst sauber trennen.
        // Der Kanal ist schon aus `live` genommen (v1.20.159: bis dahin fand `detachSends` den Bus nicht
        // mehr, die Sends blieben an einem abgelösten Knoten hängen) — der Summierer kommt mit.
        if let input = l.busInput { detachSends(to: id, input: input) }
        if !l.sendBusses.isEmpty, graph.faulted == nil {
            _ = graph.disconnectOutput(l.mixer); l.hooked = false; l.sendBusses = [:]
        }
        if let p = l.preSend, graph.faulted == nil { _ = graph.disconnectOutput(p); l.preBusses = [:] }
        for n in l.sendStages.values.map(\.node) + l.retiringStages.map(\.node) where graph.faulted == nil {
            if graph.disconnectOutput(n) { graph.detach(n) }
        }
        l.sendStages = [:]; l.retiringStages = []
        // Trockene Stufe (v1.20.238): kein Mehrfachziel darf beim Ablösen noch auf sie zeigen.
        if let d = l.dryDelay, graph.faulted == nil {
            if l.hooked { _ = graph.disconnectOutput(l.mixer); l.hooked = false }
            if graph.disconnectOutput(d) { graph.detach(d) }
            l.dryDelay = nil
        }
        if let a = l.autoStage, graph.faulted == nil {
            if graph.disconnectOutput(a) { l.autoStage = nil; graph.detach(a) }
        }
        if let e = engineStorage {
            // Plug-ins zuerst über die Fehlergrenze; scheitert eines, ist der Graph außer Betrieb
            // und die gespeicherte Engine `e` wird nicht mehr angefasst (Codex R38-R3-01).
            let plugins = ([l.instrument] + l.effects).compactMap { $0 }
            if plugins.allSatisfy({ graph.detach($0) }) {
                if let n = l.source { e.detach(n) }
                if let n = l.linearNode { e.detach(n) }
                if let n = l.gatePre { e.detach(n) }
                if let n = l.gatePost { e.detach(n) }
                if let n = l.rateStage { e.detach(n) }
                if let n = l.branchDelay { e.detach(n) }
                if let n = l.busInput { e.detach(n) }          // trennt auch die Sends dorthin
                if let n = l.preSend { e.detach(n) }
                e.detach(l.gain); e.detach(l.mixer)
            }
        }
        for other in live.values { other.sendBusses[id] = nil; other.preBusses[id] = nil }
        instrumentStatus[id] = nil
        effectStatus[id] = nil
        freeSlots.append(l.slot)
    }

    // MARK: - Kanal-Eigenschaften

    func rename(_ id: UUID, to name: String) {
        mutate(id) { $0.name = name }
    }
    func setVolume(_ id: UUID, _ v: Float) {
        // Automation (v1.20.241): während des Arrangements nimmt die Engine den Faderzug als Übersteuerung bzw.
        // Aufnahme; der Handwert bleibt (Stephan 08.12.2026).
        if faderInterceptor?(id, .volume, max(0, min(Self.maxGain, v))) == true { return }
        mutate(id) { $0.volume = max(0, min(Self.maxGain, v)) }
    }
    /// Engine: Faderzug während der Automation abfangen (true = übernommen).
    /// Ziel `.volume` (Gain wie der Fader) oder `.pan` (−1 … 1, v1.20.243).
    var faderInterceptor: ((UUID, AutomationTarget, Float) -> Bool)?
    /// Engine: Fader bzw. Panoramaknopf angefasst/losgelassen.
    /// Rückgabe beim Anfassen: true, wenn die Automation den Griff übernommen hat.
    var onFaderTouch: ((UUID, AutomationTarget, Bool) -> Bool)?
    @discardableResult func faderTouched(_ id: UUID, began: Bool) -> Bool { onFaderTouch?(id, .volume, began) ?? false }
    @discardableResult func panTouched(_ id: UUID, began: Bool) -> Bool { onFaderTouch?(id, .pan, began) ?? false }
    @discardableResult func sendTouched(_ id: UUID, bus: UUID, began: Bool) -> Bool { onFaderTouch?(id, .send(bus: bus), began) ?? false }

    /// Übersteuerung der Automationsstufe (nil = loslassen). Lautstärke als Gain wie der Fader, Panorama −1 … 1.
    func setAutomationTouch(_ id: UUID, target: AutomationTarget = .volume, value: Float?) {
        guard let l = live[id], let r = stageRing(l, target) else { return }
        if let value {
            let v: Float
            switch target {
            case .volume: v = Self.mixerVolume(value)
            case .pan: v = max(-1, min(1, value))
            default: v = max(0, min(Self.maxSendLevel, value))
            }
            r.touchValue.store(v.bitPattern, ordering: .relaxed)
            r.touching.store(true, ordering: .releasing)
        } else {
            r.touching.store(false, ordering: .releasing)
        }
    }

    /// Wert, den die Automationsstufe gerade anwendet (nil ohne Stufe): Gain wie der Fader bzw. Panorama.
    func automationValue(_ id: UUID, target: AutomationTarget) -> Float? {
        if let b = target.sendBus {
            guard let st = live[id]?.sendStages[b]?.node.auAudioUnit as? AutomationStageUnit else { return nil }
            return Float(bitPattern: st.current.load(ordering: .relaxed))
        }
        guard let st = live[id]?.autoStage?.auAudioUnit as? AutomationStageUnit else { return nil }
        switch target {
        case .volume: return Float(bitPattern: st.current.load(ordering: .relaxed)) * Self.maxGain
        case .pan: return Float(bitPattern: st.currentPan.load(ordering: .relaxed))
        default: return nil
        }
    }

    // MARK: Faderanzeige während der Automation (v1.20.241)

    /// Je Kanal ein eigenes Anzeigeobjekt: nur der Fader dieses Kanals zeichnet neu.
    final class FaderDisplay: ObservableObject {
        @Published var gain: Float?; @Published var pan: Float?
        /// Send-Pegel je Bus (v1.20.247).
        @Published var sends: [UUID: Float] = [:]
    }
    private var faderDisplays: [UUID: FaderDisplay] = [:]
    func faderDisplay(_ id: UUID) -> FaderDisplay {
        if let d = faderDisplays[id] { return d }
        let d = FaderDisplay(); faderDisplays[id] = d; return d
    }
    private var faderDisplayTimer: Timer?
    /// 20 Hz während der Wiedergabe, solange ein Kanal eine Automationsstufe hat.
    private func updateFaderDisplayTimer() {
        let want = transportRunning && live.values.contains { $0.autoStage != nil || !$0.sendStages.isEmpty }
        if want, faderDisplayTimer == nil {
            let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshFaderDisplays() }
            }
            RunLoop.main.add(t, forMode: .common)
            faderDisplayTimer = t
        } else if !want, let t = faderDisplayTimer {
            t.invalidate(); faderDisplayTimer = nil
            for d in faderDisplays.values {
                if d.gain != nil { d.gain = nil }
                if d.pan != nil { d.pan = nil }
                if !d.sends.isEmpty { d.sends = [:] }
            }
        }
    }
    /// Alle Kanäle, auch ohne Stufe: fällt eine Stufe weg, verschwindet ihr Anzeigewert sofort (R23-07) — der Regler
    /// zeigt und zieht dann vom Handwert.
    private func refreshFaderDisplays() {
        for (id, l) in live {
            guard l.autoStage != nil || !l.sendStages.isEmpty else {
                if let d = faderDisplays[id] {
                    if d.gain != nil { d.gain = nil }
                    if d.pan != nil { d.pan = nil }
                    if !d.sends.isEmpty { d.sends = [:] }
                }
                continue
            }
            let d = faderDisplay(id)
            if let g = automationValue(id, target: .volume), let p = automationValue(id, target: .pan) {
                if d.gain.map({ abs($0 - g) > 0.0005 }) ?? true { d.gain = g }
                if d.pan.map({ abs($0 - p) > 0.002 }) ?? true { d.pan = p }
            } else {
                if d.gain != nil { d.gain = nil }
                if d.pan != nil { d.pan = nil }
            }
            var sends: [UUID: Float] = [:]
            for b in l.sendStages.keys { sends[b] = automationValue(id, target: .send(bus: b)) }
            let stale = sends.count != d.sends.count
                || sends.contains { b, v in d.sends[b].map { abs($0 - v) > 0.0005 } ?? true }
            if stale { d.sends = sends }
        }
    }
    func setPan(_ id: UUID, _ p: Float) {
        if faderInterceptor?(id, .pan, max(-1, min(1, p))) == true { return }   // Automation (v1.20.243)
        mutate(id) { $0.pan = max(-1, min(1, p)) }
    }
    func setMuted(_ id: UUID, _ m: Bool)   { mutate(id) { $0.isMuted = m } }
    func setSoloed(_ id: UUID, _ on: Bool) { mutate(id) { $0.isSoloed = on } }

    // MARK: Kanal-EQ (v1.18.11) — Schreibweg Rack, kein Undo (wie Pegel/Pan)

    func setEQ(_ eq: ChannelEQ, for id: UUID) {
        var e = eq; e.clamp()
        mutate(id) { $0.eq = e }
    }
    func setEQOn(_ on: Bool, for id: UUID) { mutate(id) { $0.eq.isOn = on } }
    func setEQBandOn(_ on: Bool, band index: Int, for id: UUID) {
        guard ChannelEQ.defaultBands.indices.contains(index) else { return }
        mutate(id) { $0.eq.bands[index].isOn = on }
    }

    /// Setzt die Stufen des EQ in die Gain-Stufe eines Kanals (Main). Nur geänderte Werte
    /// werden geschrieben; der Fader (`globalGain`) bleibt unberührt.
    static func apply(_ eq: ChannelEQ, to unit: AVAudioUnitEQ) {
        for (b, u) in zip(unit.bands, eq.unitBands) {
            if u.bypass { if !b.bypass { b.bypass = true }; continue }
            if b.filterType != u.type { b.filterType = u.type }
            if b.frequency != u.frequency { b.frequency = u.frequency }
            if b.gain != u.gain { b.gain = u.gain }
            if b.bandwidth != u.bandwidth { b.bandwidth = u.bandwidth }
            if b.bypass { b.bypass = false }
        }
    }

    private func mutate(_ id: UUID, _ change: (inout InstrumentChannelData) -> Void) {
        guard let idx = channels.firstIndex(where: { $0.id == id }) else { return }
        var data = channels[idx]
        change(&data)
        guard data != channels[idx] else { return }
        let soloChanged = data.isSoloed != channels[idx].isSoloed
        let eqChanged = data.eq != channels[idx].eq
        let sendTargets = data.out != channels[idx].out || data.sends.map(\.bus) != channels[idx].sends.map(\.bus)
            || data.sends.map(\.pre) != channels[idx].sends.map(\.pre)        // Pre/Post baut um (v1.20.159)
        let sendLevels = data.sends != channels[idx].sends
        let assignmentsChanged = data.controls != channels[idx].controls
        let automationChanged = data.automation != channels[idx].automation
        // Alle Ziele mit Hüllkurve, auch Plug-in-Parameter (v1.20.251): jede Änderung ist ein Schnitt.
        let changedTargets = (data.mixerTargets + channels[idx].mixerTargets
                              + data.automation.map(\.target) + channels[idx].automation.map(\.target))
            .filter { data.automationLane($0) != channels[idx].automationLane($0) }
        channels[idx] = data
        if assignmentsChanged, !automationChanged, data.automation.contains(where: { $0.target.isParameter }) {
            onAutomationChange?()
        }
        if automationChanged, let l = live[id] {
            automationRevision &+= 1
            for t in changedTargets { automationRevisions[AutomationKey(id, t), default: 0] &+= 1 }
            for (t, k) in stagedLanes(l) {
                automationRing(l.slot, lane: k).enabled.store(data.automationLane(t)?.enabled ?? false, ordering: .releasing)
            }
            // Ein-/Ausbau der Stufe nur im Stillstand (R18-05); im Lauf bleibt der bisherige Weg bis zum Stopp.
            if !transportRunning {
                syncAutoStage(l, id: id)
                if !sendTargets, sendStagesDiffer(l, data) { syncSends(id) }
            }
            onAutomationChange?()
            onAutomationLaneChange?(id)
        }
        if eqChanged, let l = live[id] { Self.apply(data.eq, to: l.gain) }
        // Sends (v1.20.158): neue Ziele verdrahten, sonst nur Pegel; Solo hängt an den Zielen.
        if sendTargets { syncSends(id) } else if sendLevels, let l = live[id] { applySendLevels(l) }
        if sendTargets { applyMixToAll(); onProjectChange?(); return }
        if let a = data.audioLoop { loops.settingsChanged(id, a) }
        if let a = data.audioLinear {
            linear.settingsChanged(id, a)
            if let l = live[id] { configureLinearGate(l, id: id, a.gate) }
        }
        // Solo eines Kanals ändert, was alle anderen hören lassen.
        if soloChanged { applyMixToAll() } else if let l = live[id] { applyMix(data, to: l) }
        onProjectChange?()
    }

    /// Hörbar ist ein Kanal, wenn er nicht stumm ist und — sobald irgendein Kanal auf Solo
    /// steht — selbst auf Solo steht.
    private func applyMix(_ data: InstrumentChannelData, to l: Live) {
        let anySolo = channels.contains { $0.isSoloed }
        let audible = !data.isMuted && (!anySolo || soloed(data))
        // Fader in der Mischstufe, nicht in der Gain-Stufe (v1.20.79, Stephan: „Wenn ich die Regler
        // der Channel Strips bewege knackst es“): `AVAudioUnitEQ.globalGain` springt von einer Probe
        // zur nächsten, `AVAudioMixerNode.outputVolume` gleitet über rund 20 ms. Die Gain-Stufe hält
        // fest +6 dB Reserve, die Mischstufe bekommt Fader ÷ maxGain (≤ 1). Stumm/Solo gleiten mit.
        if l.gain.globalGain != Self.maxGainDecibels { l.gain.globalGain = Self.maxGainDecibels }
        if l.autoStage != nil {
            // Automation (v1.20.240): die Stufe trägt den Fader (Handwert oder Kurve), der Mixer nur Stumm/Solo.
            // Panorama ebenso in der Stufe (v1.20.243), der Mixer steht in der Mitte.
            automationRing(l.slot, lane: 0).hand.store(Self.mixerVolume(data.volume).bitPattern, ordering: .relaxed)
            automationRing(l.slot, lane: 1).hand.store(data.pan.bitPattern, ordering: .relaxed)
            l.mixer.outputVolume = audible ? 1 : 0
            l.mixer.pan = 0
        } else {
            l.mixer.outputVolume = audible ? Self.mixerVolume(data.volume) : 0
            l.mixer.pan = data.pan
        }
        // Pre-Sends (v1.20.159): unabhängig vom Fader, aber stumm mit Mute und Solo (wie Logic).
        if let p = l.preSend { let v: Float = audible ? 1 : 0; if p.outputVolume != v { p.outputVolume = v } }
    }

    /// Hörbarkeit eines Kanals wie in der Mischung (Stumm, Solo mit Bussen) — Export (10b-04).
    func isAudible(_ data: InstrumentChannelData) -> Bool {
        let anySolo = channels.contains { $0.isSoloed }
        return !data.isMuted && (!anySolo || soloed(data))
    }

    /// Solo mit Bussen (v1.20.158, wie Logic): ein Bus klingt, wenn er selbst oder ein Kanal, der auf
    /// ihn sendet, auf Solo steht; ein Kanal, wenn er selbst oder ein Bus, auf den er sendet, auf Solo steht.
    private func soloed(_ data: InstrumentChannelData) -> Bool {
        if data.isSoloed { return true }
        if data.source.isBus { return channels.contains { $0.isSoloed && $0.feeds(data.id) } }
        return channels.contains { $0.isSoloed && data.feeds($0.id) }
    }

    private func applyMixToAll() {
        for data in channels { if let l = live[data.id] { applyMix(data, to: l) } }
    }

    // MARK: - Instrument

    /// Setzt (oder entfernt mit nil) das Instrument eines Kanals.
    /// `sound`: KI-Klang, an genau diesen Ladeauftrag gebunden (R26-02).
    func setInstrument(_ ref: PluginRef?, for id: UUID, sound: AssistantSound? = nil) {
        HangWatchdog.mark("Instrument setzen: \(ref?.name ?? "keins")"); defer { HangWatchdog.mark("Instrument setzen fertig") }
        guard let idx = channels.firstIndex(where: { $0.id == id }), let l = live[id] else { return }
        teardownInstrument(l)
        channels[idx].instrument = ref
        instrumentStatus[id] = ref == nil ? .empty : .loading
        if let ref { loadInstrument(ref, into: id, sound: sound) }
        onRoutingChange?()           // neue Belegung → Snapshot mit neuer Epoche
        onProjectChange?()
        updateEngineRunning()
    }

    /// Plug-in im eigenen Prozess oder im Hilfsprozess laden (v1.20.110, je Rechner). Ein
    /// Instrument lädt sofort mit seinem Klang neu; Effekte wechseln beim nächsten Laden (ein
    /// Neuladen gäbe ihnen eine neue Instanz, CC-Ziele darauf liefen ins Leere).
    func setRunsInProcess(_ on: Bool, channel id: UUID, effect index: Int?) {
        guard let data = channel(id) else { return }
        let ref = index.map { data.effects.indices.contains($0) ? data.effects[$0] : nil } ?? data.instrument
        guard let ref, PluginLifecycle.runsInProcess(ref) != on else { return }
        PluginLifecycle.setRunsInProcess(on, ref)
        guard index == nil else { return }
        captureStates()
        for c in channels where c.instrument?.isSameComponent(as: ref) == true { setInstrument(c.instrument, for: c.id) }
    }

    /// Lädt eine Instrumentdatei (EXS, SoundFont, DLS, aupreset) in einen Apple Sampler auf dem
    /// Kanal (v1.18.16): Umwandlung im App-Prozess, dann wie jedes Instrument mit Zustand.
    /// Abschluss auf Main: nil = geladen bzw. Laden begonnen.
    func loadSamplerInstrument(_ url: URL, for id: UUID, completion: @escaping (AppleSampler.Failure?) -> Void) {
        AppleSampler.convert(url) { [weak self] result in
            guard let self, self.live[id] != nil else { return }
            switch result {
            case .failure(let f):
                self.diagnostics.event("samplerLoad", ["file": url.lastPathComponent, "ok": false, "error": "\(f)"])
                completion(f)
            case .success(let converted):
                let name = "Apple Sampler · " + url.deletingPathExtension().lastPathComponent
                var ref = PluginRef(description: AppleSampler.description, name: name, state: converted.state)
                ref.drumMap = converted.drumMap
                self.setInstrument(ref, for: id)
                self.diagnostics.event("samplerLoad", ["file": url.lastPathComponent, "ok": true,
                                                       "drumGroups": converted.drumMap?.hasGroups ?? false])
                completion(nil)
            }
        }
    }

    /// Schaltet das Instrument eines Kanals aus oder ein (Ein/Aus-Feld im Kanalzug). Aus:
    /// klingende Noten enden, neue werden verworfen; das Plug-in bleibt geladen.
    func setInstrumentEnabled(_ enabled: Bool, for id: UUID) {
        guard let idx = channels.firstIndex(where: { $0.id == id }), let l = live[id],
              var ref = channels[idx].instrument, ref.bypassed == enabled else { return }
        ref.bypassed = !enabled
        channels[idx].instrument = ref
        guard l.instrument != nil else { onProjectChange?(); return }
        let q = queue(l.slot)
        if enabled {
            q.invalidate(); q.setActive(true)
        } else {
            // Erst sperren, dann entwerten (Vertrag in `AUEventQueue.pushLiveResult`, R10-01).
            q.setActive(false)
            q.requestAllNotesOff()                 // entwertet und Not-Aus in einem Schritt (R29v-01)
        }
        onProjectChange?()
        if channels[idx].automation.contains(where: { !$0.target.isMixer }) { onAutomationChange?() }   // R27-07
    }

    /// Öffnet den Editor, sobald das Instrument geladen ist (sofort, wenn es schon läuft).
    func openInstrumentEditorWhenLoaded(_ id: UUID) {
        guard let l = live[id] else { return }
        if l.instrument != nil { openInstrumentEditor(id) } else { l.openInstrumentWhenLoaded = true }
    }

    private func teardownInstrument(_ l: Live, rewire doRewire: Bool = true) {
        l.sleeping = false
        if l.frozen, let id = live.first(where: { $0.value === l })?.key { clearFreeze(l, id: id) }
        l.openInstrumentWhenLoaded = false
        l.instrumentRequest = nil
        l.pendingSound = nil
        l.preparingSysEx = false
        let q = queue(l.slot)
        q.setActive(false); q.invalidate(); q.beginOccupancy(); q.setDrumMap(nil)
        removeObserver(l)
        if let n = l.instrument, engineStorage != nil { graph.detach(n) }
        if let m = l.rateStage, let e = engineStorage { e.disconnectNodeOutput(m); e.detach(m); l.rateStage = nil }
        l.instrument = nil
        l.mainLink = nil
        l.hostBinding = nil
        if let id = live.first(where: { $0.value === l })?.key {
            auxRouting.dropLinks(parent: id)          // Detach der AU löste alle ihre Abgänge
            reconcileAux()
            plugins.closeEditor(.instrument(id))
            catalog.instrumentUnloaded(channel: id)
            rackDiagnostics.forget(channel: id)
        }
        if doRewire { rewire(l) }
    }

    private func loadInstrument(_ ref: PluginRef, into id: UUID, sound: AssistantSound? = nil) {
        guard let l = live[id] else { return }
        guard graph.faulted == nil else { instrumentStatus[id] = .missing; return }   // außer Betrieb
        let request = UUID()
        l.instrumentRequest = request
        l.pendingSound = sound
        instantiate(ref) { [weak self, weak l] unit in
            // Gilt nur, wenn derselbe Auftrag an derselben Live-Instanz noch aussteht.
            guard let self, let l, self.live[id] === l, l.instrumentRequest == request else { return }
            l.instrumentRequest = nil
            let sound = l.pendingSound
            l.pendingSound = nil
            guard let unit else {
                self.instrumentStatus[id] = .missing
                self.diagnostics.event("load", ["channel": self.channel(id)?.name ?? "?", "plugin": ref.name, "ok": false])
                return
            }
            var clock = PluginLifecycle.LoadClock()
            PluginLifecycle.restoreState(self.channel(id)?.instrument?.state ?? ref.state, into: unit)
            let tState = clock.lap()
            // Klang vom KI-Assistenten (v1.20.70): nach dem Zustand, vor dem ersten Rendern; gemeldet
            // erst, wenn das Instrument wirklich im Graph hängt (R26-02).
            var report: AssistantSoundReport?
            if let sound, !sound.isEmpty, sound.sysex == nil {
                report = Self.applySound(sound, to: unit, channel: self.channel(id)?.name ?? "")
            }
            l.hostBinding = self.plugins.bindHost(unit, queue: self.queues[l.slot])
            guard self.graph.attach(unit) else {                 // Graph außer Betrieb
                l.hostBinding = nil; self.instrumentStatus[id] = .missing; return
            }
            l.instrument = unit
            l.instrumentGeneration &+= 1
            // Belegung der neuen Instanz vor dem ersten zustellungsberechtigten Block (R29v-02):
            // der Observer wird an sie gebunden; ein alter Not-Aus verfällt dadurch.
            let q = self.queue(l.slot)
            q.invalidate(); q.beginOccupancy()
            let tAttach = clock.lap()
            guard self.rewire(l) else { return }     // Kette tot: abgebaut, Durchlauf lädt nach
            let tRewire = clock.lap()
            self.installObserver(l)
            if !self.graph.isRunning { self.plugins.confirm(l.hostBinding, unit) }   // nie beim Rendern
            q.setDrumMap(AppleSampler.isSampler(ref) ? ref.drumMap : nil)
            q.setActive(!(self.channel(id)?.instrument?.bypassed ?? false))
            self.instrumentStatus[id] = .ready
            self.rackDiagnostics.observe(unit, channel: id) { [weak self] in self?.channel(id)?.name }
            self.catalog.instrumentLoaded(unit, channel: id)
            let tParams = clock.lap()
            PluginLifecycle.loadLog.notice("""
                instrument \(ref.name, privacy: .public) state=\(tState)ms(\(ref.state?.count ?? 0)B) \
                attach=\(tAttach)ms rewire=\(tRewire)ms params=\(tParams)ms
                """)
            self.diagnostics.event("load", ["channel": self.channel(id)?.name ?? "?", "plugin": ref.name, "ok": true,
                                            "format": Self.describe(unit.outputFormat(forBus: 0)),
                                            "inProcess": unit.auAudioUnit.isLoadedInProcess,
                                            "maxFrames": Int(unit.auAudioUnit.maximumFramesToRender),
                                            "version": Int(unit.auAudioUnit.componentVersion)])
            if let report {
                self.keepState(of: unit, in: id)
                self.soundReports.send(report)
                self.onProjectChange?()
            }
            self.updateEngineRunning()
            // Katalogklang (v1.20.75): erst jetzt — Warteschlange aktiv, Observer hängt, Engine läuft.
            if let sound, sound.sysex != nil { self.deliverCatalogSound(sound, to: id) }
            self.onRoutingChange?()      // Parameterbereiche stehen erst jetzt fest
            if l.openInstrumentWhenLoaded { l.openInstrumentWhenLoaded = false; self.openInstrumentEditor(id) }
        }
    }

    // MARK: - Effekte

    // Nur interne Snapshots tragen Instanz-IDs. Datei-Import erzeugt sie vor dem ersten Einsetzen.
    func applyStrip(_ data: InstrumentChannelData, instrument: Bool) -> Bool {
        let id = data.id
        guard let current = channel(id), live[id] != nil else { return false }
        if current.out != data.out {
            setChannelOutput(data.out, for: id)
            guard channel(id)?.out == data.out else { return false }
        }
        if instrument {
            setRenderRate(data.renderRate, for: id)
            setInstrument(data.instrument, for: id)
        }
        for i in current.effects.indices.reversed() { removeEffect(at: i, from: id) }
        for (i, ref) in data.effects.enumerated() {
            insertEffect(ref, at: i, in: id, openEditor: false, restoredInstance: ref.instance)
        }
        setEQ(data.eq, for: id)
        setSends(data.sends, for: id)
        return true
    }

    // Undo kann sofort nach dem Wiederherstellen eines Kanalzugs eintreffen, noch vor
    // der Antwort des Helpers. Der gültige Ladeauftrag liest dann den letzten Stand.
    func storePreset(_ data: Data, channel id: UUID, effect: Int?) {
        guard let i = channels.firstIndex(where: { $0.id == id }) else { return }
        if let effect {
            channels[i].effects[effect].state = data
        } else {
            channels[i].instrument?.state = data
        }
        onProjectChange?()
        onRoutingChange?()
    }

    func addEffect(_ ref: PluginRef, to id: UUID) {
        insertEffect(ref, at: channel(id)?.effects.count ?? 0, in: id, openEditor: false)
    }

    /// Belegt den Insert-Platz `index` (Wahl im Kanalzug, wie Planarium): ein dort sitzender
    /// Effekt wird entfernt; mit `ref` kommt der neue an dieselbe Stelle der Kette (höchstens
    /// ans Ende) und sein Editor öffnet sich, sobald er geladen ist. `nil` leert den Platz.
    func assignEffect(_ ref: PluginRef?, at index: Int, in id: UUID) {
        guard let data = channel(id), index >= 0 else { return }
        if data.effects.indices.contains(index) { removeEffect(at: index, from: id) }
        guard let ref else { return }
        insertEffect(ref, at: index, in: id, openEditor: true)
    }

    @discardableResult
    private func insertEffect(_ ref: PluginRef, at index: Int, in id: UUID, openEditor: Bool,
                              transfer: EffectTransfer? = nil, restoredInstance: UUID? = nil) -> UUID? {
        HangWatchdog.mark("Effekt einsetzen: \(ref.name)"); defer { HangWatchdog.mark("Effekt einsetzen fertig") }
        guard let idx = channels.firstIndex(where: { $0.id == id }), let l = live[id],
              channels[idx].effects.count < Self.maxEffectsPerChannel else { return nil }
        let at = max(0, min(index, channels[idx].effects.count))
        let token = UUID()
        var ref = ref
        ref.instance = restoredInstance ?? UUID()
        channels[idx].effects.insert(ref, at: at)
        l.effects.insert(nil, at: at); l.effectTokens.insert(token, at: at)
        var st = effectStatus[id] ?? []
        st.insert(.loading, at: min(at, st.count)); effectStatus[id] = st
        if openEditor { l.openEffectWhenLoaded.insert(token) }
        if let transfer {                       // vor dem Laden: es kann sofort enden
            transfer.created.append((id, token)); transfer.pending.insert(token)
            tokenTransfer[token] = transfer
        }
        loadEffect(ref, into: id, at: at)
        onProjectChange?()
        return token
    }

    func removeEffect(at index: Int, from id: UUID) {
        HangWatchdog.mark("Effekt entfernen: Platz \(index)"); defer { HangWatchdog.mark("Effekt entfernen fertig") }
        guard let idx = channels.firstIndex(where: { $0.id == id }), let l = live[id],
              channels[idx].effects.indices.contains(index) else { return }
        let token = l.effectTokens[index]
        l.openEffectWhenLoaded.remove(token)
        plugins.closeEditor(.effect(token))
        releaseEffectQueue(l, token: token)               // vor dem Abhängen: Observer zuerst weg
        if let n = l.effects[index], engineStorage != nil { graph.detach(n) }
        channels[idx].effects.remove(at: index)
        l.effects.remove(at: index); l.effectTokens.remove(at: index)
        effectStatus[id]?.remove(at: index)
        rewire(l)
        onRoutingChange?()           // Effekt-Ziele: Platz frei, laufende Nummern verschoben
        onProjectChange?()
        // Wartete ein Transfer auf diesen Effekt, gilt er als gescheitert (v1.20.38).
        finishEffectLoad(token, ok: false)
    }

    /// Verschiebt einen Effekt in der Kette (Signalfolge).
    func moveEffect(from index: Int, to target: Int, in id: UUID) {
        guard let idx = channels.firstIndex(where: { $0.id == id }), let l = live[id],
              channels[idx].effects.indices.contains(index),
              channels[idx].effects.indices.contains(target), index != target else { return }
        channels[idx].effects.insert(channels[idx].effects.remove(at: index), at: target)
        l.effects.insert(l.effects.remove(at: index), at: target)
        l.effectTokens.insert(l.effectTokens.remove(at: index), at: target)
        if var st = effectStatus[id], st.indices.contains(index), st.indices.contains(target) {
            st.insert(st.remove(at: index), at: target); effectStatus[id] = st
        }
        rewire(l)
        updateRouteLatencies()       // Latenz der späteren Effekte je Effekt neu
        onRoutingChange?()           // laufende Nummer gleicher Plug-ins kann sich ändern
        onProjectChange?()
    }

    // MARK: Effekte ziehen (v1.20.37, wie Logic; transaktional ab v1.20.38, Codex R2-10)
    //
    // Auf einen leeren Platz: verschieben; auf einen belegten: tauschen; mit ⌥: kopieren (ein
    // belegter Zielplatz wird ersetzt). Innerhalb eines Kanalzugs wandern die geladenen Plug-ins
    // selbst (keine Neuinstanz). Zwischen Kanalzügen wird zuerst die neue Instanz mit dem
    // aktuellen Klangzustand geladen; erst wenn alle neuen bereit sind, verschwinden die Originale
    // (über ihr Token gesucht, die Kette darf sich inzwischen verschoben haben). Scheitert ein
    // Laden, werden die neuen wieder entfernt und die Originale bleiben. Neue Instanzen: CC-Ziele
    // auf die alten zeigen ins Leere (wie beim Entfernen). Kein Dokument-Undo (Rack-Vertrag).

    /// Ein Effekttransfer (v1.20.38/39, Codex R2-10/R3-05): Besitzer aller neu geladenen
    /// Instanzen bis zu genau einem Abschluss. Scheitert ein Laden oder verschwindet eine neue
    /// Instanz (Entfernen, Kanalabbau), bricht er sofort ab: neue weg, Originale bleiben. Sind
    /// alle bereit, wird vor dem Entfernen der Originale jede neue Instanz noch einmal geprüft.
    final class EffectTransfer {
        var created: [(UUID, UUID)] = []
        var pending: Set<UUID> = []
        var removals: [(UUID, UUID)] = []
        var armed = false
        var done = false
    }
    private var tokenTransfer: [UUID: EffectTransfer] = [:]

    /// Letzter Effekt eines ladenden Kanals fertig (geladen oder fehlend): jetzt an die Summe.
    private func releaseHookHold(_ id: UUID) {
        guard let l = live[id], l.holdHook, !(effectStatus[id]?.contains(.loading) ?? false) else { return }
        l.holdHook = false
        rewire(l)
    }

    private func finishEffectLoad(_ token: UUID, ok: Bool) {
        guard let t = tokenTransfer[token], !t.done else { return }
        guard ok else { abortTransfer(t); return }
        t.pending.remove(token)
        commitTransferIfReady(t)
    }

    private func abortTransfer(_ t: EffectTransfer) {
        guard !t.done else { return }
        t.done = true
        for (_, tok) in t.created { tokenTransfer[tok] = nil }
        for (id, tok) in t.created { removeEffect(token: tok, from: id) }
    }

    private func commitTransferIfReady(_ t: EffectTransfer) {
        guard t.armed, !t.done, t.pending.isEmpty else { return }
        for (id, tok) in t.created {
            guard let l = live[id], let i = l.effectTokens.firstIndex(of: tok),
                  l.effects.indices.contains(i), l.effects[i] != nil else { abortTransfer(t); return }
        }
        t.done = true
        for (_, tok) in t.created { tokenTransfer[tok] = nil }
        for (id, tok) in t.removals { removeEffect(token: tok, from: id) }
    }

    #if DEBUG
    var _openEffectTransfers: Int { Set(tokenTransfer.values.map(ObjectIdentifier.init)).count }
    #endif

    /// Token des Effekts an Platz `i` (Ziehnutzlast prüft damit, ob die Kette noch stimmt).
    func effectToken(_ id: UUID, at i: Int) -> UUID? {
        guard let l = live[id], l.effectTokens.indices.contains(i) else { return nil }
        return l.effectTokens[i]
    }

    private func effectIndex(_ id: UUID, token: UUID) -> Int? { live[id]?.effectTokens.firstIndex(of: token) }

    private func removeEffect(token: UUID, from id: UUID) {
        if let i = effectIndex(id, token: token) { removeEffect(at: i, from: id) }
    }

    /// Effektdaten mit dem aktuellen Klangzustand des geladenen Plug-ins.
    private func currentEffectRef(_ id: UUID, at i: Int) -> PluginRef? {
        guard let data = channel(id), data.effects.indices.contains(i) else { return nil }
        var ref = data.effects[i]
        if let l = live[id], l.effects.indices.contains(i), let unit = l.effects[i],
           let state = parameterHands.capture(unit) { ref.state = state }
        return ref
    }

    /// Lädt `inserts` (Kanal, Platz, Daten); sind alle bereit, entfernt es `removals` (Kanal,
    /// Token), sonst die neu geladenen. Gemeinsamer Abschluss für Verschieben/Kopieren/Tauschen.
    /// Lädt `inserts` (Kanal, Platz, Daten); sind alle bereit, entfernt es `removals` (Kanal,
    /// Token), sonst die neu geladenen. Gemeinsamer Abschluss für Verschieben/Kopieren/Tauschen.
    private func transact(inserts: [(UUID, Int, PluginRef)], removals: [(UUID, UUID)]) {
        let t = EffectTransfer()
        t.removals = removals
        for (id, at, ref) in inserts where !t.done {
            if insertEffect(ref, at: at, in: id, openEditor: false, transfer: t) == nil { abortTransfer(t) }
        }
        guard !t.done else { return }
        t.armed = true
        commitTransferIfReady(t)              // alle schon fertig?
    }

    /// `expectedTarget`: Instanz (oder nil = leer) des Zielplatzes beim Ablegen; hat sich der
    /// Platz bis zur Ausführung geändert, unterbleibt der Transfer (v1.20.44, Codex R5-08).
    func transferEffect(from src: UUID, index i0: Int, token: UUID? = nil, to dst: UUID, index j: Int, copy: Bool,
                        expectedTarget: UUID?? = .none) {
        if case .some(let expected) = expectedTarget, effectToken(dst, at: j) != expected { return }
        // Nutzlast mit Token: Platz neu bestimmen, falls die Kette sich seit dem Ziehen änderte.
        let i = token.flatMap { effectIndex(src, token: $0) } ?? (token == nil ? i0 : -1)
        guard let s = channel(src), s.effects.indices.contains(i), let d = channel(dst), j >= 0,
              j < Self.maxEffectsPerChannel, !(src == dst && i == j) else { return }
        let occupied = d.effects.indices.contains(j)
        if src == dst && !copy {
            guard occupied else { moveEffect(from: i, to: d.effects.count - 1, in: src); return }
            moveEffect(from: i, to: j, in: src)
            moveEffect(from: i < j ? j - 1 : j + 1, to: i, in: src)
            return
        }
        guard let a = currentEffectRef(src, at: i), let srcToken = effectToken(src, at: i) else { return }
        if copy {
            if occupied, let old = effectToken(dst, at: j) {
                guard d.effects.count < Self.maxEffectsPerChannel else { return }
                transact(inserts: [(dst, j, a)], removals: [(dst, old)])
            } else if d.effects.count < Self.maxEffectsPerChannel {
                transact(inserts: [(dst, j, a)], removals: [])
            }
            return
        }
        if occupied, let b = currentEffectRef(dst, at: j), let dstToken = effectToken(dst, at: j) {
            // Tauschen braucht je Kette einen freien Platz für die Zwischenzeit.
            guard s.effects.count < Self.maxEffectsPerChannel, d.effects.count < Self.maxEffectsPerChannel else { return }
            transact(inserts: [(dst, j, a), (src, i, b)], removals: [(dst, dstToken), (src, srcToken)])
        } else if d.effects.count < Self.maxEffectsPerChannel {
            transact(inserts: [(dst, j, a)], removals: [(src, srcToken)])
        }
    }

    func setEffectBypassed(_ bypassed: Bool, at index: Int, in id: UUID) {
        guard let idx = channels.firstIndex(where: { $0.id == id }), let l = live[id],
              channels[idx].effects.indices.contains(index),
              channels[idx].effects[index].bypassed != bypassed else { return }
        channels[idx].effects[index].bypassed = bypassed
        l.effects[index]?.auAudioUnit.shouldBypassEffect = bypassed
        onProjectChange?()
        // Plug-in-Kurven (R27-07): Überbrücken beendet bzw. öffnet die Bindung sofort.
        if channels[idx].automation.contains(where: { !$0.target.isMixer }) { onAutomationChange?() }
    }

    private func loadEffect(_ ref: PluginRef, into id: UUID, at index: Int) {
        guard let l = live[id], l.effectTokens.indices.contains(index) else { return }
        let token = l.effectTokens[index]
        guard graph.faulted == nil else { effectStatus[id]?[index] = .missing; finishEffectLoad(token, ok: false); return }   // außer Betrieb
        instantiate(ref) { [weak self] unit in
            // Position über das Token suchen: die Kette kann sich inzwischen verschoben haben.
            guard let self else { return }
            defer { self.releaseHookHold(id) }
            guard let l = self.live[id], let i = l.effectTokens.firstIndex(of: token) else {
                self.finishEffectLoad(token, ok: false); return
            }
            guard let unit else { self.effectStatus[id]?[i] = .missing; self.finishEffectLoad(token, ok: false); return }
            var clock = PluginLifecycle.LoadClock()
            PluginLifecycle.restoreState(self.channel(id)?.effects[i].state ?? ref.state, into: unit)
            let tState = clock.lap()
            // Aktuellen Bypass-Stand anwenden (kann sich während des Ladens geändert haben).
            let bypassed = self.channel(id).flatMap { $0.effects.indices.contains(i) ? $0.effects[i].bypassed : nil }
            unit.auAudioUnit.shouldBypassEffect = bypassed ?? ref.bypassed
            if let slot = self.reserveEffectQueue(l, token: token) {
                l.effectHostBindings[token] = self.plugins.bindHost(unit, queue: self.effectQueues[slot])
            }
            guard self.graph.attach(unit) else {                 // Graph außer Betrieb
                self.releaseEffectQueue(l, token: token); self.effectStatus[id]?[i] = .missing
                self.finishEffectLoad(token, ok: false); return
            }
            l.effects[i] = unit
            guard self.rewire(l) else { self.finishEffectLoad(token, ok: false); return }     // Kette tot: abgebaut, Durchlauf lädt nach
            self.installEffectObserver(l, token: token, unit: unit)
            if !self.graph.isRunning { self.plugins.confirm(l.effectHostBindings[token], unit) }
            self.catalog.effectLoaded(unit, token: token)
            PluginLifecycle.loadLog.notice("effect \(ref.name, privacy: .public) state=\(tState)ms rest=\(clock.lap())ms")
            self.effectStatus[id]?[i] = .ready
            self.finishEffectLoad(token, ok: true)
            self.onRoutingChange?()      // Parameterziele dieses Effekts werden auflösbar
            if l.openEffectWhenLoaded.remove(token) != nil { self.openEffectEditor(id, index: i) }
        }
    }

    // MARK: - Zustand sichern

    /// Liest den aktuellen Klangzustand aller geladenen Plug-ins in `channels` zurück.
    /// Vor jedem Speichern aufrufen. Nicht geladene (fehlende) Plug-ins behalten ihren
    /// zuletzt gespeicherten Zustand.
    func captureStates(only id: UUID? = nil) {
        for idx in channels.indices where id == nil || channels[idx].id == id {
            guard let l = live[channels[idx].id] else { continue }
            if let unit = l.instrument, let s = parameterHands.capture(unit) {
                channels[idx].instrument?.state = s
            }
            for i in channels[idx].effects.indices where l.effects.indices.contains(i) {
                if let unit = l.effects[i], let s = parameterHands.capture(unit) {
                    channels[idx].effects[i].state = s
                }
            }
        }
    }

    // MARK: - Ruhende Instrumente (v1.20.109, wie Logic)
    //
    // Ein Instrumentenkanal ruht, wenn ihn nichts braucht (`neededChannels` der Engine: Spuren mit
    // Inhalt im laufenden/vorgemerkten Pattern, im Song, Keyboard-Fokus), sein Ausgang seit
    // `sleepSilence` still ist, kein Editor seiner Plug-ins offen ist und er keine Aux-Abgänge hat.
    // Ruhen trennt Instrument und Kette vom Gain (`rewire`); geweckt wird sofort bei Bedarf
    // (`wakeNeeded` nach jedem Snapshot, Vorhören, Editor) und im Wächter (4 Hz).

    static let sleepSilence: TimeInterval = 3
    static let sleepThreshold: Float = 3e-4               // ≈ −70 dBFS
    static let sleepDefaultsKey = "instrumentSleep"
    /// Einstellung: unbenutzte Instrumente ruhen lassen (Standard an).
    var sleepAllowed: Bool {
        get { UserDefaults.standard.object(forKey: Self.sleepDefaultsKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.sleepDefaultsKey); updateSleep() }
    }
    /// Kanäle, die die Engine gerade braucht (nil = alle).
    var neededChannels: (() -> Set<UUID>)?
    /// Ruhende Kanäle (Anzeige im Kanalzug).
    @Published private(set) var sleepingChannels: Set<UUID> = []
    private var lastSound: [UUID: Date] = [:]

    /// Wächter: ruhen lassen oder wecken. `wakeOnly`: nur wecken (nach Modelländerungen).
    /// Während eines Bounce schläft kein Instrument ein (v1.20.484): Einschlafen verdrahtet neu, der Abgriff des Kanals
    /// bekäme eine Lücke (Abbruch „Kennung 8“, wenn eine Spur früher endet als die andere).
    var bounceKeepsAwake = false {
        didSet { if bounceKeepsAwake, !oldValue { updateSleep(wakeOnly: true) } }
    }

    func updateSleep(wakeOnly: Bool = false) {
        let needed = neededChannels?() ?? Set(live.keys)
        let now = sleepNow()
        updateFreezes()
        for (id, l) in live where l.instrument != nil && !l.frozen {
            let peak = l.meter.load()
            if lastSound[id] == nil || max(peak.left, peak.right) > Self.sleepThreshold { lastSound[id] = now }
            let keepAwake = !sleepAllowed || bounceKeepsAwake || needed.contains(id) || anyEditorOpen(id) || hasAux(parent: id)
                || channel(id)?.auxInput != nil || isRecoveringPlugins || graph.faulted != nil
                || instrumentStatus[id] != .ready
            if l.sleeping {
                if keepAwake { setSleeping(false, l, id: id) }
            } else if !wakeOnly, !keepAwake, let t = lastSound[id], now.timeIntervalSince(t) >= Self.sleepSilence {
                setSleeping(true, l, id: id)
            }
        }
        for id in lastSound.keys where live[id] == nil { lastSound[id] = nil }
    }

    /// Sofort wecken (Vorhören, Editor, Keyboard). Ein eingefrorener Kanal taut auf.
    func wake(_ id: UUID) {
        if live[id]?.frozen == true { onFrozenWake?(id); return }
        lastSound[id] = sleepNow()
        guard let l = live[id], l.sleeping else { return }
        setSleeping(false, l, id: id)
    }

    private func setSleeping(_ on: Bool, _ l: Live, id: UUID) {
        l.sleeping = on
        if !rewire(l) { l.sleeping = false }
        if l.sleeping { sleepingChannels.insert(id) } else { sleepingChannels.remove(id) }
        if !on { lastSound[id] = sleepNow() }
        diagnostics.event("sleep", ["channel": channel(id)?.name ?? "?", "on": l.sleeping])
    }

    private func sleepNow() -> Date {
        #if DEBUG
        if let c = _sleepNow { return c() }
        #endif
        return Date()
    }
    #if DEBUG
    var _sleepNow: (() -> Date)?
    func _isSleeping(_ id: UUID) -> Bool { live[id]?.sleeping ?? false }
    #endif

    // MARK: - Freeze (v1.20.113)

    @Published private(set) var frozenChannels: Set<UUID> = []
    /// Fortschritt laufender Freeze-Aufträge (0…1), Anzeige im Kanalzug.
    @Published var freezeProgress: [UUID: Double] = [:]
    /// Ein eingefrorener Kanal braucht das Plug-in (Editor, Vorhören, Abtastrate): die Engine taut auf.
    var onFrozenWake: ((UUID) -> Void)?

    func freezeCore(_ slot: Int) -> FreezeCore { freezeCores[slot].takeUnretainedValue() }
    /// Speicher aller Takes, die die Kerne noch halten, auch zurückgezogene (R29b-03).
    /// Räumt vorher alle festen Kerne nach, auch solche ohne Kanal (R29c-03).
    var freezeHeldBytes: Int {
        reclaimAllFreezes()
        return (0..<Self.maxChannels).reduce(0) { $0 + freezeCores[$1].takeUnretainedValue().heldBytes }
    }
    func reclaimAllFreezes() {
        for i in 0..<Self.maxChannels { let c = freezeCores[i].takeUnretainedValue(); if c.hasRetired { c.reclaim() } }
    }

    /// Klangrevision je Kanal (R29-02): zählt bei jedem Weg, der den Plug-in-Klang ohne Modelländerung
    /// ändern kann (Editor, KI-Klang, Katalog). Teil des Freeze-Fingerabdrucks.
    private(set) var soundRevision: [UUID: Int] = [:]

    /// Der Klang eines Kanals kann sich gleich ändern: Revision weiter, ein laufender oder fertiger
    /// Freeze taut auf, ein ruhender Kanal wacht auf.
    func soundWillChange(_ id: UUID) {
        soundRevision[id, default: 0] &+= 1
        if freezeProgress[id] != nil, live[id]?.frozen != true { onFrozenWake?(id) }
        wake(id)
    }

    /// Schließt alle Plug-in-Fenster eines Kanals (vor dem Einfrieren: ein offener Editor ändert
    /// den Klang ohne Meldung).
    func closeEditors(_ id: UUID) {
        guard let l = live[id] else { return }
        plugins.closeEditor(.instrument(id))
        for t in l.effectTokens { plugins.closeEditor(.effect(t)) }
    }
    func isFrozen(_ id: UUID) -> Bool { live[id]?.frozen ?? false }
    /// Slot und Belegung des Freeze-Kerns eines eingefrorenen Kanals (Snapshot).
    func freezeRoute(_ id: UUID) -> (route: Int, epoch: UInt32)? {
        guard let l = live[id], l.frozen else { return nil }
        return (l.slot, freezeCore(l.slot).occupancyEpoch)
    }
    /// Plug-ins eines Kanals für den Offline-Auftrag: Instrument und eingeschaltete Effekte
    /// (nur das Instrument, wenn die Effekte live bleiben, v1.20.156).
    func freezePlugins(_ id: UUID) -> (instrument: PluginRef, effects: [PluginRef])? {
        guard let d = channel(id), let inst = d.instrument, !inst.bypassed, instrumentStatus[id] == .ready else { return nil }
        return (inst, freezeSourceOnly(id) ? [] : d.effects.filter { !$0.bypassed })
    }

    /// Effekte bleiben beim Einfrieren live (v1.20.156).
    func freezeSourceOnly(_ id: UUID) -> Bool { freezeModeRequest[id] ?? (channel(id)?.freezeSourceOnly == true) }
    /// Angeforderter Modus während einer Freeze-Anfrage (R9zc-04): gilt für Prüfung und Auftragsbau, ohne das Projekt
    /// zu ändern; erst eine angenommene Anfrage schreibt ihn mit `setFreezeSourceOnly`.
    var freezeModeRequest: [UUID: Bool] = [:]
    func setFreezeSourceOnly(_ id: UUID, _ on: Bool) { mutate(id) { $0.freezeSourceOnly = on ? true : nil } }
    /// Effekte, die offline in einer zweiten Instanz anders klingen (Stephan: UADx Galaxy Tape Echo
    /// und Pure Plate verzerrten eingefroren): Kanäle damit frieren standardmäßig nur das Instrument ein.
    static let liveEffectManufacturers: Set<UInt32> = [0x5541_4478]       // 'UADx'
    func prefersSourceFreeze(_ id: UUID) -> Bool {
        channel(id)?.effects.contains { !$0.bypassed && Self.liveEffectManufacturers.contains($0.manufacturer) } ?? false
    }
    /// Hat der Kanal eingeschaltete Effekte (Menü „nur Instrument“)?
    func hasActiveEffects(_ id: UUID) -> Bool { channel(id)?.effects.contains { !$0.bypassed } ?? false }
    /// Kann der Kanal eingefroren werden? (Instrument geladen, keine Aux-Ausgänge/-Eingänge.)
    func canFreeze(_ id: UUID) -> Bool {
        guard let d = channel(id), d.source.isInstrument, d.auxInput == nil, !hasAux(parent: id) else { return false }
        // Eigene Abtastrate des Instruments bildet der Offline-Graph nicht nach (R29-04).
        if let rr = d.renderRate, let dev = outputSampleRate, abs(rr - dev) > 0.5 { return false }
        return freezePlugins(id) != nil && graph.faulted == nil
    }

    /// Setzt den Take eines Kanals ein (nil = auftauen). Rückgabe: Belegung des Kerns, oder nil.
    @discardableResult
    func setFreeze(_ id: UUID, take: FreezeTake?) -> UInt32? {
        guard let l = live[id] else { return nil }
        guard let take else { clearFreeze(l, id: id); return nil }
        guard let e = engine() else { return nil }
        let core = freezeCore(l.slot)
        let epoch = core.bind(take)
        // Quelle an das aktuelle Format binden (R29-04): nach einem Gerätewechsel neu anlegen.
        if let n = l.freezeNode, let mix = mixFormat(), abs(n.outputFormat(forBus: 0).sampleRate - mix.sampleRate) > 0.5 {
            e.disconnectNodeOutput(n); e.detach(n); l.freezeNode = nil
        }
        if l.freezeNode == nil { l.freezeNode = makeFreezeNode(slot: l.slot); if let n = l.freezeNode { e.attach(n) } }
        l.frozen = true
        l.sleeping = false
        sleepingChannels.remove(id)
        // Effekte bleiben live (v1.20.156): ihre Kette wird umgehängt, solange sie rechnen kann —
        // Plug-ins im Hilfsprozess nur bei angehaltener Engine (wie Aux, v1.20.149).
        let pause = freezeSourceOnly(id) && rendersInHelperProcess(id)
        if !graph.paused(if: pause, { rewire(l) }) { l.frozen = false; core.bind(nil); return nil }
        frozenChannels.insert(id)
        mutate(id) { $0.frozen = true }
        updateRouteLatencies()
        diagnostics.event("freeze", ["channel": channel(id)?.name ?? "?", "bytes": take.bytes])
        return epoch
    }

    private func clearFreeze(_ l: Live, id: UUID, rewire doRewire: Bool = true) {
        guard l.frozen || freezeCore(l.slot).take != nil else { return }
        l.frozen = false
        freezeCore(l.slot).bind(nil)
        frozenChannels.remove(id)
        if channel(id)?.frozen == true { mutate(id) { $0.frozen = nil } }
        lastSound[id] = sleepNow()
        if doRewire {
            let pause = freezeSourceOnly(id) && rendersInHelperProcess(id)
            graph.paused(if: pause) { _ = rewire(l) }
            updateRouteLatencies()
        }
        diagnostics.event("thaw", ["channel": channel(id)?.name ?? "?"])
    }

    /// Wächter: zurückgezogene Takes freigeben; ein Take mit anderer Abtastrate als das Gerät taut auf.
    private func updateFreezes() {
        let rate = outputSampleRate
        reclaimAllFreezes()                                    // auch Slots ohne Kanal (R29c-03)
        for (id, l) in live {
            if !l.frozen, let n = l.freezeNode, let e = engineStorage, let rate, abs(n.outputFormat(forBus: 0).sampleRate - rate) > 0.5 {
                e.detach(n); l.freezeNode = nil                         // alte Rate: beim nächsten Freeze neu
            }
            if l.frozen, let t = freezeCore(l.slot).take, let rate, abs(t.sampleRate - rate) > 0.5 { onFrozenWake?(id) }
        }
    }

    /// Quelle eines eingefrorenen Kanals: rendert den Kern dieses Slots (geglättete Gerätezeit wie
    /// die Loop-Quelle, damit Schleifenbeginn und Noten der übrigen Kanäle dieselbe Zeitbasis haben).
    private func makeFreezeNode(slot: Int) -> AVAudioSourceNode? {
        let format = mixFormat() ?? AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let sr = format.sampleRate
        let core = freezeCores[slot]
        let source = core.takeUnretainedValue().authorizeNewSource()     // R29e-01
        let tpfNominal = Self.hostTicksPerSecond / sr
        // Eigene Uhr je Quellknoten (R29b-02): ein auslaufender alter Knoten desselben Slots
        // verändert keinen gemeinsamen Zustand vor der Ein-Leser-Sperre des Kerns.
        let clock = DeviceClockBox()
        return AVAudioSourceNode(format: format) { _, timestamp, frameCount, abl -> OSStatus in
            let list = UnsafeMutableAudioBufferListPointer(abl)
            guard list.count > 0, let lp = list[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let rp = list.count > 1 ? (list[1].mData?.assumingMemoryBound(to: Float.self) ?? lp) : lp
            let ts = timestamp.pointee
            core._withUnsafeGuaranteedRef { c in
                var host: UInt64 = 0, rate = 1.0
                if ts.mFlags.contains(.hostTimeValid) {
                    let sm = clock.clock.smooth(sampleTime: ts.mSampleTime, sampleValid: ts.mFlags.contains(.sampleTimeValid),
                                                  host: ts.mHostTime, frames: Int(frameCount), nominal: tpfNominal,
                                                  ticksPerSecond: Self.hostTicksPerSecond)
                    host = sm.host; rate = sm.ticksPerFrame / tpfNominal
                } else {
                    clock.clock.reset()
                }
                let tpf = tpfNominal * (rate > 0.98 && rate < 1.02 ? rate : 1)
                c.render(host: host, ticksPerFrame: tpf, sampleRate: sr, frames: Int(frameCount), l: lp, r: rp, source: source)
            }
            return noErr
        }
    }

    // MARK: - Ereignisse von Main (Vorhören, Panik)

    /// - Parameter epoch: Belegung, für die das Ereignis gedacht ist (nil = aktuelle). Ein
    ///   verspätetes Off für eine inzwischen ersetzte Belegung wird so verworfen.
    @discardableResult
    func sendFromMain(route: Int, epoch: UInt32? = nil, _ b0: UInt8, _ b1: UInt8, _ b2: UInt8) -> Bool {
        guard route >= 0, route < Self.maxChannels else { return true }
        if let id = live.first(where: { $0.value.slot == route && ($0.value.sleeping || $0.value.frozen) })?.key { wake(id) }   // Vorhören weckt
        return queue(route).pushFromMain(b0, b1, b2, epoch: epoch)
    }

    /// Belegungsepoche des Slots eines Kanals (0 = kein Kanal). Main.
    func routeEpoch(for channelID: UUID?) -> UInt32 {
        let r = route(for: channelID)
        return r < 0 ? 0 : queue(r).occupancyEpoch
    }

    /// Route einer Spur nach ihrem Ausgang (v1.16.0, Codex M4): eine Noten-/CC-Spur erreicht
    /// nur Instrumentenkanäle, eine Loop-Spur nur Loop-Kanäle. Alles andere ist MIDI (−1) —
    /// geprüft an einer Stelle statt nachträglich geklemmt.
    func route(for output: TrackOutput) -> Int {
        switch output {
        case .midi: return -1
        case .instrument(let id):
            // Ab v1.20.32 auch Loop-Kanäle: eine Step-Spur spielt dort Stücke (Slice-Spur).
            guard let src = channel(id)?.source, src.isInstrument || src.isAudioLoop else { return -1 }
            return route(for: id)
        case .audioLoop(let id):
            guard channel(id)?.source.isAudioLoop == true else { return -1 }
            return route(for: id)
        }
    }
    /// Ausgang einer Spur in drei Fällen (R27-01): ausdrücklich externes MIDI, ein Platz im Rack,
    /// oder ein Rack-Ziel, das es (noch) nicht gibt. Nur `.external` darf an externes MIDI senden.
    enum ResolvedRoute: Equatable { case external, rack(Int), missing }
    func resolve(_ output: TrackOutput) -> ResolvedRoute {
        if output == .midi { return .external }
        let r = route(for: output)
        return r >= 0 ? .rack(r) : .missing
    }

    func routeEpoch(for output: TrackOutput) -> UInt32 {
        let r = route(for: output)
        return r < 0 ? 0 : queue(r).occupancyEpoch
    }

    /// Verwirft alle geplanten Ereignisse aller Kanäle und beendet klingende Noten
    /// (All Notes Off auf allen 16 MIDI-Kanälen). Für Stop.
    func silenceAll() {
        for l in live.values {
            let q = queue(l.slot)
            q.requestAllNotesOff()                 // entwertet und Not-Aus in einem Schritt (R29v-01)
            for slot in l.effectQueueSlots.values { effectQueue(slot).invalidate() }
        }
    }

    // MARK: - Editor-Fenster

    func openInstrumentEditor(_ id: UUID) {
        soundWillChange(id)
        guard let unit = live[id]?.instrument else { return }
        plugins.openEditor(.instrument(id), unit: unit,
                           title: "\(channel(id)?.name ?? "") — \(channel(id)?.instrument?.name ?? "")")
    }

    func openEffectEditor(_ id: UUID, index: Int) {
        // Effekte live (v1.20.156): ihr Editor taut das eingefrorene Instrument nicht auf.
        let effectsLive = freezeSourceOnly(id) && (live[id]?.frozen == true || freezeProgress[id] != nil)
        if !effectsLive { soundWillChange(id) }
        guard let l = live[id], l.effects.indices.contains(index), let unit = l.effects[index] else { return }
        let name = channel(id)?.effects[index].name ?? ""
        plugins.openEditor(.effect(l.effectTokens[index]), unit: unit, title: "\(channel(id)?.name ?? "") — \(name)")
    }

    // MARK: - Audio-Engine und Verdrahtung

    /// Legt die Engine bei Bedarf an; nil, wenn der Graph außer Betrieb ist.
    private func engine() -> AVAudioEngine? { graph.faulted == nil ? graph.engine() : nil }

    /// Nach jedem (Neu-)Start der Engine: Fehler und Laufzustand veröffentlichen. Die
    /// Host-Blöcke bestätigt `onWillStart` vorher, solange die Engine steht.
    private func graphStarted() {
        if engineError != graph.startError { engineError = graph.startError }
        scheduleHostBlockCheck()
        if isAudioRunning != graph.isRunning { isAudioRunning = graph.isRunning }
        loops.devices.refresh()
        ioBufferObserved()        // Clock-Vorlauf vom Gerät der Engine (v1.18.15), Puffer beobachten
    }

    /// Verbindet alle Kanäle neu und startet die Engine (Geräte-/Formatwechsel, Wächter).
    private func rebuildGraph() {
        guard let e = engineStorage else { return }
        let began = Date()
        defer {
            diagnostics.event("rebuild", ["ms": Int(Date().timeIntervalSince(began) * 1000),
                                          "running": e.isRunning,
                                          "output": Self.describe(e.outputNode.outputFormat(forBus: 0))])
        }
        graph.removeMasterTap()
        graph.wireMaster()
        for l in live.values {
            guard graph.faulted == nil else { break }        // Umbau ab Stilllegung sofort beenden
            removeMeterTap(l)
            e.disconnectNodeOutput(l.gain)
            if let gp = l.gatePost { e.disconnectNodeOutput(gp) }
            if let p = l.preSend { _ = graph.disconnectOutput(p); l.preBusses = [:] }   // v1.20.159
            _ = graph.disconnectOutput(l.mixer); l.hooked = false       // Sends zuerst gelöst (v1.20.158)
            // Trockene Stufe (R17-04): auch ihr Ausgang wird im neuen Format neu angeschlossen (`hook`).
            if let d = l.dryDelay { _ = graph.disconnectOutput(d) }
            // Send-Stufen (R23-05): Ausgang ebenso im neuen Format neu (`sendPoint` übernähme die alte Kante sonst).
            for n in l.sendStages.values.map(\.node) + l.retiringStages.map(\.node) { _ = graph.disconnectOutput(n) }
            wireFader(l)
            hook(l)
            installMeterTap(l)
            if l.source != nil { installLoopSource(l) }   // neue Abtastrate → neue Quelle
            if l.linearNode != nil { installLinearSource(l) }
            rewire(l)
            installObserver(l)
        }
        rescaleBusPlan()
        loops.resample()
        if metronomeNode != nil { installMetronome() }   // neue Abtastrate → neue Klickquelle
        updateEngineRunning()
        ioBufferObserved()        // Vorläufe der Clock an neuen Puffer anpassen (Codex R8)
    }

    /// Ausgabeformat/-gerät hat sich geändert (nach dem Umbau des Graphen). Main.
    var onOutputConfigChange: (() -> Void)?

    /// Ausgabepuffer in Sekunden für den Clock-Vorlauf (v1.18.15): bei laufender Engine vom Gerät,
    /// an dem ihre Ausgabe-Einheit hängt — der Systemstandard kann ein anderes sein —, sonst vom
    /// Standardgerät (dort startet die Engine). Main.
    var outputBufferSeconds: Double {
        let id = graph.isRunning ? AudioDevices.current(of: engineStorage?.outputNode.audioUnit) : nil
        return (id ?? AudioDevices.systemDefault(input: false)).flatMap { AudioDevices.bufferSeconds($0, input: false) }
            ?? 512.0 / 48_000
    }

    // MARK: - Wächter der Audioausgabe (v1.13.11, überarbeitet v1.13.14)
    //
    // Main-Thread, viermal je Sekunde, solange Instrumente geladen sind oder die
    // Audio-Diagnose aufzeichnet. Kein Zugriff aus Tick- oder Render-Pfad; die Messwerte
    // sind Atomics der Taps.
    //
    // Engine angehalten, keine Blöcke mehr (2 s) oder NaN/∞ in einem Tap → Stop, Reset,
    // Neuaufbau — dasselbe wie ein Gerätewechsel von Hand. Höchstens alle 3 s; ein Befund in
    // der Sperrfrist bleibt stehen, bis er behandelt ist. Danach wird geprüft, ob die Engine
    // wieder Blöcke liefert („erholt"), sonst „ohne Erfolg".

    private static let log = Logger(subsystem: "com.firstoffifth.sequencer", category: "audio")
    typealias WatchdogFinding = OutputWatchdog.Finding
    typealias RecoveryOutcome = OutputWatchdog.Outcome
    static var watchdogInterval: TimeInterval { OutputWatchdog.interval }
    static var stallTicks: Int { OutputWatchdog.stallTicks }
    static func watchdogFinding(needed: Bool, running: Bool, tapInstalled: Bool,
                                stalledTicks: Int, nonFinite: Bool) -> WatchdogFinding? {
        OutputWatchdog.finding(needed: needed, running: running, tapInstalled: tapInstalled,
                               stalledTicks: stalledTicks, nonFinite: nonFinite)
    }

    /// Wächter (eigener Besitzer, Codex M6). Das Rack liefert Messwerte und führt die
    /// Wiederherstellung aus.
    private lazy var watchdog: OutputWatchdog = {
        let w = OutputWatchdog()
        w.onTick = { [weak self] in
            guard let self else { return }
            if self.diagnostics.isRecording { self.rackDiagnostics.sample(self.diagnosticProbe()) }
            self.updateRouteLatencies()   // Plug-ins können ihre Latenz zur Laufzeit ändern
            self.updateSleep()
        }
        w.read = { [weak self] in
            guard let self, let e = self.engineStorage else { return nil }
            return OutputWatchdog.Reading(
                needed: self.graph.faulted == nil && !self.isRecoveringPlugins
                    && self.live.values.contains { $0.instrument != nil },
                running: e.isRunning, tapInstalled: self.graph.masterTapInstalled,
                blocks: self.masterMeter.blockCount,
                nonFinite: self.masterMeter.hasNonFinite || self.live.values.contains { $0.meter.hasNonFinite })
        }
        w.recover = { [weak self] finding in
            guard let self, self.engineStorage != nil else { return 0 }   // nil auch außer Betrieb
            _ = self.masterMeter.takeNonFinite()
            self.live.values.forEach { _ = $0.meter.takeNonFinite() }
            self.diagnostics.event("watchdog", ["finding": finding.rawValue])
            self.graph.stopAndReset()      // Zustand der Knoten verwerfen (NaN im Filtergedächtnis)
            self.rebuildGraph()                  // startet neu; Host-Blöcke vor dem Start
            return self.masterMeter.blockCount
        }
        w.onOutcome = { [weak self] ok in self?.diagnostics.event("recovery", ["ok": ok]) }
        return w
    }()
    /// Diagnose: Engine-Wiederherstellungen seit Programmstart, letzter Anlass und Ergebnis.
    var audioRecoveries: Int { watchdog.recoveries }
    var lastRecoveryFinding: WatchdogFinding? { watchdog.lastFinding }
    var lastRecoveryOutcome: RecoveryOutcome? { watchdog.lastOutcome }

    private func updateWatchdog(needed instrumentsLoaded: Bool) {
        // Läuft auch ohne Instrumente, solange die Diagnose aufzeichnet (Messproben).
        watchdog.update(needed: instrumentsLoaded || diagnostics.isRecording,
                        currentBlocks: masterMeter.blockCount)
    }

    // MARK: - Audio-Diagnose (v1.13.14; Besitzer `RackDiagnostics` seit v1.18.1)

    private static func describe(_ f: AVAudioFormat) -> String { RackDiagnostics.describe(f) }

    /// Schreibgeschützte Momentaufnahme für Kopf und Messprobe.
    private func diagnosticProbe() -> RackDiagnostics.Probe {
        let chans = channels.compactMap { c -> RackDiagnostics.ChannelProbe? in
            guard let l = live[c.id] else { return nil }
            let calls = hostBindingCalls(c.id).map { [$0.instrument] + $0.effects }
            return .init(data: c, status: instrumentStatus[c.id].map { "\($0)" } ?? "-", meter: l.meter,
                         queue: queue(l.slot), instrument: l.instrument,
                         latencySeconds: routeLatency[c.id] ?? 0,
                         loop: l.source != nil ? loopCore(l.slot) : nil, hostCalls: calls,
                         effectQueues: l.effectQueueSlots.values.sorted().map { effectQueue($0) })
        }
        return .init(engine: engineStorage, recoveries: audioRecoveries, masterMeter: masterMeter,
                     masterGainDB: graph.masterGainDB, channels: chans)
    }

    static let invalidationName = NSNotification.Name(rawValue: kAudioComponentInstanceInvalidationNotification as String)

    // MARK: Wiederanlauf nach Absturz des Plug-in-Prozesses (v1.18.32)
    //
    // Alle out-of-process geladenen Plug-ins von FoF teilen sich einen AU-Host-Prozess. Stürzt
    // eines ab (gemessen: Shortcircuit XT 0.9.316 beim Abbau, GUI-Abbau auf dem XPC-Thread),
    // sind alle übrigen Instanzen tot: jeder Block meldet einen Fehler, der Kanal bleibt still.
    // FoF lädt jeden betroffenen Platz (Instrument oder Effekt) neu, mit dem zuletzt bekannten
    // Zustand aus dem Modell (letztes Laden/Speichern; den Zustand der toten Instanz kann
    // niemand mehr lesen — vorher ging er beim Speichern ebenso verloren). Stürzt derselbe
    // Platz innerhalb von `recoveryLockout` nach einem Neustart erneut ab, gibt FoF auf
    // (Status „fehlt"), damit ein Plug-in, das beim Laden abstürzt, keine Schleife erzeugt.

    /// Sperrzeit je Platz (Tests setzen sie hoch, damit ein langsamer Volllauf sie nicht überschreitet).
    var recoveryLockout: TimeInterval = 10
    private var recoveredAt: [UUID: Date] = [:]          // Kanal (Instrument) bzw. Token (Effekt)

    // Gesammelter Durchlauf (v1.18.37, iMac-Absturz 17:18): die Meldungen kommen je Instanz
    // einzeln auf Main an. Der alte Weg lud den gemeldeten Effekt neu und verband dabei den
    // Kanal mit seinem noch nicht gemeldeten, toten Instrument — `AVAudioEngine.connect` wirft
    // dann eine ObjC-Ausnahme (AUInterfaceBaseV3::SetFormat) und beendet FoF. Darum:
    // 1. Jede Meldung löst ihre Einheit sofort aus der Engine (abbauen bzw. lösen, ohne zu
    //    verbinden); danach berührt kein Start, kein `prepare`, keine Host-Bestätigung sie mehr.
    // 2. Bis zum Durchlauf keine automatischen Starts, `adopt`-Neustarts, Wächter- oder
    //    Geräte-Neuaufbauten (`isRecoveringPlugins`).
    // 3. Erst wenn `recoveryQuietTime` lang keine Meldung mehr kam, verbindet ein Durchlauf
    //    jeden betroffenen Kanal einmal neu und lädt die Plätze nach.
    // Keine Annahme über Prozesse (Codex-Review 1.18.37: native und Rosetta-Plug-ins haben
    // getrennte Hosting-Dienste) und keine gespeicherten Objektkennungen: tot ist, was sich
    // meldet. Grenze: eine tote Einheit, deren Meldung noch aussteht, kennt FoF nicht; trifft
    // eine Nutzeraktion ihren Kanal vor der Meldung, kann `connect` weiterhin werfen.

    /// Ruhezeit nach der letzten Meldung bis zum Durchlauf. Bündelt die Meldungen eines
    /// Absturzes; sie garantiert nicht, dass alle toten Einheiten gemeldet sind.
    var recoveryQuietTime: TimeInterval = 0.3
    /// Tests: jede Kette, die `rewire` verbindet.
    var _rewireObserver: (([AVAudioNode]) -> Void)?
    /// Tests: gilt diese Einheit als Plug-in im Hilfsprozess? (Test-Instrumente laden im eigenen Prozess.)
    var _outOfProcessOverride: ((AVAudioUnit) -> Bool)?
    /// Kanäle mit gelösten toten Plätzen bis zum Durchlauf: Instrument, Effektplätze (Token).
    private var pendingRecovery: [UUID: (instrument: Bool, effects: Set<UUID>)] = [:]
    private var recoveryGeneration = 0
    /// Ein Gerätewechsel während der Ruhezeit baut erst nach dem Durchlauf neu.
    private var rebuildAfterRecovery = false

    /// Von der ersten Meldung bis zum Durchlauf: keine automatischen Starts, Neustarts
    /// (`adopt`, Wächter) oder Neuaufbauten — sie berührten alle Knoten der Engine, auch tote,
    /// deren Meldung noch aussteht. Nutzeraktionen laufen weiter.
    var isRecoveringPlugins: Bool { !pendingRecovery.isEmpty }

    private func rebuildGraphUnlessRecovering() {
        guard graph.faulted == nil else { return }
        if isRecoveringPlugins { rebuildAfterRecovery = true } else { rebuildGraph() }
    }

    private func pluginInvalidated(_ object: AnyObject?) {
        guard let object else { return }
        guard graph.faulted == nil else {              // außer Betrieb: nichts mehr umbauen
            diagnostics.event("invalidated", ["channel": "?", "faulted": true])
            return
        }
        guard let (id, l, slot) = locate(object) else {
            Self.log.error("Plug-in-Prozess beendet (keiner aktiven Instanz zugeordnet)")
            diagnostics.event("invalidated", ["channel": "?"])
            return
        }
        if let i = slot { report(id, slot: "effect \(i + 1)") } else { report(id, slot: "instrument") }
        markDead(id, l, slot: slot)
        scheduleRecoveryPass()
    }

    /// Löst einen Platz aus der Engine (ohne Verbinden) und merkt ihn für den Durchlauf vor.
    private func markDead(_ id: UUID, _ l: Live, slot: Int?) {
        guard graph.faulted == nil else { return }
        // Erst vormerken und Status setzen, dann abbauen (der Abbau kann den Graph außer
        // Betrieb nehmen, Codex R38-04).
        var p = pendingRecovery[id] ?? (false, [])
        if let i = slot { p.effects.insert(l.effectTokens[i]); effectStatus[id]?[i] = .loading }
        else { p.instrument = true; instrumentStatus[id] = .loading }
        pendingRecovery[id] = p
        if let i = slot { removeDeadEffect(l, index: i) } else { teardownInstrument(l, rewire: false) }
    }

    /// Der Graph ist außer Betrieb (Aufräumen nach einer Ausnahme gescheitert): kein Wiederanlauf,
    /// kein Start mehr; Anzeige und Diagnose. Erst ein Neustart von FoF bringt Audio zurück.
    private func graphFaulted(_ reason: String) {
        Self.log.error("Audio-Engine außer Betrieb: \(reason, privacy: .public)")
        diagnostics.event("graphFault", ["reason": reason])
        pendingRecovery = [:]
        rebuildAfterRecovery = false
        recoveryGeneration &+= 1                      // geplanten Durchlauf verwerfen
        // Plätze, die auf ein Nachladen warteten, bekommen keines mehr.
        for (id, st) in instrumentStatus where st == .loading { instrumentStatus[id] = .missing }
        for (id, list) in effectStatus { effectStatus[id] = list.map { $0 == .loading ? .missing : $0 } }
        engineError = reason
        auxRouting.outOfService()
        // Tatsächlicher Zustand: scheiterte auch das Anhalten, läuft die Engine womöglich weiter.
        if isAudioRunning != graph.isRunning { isAudioRunning = graph.isRunning }
    }

    private func scheduleRecoveryPass() {
        guard graph.faulted == nil else { return }
        recoveryGeneration &+= 1
        let generation = recoveryGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + recoveryQuietTime) { [weak self] in
            guard let self, self.recoveryGeneration == generation else { return }
            self.recoverPendingPlugins()
        }
    }

    /// Verbinden des Kanals ist gescheitert (v1.18.38, zweite Linie zu den Meldungen) — ein
    /// Kanalfehler, kein bestätigter Prozesstod: meist ist eine Einheit der Kette tot und ihre
    /// Meldung steht aus; die Ausnahme sagt nicht, welche. Darum baut FoF alle Plug-ins des
    /// Kanals ab und lädt sie im Durchlauf nach (ungesicherte Klangänderungen gehen dabei
    /// verloren). Die Sperre `recoveryLockout` begrenzt das: scheitert es gleich wieder, bleibt
    /// der Platz „fehlt". Kein `hook`, kein `adopt` für diese Kette.
    private func connectFailed(_ l: Live, _ fault: String) {
        guard graph.faulted == nil, let id = live.first(where: { $0.value === l })?.key else { return }
        Self.log.error("Verbinden gescheitert (Kanal \(self.channel(id)?.name ?? "?", privacy: .public)): \(fault, privacy: .public)")
        diagnostics.event("connectFault", ["channel": channel(id)?.name ?? "?", "fault": fault])
        for i in l.effects.indices where l.effects[i] != nil {
            markDead(id, l, slot: i)
            if graph.faulted != nil { return }           // Abbau scheiterte: Stilllegung, nichts mehr vormerken
        }
        if l.instrument != nil { markDead(id, l, slot: nil) }
        if graph.faulted == nil, pendingRecovery[id] != nil { scheduleRecoveryPass() }
    }

    /// Kanal und Platz einer geladenen Einheit (Platz nil = Instrument).
    private func locate(_ object: AnyObject) -> (UUID, Live, Int?)? {
        for (id, l) in live {
            if let u = l.instrument, u.auAudioUnit === object { return (id, l, nil) }
            if let i = l.effects.firstIndex(where: { $0?.auAudioUnit === object }) { return (id, l, i) }
        }
        return nil
    }

    private func recoverPendingPlugins() {
        let pending = pendingRecovery
        pendingRecovery = [:]
        // Alle gemeldeten toten Knoten sind gelöst; erst jetzt wird verbunden und geladen.
        if rebuildAfterRecovery { rebuildAfterRecovery = false; rebuildGraph() }
        for (id, p) in pending {
            guard graph.faulted == nil else { return }
            guard let l = live[id] else { continue }
            guard rewire(l) else {
                if graph.faulted != nil { return }       // Stilllegung: nichts wieder einsetzen
                // Neuer Fehler: offene Plätze verlustfrei in die nächste Runde (Codex R38-03).
                var q = pendingRecovery[id] ?? (false, [])
                q.instrument = q.instrument || p.instrument
                q.effects.formUnion(p.effects)
                pendingRecovery[id] = q
                continue
            }
            for token in p.effects {
                // Ein synchroner Ladeabschluss kann stilllegen: vor jedem Auftrag prüfen (R38-R3-03).
                guard graph.faulted == nil else { return }
                // Nur wenn der Platz noch derselbe und leer ist (der Nutzer kann inzwischen
                // Effekte entfernt oder verschoben haben).
                if let i = l.effectTokens.firstIndex(of: token), l.effects[i] == nil { reloadEffect(id, l, index: i) }
            }
            guard graph.faulted == nil else { return }
            if p.instrument, l.instrument == nil, l.instrumentRequest == nil { reloadInstrument(id) }
        }
        updateEngineRunning()
    }

    private func report(_ id: UUID, slot: String) {
        let name = channel(id)?.name ?? "?"
        Self.log.error("Plug-in-Prozess beendet (Kanal \(name, privacy: .public), \(slot, privacy: .public))")
        diagnostics.event("invalidated", ["channel": name, "slot": slot])
    }

    /// true: Neustart erlaubt (und vermerkt). false: kurz nach einem Neustart erneut tot.
    private func mayRecover(_ key: UUID, now: Date = Date()) -> Bool {
        if let last = recoveredAt[key], now.timeIntervalSince(last) < recoveryLockout { return false }
        recoveredAt[key] = now
        return true
    }

    private func reloadInstrument(_ id: UUID) {
        guard let ref = channel(id)?.instrument else { return }
        let name = channel(id)?.name ?? "?"
        guard mayRecover(id) else {
            instrumentStatus[id] = .missing
            diagnostics.event("pluginRecovery", ["channel": name, "slot": "instrument", "gaveUp": true])
            return
        }
        instrumentStatus[id] = .loading
        diagnostics.event("pluginRecovery", ["channel": name, "slot": "instrument", "plugin": ref.name])
        loadInstrument(ref, into: id)
        onRoutingChange?()           // neue Belegung → Snapshot mit neuer Epoche
    }

    /// Löst einen toten Effekt aus dem Kanal, ohne neu zu verbinden.
    private func removeDeadEffect(_ l: Live, index i: Int) {
        guard l.effectTokens.indices.contains(i), l.effects.indices.contains(i) else { return }
        let token = l.effectTokens[i]
        plugins.closeEditor(.effect(token))
        releaseEffectQueue(l, token: token)                // Observer der toten Instanz zuerst weg
        if let n = l.effects[i], engineStorage != nil { graph.detach(n) }
        l.effects[i] = nil
    }

    private func reloadEffect(_ id: UUID, _ l: Live, index i: Int) {
        guard let data = channel(id), data.effects.indices.contains(i), l.effectTokens.indices.contains(i) else { return }
        let token = l.effectTokens[i]
        let ref = data.effects[i]
        guard mayRecover(token) else {
            effectStatus[id]?[i] = .missing
            diagnostics.event("pluginRecovery", ["channel": data.name, "slot": "effect \(i + 1)", "gaveUp": true])
            onRoutingChange?()
            return
        }
        effectStatus[id]?[i] = .loading
        diagnostics.event("pluginRecovery", ["channel": data.name, "slot": "effect \(i + 1)", "plugin": ref.name])
        loadEffect(ref, into: id, at: i)
        onRoutingChange?()
    }

    private func mixFormat() -> AVAudioFormat? { graph.mixFormat }

    /// Verbindet Instrument → Effekte (in Reihenfolge, nur geladene) → Gain-Stufe des Kanals.
    /// - Returns: false, wenn das Verbinden scheiterte und der Kanal abgebaut wurde (`connectFailed`).
    @discardableResult
    private func rewire(_ l: Live) -> Bool {
        guard graph.faulted == nil else { return false }       // vor engineStorage (nil außer Betrieb)
        guard let e = engineStorage else { return true }
        let id = live.first(where: { $0.value === l })?.key
        if let id, let input = channel(id)?.auxInput { return rewireAux(l, id: id, input: input) }
        // Eingefroren (v1.20.113): Instrument und Effekte aus dem Renderweg, die Freeze-Quelle an
        // ihrer Stelle vor dem Gain (Fader, EQ, Panorama, Senden bleiben live).
        if l.frozen, let node = l.freezeNode {
            l.mainLink = nil
            let old = ([l.instrument, l.rateStage] + l.effects + [l.gatePre, l.branchDelay, node]).compactMap { $0 }
            guard graph.disconnect(old, from: l.gain) else { return false }
            // Nur Instrument (v1.20.156): Quelle vor den live bleibenden Effekten.
            let effectsLive = id.map { freezeSourceOnly($0) } == true
            let chain: [AVAudioNode] = effectsLive ? ([node] + l.effects + [l.gatePre]).compactMap { $0 } : [node]
            if let fault = graph.connectChain(chain, into: l.gain, headFormat: nil, keepHeadOutputs: false, headTarget: nil) {
                connectFailed(l, fault); return false
            }
            if let fault = hook(l) { connectFailed(l, fault); return false }
            if !isRecoveringPlugins, graph.adopt([node, l.gain, l.mixer]) { diagnostics.event("restart", ["reason": "newNodes"]) }
            return graph.faulted == nil
        }
        if let node = l.freezeNode, let e = engineStorage { e.disconnectNodeOutput(node) }
        // Ruhend (v1.20.109): Instrument samt Kette aus dem Renderweg; Gain, Mixer und Anschluss an
        // die Summe bleiben, Wecken verbindet wie das Laden während der Wiedergabe.
        if l.sleeping, let inst = l.instrument {
            l.mainLink = nil
            return graph.disconnect(([inst, l.rateStage] + l.effects + [l.gatePre, l.branchDelay]).compactMap { $0 }, from: l.gain)
        }
        let head: AVAudioNode? = l.instrument ?? l.source ?? l.linearNode ?? l.busInput
        // Eigene Rate des Instruments (v1.18.9): Umrechnungsstufe direkt dahinter.
        let rate = l.instrument != nil ? stageRate(l) : nil
        if rate != nil, l.rateStage == nil { let m = AVAudioMixerNode(); e.attach(m); l.rateStage = m }
        if rate == nil, let m = l.rateStage { e.disconnectNodeOutput(m); e.detach(m); l.rateStage = nil }
        guard setBranchDelay(l, wanted: (l.instrument != nil && id.map { wantsParentDelay($0) } == true)
                                 || l.busInput != nil, engine: e)
        else { return false }
        let chain: [AVAudioNode] = ([head, l.rateStage] + l.effects + [l.gatePre, l.branchDelay]).compactMap { $0 }
        guard head != nil else { return graph.disconnect(chain, from: l.gain) }
        _rewireObserver?(chain)
        // Mit Aux-Abgängen (v1.19.0) behält das Instrument seine übrigen Ausgänge; Bus 0 wird am
        // bisherigen Ziel getrennt.
        let keep = l.instrument != nil && id.map { hasAux(parent: $0) } == true
        let headTarget = l.mainLink
        l.mainLink = nil
        if let fault = graph.connectChain(chain, into: l.gain,
                                          headFormat: rate.flatMap { AVAudioFormat(standardFormatWithSampleRate: $0, channels: 2) },
                                          keepHeadOutputs: keep, headTarget: headTarget) {
            connectFailed(l, fault)
            return false
        }
        if l.instrument != nil { l.mainLink = chain.count > 1 ? chain[1] : l.gain }
        if let fault = hook(l) { connectFailed(l, fault); return false }
        if !isRecoveringPlugins, graph.adopt(chain + [l.gain, l.mixer]) { diagnostics.event("restart", ["reason": "newNodes"]) }
        guard graph.faulted == nil else { return false }       // `adopt` kann stilllegen (R38-R3-02)
        if let id, l.instrument != nil { connectAuxInputs(parent: id) }
        return graph.faulted == nil
    }

    /// Hängt den Kanalausgang an die Summe (v1.18.10).
    ///
    /// Gemessen (macOS 26, AVAudioEngine): bei laufender Engine greift eine Verbindung in den
    /// Summenmixer nur, wenn der Zweig darüber schon eine Quelle hat — dann bereitet die
    /// Engine alle Knoten des Zweigs vor, ohne Neustart. Ein Kanal ohne Quelle, der an die
    /// laufende Summe gehängt wird, kommt dort nie an; ein später darunter gehängtes
    /// Instrument bleibt stumm (der Befund von v1.13.6, früher mit Neustart der Engine
    /// gelöst, der alle Kanäle unterbrach). Darum hängt ein leerer Kanal bei laufender Engine
    /// erst, wenn Instrument oder Loop-Quelle da sind; Effekte in einem hängenden Zweig
    /// einzufügen oder zu tauschen ist dagegen ohne Weiteres möglich.
    /// - Returns: nil, oder die Ausnahme beim Verbinden (die Engine bereitet dabei den ganzen
    ///   Zweig vor, also auch seine Plug-ins).
    @discardableResult
    private func hook(_ l: Live) -> String? {
        guard !l.hooked, !l.holdHook, let e = engineStorage else { return nil }
        if e.isRunning, l.instrument == nil, l.source == nil, l.linearNode == nil, l.freezeNode == nil, !auxHasSource(l), !busHasSource(l) { return nil }
        // Pegelanzeige erst am angeschlossenen Mixer (v1.20.162): ein Abgriff am unverbundenen Mixer
        // misst dessen Standardformat (44,1 kHz) statt der Gerätefrequenz.
        removeMeterTap(l)
        // Trockener Abgang (v1.20.238): Stufe vor dem Anschluss anlegen; die Stufe hängt erst an der Summe,
        // wenn der Mixer sie speist (Regel „Zweig braucht Quelle“).
        if l.dryDelay == nil, let id = liveID(l), wantsDryStage(id, e: e) {
            let u = AVAudioUnitEffect(audioComponentDescription: BranchDelayUnit.componentDescription)
            if graph.attach(u) {
                (u.auAudioUnit as? BranchDelayUnit)?.delayFrames.store(outputDelay(id), ordering: .relaxed)
                l.dryDelay = u
            }
        }
        // Send-Stufen beim ersten Anschluss aus dem Modell (R23-02): Laden/Duplizieren hält Kanäle mit Effekten bis zum
        // letzten Effekt zurück, `syncAllSends` übergeht sie; ohne diesen Abgleich hinge der Send direkt am Handpegel.
        var newStages: [AVAudioNode] = []
        if let id = liveID(l), let data = channel(id), sendStagesDiffer(l, data) {
            let before = Set(l.sendStages.values.map { ObjectIdentifier($0.node) })
            reconcileSendStages(l, data: data)                    // Abgelöstes löst `finishSendRewire` nach dem Fan-out
            newStages = l.sendStages.values.map(\.node).filter { !before.contains(ObjectIdentifier($0)) }
        }
        // Summe und Sends in einem Anschluss (v1.20.158).
        if let fault = graph.connect(l.mixer, to: outputPoints(l, e: e), format: mixFormat()) { l.sendBusses = [:]; return fault }
        defer {
            // Nur tatsächlich verbundene neue Stufen vorbereiten (R24-02).
            let connected = newStages.filter { n in l.sendStages.values.contains { $0.node === n } }
            if !connected.isEmpty, l.hooked {
                adoptNewNodes(connected)
                updateFaderDisplayTimer()
                onAutomationChange?()                        // Snapshot mit den Spuren der neuen Stufen
            }
        }
        if let d = l.dryDelay, let id = liveID(l), !graph.outputPoints(d).contains(where: { $0.node === outputMixer(id, e) }) {
            let main = outputMixer(id, e)
            if let fault = graph.connect(d, to: [AVAudioConnectionPoint(node: main, bus: outputInputBus(main))],
                                         format: mixFormat()) {
                // Rückbau auf den direkten Weg (R17-03): die Stufe wird erst abgelöst, wenn der Mixer bestätigt
                // nicht mehr auf sie zeigt; ohne Plug-in ist das kein Fall für „tote Plug-ins“.
                diagnostics.event("dryStageFault", ["channel": liveID(l).flatMap { channel($0)?.name } ?? "?", "fault": fault])
                l.dryDelay = nil
                if graph.connect(l.mixer, to: outputPoints(l, e: e), format: mixFormat()) == nil,
                   !graph.outputPoints(l.mixer).contains(where: { $0.node === d }) {
                    if graph.disconnectOutput(d) { graph.detach(d) }
                } else {
                    l.sendBusses = [:]
                    _ = graph.disconnectOutput(l.mixer)
                    return fault
                }
            } else {
                adoptNewNodes([d])
            }
        }
        l.hooked = true
        installMeterTap(l)
        if let id = liveID(l) { syncPreStage(l, id: id) }
        finishSendRewire(l)
        applySendLevels(l)
        hookBusTargets(l)
        return nil
    }

    // MARK: Sends (v1.20.158)

    private func liveID(_ l: Live) -> UUID? { live.first(where: { $0.value === l })?.key }

    /// Ziele des Kanalmixers: die Summe (bisheriger Eingang bleibt) und je Send der Summierer des
    /// Busses. Setzt `sendBusses` auf die belegten Eingänge.
    private func outputPoints(_ l: Live, e: AVAudioEngine) -> [AVAudioConnectionPoint] {
        let current = graph.outputPoints(l.mixer, bus: 0)
        let main = e.mainMixerNode
        // Trockener Abgang (v1.20.238): über die Stufe zur Summe, die Sends zweigen am Mixer davor ab.
        var points: [AVAudioConnectionPoint]
        if let d = l.dryDelay {
            points = [AVAudioConnectionPoint(node: d, bus: 0)]
        } else {
            let mainBus = current.first { $0.node === main }?.bus ?? main.nextAvailableInputBus
            points = [AVAudioConnectionPoint(node: main, bus: mainBus)]
        }
        var used: [UUID: AVAudioNodeBus] = [:]
        if let id = liveID(l), let data = channel(id), !data.source.isBus {
            for send in data.sends where !send.pre {
                guard channel(send.bus)?.source.isBus == true, let input = live[send.bus]?.busInput,
                      input.engine === e else { continue }
                let p = sendPoint(l, bus: send.bus, input: input, current: current, e: e)
                points.append(p.point)
                used[send.bus] = p.bus
            }
        }
        l.sendBusses = used
        return points
    }

    /// Ziele der Pre-Fader-Stufe (v1.20.159): Eingang 0 des Kanalmixers und je Pre-Send der
    /// Summierer des Busses. Setzt `preBusses`.
    private func prePoints(_ l: Live, _ p: AVAudioMixerNode, e: AVAudioEngine) -> [AVAudioConnectionPoint] {
        let current = graph.outputPoints(p, bus: 0)
        var points = [AVAudioConnectionPoint(node: l.autoStage ?? l.mixer, bus: 0)]
        var used: [UUID: AVAudioNodeBus] = [:]
        if let id = liveID(l), let data = channel(id), !data.source.isBus {
            for send in data.sends where send.pre {
                guard channel(send.bus)?.source.isBus == true, let input = live[send.bus]?.busInput,
                      input.engine === e else { continue }
                let p = sendPoint(l, bus: send.bus, input: input, current: current, e: e)
                points.append(p.point)
                used[send.bus] = p.bus
            }
        }
        l.preBusses = used
        return points
    }

    private static func pointKeys(_ points: [AVAudioConnectionPoint]) -> Set<String> {
        Set(points.compactMap { p in p.node.map { "\(ObjectIdentifier($0).hashValue)-\(p.bus)" } })
    }

    /// Braucht der Kanal die Pre-Fader-Stufe: ein Pre-Send auf einen vorhandenen Bus.
    private func wantsPreStage(_ id: UUID, e: AVAudioEngine) -> Bool {
        guard let data = channel(id), !data.source.isBus else { return false }
        return data.sends.contains { s in s.pre && live[s.bus]?.busInput?.engine === e }
    }

    /// Ausgang der Pre-Fader-Stufe verbinden; scheitert es, nur an den Mixer (der Kanal bleibt hörbar).
    private func connectPreStage(_ l: Live, _ p: AVAudioMixerNode, e: AVAudioEngine) {
        let points = prePoints(l, p, e: e)
        if let fault = graph.connect(p, to: points, format: mixFormat()) {
            diagnostics.event("sendConnectFault", ["channel": liveID(l).flatMap { channel($0)?.name } ?? "?", "fault": fault])
            l.preBusses = [:]
            _ = graph.connect(p, to: [points[0]], format: mixFormat())
        }
    }

    /// Pre-Fader-Stufe einsetzen, entfernen oder ihre Ziele angleichen (v1.20.159). Einsetzen und
    /// Entfernen trennen kurz den Gain-Ausgang — wie beim Gate nach dem Fader; rechnet ein Plug-in
    /// im Hilfsprozess, bei angehaltenem Renderweg (Absturzgrund v1.20.149).
    /// Umbau der Send-Verbindungen bei laufender Engine immer bei angehaltenem Renderweg (Codex R75-01, Absturz im
    /// Volllauf v1.20.333: Umschalten Pre/Post eines Loop-Kanals, `BranchDelayUnit` las beim Neuanschluss des Mixers
    /// einen schon freigegebenen Eingang). Vorher nur, wenn ein Plug-in im Hilfsprozess rechnete.
    private var sendRewirePause: Bool { graph.isRunning }

    private func syncPreStage(_ l: Live, id: UUID) {
        guard graph.faulted == nil, let e = engineStorage else { return }
        let wanted = wantsPreStage(id, e: e)
        if wanted, l.preSend == nil {
            graph.paused(if: sendRewirePause) {
                let m = AVAudioMixerNode()
                e.attach(m)
                removeMeterTap(l)
                e.disconnectNodeOutput(faderFeed(l))
                l.preSend = m
                wireFader(l)
                installMeterTap(l)
                adoptNewNodes([m])
            }
            if let data = channel(id) { applyMix(data, to: l) }
        } else if !wanted, let m = l.preSend {
            graph.paused(if: sendRewirePause) {
                removeMeterTap(l)
                guard graph.disconnectOutput(m) else { return }
                e.disconnectNodeOutput(faderFeed(l))
                l.preSend = nil; l.preBusses = [:]
                e.detach(m)
                wireFader(l)
                installMeterTap(l)
            }
        } else if let m = l.preSend {
            let before = Self.pointKeys(graph.outputPoints(m, bus: 0))
            if Self.pointKeys(prePoints(l, m, e: e)) != before {
                graph.paused(if: sendRewirePause) { connectPreStage(l, m, e: e) }
            }
        }
    }

    /// Pegel je Send (Ziel des Mixers nach Fader und Panorama, bzw. der Pre-Fader-Stufe; nur Werte,
    /// kein Umbau).
    private func applySendLevels(_ l: Live) {
        guard let id = liveID(l), let data = channel(id) else { return }
        // Send-Stufen (v1.20.247): der Pegel liegt in der Stufe, der Eingang am Bus bleibt 1.
        for (busID, st) in l.sendStages {
            let r = automationRing(l.slot, lane: st.lane)
            r.hand.store((data.sends.first { $0.bus == busID }?.level ?? 0).bitPattern, ordering: .relaxed)
        }
        for (busID, bus) in l.sendBusses where l.sendStages[busID] == nil {
            guard let input = live[busID]?.busInput,
                  let d = l.mixer.destination(forMixer: input, bus: bus) else { continue }
            let level = data.sends.first { $0.bus == busID }?.level ?? 0
            if d.volume != level { d.volume = level }
        }
        guard let p = l.preSend else { return }
        for (busID, bus) in l.preBusses where l.sendStages[busID] == nil {
            guard let input = live[busID]?.busInput,
                  let d = p.destination(forMixer: input, bus: bus) else { continue }
            let level = data.sends.first { $0.bus == busID }?.level ?? 0
            if d.volume != level { d.volume = level }
        }
    }

    /// Ein Bus hängt erst an der Summe, wenn ein angeschlossener Send ihn speist (Regel „Zweig
    /// braucht Quelle“ bei laufender Engine, wie Aux).
    private func busHasSource(_ l: Live) -> Bool {
        guard l.busInput != nil, let id = liveID(l) else { return false }
        return live.values.contains { $0.hooked && connectedBuses($0).contains(id) }
    }

    private func hookBusTargets(_ l: Live) {
        for busID in connectedBuses(l) {
            guard let b = live[busID], !b.hooked else { continue }
            if let fault = hook(b) { connectFailed(b, fault) }
        }
    }

    /// Sends eines Kanals an den Graph angleichen: Umbau nur, wenn sich die Ziele ändern (dann bei
    /// angehaltenem Renderweg, falls ein Plug-in im Hilfsprozess rechnet), sonst nur Pegel.
    /// Erst die Post-Ziele (gibt den Eingang am Bus frei, wenn ein Send auf Pre wechselt), dann die
    /// Pre-Fader-Stufe.
    private func syncSends(_ id: UUID) {
        guard graph.faulted == nil, let l = live[id], l.hooked, let e = engineStorage else { return }
        // Im Schlaf ist die Instrumentenkette vom Gain getrennt. Ein neuer Verteiler
        // ohne Quelle kann in AVAudioEngine mit nur einem Zweig hängen bleiben:
        // outputPoints wirft dann und der Bus lässt sich nicht mehr sicher ablösen.
        if l.sleeping {
            wake(id)
            guard graph.faulted == nil, l.hooked else { return }
        }
        // Ein leerer Instrumentenkanal kann schon vor dem Start an der Summe
        // hängen. Ohne Quelle behält AVAudioEngine den Verteiler beim Umstecken
        // nicht zuverlässig. Erst hook mit dem Instrument baut alle Wege zusammen.
        if l.instrument == nil, !l.frozen, l.dryDelay == nil, l.preSend == nil,
           l.sendBusses.isEmpty, let data = channel(id), data.source.isInstrument,
           data.out != nil || !data.sends.isEmpty {
            graph.paused(if: sendRewirePause) {
                removeMeterTap(l)
                if graph.disconnectOutput(l.mixer) { l.hooked = false }
            }
            return
        }
        // Send-Stufen (v1.20.247): Ein-/Ausbau bei angehaltenem Renderweg, alte Knoten erst nach dem Umverdrahten lösen.
        // Im Lauf baut `reconcileSendStages` nur ab, was keinen Send mehr hat; eine bloße Differenz (Send mit verwaister
        // Kurve neu angelegt) hält den Renderweg dann nicht an (R23-04).
        if let data = channel(id),
           l.sendStages.keys.contains(where: { b in !data.sends.contains { $0.bus == b } }) || (!transportRunning && sendStagesDiffer(l, data)) {
            let before = Set(l.sendStages.values.map { ObjectIdentifier($0.node) })
            graph.paused(if: true) {
                guard graph.faulted == nil else { return }       // gescheiterte Pause: Render evtl. noch aktiv (R24-03)
                reconcileSendStages(l, data: data)
                syncSendsWired(l, id: id, e: e)                    // endet mit `finishSendRewire`
            }
            let added = l.sendStages.values.map(\.node).filter { !before.contains(ObjectIdentifier($0)) }
            if !added.isEmpty { adoptNewNodes(added) }
            updateFaderDisplayTimer()
            if faderDisplayTimer != nil { refreshFaderDisplays() }   // weggefallene Stufe: Anzeige sofort vom Handwert
            onAutomationChange?()                            // Snapshot mit den Spuren der neuen Stufen
            return
        }
        syncSendsWired(l, id: id, e: e)
    }

    private func syncSendsWired(_ l: Live, id: UUID, e: AVAudioEngine) {
        // Send-Stufe, die die Seite wechselt (Pre ↔ Post): erst von der alten Quelle lösen — ihr Eingang hat genau eine
        // Quelle (v1.20.247).
        if let data = channel(id), !l.sendStages.isEmpty {
            let sources: [(AVAudioNode?, Bool)] = [(l.mixer, false), (l.preSend, true)]
            for case let (src?, pre) in sources {
                let stale = Set(l.sendStages.compactMap { bus, st in
                    data.sends.first { $0.bus == bus }?.pre == pre ? nil : ObjectIdentifier(st.node) })
                let out = graph.outputPoints(src, bus: 0)
                guard out.contains(where: { $0.node.map { stale.contains(ObjectIdentifier($0)) } ?? false }) else { continue }
                let rest = out.filter { $0.node.map { !stale.contains(ObjectIdentifier($0)) } ?? false }
                graph.paused(if: sendRewirePause) {
                    if rest.isEmpty { _ = graph.disconnectOutput(src) }
                    else if graph.connect(src, to: rest, format: mixFormat()) != nil { _ = graph.disconnectOutput(src) }
                }
            }
        }
        // Trockener Abgang (v1.20.238): Einsetzen/Entfernen baut den Fan-out selbst um.
        let wantDry = wantsDryStage(id, e: e)
        if wantDry != (l.dryDelay != nil) { setDryStage(l, id: id, wanted: wantDry, e: e) }
        if let d = l.dryDelay {
            let target = outputMixer(id, e)
            (d.auAudioUnit as? BranchDelayUnit)?.delayFrames.store(outputDelay(id), ordering: .relaxed)
            if !graph.outputPoints(d).contains(where: { $0.node === target }) {
                graph.paused(if: sendRewirePause) {
                    // Erst die Verteiler lösen. Der Wechsel des Hauptwegs auf einen
                    // bereits per Send belegten Bus kann sonst dessen Verteiler zerstören.
                    let pre = l.preSend
                    if let pre, !graph.disconnectOutput(pre) { return }
                    let post = !l.sendBusses.isEmpty
                    if post, !graph.disconnectOutput(l.mixer) { return }
                    guard graph.disconnectOutput(d) else { return }
                    if post, let fault = graph.connect(l.mixer, to: [AVAudioConnectionPoint(node: d, bus: 0)], format: mixFormat()) {
                        engineError = fault
                        return
                    }
                    if let fault = graph.connect(d, to: [AVAudioConnectionPoint(node: target, bus: outputInputBus(target))], format: mixFormat()) {
                        diagnostics.event("outputConnectFault", ["channel": channel(id)?.name ?? "?", "fault": fault])
                        engineError = fault
                    }
                    if post { _ = graph.connect(l.mixer, to: outputPoints(l, e: e), format: mixFormat()) }
                    if let pre { connectPreStage(l, pre, e: e) }
                }
            }
        }
        let before = Self.pointKeys(graph.outputPoints(l.mixer, bus: 0))
        let points = outputPoints(l, e: e)
        if before != Self.pointKeys(points) {
            let fault = graph.paused(if: sendRewirePause) { graph.connect(l.mixer, to: points, format: mixFormat()) }
            if let fault {
                diagnostics.event("sendConnectFault", ["channel": channel(id)?.name ?? "?", "fault": fault])
                l.sendBusses = [:]
                _ = graph.connect(l.mixer, to: [points[0]], format: mixFormat())      // Summe bzw. trockene Stufe
            }
        }
        syncPreStage(l, id: id)
        finishSendRewire(l)
        applySendLevels(l)
        hookBusTargets(l)
        // Routen sofort neu rechnen (R17-02): Send setzen und gleich Play spielt schon mit dem neuen Plan.
        updateRouteLatencies()
    }

    /// Alle Sends auf den Bus `id` lösen (vor dem Ablösen des Busses): die Sender behalten ihre übrigen
    /// Ziele (`AudioGraph.connect` trennt beim Verkleinern erst ganz und verbindet neu).
    private func detachSends(to id: UUID, input: AVAudioMixerNode) {
        for (sid, s) in live where s.sendBusses[id] != nil || s.preBusses[id] != nil {
            guard graph.faulted == nil else { return }
            let pause = sendRewirePause
            let stage = s.sendStages[id]?.node
            if s.sendBusses[id] != nil {
                s.sendBusses[id] = nil
                let rest = graph.outputPoints(s.mixer).filter { $0.node !== input && $0.node !== stage }
                if rest.isEmpty {
                    _ = graph.paused(if: pause) { graph.disconnectOutput(s.mixer) }; s.hooked = false
                } else if let fault = graph.paused(if: pause, { graph.connect(s.mixer, to: rest, format: mixFormat()) }) {
                    diagnostics.event("sendConnectFault", ["channel": channel(sid)?.name ?? "?", "fault": fault])
                    // Kein Mehrfachanschluss darf auf den abzulösenden Summierer zeigen (R17-03).
                    if graph.outputPoints(s.mixer).contains(where: { $0.node === input }) {
                        _ = graph.paused(if: pause) { graph.disconnectOutput(s.mixer) }; s.hooked = false
                    }
                }
            }
            if s.preBusses[id] != nil, let p = s.preSend {
                s.preBusses[id] = nil
                let rest = graph.outputPoints(p).filter { $0.node !== input && $0.node !== stage }   // mindestens der Kanalmixer
                if let fault = graph.paused(if: pause, { graph.connect(p, to: rest, format: mixFormat()) }) {
                    diagnostics.event("sendConnectFault", ["channel": channel(sid)?.name ?? "?", "fault": fault])
                    if graph.outputPoints(p).contains(where: { $0.node === input }) {
                        _ = graph.paused(if: pause) { graph.disconnectOutput(p) }
                    }
                }
            }
            if let st = s.sendStages[id] {                   // Send-Stufe (v1.20.247) geht mit ihrem Bus
                s.sendStages[id] = nil
                s.retiringStages.append((id, st.node, st.lane))
                _ = graph.paused(if: pause) { finishSendRewire(s) }   // nur, wenn keine Quelle mehr auf sie zeigt (R25-02)
            }
        }
    }

    private func syncAllSends() {
        for c in channels where c.out != nil || !c.sends.isEmpty { syncSends(c.id) }
    }

    /// Main, unter Transportbesitz. Der Graph pausiert zum Umbau wie bei Sends.
    func setChannelOutput(_ bus: UUID?, for id: UUID) {
        guard !transportRunning, let c = channel(id), !c.source.isBus, c.out != bus,
              bus.map({ channel($0)?.source.isBus == true }) ?? true else { return }
        guard let l = live[id], l.hooked, let e = engineStorage else {
            mutate(id) { $0.out = bus }     // hook verbindet mit der Quelle
            return
        }
        graph.paused(if: sendRewirePause) {
            guard graph.faulted == nil else { return }
            mutate(id) { $0.out = bus }
            guard l.hooked else { return }
            let target = outputMixer(id, e)
            let connected = graph.outputPoints((l.dryDelay as AVAudioNode?) ?? l.mixer).contains { $0.node === target }
            if !connected || (bus != nil && l.dryDelay == nil) {
                // Keine falsche Ausgangsanzeige und kein Undo für einen abgelehnten Anschluss.
                mutate(id) { $0.out = c.out }
            }
        }
    }

    func restoreBus(_ bus: InstrumentChannelData, at index: Int) {
        guard bus.source.isBus, channel(bus.id) == nil, canAddChannel, let slot = freeSlots.popLast() else { return }
        channels.insert(bus, at: min(index, channels.count))
        install(bus, slot: slot)
        for (i, ref) in bus.effects.enumerated() { loadEffect(ref, into: bus.id, at: i) }
        applyMixToAll()
        onRoutingChange?(); onProjectChange?()
        updateEngineRunning()
    }

    /// Bus-Kanäle in Mixer-Reihenfolge.
    var busChannels: [InstrumentChannelData] { channels.filter { $0.source.isBus } }

    /// Neuer Bus-Kanal am Ende des Mixers (v1.20.158).
    @discardableResult
    func addBusChannel(name: String, id: UUID? = nil) -> UUID? {
        guard canAddChannel, id.map({ channel($0) == nil }) ?? true, let slot = freeSlots.popLast() else { return nil }
        var data = InstrumentChannelData(name: name, source: .bus)
        if let id { data.id = id }
        channels.append(data)                 // vor dem Einbau: `rewire` liest die Kanaldaten
        install(data, slot: slot)
        diagnostics.event("busAdd", ["name": name])
        onRoutingChange?(); onProjectChange?()
        updateEngineRunning()
        return data.id
    }

    /// Send `slot` eines Kanals auf `bus` (nil = Send entfernen). Ein Bus, der schon in einem anderen
    /// Platz liegt, wechselt in diesen; ein neuer Send beginnt bei −6 dB.
    func setSend(_ slot: Int, bus: UUID?, for id: UUID) {
        guard (0..<Self.maxSendsPerChannel).contains(slot), let c = channel(id), !c.source.isBus else { return }
        if let bus { guard bus != id, channel(bus)?.source.isBus == true else { return } }
        // Der bisherige Send dieses Platzes fällt weg (entfernt oder umgehängt): seinen Durchgang vorher abschließen (R23-03).
        if c.sends.indices.contains(slot), c.sends[slot].bus != bus,
           bus.map({ b in !c.sends.indices.contains { $0 != slot && c.sends[$0].bus == b } }) ?? true {
            onAutomationTargetsEnding?([(id, .send(bus: c.sends[slot].bus))], true, nil)
        }
        mutate(id) { d in
            var sends = d.sends
            guard let bus else { if sends.indices.contains(slot) { sends.remove(at: slot) }; d.sends = sends; return }
            // Je Bus ein Send: liegt er schon in einem anderen Platz, bleibt alles, wie es ist.
            guard !sends.indices.contains(where: { $0 != slot && sends[$0].bus == bus }) else { return }
            if sends.indices.contains(slot) { sends[slot].bus = bus }
            else { sends.append(ChannelSend(bus: bus, level: Self.defaultSendLevel)) }
            d.sends = Array(sends.prefix(Self.maxSendsPerChannel))
        }
    }

    /// Alle Sends eines Kanals auf einmal (v1.20.160, KI-Assistent): nur Busse, je Bus einer,
    /// höchstens `maxSendsPerChannel`, Pegel begrenzt. Busse senden nicht.
    func setSends(_ sends: [ChannelSend], for id: UUID) {
        guard let c = channel(id), !c.source.isBus else { return }
        var seen = Set<UUID>()
        let valid = sends.filter { $0.bus != id && channel($0.bus)?.source.isBus == true && $0.level.isFinite && seen.insert($0.bus).inserted }
            .prefix(Self.maxSendsPerChannel)
            .map { ChannelSend(bus: $0.bus, level: max(0, min(Self.maxSendLevel, $0.level)), pre: $0.pre) }
        let gone = c.sends.map(\.bus).filter { b in !valid.contains { $0.bus == b } }
        if !gone.isEmpty { onAutomationTargetsEnding?(gone.map { (id, .send(bus: $0)) }, true, nil) }
        mutate(id) { $0.sends = Array(valid) }
    }

    /// Send `slot` vor (true) oder nach dem Fader (v1.20.159, wie Logic „Pre Fader“/„Post Fader“).
    func setSendPre(_ slot: Int, _ pre: Bool, for id: UUID) {
        mutate(id) { d in
            guard d.sends.indices.contains(slot) else { return }
            d.sends[slot].pre = pre
        }
    }

    /// Pegel des Sends auf `bus` (Regler, R23-03): an den Bus gebunden, nicht an den Platz — rückt nach dem Entfernen
    /// eines Sends ein anderer nach, trifft eine späte Ausgabe der Geste ihn nicht. Ohne diesen Send: nichts.
    func setSendLevel(bus: UUID, _ level: Float, for id: UUID) {
        guard let slot = channel(id)?.sends.firstIndex(where: { $0.bus == bus }) else { return }
        setSendLevel(slot, level, for: id)
    }

    func setSendLevel(_ slot: Int, _ level: Float, for id: UUID) {
        guard level.isFinite else { return }
        // Automation (v1.20.247): während des Arrangements nimmt die Engine den Zug als Übersteuerung bzw. Aufnahme.
        if let sends = channel(id)?.sends, sends.indices.contains(slot), case let bus = sends[slot].bus,
           faderInterceptor?(id, .send(bus: bus), max(0, min(Self.maxSendLevel, level))) == true { return }
        mutate(id) { d in
            guard d.sends.indices.contains(slot) else { return }
            d.sends[slot].level = max(0, min(Self.maxSendLevel, level))
        }
    }

    private func stageRateOf(_ l: Live) -> Double? { l.instrument != nil ? stageRate(l) : nil }

    /// Abweichende Rate des Instruments eines Kanals, nil = Geräterate.
    private func stageRate(_ l: Live) -> Double? {
        guard let id = live.first(where: { $0.value === l })?.key, let r = channel(id)?.renderRate,
              let device = mixFormat()?.sampleRate, r != device else { return nil }
        return r
    }

    /// Abtastrate, mit der das Instrument eines Kanals rendert (nil = Geräterate). Ein
    /// laufendes Instrument wird mit neuem Format neu verbunden; die Engine startet dafür
    /// kurz neu (wie beim Laden eines Plug-ins).
    func setRenderRate(_ rate: Double?, for id: UUID) {
        let r = rate.flatMap { InstrumentChannelData.renderRates.contains($0) ? $0 : nil }
        guard let idx = channels.firstIndex(where: { $0.id == id }), channels[idx].source.isInstrument,
              channels[idx].renderRate != r else { return }                 // Aux folgt dem Instrument
        channels[idx].renderRate = r
        if let l = live[id], l.instrument != nil, engineStorage != nil {
            let running = graph.isRunning
            if running { graph.stop() }
            removeObserver(l)
            if rewire(l) { installObserver(l) }    // Rate des Instruments → Frames je Host-Tick
            if running, !isRecoveringPlugins { graph.start() }
            updateRouteLatencies()
            diagnostics.event("renderRate", ["channel": channels[idx].name, "rate": r ?? 0])
        }
        onProjectChange?()
    }

    /// Abtastrate des Ausgabegeräts (nil, solange keines bekannt ist).
    var outputSampleRate: Double? { graph.displaySampleRate }

    /// Rate, die der Ausgang haben wird (Import vor dem ersten Kanal, Zeitachse Z1a, Codex 109-7): legt die Engine bei
    /// Bedarf an, ohne sie zu starten — dieselbe Engine, an die der gleich angelegte Kanal kommt.
    /// Immer frisch aus dem Ausgang, nie aus der zwischengespeicherten Anzeige (Codex 111-4): die neue Quelle liest
    /// ihre Rate beim Einbau ebenso frisch.
    func preparedOutputSampleRate() -> Double? {
        _ = graph.engine()
        return graph.mixFormat?.sampleRate
    }

    /// Tatsächliche Rate des Instruments (Anzeige, Tests).
    func instrumentRenderRate(_ id: UUID) -> Double? { live[id]?.instrument?.outputFormat(forBus: 0).sampleRate }

    /// Bestätigt vor jedem Start der Engine (sie steht) die Host-Blöcke aller geladenen
    /// Plug-ins (v1.17.10, Codex A17-09; Zeitpunkt v1.18.10). Befund A17-09: ein ausgelagertes
    /// Instrument verlor sie bei einem Neustart der Engine. Befund v1.18.10 (iMac, macOS 12):
    /// Setzen, während das Plug-in im Hostprozess rendert, lässt AUHostingServiceXPC abstürzen
    /// (Odin2 → transportStateProc → leerer Funktionszeiger) — deshalb nur hier. Gesetzt wird
    /// nur, wenn der Getter leer ist — dieselbe Bindung, vermerkt in der Diagnose.
    private func reaffirmHostBindings(force: Bool = false) {
        for l in live.values {
            if let unit = l.instrument, let b = l.hostBinding { plugins.reaffirm(b, unit, force: force) }
            for (i, token) in l.effectTokens.enumerated() {
                if let unit = l.effects[i], let b = l.effectHostBindings[token] { plugins.reaffirm(b, unit, force: force) }
            }
        }
    }

    /// Nachprüfung nach jedem Start (A17-09, v1.18.10): Bindungen, die seither rendern, aber
    /// nicht gerufen werden, bekommen ihre Blöcke einmal zurück. Ein späterer Start entwertet
    /// eine noch ausstehende Prüfung.
    private var hostCheckGeneration = 0
    private func scheduleHostBlockCheck() {
        hostCheckGeneration &+= 1
        let gen = hostCheckGeneration
        var marks: [(HostBinding, AVAudioUnit, PluginLifecycle.UseMark)] = []
        for l in live.values {
            if let u = l.instrument, let b = l.hostBinding { marks.append((b, u, plugins.mark(b))) }
            for (i, t) in l.effectTokens.enumerated() {
                if let u = l.effects[i], let b = l.effectHostBindings[t] { marks.append((b, u, plugins.mark(b))) }
            }
        }
        guard !marks.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.hostCheckDelay) { [weak self] in
            guard let self, gen == self.hostCheckGeneration, self.graph.isRunning else { return }
            for (b, u, m) in marks where self.isLive(b) { self.plugins.restoreIfUnused(b, u, since: m) }
        }
    }
    static let hostCheckDelay: TimeInterval = 0.3

    /// Gehört die Bindung noch zu einem geladenen Plug-in?
    private func isLive(_ b: HostBinding) -> Bool {
        live.values.contains { $0.hostBinding === b || $0.effectHostBindings.values.contains { $0 === b } }
    }

    private func adoptNewNodes(_ nodes: [AVAudioNode]) {
        if !isRecoveringPlugins, graph.adopt(nodes) { diagnostics.event("restart", ["reason": "newNodes"]) }
    }

    private func updateEngineRunning() {
        guard engineStorage != nil else { return }
        if metronomeWanted, metronomeNode == nil, !isRecoveringPlugins { installMetronome() }
        else if !metronomeWanted, metronomeNode != nil { removeMetronome() }
        let needed = metronomeWanted || live.values.contains { $0.instrument != nil || $0.source != nil || $0.linearNode != nil }
        if needed, !graph.isRunning, !isRecoveringPlugins {
            graph.installMasterTap()
            graph.start()
        } else if !needed, graph.isRunning {
            graph.stop()
            masterMeter.reset()
            live.values.forEach { $0.meter.reset() }
        }
        if isAudioRunning != graph.isRunning {
            isAudioRunning = graph.isRunning
            if !graph.isRunning { ioBufferObserved() }        // wieder vom Standardgerät
        }
        loops.devices.refresh()
        updateWatchdog(needed: needed)
    }

    // MARK: - Pegelmessung
    //
    // Taps liefern auf einem Hilfsthread der Audio-Engine (nicht im Renderblock) und
    // schreiben nur zwei Atomics. Sie werden nur gesetzt, wenn ein Ausgabeformat bekannt
    // ist, und IMMER entfernt, bevor ein Knoten neu verbunden oder abgehängt wird —
    // AVFAudio wirft sonst nicht abfangbare Ausnahmen.

    /// Nur am angeschlossenen Mixer (v1.20.162, Format siehe `hook`); `hook` setzt sie beim Anschluss.
    private func installMeterTap(_ l: Live) {
        guard !l.tapInstalled, l.hooked, mixFormat() != nil else { return }
        let meter = l.meter
        l.mixer.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, time in
            meter.bounce.feed(buffer, time)
            meter.feed(buffer)
        }
        l.tapInstalled = true
    }

    private func removeMeterTap(_ l: Live) {
        guard l.tapInstalled else { return }
        l.mixer.removeTap(onBus: 0)
        l.tapInstalled = false
        l.meter.reset()
    }


    private func instantiate(_ ref: PluginRef, completion: @escaping (AVAudioUnit?) -> Void) {
        plugins.instantiate(ref, completion: completion)
    }

    // MARK: - Render-Observer (Übergabe an den Audio-Thread)

    private func removeObserver(_ l: Live) {
        plugins.removeObserver(l.observerToken, from: l.instrument)
        l.observerToken = nil
    }

    /// Hängt die Warteschlange des Kanals an den Render-Durchlauf seines Instruments.
    private func installObserver(_ l: Live) {
        removeObserver(l)
        guard let unit = l.instrument else { return }
        l.observerToken = plugins.installInstrumentObserver(unit, queue: queues[l.slot], binding: l.hostBinding,
                                                            occupancy: queue(l.slot).occupancyEpoch)
    }

    /// Belegt für einen geladenen Effekt einen Platz im Block `effectQueues` (v1.17.1); der
    /// Render-Observer kommt nach dem Verdrahten (`installEffectObserver`).
    ///
    /// Der Observer läuft auf dem Audio-Thread, bevor der Effekt rendert, und plant Parameter
    /// wie beim Instrument mit Sample-Offset ein — sie gelten für denselben Block. Er fängt
    /// nur die Warteschlange (unretained, das Rack hält den Block) und den Schedule-Block.
    @discardableResult
    private func reserveEffectQueue(_ l: Live, token: UUID) -> Int? {
        releaseEffectQueue(l, token: token)
        guard let slot = freeEffectQueues.popLast() else { return nil }
        l.effectQueueSlots[token] = slot
        let q = effectQueue(slot)
        q.prefault()
        q.invalidate(); q.beginOccupancy(); q.setActive(true)
        updateRouteLatencies()
        return slot
    }

    /// Render-Observer des Effekts (nach dem Verdrahten: Abtastrate steht fest).
    private func installEffectObserver(_ l: Live, token: UUID, unit: AVAudioUnit) {
        guard let slot = l.effectQueueSlots[token] else { return }
        l.effectObserverTokens[token] = plugins.installEffectObserver(unit, queue: effectQueues[slot],
                                                                      binding: l.effectHostBindings[token])
    }

    /// Gibt den Platz eines Effekts frei: Observer ab, Belegung beendet (verspätete Ereignisse
    /// für ihn erreichen einen späteren Effekt auf diesem Platz nie), Platz zurück.
    private func releaseEffectQueue(_ l: Live, token: UUID) {
        if let t = l.effectObserverTokens.removeValue(forKey: token) {
            plugins.removeObserver(t, from: l.effectTokens.firstIndex(of: token).flatMap { l.effects[$0] })
        }
        catalog.effectUnloaded(token: token)
        l.effectHostBindings[token] = nil
        guard let slot = l.effectQueueSlots.removeValue(forKey: token) else { return }
        let q = effectQueue(slot)
        q.setActive(false); q.invalidate(); q.beginOccupancy()
        freeEffectQueues.append(slot)
    }

    // MARK: - Audio-Loop-Kanäle (v1.15.0)

    /// Legt einen Audio-Loop-Kanal an (Quelle: Loop-Spieler).
    @discardableResult
    func addAudioLoopChannel(name: String) -> UUID? {
        guard canAddChannel, let slot = freeSlots.popLast() else { return nil }
        let data = InstrumentChannelData(name: name, source: .audioLoop(AudioLoopSettings()))
        install(data, slot: slot)
        channels.append(data)
        updateEngineRunning()
        onRoutingChange?(); onProjectChange?()
        return data.id
    }

    func restoreInstrument(_ data: InstrumentChannelData, at index: Int) {
        guard data.source.isInstrument, channel(data.id) == nil, canAddChannel,
              let slot = freeSlots.popLast() else { return }
        channels.insert(data, at: min(index, channels.count))
        install(data, slot: slot, holdHook: true)
        if data.out != nil || !data.sends.isEmpty { syncSends(data.id) }
        applyMixToAll()
        if let ref = data.instrument { loadInstrument(ref, into: data.id) }
        for (i, ref) in data.effects.enumerated() { loadEffect(ref, into: data.id, at: i) }
        onRoutingChange?(); onProjectChange?()
        updateEngineRunning()
    }

    struct TakenLoop {
        let data: InstrumentChannelData
        let index: Int
        let storage: AudioLoopStorage?
        let unrestored: AudioLoopFile?
        let pass: (available: Bool, pass: UInt32)
    }

    func takeAudioLoopChannel(_ id: UUID) -> TakenLoop? {
        guard let idx = channels.firstIndex(where: { $0.id == id }), channels[idx].audioLoop != nil,
              let core = loops.core(for: id), core.isQuiescent, loops.settleTake(id) else { return nil }
        captureStates()
        let taken = TakenLoop(data: channels[idx], index: idx, storage: loops.assets[id],
                              unrestored: loops.assets.unrestored[id], pass: core.passUndoState)
        removeChannel(id, preserveTrackOutputs: true)
        return taken
    }

    func putAudioLoopChannel(_ taken: TakenLoop) {
        let data = taken.data
        guard channel(data.id) == nil, canAddChannel, let slot = freeSlots.popLast() else { return }
        channels.insert(data, at: min(taken.index, channels.count))
        install(data, slot: slot)
        if data.out != nil || !data.sends.isEmpty { syncSends(data.id) }
        loops.put(taken.storage, for: data.id)
        if let file = taken.unrestored { loops.assets.retainUnrestored(file) }
        loops.core(for: data.id)?.restorePassUndo(taken.pass)
        for (i, ref) in data.effects.enumerated() { loadEffect(ref, into: data.id, at: i) }
        updateEngineRunning()
        onRoutingChange?(); onProjectChange?()
    }

    // MARK: - Lineare Audiokanäle (v1.20.175)

    /// Legt einen linearen Audiokanal an (Quelle: Regionen auf dem Zeitstrahl).
    @discardableResult
    func addLinearChannel(name: String) -> UUID? {
        guard canAddChannel, let slot = freeSlots.popLast() else { return nil }
        // Eigene Farbe je Spur (15.12.2026): die nächste der Palette nach den vorhandenen Audiospuren.
        var settings = LinearAudioSettings()
        settings.colorIndex = (channels.filter { $0.audioLinear != nil }.count + 4) % VintageTheme.trackColors.count
        let data = InstrumentChannelData(name: name, source: .audioLinear(settings))
        install(data, slot: slot)
        channels.append(data)
        updateEngineRunning()
        onRoutingChange?(); onProjectChange?()
        return data.id
    }

    /// Entnimmt einen linearen Audiokanal (Undo des Anlegens, Entfernen mit Undo). Die Dateien bleiben.
    func takeLinearChannel(_ id: UUID) -> (data: InstrumentChannelData, index: Int)? {
        guard let idx = channels.firstIndex(where: { $0.id == id }), channels[idx].audioLinear != nil else { return nil }
        captureStates()
        let taken = (data: channels[idx], index: idx)
        removeChannel(id)
        return taken
    }

    /// Setzt einen entnommenen linearen Kanal mit derselben Identität wieder ein.
    func putLinearChannel(_ data: InstrumentChannelData, index: Int) {
        guard channel(data.id) == nil, canAddChannel, let slot = freeSlots.popLast() else { return }
        install(data, slot: slot)
        channels.insert(data, at: min(index, channels.count))
        for (i, ref) in data.effects.enumerated() { loadEffect(ref, into: data.id, at: i) }
        if data.out != nil || !data.sends.isEmpty { syncSends(data.id) }
        updateEngineRunning()
        onRoutingChange?(); onProjectChange?()
    }

    /// Einstellungen (Regionen) eines linearen Kanals setzen (Main). Undo trägt der Aufrufer.
    func setLinearSettings(_ settings: LinearAudioSettings, for id: UUID) {
        var new = settings; new.clamp()
        mutate(id) { $0.audioLinear = new }
    }

    /// Verbindet Gain → (Pre-Fader-Stufe → Pre-Sends) → (Automationsstufe = Fader) → (Gate nach dem Fader) → Kanal-Mixer.
    /// Erst die Zuleitung, dann der Ausgang der Stufe: der Zweig hat beim Anhängen schon eine Quelle.
    ///
    /// Gate nach dem Fader (v1.20.323, Codex R74-07): hinter der Automationsstufe, die dann den Fader trägt
    /// (`wantsAutoStage`); der Mixer danach regelt nur Stumm/Solo. Bis die Stufe eingebaut ist (im Lauf zurückgestellt,
    /// R18-05), sitzt das Gate wie bis v1.20.322 vor dem Pre-Abgriff.
    private func wireFader(_ l: Live) {
        guard let e = engineStorage else { return }
        let format = mixFormat()
        // Automationsstufe (v1.20.240) vor dem Mixer, hinter dem Pre-Abgriff: Pre-Sends folgen ihr nicht.
        let faderIn: AVAudioNode = l.autoStage ?? l.mixer
        let target: AVAudioNode = l.preSend ?? faderIn
        if let gp = l.gatePost, l.autoStage == nil {
            e.connect(l.gain, to: gp, format: format)
            e.connect(gp, to: target, format: format)
        } else {
            e.connect(l.gain, to: target, format: format)
        }
        if let a = l.autoStage {
            if let gp = l.gatePost {
                e.connect(a, to: gp, format: format)
                e.connect(gp, to: l.mixer, format: format)
            } else {
                e.connect(a, to: l.mixer, format: format)
            }
        }
        if let p = l.preSend { connectPreStage(l, p, e: e) }
    }

    /// Knoten, dessen Ausgang in Pre-Abgriff bzw. Fader führt: das Gate nach dem Fader nur, solange es (ohne Stufe)
    /// davor sitzt.
    private func faderFeed(_ l: Live) -> AVAudioNode {
        if let gp = l.gatePost, l.autoStage == nil { return gp }
        return l.gain
    }

    /// Quelle des Kanals: rendert Mithören und Loop des Kerns dieses Slots.
    private func installLoopSource(_ l: Live) {
        guard let e = engine() else { return }
        if let old = l.source { e.detach(old) }
        let format = mixFormat() ?? AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let sr = format.sampleRate
        let core = loops.cores[l.slot]
        let queue = queues[l.slot]
        let tpfNominal = Self.hostTicksPerSecond / sr
        let clock = DeviceClockBox()
        let node = AVAudioSourceNode(format: format) { _, timestamp, frameCount, abl -> OSStatus in
            let list = UnsafeMutableAudioBufferListPointer(abl)
            guard list.count > 0, let lp = list[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let rp = list.count > 1 ? (list[1].mData?.assumingMemoryBound(to: Float.self) ?? lp) : lp
            let ts = timestamp.pointee
            // Geglättete Gerätezeit (v1.20.41, DeviceClock): kein Zittern der Zeitstempel im Loop.
            var host: UInt64 = 0, rate = 1.0, jump = true
            if ts.mFlags.contains(.hostTimeValid) {
                let sm = clock.clock.smooth(sampleTime: ts.mSampleTime, sampleValid: ts.mFlags.contains(.sampleTimeValid),
                                            host: ts.mHostTime, frames: Int(frameCount), nominal: tpfNominal,
                                            ticksPerSecond: Self.hostTicksPerSecond)
                host = sm.host; rate = sm.ticksPerFrame / tpfNominal; jump = sm.discontinuity
            } else {
                clock.clock.reset()
            }
            core._withUnsafeGuaranteedRef { c in
                // Noten der Slice-Spuren (v1.20.32) als Auslöser, dann rendern. Offsets der
                // Warteschlange bleiben Offsets (v1.20.35, Codex LR-02): die Kettenlatenz ist
                // dort schon abgezogen, der Kern schiebt nur die Materialposition vor.
                let tpf = tpfNominal * (rate > 0.98 && rate < 1.02 ? rate : 1)
                queue._withUnsafeGuaranteedRef { q in
                    q.render(hostStart: host, hostValid: host != 0, frames: Int(frameCount),
                             ticksPerFrame: tpf) { off, packed in
                        c.pushTrigger(offset: off, packed: packed)
                    }
                }
                c.renderOutput(host: host, frames: Int(frameCount), sampleRate: sr, rateScalar: rate,
                               discontinuity: jump, l: lp, r: rp)
            }
            return noErr
        }
        e.attach(node)
        l.source = node
        rewire(l)
    }

    // MARK: - Metronom (v1.20.333)

    /// Klick-Erzeuger (Metronom und Einzähler); lebt so lange wie das Rack.
    let metronome = MetronomeCore()
    private var metronomeNode: AVAudioSourceNode?
    /// Metronom oder Einzähler eingeschaltet (Main): die Engine läuft dann auch ohne Kanäle, die Klickquelle hängt
    /// an der Summe. Aus: Quelle ab, Engine nur noch nach Bedarf der Kanäle.
    var metronomeWanted = false {
        didSet {
            guard metronomeWanted != oldValue, graph.faulted == nil else { return }
            if metronomeWanted, engineStorage == nil { _ = engine() }
            updateEngineRunning()
        }
    }

    /// Klickquelle im Format des Ausgangs an den Main-Mixer (neu bei Formatwechsel).
    private func installMetronome() {
        guard let e = engine() else { return }
        removeMetronome()
        let format = mixFormat() ?? AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let sr = format.sampleRate
        // Der Knoten hält Klick und Takt selbst (Codex R75-02): scheitert ein Anhalten, kann der Graph das Rack
        // überleben. Gehalten über `keep` (Fang ohne Zugriff im Render), freigegeben mit dem Block.
        let core = Unmanaged.passRetained(metronome)
        let sync = Unmanaged.passRetained(hostSync)
        let keep = RenderRetain { core.release(); sync.release() }
        let tpfNominal = Self.hostTicksPerSecond / sr
        let clock = DeviceClockBox()
        clock.publish()
        let node = AVAudioSourceNode(format: format) { [keep] _, timestamp, frameCount, abl -> OSStatus in
            _ = keep
            let list = UnsafeMutableAudioBufferListPointer(abl)
            guard list.count > 0, let lp = list[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let rp = list.count > 1 ? (list[1].mData?.assumingMemoryBound(to: Float.self) ?? lp) : lp
            let n = Int(frameCount)
            lp.update(repeating: 0, count: n)
            if rp != lp { rp.update(repeating: 0, count: n) }
            let ts = timestamp.pointee
            clock.acquire()
            var host: UInt64 = 0, tpf = tpfNominal
            if ts.mFlags.contains(.hostTimeValid) {
                let sm = clock.clock.smooth(sampleTime: ts.mSampleTime, sampleValid: ts.mFlags.contains(.sampleTimeValid),
                                            host: ts.mHostTime, frames: n, nominal: tpfNominal,
                                            ticksPerSecond: Self.hostTicksPerSecond)
                host = sm.host
                let rate = sm.ticksPerFrame / tpfNominal
                if rate > 0.98 && rate < 1.02 { tpf = sm.ticksPerFrame }
            } else {
                clock.clock.reset()
            }
            sync._withUnsafeGuaranteedRef { hs in
                core._withUnsafeGuaranteedRef { $0.render(host: host, frames: n, tpf: tpf, sampleRate: sr, hostSync: hs,
                                                           l: lp, r: rp) }
            }
            return noErr
        }
        // Über die abgesicherten Graph-Wege, bei laufender Engine mit angehaltenem Renderweg (Codex R75-01).
        graph.paused(if: graph.isRunning) {
            guard graph.attach(node) else { return }
            if let fault = graph.connect(node, to: e.mainMixerNode, format: format) {
                diagnostics.event("metronomeConnectFault", ["fault": fault])
                graph.detach(node)
                return
            }
            metronomeNode = node
        }
    }

    private func removeMetronome() {
        guard let n = metronomeNode else { return }
        metronomeNode = nil
        guard engineStorage != nil else { return }
        graph.paused(if: graph.isRunning) {
            guard graph.disconnectOutput(n) else { return }
            graph.detach(n)
        }
    }

    /// Quelle einer linearen Audiospur (v1.20.175): rendert die vorgeladenen Pakete an der Lage im Stück.
    private func installLinearSource(_ l: Live) {
        guard let e = engine() else { return }
        if let old = l.linearNode { e.detach(old) }
        let format = mixFormat() ?? AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let sr = format.sampleRate
        let src = Unmanaged.passUnretained(linear.source(slot: l.slot, rate: sr))   // lebt so lange wie der Controller
        let tpfNominal = Self.hostTicksPerSecond / sr
        let clock = DeviceClockBox()
        clock.publish()
        let node = AVAudioSourceNode(format: format) { _, timestamp, frameCount, abl -> OSStatus in
            let list = UnsafeMutableAudioBufferListPointer(abl)
            guard list.count > 0, let lp = list[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let rp = list.count > 1 ? (list[1].mData?.assumingMemoryBound(to: Float.self) ?? lp) : lp
            let n = Int(frameCount)
            lp.update(repeating: 0, count: n)
            if rp != lp { rp.update(repeating: 0, count: n) }
            guard src._withUnsafeGuaranteedRef({ $0.deviceEnabled.load(ordering: .relaxed) }) else { return noErr }
            let ts = timestamp.pointee
            clock.acquire()
            var host: UInt64 = 0, tpf = tpfNominal, jump = false
            if ts.mFlags.contains(.hostTimeValid) {
                let sm = clock.clock.smooth(sampleTime: ts.mSampleTime, sampleValid: ts.mFlags.contains(.sampleTimeValid),
                                            host: ts.mHostTime, frames: n, nominal: tpfNominal,
                                            ticksPerSecond: Self.hostTicksPerSecond)
                host = sm.host
                jump = sm.discontinuity                    // Lücke im Gerätezähler: neu ansetzen (R9b-09)
                let rate = sm.ticksPerFrame / tpfNominal
                if rate > 0.98 && rate < 1.02 { tpf = sm.ticksPerFrame }
            } else {
                clock.clock.reset()
            }
            src._withUnsafeGuaranteedRef { $0.render(host: host, frames: n, tpf: tpf, discontinuity: jump, l: lp, r: rp) }
            return noErr
        }
        e.attach(node)
        l.linearNode = node
        rewire(l)
    }

    /// Einstellungen eines Audio-Loop-Kanals ändern (Länge nur, solange der Loop leer ist).
    func setAudioLoopSettings(_ s: AudioLoopSettings, for id: UUID) {
        guard let old = channel(id)?.audioLoop, old != s else { return }
        var new = s; new.clamp()
        if let core = loopCore(for: id), core.hasMaterial || !core.isQuiescent {
            new.bars = old.bars; new.meter = old.meter; new.clamp()
        }
        mutate(id) { $0.audioLoop = new }
        loops.configure(id, new)
        loops.updateInputNeeded()
        loops.kickDisplays()
    }

    /// Kanal, der gerade eingebaut wird: seine Automationsstufe folgt den Daten des Einbaus, nicht `channels`.
    private var installingChannel: UUID?

    /// Gate der linearen Spur vor bzw. nach dem Fader (v1.20.321; am Eingang sitzt es in der Aufnahmeseite). Wie beim
    /// Loop-Kanal; Latenzen neu nur, wenn ein Gate ein- oder ausgebaut wurde.
    private func configureLinearGate(_ l: Live, id: UUID, _ g: GateSettings, syncStage: Bool = true) {
        let before = (l.gatePre != nil, l.gatePost != nil)
        setGate(.preFader, g, in: l)
        setGate(.postFader, g, in: l)
        if syncStage, !transportRunning { syncAutoStage(l, id: id) }   // Stufe für das Gate nach dem Fader (R74-07)
        if before != (l.gatePre != nil, l.gatePost != nil) { updateRouteLatencies() }
    }

    /// Setzt das Gate an einem Ort (Pre/Post) ein, stellt es ein oder nimmt es heraus.
    private func setGate(_ position: GatePosition, _ g: GateSettings, in l: Live) {
        let wanted = g.position == position
        let current = position == .preFader ? l.gatePre : l.gatePost
        if let unit = current {
            if wanted { (unit.auAudioUnit as? GateAudioUnit)?.control.apply(g, enabled: true); return }
            removeGate(position, from: l)
            return
        }
        guard wanted else { return }
        // Eigene, im Prozess registrierte Komponente: synchron anlegen (kein Ladeauftrag).
        guard let e = engine() else { return }
        let unit = AVAudioUnitEffect(audioComponentDescription: GateAudioUnit.componentDescription)
        (unit.auAudioUnit as? GateAudioUnit)?.control.apply(g, enabled: true)
        e.attach(unit)
        if position == .preFader {
            l.gatePre = unit
            rewire(l)
        } else {
            removeMeterTap(l)
            e.disconnectNodeOutput(l.gain)
            if let a = l.autoStage { e.disconnectNodeOutput(a) }
            l.gatePost = unit
            wireFader(l)
            installMeterTap(l)
            adoptNewNodes([unit])
        }
    }

    private func removeGate(_ position: GatePosition, from l: Live) {
        guard let e = engineStorage else { return }
        if position == .preFader, let unit = l.gatePre {
            e.disconnectNodeOutput(unit)
            l.gatePre = nil
            e.detach(unit)
            rewire(l)
        } else if position == .postFader, let unit = l.gatePost {
            removeMeterTap(l)
            e.disconnectNodeOutput(l.gain)
            if let a = l.autoStage { e.disconnectNodeOutput(a) }
            e.disconnectNodeOutput(unit)
            l.gatePost = nil
            e.detach(unit)
            wireFader(l)
            installMeterTap(l)
        }
    }

    // Aufnahme, Material, Transport, Latenzmessung, Speichern: `AudioLoopController`.

    /// Scharfschalten (true) oder Aufnahme beenden (false).
    func setLoopRecording(_ on: Bool, for id: UUID, bpm: Double, quartersPerBar: Double = 4, pedalUnit: Int = 0) {
        loops.setRecording(on, for: id, bpm: bpm, quartersPerBar: quartersPerBar, pedalUnit: pedalUnit)
    }
    /// Undo/Redo des letzten Durchlaufs (Rückgabe für den versionsgebundenen Dokument-Undo).
    @discardableResult
    func undoLoop(_ id: UUID) -> (old: AudioLoopStorage, new: AudioLoopStorage)? { loops.undo(id) }
    /// Löscht das Material (nur im Ruhezustand). Rückgabe: der gelöste Speicher (für Undo).
    @discardableResult
    func clearLoop(_ id: UUID) -> AudioLoopStorage? {
        let old = loops.clear(id)
        if old != nil { dropSpontaneousMeter(id) }
        return old
    }

    /// Leere Spur: eine aus einer spontanen Aufnahme übernommene Länge fällt weg (sonst sperrt sie die freie Aufnahme und
    /// gilt beim nächsten Tritt als Vorgabe); eine im Menü gewählte Vorgabe bleibt (v1.20.479).
    private func dropSpontaneousMeter(_ id: UUID) {
        guard var s = channel(id)?.audioLoop, let m = s.meter, m.preset != true else { return }
        s.meter = nil; s.clamp()
        mutate(id) { $0.audioLoop = s }
        loops.configure(id, s)
        loops.kickDisplays()
    }
    /// Versionsgebundener Tausch des Materials (Dokument-Undo, Codex M2).
    @discardableResult
    func exchangeLoop(_ id: UUID, expected: AudioLoopStorage?, with new: AudioLoopStorage?,
                      keepUndo: Bool) -> Bool {
        guard loops.exchange(id, expected: expected, with: new, keepUndo: keepUndo) else { return false }
        if new == nil { dropSpontaneousMeter(id) }
        // Geladene Datei (v1.20.33) bringt ihre eigene Taktzahl mit: Einstellung folgt dem Material.
        if let st = new, var s = channel(id)?.audioLoop,
           case let m = st.meter.map({ var m = $0; m.preset = s.meter?.preset; return m }), s.bars != st.bars || s.meter != m {
            s.meter = m; s.bars = st.bars; s.clamp()
            mutate(id) { $0.audioLoop = s }
            loops.configure(id, s)
            loops.kickDisplays()
        }
        return true
    }
    /// Aktuelles Material eines Loop-Kanals (Main), z. B. zum Ausgeben als WAV.
    func loopMaterial(_ id: UUID) -> AudioLoopStorage? { loops.assets[id] }

    /// Transport angehalten: Anker stoppen (zur Host-Zeit `at`, Standard jetzt), alle
    /// Aufnahmen beenden.
    func transportStopped(at host: UInt64 = mach_absolute_time(), session: UInt32? = nil) {
        hostSync.stop(at: host, session: session)   // Songende hat der Tick schon gesetzt (A17-01)
        loops.transportStopped(at: host)
        transportRunning = false
        // Automation (v1.20.240): Stufen kehren zum Handwert zurück, übrige Stützpunkte verfallen.
        // Automation (R18-01): Rückgabe an der Stoppkante dieser Sitzung; spätere Sitzungen bleiben gültig.
        for l in live.values {
          for (_, k) in stagedLanes(l) {
            let r = automationRing(l.slot, lane: k)
            let a = r.advanceHost.load(ordering: .relaxed)
            r.releaseSession.store(session ?? r.lastSession.load(ordering: .relaxed), ordering: .relaxed)
            r.releaseAt.store(max(1, host > a ? host - a : 1), ordering: .releasing)
          }
        }
        updateFaderDisplayTimer()
        // Im Lauf zurückgestellte Ein-/Ausbauten der Stufe.
        for (id, l) in live where (l.autoStage != nil) != (channel(id).map(wantsAutoStage) ?? false) { syncAutoStage(l, id: id) }
        for (id, l) in live where channel(id).map({ sendStagesDiffer(l, $0) }) == true { syncSends(id) }
        updateRouteLatencies()      // ausstehende Zweigpläne, sofern der Transport schon ruht
    }
    func transportStarted() { transportRunning = true; loops.transportStarted(); updateFaderDisplayTimer() }

    static var probeTimeout: TimeInterval { AudioLoopController.probeTimeout }
    func measureLoopLatency(_ id: UUID) { loops.measureLatency(id) }
    func updateInputNeeded() { loops.updateInputNeeded() }

    func loopFiles() -> [AudioLoopFile]? { loops.files() }
    func loopSaveJobs() -> [(id: UUID, job: AudioLoopAssets.SaveJob)] { loops.saveJobs() }
    func adoptEncodedLoop(_ file: AudioLoopFile, storage: AudioLoopStorage, version: Int, for id: UUID) {
        loops.adoptEncoded(file, storage: storage, version: version, for: id)
    }
    @discardableResult
    func restoreLoops(_ files: [AudioLoopFile]) -> Int { loops.restore(files) }
    func loopFrames(_ id: UUID) -> Int { loops.frames(id) }

    // MARK: - Test-Zugang

    #if DEBUG
    /// Bindet Material ohne Aufnahme (Tests).
    func _setLoopStorage(_ st: AudioLoopStorage, for id: UUID) { loops._setStorage(st, for: id) }
    func _liveInstrument(_ id: UUID) -> AVAudioUnit? { live[id]?.instrument }
    /// Gain-Stufe des Kanals (Tap vor Stumm/Panorama, Messungen).
    func _liveGain(_ id: UUID) -> AVAudioNode? { live[id]?.gain }
    func _isHooked(_ id: UUID) -> Bool { live[id]?.hooked ?? false }
    func _liveMixer(_ id: UUID) -> AVAudioNode? { live[id]?.mixer }
    func _liveGatePost(_ id: UUID) -> AVAudioNode? { live[id]?.gatePost }
    func _liveAutoStageNode(_ id: UUID) -> AVAudioNode? { live[id]?.autoStage }
    /// Summierer eines Bus-Kanals (v1.20.158).
    func _busInput(_ id: UUID) -> AVAudioMixerNode? { live[id]?.busInput }
    /// Sendziele des Kanalmixers im Graph: Summierer der Busse mit Pegel.
    /// Tests (R24-02): Anschlussfehler am Graphen einspeisen.
    var _connectFault: ((AVAudioNode) -> String?)? {
        get { graph._connectFault } set { graph._connectFault = newValue }
    }
    /// Tests: Zahl der Stufen, die auf ihr Ablösen warten (R24-02).
    func _retiringStages(_ id: UUID) -> Int { live[id]?.retiringStages.count ?? 0 }
    func _sendTargets(_ id: UUID) -> [(bus: UUID, volume: Float, pre: Bool)] {
        guard let l = live[id] else { return [] }
        func targets(_ from: AVAudioMixerNode?, _ map: [UUID: AVAudioNodeBus], pre: Bool) -> [(bus: UUID, volume: Float, pre: Bool)] {
            guard let from else { return [] }
            return map.compactMap { busID, bus in
                guard let input = live[busID]?.busInput, let e = engineStorage,
                      graph.outputPoints(from, bus: 0).contains(where: { $0.node === input && $0.bus == bus })
                else { return nil }
                return (busID, from.destination(forMixer: input, bus: bus)?.volume ?? -1, pre)
            }
        }
        return targets(l.mixer, l.sendBusses, pre: false) + targets(l.preSend, l.preBusses, pre: true)
    }
    /// Abfragen der Verbindungen, die warfen (v1.20.159; muss 0 bleiben).
    var _outputQueryFaults: Int { graph.outputQueryFaults }
    /// Pre-Fader-Stufe vorhanden und zwischen Gain und Kanalmixer (v1.20.159).
    func _preStage(_ id: UUID) -> (present: Bool, feedsMixer: Bool, volume: Float) {
        guard let l = live[id], let p = l.preSend, let e = engineStorage else { return (false, false, 0) }
        let feeds = graph.outputPoints(p, bus: 0).contains { $0.node === l.mixer && $0.bus == 0 }
        return (true, feeds, p.outputVolume)
    }
    func _channelAudible(_ id: UUID) -> Bool { (live[id]?.mixer.outputVolume ?? 0) > 0 }
    /// Neuaufbau wie nach einem Gerätewechsel (Tests).
    func _rebuildGraph() { rebuildGraph() }
    func _liveMainLink(_ id: UUID) -> AVAudioNode? { live[id]?.mainLink }
    /// Erster Knoten des Aux-Zweigs (Ratenstufe, sonst erster Effekt, sonst Gain).
    func _liveAuxTarget(_ id: UUID) -> AVAudioNode? { live[id].map { auxHead($0) } }
    func _liveBranchDelay(_ id: UUID) -> BranchDelayUnit? { live[id]?.branchDelay?.auAudioUnit as? BranchDelayUnit }
    func _appliedBranchPlan(_ id: UUID) -> BranchPlan? { appliedBranchPlans[id] }
    /// Busausgleich (v1.20.238): trockene Stufe eines Kanals, Ziele seines Mixers.
    func _liveDryDelay(_ id: UUID) -> BranchDelayUnit? { live[id]?.dryDelay?.auAudioUnit as? BranchDelayUnit }
    func _mixerTargets(_ id: UUID) -> [AVAudioNode] { live[id].map { graph.outputPoints($0.mixer).compactMap(\.node) } ?? [] }
    func _dryNode(_ id: UUID) -> AVAudioNode? { live[id]?.dryDelay }
    func _dryFeedsSum(_ id: UUID) -> Bool {
        guard let d = live[id]?.dryDelay, let e = engineStorage else { return false }
        return graph.outputPoints(d).contains { $0.node === e.mainMixerNode }
    }
    var _engineRunning: Bool { engineStorage?.isRunning ?? false }
    /// Neu gesetzte Host-Blöcke des Instruments seit dem Laden (Diagnose).
    func _instrumentHostReinstalls(_ id: UUID) -> Int? {
        live[id]?.hostBinding?.reinstalls.load(ordering: .relaxed)
    }
    /// Renderdurchläufe des Instruments (Vor-Render-Observer) — belegt, dass es rendert.
    func _instrumentPreRenders(_ id: UUID) -> Int? {
        live[id].map { queue($0.slot).preRenders.load(ordering: .relaxed) }
    }
    /// Starts der Engine seit Anlegen und ihr echter Laufzustand (Tests, v1.18.38).
    var _graphStarts: Int { graph.starts }
    var _graphIsRunning: Bool { graph.isRunning }
    var _pausedRebuilds: Int { graph.pausedRebuilds }
    func _liveEffect(_ id: UUID, at i: Int) -> AVAudioUnit? {
        guard let l = live[id], l.effects.indices.contains(i) else { return nil }
        return l.effects[i]
    }
    var _engineIsRunning: Bool { engineStorage?.isRunning ?? false }
    /// Knoten hinter der Freeze-Quelle (nil = keiner).
    func _nodeAfterFreeze(_ id: UUID) -> AVAudioNode? {
        guard let n = live[id]?.freezeNode, let e = engineStorage else { return nil }
        return graph.outputPoints(n, bus: 0).first?.node
    }
    func _gain(_ id: UUID) -> AVAudioNode? { live[id]?.gain }
    func _freezeAdvance(_ id: UUID) -> UInt64 { live[id].map { freezeCore($0.slot).queue.latencyAdvance } ?? 0 }
    var _engineStarts: Int { graph.starts }
    /// Renderressourcen der Kanalknoten (Diagnose): Instrument, Gain, Mixer.
    func _allocation(_ id: UUID) -> String {
        guard let l = live[id] else { return "-" }
        func f(_ n: AVAudioNode?) -> String { n.map { $0.auAudioUnit.renderResourcesAllocated ? "1" : "0" } ?? "n" }
        return "inst \(f(l.instrument)) gain \(f(l.gain)) mix \(f(l.mixer))"
    }
    /// Tatsächlich anliegender Kanalpegel als linearer Gain (Gain-Stufe × Stumm/Solo).
    func _liveOutputVolume(_ id: UUID) -> Float? {
        live[id].map { $0.mixer.outputVolume * powf(10, $0.gain.globalGain / 20) }
    }
    func _stopEngineBehindTheRacksBack() { engineStorage?.stop() }
    func _watchdogTick() { watchdog._tickIgnoringLockout() }
    /// Ersetzt das Laden von Plug-ins: der Test bekommt den Abschluss und ruft ihn selbst auf.
    var _instantiateOverride: ((PluginRef, @escaping (AVAudioUnit?) -> Void) -> Void)? {
        get { plugins._instantiateOverride }
        set { plugins._instantiateOverride = newValue }
    }
    /// Setzt das Instrument eines Kanals ohne Laden auf „bereit" (Parameterbindungs-Tests).
    func _markInstrumentReady(_ id: UUID, as ref: PluginRef) {
        guard let idx = channels.firstIndex(where: { $0.id == id }) else { return }
        channels[idx].instrument = ref
        instrumentStatus[id] = .ready
    }
    func _setParameters(_ list: [ParameterInfo], for id: UUID) { catalog._setInstrumentParameters(list, for: id) }
    /// Hängt einen Effekt ohne Laden an und meldet ihn bereit, mit Warteschlange und
    /// Parametern (Effekt-Ziel-Tests). Liefert seinen Platz im Block `effectQueues`.
    @discardableResult
    func _addReadyEffect(_ ref: PluginRef, parameters list: [ParameterInfo], to id: UUID) -> Int? {
        guard let idx = channels.firstIndex(where: { $0.id == id }), let l = live[id] else { return nil }
        let token = UUID()
        channels[idx].effects.append(ref)
        l.effects.append(nil); l.effectTokens.append(token)
        reserveEffectQueue(l, token: token)
        catalog._setEffectParameters(list, token: token)
        effectStatus[id, default: []].append(.ready)
        return l.effectQueueSlots[token]
    }
    var _freeEffectQueueCount: Int { freeEffectQueues.count }
    func _editorWindow(_ id: UUID, effect index: Int?) -> NSWindow? {
        guard let l = live[id] else { return nil }
        guard let index else { return plugins.window(.instrument(id)) }
        return l.effectTokens.indices.contains(index) ? plugins.window(.effect(l.effectTokens[index])) : nil
    }
    #endif
}

// MARK: - Lesezugang des Parameterkatalogs (v1.18.0)

extension InstrumentRack: ParameterCatalogHost {
    func catalogChannel(_ id: UUID) -> InstrumentChannelData? { channel(id) }
    func catalogInstrument(_ id: UUID) -> (unit: AVAudioUnit?, ready: Bool) {
        (live[id]?.instrument, instrumentStatus[id] == .ready)
    }
    func catalogEffects(_ id: UUID) -> [(token: UUID, unit: AVAudioUnit?, ready: Bool)] {
        guard let l = live[id] else { return [] }
        let st = effectStatus[id] ?? []
        return l.effectTokens.enumerated().map { i, t in
            (t, l.effects.indices.contains(i) ? l.effects[i] : nil, st.indices.contains(i) && st[i] == .ready)
        }
    }
    func catalogEffectQueue(_ id: UUID, token: UUID) -> (slot: Int, epoch: UInt32)? {
        guard let slot = live[id]?.effectQueueSlots[token] else { return nil }
        return (slot, effectQueue(slot).occupancyEpoch)
    }
}

// MARK: - Zugang der Loop-Steuerung (v1.18.4)

extension InstrumentRack: AudioLoopHost {
    var loopChannels: [(id: UUID, settings: AudioLoopSettings)] {
        channels.compactMap { c in c.audioLoop.map { (c.id, $0) } }
    }
    var loopSampleRate: Double? { mixFormat()?.sampleRate }
    var loopOutputRunning: Bool { graph.isRunning }
    var loopOutputLatencyFrames: Int {
        if graph.isRunning, let id = AudioDevices.current(of: engineStorage?.outputNode.audioUnit) {
            return AudioDevices.latencyFrames(id, input: false)
        }
        return AudioInputEngine.deviceLatency(scope: kAudioDevicePropertyScopeOutput,
                                              selector: kAudioHardwarePropertyDefaultOutputDevice)
    }
    func loopConfigured(_ id: UUID, _ settings: AudioLoopSettings) {
        guard let l = live[id] else { return }
        setGate(.preFader, settings.gate, in: l)
        setGate(.postFader, settings.gate, in: l)
        // Stufe für das Gate nach dem Fader (R74-07) — nur mit dem Stand im Modell (beim Einbau baut `install` sie nach
        // seinen Daten, dort kann `channels` noch den alten Stand tragen, R19-06).
        if !transportRunning, installingChannel != id { syncAutoStage(l, id: id) }
        updateRouteLatencies()
    }
    func loopSettingsMeasured(_ settings: AudioLoopSettings, for id: UUID) { setAudioLoopSettings(settings, for: id) }
    func loopProjectChanged() { onProjectChange?() }
    func loopTakeFinished(_ id: UUID, before: AudioLoopStorage?, after: AudioLoopStorage) {
        if var m = after.meter, var s = channel(id)?.audioLoop {
            m.preset = s.meter?.preset                     // Vorgabe bleibt Vorgabe (v1.20.479)
            guard s.meter != m else { onLoopTake?(id, before, after); return }
            s.meter = m; s.clamp()
            mutate(id) { $0.audioLoop = s }
            loops.configure(id, s)
        }
        onLoopTake?(id, before, after)
    }
}

// MARK: - Aux-Kanäle (v1.19.0, Multi-Out wie in Logic)

extension InstrumentRack {

    /// Elterninfo eines Instrumentenkanals für die Auflösung (nil = kein Kanal).
    fileprivate func auxParentInfo(_ id: UUID) -> AuxRouting.ParentInfo? {
        guard let l = live[id] else { return nil }
        guard let unit = l.instrument else { return .init(generation: l.instrumentGeneration, busCount: 0, busChannels: [], busNames: []) }
        let busses = unit.auAudioUnit.outputBusses
        let channels = (0..<busses.count).map { Int(busses[$0].format.channelCount) }
        let names = (0..<busses.count).map { busses[$0].name }
        return .init(generation: l.instrumentGeneration, busCount: busses.count, busChannels: channels, busNames: names)
    }

    /// Info für die Oberfläche („+“, Busnamen).
    func auxInfo(parent id: UUID) -> AuxRouting.ParentInfo? { auxParentInfo(id) }

    /// Soll-Zustand aller Aux neu bestimmen und veröffentlichen (billig, Main). Verdrahtet nichts.
    func refreshAux() {
        guard graph.faulted == nil else { return }
        var infos: [UUID: AuxRouting.ParentInfo] = [:]       // je Elternkanal einmal gelesen
        auxRouting.setDesired(AuxRouting.resolve(channels, parent: { id in
            if let i = infos[id] { return i }
            let i = self.auxParentInfo(id); infos[id] = i; return i
        }))
    }

    /// Soll/Ist-Abgleich (Codex M4-01): erst Verbindungen lösen, die nicht mehr gelten (verdrängt,
    /// umgezogen, Eingang weg), dann alle Aux verbinden, die verbunden sein sollen. Einziger Weg,
    /// auf dem ein Aux-Eingang als Folge einer Modelländerung entsteht oder verschwindet.
    func reconcileAux() {
        refreshAux()
        guard graph.faulted == nil else { return }
        syncParentDelays()
        guard graph.faulted == nil else { return }
        for (aux, link) in auxRouting.links {
            let input = channel(aux)?.auxInput
            let keep = auxRouting.desired[aux] == .connected && input?.channel == link.parent && input?.bus == link.bus
            if keep { continue }
            if let t = link.target, !graph.disconnectInput(t, bus: 0) { return }      // außer Betrieb
            auxRouting.dropLink(aux)
        }
        for c in channels where auxRouting.desired[c.id] == .connected {
            guard graph.faulted == nil else { return }
            guard let l = live[c.id], let input = c.auxInput else { continue }
            // Rate des Instruments verlangt eine andere Umrechnungsstufe im Aux: ganzer Aux-Zweig.
            let needsStage = live[input.channel].flatMap { stageRateOf($0) } != nil
            if needsStage != (l.rateStage != nil) { rewire(l) } else { _ = connectAuxInput(l, id: c.id, input: input) }
        }
        auxRouting.publishActual()
        repairAuxParents()
        updateRouteLatencies()          // verbundene Zweige bestimmen den Ausgleich
    }

    /// Prüft nach gescheiterten Aux-Anschlüssen alle Abgänge der betroffenen Instrumente gegen den
    /// Graph (Codex M6-01): fehlt Bus 0, wird der ganze Elternkanal neu verdrahtet; fehlen nur
    /// bestätigte Aux-Verbindungen, werden genau diese verworfen und neu verbunden. Der gescheiterte
    /// Aux ist gesperrt und wird nicht erneut versucht.
    /// Terminierung: jeder Eintrag wird vor seiner Arbeit entnommen; neue Einträge entstehen nur
    /// durch neu scheiternde, danach gesperrte Aux — endlich bei fester Kanalliste und Generation.
    /// Innere Aufrufe (rewire → reconcileAux) starten keinen eigenen Durchlauf (Codex M6-02).
    private func repairAuxParents() {
        guard !isRepairingAux else { return }
        isRepairingAux = true
        defer { isRepairingAux = false }
        while let parent = auxParentsToRepair.popFirst() {
            guard graph.faulted == nil else { auxParentsToRepair.removeAll(); return }
            guard let p = live[parent], let unit = p.instrument, let e = unit.engine else { continue }
            let mainLost = p.mainLink.map { m in
                !graph.outputPoints(unit, bus: 0).contains { $0.node === m }
            } ?? false
            let lostAux = auxRouting.links.filter { _, link in
                link.parent == parent && !(link.target.map { t in
                    graph.outputPoints(unit, bus: AVAudioNodeBus(link.bus)).contains { $0.node === t }
                } ?? false)
            }.map(\.key)
            guard mainLost || !lostAux.isEmpty else { continue }
            diagnostics.event("auxParentRepair", ["parent": channel(parent)?.name ?? "?",
                                                  "main": mainLost, "aux": lostAux.count])
            if mainLost {
                rewire(p)
            } else {
                for aux in lostAux { auxRouting.dropLink(aux) }
                reconcileAux()
            }
        }
        auxRouting.publishActual()
    }

    /// Erster Knoten eines Aux-Zweigs: Rate-Stufe, sonst erster Effekt, sonst Zweigausgleich, sonst Gain.
    private func auxHead(_ l: Live) -> AVAudioNode {
        l.rateStage ?? l.effects.compactMap({ $0 }).first ?? l.branchDelay ?? l.gain
    }

    /// Zweigausgleich einsetzen bzw. entfernen (vor dem Verbinden der Kette). Eigene, im Prozess
    /// registrierte Komponente: synchron angelegt. false: außer Betrieb.
    private func setBranchDelay(_ l: Live, wanted: Bool, engine e: AVAudioEngine) -> Bool {
        if wanted, l.branchDelay == nil {
            let u = AVAudioUnitEffect(audioComponentDescription: BranchDelayUnit.componentDescription)
            guard graph.attach(u) else { return false }        // Fehlergrenze (Codex M7-03)
            l.branchDelay = u
        } else if !wanted, let u = l.branchDelay {
            guard graph.disconnectOutput(u), graph.detach(u) else { return false }
            l.branchDelay = nil
        }
        return true
    }

    /// Instrumentenkanäle, deren Zweigausgleich nicht zur Aux-Belegung passt (erster Aux kam,
    /// letzter ging): Hauptzweig neu verdrahten.
    private func syncParentDelays() {
        for c in channels where c.source.isInstrument {
            guard graph.faulted == nil else { return }
            guard let l = live[c.id], l.instrument != nil else { continue }
            if (l.branchDelay != nil) != wantsParentDelay(c.id) { rewire(l) }
        }
    }

    fileprivate func hasAux(parent id: UUID) -> Bool {
        channels.contains { $0.auxInput?.channel == id }
    }

    /// Hat dieser (Aux-)Kanal eine verbundene Quelle? (Regel „Zweig braucht Quelle“, `hook`.)
    private func auxHasSource(_ l: Live) -> Bool {
        guard let id = live.first(where: { $0.value === l })?.key else { return false }
        return auxRouting.links[id] != nil
    }

    /// Nächster freier Bus und Name für einen neuen Aux dieses Instrumentenkanals.
    func nextAuxBus(for parent: UUID) -> (bus: Int, name: String)? {
        guard canAddChannel, channel(parent)?.source.isInstrument == true,
              let info = auxParentInfo(parent),
              let bus = AuxRouting.nextFreeBus(of: parent, info: info, channels: channels) else { return nil }
        return (bus, AuxRouting.busName(bus, info: info))
    }

    /// Auswahl im Eingangsmenü eines Aux (Codex M5-02): freie Busse aller Instrumentenkanäle und
    /// der eigene aktuelle Eingang — nie ein Bus, den ein anderer Aux belegt.
    func auxInputChoices(for aux: UUID) -> [(input: AuxInput, title: String)] {
        let own = channel(aux)?.auxInput
        let taken = Set(channels.filter { $0.id != aux }.compactMap { $0.auxInput }.map { "\($0.channel)-\($0.bus)" })
        var out: [(input: AuxInput, title: String)] = []
        for c in channels where c.source.isInstrument {
            guard let info = auxParentInfo(c.id), info.busCount > 1 else { continue }
            for b in 1..<info.busCount where (1...2).contains(info.busChannels[b]) {
                let input = AuxInput(channel: c.id, bus: b)
                guard input == own || !taken.contains("\(c.id)-\(b)") else { continue }
                out.append((input, "\(c.name) ▸ \(AuxRouting.busName(b, info: info))"))
            }
        }
        return out
    }

    /// „+“ am Kanalzug (Codex M5-04): nil = Instrument ohne weitere Ausgänge (keine Taste);
    /// sonst nächster Bus oder der Grund, warum gerade keiner angelegt werden kann.
    enum AuxAddAvailability: Equatable {
        case available(bus: Int, name: String), allTaken, rackFull
        var bus: Int? { if case .available(let b, _) = self { return b } else { return nil } }
    }
    func auxAddAvailability(for parent: UUID) -> AuxAddAvailability? {
        guard channel(parent)?.source.isInstrument == true, let info = auxParentInfo(parent),
              info.busCount > 1 else { return nil }
        guard canAddChannel else { return .rackFull }
        guard let next = nextAuxBus(for: parent) else { return .allTaken }
        return .available(bus: next.bus, name: next.name)
    }

    /// Legt einen Aux für den nächsten freien Ausgang des Instruments an („+“ am Kanalzug).
    /// Rechts neben dem Elternkanal und dessen übrigen Aux eingereiht.
    @discardableResult
    /// Rechnet auf diesem Kanal ein Plug-in im Hilfsprozess (v1.20.149)? Dann baut ein Aux-Umbau
    /// bei angehaltenem Renderweg um (`AudioGraph.paused`): er trennt den Hauptzweig des Instruments,
    /// und ein gleichzeitiger Durchlauf in das Plug-in ließ FoF unter macOS 12 abstürzen. Laden und
    /// Effekte bleiben ohne Pause (lückenlos, v1.18.10); das Ruhen ebenso.
    private func rendersInHelperProcess(_ id: UUID) -> Bool {
        guard graph.isRunning, let l = live[id], !l.sleeping else { return false }
        return ([l.instrument] + l.effects).contains { u in
            guard let u else { return false }
            let outOfProcess = _outOfProcessOverride?(u) ?? !u.auAudioUnit.isLoadedInProcess
            return outOfProcess && u.auAudioUnit.renderResourcesAllocated
        }
    }

    func addAuxChannel(for parent: UUID) -> UUID? {
        graph.paused(if: rendersInHelperProcess(parent)) { addAuxChannelNow(for: parent) }
    }

    private func addAuxChannelNow(for parent: UUID) -> UUID? {
        guard let (bus, name) = nextAuxBus(for: parent), let slot = freeSlots.popLast() else { return nil }
        if live[parent]?.frozen == true || freezeProgress[parent] != nil { onFrozenWake?(parent) }   // Aux braucht das Plug-in (R29-13)
        let data = InstrumentChannelData(name: name, source: .aux(AuxInput(channel: parent, bus: bus)))
        install(data, slot: slot)
        let pi = channels.firstIndex { $0.id == parent } ?? (channels.count - 1)
        var at = pi + 1
        while at < channels.count, channels[at].auxInput?.channel == parent { at += 1 }
        channels.insert(data, at: at)
        if let l = live[data.id] { rewire(l) }
        // Erster Aux: Hauptzweig bekommt seinen Zweigausgleich; Plan neu (über den Abgleich).
        if graph.faulted == nil, let p = live[parent], (p.branchDelay != nil) != wantsParentDelay(parent) { rewire(p) }
        else { updateRouteLatencies() }
        diagnostics.event("auxAdd", ["parent": channel(parent)?.name ?? "?", "bus": bus])
        onRoutingChange?(); onProjectChange?()
        updateEngineRunning()
        return data.id
    }

    /// Neuer Eingang eines Aux (Buswechsel, Neuzuordnung eines verwaisten Aux).
    func setAuxInput(_ input: AuxInput, for id: UUID) {
        graph.paused(if: rendersInHelperProcess(input.channel)) { setAuxInputNow(input, for: id) }
    }

    private func setAuxInputNow(_ input: AuxInput, for id: UUID) {
        guard input.bus >= 1, let idx = channels.firstIndex(where: { $0.id == id }),
              channels[idx].auxInput != nil, channels[idx].auxInput != input else { return }
        if live[input.channel]?.frozen == true || freezeProgress[input.channel] != nil { onFrozenWake?(input.channel) }
        auxRouting.bumpRevision(id)
        channels[idx].auxInput = input
        reconcileAux()
        onProjectChange?()
    }

    /// „Erneut verbinden“ nach einem Fehler.
    func retryAuxInput(_ id: UUID) {
        auxRouting.clearFailure(id)
        if let l = live[id] { rewire(l) }
        reconcileAux()
    }

    /// Nach Neuverdrahtung eines Instrumentenkanals (einziger Aufrufer `rewire(parent)`).
    fileprivate func connectAuxInputs(parent: UUID) {
        guard hasAux(parent: parent) else { return }
        reconcileAux()
    }

    /// Aux-Kanal neu verdrahten: alter Eingang am bisherigen Ziel lösen, Kette (Rate-Stufe,
    /// Effekte) → Gain, dann Eingang verbinden.
    private func rewireAux(_ l: Live, id: UUID, input: AuxInput) -> Bool {
        if let t = auxRouting.links[id]?.target, !graph.disconnectInput(t, bus: 0) { return false }
        auxRouting.dropLink(id)
        guard let e = engineStorage else { return graph.faulted == nil }
        // Rate des Instruments ≠ Geräterate: eigene Umrechnungsstufe hinter dem Bus.
        let rate = live[input.channel].flatMap { stageRateOf($0) }
        if rate != nil, l.rateStage == nil { let m = AVAudioMixerNode(); e.attach(m); l.rateStage = m }
        if rate == nil, let m = l.rateStage { guard graph.disconnectOutput(m), graph.detach(m) else { return false }; l.rateStage = nil }
        guard setBranchDelay(l, wanted: true, engine: e) else { return false }
        let chain: [AVAudioNode] = ([l.rateStage] + l.effects + [l.branchDelay]).compactMap { $0 }
        _rewireObserver?(chain)
        if chain.isEmpty {
            guard graph.disconnectInput(l.gain, bus: 0) else { return false }
        } else if let fault = graph.connectChain(chain, into: l.gain) {
            connectFailed(l, fault)
            return false
        }
        guard connectAuxInput(l, id: id, input: input) else { repairAuxParents(); return false }
        if !isRecoveringPlugins, graph.adopt(chain + [l.gain, l.mixer]) { diagnostics.event("restart", ["reason": "newNodes"]) }
        return graph.faulted == nil
    }

    /// Verbindet den Eingang eines Aux, wenn die Auflösung ihn verlangt und keine Sperre gilt, und
    /// hängt den Zweig an die Summe. false: gescheitert (lokal gesperrt) oder außer Betrieb — dann
    /// keine weitere Graph-Arbeit am Aux.
    private func connectAuxInput(_ l: Live, id: UUID, input: AuxInput) -> Bool {
        guard graph.faulted == nil else { return false }
        let target = auxHead(l)
        guard auxRouting.desired[id] == .connected, let p = live[input.channel], let unit = p.instrument,
              unit.auAudioUnit.outputBusses.count > input.bus else { return true }
        if auxRouting.isLocked(id, generation: p.instrumentGeneration) { return true }
        let rate = stageRateOf(p) ?? mixFormat()?.sampleRate ?? 48_000
        let channels = Int(unit.auAudioUnit.outputBusses[input.bus].format.channelCount)   // 1 oder 2 (Auflösung)
        let fail: (String) -> Bool = { fault in
            self.auxRouting.recordFailure(id, generation: p.instrumentGeneration, reason: fault)
            self.diagnostics.event("auxConnectFault", ["aux": self.channel(id)?.name ?? "?", "bus": input.bus, "fault": fault])
            // Gemessen (macOS 26): scheitert `connect` an einem weiteren Bus (Format abgelehnt),
            // trennt AVAudioEngine dabei auch andere Abgänge des Instruments. Alle prüfen.
            self.auxParentsToRepair.insert(input.channel)
            return false
        }
        // Buchführung allein genügt nicht: die Verbindung muss im Graph tatsächlich bestehen (ein
        // gescheiterter Anschluss eines Geschwisterbusses kann sie gelöst haben).
        let present = unit.engine.map { e in
            graph.outputPoints(unit, bus: AVAudioNodeBus(input.bus)).contains { $0.node === target }
        } ?? false
        if !present || !auxRouting.isCurrent(id, source: unit, generation: p.instrumentGeneration, bus: input.bus,
                                             target: target, rate: rate, channels: channels) {
            if let t = auxRouting.links[id]?.target, t !== target, !graph.disconnectInput(t, bus: 0) { return false }
            let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels))
            if let fault = graph.connect(unit, fromBus: input.bus, to: target, toBus: 0, format: format) {
                // Möglicherweise halb entstandene Verbindung lösen; scheitert das: außer Betrieb.
                guard graph.disconnectInput(target, bus: 0) else { return false }
                return fail(fault)
            }
            // Formatangleichung als Vertrag (Codex M5-01): FoF gibt jedem Aux-Bus die Rate von Bus 0
            // vor. Nimmt das Plug-in sie nicht an, rendern die Busse nicht im selben Intervall —
            // dann kein Eingang statt einer still abweichenden Rate.
            let got = unit.outputFormat(forBus: input.bus)
            let main = unit.outputFormat(forBus: 0).sampleRate
            if got.sampleRate != rate || (main > 0 && main != rate) || Int(got.channelCount) != channels {
                guard graph.disconnectInput(target, bus: 0) else { return false }
                return fail(String(format: "format %.0f Hz/%d ch (expected %.0f Hz)", got.sampleRate, got.channelCount, rate))
            }
            auxRouting.recordLink(id, .init(parent: input.channel, generation: p.instrumentGeneration, bus: input.bus,
                                            rate: rate, channels: channels, source: unit, target: target))
        }
        // An die Summe (auch, wenn der Eingang schon stand, der Anschluss aber fehlt — Codex M4-03).
        if let fault = hook(l) {
            guard graph.disconnectOutput(l.mixer), graph.disconnectInput(target, bus: 0) else { return false }
            return fail(fault)
        }
        return true
    }

}
