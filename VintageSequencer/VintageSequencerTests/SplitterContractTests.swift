import Testing
import Foundation
import AVFoundation
@testable import VintageSequencer

// v1.20.159 — Verhalten von AVAudioEngine bei Mehrfachzielen (Sends), gemessen. Die sicheren Wege,
// auf die sich `AudioGraph` stützt: auf weniger Ziele neu verbinden, auf ein Ziel zurück und trennen,
// ein früheres Ziel erst nach dem Trennen ablösen. Nicht benutzt wird das Trennen eines Zweigs am
// Eingang seines Ziels (danach warf jede Abfrage der Ziele: Verteiler mit einem Zweig).

@MainActor @Suite(.serialized) struct SplitterContractTests {

    private func setUp() throws -> (AVAudioEngine, AVAudioMixerNode, AVAudioMixerNode, AVAudioMixerNode, AVAudioFormat) {
        let e = AVAudioEngine()
        let f = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        try e.enableManualRenderingMode(.offline, format: f, maximumFrameCount: 512)
        let a = AVAudioMixerNode(), m = AVAudioMixerNode(), b = AVAudioMixerNode()
        [a, m, b].forEach { e.attach($0) }
        e.connect(m, to: e.mainMixerNode, format: f)
        e.connect(b, to: e.mainMixerNode, format: f)
        #expect(FoFEngineConnectPoints(e, a, [AVAudioConnectionPoint(node: m, bus: 0), AVAudioConnectionPoint(node: b, bus: 0)], 0, f) == nil)
        return (e, a, m, b, f)
    }

    private func count(_ e: AVAudioEngine, _ n: AVAudioNode) -> Int? {
        var fault: NSString?
        return FoFEngineOutputPoints(e, n, 0, &fault)?.count
    }

    @Test func shrinkingByReconnectingStaysQueryable() throws {
        let (e, a, m, _, f) = try setUp()
        #expect(count(e, a) == 2)
        #expect(FoFEngineConnectPoints(e, a, [AVAudioConnectionPoint(node: m, bus: 0)], 0, f) == nil)
        #expect(count(e, a) == 1)
    }

    @Test func collapseThenDisconnectThenDetachATarget() throws {
        let (e, a, m, b, f) = try setUp()
        #expect(FoFEngineConnectPoints(e, a, [AVAudioConnectionPoint(node: m, bus: 0)], 0, f) == nil)
        #expect(FoFEngineDisconnectOutput(e, a) == nil)
        #expect(FoFEngineDetach(e, b) == nil)
        #expect(count(e, a) == 0)
        #expect(FoFEngineConnectBus(e, a, 0, m, 0, f) == nil)
        #expect(count(e, a) == 1)
    }

    /// v1.20.162 (Audio-Spur mit Send klang wie Tremolo): wie oft ruft die Engine eine Quelle vor einem
    /// Verteiler ab? Offline, 200 Zyklus à 512 Frames. `chain`: Stufen im Bus-Zweig wie im Rack.
    @Test(arguments: [0, 1, 2, 3]) func sourceBeforeASplitterIsPulledOncePerCycle(chain: Int) throws {
        let e = AVAudioEngine()
        let f = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        try e.enableManualRenderingMode(.offline, format: f, maximumFrameCount: 512)
        final class Count { var frames = 0; var times: [Double] = [] }
        let c = Count()
        let src = AVAudioSourceNode(format: f) { _, ts, n, _ in
            c.frames += Int(n); if c.times.count < 12 { c.times.append(ts.pointee.mSampleTime) }; return noErr
        }
        let a = AVAudioMixerNode(), b = AVAudioMixerNode()
        let busNodes: [AVAudioNode] = chain == 0 || chain == 3 ? [] : chain == 1 ? [AVAudioUnitEQ(numberOfBands: 8)] : [AVAudioUnitEQ(numberOfBands: 8), AVAudioMixerNode()]
        ([src, a, b] + busNodes).forEach { e.attach($0) }
        e.connect(src, to: a, format: f)
        e.connect(a, to: e.mainMixerNode, fromBus: 0, toBus: 0, format: f)
        // Bus-Zweig: b → (Stufen) → Summe auf eigenem Eingang
        var last: AVAudioNode = b
        for n in busNodes { e.connect(last, to: n, format: f); last = n }
        e.connect(last, to: e.mainMixerNode, fromBus: 0, toBus: 1, format: f)
        #expect(FoFEngineConnectPoints(e, a, [AVAudioConnectionPoint(node: e.mainMixerNode, bus: 0), AVAudioConnectionPoint(node: b, bus: 0)], 0, f) == nil)
        if chain == 3 { a.installTap(onBus: 0, bufferSize: 1024, format: nil) { _, _ in } }   // Pegelanzeige wie im Rack
        try e.start()
        defer { e.stop() }
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: e.manualRenderingFormat, frameCapacity: 512))
        for _ in 0..<200 { _ = try e.renderOffline(512, to: buf) }
        #expect(c.frames == 200 * 512, "Quelle \(c.frames) Frames statt \(200 * 512), Zeiten \(c.times)")
    }

    /// v1.20.162: Anschluss über Verbindungspunkte bei laufender Engine übernimmt das Format nicht (gemessen);
    /// `AudioGraph.connect(_:to:format:)` setzt es vorher über einen einfachen Anschluss.
    @Test func lateMixerGetsTheFormatThroughTheGraph() throws {
        let graph = AudioGraph(masterMeter: LevelMeter())
        let e = graph.engine()
        let f = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        try e.enableManualRenderingMode(.offline, format: f, maximumFrameCount: 512)
        let src = AVAudioSourceNode(format: f) { _, _, _, _ in noErr }
        e.attach(src); e.connect(src, to: e.mainMixerNode, format: f)
        try e.start(); defer { e.stop() }
        let g = AVAudioUnitEQ(numberOfBands: 2), m = AVAudioMixerNode(), b = AVAudioMixerNode()
        [g, m, b].forEach { e.attach($0) }
        e.connect(g, to: m, format: f)
        e.connect(b, to: e.mainMixerNode, fromBus: 0, toBus: e.mainMixerNode.nextAvailableInputBus, format: f)
        // Der Fehler der Engine: Verbindungspunkte bei laufender Engine lassen das Format stehen.
        let probe = AVAudioMixerNode()
        e.attach(probe)
        let pbus = e.mainMixerNode.nextAvailableInputBus
        #expect(FoFEngineConnectPoints(e, probe, [AVAudioConnectionPoint(node: e.mainMixerNode, bus: pbus)], 0, f) == nil)
        #expect(probe.outputFormat(forBus: 0).sampleRate == 44_100)
        // Über den Graph: in der Gerätefrequenz (Sends im laufenden Rack: BusSendTests).
        let bus = e.mainMixerNode.nextAvailableInputBus
        #expect(graph.connect(m, to: [AVAudioConnectionPoint(node: e.mainMixerNode, bus: bus)], format: f) == nil)
        #expect(m.outputFormat(forBus: 0).sampleRate == 48_000)
        #expect(e.mainMixerNode.inputFormat(forBus: bus).sampleRate == 48_000)
    }
}
