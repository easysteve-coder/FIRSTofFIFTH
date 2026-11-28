import Testing
import Foundation
import AVFoundation
import AudioToolbox
import Atomics
@testable import VintageSequencer

// v1.19.0 — Multi-Out: Ein Instrument mit mehreren verbundenen Ausgangsbussen ruft den
// Render-Observer je Bus und Zyklus einmal (gemessen an SCXT, `.agent_handoff/multiout_probe2.swift`).
// Ereignisse dürfen nur beim ersten Aufruf des Zyklus zugestellt werden, auch wenn Bus 0 gar
// nicht verbunden ist.

/// Test-Instrument mit drei Stereo-Ausgängen. Bus b gibt die Konstante (b + 1) / 10 aus und zählt
/// empfangene Note-Ons (aus der Ereignisliste des Renderaufrufs).
final class MultiOutTestInstrument: AUAudioUnit {
    static let desc = AudioComponentDescription(componentType: kAudioUnitType_MusicDevice,
                                                componentSubType: 0x666D6F74,       // 'fmot'
                                                componentManufacturer: 0x466F4674,  // 'FoFt'
                                                componentFlags: AudioComponentFlags.sandboxSafe.rawValue,
                                                componentFlagsMask: 0)
    private static let registered: Void = {
        AUAudioUnit.registerSubclass(MultiOutTestInstrument.self, as: desc, name: "FoF Test: MultiOut", version: 1)
    }()
    static func register() { _ = registered }

    static let busCount = 3
    let noteOns = ManagedAtomic<Int>(0)
    /// v1.20.140: All Notes Off (CC123) und SysEx-Nachrichten, für den Empfängerwechsel.
    let allNotesOff = ManagedAtomic<Int>(0)
    let sysEx = ManagedAtomic<Int>(0)
    /// R30-03: Ereignislisten, in denen ein Note-On vor einem SysEx-Ereignis stand.
    let noteBeforeSysEx = ManagedAtomic<Int>(0)
    private var outArray: AUAudioUnitBusArray!

    override init(componentDescription: AudioComponentDescription,
                  options: AudioComponentInstantiationOptions = []) throws {
        try super.init(componentDescription: componentDescription, options: options)
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let busses = try (0..<Self.busCount).map { b -> AUAudioUnitBus in
            let bus = try AUAudioUnitBus(format: fmt); bus.name = "Out \(b)"; return bus
        }
        outArray = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: busses)
        maximumFramesToRender = 4096
    }

    override var outputBusses: AUAudioUnitBusArray { outArray }

    /// Tests (Codex M5-01): dieser Bus nimmt nur 48 kHz an.
    nonisolated(unsafe) static var fixedRateBus: Int?
    override func shouldChange(to format: AVAudioFormat, for bus: AUAudioUnitBus) -> Bool {
        if let b = Self.fixedRateBus, outArray.count > b, outArray[b] === bus, format.sampleRate != 48_000 { return false }
        return super.shouldChange(to: format, for: bus)
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        let ons = noteOns, panic = allNotesOff, sx = sysEx, order = noteBeforeSysEx
        return { _, _, frames, bus, data, events, _ in
            var e = events
            var sawNote = false, misordered = false
            while let ev = e {
                if ev.pointee.head.eventType == .midiSysEx {
                    sx.wrappingIncrement(ordering: .relaxed)
                    if sawNote { misordered = true }
                } else if ev.pointee.head.eventType == .MIDI {
                    let m = ev.pointee.MIDI
                    if m.data.0 == 0xF0 { sx.wrappingIncrement(ordering: .relaxed); if sawNote { misordered = true } }
                    if m.length >= 3, m.data.0 & 0xF0 == 0x90, m.data.2 > 0 { ons.wrappingIncrement(ordering: .relaxed); sawNote = true }
                    if m.length >= 3, m.data.0 & 0xF0 == 0xB0, m.data.1 == 123 { panic.wrappingIncrement(ordering: .relaxed) }
                }
                e = UnsafePointer(ev.pointee.head.next)
            }
            if misordered { order.wrappingIncrement(ordering: .relaxed) }
            let v = Float(bus + 1) / 10
            for buf in UnsafeMutableAudioBufferListPointer(data) {
                guard let p = buf.mData?.assumingMemoryBound(to: Float.self) else { continue }
                for i in 0..<Int(frames) { p[i] = v }
            }
            return noErr
        }
    }
}

@MainActor @Suite(.serialized) struct MultiOutObserverTests {

    private func instrument() async throws -> AVAudioUnit {
        MultiOutTestInstrument.register()
        return try await AVAudioUnit.instantiate(with: MultiOutTestInstrument.desc, options: [])
    }

    /// Offline-Engine, verbindet die gegebenen Busse je über einen eigenen Mixer an die Summe.
    private func engine(_ u: AVAudioUnit, busses: [Int]) throws -> AVAudioEngine {
        let e = AVAudioEngine()
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        try e.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: 512)
        e.attach(u)
        for b in busses {
            let m = AVAudioMixerNode(); e.attach(m)
            e.connect(u, to: m, fromBus: b, toBus: 0, format: fmt)
            e.connect(m, to: e.mainMixerNode, format: fmt)
        }
        return e
    }

    private func run(busses: [Int], cycles: Int = 8) async throws
        -> (calls: Int, deliveries: Int, noteOns: Int) {
        let u = try await instrument()
        let e = try engine(u, busses: busses)
        let queue = AUEventQueue()
        queue.setActive(true)
        let life = PluginLifecycle(hostSync: HostSync(), recorder: AudioDiagnostics())
        let binding = HostBinding()
        let token = try #require(life.installInstrumentObserver(u, queue: Unmanaged.passUnretained(queue),
                                                                binding: binding, occupancy: queue.occupancyEpoch))
        defer { life.removeObserver(token, from: u); e.stop() }
        try e.start()
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: e.manualRenderingFormat, frameCapacity: 512))
        for c in 0..<cycles {
            if c == 2 { _ = queue.pushFromMain(0x90, 60, 100) }
            #expect(try e.renderOffline(512, to: buf) == .success)
        }
        let au = try #require(u.auAudioUnit as? MultiOutTestInstrument)
        #expect(binding.overlaps.load(ordering: .relaxed) == 0)
        return (binding.renders.load(ordering: .relaxed), binding.deliveries.load(ordering: .relaxed),
                au.noteOns.load(ordering: .relaxed))
    }

    @Test func singleBusDeliversEveryCycle() async throws {
        let r = try await run(busses: [0])
        #expect(r.calls == 8 && r.deliveries == 8)
        #expect(r.noteOns == 1)
    }

    @Test func severalBussesDeliverOncePerCycle() async throws {
        let r = try await run(busses: [0, 1, 2])
        #expect(r.calls == 24)               // je Bus ein Aufruf
        #expect(r.deliveries == 8)           // zugestellt nur einmal je Zyklus
        #expect(r.noteOns == 1)
    }

    /// Nur ein Aux-Bus verbunden: Bus 0 ruft nie, Zustellung trotzdem in jedem Zyklus.
    @Test func auxOnlyStillDelivers() async throws {
        let r = try await run(busses: [2])
        #expect(r.calls == 8 && r.deliveries == 8)
        #expect(r.noteOns == 1)
    }

    private func stamp(host: UInt64? = nil, sample: Double? = nil) -> AudioTimeStamp {
        var t = AudioTimeStamp()
        if let host { t.mHostTime = host; t.mFlags.insert(.hostTimeValid) }
        if let sample { t.mSampleTime = sample; t.mFlags.insert(.sampleTimeValid) }
        return t
    }

    /// Zyklusvertrag (Codex R2-01, MO3-02): Samplezeit 0 zählt als erster Zyklus, Host- und
    /// Samplezeit sind getrennte Domänen, das Vorzeichen bleibt erhalten, ohne gültige Zeit gilt
    /// jeder Aufruf als neuer Zyklus und beendet die alte Kennung.
    @Test func cycleKeyContract() {
        let b = HostBinding()
        #expect(b.beginsCycle(stamp(sample: 0), frames: 512))            // Startzustand ist „kein Zyklus“
        #expect(!b.beginsCycle(stamp(sample: -0.0), frames: 512))        // −0 = +0, zweiter Bus
        #expect(b.beginsCycle(stamp(sample: 512), frames: 512))
        #expect(b.beginsCycle(stamp(sample: -512), frames: 512))         // Vorzeichen zählt
        #expect(b.beginsCycle(stamp(host: 512), frames: 512))            // gleiche Zahl, andere Domäne
        #expect(!b.beginsCycle(stamp(host: 512, sample: 9), frames: 512)) // Hostzeit hat Vorrang
        #expect(b.beginsCycle(stamp(), frames: 512))                     // ohne Zeit: neu …
        #expect(b.beginsCycle(stamp(host: 512), frames: 512))            // … und alte Kennung beendet
        #expect(b.beginsCycle(stamp(sample: .nan), frames: 512))         // nicht endlich = ohne Zeit
        #expect(b.intervalMismatches.load(ordering: .relaxed) == 0)
        #expect(b.beginsCycle(stamp(sample: 1024), frames: 512))
        #expect(!b.beginsCycle(stamp(sample: 1024), frames: 256))        // anderes Intervall: gezählt
        #expect(b.intervalMismatches.load(ordering: .relaxed) == 1)
    }

    /// Installieren des Observers setzt die Zykluskennung der Bindung zurück (MO3-04, M4-05):
    /// ein schon verbrauchter Zeitwert gilt danach wieder als neuer Zyklus. Ohne Rücksetzen
    /// scheitert dieser Test (geprüft).
    @Test func installResetsTheCycleKey() async throws {
        let u = try await instrument()
        let queue = AUEventQueue()
        let life = PluginLifecycle(hostSync: HostSync(), recorder: AudioDiagnostics())
        let binding = HostBinding()
        #expect(binding.beginsCycle(stamp(sample: 0), frames: 512))
        #expect(!binding.beginsCycle(stamp(sample: 0), frames: 512))
        let e = try engine(u, busses: [0])
        let token = try #require(life.installInstrumentObserver(u, queue: Unmanaged.passUnretained(queue), binding: binding, occupancy: queue.occupancyEpoch))
        defer { life.removeObserver(token, from: u); e.stop() }
        #expect(binding.beginsCycle(stamp(sample: 0), frames: 512), "neue Zeitbasis nach Installation")
    }

    /// Neuinstallation derselben Bindung an derselben AU mit echtem Offline-Render: jede Runde
    /// stellt ihren ersten Block zu. Scheitert ohne `resetCycle` (geprüft).
    @Test func reinstallOnSameBindingStartsANewCycleBase() async throws {
        let u = try await instrument()
        let queue = AUEventQueue(); queue.setActive(true)
        let life = PluginLifecycle(hostSync: HostSync(), recorder: AudioDiagnostics())
        let binding = HostBinding()
        for round in 0..<2 {
            let e = try engine(u, busses: [0, 1])
            let token = try #require(life.installInstrumentObserver(u, queue: Unmanaged.passUnretained(queue),
                                                                    binding: binding, occupancy: queue.occupancyEpoch))
            try e.start()
            let buf = try #require(AVAudioPCMBuffer(pcmFormat: e.manualRenderingFormat, frameCapacity: 512))
            // Genau ein Block je Runde, beide bei Samplezeit 0: ohne Rücksetzen beim Installieren
            // gälte der zweite als derselbe Zyklus und würde nicht zugestellt (Codex M4-05).
            #expect(try e.renderOffline(512, to: buf) == .success)
            e.stop()
            life.removeObserver(token, from: u)
            e.detach(u)
            #expect(binding.deliveries.load(ordering: .relaxed) == round + 1)
        }
        #expect(binding.overlaps.load(ordering: .relaxed) == 0)
    }

    /// Testprüfung 29 / R29x-02 (v1.20.140/141): Empfängerwechsel am echten Adapter. Der Observer des
    /// alten Instruments (A) bleibt hängen, der des neuen (B) kommt dazu — beide an derselben
    /// Warteschlange. Je eine eigene Offline-Engine, damit die Reihenfolge feststeht: einmal A vor B,
    /// einmal B vor A. Je Ausgabeblock geprüft: A bekommt nach dem Wechsel nichts (kein Anschlag,
    /// kein Not-Aus, kein SysEx); B bekommt im ersten Block seinen Anschlag, genau 16 × CC123 und
    /// das SysEx-Paket genau einmal, danach nichts mehr; der offene Not-Aus von A verfällt.
    @Test func receiverSwitchAtTheAdapter() async throws {
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        func offline(_ u: AVAudioUnit) throws -> AVAudioEngine {
            let e = AVAudioEngine()
            try e.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: 512)
            e.attach(u); e.connect(u, to: e.mainMixerNode, format: fmt)
            return e
        }
        for aFirst in [true, false] {
            let u1 = try await instrument(), u2 = try await instrument()
            let eA = try offline(u1), eB = try offline(u2)
            let q = AUEventQueue()
            q.setActive(true)
            let life = PluginLifecycle(hostSync: HostSync(), recorder: AudioDiagnostics())
            let a = try #require(life.installInstrumentObserver(u1, queue: Unmanaged.passUnretained(q),
                                                                binding: HostBinding(), occupancy: q.occupancyEpoch))
            try eA.start(); try eB.start()
            let buf = try #require(AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 512))
            let au1 = try #require(u1.auAudioUnit as? MultiOutTestInstrument)
            let au2 = try #require(u2.auAudioUnit as? MultiOutTestInstrument)
            func counts(_ au: MultiOutTestInstrument) -> [Int] {
                [au.noteOns.load(ordering: .relaxed), au.allNotesOff.load(ordering: .relaxed), au.sysEx.load(ordering: .relaxed)]
            }
            _ = q.pushFromMain(0x90, 60, 100)
            #expect(try eA.renderOffline(512, to: buf) == .success)
            #expect(counts(au1) == [1, 0, 0])
            q.requestAllNotesOff()                                       // offen für A
            q.invalidate()
            let occB = q.beginOccupancy()
            let b = try #require(life.installInstrumentObserver(u2, queue: Unmanaged.passUnretained(q),
                                                                binding: HostBinding(), occupancy: occB))
            defer { life.removeObserver(a, from: u1); life.removeObserver(b, from: u2); eA.stop(); eB.stop() }
            q.requestAllNotesOff()                                       // für B (entwertet davor)
            _ = q.pushFromMain(0x90, 62, 100)
            let ticket = try #require(q.offerSysEx([0xF0, 0x00, 0x20, 0x33, 0x01, 0x10, 0xF7, 0xF0, 0x7F, 0x01, 0xF7]))
            for block in 0..<3 {
                for e in aFirst ? [eA, eB] : [eB, eA] { #expect(try e.renderOffline(512, to: buf) == .success) }
                #expect(counts(au1) == [1, 0, 0], "A, Block \(block), A zuerst \(aFirst): \(counts(au1))")
                #expect(counts(au2) == [1, 16, 2], "B, Block \(block), A zuerst \(aFirst): \(counts(au2))")
            }
            #expect(q.sysExState(ticket) == .delivered)
            #expect(q.foreignRenders.load(ordering: .relaxed) == 3 && q.consumerOverlaps.load(ordering: .relaxed) == 0)
        }
    }

    /// R29z-02: Zustelllast am echten Adapter — ein Block mit dem größten erlaubten Klangpaket
    /// (128 Nachrichten, 32 KB) und 512 Noten zugleich, gegenüber einem Block nur mit Noten. Alle
    /// Nachrichten kommen in diesem Block an, Klang vor Noten.
    @Test func sysExLoadUnderMIDIAtTheAdapter() async throws {
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let per = AUEventQueue.maxSysExBytes / AUEventQueue.maxSysExMessages
        let message = [UInt8(0xF0)] + Array(repeating: UInt8(0x01), count: per - 2) + [0xF7]
        let packet = Array(repeating: message, count: AUEventQueue.maxSysExMessages).flatMap { $0 }
        #expect(AUEventQueue.isSysExPacket(packet))
        func block(withSysEx: Bool) async throws -> (ms: Double, sx: Int, ons: Int) {
            let u = try await instrument()
            let e = AVAudioEngine()
            try e.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: 512)
            e.attach(u); e.connect(u, to: e.mainMixerNode, format: fmt)
            let q = AUEventQueue(); q.setActive(true)
            let life = PluginLifecycle(hostSync: HostSync(), recorder: AudioDiagnostics())
            let t = try #require(life.installInstrumentObserver(u, queue: Unmanaged.passUnretained(q),
                                                                binding: HostBinding(), occupancy: q.occupancyEpoch))
            defer { life.removeObserver(t, from: u); e.stop() }
            try e.start()
            let buf = try #require(AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 512))
            #expect(try e.renderOffline(512, to: buf) == .success)          // Anlauf
            if withSysEx { #expect(q.offerSysEx(packet) != nil) }
            for k in 0..<AUEventQueue.pendingCapacity { q.pushFromMain(0x90, UInt8(k % 128), 100) }
            let t0 = DispatchTime.now().uptimeNanoseconds
            #expect(try e.renderOffline(512, to: buf) == .success)
            let ms = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
            let au = try #require(u.auAudioUnit as? MultiOutTestInstrument)
            #expect(au.noteBeforeSysEx.load(ordering: .relaxed) == 0, "Note-On vor SysEx in der Ereignisliste")
            return (ms, au.sysEx.load(ordering: .relaxed), au.noteOns.load(ordering: .relaxed))
        }
        let ref = try await block(withSysEx: false), sx = try await block(withSysEx: true)
        #expect(sx.sx == AUEventQueue.maxSysExMessages && sx.ons == AUEventQueue.pendingCapacity, "\(sx)")
        #expect(ref.ons == AUEventQueue.pendingCapacity)
        try? String(format: "Adapterblock mit Klangpaket (128 Nachr., 32 KB) + 512 Noten: %.3f ms; nur Noten: %.3f ms\n", sx.ms, ref.ms)
            .write(toFile: NSTemporaryDirectory() + "fof-sysex-load.txt", atomically: true, encoding: .utf8)
        if !_isDebugAssertConfiguration() { #expect(sx.ms < 1, "\(sx.ms) ms") }
    }

    /// Signal je Bus: Bus 1 trägt seine eigene Konstante bis an die Summe.
    @Test func eachBusCarriesItsOwnSignal() async throws {
        for b in 0..<MultiOutTestInstrument.busCount {
            let u = try await instrument()
            let e = try engine(u, busses: [b])
            try e.start()
            let buf = try #require(AVAudioPCMBuffer(pcmFormat: e.manualRenderingFormat, frameCapacity: 512))
            #expect(try e.renderOffline(512, to: buf) == .success)
            e.stop()
            let v = buf.floatChannelData![0][100]
            #expect(abs(v - Float(b + 1) / 10) < 0.001, "Bus \(b): \(v)")
        }
    }
}
