import AVFoundation
import AudioToolbox
import Atomics

// MARK: - Zweigausgleich (v1.19.0, Multi-Out Schritt 4)
//
// Ein Instrument mit Aux-Ausgängen speist mehrere Zweige mit eigener Effektlatenz. Damit alle
// Ausgänge gleichzeitig ankommen, verzögert je Zweig eine `BranchDelayUnit` um den Unterschied
// zur langsamsten Kette. Die Rechnung (`BranchPlan`) ist rein und testbar; das Rack setzt einen
// neuen Plan nur bei stehendem Transport ein (Codex M6-03), während der Wiedergabe bleibt er
// ausstehend.

/// Ausgleichsplan eines Instruments und seiner Aux-Zweige.
struct BranchPlan: Equatable {
    enum Status: Equatable {
        /// Alle Zweige ausgerichtet.
        case aligned
        /// Unterschied größer als die Verzögerungskapazität: kein Zweigausgleich (alle 0),
        /// die Zweige kommen um bis zu `seconds` versetzt an.
        case tooLarge(seconds: Double)
        /// Rate oder eine Latenzangabe nicht verwendbar (nicht endlich, negativ, über
        /// `maxLatency`): kein Zweigausgleich (Codex M7-04, M8-03).
        case invalid
    }
    /// Verzögerung je Zweig in Frames: Schlüssel Elternkanal (Hauptzweig) bzw. Aux-Kanal.
    var delays: [UUID: Int]
    /// Vorlauf der Notenqueue des Instruments (Sekunden, gekappt auf `maxAdvance`).
    var advance: Double
    /// Gesamtlatenz bis zum Ausgang (Sekunden, ungekappt; Anzeige und Clock-Vorlauf).
    var total: Double
    var status: Status
    /// Rate, für die die Frames gelten: ein Ratenwechsel ergibt einen neuen Plan.
    var rate: Double

    /// Größte Verzögerung eines Zweigs (Sekunden).
    static let maxDelay: Double = 0.25

    /// Größte gültige Latenzangabe (Sekunden). Darüber ist der Plan `.invalid` (Codex M8-03);
    /// darunter bleibt die Rechnung in Frames bei jeder zugelassenen Rate darstellbar.
    static let maxLatency: Double = 3600

    /// Gültige Latenzangabe für den Zweigplan.
    static func valid(_ x: Double) -> Bool { x.isFinite && x >= 0 && x <= maxLatency }

    /// Latenzangaben bereinigen: negativ oder nicht endlich zählt als 0, zu groß als `maxLatency`.
    static func clean(_ x: Double) -> Double { x.isFinite && x > 0 ? min(x, maxLatency) : 0 }

    /// - Parameters:
    ///   - instrument: deklarierte Latenz des Instruments (gilt für alle Zweige einmal)
    ///   - main: Latenz der Hauptkette hinter dem Instrument
    ///   - aux: Latenz je verbundenem Aux-Zweig
    ///   - rate: Geräterate (alle Verzögerungsstufen laufen darin)
    ///   - capacityFrames: Kapazität der Verzögerungsstufe in Frames
    static func compute(parent: UUID, instrument: Double, main: Double, aux: [UUID: Double],
                        rate: Double, capacityFrames: Int, maxAdvance: Double) -> BranchPlan {
        let i = clean(instrument)
        guard rate.isFinite, rate >= 1_000, rate <= 1_536_000,
              valid(instrument), valid(main), aux.values.allSatisfy(valid) else {
            var delays: [UUID: Int] = [parent: 0]
            for id in aux.keys { delays[id] = 0 }
            let total = clean(i + clean(main))
            return BranchPlan(delays: delays, advance: min(maxAdvance, total), total: total, status: .invalid, rate: rate)
        }
        // Erst jede Zweiglatenz auf Frames quantisieren, dann Differenzen: die quantisierte
        // Gesamtlatenz ist für alle Zweige gleich (innerhalb eines Samples zur realen).
        func frames(_ s: Double) -> Int { Int((clean(s) * rate).rounded()) }
        var lat: [UUID: Int] = [parent: frames(main)]
        for (id, l) in aux { lat[id] = frames(l) }
        let hi = lat.values.max() ?? 0, lo = lat.values.min() ?? 0
        let limit = min(capacityFrames, Int((maxDelay * rate).rounded(.down)))
        guard hi - lo <= limit else {
            let total = i + clean(main)
            return BranchPlan(delays: lat.mapValues { _ in 0 }, advance: min(maxAdvance, total), total: total,
                              status: .tooLarge(seconds: Double(hi - lo) / rate), rate: rate)
        }
        let total = i + Double(hi) / rate
        return BranchPlan(delays: lat.mapValues { hi - $0 }, advance: min(maxAdvance, total), total: total,
                          status: .aligned, rate: rate)
    }
}

/// Verzögerungsstufe eines Zweigs: app-eigene AU im eigenen Prozess (Muster `GateAudioUnit`).
/// Ring fester Größe, im Initialisierer angelegt — nie im Renderpfad, nie neu angelegt. Main
/// schreibt nur die Ziel-Verzögerung (Atomic); der Renderblock übernimmt sie am Blockanfang
/// (Sprung, Knackser zulässig — Entscheidung Stephan). Meldet `latency = 0`: der Ausgleich zählt
/// nicht in die Routenlatenz (interne Konvention, keine Rückkopplung).
final class BranchDelayUnit: AUAudioUnit {

    static let componentDescription = AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: 0x66646C79,        // 'fdly'
        componentManufacturer: 0x466F4673,   // 'FoFs'
        componentFlags: AudioComponentFlags.sandboxSafe.rawValue, componentFlagsMask: 0)

    private static let registered: Void = {
        AUAudioUnit.registerSubclass(BranchDelayUnit.self, as: BranchDelayUnit.componentDescription,
                                     name: "FIRSTofFIFTH: Branch Delay", version: 1)
    }()
    static func register() { _ = registered }

    /// Ringgröße in Frames (Zweierpotenz, Maske). Deckt 250 ms bis 192 kHz (48 000 Frames).
    static let ringFrames = 65_536
    /// Größte einstellbare Verzögerung (ein Frame Abstand zum Schreibzeiger).
    static let capacityFrames = ringFrames - 1
    static let maxFrames = 8192

    /// Ziel-Verzögerung in Frames (Main schreibt, Render liest am Blockanfang).
    let delayFrames = ManagedAtomic<Int>(0)
    /// Vom Renderblock zuletzt übernommene Verzögerung (Tests, Diagnose).
    let appliedFrames = ManagedAtomic<Int>(0)

    private var inputArray: AUAudioUnitBusArray!
    private var outputArray: AUAudioUnitBusArray!
    private let ringL: UnsafeMutablePointer<Float>
    private let ringR: UnsafeMutablePointer<Float>
    private let scratchL: UnsafeMutablePointer<Float>
    private let scratchR: UnsafeMutablePointer<Float>
    /// Schreibposition; gehört dem Renderblock (Main nur in `allocateRenderResources`, Engine steht).
    private let write: UnsafeMutablePointer<Int>

    override init(componentDescription: AudioComponentDescription,
                  options: AudioComponentInstantiationOptions = []) throws {
        ringL = .allocate(capacity: Self.ringFrames); ringL.initialize(repeating: 0, count: Self.ringFrames)
        ringR = .allocate(capacity: Self.ringFrames); ringR.initialize(repeating: 0, count: Self.ringFrames)
        scratchL = .allocate(capacity: Self.maxFrames); scratchL.initialize(repeating: 0, count: Self.maxFrames)
        scratchR = .allocate(capacity: Self.maxFrames); scratchR.initialize(repeating: 0, count: Self.maxFrames)
        write = .allocate(capacity: 1); write.initialize(to: 0)
        try super.init(componentDescription: componentDescription, options: options)
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        inputArray = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [try AUAudioUnitBus(format: format)])
        outputArray = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [try AUAudioUnitBus(format: format)])
        maximumFramesToRender = AUAudioFrameCount(Self.maxFrames)
    }

    deinit {
        ringL.deallocate(); ringR.deallocate(); scratchL.deallocate(); scratchR.deallocate()
        write.deallocate()
    }

    override var inputBusses: AUAudioUnitBusArray { inputArray }
    override var outputBusses: AUAudioUnitBusArray { outputArray }
    override var canProcessInPlace: Bool { true }
    /// Ausdrücklich 0: der Ausgleich zählt nie in die Routenlatenz (keine Rückkopplung).
    override var latency: TimeInterval { 0 }

    override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        // Neue Renderbasis (Format/Rate): alter Inhalt gehört nicht mehr dazu.
        ringL.update(repeating: 0, count: Self.ringFrames)
        ringR.update(repeating: 0, count: Self.ringFrames)
        write.pointee = 0
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        let ringL = ringL, ringR = ringR, scratchL = scratchL, scratchR = scratchR, write = write
        let target = delayFrames, applied = appliedFrames
        let mask = Self.ringFrames - 1, cap = Self.capacityFrames, maxFrames = Self.maxFrames
        return { _, timestamp, frameCount, _, outputData, _, pullInputBlock in
            guard let pull = pullInputBlock else { return kAudioUnitErr_NoConnection }
            let n = Int(frameCount)
            guard n <= maxFrames else { return kAudioUnitErr_TooManyFramesToProcess }
            let abl = UnsafeMutableAudioBufferListPointer(outputData)
            if abl.count > 0, abl[0].mData == nil { abl[0].mData = UnsafeMutableRawPointer(scratchL) }
            if abl.count > 1, abl[1].mData == nil { abl[1].mData = UnsafeMutableRawPointer(scratchR) }
            var pullFlags = AudioUnitRenderActionFlags()
            let err = pull(&pullFlags, timestamp, frameCount, 0, outputData)
            guard err == noErr else { return err }
            let d = max(0, min(cap, target.load(ordering: .relaxed)))
            applied.store(d, ordering: .relaxed)
            var w = write.pointee
            // Ring läuft auch bei d = 0 weiter: ein späterer Wechsel hat sofort Vorgeschichte.
            for (c, buf) in abl.prefix(2).enumerated() {
                guard let p = buf.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let ring = c == 0 ? ringL : ringR
                var wi = write.pointee
                for k in 0..<n {
                    ring[wi & mask] = p[k]
                    p[k] = ring[(wi - d) & mask]
                    wi &+= 1
                }
                w = wi
            }
            write.pointee = w & mask
            return noErr
        }
    }
}
