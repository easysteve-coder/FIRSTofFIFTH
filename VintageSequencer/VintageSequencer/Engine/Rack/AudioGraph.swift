import Foundation
import AVFoundation

// MARK: - AudioGraph (v1.18.3, Codex A17-10 — Zerlegung des Racks, Schritt 3)
//
// Einziger Besitzer der AVAudioEngine: Anlegen, Start, Stop, Neustart beim Aufnehmen neuer
// Knoten, Geräte-/Formatwechsel (Beobachtung), Summe (Master-Gain, Lautstärke, Summen-Tap) und
// das Mischformat. Kanäle kennt der Graph nicht: das Rack sagt, welche Knoten eine Kette
// bilden (`connectChain`), der Graph verbindet sie und nimmt neue Knoten in den Renderweg auf.
//
// Jeder Start und Neustart läuft über `start()`: davor `onWillStart` (Engine steht — das Rack
// bestätigt dort die Host-Blöcke der Plug-ins, Codex A17-09, v1.18.10), danach `onStarted`. Ein Geräte-/Formatwechsel meldet
// `onConfigurationChange` (das Rack verbindet die Kanäle neu). Nur Main.

final class AudioGraph {
    /// Tests (R24-02): liefert für einen Knoten eine Ausnahme statt zu verbinden.
    var _connectFault: ((AVAudioNode) -> String?)?


    /// Pegel der Summe (gehört dem Rack, der Graph setzt nur den Tap).
    private let masterMeter: LevelMeter
    private(set) var engineIfCreated: AVAudioEngine?
    private var configObserver: NSObjectProtocol?
    private let masterGain = AVAudioUnitEQ(numberOfBands: 0)
    private var masterGainWired = false
    private var masterVolume: Float = 1
    private(set) var masterTapInstalled = false
    private var masterTapNode: AVAudioNode?

    /// Starts seit Anlegen (Diagnose, Tests: jeder Neustart unterbricht den Ton).
    private(set) var starts = 0
    /// Letzter Startfehler (nil = gestartet oder nie versucht).
    private(set) var startError: String?
    var isRunning: Bool { engineIfCreated?.isRunning ?? false }

    /// Nach jedem (Neu-)Start (Main).
    var onStarted: (() -> Void)?
    /// Unmittelbar vor jedem Start, Engine steht (Main): die einzige Stelle, an der Host-Blöcke
    /// der Plug-ins gesetzt werden dürfen — nie, während sie rendern (v1.18.10).
    var onWillStart: (() -> Void)?
    /// Ausgabegerät/-format gewechselt; die Engine hat dabei angehalten (Main).
    var onConfigurationChange: ((AVAudioEngine) -> Void)?

    init(masterMeter: LevelMeter) { self.masterMeter = masterMeter }

    deinit {
        if let o = configObserver { NotificationCenter.default.removeObserver(o) }
        if let e = engineIfCreated { _ = FoFEngineStop(e) }
    }

    /// Die Engine, bei Bedarf angelegt (mit verdrahteter Summe und Wechselbeobachtung).
    /// Außer Betrieb liefert sie weiter die alte Engine; Umbauer fragen vorher `faulted`.
    func engine() -> AVAudioEngine {
        if let e = engineIfCreated { return e }
        let e = AVAudioEngine()
        engineIfCreated = e
        e.attach(masterGain)
        wireMaster()
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: e, queue: nil
        ) { [weak self] _ in
            DispatchQueue.main.async { self?.shownRate = nil; self?.onConfigurationChange?(e) }   // nie warten lassen (v1.18.20)
        }
        return e
    }

    /// Abtastrate des Ausgangs für die Anzeige (v1.20.13): die Gerätefrage kostet; Mixer und EQ
    /// lesen sie bei jedem Faderbild. Gemerkt bis zum nächsten Gerätewechsel. Verdrahtung nutzt
    /// weiter `mixFormat` (immer frisch).
    private var shownRate: Double?
    var displaySampleRate: Double? {
        if let r = shownRate { return r }
        let r = mixFormat?.sampleRate
        shownRate = r
        return r
    }

    /// Stereo in der Abtastrate des Ausgangs; nil, solange kein Ausgabegerät bekannt ist.
    var mixFormat: AVAudioFormat? {
        guard let e = engineIfCreated else { return nil }
        let sr = e.outputNode.outputFormat(forBus: 0).sampleRate
        guard sr > 0 else { return nil }
        return AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)
    }

    // MARK: Summe

    /// Main-Mixer → Gain-Stufe der Summe → Ausgang. Ohne bekanntes Ausgabeformat bleibt die
    /// Standardverbindung (Main-Mixer → Ausgang) bestehen.
    func wireMaster() {
        guard faulted == nil, let e = engineIfCreated else { return }
        if let format = mixFormat {
            e.connect(e.mainMixerNode, to: masterGain, format: format)
            e.connect(masterGain, to: e.outputNode, format: format)
            masterGainWired = true
        } else {
            masterGainWired = false
        }
        applyMasterVolume(masterVolume)
    }

    /// Linearer Gain der Summe (0 … +6 dB).
    func applyMasterVolume(_ v: Float) {
        masterVolume = v
        guard let e = engineIfCreated else { return }
        if masterGainWired {
            // Wie am Kanal (v1.20.79): feste Reserve, gleitende Lautstärke der Mischstufe.
            if masterGain.globalGain != InstrumentRack.maxGainDecibels { masterGain.globalGain = InstrumentRack.maxGainDecibels }
            e.mainMixerNode.outputVolume = InstrumentRack.mixerVolume(v)
        } else {
            e.mainMixerNode.outputVolume = min(1, v)
        }
    }

    /// Wirksamer Gain der Summe in dB (Reserve + Mischstufe).
    var masterGainDB: Float {
        guard masterGainWired, let e = engineIfCreated else { return InstrumentRack.decibels(masterVolume) }
        return masterGain.globalGain + InstrumentRack.decibels(e.mainMixerNode.outputVolume)
    }

    func installMasterTap() {
        guard faulted == nil, !masterTapInstalled, let e = engineIfCreated, mixFormat != nil else { return }
        let meter = masterMeter
        masterTapNode = masterGainWired ? masterGain : e.mainMixerNode
        masterTapNode?.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, time in
            meter.bounce.feed(buffer, time)
            meter.feed(buffer)
        }
        masterTapInstalled = true
    }

    func removeMasterTap() {
        guard faulted == nil, masterTapInstalled else { return }
        masterTapNode?.removeTap(onBus: 0)
        masterTapNode = nil
        masterTapInstalled = false
        masterMeter.reset()
    }

    // MARK: Verbindungen

    // MARK: Fehlergrenze (v1.18.38)
    //
    // `connect` an einer toten ausgelagerten Einheit wirft eine ObjC-Ausnahme (iMac 17:18,
    // `AUInterfaceBaseV3::SetFormat`), die FoF sonst beendet. Alle Engine-Operationen an
    // Plug-in-Knoten laufen über die Funktionen in `ObjCExceptionBarrier.m`: eine Operation je
    // @try, kein Swift zwischen Wurfstelle und @catch. Scheitert ein Verbinden, trennt der Graph
    // die Kette wieder. Scheitert dieses Aufräumen (oder ein Lösen/Stoppen), ist der Zustand der
    // Engine unbekannt: der Graph geht in `faulted`, hält an und nimmt keine Operation mehr an.
    // Audio bleibt dann aus, bis FoF neu startet (Cocoa ist nicht ausnahmefest; Codex R38-02).

    /// Grund, warum der Graph außer Betrieb ist (nil = in Ordnung). Endgültig bis zum Neustart.
    private(set) var faulted: String?
    /// Der Graph ist eben außer Betrieb gegangen (Main).
    var onFault: ((String) -> Void)?

    /// `stopFailed`: der auslösende Fehler war schon ein gescheitertes Anhalten (kein zweiter Versuch).
    private func enterFault(_ reason: String, stopFailed: Bool = false) {
        guard faulted == nil else { return }
        var text = reason
        // Höchstens ein Versuch anzuhalten, kein Wiederholen auf unbekanntem Zustand. Scheitert er,
        // sagt die Meldung das: die Engine kann weiterlaufen (Codex R38-R2-03).
        if !stopFailed, let e = engineIfCreated, e.isRunning, let f = FoFEngineStop(e) { text += " — stop: \(f)" }
        faulted = text
        startError = text
        onFault?(text)
    }

    /// Hängt einen Knoten an. false: gescheitert, Graph außer Betrieb.
    @discardableResult
    func attach(_ node: AVAudioNode) -> Bool {
        guard faulted == nil else { return false }
        if let f = FoFEngineAttach(engine(), node) { enterFault("attach: \(f)"); return false }
        return true
    }

    /// Löst einen Knoten. false: gescheitert, Graph außer Betrieb.
    @discardableResult
    func detach(_ node: AVAudioNode) -> Bool {
        guard faulted == nil, let e = engineIfCreated else { return false }
        if let f = FoFEngineDetach(e, node) { enterFault("detach: \(f)"); return false }
        return true
    }

    /// Ziele eines Ausgangsbusses, ohne Ausnahme (v1.20.159). Eine werfende Abfrage zählt
    /// `outputQueryFaults` hoch und liefert [] (AppKit fing die Ausnahme sonst still ab, der
    /// laufende Vorgang brach mittendrin ab).
    private(set) var outputQueryFaults = 0
    func outputPoints(_ node: AVAudioNode, bus: AVAudioNodeBus = 0) -> [AVAudioConnectionPoint] {
        queriedOutputs(node, bus: bus) ?? []
    }

    private func queriedOutputs(_ node: AVAudioNode, bus: AVAudioNodeBus) -> [AVAudioConnectionPoint]? {
        guard let e = engineIfCreated, node.engine === e else { return [] }
        var fault: NSString?
        guard let points = FoFEngineOutputPoints(e, node, UInt(bus), &fault) else {
            outputQueryFaults += 1
            onDiagnostic?("outputQueryFault", (fault as String?) ?? "?")
            return nil
        }
        return points
    }
    /// Meldung an die Diagnose (Ereignis, Text).
    var onDiagnostic: ((String, String) -> Void)?

    /// Trennt den Ausgang eines Knotens. false: gescheitert, Graph außer Betrieb.
    @discardableResult
    func disconnectOutput(_ node: AVAudioNode) -> Bool {
        guard faulted == nil, let e = engineIfCreated else { return false }
        // Mehrfachziel (Sends, v1.20.158): erst auf ein Ziel zurück, dann trennen. Nie einen Zweig am
        // Eingang seines Ziels trennen (v1.20.159, gemessen in `ZZSplitterProbeTests`: danach wirft
        // jede Abfrage der Ziele) und nie ein Ziel ablösen, solange ein Mehrfachziel darauf zeigt.
        // Eine gescheiterte Abfrage kann einen defekten Verteiler verbergen.
        // Dann ist auch ein anschließendes detach seiner Ziele unsicher.
        guard let points = queriedOutputs(node, bus: 0) else {
            enterFault("disconnect: output query failed")
            return false
        }
        if points.count > 1, let f = FoFEngineConnectPoints(e, node, [points[0]], 0, nil) {
            enterFault("disconnect: \(f)"); return false
        }
        if let f = FoFEngineDisconnectOutput(e, node) { enterFault("disconnect: \(f)"); return false }
        return true
    }

    /// Verbindet zwei Knoten. Rückgabe: nil = verbunden, sonst die Ausnahme (Graph bleibt in Betrieb;
    /// der Aufrufer räumt auf).
    func connect(_ a: AVAudioNode, to b: AVAudioNode, format: AVAudioFormat?) -> String? {
        guard faulted == nil, let e = engineIfCreated else { return faulted ?? "no engine" }
        return FoFEngineConnect(e, a, b, format)
    }

    /// Mehrere Ziele (v1.20.158, Sends): Ausgang von `a` auf alle `points` (ersetzt die bisherigen,
    /// auch beim Verkleinern). nil = verbunden.
    ///
    /// Format (v1.20.162, gemessen): bei laufender Engine übernimmt der Anschluss über Verbindungspunkte
    /// das Format nicht — ein später angehängter Mixer blieb auf seinen 44,1 kHz, die Summe rechnete um und
    /// rief über Verteiler die Quellen zusätzlich ab (Audio-Spur mit Send klang wie Tremolo). Weicht das
    /// Ausgabeformat eines noch nicht angeschlossenen Knotens ab, setzt erst ein einfacher Anschluss an das
    /// erste Ziel das Format (wirft dieser, bleibt es beim Anschluss über Verbindungspunkte).
    func connect(_ a: AVAudioNode, to points: [AVAudioConnectionPoint], format: AVAudioFormat?) -> String? {
        guard faulted == nil, let e = engineIfCreated else { return faulted ?? "no engine" }
        if let f = _connectFault?(a) { return f }               // Tests: Anschlussfehler gezielt einspeisen
        if let format, let first = points.first, let target = first.node, outputPoints(a).isEmpty,
           a.outputFormat(forBus: 0).sampleRate != format.sampleRate
            || a.outputFormat(forBus: 0).channelCount != format.channelCount,
           FoFEngineConnectBus(e, a, 0, target, UInt(first.bus), format) == nil, points.count == 1 {
            return nil
        }
        return FoFEngineConnectPoints(e, a, points, 0, format)
    }

    /// Busgenau verbinden (v1.19.0): Ausgangsbus `fromBus` von `a` auf Eingangsbus `toBus` von
    /// `b`; die übrigen Abgänge von `a` bleiben. nil = verbunden, sonst die Ausnahme.
    func connect(_ a: AVAudioNode, fromBus: Int, to b: AVAudioNode, toBus: Int, format: AVAudioFormat?) -> String? {
        guard faulted == nil, let e = engineIfCreated else { return faulted ?? "no engine" }
        return FoFEngineConnectBus(e, a, UInt(fromBus), b, UInt(toBus), format)
    }

    /// Trennt nur Eingangsbus `bus` von `node` — die Quelle behält ihre übrigen Abgänge. Ein
    /// Knoten, der nicht (mehr) an dieser Engine hängt, hat keine Verbindung: true.
    /// false: gescheitert, Graph außer Betrieb.
    @discardableResult
    func disconnectInput(_ node: AVAudioNode, bus: Int) -> Bool {
        guard faulted == nil, let e = engineIfCreated else { return false }
        guard node.engine === e else { return true }
        if let f = FoFEngineDisconnectInputBus(e, node, UInt(bus)) { enterFault("disconnect: \(f)"); return false }
        return true
    }

    /// Trennt die Ausgänge von `chain` und den Eingang von `sink`. false: Aufräumen gescheitert,
    /// Graph außer Betrieb.
    /// `keepHeadOutputs` (v1.19.0, Multi-Out): der Kopf (Instrument mit Aux-Abgängen) behält seine
    /// Ausgänge; getrennt wird stattdessen der Eingang seines bisherigen Ziels `headTarget` und der
    /// des neuen Folgeknotens.
    @discardableResult
    func disconnect(_ chain: [AVAudioNode], from sink: AVAudioNode,
                    keepHeadOutputs: Bool = false, headTarget: AVAudioNode? = nil) -> Bool {
        guard faulted == nil, let e = engineIfCreated else { return false }
        for n in keepHeadOutputs ? Array(chain.dropFirst()) : chain {
            if let f = FoFEngineDisconnectOutput(e, n) { enterFault("disconnect: \(f)"); return false }
        }
        if keepHeadOutputs {
            if let t = headTarget, !disconnectInput(t, bus: 0) { return false }
            if chain.count > 1, !disconnectInput(chain[1], bus: 0) { return false }
        }
        if let f = FoFEngineDisconnectInput(e, sink) { enterFault("disconnect: \(f)"); return false }
        return true
    }

    /// Verbindet `chain` (Quelle zuerst) der Reihe nach in `sink`. Neue Knoten bei laufender
    /// Engine nimmt `adopt` in den Renderweg auf.
    /// `headFormat`: Format der ersten Verbindung (eigene Rate des Instruments vor der
    /// Umrechnungsstufe), sonst das Mischformat.
    /// - Returns: nil = verbunden; sonst die Ausnahme. Die Kette ist dann wieder ganz getrennt,
    ///   oder (Aufräumen gescheitert) der Graph ist außer Betrieb (`faulted`).
    /// `keepHeadOutputs`/`headTarget`: siehe `disconnect`; der Kopf wird dann busgenau über Bus 0
    /// verbunden, seine übrigen Ausgangsbusse (Aux) bleiben verbunden.
    @discardableResult
    func connectChain(_ chain: [AVAudioNode], into sink: AVAudioNode, headFormat: AVAudioFormat? = nil,
                      keepHeadOutputs: Bool = false, headTarget: AVAudioNode? = nil) -> String? {
        guard faulted == nil, engineIfCreated != nil else { return faulted }
        guard disconnect(chain, from: sink, keepHeadOutputs: keepHeadOutputs, headTarget: headTarget) else { return faulted }
        guard var upstream = chain.first else { return nil }
        let format = mixFormat
        func link(_ a: AVAudioNode, _ b: AVAudioNode, _ f: AVAudioFormat?, head: Bool) -> String? {
            head && keepHeadOutputs ? connect(a, fromBus: 0, to: b, toBus: 0, format: f) : connect(a, to: b, format: f)
        }
        for (i, node) in chain.dropFirst().enumerated() {
            if let f = link(upstream, node, i == 0 ? (headFormat ?? format) : format, head: i == 0) {
                disconnect(chain, from: sink, keepHeadOutputs: keepHeadOutputs)
                return f
            }
            upstream = node
        }
        if let f = link(upstream, sink, format, head: chain.count == 1) {   // Format wie bisher
            disconnect(chain, from: sink, keepHeadOutputs: keepHeadOutputs)
            return f
        }
        return nil
    }

    /// Nimmt bei laufender Engine neu verbundene Knoten in den Renderweg auf.
    ///
    /// Rückfall (seit v1.18.10 im Normalfall nicht mehr nötig, siehe `InstrumentRack.hook`):
    /// meldet ein Knoten nach dem Verbinden keine Render-Ressourcen, bliebe er stumm
    /// (v1.13.6), und Plug-ins, die ihre Freischaltung bis dahin aufschieben (UADx), blieben
    /// im Ladezustand. Ein Neustart baut den Renderweg vollständig auf; er unterbricht den
    /// Ton aller Kanäle kurz.
    /// - Returns: true, wenn neu gestartet wurde.
    @discardableResult
    func adopt(_ nodes: [AVAudioNode]) -> Bool {
        guard faulted == nil, adoptNeeded(nodes), let e = engineIfCreated else { return false }
        if let f = FoFEngineStop(e) { enterFault("stop: \(f)", stopFailed: true); return false }
        start()
        return true
    }

    /// Bräuchte `adopt` einen Neustart?
    func adoptNeeded(_ nodes: [AVAudioNode]) -> Bool {
        guard let e = engineIfCreated, e.isRunning else { return false }
        return nodes.contains { !$0.auAudioUnit.renderResourcesAllocated }
    }

    // MARK: Lauf

    /// Umbau bei angehaltenem Renderweg (v1.20.149, Absturz iMac 28.11.): Trennt ein Umbau ein
    /// Plug-in im Hilfsprozess vom Ausgang, gibt AVAudioEngine dessen Render-Ressourcen frei. Lief
    /// zugleich ein Renderdurchlauf in dieses Plug-in (stark ausgelasteter Hilfsprozess, macOS 12),
    /// starb FoF in `AUAudioUnit_XPC internalDeallocateRenderResources`. `pause` wartet, bis kein
    /// Durchlauf mehr läuft, und behält die Ressourcen der übrigen Knoten; danach Start wie immer.
    private(set) var pausedRebuilds = 0
    @discardableResult
    func paused<T>(if needed: Bool, _ body: () -> T) -> T {
        guard needed, faulted == nil, let e = engineIfCreated, e.isRunning else { return body() }
        if let f = FoFEnginePause(e) { enterFault("pause: \(f)", stopFailed: true); return body() }
        pausedRebuilds += 1
        let result = body()
        if faulted == nil, !e.isRunning { start() }
        return result
    }

    /// (Neu-)Start: vorbereiten, starten, `onStarted` melden. Außer Betrieb: nichts.
    func start() {
        HangWatchdog.mark("Audio-Engine starten"); defer { HangWatchdog.mark("Audio-Engine starten fertig") }
        guard faulted == nil, let e = engineIfCreated else { return }
        if !e.isRunning { onWillStart?() }
        applyIOBuffer()
        starts += 1
        // `prepare` reicht Formate an alle Knoten weiter; eine tote Einheit, deren Meldung noch
        // aussteht, kann dort werfen. Dann steht die Engine mit Fehlertext; die Meldung des
        // Plug-ins führt später zum Wiederanlauf.
        var error: NSError?
        if let f = FoFEnginePrepareAndStart(e, &error) {
            if let g = FoFEngineStop(e) { enterFault("\(f) — stop: \(g)", stopFailed: true); return }
            startError = f
        } else {
            startError = error?.localizedDescription
        }
        onStarted?()
    }

    /// Gewählte Puffergröße auf das Ausgabegerät anwenden (v1.20.41). Main.
    func applyIOBuffer() {
        guard let e = engineIfCreated, let dev = AudioDevices.current(of: e.outputNode.audioUnit) else { return }
        AudioDevices.applyIOBuffer(AudioDevices.preferredIOBuffer, to: dev)
    }

    func stop() {
        HangWatchdog.mark("Audio-Engine stoppen"); defer { HangWatchdog.mark("Audio-Engine stoppen fertig") }
        guard let e = engineIfCreated, faulted == nil else { return }
        if let f = FoFEngineStop(e) { enterFault("stop: \(f)", stopFailed: true) }
    }

    /// Wiederherstellung: Knotenzustand verwerfen (NaN im Filtergedächtnis).
    func stopAndReset() {
        HangWatchdog.mark("Audio-Engine stoppen und zurücksetzen"); defer { HangWatchdog.mark("Audio-Engine stoppen und zurücksetzen fertig") }
        guard let e = engineIfCreated, faulted == nil else { return }
        if let f = FoFEngineStop(e) { enterFault("stop: \(f)", stopFailed: true); return }
        e.reset()
    }
}
