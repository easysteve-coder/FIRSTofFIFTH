import Testing
import AVFoundation
import Atomics
import Foundation
@testable import VintageSequencer

// v1.20.238 — Latenzausgleich der Busse: reine Rechnung (Codex A17, Freigabebeleg 1).

@Suite struct BusPlanTests {
    let rate = 48_000.0
    func plan(_ sources: [BusPlan.Source], _ buses: [UUID: Double]) -> BusPlan {
        BusPlan.compute(sources: sources, buses: buses, rate: rate, capacityFrames: BranchDelayUnit.capacityFrames, maxTotal: 0.25)
    }

    /// Ankunft am Ausgang (Frames relativ zur Sollzeit): trocken = −Vorlauf + Basis + Dry-Delay; über Bus b
    /// = −Vorlauf + Basis + L_b + D_b.
    @Test func codexExampleArrivesTogether() {
        let src = UUID(), pre = UUID(), post = UUID(), dry = UUID()
        let p = plan([.init(id: src, base: 0.020, buses: [pre, post], eligible: true),
                      .init(id: dry, base: 0.005, buses: [], eligible: true)],
                     [pre: 0.040, post: 0.010])
        #expect(p.extra[src] == 1920)
        #expect(p.busDelays[pre] == 0 && p.busDelays[post] == 1440)
        #expect(p.extra[dry] == nil)                                   // unabhängiger trockener Kanal: unverändert
        #expect(p.status[pre] == .aligned && p.status[post] == .aligned)
        let base = Int(0.020 * rate), adv = base + p.extra[src]!
        #expect(adv == 2880)
        let dryArrival = -adv + base + p.extra[src]!
        let preArrival = -adv + base + 1920 + p.busDelays[pre]!
        let postArrival = -adv + base + 480 + p.busDelays[post]!
        #expect(dryArrival == 0 && preArrival == 0 && postArrival == 0)
    }

    @Test func independentGroupsKeepTheirOwnHorizon() {
        let a = UUID(), b = UUID(), slow = UUID(), fast = UUID()
        let p = plan([.init(id: a, base: 0, buses: [slow], eligible: true),
                      .init(id: b, base: 0, buses: [fast], eligible: true)],
                     [slow: 0.180, fast: 0.010])
        #expect(p.extra[a] == 8640 && p.extra[b] == 480)
        #expect(p.busDelays[slow] == 0 && p.busDelays[fast] == 0)
        // Ein Zweifachsender verbindet die Gruppen.
        let c = UUID()
        let q = plan([.init(id: a, base: 0, buses: [slow], eligible: true),
                      .init(id: b, base: 0, buses: [fast], eligible: true),
                      .init(id: c, base: 0, buses: [slow, fast], eligible: true)],
                     [slow: 0.180, fast: 0.010])
        #expect(q.extra[a] == 8640 && q.extra[b] == 8640 && q.extra[c] == 8640)
        #expect(q.busDelays[fast] == 8160)
    }

    @Test func boundariesAndFallbacks() {
        let s = UUID(), t = UUID(), bus = UUID(), idle = UUID()
        // Bus ohne Sender: nichts zu tun.
        let none = plan([], [bus: 0.1])
        #expect(none.status[bus] == .idle && none.busDelays[bus] == 0)
        // Multi-Out/Freeze in der Gruppe: bisheriger Modus für die ganze Gruppe.
        let mo = plan([.init(id: s, base: 0, buses: [bus], eligible: true), .init(id: t, base: 0, buses: [bus], eligible: false)],
                      [bus: 0.05, idle: 0.02])
        #expect(mo.status[bus] == .unsupported && mo.extra[s] == 0 && mo.extra[t] == 0)
        #expect(mo.status[idle] == .idle)
        // Gesamtvorlauf genau 250 ms: ausgeglichen; knapp darüber: zu groß.
        let ok = plan([.init(id: s, base: 0.07, buses: [bus], eligible: true)], [bus: 0.18])
        #expect(ok.status[bus] == .aligned && ok.extra[s] == 8640)
        let over = plan([.init(id: s, base: 0.0701, buses: [bus], eligible: true)], [bus: 0.18])
        if case .tooLarge = over.status[bus] {} else { Issue.record("erwartet tooLarge") }
        #expect(over.extra[s] == 0 && over.busDelays[bus] == 0)
        // Ungültige Angaben.
        let bad = plan([.init(id: s, base: .nan, buses: [bus], eligible: true)], [bus: 0.01])
        #expect(bad.status[bus] == .invalid && bad.extra[s] == 0)
        let badBus = plan([.init(id: s, base: 0, buses: [bus], eligible: true)], [bus: -1])
        #expect(badBus.status[bus] == .invalid)
        let badRate = BusPlan.compute(sources: [.init(id: s, base: 0, buses: [bus], eligible: true)], buses: [bus: 0.01],
                                      rate: .nan, capacityFrames: 65_535, maxTotal: 0.25)
        #expect(badRate.status[bus] == .invalid)
    }
}

// MARK: - Gerenderter Signalweg offline und Einbau im Rack

@MainActor @Suite(.serialized) struct BusLatencyGraphTests {

    enum Path { case dry, pre, post }

    /// Baut den Signalweg des Racks offline nach: Quelle → Kanalkette (Basislatenz) → Pre-Stufe → Kanalmixer →
    /// [trockene Stufe → Summe, Post-Bus]; Pre-Stufe → Pre-Bus. Bus: Summierer → Effekt (L_b) → Busstufe → Summe.
    /// Nur `path` erreicht die Summe hörbar. Liefert die Ankunft des Impulses (Frame).
    private func arrival(_ path: Path, plan: BusPlan, source: UUID, pre: UUID, post: UUID,
                         base: Double, latPre: Double, latPost: Double, block: AVAudioFrameCount) throws -> Int? {
        BranchDelayUnit.register(); LatencyTestEffect.register()
        let e = AVAudioEngine()
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        try e.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: 4096)
        var n = 0
        let src = AVAudioSourceNode(format: fmt) { _, _, count, abl in
            for buf in UnsafeMutableAudioBufferListPointer(abl) {
                let q = buf.mData!.assumingMemoryBound(to: Float.self)
                for k in 0..<Int(count) { q[k] = n + k == 100 ? 1 : 0 }
            }
            n += Int(count)
            return noErr
        }
        func fx(_ s: Double) -> AVAudioUnit {
            LatencyTestEffect.nextLatency = s
            let u = AVAudioUnitEffect(audioComponentDescription: LatencyTestEffect.desc); e.attach(u); return u
        }
        func delay(_ f: Int) -> AVAudioUnit {
            let d = AVAudioUnitEffect(audioComponentDescription: BranchDelayUnit.componentDescription)
            (d.auAudioUnit as? BranchDelayUnit)?.delayFrames.store(f, ordering: .relaxed)
            e.attach(d); return d
        }
        func mixer() -> AVAudioMixerNode { let m = AVAudioMixerNode(); e.attach(m); return m }
        e.attach(src)
        let chain = fx(base), preStage = mixer(), chMixer = mixer()
        let dry = delay(plan.extra[source] ?? 0)
        let busPreIn = mixer(), busPostIn = mixer()
        let busPreFX = fx(latPre), busPostFX = fx(latPost)
        let busPreD = delay(plan.busDelays[pre] ?? 0), busPostD = delay(plan.busDelays[post] ?? 0)
        let gateDry = mixer(), gatePre = mixer(), gatePost = mixer()
        gateDry.outputVolume = path == .dry ? 1 : 0
        gatePre.outputVolume = path == .pre ? 1 : 0
        gatePost.outputVolume = path == .post ? 1 : 0
        e.connect(src, to: chain, format: fmt)
        e.connect(chain, to: preStage, format: fmt)
        e.connect(preStage, to: [AVAudioConnectionPoint(node: chMixer, bus: 0), AVAudioConnectionPoint(node: busPreIn, bus: 0)],
                  fromBus: 0, format: fmt)
        e.connect(chMixer, to: [AVAudioConnectionPoint(node: dry, bus: 0), AVAudioConnectionPoint(node: busPostIn, bus: 0)],
                  fromBus: 0, format: fmt)
        e.connect(busPreIn, to: busPreFX, format: fmt); e.connect(busPreFX, to: busPreD, format: fmt)
        e.connect(busPostIn, to: busPostFX, format: fmt); e.connect(busPostFX, to: busPostD, format: fmt)
        e.connect(dry, to: gateDry, format: fmt); e.connect(busPreD, to: gatePre, format: fmt); e.connect(busPostD, to: gatePost, format: fmt)
        let m = e.mainMixerNode
        for g in [gateDry, gatePre, gatePost] { e.connect(g, to: m, fromBus: 0, toBus: m.nextAvailableInputBus, format: fmt) }
        try e.start(); defer { e.stop() }
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: e.manualRenderingFormat, frameCapacity: block))
        var at = 0
        while at < 16_384 {
            #expect(try e.renderOffline(block, to: buf) == .success)
            let l = buf.floatChannelData![0]
            for k in 0..<Int(buf.frameLength) where abs(l[k]) > 0.2 { return at + k }
            at += Int(buf.frameLength)
        }
        return nil
    }

    /// Codex-Beispiel: Basis 20 ms, Pre-Bus 40 ms, Post-Bus 10 ms. Trocken, Pre- und Post-Return kommen im selben
    /// Frame an; ohne Ausgleich kommt der Pre-Return 40 ms nach dem trockenen.
    @Test func dryPreAndPostReturnsArriveTogether() throws {
        let src = UUID(), pre = UUID(), post = UUID()
        let plan = BusPlan.compute(sources: [.init(id: src, base: 0.020, buses: [pre, post], eligible: true)],
                                   buses: [pre: 0.040, post: 0.010], rate: 48_000,
                                   capacityFrames: BranchDelayUnit.capacityFrames, maxTotal: 0.25)
        for block in [512, 256] as [AVAudioFrameCount] {
            let got = try [Path.dry, .pre, .post].map {
                try arrival($0, plan: plan, source: src, pre: pre, post: post, base: 0.020, latPre: 0.040, latPost: 0.010, block: block)
            }
            // Ankunft = Impuls + Basis + zusätzlicher Vorlauf (der Vorlauf zieht die Quelle in der App um genau so viel vor).
            #expect(got.allSatisfy { $0 == 100 + 960 + 1920 }, "Block \(block): \(got)")
        }
        let none = BusPlan()
        let dry = try arrival(.dry, plan: none, source: src, pre: pre, post: post, base: 0.020, latPre: 0.040, latPost: 0.010, block: 512)
        let wet = try arrival(.pre, plan: none, source: src, pre: pre, post: post, base: 0.020, latPre: 0.040, latPost: 0.010, block: 512)
        #expect(dry == 1060 && wet == 1060 + 1920, "Gegenprobe ohne Ausgleich: \(String(describing: dry)), \(String(describing: wet))")
    }

    // MARK: Rack

    private static let sampler = PluginRef(description: AVAudioUnitSampler().audioComponentDescription, name: "Sampler")
    private static let latencyFX = PluginRef(description: LatencyTestEffect.desc, name: "Latency")

    private func frames(_ s: Double, _ rack: InstrumentRack) -> Int { Int((s * (rack.outputSampleRate ?? 48_000)).rounded()) }

    @Test func rackInstallsPlanAtStandstillAndKeepsItWhileRunning() async throws {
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
        let a = try #require(rack.addChannel(name: "A"))
        rack.setInstrument(Self.sampler, for: a)
        let dryCh = try #require(rack.addChannel(name: "Trocken"))
        rack.setInstrument(Self.sampler, for: dryCh)
        let hall = try #require(rack.addBusChannel(name: "Hall"))
        rack.addEffect(Self.latencyFX, to: hall)
        let echo = try #require(rack.addBusChannel(name: "Echo"))
        rack.addEffect(Self.latencyFX, to: echo)
        #expect(rack._liveBranchDelay(hall) != nil, "Bus hat seine Stufe vor dem Fader")
        #expect(rack._liveDryDelay(a) == nil, "ohne Send keine trockene Stufe")
        guard rack._isHooked(a) else { Issue.record("Kanal nicht an der Summe"); return }

        rack.setSend(0, bus: hall, for: a)
        rack.setSend(1, bus: echo, for: a)
        rack.setSendPre(1, true, for: a)
        let dry = try #require(rack._liveDryDelay(a))
        #expect(rack._mixerTargets(a).contains { $0 === rack._dryNode(a) }, "Mixer speist die trockene Stufe")
        #expect(rack._dryFeedsSum(a), "trockene Stufe hängt an der Summe")
        // Ohne eigenen Aufruf der Routenrechnung (R17-02): der Send setzt den Plan im Stillstand sofort ein.
        let l = frames(0.040, rack)
        #expect(rack.appliedBusPlan.extra[a] == l && dry.delayFrames.load(ordering: .relaxed) == l)
        #expect(rack._liveBranchDelay(hall)?.delayFrames.load(ordering: .relaxed) == 0)
        #expect(rack._liveBranchDelay(echo)?.delayFrames.load(ordering: .relaxed) == l - frames(0.010, rack))
        #expect(abs((rack.routeLatency[a] ?? 0) - 0.040) < 0.000_1, "Vorlauf um den langsamsten Bus")
        #expect((rack.routeLatency[dryCh] ?? 1) == 0, "unabhängiger Kanal unverändert")
        #expect(rack._liveDryDelay(dryCh) == nil)
        #expect(rack.auxRouting.busCompensation[hall] == .status(.aligned))

        // Im Lauf: letzter Send weg — der alte Plan bleibt, die trockene Stufe auch (kein Vorziehen).
        rack.transportStarted()
        rack.setSend(0, bus: nil, for: a)
        rack.setSend(0, bus: nil, for: a)                               // der zweite rückt auf Platz 0
        #expect(rack.channel(a)?.sends.isEmpty == true)
        rack.updateRouteLatencies()
        #expect(rack._liveDryDelay(a)?.delayFrames.load(ordering: .relaxed) == l, "alter Plan bleibt bis zum Stopp")
        #expect(abs((rack.routeLatency[a] ?? 0) - 0.040) < 0.000_1)
        #expect(rack.auxRouting.busCompensation[hall] == .pending, "Anzeige: Ausgleich nach Stopp")
        rack.transportStopped()
        #expect(rack.appliedBusPlan.extra[a] == nil, "nach dem Stopp abgelöst")
        #expect(rack._liveDryDelay(a)?.delayFrames.load(ordering: .relaxed) ?? 0 == 0,
                "Stufe bleibt bis zum nächsten Umbau auf 0 stehen (R17-07)")
        #expect((rack.routeLatency[a] ?? 1) == 0)
        #expect(rack._isHooked(a) && rack._outputQueryFaults == 0)
    }
}
