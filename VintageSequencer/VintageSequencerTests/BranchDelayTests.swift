import Testing
import Foundation
import AVFoundation
import AudioToolbox
import Atomics
@testable import VintageSequencer

// v1.19.0 — Multi-Out, Schritt 4: Zweigausgleich. Reine Rechnung (`BranchPlan`), Verzögerungsstufe
// offline mit Impulsen (`BranchDelayUnit`), Rack: Stufe je Zweig, Plan nur bei stehendem
// Transport. Offline bzw. Summe auf 0 — nichts ist zu hören.

/// Test-Effekt mit fester, deklarierter und tatsächlicher Latenz (Ring, verzögert um
/// `latency × Rate` Frames).
final class LatencyTestEffect: AUAudioUnit {
    static let desc = AudioComponentDescription(componentType: kAudioUnitType_Effect,
                                                componentSubType: 0x666C6174,       // 'flat'
                                                componentManufacturer: 0x466F4674,  // 'FoFt'
                                                componentFlags: AudioComponentFlags.sandboxSafe.rawValue,
                                                componentFlagsMask: 0)
    private static let registered: Void = {
        AUAudioUnit.registerSubclass(LatencyTestEffect.self, as: desc, name: "FoF Test: Latency", version: 1)
    }()
    static func register() { _ = registered }
    /// Latenz der nächsten Instanz (Sekunden).
    nonisolated(unsafe) static var nextLatency: Double = 0

    let seconds: Double
    private var inArray: AUAudioUnitBusArray!
    private var outArray: AUAudioUnitBusArray!
    private let ring = UnsafeMutablePointer<Float>.allocate(capacity: 1 << 17)
    private let pos = UnsafeMutablePointer<Int>.allocate(capacity: 1)

    override init(componentDescription: AudioComponentDescription,
                  options: AudioComponentInstantiationOptions = []) throws {
        seconds = Self.nextLatency
        ring.initialize(repeating: 0, count: 1 << 17); pos.initialize(to: 0)
        try super.init(componentDescription: componentDescription, options: options)
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        inArray = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [try AUAudioUnitBus(format: fmt)])
        outArray = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [try AUAudioUnitBus(format: fmt)])
        maximumFramesToRender = 4096
    }
    deinit { ring.deallocate(); pos.deallocate() }

    override var inputBusses: AUAudioUnitBusArray { inArray }
    override var outputBusses: AUAudioUnitBusArray { outArray }
    override var latency: TimeInterval { seconds }
    override var canProcessInPlace: Bool { true }

    override var internalRenderBlock: AUInternalRenderBlock {
        let ring = ring, pos = pos
        let d = Int((seconds * outArray[0].format.sampleRate).rounded())
        let mask = (1 << 17) - 1
        return { _, ts, frames, _, data, _, pull in
            guard let pull else { return kAudioUnitErr_NoConnection }
            var f = AudioUnitRenderActionFlags()
            let err = pull(&f, ts, frames, 0, data)
            guard err == noErr else { return err }
            // Nur der linke Kanal trägt den Impuls; rechts schweigt.
            let abl = UnsafeMutableAudioBufferListPointer(data)
            guard let p = abl[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            var w = pos.pointee
            for k in 0..<Int(frames) { ring[w & mask] = p[k]; p[k] = ring[(w - d) & mask]; w += 1 }
            pos.pointee = w
            if abl.count > 1, let r = abl[1].mData?.assumingMemoryBound(to: Float.self) {
                for k in 0..<Int(frames) { r[k] = 0 }
            }
            return noErr
        }
    }
}

@MainActor @Suite(.serialized) struct BranchDelayTests {

    // MARK: Reine Rechnung

    private let p = UUID(), a = UUID(), b = UUID()

    @Test func alignsAllBranchesToTheSlowest() {
        let plan = BranchPlan.compute(parent: p, instrument: 0.005, main: 0.002, aux: [a: 0.010, b: 0],
                                      rate: 48_000, capacityFrames: BranchDelayUnit.capacityFrames, maxAdvance: 0.1)
        #expect(plan.status == .aligned)
        #expect(plan.delays == [p: 384, a: 0, b: 480])           // 10 ms − 2 ms, 0, 10 ms
        #expect(abs(plan.total - 0.015) < 1e-9)                   // Instrument einmal + langsamster Zweig
        #expect(abs(plan.advance - 0.015) < 1e-9)
    }

    @Test func quantizesEachBranchBeforeTheDifference() {
        // 1,3 Frames und 0,6 Frames: gerundet 1 und 1 — gleiche quantisierte Gesamtlatenz.
        let plan = BranchPlan.compute(parent: p, instrument: 0, main: 1.3 / 48_000, aux: [a: 0.6 / 48_000],
                                      rate: 48_000, capacityFrames: 65_535, maxAdvance: 0.1)
        #expect(plan.delays == [p: 0, a: 0])
    }

    @Test func advanceIsCappedTheTotalIsNot() {
        let plan = BranchPlan.compute(parent: p, instrument: 0.08, main: 0, aux: [a: 0.05],
                                      rate: 48_000, capacityFrames: 65_535, maxAdvance: 0.1)
        #expect(plan.status == .aligned)
        #expect(plan.delays[p] == 2400)
        #expect(abs(plan.advance - 0.1) < 1e-9)
        #expect(abs(plan.total - 0.13) < 1e-9)
    }

    @Test func limitIs250msInclusive() {
        let at = BranchPlan.compute(parent: p, instrument: 0, main: 0, aux: [a: 0.25],
                                    rate: 48_000, capacityFrames: 65_535, maxAdvance: 0.1)
        #expect(at.status == .aligned && at.delays[p] == 12_000)
        let over = BranchPlan.compute(parent: p, instrument: 0, main: 0, aux: [a: 0.25 + 1.0 / 48_000],
                                      rate: 48_000, capacityFrames: 65_535, maxAdvance: 0.1)
        guard case .tooLarge(let s) = over.status else { Issue.record("kein tooLarge"); return }
        #expect(abs(s - 12_001.0 / 48_000) < 1e-9)
        #expect(over.delays == [p: 0, a: 0], "kein Teilausgleich")
        #expect(abs(over.advance - 0) < 1e-9, "Vorlauf wie ohne Aux (Hauptkette)")
    }

    @Test func capacityBelow250msAtHighRates() {
        // Kapazität kleiner als 250 ms der Rate: sie gilt, nicht die Zeitgrenze.
        let plan = BranchPlan.compute(parent: p, instrument: 0, main: 0, aux: [a: 0.2],
                                      rate: 384_000, capacityFrames: 65_535, maxAdvance: 0.1)
        guard case .tooLarge = plan.status else { Issue.record("Kapazität übersehen"); return }
    }

    /// Codex M7-04/M8-03: sehr große endliche Werte, NaN/∞, negative Angaben und eine unbrauchbare
    /// Rate stürzen nicht ab und melden nie „ausgerichtet“, sondern `.invalid` ohne Teilausgleich.
    @Test func invalidInputsGiveAnInvalidPlanWithoutTrap() {
        let cases: [(Double, Double, Double)] = [
            (.greatestFiniteMagnitude, 0, .greatestFiniteMagnitude),   // riesig, endlich
            (0, 4000, 8000),                                           // zwei Werte über der Grenze
            (0, 0, 3600.5),                                            // ein Wert knapp darüber
            (.nan, 0, 0), (0, .infinity, 0), (0, 0, -0.01),
            (0, .greatestFiniteMagnitude + .greatestFiniteMagnitude, 0), // übergelaufene Summe (∞)
        ]
        for (i, m, x) in cases {
            let plan = BranchPlan.compute(parent: p, instrument: i, main: m, aux: [a: x], rate: 48_000,
                                          capacityFrames: 65_535, maxAdvance: 0.1)
            #expect(plan.status == .invalid && plan.delays == [p: 0, a: 0], "\(i), \(m), \(x): \(plan.status)")
            #expect(plan.advance.isFinite && plan.advance <= 0.1)
        }
        for r in [0, -1, .nan, .infinity, 1e12] as [Double] {
            let plan = BranchPlan.compute(parent: p, instrument: 0, main: 0, aux: [a: 0.01], rate: r,
                                          capacityFrames: 65_535, maxAdvance: 0.1)
            #expect(plan.status == .invalid && plan.delays == [p: 0, a: 0], "Rate \(r)")
        }
        // Größte gültige Angabe: rechenbar, Unterschied über der Kapazität.
        let edge = BranchPlan.compute(parent: p, instrument: 0, main: 0, aux: [a: 3600], rate: 1_536_000,
                                      capacityFrames: 65_535, maxAdvance: 0.1)
        guard case .tooLarge = edge.status else { Issue.record("\(edge.status)"); return }
    }

    // MARK: Verzögerungsstufe offline

    /// Rendert einen Impuls bei `impulseAt` durch die Kette und liefert seine Position.
    private func impulsePosition(latency: Double, delay: Int, impulseAt: Int, frames: Int,
                                 block: AVAudioFrameCount) throws -> Int? {
        BranchDelayUnit.register(); LatencyTestEffect.register()
        let e = AVAudioEngine()
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        try e.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: 4096)
        var n = 0
        let src = AVAudioSourceNode(format: fmt) { _, _, count, abl in
            for buf in UnsafeMutableAudioBufferListPointer(abl) {
                let q = buf.mData!.assumingMemoryBound(to: Float.self)
                for k in 0..<Int(count) { q[k] = n + k == impulseAt ? 1 : 0 }
            }
            n += Int(count)
            return noErr
        }
        e.attach(src)
        var last: AVAudioNode = src
        if latency > 0 {
            LatencyTestEffect.nextLatency = latency
            let fx = AVAudioUnitEffect(audioComponentDescription: LatencyTestEffect.desc)
            e.attach(fx); e.connect(last, to: fx, format: fmt); last = fx
        }
        let d = AVAudioUnitEffect(audioComponentDescription: BranchDelayUnit.componentDescription)
        (d.auAudioUnit as? BranchDelayUnit)?.delayFrames.store(delay, ordering: .relaxed)
        e.attach(d); e.connect(last, to: d, format: fmt)
        e.connect(d, to: e.mainMixerNode, format: fmt)
        try e.start(); defer { e.stop() }
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: e.manualRenderingFormat, frameCapacity: block))
        var at = 0
        while at < frames {
            #expect(try e.renderOffline(block, to: buf) == .success)
            let l = buf.floatChannelData![0]
            for k in 0..<Int(buf.frameLength) where abs(l[k]) > 0.5 { return at + k }
            at += Int(buf.frameLength)
        }
        return nil
    }

    @Test func delayMovesTheImpulseByExactlyItsFrames() throws {
        #expect(try impulsePosition(latency: 0, delay: 0, impulseAt: 100, frames: 4096, block: 512) == 100)
        #expect(try impulsePosition(latency: 0, delay: 333, impulseAt: 100, frames: 4096, block: 512) == 433)
        #expect(try impulsePosition(latency: 0, delay: 333, impulseAt: 100, frames: 4096, block: 256) == 433)
    }

    @Test func delayAcrossTheRingWrap() throws {
        // Impuls bei 30 000, 40 000 Frames später: läuft über das Ringende (65 536).
        #expect(try impulsePosition(latency: 0, delay: 40_000, impulseAt: 30_000, frames: 80_000, block: 512) == 70_000)
        #expect(try impulsePosition(latency: 0, delay: BranchDelayUnit.capacityFrames, impulseAt: 10,
                                    frames: 70_000, block: 4096) == 10 + BranchDelayUnit.capacityFrames)
    }

    /// Zwei Zweige nach dem Plan: Effekt mit 10 ms Latenz gegen trockenen Zweig mit Ausgleich —
    /// der Impuls kommt samplegleich an.
    @Test func plannedBranchesArriveTogether() throws {
        for lat in [0.0, 0.010, 0.030] {
            let plan = BranchPlan.compute(parent: p, instrument: 0, main: 0, aux: [a: lat], rate: 48_000,
                                          capacityFrames: BranchDelayUnit.capacityFrames, maxAdvance: 0.1)
            let wet = try impulsePosition(latency: lat, delay: plan.delays[a]!, impulseAt: 50, frames: 8192, block: 512)
            let dry = try impulsePosition(latency: 0, delay: plan.delays[p]!, impulseAt: 50, frames: 8192, block: 512)
            #expect(wet != nil && wet == dry, "Latenz \(lat): nass \(String(describing: wet)), trocken \(String(describing: dry))")
        }
    }

    /// Ein Instrument, zwei Ausgänge in dieselbe Summe (Codex M7-05): Bus 0 trocken, Bus 1 über
    /// einen Effekt mit Latenz, beide mit Zweigausgleich nach Plan. Das Test-Instrument gibt je Bus
    /// eine Konstante ab Renderbeginn aus (0,1 bzw. 0,2): ausgerichtet springt die Summe in einem
    /// Frame auf 0,3; ohne Ausgleich zuerst auf 0,1.
    private func firstStep(latency: Double, aligned: Bool, block: AVAudioFrameCount) async throws -> (at: Int, value: Float)? {
        MultiOutTestInstrument.register(); BranchDelayUnit.register(); LatencyTestEffect.register()
        let u = try await AVAudioUnit.instantiate(with: MultiOutTestInstrument.desc, options: [])
        let e = AVAudioEngine()
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        try e.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: 4096)
        e.attach(u)
        let plan = BranchPlan.compute(parent: p, instrument: 0, main: 0, aux: [a: latency], rate: 48_000,
                                      capacityFrames: BranchDelayUnit.capacityFrames, maxAdvance: 0.1)
        func delay(_ f: Int) -> AVAudioUnit {
            let d = AVAudioUnitEffect(audioComponentDescription: BranchDelayUnit.componentDescription)
            (d.auAudioUnit as? BranchDelayUnit)?.delayFrames.store(aligned ? f : 0, ordering: .relaxed)
            e.attach(d); return d
        }
        let d0 = delay(plan.delays[p]!), d1 = delay(plan.delays[a]!)
        LatencyTestEffect.nextLatency = latency
        let fx = AVAudioUnitEffect(audioComponentDescription: LatencyTestEffect.desc)
        e.attach(fx)
        e.connect(u, to: d0, fromBus: 0, toBus: 0, format: fmt)
        e.connect(u, to: fx, fromBus: 1, toBus: 0, format: fmt)
        e.connect(fx, to: d1, format: fmt)
        let m = e.mainMixerNode
        e.connect(d0, to: m, fromBus: 0, toBus: m.nextAvailableInputBus, format: fmt)
        e.connect(d1, to: m, fromBus: 0, toBus: m.nextAvailableInputBus, format: fmt)
        try e.start(); defer { e.stop() }
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: e.manualRenderingFormat, frameCapacity: block))
        var at = 0
        while at < 8192 {
            #expect(try e.renderOffline(block, to: buf) == .success)
            let l = buf.floatChannelData![0]
            for k in 0..<Int(buf.frameLength) where l[k] > 0.05 { return (at + k, l[k]) }
            at += Int(buf.frameLength)
        }
        return nil
    }

    @Test func bothOutputsOfOneInstrumentArriveTogether() async throws {
        for (lat, block) in [(0.010, 512), (0.030, 256), (0.0, 512)] as [(Double, AVAudioFrameCount)] {
            let r = try #require(try await firstStep(latency: lat, aligned: true, block: block))
            #expect(abs(r.value - 0.3) < 0.001, "Latenz \(lat): erster Sprung \(r.value) bei \(r.at)")
            #expect(r.at == Int((lat * 48_000).rounded()))
        }
        // Gegenprobe ohne Ausgleich: der trockene Ausgang kommt zuerst.
        let off = try #require(try await firstStep(latency: 0.010, aligned: false, block: 512))
        #expect(abs(off.value - 0.1) < 0.001 && off.at == 0)
    }

    // MARK: Rack

    static let multi = PluginRef(description: MultiOutTestInstrument.desc, name: "Multi")
    static let latencyFX = PluginRef(description: LatencyTestEffect.desc, name: "Latency")

    /// Rack mit Test-Instrument; Effekte kommen aus `effects` (Latenzen in Sekunden, in Reihenfolge).
    private func rack(effects: [Double]) async throws -> (InstrumentRack, UUID) {
        MultiOutTestInstrument.register(); LatencyTestEffect.register()
        let rack = InstrumentRack()
        rack.setMasterVolume(0)
        var inst: [AVAudioUnit] = []
        for _ in 0..<2 { inst.append(try await AVAudioUnit.instantiate(with: MultiOutTestInstrument.desc, options: [])) }
        var fx: [AVAudioUnit] = []
        for l in effects {
            LatencyTestEffect.nextLatency = l
            fx.append(try await AVAudioUnit.instantiate(with: LatencyTestEffect.desc, options: []))
        }
        rack._instantiateOverride = { ref, done in
            if ref.subType == LatencyTestEffect.desc.componentSubType {
                done(fx.isEmpty ? nil : fx.removeFirst())
            } else {
                done(inst.isEmpty ? nil : inst.removeFirst())
            }
        }
        let id = try #require(rack.addChannel(name: "Inst"))
        rack.setInstrument(Self.multi, for: id)
        #expect(rack.instrumentStatus[id] == .ready)
        return (rack, id)
    }

    private func frames(_ s: Double, _ rack: InstrumentRack) -> Int {
        Int((s * (rack.outputSampleRate ?? 48_000)).rounded())
    }

    @Test func firstAuxBringsDelaysLastAuxRemovesThem() async throws {
        let (rack, id) = try await rack(effects: [])
        defer { rack.replaceAll([]) }
        #expect(rack._liveBranchDelay(id) == nil, "ohne Aux keine Stufe")
        let aux = try #require(rack.addAuxChannel(for: id))
        #expect(rack._liveBranchDelay(id) != nil && rack._liveBranchDelay(aux) != nil)
        #expect(rack.auxRouting.states[aux] == .connected)
        #expect(rack._appliedBranchPlan(id)?.delays == [id: 0, aux: 0])
        guard case .aligned = rack.auxRouting.compensation[id] else { Issue.record("nicht ausgerichtet"); return }
        rack.removeChannel(aux)
        #expect(rack._liveBranchDelay(id) == nil, "letzter Aux weg: Stufe weg")
        #expect(rack._appliedBranchPlan(id) == nil && rack.auxRouting.compensation[id] == nil)
        #expect(rack._liveInstrument(id).flatMap { u in u.engine?.outputConnectionPoints(for: u, outputBus: 0).count } == 1)
    }

    @Test func auxEffectLatencyDelaysTheMainBranch() async throws {
        let (rack, id) = try await rack(effects: [0.010])
        defer { rack.replaceAll([]) }
        let aux = try #require(rack.addAuxChannel(for: id))
        rack.addEffect(Self.latencyFX, to: aux)
        let plan = try #require(rack._appliedBranchPlan(id))
        #expect(plan.status == .aligned)
        #expect(plan.delays[id] == frames(0.010, rack) && plan.delays[aux] == 0)
        #expect(rack._liveBranchDelay(id)?.delayFrames.load(ordering: .relaxed) == frames(0.010, rack))
        #expect(abs((rack.routeLatency[id] ?? 0) - 0.010) < 0.000_1, "Vorlauf = Instrument + langsamster Zweig")
        // Aux-Effekt in der Kette des Aux: zwischen Eingang und Zweigausgleich.
        #expect(rack._liveAuxTarget(aux) === rack._liveEffect(aux, at: 0))
    }

    @Test func newPlanWaitsWhileTheTransportRuns() async throws {
        let (rack, id) = try await rack(effects: [0.010])
        defer { rack.replaceAll([]) }
        let aux = try #require(rack.addAuxChannel(for: id))
        let before = try #require(rack._appliedBranchPlan(id))
        rack.transportStarted()
        rack.addEffect(Self.latencyFX, to: aux)
        #expect(rack.auxRouting.compensation[id] == .pending)
        #expect(rack._appliedBranchPlan(id) == before, "alter Plan bleibt vollständig")
        #expect(rack._liveBranchDelay(id)?.delayFrames.load(ordering: .relaxed) == 0)
        rack.transportStopped()
        #expect(rack._appliedBranchPlan(id)?.delays[id] == frames(0.010, rack))
        guard case .aligned = rack.auxRouting.compensation[id] else { Issue.record("nicht eingesetzt"); return }
    }

    @Test func tooLargeDifferenceIsShownNotClipped() async throws {
        let (rack, id) = try await rack(effects: [0.300])
        defer { rack.replaceAll([]) }
        let aux = try #require(rack.addAuxChannel(for: id))
        rack.addEffect(Self.latencyFX, to: aux)
        guard case .tooLarge(let s) = rack.auxRouting.compensation[id] else {
            Issue.record("kein tooLarge: \(String(describing: rack.auxRouting.compensation[id]))"); return
        }
        #expect(abs(s - 0.300) < 0.001)
        #expect(rack._appliedBranchPlan(id)?.delays.values.allSatisfy { $0 == 0 } == true)
    }
}
