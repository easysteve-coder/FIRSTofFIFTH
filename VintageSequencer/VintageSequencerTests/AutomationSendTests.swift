import Testing
import AVFoundation
import Atomics
@testable import VintageSequencer

// v1.20.247 — Automation der Sends: je Send mit Hüllkurve eine Stufe im Abzweig.
@MainActor @Suite(.serialized) struct AutomationSendTests {
    static let sampler = PluginRef(description: AVAudioUnitSampler().audioComponentDescription, name: "Sampler")

    private func rackWithSend() throws -> (InstrumentRack, UUID, UUID) {
        let rack = InstrumentRack()
        rack.setMasterVolume(0)
        rack._instantiateOverride = { _, done in done(AVAudioUnitSampler()) }
        let a = try #require(rack.addChannel(name: "A"))
        rack.setInstrument(Self.sampler, for: a)
        let hall = try #require(rack.addBusChannel(name: "Bus 1"))
        rack.setSend(0, bus: hall, for: a)
        rack.setSendLevel(0, 0.25, for: a)
        return (rack, a, hall)
    }

    @Test func sendLaneInsertsAStageInTheBranch() throws {
        let (rack, a, hall) = try rackWithSend()
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        guard rack._isHooked(a) else { Issue.record("Kanal nicht an der Summe"); return }
        let lane = AutomationLane(target: .send(bus: hall), points: [.init(pulse: 0, value: 0.1), .init(pulse: 96, value: 0.9)])
        rack.setAutomation(lane, target: .send(bus: hall), for: a)
        let stage = try #require(rack._sendStage(a, bus: hall))
        let slot = try #require(rack._slot(a))
        #expect(stage.ring === rack.automationRing(slot, lane: 2) && stage.panRing == nil)
        #expect(rack._outputQueryFaults == 0, "nach Einbau")
        #expect(rack._sendStageFeeds(a, bus: hall), "Mixer → Stufe → Bus")
        #expect(rack._autoStage(a) == nil, "Kanalstufe unberührt")
        let hand0 = Float(bitPattern: rack.automationRing(slot, lane: 2).hand.load(ordering: .relaxed))
        #expect(hand0 == 0.25, "Handwert = Sendpegel")
        let snaps = rack.automationSnapshots()
        #expect(snaps.count == 1 && snaps[0].lane == 2 && snaps[0].values == [0.1, 0.9], "Pegel roh")
        // Handwert folgt dem Regler (ohne Lauf kein Abfangen).
        rack.setSendLevel(0, 0.5, for: a)
        let hand1 = Float(bitPattern: rack.automationRing(slot, lane: 2).hand.load(ordering: .relaxed))
        #expect(hand1 == 0.5)
        // Pre: dieselbe Stufe hängt jetzt an der Pre-Fader-Stufe.
        #expect(rack._outputQueryFaults == 0, "vor Pre")
        rack.setSendPre(0, true, for: a)
        #expect(rack._outputQueryFaults == 0, "nach Pre")
        #expect(rack._sendStage(a, bus: hall) === stage && rack._sendStageFeeds(a, bus: hall), "Pre-Abgriff speist die Stufe")
        rack.setSendPre(0, false, for: a)
        #expect(rack._outputQueryFaults == 0, "nach Post")
        #expect(rack._sendStageFeeds(a, bus: hall))
        // Hüllkurve weg: Stufe weg, der Send hängt wieder direkt mit seinem Pegel am Bus.
        rack.setAutomation(nil, target: .send(bus: hall), for: a)
        #expect(rack._sendStage(a, bus: hall) == nil)
        #expect(rack._sendTargets(a).first?.volume == 0.5)
        #expect(rack._outputQueryFaults == 0)
    }

    @Test func removingTheSendOrTheBusDropsTheStage() throws {
        let (rack, a, hall) = try rackWithSend()
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        guard rack._isHooked(a) else { Issue.record("Kanal nicht an der Summe"); return }
        let lane = AutomationLane(target: .send(bus: hall), points: [.init(pulse: 0, value: 0.3)])
        rack.setAutomation(lane, target: .send(bus: hall), for: a)
        #expect(rack._sendStage(a, bus: hall) != nil)
        rack.setSend(0, bus: nil, for: a)
        #expect(rack._sendStage(a, bus: hall) == nil, "Send entfernt: Stufe weg")
        #expect(rack.channel(a)?.automationLane(.send(bus: hall)) != nil, "Hüllkurve bleibt sichtbar, ohne Wirkung")
        #expect(rack.automationSnapshots().isEmpty)
        // Neuer Send auf denselben Bus: die Hüllkurve wirkt wieder.
        rack.setSend(0, bus: hall, for: a)
        #expect(rack._sendStage(a, bus: hall) != nil && rack._sendStageFeeds(a, bus: hall))
        // Bus löschen: Stufe geht mit.
        rack.removeChannel(hall)
        #expect(rack._sendStage(a, bus: hall) == nil && rack.channel(a)?.sends.isEmpty == true)
        #expect(rack._outputQueryFaults == 0)
    }

    @Test func twoSendStagesUseTheirOwnLanes() throws {
        let (rack, a, hall) = try rackWithSend()
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        guard rack._isHooked(a) else { Issue.record("Kanal nicht an der Summe"); return }
        let delay = try #require(rack.addBusChannel(name: "Bus 2"))
        rack.setSend(1, bus: delay, for: a)
        rack.setAutomation(AutomationLane(target: .send(bus: hall), points: [.init(pulse: 0, value: 0.2)]), target: .send(bus: hall), for: a)
        rack.setAutomation(AutomationLane(target: .send(bus: delay), points: [.init(pulse: 0, value: 0.7)]), target: .send(bus: delay), for: a)
        let s1 = try #require(rack._sendStage(a, bus: hall)), s2 = try #require(rack._sendStage(a, bus: delay))
        #expect(s1.ring !== s2.ring)
        let lanes = Set(rack.automationSnapshots().map(\.lane))
        #expect(lanes == [2, 3])
        #expect(rack._sendStageFeeds(a, bus: hall) && rack._sendStageFeeds(a, bus: delay))
    }

    /// Der Takt-Thread speist die Send-Ringspuren (R23-01): zwei Sends mit gegensätzlichen Kurven, einer Pre, Handwerte
    /// weit weg von der Kurve. Jeder Ring bekommt nur die Punkte seiner eigenen Kurve, am Stopp die Rückgabe.
    @Test func tickFeedsBothSendLanes() throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        rack.setMasterVolume(0)
        rack._instantiateOverride = { _, done in done(AVAudioUnitSampler()) }
        defer { engine.stop(); rack._instantiateOverride = nil; rack.replaceAll([]) }
        for t in engine.patterns[0].tracks { for i in t.lane.steps.indices { t.lane.steps[i].isActive = false } }
        engine.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 4)], enabled: true, loops: true))
        let a = try #require(rack.addChannel(name: "A"))
        rack.setInstrument(Self.sampler, for: a)
        let hall = try #require(rack.addBusChannel(name: "Bus 1"))
        let delay = try #require(rack.addBusChannel(name: "Bus 2"))
        rack.setSend(0, bus: hall, for: a); rack.setSendLevel(0, 0.5, for: a)
        rack.setSend(1, bus: delay, for: a); rack.setSendLevel(1, 0.5, for: a); rack.setSendPre(1, true, for: a)
        rack.setAutomation(AutomationLane(target: .send(bus: hall), points: [.init(pulse: 0, value: 0.1)]), target: .send(bus: hall), for: a)
        rack.setAutomation(AutomationLane(target: .send(bus: delay), points: [.init(pulse: 0, value: 0.9)]), target: .send(bus: delay), for: a)
        let s1 = try #require(rack._sendStage(a, bus: hall)), s2 = try #require(rack._sendStage(a, bus: delay))
        let r1 = try #require(s1.ring), r2 = try #require(s2.ring)
        #expect(r1 !== r2)
        engine.setClockMode(.external)
        engine.play()
        let gap: UInt64 = 20_000_000
        let t0 = mach_absolute_time() + 5_000_000_000
        var seen1: [Float] = [], seen2: [Float] = []
        func collect() {
            while let e = r1.peek() { if !e.flags.contains(.release) { seen1.append(e.value) }; r1.pop() }
            while let e = r2.peek() { if !e.flags.contains(.release) { seen2.append(e.value) }; r2.pop() }
        }
        for p in 0..<48 { engine._rt3aDriveOneExternalTick(at: t0 + UInt64(p) * gap); collect() }
        #expect(r1.lastSession.load(ordering: .relaxed) != 0 && r2.lastSession.load(ordering: .relaxed) != 0, "beide Ringe bespielt")
        #expect(!seen1.isEmpty && seen1.allSatisfy { abs($0 - 0.1) < 1e-6 }, "\(seen1.prefix(4))")
        #expect(!seen2.isEmpty && seen2.allSatisfy { abs($0 - 0.9) < 1e-6 }, "\(seen2.prefix(4))")
        // Seit Plan A3 verlässt die Wiedergabe den Song nicht mehr im Lauf (Fokus gilt ab dem Stopp; den laufenden
        // Abschnitt löschen hält an). Die Rückgabe an den Handwert beim Verlassen ist damit nicht mehr erreichbar.
    }

    /// R23-02: Laden mit verzögertem letztem Effekt (Kanal wartet auf seine Kette); Bus vor und nach dem Sender in der
    /// Datei. Mit dem Anschluss steht die Send-Stufe, Post und Pre, und der Snapshot trägt ihre Spuren.
    @Test func loadWithPendingEffectBuildsTheSendStages() async throws {
        MultiOutTestInstrument.register()
        let inst = try await AVAudioUnit.instantiate(with: MultiOutTestInstrument.desc, options: [])
        for busFirst in [true, false] {
            let rack = InstrumentRack()
            rack.setMasterVolume(0)
            let delay = AVAudioUnitDelay()
            var pendingEffect: ((AVAudioUnit?) -> Void)?
            rack._instantiateOverride = { ref, done in
                if ref.componentKey == PluginRef(description: MultiOutTestInstrument.desc, name: "").componentKey { done(inst) }
                else { pendingEffect = done }
            }
            defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
            let b1 = InstrumentChannelData(name: "Bus 1", source: .bus), b2 = InstrumentChannelData(name: "Bus 2", source: .bus)
            var data = InstrumentChannelData(name: "A")
            data.source = .instrument(PluginRef(description: MultiOutTestInstrument.desc, name: "Multi"))
            data.effects = [PluginRef(description: delay.audioComponentDescription, name: "Delay")]
            data.sends = [ChannelSend(bus: b1.id, level: 0.4), ChannelSend(bus: b2.id, level: 0.6, pre: true)]
            data.automation = [AutomationLane(target: .send(bus: b1.id), points: [.init(pulse: 0, value: 0.2)]),
                               AutomationLane(target: .send(bus: b2.id), points: [.init(pulse: 0, value: 0.8)])]
            rack.replaceAll(busFirst ? [b1, b2, data] : [data, b1, b2])
            #expect(!rack._isHooked(data.id), "Effekt lädt noch")
            let finish = try #require(pendingEffect)
            finish(delay)
            guard rack._isHooked(data.id) else { Issue.record("Kanal nicht an der Summe"); continue }
            #expect(rack._sendStage(data.id, bus: b1.id) != nil && rack._sendStageFeeds(data.id, bus: b1.id), "Post, busFirst \(busFirst)")
            #expect(rack._sendStage(data.id, bus: b2.id) != nil && rack._sendStageFeeds(data.id, bus: b2.id), "Pre, busFirst \(busFirst)")
            #expect(Set(rack.automationSnapshots().map(\.lane)) == [2, 3])
            #expect(rack._outputQueryFaults == 0)
        }
    }

    /// R23-03: Send entfernen schließt den offenen Durchgang ab (Take in der Kurve) und beendet den Griff, bevor der Send
    /// weg ist; ein später Reglerwert der alten Geste trifft den nachgerückten Send nicht.
    @Test func removingASendEndsItsTakeAndGrip() throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        defer { rack.replaceAll([]) }
        let a = try #require(rack.addChannel(name: "A"))
        let hall = try #require(rack.addBusChannel(name: "Bus 1"))
        let delay = try #require(rack.addBusChannel(name: "Bus 2"))
        rack.setSend(0, bus: hall, for: a); rack.setSendLevel(0, 0.3, for: a)
        rack.setSend(1, bus: delay, for: a); rack.setSendLevel(1, 0.4, for: a)
        rack.setAutomation(AutomationLane(target: .send(bus: hall), points: [.init(pulse: 0, value: 0.1)]), target: .send(bus: hall), for: a)
        let k = AutomationKey(a, .send(bus: hall))
        let sess = AutomationWriteSession(mode: .latch, value: 0.7)
        sess.segments = [[(pulse: 96, value: 0.7), (pulse: 192, value: 0.7)]]
        engine.automationSessions[k] = sess
        engine.automationGrips.insert(k)
        rack.setSend(0, bus: nil, for: a)
        #expect(engine.automationSessions[k] == nil && !engine.automationGrips.contains(k))
        #expect(engine.automationOrphanGrips.contains(k), "Griff der alten Geste verpufft")
        let lane = try #require(rack.channel(a)?.automationLane(.send(bus: hall)))
        #expect(lane.points.contains { $0.pulse >= 96 && $0.pulse <= 192 && abs($0.value - 0.7) < 1e-6 }, "Take übernommen")
        // Delay rückt auf Platz 0. Die alte Geste (an Hall gebunden) ändert ihn nicht.
        rack.setSendLevel(bus: hall, 0.9, for: a)
        #expect(rack.channel(a)?.sends.map(\.bus) == [delay] && rack.channel(a)?.sends.first?.level == 0.4)
        rack.setSendLevel(bus: delay, 0.6, for: a)
        #expect(rack.channel(a)?.sends.first?.level == 0.6)
    }

    /// R23-06: Eine Ringspur, die eben noch Bus A gehörte, kommt leer zur Stufe von Bus B.
    @Test func reusedLaneStartsEmpty() throws {
        let (rack, a, hall) = try rackWithSend()
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        guard rack._isHooked(a) else { Issue.record("Kanal nicht an der Summe"); return }
        let delay = try #require(rack.addBusChannel(name: "Bus 2"))
        rack.setAutomation(AutomationLane(target: .send(bus: hall), points: [.init(pulse: 0, value: 0.2)]), target: .send(bus: hall), for: a)
        rack.setAutomation(AutomationLane(target: .send(bus: delay), points: [.init(pulse: 0, value: 0.8)]), target: .send(bus: delay), for: a)
        let slot = try #require(rack._slot(a))
        let r = rack.automationRing(slot, lane: 2)
        #expect(rack._sendStage(a, bus: hall)?.ring === r)
        r.push(host: mach_absolute_time() + 1_000_000_000, value: 0.2, session: 7, epoch: r.epoch.load(ordering: .relaxed))
        rack.setSend(0, bus: nil, for: a)
        rack.setSend(0, bus: delay, for: a)
        #expect(rack._sendStage(a, bus: delay)?.ring === r, "dieselbe Spur")
        #expect(r.pending == 0, "Punkte von Bus 1 verworfen")
    }

    /// R23-05: Vorlauf je Send-Stufe aus dem Busweg (Kette plus Busverzögerung). Bei ausgerichtetem Plan gleich dem
    /// trockenen Vorlauf, auch für den schnelleren Bus (dessen Verzögerung füllt auf).
    @Test func sendStageAdvanceFollowsTheBusPath() async throws {
        LatencyTestEffect.register()
        let rack = InstrumentRack()
        rack.setMasterVolume(0)
        var fx: [AVAudioUnit] = []
        for l in [0.040, 0.010] {
            LatencyTestEffect.nextLatency = l
            fx.append(try await AVAudioUnit.instantiate(with: LatencyTestEffect.desc, options: []))
        }
        rack._instantiateOverride = { ref, done in
            if ref.subType == LatencyTestEffect.desc.componentSubType { done(fx.isEmpty ? nil : fx.removeFirst()) }
            else { done(AVAudioUnitSampler()) }
        }
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        let latencyFX = PluginRef(description: LatencyTestEffect.desc, name: "Latenz")
        let a = try #require(rack.addChannel(name: "A"))
        rack.setInstrument(Self.sampler, for: a)
        let hall = try #require(rack.addBusChannel(name: "Hall")); rack.addEffect(latencyFX, to: hall)
        let echo = try #require(rack.addBusChannel(name: "Echo")); rack.addEffect(latencyFX, to: echo)
        guard rack._isHooked(a) else { Issue.record("Kanal nicht an der Summe"); return }
        rack.setSend(0, bus: hall, for: a)
        rack.setSend(1, bus: echo, for: a)
        rack.setAutomation(AutomationLane(target: .send(bus: hall), points: [.init(pulse: 0, value: 0.2)]), target: .send(bus: hall), for: a)
        rack.setAutomation(AutomationLane(target: .send(bus: echo), points: [.init(pulse: 0, value: 0.8)]), target: .send(bus: echo), for: a)
        rack.updateRouteLatencies()
        let r1 = try #require(rack._sendStage(a, bus: hall)?.ring), r2 = try #require(rack._sendStage(a, bus: echo)?.ring)
        let tps = Double(HostTime.nanosToMachTime(1_000_000_000))
        let a1 = Double(r1.advanceHost.load(ordering: .relaxed)) / tps, a2 = Double(r2.advanceHost.load(ordering: .relaxed)) / tps
        #expect(abs(a1 - 0.040) < 0.000_1 && abs(a2 - 0.040) < 0.000_1, "\(a1) \(a2)")
    }

    /// R24-02/04: Scheitert der Anschluss Stufe → Bus, läuft der Send direkt mit Handpegel weiter; die Stufe wird erst
    /// nach dem neuen Fan-out gelöst, ihr Durchgang endet wie beim Entfernen des Sends, kein Neustart der Engine.
    @Test func failedStageConnectFallsBackToTheDirectSend() async throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        rack.setMasterVolume(0)
        rack._instantiateOverride = { _, done in done(AVAudioUnitSampler()) }
        defer { rack._connectFault = nil; rack._instantiateOverride = nil; rack.replaceAll([]) }
        let a = try #require(rack.addChannel(name: "A"))
        rack.setInstrument(Self.sampler, for: a)
        let hall = try #require(rack.addBusChannel(name: "Bus 1"))
        rack.setSend(0, bus: hall, for: a); rack.setSendLevel(0, 0.25, for: a)
        guard rack._isHooked(a) else { Issue.record("Kanal nicht an der Summe"); return }
        let k = AutomationKey(a, .send(bus: hall))
        let sess = AutomationWriteSession(mode: .latch, value: 0.7)
        sess.segments = [[(pulse: 0, value: 0.7), (pulse: 96, value: 0.7)]]
        rack._connectFault = { $0.auAudioUnit is AutomationStageUnit ? "Testfehler" : nil }
        rack.setAutomation(AutomationLane(target: .send(bus: hall), points: [.init(pulse: 0, value: 0.1)]), target: .send(bus: hall), for: a)
        engine.automationSessions[k] = sess
        #expect(rack._sendStage(a, bus: hall) == nil, "Stufe abgelöst")
        #expect(rack._retiringStages(a) == 0, "nach dem Fan-out gelöst")
        #expect(rack._sendTargets(a).first?.volume == 0.25, "direkter Send mit Handpegel")
        #expect(rack.automationSnapshots().isEmpty)
        #expect(rack._outputQueryFaults == 0)
        // Ende des Durchgangs kommt nach dem Umbau auf Main.
        for _ in 0..<20 where engine.automationSessions[k] != nil { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(engine.automationSessions[k] == nil, "Durchgang endet wie beim Entfernen des Sends")
    }

    /// R24-05: Kanal löschen verwirft dessen offenen Durchgang (kein Kurven-Undo für einen gelöschten Kanal); Bus löschen
    /// übernimmt den Durchgang des Senders.
    @Test func deletingTheSourceDropsItsTakeDeletingTheBusKeepsIt() throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        defer { rack.replaceAll([]) }
        let um = engine.documentUndo
        um.groupsByEvent = false
        engine.undoManager = um
        let a = try #require(rack.addChannel(name: "A"))
        let b = try #require(rack.addChannel(name: "B"))
        let hall = try #require(rack.addBusChannel(name: "Bus 1"))
        for c in [a, b] {
            rack.setSend(0, bus: hall, for: c)
            rack.setAutomation(AutomationLane(target: .send(bus: hall), points: [.init(pulse: 0, value: 0.1)]), target: .send(bus: hall), for: c)
        }
        func session() -> AutomationWriteSession {
            let s = AutomationWriteSession(mode: .latch, value: 0.7)
            s.segments = [[(pulse: 96, value: 0.7), (pulse: 192, value: 0.7)]]; return s
        }
        engine.automationSessions[AutomationKey(a, .send(bus: hall))] = session()
        // Leere Gruppe zum Vergleich: dieselbe Undo-Lage wie nach dem Löschen, wenn nichts registriert wurde.
        um.beginUndoGrouping(); um.endUndoGrouping()
        let undoBefore = um.canUndo ? um.undoActionName : nil
        um.beginUndoGrouping(); rack.removeChannel(a); um.endUndoGrouping()
        #expect(engine.automationSessions.isEmpty, "verworfen")
        #expect((um.canUndo ? um.undoActionName : nil) == undoBefore, "kein Kurven-Undo für den gelöschten Kanal")
        #expect(um.undoActionName != engine.strings.undoAutomationWrite)
        engine.automationSessions[AutomationKey(b, .send(bus: hall))] = session()
        um.beginUndoGrouping(); rack.removeChannel(hall); um.endUndoGrouping()
        #expect(engine.automationSessions.isEmpty)
        #expect(rack.channel(b)?.automationLane(.send(bus: hall))?.points.contains { abs($0.value - 0.7) < 1e-6 } == true,
                "Take des Senders übernommen")
    }

    /// R24-01/R25-03: Der Busweg hinter einer Send-Stufe zählt zum Clock-Vorlauf; im Lauf sinkt er nicht, erst nach dem Stopp.
    @Test func clockLeadCoversTheSendAndHoldsWhileRunning() async throws {
        LatencyTestEffect.register()
        let rack = InstrumentRack()
        rack.setMasterVolume(0)
        LatencyTestEffect.nextLatency = 0.040
        let fx = try await AVAudioUnit.instantiate(with: LatencyTestEffect.desc, options: [])
        rack._instantiateOverride = { ref, done in
            done(ref.subType == LatencyTestEffect.desc.componentSubType ? fx : AVAudioUnitSampler())
        }
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        let a = try #require(rack.addChannel(name: "A"))
        rack.setInstrument(Self.sampler, for: a)
        let hall = try #require(rack.addBusChannel(name: "Hall"))
        rack.addEffect(PluginRef(description: LatencyTestEffect.desc, name: "Latenz"), to: hall)
        guard rack._isHooked(a) else { Issue.record("Kanal nicht an der Summe"); return }
        rack.setSend(0, bus: hall, for: a)
        rack.setAutomation(AutomationLane(target: .send(bus: hall), points: [.init(pulse: 0, value: 0.2)]), target: .send(bus: hall), for: a)
        rack.updateRouteLatencies()
        #expect(rack.maxRouteLatency >= 0.039, "\(rack.maxRouteLatency)")
        rack.transportStarted()
        rack.setSend(0, bus: nil, for: a)
        rack.updateRouteLatencies()
        #expect(rack.maxRouteLatency >= 0.039, "im Lauf gehalten")
        rack.transportStopped()
        #expect(rack.maxRouteLatency < 0.001, "nach dem Stopp gesenkt: \(rack.maxRouteLatency)")
    }

    @Test func keysTellSendsApart() {
        let id = UUID(), b1 = UUID(), b2 = UUID()
        let keys: Set<AutomationKey> = [AutomationKey(id, .volume), AutomationKey(id, .pan),
                                        AutomationKey(id, .send(bus: b1)), AutomationKey(id, .send(bus: b2))]
        #expect(keys.count == 4)
        #expect(keys.contains(AutomationKey(id, .send(bus: b1))))
    }

    @Test func sendLaneMetricsRoundTrip() {
        let t = AutomationTarget.send(bus: UUID())
        for v in [0.0, 0.1, 0.5, 1.0] {
            let y = AutomationLaneMetrics.y(v, target: t, height: 52)
            #expect(abs(AutomationLaneMetrics.value(y, target: t, height: 52) - v) < 1e-6)
        }
        #expect(AutomationLaneMetrics.y(1, target: t, height: 52) == 4, "0 dB oben")
    }

    /// Ein Griff am Send-Regler, den die Engine beendet hat, verstellt den Sendpegel nicht; danach wieder normal.
    @Test func orphanedSendGripKeepsTheLevel() throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        let a = try #require(rack.addChannel(name: "A"))
        let hall = try #require(rack.addBusChannel(name: "Bus 1"))
        defer { rack.replaceAll([]) }
        rack.setSend(0, bus: hall, for: a)
        rack.setSendLevel(0, 0.3, for: a)
        let k = AutomationKey(a, .send(bus: hall))
        engine.automationOrphanGrips.insert(k)
        rack.setSendLevel(0, 0.9, for: a)
        #expect(rack.channel(a)?.sends.first?.level == 0.3, "späte Ausgabe verpufft")
        #expect(engine.automationOrphanGrips.contains(AutomationKey(a, .send(bus: hall))))
        let accepted = rack.sendTouched(a, bus: hall, began: false)
        #expect(!accepted && engine.automationOrphanGrips.isEmpty)
        rack.setSendLevel(0, 0.9, for: a)
        #expect(rack.channel(a)?.sends.first?.level == 0.9)
        // Ohne Lauf nimmt die Automation keinen Griff an.
        #expect(!rack.sendTouched(a, bus: hall, began: true))
    }
}
