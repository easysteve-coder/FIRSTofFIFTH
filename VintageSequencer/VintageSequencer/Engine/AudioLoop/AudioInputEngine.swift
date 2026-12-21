import AVFoundation
import CoreAudio

// MARK: - AudioInputEngine (v1.15.0)
//
// Eigene AVAudioEngine nur für den Eingang: Eingang → Senke, die jeden Block an die
// Loop-Kerne reicht. Getrennt von der Ausgabe-Engine des Racks, weil AVAudioEngine auf macOS
// Ein- und Ausgang in einer Geräteeinheit koppelt (Erfahrung aus lOOper 0.4.7): ein Problem
// des Eingangs darf die Instrumente nicht stummschalten. Läuft nur, solange eine Spur scharf
// ist oder mithört — sonst ist das Mikrofon aus.
//
// Zeitbezug über Host-Zeitstempel (Taktanker), daher geräteübergreifend gültig. Gleiche
// Abtastrate von Ein- und Ausgang ist Voraussetzung für die Aufnahme (der Kern prüft das).

final class AudioInputEngine {

    private var engine: AVAudioEngine?
    private let cores: UnsafeMutablePointer<Unmanaged<AudioLoopCore>>
    private let coreCount: Int
    private static let maxInputChannels = 64
    private let channelPointers = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>
        .allocate(capacity: AudioInputEngine.maxInputChannels)

    /// Läuft die Engine tatsächlich (nicht nur „gestartet")?
    var isRunning: Bool { engine?.isRunning ?? false }
    /// Eingabe-Einheit der laufenden Engine (Gerät: `AudioDevices.current`), nil ohne Engine.
    var inputUnit: AudioUnit? { engine?.inputNode.audioUnit }
    /// Format des laufenden Eingangs.
    var format: AVAudioFormat? { engine.map { $0.inputNode.outputFormat(forBus: 0) } }
    /// Auftragsnummer (v1.15.1, Codex H10): jeder Start-/Stoppwunsch erhöht sie; verspätete
    /// Abschlüsse der Mikrofonfreigabe mit älterer Nummer werden verworfen.
    private var generation = 0
    private var configObserver: NSObjectProtocol?
    /// Main: Eingang wurde nach einer Geräte-/Formatänderung neu gestartet (oder ist
    /// ausgefallen) — Rack aktualisiert Latenz und Fehlerstatus.
    var onRestart: ((Bool) -> Void)?
    private(set) var lastError: String?
    /// Eingangsformat des laufenden Geräts (Kanalzahl für die Auswahl im Spurkopf).
    private(set) var channelCount = 0
    private(set) var sampleRate: Double = 0
    /// Latenz des Eingangsgeräts in Frames (Gerätelatenz + Sicherheitsabstand).
    private(set) var latencyFrames = 0
    /// Aufnahmeseiten der linearen Spuren (v1.20.176); vor dem Start gesetzt, lebt so lange wie das Rack.
    var linearHub: LinearInputHub?
    /// Freie erste Aufnahme des Looper-Pedals (v1.20.461); vor dem Start gesetzt, lebt so lange wie das Rack.
    var freeCapture: LooperFreeCapture?

    init(cores: UnsafeMutablePointer<Unmanaged<AudioLoopCore>>, count: Int) {
        self.cores = cores; self.coreCount = count
        channelPointers.initialize(repeating: nil, count: Self.maxInputChannels)
    }

    deinit {
        if let o = configObserver { NotificationCenter.default.removeObserver(o) }
        engine?.stop()
        channelPointers.deallocate()
    }

    /// Startet den Eingang (Main). Fragt bei Bedarf nach der Mikrofonfreigabe; `done` meldet,
    /// ob der Eingang läuft. `stillNeeded` wird nach einer verzögerten Freigabe erneut gefragt:
    /// ist der Bedarf inzwischen weg (oder kam ein neuer Auftrag), startet nichts.
    /// Darf der Eingang ein echtes Gerät öffnen? Im Testprozess nein (v1.18.39, Stephan: „ich
    /// bekomme feedbacks vom Mikrofon"): Tests, die eine Loop-Spur mithören lassen, öffneten das
    /// Mikrofon und gaben es über die Lautsprecher aus. Ein Test, der das Gerät wirklich braucht,
    /// setzt das ausdrücklich.
    static var hardwareAllowed = !AudioInputEngine.isTestProcess
    static let isTestProcess = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        || NSClassFromString("XCTestCase") != nil

    func start(stillNeeded: @escaping () -> Bool = { true }, done: @escaping (Bool) -> Void) {
        guard !isRunning else { done(true); return }
        guard Self.hardwareAllowed else { done(fail("testProcess")); return }
        if engine != nil { stop() }   // stehengebliebene Engine verwerfen
        generation &+= 1
        let gen = generation
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            done(startEngine())
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async { [weak self] in
                    guard let self, gen == self.generation, !self.isRunning, stillNeeded() else { return }
                    done(granted ? self.startEngine() : self.fail("denied"))
                }
            }
        default:
            done(fail("denied"))
        }
    }

    func stop() {
        generation &+= 1   // ausstehende Freigabe-Abschlüsse entwerten
        if let o = configObserver { NotificationCenter.default.removeObserver(o); configObserver = nil }
        guard let e = engine else { return }
        e.stop()
        engine = nil
    }

    private func fail(_ reason: String) -> Bool { lastError = reason; return false }

    /// Geräte-/Formatwechsel: die Engine hat angehalten. Neu aufbauen (neues Format, neue
    /// Latenz) und dem Rack melden (Codex H6).
    /// Nur für die Engine, die die Meldung geschickt hat (Codex 153): eine zweite, noch ausstehende Meldung derselben
    /// alten Engine oder eine nach Stop und Neustart darf die neue Engine nicht anhalten.
    private func handleConfigurationChange(from sender: AVAudioEngine) {
        guard let e = engine, e === sender else { return }
        stop()
        let ok = startEngine()
        onRestart?(ok)
    }

    private func startEngine() -> Bool {
        let e = AVAudioEngine()
        let input = e.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { return fail("noInput") }
        let cores = cores, count = coreCount, ptrs = channelPointers
        let hub = linearHub.map { Unmanaged.passUnretained($0) }
        let free = freeCapture.map { Unmanaged.passUnretained($0) }
        let maxCh = Self.maxInputChannels
        let sr = format.sampleRate
        let clock = DeviceClockBox()
        let nominal = AudioLoopCore.hostTicksPerSecond / sr
        // Eingangslatenz dieses Geräts für die lineare Aufnahme, ab dem ersten Block (Codex R9b-07).
        let latFrames = AudioDevices.current(of: input.audioUnit).map { AudioDevices.latencyFrames($0, input: true) }
            ?? Self.deviceLatency(scope: kAudioDevicePropertyScopeInput, selector: kAudioHardwarePropertyDefaultInputDevice)
        let latTicks = Int(Double(latFrames) * nominal)
        let sink = AVAudioSinkNode { timestamp, frameCount, abl -> OSStatus in
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: abl))
            // Nicht verschachtelt: ein Puffer je Kanal (Standardformat der Engine).
            let n = min(list.count, maxCh)
            for i in 0..<n { ptrs[i] = list[i].mData?.assumingMemoryBound(to: Float.self) }
            let ts = timestamp.pointee
            guard ts.mFlags.contains(.hostTimeValid) else {
                // Ohne Zeitstempel: die lineare Aufnahme erfährt es trotzdem (beendet einen Take, R9d-02).
                hub?._withUnsafeGuaranteedRef {
                    $0.consume(host: 0, frames: Int(frameCount), tpf: nominal, sampleRate: sr, inputLatencyTicks: 0,
                               discontinuity: true, channels: ptrs, channelCount: n)
                }
                return noErr
            }
            // Geglättete Gerätezeit statt zitternder Zeitstempel (v1.20.41, DeviceClock).
            let sm = clock.clock.smooth(sampleTime: ts.mSampleTime, sampleValid: ts.mFlags.contains(.sampleTimeValid),
                                        host: ts.mHostTime, frames: Int(frameCount), nominal: nominal,
                                        ticksPerSecond: AudioLoopCore.hostTicksPerSecond)
            let rate = sm.ticksPerFrame / nominal
            for i in 0..<count {
                cores[i]._withUnsafeGuaranteedRef {
                    $0.consumeInput(host: sm.host, frames: Int(frameCount), sampleRate: sr,
                                    rateScalar: rate, discontinuity: sm.discontinuity,
                                    channels: ptrs, channelCount: n)
                }
            }
            hub?._withUnsafeGuaranteedRef {
                $0.consume(host: sm.host, frames: Int(frameCount), tpf: sm.ticksPerFrame, sampleRate: sr,
                           inputLatencyTicks: latTicks, discontinuity: sm.discontinuity, channels: ptrs, channelCount: n)
            }
            free?._withUnsafeGuaranteedRef {
                $0.write(host: sm.host, frames: Int(frameCount), ticksPerFrame: sm.ticksPerFrame, sampleRate: sr,
                         discontinuity: sm.discontinuity, channels: ptrs, channelCount: n)
            }
            return noErr
        }
        e.attach(sink)
        e.connect(input, to: sink, format: format)
        if let dev = AudioDevices.current(of: input.audioUnit) {      // Puffergröße (v1.20.41)
            AudioDevices.applyIOBuffer(AudioDevices.preferredIOBuffer, to: dev)
        }
        do {
            e.prepare()
            try e.start()
        } catch {
            return fail(error.localizedDescription)
        }
        engine = e
        channelCount = Int(format.channelCount)
        sampleRate = sr
        // Latenz des Geräts, an dem die Engine tatsächlich hängt (v1.18.7), nicht des Standards.
        latencyFrames = AudioDevices.current(of: input.audioUnit).map { AudioDevices.latencyFrames($0, input: true) }
            ?? Self.deviceLatency(scope: kAudioDevicePropertyScopeInput,
                                  selector: kAudioHardwarePropertyDefaultInputDevice)
        lastError = nil
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: e, queue: nil) { [weak self, weak e] _ in
            DispatchQueue.main.async {                                       // nie warten lassen (v1.18.20)
                guard let e else { return }
                self?.handleConfigurationChange(from: e)
            }
        }
        return true
    }

    /// Gerätelatenz + Sicherheitsabstand des Standardgeräts (Frames).
    static func deviceLatency(scope: AudioObjectPropertyScope, selector: AudioObjectPropertySelector) -> Int {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device) == noErr
        else { return 0 }
        func read(_ sel: AudioObjectPropertySelector) -> Int {
            var v = UInt32(0); var s = UInt32(MemoryLayout<UInt32>.size)
            var a = AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
            return AudioObjectGetPropertyData(device, &a, 0, nil, &s, &v) == noErr ? Int(v) : 0
        }
        return read(kAudioDevicePropertyLatency) + read(kAudioDevicePropertySafetyOffset)
    }
}
