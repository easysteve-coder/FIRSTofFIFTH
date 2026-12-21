import Testing
import Foundation
import AVFoundation
@testable import VintageSequencer

// v1.19.0 — Multi-Out, Schritt 3: Aux-Eingänge busgenau verdrahtet (Entwurf §3–§5). Geprüft an
// den Verbindungen der Engine, nicht am Klang; Summe auf 0, nichts ist zu hören.

@MainActor @Suite(.serialized) struct AuxRoutingTests {

    static let multi = PluginRef(description: MultiOutTestInstrument.desc, name: "Multi")

    /// Rack mit einem Instrumentenkanal, dessen Instrument das Test-Instrument (3 Busse) ist.
    private func rack() async throws -> (InstrumentRack, UUID) {
        MultiOutTestInstrument.register()
        let rack = InstrumentRack()
        rack.setMasterVolume(0)
        var pool: [AVAudioUnit] = []
        for _ in 0..<4 { pool.append(try await AVAudioUnit.instantiate(with: MultiOutTestInstrument.desc, options: [])) }
        rack._instantiateOverride = { _, done in done(pool.isEmpty ? nil : pool.removeFirst()) }
        let id = try #require(rack.addChannel(name: "Inst"))
        rack.setInstrument(Self.multi, for: id)
        #expect(rack.instrumentStatus[id] == .ready)
        return (rack, id)
    }

    /// Ziele eines Ausgangsbusses des Instruments.
    private func targets(_ rack: InstrumentRack, _ id: UUID, bus: Int) -> [AVAudioNode] {
        guard let u = rack._liveInstrument(id), let e = u.engine else { return [] }
        return e.outputConnectionPoints(for: u, outputBus: bus).compactMap { $0.node }
    }

    @Test func plusAddsAuxForTheNextBusAndKeepsTheMainOutput() async throws {
        let (rack, id) = try await rack()
        defer { rack.replaceAll([]) }
        let main = targets(rack, id, bus: 0)
        #expect(main.count == 1)
        #expect(rack.nextAuxBus(for: id)?.bus == 1)
        #expect(rack.nextAuxBus(for: id)?.name == "Out 1", "Busname des Plug-ins")
        let a1 = try #require(rack.addAuxChannel(for: id))
        let a2 = try #require(rack.addAuxChannel(for: id))
        #expect(rack.nextAuxBus(for: id) == nil, "alle Busse belegt")
        #expect(rack.channels.map(\.id) == [id, a1, a2], "Aux rechts neben dem Elternkanal")
        #expect(rack.auxRouting.states[a1] == .connected && rack.auxRouting.states[a2] == .connected)
        #expect(targets(rack, id, bus: 1).contains { $0 === rack._liveAuxTarget(a1) })
        #expect(targets(rack, id, bus: 2).contains { $0 === rack._liveAuxTarget(a2) })
        // Mit dem ersten Aux bekommt der Hauptzweig seinen Zweigausgleich (Schritt 4): Bus 0 hängt
        // an dessen Stufe, weiter genau eine Verbindung.
        #expect(main.first !== nil && rack._liveBranchDelay(id) != nil)
        #expect(targets(rack, id, bus: 0).count == 1, "Hauptausgang genau einmal verbunden")
        #expect((targets(rack, id, bus: 0).first as? AVAudioUnit)?.auAudioUnit === rack._liveBranchDelay(id),
                "Hauptausgang über den Zweigausgleich")
        #expect(rack.route(for: .instrument(a1)) == -1, "kein Spurziel")
    }

    /// v1.20.149 (Absturz iMac): „+“ trennt den Hauptzweig eines rechnenden Plug-ins im Hilfsprozess
    /// nur bei angehaltenem Renderweg; danach läuft die Engine wieder, die Verbindungen stimmen.
    /// Im eigenen Prozess bleibt alles wie bisher, ohne Pause.
    @Test func plusPausesRenderingOnlyForPluginsInTheHelperProcess() async throws {
        let (rack, id) = try await rack()
        defer { rack.replaceAll([]); rack._outOfProcessOverride = nil }
        #expect(rack._graphIsRunning, "Engine läuft mit geladenem Instrument")
        // Nur der erste Aux baut den Hauptzweig um (Zweigausgleich), das Entfernen des letzten auch.
        let before = rack._pausedRebuilds
        let a1 = try #require(rack.addAuxChannel(for: id))
        rack.removeChannel(a1)
        #expect(rack._pausedRebuilds == before, "eigener Prozess: keine Pause")
        rack._outOfProcessOverride = { _ in true }
        let a2 = try #require(rack.addAuxChannel(for: id))
        #expect(rack._pausedRebuilds > before, "Hilfsprozess: Umbau bei angehaltenem Renderweg")
        #expect(rack._graphIsRunning, "danach läuft die Engine wieder")
        #expect(rack.auxRouting.states[a2] == .connected)
        #expect(targets(rack, id, bus: 0).count == 1, "Hauptausgang genau einmal verbunden")
        let n = rack._pausedRebuilds
        rack.removeChannel(a2)
        #expect(rack._pausedRebuilds > n && rack._graphIsRunning, "Entfernen des letzten Aux ebenso")
        #expect(targets(rack, id, bus: 0).count == 1)
    }

    /// Neues Instrument auf dem Elternkanal: Aux hängen an der neuen Instanz, nicht an der alten.
    @Test func newParentInstanceReconnectsTheAux() async throws {
        let (rack, id) = try await rack()
        defer { rack.replaceAll([]) }
        let aux = try #require(rack.addAuxChannel(for: id))
        let old = try #require(rack._liveInstrument(id))
        rack.setInstrument(Self.multi, for: id)
        let new = try #require(rack._liveInstrument(id))
        #expect(new !== old)
        #expect(rack.auxRouting.links[aux]?.source === new)
        #expect(targets(rack, id, bus: 1).contains { $0 === rack._liveAuxTarget(aux) })
        #expect(targets(rack, id, bus: 0).count == 1)
    }

    /// Instrument entfernt / Kanal gelöscht: Aux bleibt, „kein Eingang“; neu zuordnen verbindet.
    @Test func orphanedAuxStaysAndCanBeReassigned() async throws {
        let (rack, id) = try await rack()
        defer { rack.replaceAll([]) }
        let aux = try #require(rack.addAuxChannel(for: id))
        rack.setInstrument(nil, for: id)
        #expect(rack.auxRouting.states[aux] == .noInstrument)
        #expect(rack.auxRouting.links[aux] == nil)
        rack.removeChannel(id)
        #expect(rack.channel(aux) != nil, "Aux bleibt")
        #expect(rack.auxRouting.states[aux] == .missing)

        let other = try #require(rack.addChannel(name: "Inst 2"))
        rack.setInstrument(Self.multi, for: other)
        rack.setAuxInput(AuxInput(channel: other, bus: 2), for: aux)
        #expect(rack.auxRouting.states[aux] == .connected)
        #expect(targets(rack, other, bus: 2).contains { $0 === rack._liveAuxTarget(aux) })
    }

    /// Zwei Aux auf demselben Bus: der erste gewinnt, der zweite „doppelt“, ohne Verbindung.
    @Test func duplicateBusConnectsOnlyTheFirst() async throws {
        let (rack, id) = try await rack()
        defer { rack.replaceAll([]) }
        let a1 = try #require(rack.addAuxChannel(for: id))
        let a2 = try #require(rack.addAuxChannel(for: id))
        rack.setAuxInput(AuxInput(channel: id, bus: 1), for: a2)
        #expect(rack.auxRouting.states[a1] == .connected)
        #expect(rack.auxRouting.states[a2] == .duplicate)
        #expect(!targets(rack, id, bus: 1).contains { $0 === rack._liveAuxTarget(a2) })
        #expect(rack.auxRouting.links[a2] == nil)
        // Gewinner zieht auf Bus 2: der andere rückt ohne Zutun nach (Codex M4-01).
        rack.setAuxInput(AuxInput(channel: id, bus: 2), for: a1)
        #expect(rack.auxRouting.states[a2] == .connected)
        #expect(targets(rack, id, bus: 1).contains { $0 === rack._liveAuxTarget(a2) })
        #expect(targets(rack, id, bus: 2).contains { $0 === rack._liveAuxTarget(a1) })
        // Gegenrichtung: der frühere Kanal zieht zurück auf Bus 1 und verdrängt den späteren.
        rack.setAuxInput(AuxInput(channel: id, bus: 1), for: a1)
        #expect(rack.auxRouting.states[a1] == .connected)
        #expect(rack.auxRouting.states[a2] == .duplicate)
        #expect(rack.auxRouting.links[a2] == nil, "verdrängte Verbindung gelöst")
        #expect(!targets(rack, id, bus: 1).contains { $0 === rack._liveAuxTarget(a2) })
        #expect(targets(rack, id, bus: 1).contains { $0 === rack._liveAuxTarget(a1) })
        // Gewinner gelöscht: Nachrücker verbindet ohne Zutun.
        rack.removeChannel(a1)
        #expect(rack.auxRouting.states[a2] == .connected)
        #expect(targets(rack, id, bus: 1).contains { $0 === rack._liveAuxTarget(a2) })
    }

    /// Bus fehlt (Instrument mit weniger Ausgängen) → „kein Eingang“, kein Neuladen.
    @Test func missingBusIsNoInput() async throws {
        let (rack, id) = try await rack()
        defer { rack.replaceAll([]) }
        let aux = try #require(rack.addAuxChannel(for: id))
        rack.setAuxInput(AuxInput(channel: id, bus: 7), for: aux)
        #expect(rack.auxRouting.states[aux] == .busMissing)
        #expect(rack.instrumentStatus[id] == .ready, "Elternkanal unberührt")
    }

    /// Verbinden des Aux-Eingangs scheitert: Aux „Fehler“, Elternkanal und Hauptausgang gesund;
    /// keine automatische Wiederholung, „Erneut verbinden“ hebt die Sperre auf.
    @Test func auxConnectFaultIsLocalAndNeedsRetry() async throws {
        let (rack, id) = try await rack()
        defer { rack.replaceAll([]); FoFConnectFaultHook = nil }
        let aux = try #require(rack.addAuxChannel(for: id))
        let gain = try #require(rack._liveAuxTarget(aux))
        rack.setAuxInput(AuxInput(channel: id, bus: 2), for: aux)   // trennt, verbindet neu …
        FoFConnectFaultHook = { $0 === gain }
        rack.setAuxInput(AuxInput(channel: id, bus: 1), for: aux)   // … und scheitert hier
        guard case .failed = rack.auxRouting.states[aux] else { Issue.record("kein Fehlerzustand"); return }
        #expect(rack.instrumentStatus[id] == .ready)
        #expect(targets(rack, id, bus: 0).count == 1, "Hauptausgang verbunden")
        #expect(!targets(rack, id, bus: 1).contains { $0 === gain })
        FoFConnectFaultHook = nil
        rack.refreshAux()
        if case .failed = rack.auxRouting.states[aux] {} else { Issue.record("Sperre ohne Anstoß aufgehoben") }
        rack.retryAuxInput(aux)
        #expect(rack.auxRouting.states[aux] == .connected)
        #expect(targets(rack, id, bus: 1).contains { $0 === gain })
    }

    /// Aufräumfehler beim Trennen eines Aux-Eingangs: Graph außer Betrieb, alle Aux „außer Betrieb“.
    @Test func cleanupFaultTakesTheGraphOutOfService() async throws {
        let (rack, id) = try await rack()
        defer { rack.replaceAll([]); FoFCleanupFaultHook = nil }
        let aux = try #require(rack.addAuxChannel(for: id))
        let gain = try #require(rack._liveAuxTarget(aux))
        FoFCleanupFaultHook = { $0 === gain }
        rack.setAuxInput(AuxInput(channel: id, bus: 2), for: aux)
        FoFCleanupFaultHook = nil
        #expect(rack.engineError != nil)
        #expect(rack.auxRouting.states[aux] == .outOfService)
    }

    /// Projekt laden: Aux vor oder nach dem Elternkanal — verbunden, sobald das Instrument steht.
    @Test func loadOrderDoesNotMatter() async throws {
        let (rack, _) = try await rack()
        defer { rack.replaceAll([]) }
        let parent = InstrumentChannelData(name: "P")
        var p = parent; p.instrument = Self.multi
        let aux = InstrumentChannelData(name: "Out 1", source: .aux(AuxInput(channel: parent.id, bus: 1)))
        rack.replaceAll([aux, p])
        #expect(rack.instrumentStatus[parent.id] == .ready)
        #expect(rack.auxRouting.states[aux.id] == .connected)
        #expect(targets(rack, parent.id, bus: 1).contains { $0 === rack._liveAuxTarget(aux.id) })
    }

    /// Absturz des Instruments (Invalidierungsmeldung): Wiederanlauf lädt nach, die Aux hängen an
    /// der neuen Instanz; dazwischen zeigt keiner auf die tote.
    @Test func recoveryReconnectsAuxToTheNewInstance() async throws {
        let (rack, id) = try await rack()
        defer { rack.replaceAll([]) }
        rack.recoveryQuietTime = 0.05
        let aux = try #require(rack.addAuxChannel(for: id))
        let dead = try #require(rack._liveInstrument(id))
        let au = dead.auAudioUnit
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async {
                NotificationCenter.default.post(name: InstrumentRack.invalidationName, object: au)
                c.resume()
            }
        }
        for _ in 0..<1000 {
            if rack.auxRouting.links[aux] == nil { break }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        #expect(rack.auxRouting.links[aux]?.source !== dead)
        for _ in 0..<1000 {
            if let u = rack._liveInstrument(id), u !== dead, rack.auxRouting.states[aux] == .connected { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let new = try #require(rack._liveInstrument(id))
        #expect(new !== dead)
        #expect(rack.auxRouting.links[aux]?.source === new)
        #expect(targets(rack, id, bus: 1).contains { $0 === rack._liveAuxTarget(aux) })
    }

    /// Eigene Rate des Instruments (v1.18.9): auch der Aux bekommt eine Umrechnungsstufe; der Bus
    /// hängt an ihr, nicht direkt an der Gain-Stufe.
    @Test func parentRenderRateGivesTheAuxItsOwnStage() async throws {
        let (rack, id) = try await rack()
        defer { rack.replaceAll([]) }
        let device = try #require(rack.outputSampleRate, "Gerät nötig — sonst nicht geprüft")
        let others = InstrumentChannelData.renderRates.filter { $0 != device }
        let aux = try #require(rack.addAuxChannel(for: id))
        rack.setRenderRate(others[0], for: id)
        let t = targets(rack, id, bus: 1)
        #expect(t.count == 1)
        #expect(t.first === rack._liveAuxTarget(aux) && !(t.first === rack._liveGain(aux)), "Umrechnungsstufe dazwischen")
        #expect(t.first is AVAudioMixerNode)
        #expect(rack.auxRouting.states[aux] == .connected)
        #expect(rack.auxRouting.links[aux]?.rate == others[0])
        // Wechsel zwischen zwei abweichenden Raten: Stufe bleibt, Bus wird neu formatiert (M4-02).
        rack.setRenderRate(others[1], for: id)
        #expect(rack.auxRouting.links[aux]?.rate == others[1])
        let u = try #require(rack._liveInstrument(id))
        #expect(u.outputFormat(forBus: 1).sampleRate == others[1])
        #expect(u.outputFormat(forBus: 0).sampleRate == others[1], "alle Busse gleiche Rate")
        rack.setRenderRate(nil, for: id)
        #expect(targets(rack, id, bus: 1).contains { $0 === rack._liveAuxTarget(aux) })
        // Aux selbst hat keine eigene Rate (M4-04).
        rack.setRenderRate(others[0], for: aux)
        #expect(rack.channel(aux)?.renderRate == nil)
    }

    /// Anschluss des Aux an die Summe scheitert (M4-03): Fehlerzustand statt „verbunden“, Eingang
    /// wieder gelöst; „Erneut verbinden“ stellt beides her.
    @Test func sumHookFaultIsReportedAndRetried() async throws {
        let (rack, id) = try await rack()
        defer { rack.replaceAll([]); FoFConnectFaultHook = nil }
        guard rack._engineRunning else { Issue.record("Engine läuft nicht — Summenanschluss nicht geprüft"); return }
        FoFConnectFaultHook = { node in
            // Nur der Summenanschluss eines neuen Aux (Mixer → Summe) scheitert.
            rack.channels.contains { $0.source.isAux && rack._liveMixer($0.id) === node }
        }
        let aux = try #require(rack.addAuxChannel(for: id))
        guard case .failed = rack.auxRouting.states[aux] else { Issue.record("kein Fehlerzustand: \(String(describing: rack.auxRouting.states[aux]))"); return }
        #expect(rack.auxRouting.links[aux] == nil)
        #expect(!targets(rack, id, bus: 1).contains { $0 === rack._liveAuxTarget(aux) }, "Eingang gelöst")
        #expect(targets(rack, id, bus: 0).count == 1, "Hauptausgang unberührt")
        FoFConnectFaultHook = nil
        rack.refreshAux()
        if case .failed = rack.auxRouting.states[aux] {} else { Issue.record("kein automatischer Wiederholversuch erwartet") }
        rack.retryAuxInput(aux)
        #expect(rack.auxRouting.states[aux] == .connected)
        #expect(targets(rack, id, bus: 1).contains { $0 === rack._liveAuxTarget(aux) })
        // Summenanschluss wiederhergestellt (Codex R5).
        let mixer = try #require(rack._liveMixer(aux))
        let sum = mixer.engine?.outputConnectionPoints(for: mixer, outputBus: 0).compactMap { $0.node } ?? []
        #expect(sum.contains { $0 === mixer.engine?.mainMixerNode })
    }

    /// Eingangsmenü (Codex M5-02): nur freie Busse und der eigene Eingang.
    @Test func inputMenuOffersOnlyFreeBussesAndTheOwnInput() async throws {
        let (rack, id) = try await rack()
        defer { rack.replaceAll([]) }
        let a1 = try #require(rack.addAuxChannel(for: id))         // Bus 1
        let a2 = try #require(rack.addAuxChannel(for: id))         // Bus 2
        let c1 = rack.auxInputChoices(for: a1).map(\.input)
        #expect(c1 == [AuxInput(channel: id, bus: 1)], "Bus 2 gehört a2")
        rack.removeChannel(a2)
        let c1b = rack.auxInputChoices(for: a1).map(\.input)
        #expect(c1b == [AuxInput(channel: id, bus: 1), AuxInput(channel: id, bus: 2)])
        // Verwaist: Menü bietet die Ausgänge eines anderen Instruments an.
        rack.removeChannel(id)
        let other = try #require(rack.addChannel(name: "Inst 2"))
        rack.setInstrument(Self.multi, for: other)
        #expect(rack.auxInputChoices(for: a1).map(\.input) == [AuxInput(channel: other, bus: 1), AuxInput(channel: other, bus: 2)])
    }

    /// „+“ (Codex M5-04): bei allen Ausgängen belegt bzw. vollem Mixer ausgegraut mit Grund,
    /// bei Instrumenten ohne weitere Ausgänge gar nicht.
    @Test func plusAvailabilityExplainsWhy() async throws {
        let (rack, id) = try await rack()
        defer { rack.replaceAll([]) }
        #expect(rack.auxAddAvailability(for: id) == .available(bus: 1, name: "Out 1"))
        _ = rack.addAuxChannel(for: id); _ = rack.addAuxChannel(for: id)
        #expect(rack.auxAddAvailability(for: id) == .allTaken)
        let plain = try #require(rack.addChannel(name: "Leer"))
        #expect(rack.auxAddAvailability(for: plain) == nil, "kein Instrument, keine Taste")
        while rack.canAddChannel { _ = rack.addChannel(name: "x") }
        rack.removeChannel(rack.channels.first { $0.source.isAux }!.id)
        while rack.canAddChannel { _ = rack.addChannel(name: "y") }
        #expect(rack.auxAddAvailability(for: id) == .rackFull)
    }

    /// Bus, der die Rate von Bus 0 nicht annimmt (Codex M5-01): kein Eingang mit Fehler, weder über
    /// „+“ noch über einen gespeicherten Eingang; Bus 0 bleibt verbunden.
    @Test func busRefusingTheParentRateGetsNoInput() async throws {
        MultiOutTestInstrument.fixedRateBus = 2
        defer { MultiOutTestInstrument.fixedRateBus = nil }
        let (rack, id) = try await rack()
        defer { rack.replaceAll([]) }
        let device = try #require(rack.outputSampleRate, "Gerät nötig — sonst nicht geprüft")
        let rate = InstrumentChannelData.renderRates.first { $0 != device && $0 != 48_000 }!
        rack.setRenderRate(rate, for: id)
        let a1 = try #require(rack.addAuxChannel(for: id))         // Bus 1 nimmt jede Rate
        let a2 = try #require(rack.addAuxChannel(for: id))         // Bus 2 nur 48 kHz
        #expect(rack.auxRouting.states[a1] == .connected)
        guard case .failed = rack.auxRouting.states[a2] else {
            Issue.record("Bus 2 verbunden trotz abgelehnter Rate: \(String(describing: rack.auxRouting.states[a2]))"); return
        }
        #expect(targets(rack, id, bus: 2).isEmpty, "abgelehnter Bus ohne Abgang")
        // AVAudioEngine trennt beim gescheiterten Anschluss auch Bus 0 (gemessen): FoF verbindet
        // Hauptausgang und die übrigen Aux wieder.
        let main = try #require(rack._liveMainLink(id))
        #expect(targets(rack, id, bus: 0).count == 1 && targets(rack, id, bus: 0).first === main,
                "Hauptausgang wieder am erwarteten Ziel")
        #expect(targets(rack, id, bus: 1).contains { $0 === rack._liveAuxTarget(a1) }, "Aux 1 wieder verbunden")
        #expect(rack.auxRouting.states[a1] == .connected)
        // Gespeicherter Eingang auf demselben Bus (Projekt laden): ebenso kein Eingang.
        var p = InstrumentChannelData(name: "P"); p.instrument = Self.multi; p.renderRate = rate
        let aux = InstrumentChannelData(name: "Out 2", source: .aux(AuxInput(channel: p.id, bus: 2)))
        rack.replaceAll([p, aux])
        if case .failed = rack.auxRouting.states[aux.id] {} else {
            Issue.record("geladener Aux verbunden: \(String(describing: rack.auxRouting.states[aux.id]))")
        }
    }

    /// Codex M6-01: Ein gescheiterter Anschluss trennt nur einen Geschwister-Aux, Bus 0 bleibt.
    /// FoF findet den verlorenen Abgang, verbindet ihn neu und versucht den gescheiterten Aux genau
    /// einmal.
    @Test func failedConnectThatDropsASiblingRepairsOnlyTheSibling() async throws {
        let (rack, id) = try await rack()
        defer { rack.replaceAll([]); FoFConnectBusFaultHook = nil }
        let a1 = try #require(rack.addAuxChannel(for: id))
        let g1 = try #require(rack._liveAuxTarget(a1))
        let e = try #require(rack._liveInstrument(id)?.engine)
        let main = try #require(rack._liveMainLink(id))
        var tries2 = 0
        // Neuer Aux über „+“: kein nachfolgender Gesamtabgleich, nur die Reparatur kann a1 retten.
        FoFConnectBusFaultHook = { node in
            guard let a2 = rack.channels.first(where: { $0.auxInput?.bus == 2 })?.id,
                  node === rack._liveAuxTarget(a2) else { return false }
            tries2 += 1
            e.disconnectNodeInput(g1, bus: 0)       // Schaden am Geschwister, Bus 0 bleibt
            return true
        }
        let a2 = try #require(rack.addAuxChannel(for: id))
        #expect(tries2 == 1, "gescheiterter Aux genau einmal versucht")
        guard case .failed = rack.auxRouting.states[a2] else { Issue.record("kein Fehlerzustand"); return }
        #expect(rack.auxRouting.states[a1] == .connected)
        #expect(targets(rack, id, bus: 1).contains { $0 === g1 }, "Geschwister wiederhergestellt")
        #expect(targets(rack, id, bus: 2).isEmpty)
        #expect(targets(rack, id, bus: 0).count == 1 && targets(rack, id, bus: 0).first === main)
    }

    /// Codex M6-02: Scheitert während der Reparatur ein weiterer Aux, endet der Durchlauf; jeder
    /// Aux wurde einmal versucht, beide stehen auf Fehler, Bus 0 bleibt.
    @Test func secondFailureDuringRepairTerminates() async throws {
        let (rack, id) = try await rack()
        defer { rack.replaceAll([]); FoFConnectBusFaultHook = nil }
        let a1 = try #require(rack.addAuxChannel(for: id))
        let a2 = try #require(rack.addAuxChannel(for: id))
        let g1 = try #require(rack._liveAuxTarget(a1)), g2 = try #require(rack._liveAuxTarget(a2))
        let e = try #require(rack._liveInstrument(id)?.engine)
        var tries1 = 0, tries2 = 0
        FoFConnectBusFaultHook = { node in
            if node === g2 { tries2 += 1; e.disconnectNodeInput(g1, bus: 0); return true }
            if node === g1 { tries1 += 1; return true }
            return false
        }
        rack.retryAuxInput(a2)
        #expect(tries2 == 1 && tries1 == 1, "a1 \(tries1)×, a2 \(tries2)×")
        for a in [a1, a2] {
            if case .failed = rack.auxRouting.states[a] {} else {
                Issue.record("kein Fehlerzustand: \(String(describing: rack.auxRouting.states[a]))")
            }
        }
        #expect(targets(rack, id, bus: 0).count == 1)
        #expect(rack.engineError == nil)
        // Wiederholter Abgleich versucht gesperrte Aux nicht erneut.
        rack.reconcileAux(); rack.reconcileAux()
        #expect(tries2 == 1 && tries1 == 1)
    }
}
