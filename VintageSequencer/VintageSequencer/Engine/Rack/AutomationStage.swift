import AVFoundation
import AudioToolbox
import Atomics

// MARK: - Automationsstufe (v1.20.240, Vertrag nach Codex 18 in v1.20.241)
//
// Kanallautstärke aus einer Hüllkurve, samplegenau und ohne Knackser. Der Tick kennt die Lage im Stück und legt je
// Puls Stützpunkte in einen Ring je Kanal-Slot; die Stufe im Kanal (zwischen Pre-Abgriff und Kanalmixer) liest sie im
// Render. Jeder Stützpunkt trägt:
// - Transportsitzung und Kanalbelegung (Epoche): Punkte einer anderen Belegung wirken nie; eine neue Sitzung ist ein
//   neuer Lauf (kein Leeren beim Stopp, ein schneller Neustart verliert keinen Startpunkt; R18-03).
// - Schnitt: Einstieg, Sprung, Cycle, Song-Loop, Kurvenwechsel. Zu einem Schnittpunkt wird nicht vorab interpoliert;
//   der alte Verlauf gilt bis zu seiner Zeit, ab dort überblendet die Stufe (R18-02).
// - Rückgabe: Song aus und natürliches Songende kommen als Eintrag zur Ausgabezeit des Ticks; der Stopp über Main mit
//   Hostzeit und Sitzung der gewonnenen Stoppkante (R18-01). Danach gilt der Fader.
// Änderungen je Sample sind auf 1/(5 ms · Rate) begrenzt (Entknacken; Stephan 08.12.2026). Die Arbeit je Block ist
// begrenzt (höchstens Ringgröße Einträge, R18-09).

/// Stützpunkte eines Kanal-Slots: ein Produzent (Tick-Zutritt), ein Konsument (Render der Stufe).
final class AutomationRing {
    static let capacity = 1024
    struct Flags: OptionSet { let rawValue: UInt8; static let cut = Flags(rawValue: 1); static let release = Flags(rawValue: 2) }

    private let hosts: UnsafeMutablePointer<UInt64>
    private let values: UnsafeMutablePointer<Float>
    private let flags: UnsafeMutablePointer<UInt8>
    private let sessions: UnsafeMutablePointer<UInt32>
    private let epochs: UnsafeMutablePointer<UInt32>
    private let head = ManagedAtomic<Int>(0)        // schreibt der Tick
    private let tail = ManagedAtomic<Int>(0)        // liest der Render

    /// Faktor des Faders (Float-Bits), Main.
    let hand = ManagedAtomic<UInt32>(Float(1).bitPattern)
    /// Hüllkurve eingeschaltet (Main). Aus: Fader, ohne Umbau des Graphen (R18-05).
    let enabled = ManagedAtomic<Bool>(true)
    /// Regler angefasst (Main): die Stufe folgt `touchValue` statt der Kurve.
    let touching = ManagedAtomic<Bool>(false)
    let touchValue = ManagedAtomic<UInt32>(Float(1).bitPattern)
    /// Belegung (Epoche der Notenqueue des Slots), Main beim Einbau der Stufe. Andere Epochen werden verworfen.
    let epoch = ManagedAtomic<UInt32>(0)
    /// Main beim Einbau: der Render setzt seinen Zustand zurück und verwirft alles Vorhandene.
    let reset = ManagedAtomic<UInt32>(0)
    /// Stoppkante (Main): ab `releaseAt` gilt für Sitzung `releaseSession` der Fader.
    let releaseAt = ManagedAtomic<UInt64>(0)
    let releaseSession = ManagedAtomic<UInt32>(0)
    /// Vorlauf hinter der Stufe (Hostticks; trockene Busstufe), Main. Der Tick zieht ihn vom Zeitpunkt ab.
    let advanceHost = ManagedAtomic<UInt64>(0)
    /// Sitzung des zuletzt geschriebenen Stützpunkts (Tick); Main nimmt sie für einen Stopp ohne Sitzungsangabe.
    let lastSession = ManagedAtomic<UInt32>(0)
    /// Verworfene Stützpunkte (Ring voll oder zu dichte Kurve), Diagnose.
    let dropped = ManagedAtomic<Int>(0)

    init() {
        hosts = .allocate(capacity: Self.capacity); hosts.initialize(repeating: 0, count: Self.capacity)
        values = .allocate(capacity: Self.capacity); values.initialize(repeating: 0, count: Self.capacity)
        flags = .allocate(capacity: Self.capacity); flags.initialize(repeating: 0, count: Self.capacity)
        sessions = .allocate(capacity: Self.capacity); sessions.initialize(repeating: 0, count: Self.capacity)
        epochs = .allocate(capacity: Self.capacity); epochs.initialize(repeating: 0, count: Self.capacity)
    }
    deinit { hosts.deallocate(); values.deallocate(); flags.deallocate(); sessions.deallocate(); epochs.deallocate() }

    /// Tick: Stützpunkt zur Hostzeit, an der er am Kanalausgang hörbar sein soll.
    @discardableResult
    func push(host: UInt64, value: Float, flags f: Flags = [], session: UInt32, epoch e: UInt32) -> Bool {
        let h = head.load(ordering: .relaxed), t = tail.load(ordering: .acquiring)
        guard h &- t < Self.capacity else { dropped.wrappingIncrement(ordering: .relaxed); return false }
        let a = advanceHost.load(ordering: .relaxed)
        let i = h & (Self.capacity - 1)
        hosts[i] = host > a ? host - a : 0
        values[i] = value; flags[i] = f.rawValue; sessions[i] = session; epochs[i] = e
        head.store(h &+ 1, ordering: .releasing)
        lastSession.store(session, ordering: .relaxed)
        return true
    }

    struct Entry { let host: UInt64; let value: Float; let flags: Flags; let session: UInt32; let epoch: UInt32 }
    /// Render: nächster Eintrag, ohne ihn zu entnehmen.
    @inline(__always) func peek() -> Entry? {
        let t = tail.load(ordering: .relaxed), h = head.load(ordering: .acquiring)
        guard t != h else { return nil }
        let i = t & (Self.capacity - 1)
        return Entry(host: hosts[i], value: values[i], flags: Flags(rawValue: flags[i]), session: sessions[i], epoch: epochs[i])
    }
    @inline(__always) func pop() { tail.wrappingIncrement(ordering: .releasing) }
    @inline(__always) func drain() { tail.store(head.load(ordering: .acquiring), ordering: .releasing) }

    var pending: Int { head.load(ordering: .relaxed) &- tail.load(ordering: .relaxed) }
}

/// Die Stufe im Kanal: app-eigene AU im eigenen Prozess (Muster `BranchDelayUnit`).
final class AutomationStageUnit: AUAudioUnit {

    static let componentDescription = AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: 0x66617574,        // 'faut'
        componentManufacturer: 0x466F4673,   // 'FoFs'
        componentFlags: AudioComponentFlags.sandboxSafe.rawValue, componentFlagsMask: 0)

    private static let registered: Void = {
        AUAudioUnit.registerSubclass(AutomationStageUnit.self, as: AutomationStageUnit.componentDescription,
                                     name: "FIRSTofFIFTH: Automation", version: 1)
    }()
    static func register() { _ = registered }

    static let maxFrames = 8192
    /// Längste Überblendung über den ganzen Bereich (Gain 0 → 1, Panorama −1 → 1): 5 ms.
    static let slewSeconds = 0.005

    /// Ringe des Kanal-Slots (Lautstärke, Panorama; v1.20.243); vom Rack gesetzt, bevor die Stufe in den Graphen kommt.
    var ring: AutomationRing? { didSet { boxRings[0] = ring.map { Unmanaged.passUnretained($0) } } }
    var panRing: AutomationRing? { didSet { boxRings[1] = panRing.map { Unmanaged.passUnretained($0) } } }
    /// Zuletzt angewandter Faktor und Panoramawert (Anzeige, Tests).
    let current = ManagedAtomic<UInt32>(Float(1).bitPattern)
    let currentPan = ManagedAtomic<UInt32>(Float(0).bitPattern)

    private var inputArray: AUAudioUnitBusArray!
    private var outputArray: AUAudioUnitBusArray!
    private let scratchL: UnsafeMutablePointer<Float>
    private let scratchR: UnsafeMutablePointer<Float>
    /// Je Spur ein Verlauf (0 Gain, 1 Panorama).
    private let values: UnsafeMutablePointer<Float>
    /// Renderzustand je Spur (gehört dem Render; Main nur in `allocateRenderResources`, Engine steht).
    struct LaneState {
        var cur = 1.0, lastValue = 1.0, active = false, lastHost: UInt64 = 0
        var session: UInt32 = 0
        var resetSeen: UInt32 = 0
    }
    private let st: UnsafeMutablePointer<LaneState>
    private let rate: UnsafeMutablePointer<Double>
    private let boxRings: UnsafeMutablePointer<Unmanaged<AutomationRing>?>

    override init(componentDescription: AudioComponentDescription,
                  options: AudioComponentInstantiationOptions = []) throws {
        scratchL = .allocate(capacity: Self.maxFrames); scratchL.initialize(repeating: 0, count: Self.maxFrames)
        scratchR = .allocate(capacity: Self.maxFrames); scratchR.initialize(repeating: 0, count: Self.maxFrames)
        values = .allocate(capacity: 2 * Self.maxFrames); values.initialize(repeating: 0, count: 2 * Self.maxFrames)
        st = .allocate(capacity: 2); st.initialize(repeating: LaneState(), count: 2)
        rate = .allocate(capacity: 1); rate.initialize(to: 48_000)
        boxRings = .allocate(capacity: 2); boxRings.initialize(repeating: nil, count: 2)
        try super.init(componentDescription: componentDescription, options: options)
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        inputArray = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [try AUAudioUnitBus(format: format)])
        outputArray = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [try AUAudioUnitBus(format: format)])
        maximumFramesToRender = AUAudioFrameCount(Self.maxFrames)
    }

    deinit {
        scratchL.deallocate(); scratchR.deallocate(); values.deallocate()
        st.deinitialize(count: 2); st.deallocate(); rate.deallocate(); boxRings.deallocate()
    }

    override var inputBusses: AUAudioUnitBusArray { inputArray }
    override var outputBusses: AUAudioUnitBusArray { outputArray }
    override var canProcessInPlace: Bool { true }
    override var latency: TimeInterval { 0 }

    /// Rate als Skalar je Renderbasis (R18-09). Eine Neuallokation derselben Instanz (Gerätewechsel) behält den
    /// laufenden Zustand und die künftigen Punkte (R19-11, R20-09); nur der erste Render einer neuen Instanz verwirft
    /// den Ring und beginnt beim Handwert.
    private var everAllocated = false
    override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        let r = outputArray[0].format.sampleRate
        rate.pointee = r > 0 ? r : 48_000
        guard !everAllocated else { return }
        everAllocated = true
        for k in 0..<2 {
            var s = LaneState()
            if let ring = boxRings[k]?.takeUnretainedValue() {
                s.cur = Double(Float(bitPattern: ring.hand.load(ordering: .relaxed)))
                s.resetSeen = ring.reset.load(ordering: .acquiring)
            } else { s.cur = k == 0 ? 1 : 0 }
            st[k] = s
        }
    }

    private static let hostTicksPerSecond: Double = {
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
        return 1_000_000_000.0 * Double(tb.denom) / Double(tb.numer)
    }()

    /// Eine Spur über den Block: Stützpunkte nehmen, linear zum nächsten (nie zu einem Schnitt, R18-02), Rückgabe an
    /// der Kante, Übersteuerung nur im laufenden Durchgang (R19-02), Änderung je Sample begrenzt. Arbeit ≤ Ringgröße.
    @inline(__always)
    static func follow(_ r: AutomationRing, _ s: inout LaneState, into out: UnsafeMutablePointer<Float>, frames n: Int,
                       base: UInt64, tpf: Double, hostValid: Bool, step: Double) {
        let rs = r.reset.load(ordering: .acquiring)
        if rs != s.resetSeen { r.drain(); s.resetSeen = rs; s.active = false; s.lastHost = 0 }
        let hand = Double(Float(bitPattern: r.hand.load(ordering: .relaxed)))
        let enabled = r.enabled.load(ordering: .relaxed)
        // Paar: Main schreibt erst den Wert, dann (releasing) die Gültigkeit; hier umgekehrt gelesen (R20-05).
        let touching = r.touching.load(ordering: .acquiring)
        let touchValue = Double(Float(bitPattern: r.touchValue.load(ordering: .relaxed)))
        let epoch = r.epoch.load(ordering: .acquiring)
        let relAt = r.releaseAt.load(ordering: .acquiring)
        let relSession = r.releaseSession.load(ordering: .relaxed)
        @inline(__always) func released(_ session: UInt32, _ host: UInt64) -> Bool {
            relAt != 0 && host >= relAt && relSession == session
        }
        var budget = AutomationRing.capacity
        for k in 0..<n {
            let t = base &+ UInt64(Double(k) * tpf)
            if hostValid {
                // Fremde Belegung sofort aussondern, nicht erst bei Fälligkeit (R22-09).
                while budget > 0, let p = r.peek(), p.host <= t || p.epoch != epoch {
                    r.pop(); budget -= 1
                    guard p.epoch == epoch else { continue }                  // andere Belegung
                    if p.flags.contains(.release) {
                        if p.session == s.session { s.active = false }
                        continue
                    }
                    guard !released(p.session, p.host) else { continue }       // nach der Stoppkante
                    s.session = p.session
                    s.lastValue = Double(p.value); s.lastHost = p.host; s.active = true
                }
                if s.active, released(s.session, t) { s.active = false }
            }
            // Aus: der Lauf endet hier; erst ein neuer Stützpunkt nach dem Einschalten macht die Kurve wieder hörbar
            // (kein alter Wert nach Aus → Song aus → Read, R21-05).
            if !enabled { s.active = false; if k == 0 { r.drain() } }      // auch geplante alte Punkte (R22-06)
            var target = hand
            if enabled, s.active {
                target = s.lastValue
                if hostValid, let next = r.peek(), next.epoch == epoch, next.session == s.session,
                   next.flags.isEmpty, !released(next.session, next.host),
                   s.lastHost > 0, next.host > s.lastHost, t > s.lastHost {
                    let f = Double(t &- s.lastHost) / Double(next.host &- s.lastHost)
                    target = s.lastValue + (Double(next.value) - s.lastValue) * min(1, f)
                }
            }
            if enabled, touching, s.active { target = touchValue }
            let d = target - s.cur
            s.cur += d > step ? step : (d < -step ? -step : d)
            out[k] = Float(s.cur)
        }
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        let scratchL = scratchL, scratchR = scratchR, values = values, st = st, rate = rate, boxRings = boxRings
        let current = current, currentPan = currentPan, maxFrames = Self.maxFrames
        let tps = Self.hostTicksPerSecond, slewSeconds = Self.slewSeconds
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
            let ts = timestamp.pointee
            let hostValid = ts.mFlags.contains(.hostTimeValid)
            let r = rate.pointee
            let tpf = tps / r
            let gains = values, pans = values + maxFrames
            var hasPan = false
            if let g = boxRings[0] {
                g._withUnsafeGuaranteedRef {
                    AutomationStageUnit.follow($0, &st[0], into: gains, frames: n, base: ts.mHostTime, tpf: tpf, hostValid: hostValid,
                           step: 1 / (slewSeconds * r))
                }
                current.store(Float(st[0].cur).bitPattern, ordering: .relaxed)
            } else {
                for k in 0..<n { gains[k] = 1 }
            }
            if let p = boxRings[1] {
                p._withUnsafeGuaranteedRef {
                    AutomationStageUnit.follow($0, &st[1], into: pans, frames: n, base: ts.mHostTime, tpf: tpf, hostValid: hostValid,
                           step: 2 / (slewSeconds * r))
                }
                currentPan.store(Float(st[1].cur).bitPattern, ordering: .relaxed)
                hasPan = true
            }
            // Panorama als Balance (wie Logic bei Stereo): die Gegenseite wird linear abgesenkt.
            if abl.count > 0, let l = abl[0].mData?.assumingMemoryBound(to: Float.self) {
                if hasPan { for k in 0..<n { l[k] *= gains[k] * min(1, 1 - pans[k]) } }
                else { for k in 0..<n { l[k] *= gains[k] } }
            }
            if abl.count > 1, let rr = abl[1].mData?.assumingMemoryBound(to: Float.self) {
                if hasPan { for k in 0..<n { rr[k] *= gains[k] * min(1, 1 + pans[k]) } }
                else { for k in 0..<n { rr[k] *= gains[k] } }
            }
            return noErr
        }
    }
}
