import Foundation
import Atomics
import CoreAudio

// MARK: - PCMChannel (v1.15.1)

/// Ein Kanal Loop-Material. Samples liegen als atomare 32-Bit-Werte und werden ausschließlich
/// relaxed gelesen/geschrieben (auf arm64/x86-64 gewöhnliche Lade-/Speicherbefehle). Damit ist
/// der gleichzeitige Zugriff von Aufnahme (Eingangs-Render), Wiedergabe (Ausgangs-Render) und
/// Anzeige/Speichern (Main) kein Datenrennen im Sinne des Speichermodells (Codex-Befund H2).
/// Konsistenz über mehrere Samples ist damit nicht zugesagt — die regeln Besitz und Austausch
/// des ganzen Speichers (`AudioLoopCore.bind`).
struct PCMChannel {
    let base: UnsafeMutablePointer<UInt32.AtomicRepresentation>
    let count: Int

    static func allocate(_ count: Int) -> PCMChannel {
        // Null-Seiten vom System statt Element für Element (v1.20.479): 120 s Reserve sind sofort da, ein spontaner
        // Tritt kurz vor dem Schlag verliert den ersten Schlag nicht an das Vorbelegen. Null-Bits = Wert 0.
        guard let raw = calloc(max(1, count), MemoryLayout<UInt32.AtomicRepresentation>.stride) else {
            fatalError("PCMChannel: kein Speicher für \(count) Frames")
        }
        let p = raw.bindMemory(to: UInt32.AtomicRepresentation.self, capacity: max(1, count))
        return PCMChannel(base: p, count: count)
    }
    func deallocate() { free(UnsafeMutableRawPointer(base)) }

    subscript(i: Int) -> Float {
        @inline(__always) get {
            Float(bitPattern: UnsafeAtomic<UInt32>(at: base + i).load(ordering: .relaxed))
        }
        @inline(__always) nonmutating set {
            UnsafeAtomic<UInt32>(at: base + i).store(newValue.bitPattern, ordering: .relaxed)
        }
    }

    func read(into dst: UnsafeMutablePointer<Float>, from start: Int, count n: Int) {
        for i in 0..<n { dst[i] = self[start + i] }
    }
    func write(from src: UnsafePointer<Float>, at start: Int, count n: Int) {
        for i in 0..<n { self[start + i] = src[i] }
    }
    func copy(from other: PCMChannel, range: Range<Int>) {
        for i in range { self[i] = other[i] }
    }
}

// MARK: - AudioLoopStorage

/// Aufgenommenes Material eines Audio-Loop-Kanals: Stereo-Float, fest `bars` Takte bei der
/// Abtastrate und dem Tempo der Aufnahme, dazu eine gleich große Undo-Kopie.
///
/// Undo (v1.15.1, Codex H11): Vor dem ersten Schreiben eines Abschnitts (`chunkFrames`) in
/// einem Durchlauf kopiert die Aufnahme genau diesen Abschnitt in die Undo-Kopie und markiert
/// ihn mit der Durchlaufnummer. Arbeit je Block ist damit durch die Blocklänge begrenzt, auch
/// wenn die Position nach einem Aussetzer springt; übersprungene Abschnitte bleiben unmarkiert
/// und werden beim Undo nicht getauscht.
///
/// Lebensdauer: Main hält die starke Referenz (Rack). Audio-Threads greifen nur über den
/// geschützten Rohzeiger des `AudioLoopCore` zu; abgelöste Speicher gibt Main erst frei, wenn
/// kein Hazard mehr auf sie zeigt.
final class AudioLoopStorage {
    static let chunkFrames = 1024
    static let barRange = 1...16
    static let sampleRateRange: ClosedRange<Double> = 1_000...384_000
    static let bpmRange: ClosedRange<Double> = 1...1_000

    let bars:        Int
    // Nur der Eingang schließt einen ersten Schlag-Take. Die Reservierung bleibt
    // konstant. Erst das Release des Metrikworts gibt den Präfix zum Lesen frei.
    let captureUnit: Int
    let planned: LoopMeter?
    private let capacity: Int
    private let meterWord: UnsafeAtomic<Int>
    private let used: UnsafeAtomic<Int>
    let audibleFrom: UnsafeAtomic<UInt64>
    var meter: LoopMeter? {
        let v = meterWord.load(ordering: .acquiring)
        guard v != 0 else { return nil }
        return LoopMeter(beats: v & 4095, unit: (v >> 12) & 31,
                         repeats: (v >> 17) & 31, origin: v >> 22)
    }
    func publishMeter(_ m: LoopMeter, count: Int, audible: UInt64) {
        used.store(min(capacity, max(1, count)), ordering: .relaxed)
        audibleFrom.store(audible, ordering: .relaxed)
        meterWord.store(m.beats | (m.unit << 12) | (m.repeats << 17) | (m.origin << 22), ordering: .releasing)
    }
    var pending: Bool { captureUnit != 0 && meterWord.load(ordering: .acquiring) == 0 }
    var barFrames: Int { frames / bars }
    let sampleRate:  Double
    let recordedBPM: Double
    /// Sechzehntel je Takt des Materials (v1.20.35, LR-06): 16 in 4/4, 12 in 6/8. Die
    /// Vorberechnung übernimmt den Wert der Quelle (ihre Taktlänge ist gedehnt).
    private let originalUnits: Int
    var sixteenthsPerBar: Int { if let m = meter { return m.pulses / 6 }; return originalUnits }
    var sixteenthFrames: Double { Double(barFrames) / Double(sixteenthsPerBar) }
    var frames: Int { captureUnit == 0 || pending ? capacity : used.load(ordering: .relaxed) }
    let chunks:      Int
    let left, right, undoLeft, undoRight: PCMChannel
    /// Durchlaufnummer, in der der Abschnitt zuletzt in die Undo-Kopie gesichert wurde.
    private let chunkPassRaw: UnsafeMutablePointer<UInt32.AtomicRepresentation>
    /// Vorberechnung (v1.18.15): Rohzeiger und Materialstand der Quelle, aus der dieser
    /// gedehnte Speicher entstand (0/−1 = Originalmaterial). Main setzt beides vor dem Veröffentlichen.
    var prerenderSource: UInt = 0
    var prerenderVersion = -1
    /// Belegungsepoche des Kerns, an den dieser Speicher zuletzt gebunden wurde (v1.15.2,
    /// Codex R3). Die Aufnahme schreibt nur, wenn sie zu derselben Belegung gehört.
    let boundOccupancy: UnsafeAtomic<UInt32>

    /// Lebende Loop-Speicher aller Racks in Bytes (Main legt an und gibt frei). Grundlage des
    /// Projektbudgets — zählt auch abgelöste, im Undo gehaltene und Zwischenkopien (Codex R5).
    private static let liveBytesA = ManagedAtomic<Int>(0)
    static var liveBytes: Int { liveBytesA.load(ordering: .relaxed) }
    /// Passt ein weiterer Speicher mit `frames` Frames noch ins Budget?
    static func fits(frames: Int, freeing: Int = 0) -> Bool {
        liveBytes - freeing + bytes(frames: frames) <= AudioLoopSettings.maxProjectBytes
    }

    /// Reserviert `bytes` atomar im Projektbudget (Arbeitsspeicher, der kein Loop-Speicher ist,
    /// v1.18.16, Codex R15-02). false, wenn es nicht passt; sonst später `release`.
    static func reserve(bytes: Int) -> Bool {
        var cur = liveBytesA.load(ordering: .relaxed)
        while true {
            guard cur + bytes <= AudioLoopSettings.maxProjectBytes else { return false }
            let (ok, now) = liveBytesA.compareExchange(expected: cur, desired: cur + bytes, ordering: .relaxed)
            if ok { return true }
            cur = now
        }
    }
    static func release(bytes: Int) { liveBytesA.wrappingDecrement(by: bytes, ordering: .relaxed) }

    /// Bytes eines Speichers mit `frames` Frames (vier Kanäle + Abschnittsmarken).
    static func bytes(frames: Int) -> Int { frames * 16 + (frames / chunkFrames + 1) * 4 }

    /// Frames eines Takts bei `bpm` (4/4); 0 bei ungültigen Werten.
    /// Frames eines Takts aus `quarters` Vierteln (Taktart, v1.18.12; 4/4 = 4).
    static func barFrames(bpm: Double, sampleRate: Double, quarters: Double = 4) -> Int {
        guard bpm.isFinite, sampleRate.isFinite, bpmRange.contains(bpm),
              sampleRateRange.contains(sampleRate), quarters.isFinite, quarters > 0 else { return 0 }
        return Int((quarters * 60 / bpm * sampleRate).rounded())
    }

    /// nil, wenn Werte ungültig sind oder die Länge die Obergrenze überschreitet. Prüft vor
    /// jeder Allokation (Presetdaten sind nicht vertrauenswürdig, Codex H9).
    init?(bars: Int, sampleRate: Double, bpm: Double, barFrames given: Int? = nil, sixteenthsPerBar given16: Int? = nil,
          meter: LoopMeter? = nil, captureUnit: Int = 0, planned: LoopMeter? = nil) {
        guard meter?.valid != false, planned?.valid != false,
              planned == nil || planned?.unit == captureUnit,
              captureUnit == 0 || TimeSignature.denominators.contains(captureUnit),
              (meter == nil && captureUnit == 0) || bars == 1,
              Self.barRange.contains(bars), sampleRate.isFinite, bpm.isFinite,
              Self.sampleRateRange.contains(sampleRate), Self.bpmRange.contains(bpm) else { return nil }
        let bf = given ?? Self.barFrames(bpm: bpm, sampleRate: sampleRate)
        let limit = Int(AudioLoopSettings.maxSeconds * sampleRate)
        guard bf > 0, bf <= limit else { return nil }
        let (n, overflow) = bf.multipliedReportingOverflow(by: bars)
        guard !overflow, n <= limit else { return nil }
        // Zulassung atomar vor der Allokation (Codex R15-02): parallele Anleger (Main, Vorberechnung)
        // können das Projektbudget nicht gemeinsam überschreiten. `fits` bleibt Vorprüfung.
        guard Self.reserve(bytes: Self.bytes(frames: n)) else { return nil }
        self.bars = bars; self.sampleRate = sampleRate; self.recordedBPM = bpm
        self.captureUnit = captureUnit; self.planned = planned
        originalUnits = given16 ?? max(1, Int((Double(bf) * bpm / (sampleRate * 15)).rounded()))
        capacity = n
        chunks = (n + Self.chunkFrames - 1) / Self.chunkFrames
        left = .allocate(n); right = .allocate(n); undoLeft = .allocate(n); undoRight = .allocate(n)
        chunkPassRaw = .allocate(capacity: chunks)
        chunkPassRaw.initialize(repeating: .init(0), count: chunks)
        meterWord = .create(0); used = .create(n); audibleFrom = .create(0)
        boundOccupancy = .create(0)
        if let meter { publishMeter(meter, count: n, audible: 0) }
    }

    deinit {
        left.deallocate(); right.deallocate(); undoLeft.deallocate(); undoRight.deallocate()
        chunkPassRaw.deinitialize(count: chunks); chunkPassRaw.deallocate()
        boundOccupancy.destroy()
        meterWord.destroy(); used.destroy(); audibleFrom.destroy()
        Self.liveBytesA.wrappingDecrement(by: Self.bytes(frames: capacity), ordering: .relaxed)
    }

    var byteCount: Int { Self.bytes(frames: capacity) }

    @inline(__always) func chunkPass(_ c: Int) -> UInt32 {
        UnsafeAtomic<UInt32>(at: chunkPassRaw + c).load(ordering: .relaxed)
    }
    @inline(__always) func setChunkPass(_ c: Int, _ v: UInt32) {
        UnsafeAtomic<UInt32>(at: chunkPassRaw + c).store(v, ordering: .relaxed)
    }

    /// Eigenständige Kopie; mit `includingUndo` samt Undo-Kopie und Abschnittsmarken.
    func copy(includingUndo: Bool = false) -> AudioLoopStorage? {
        guard !pending, let c = AudioLoopStorage(bars: bars, sampleRate: sampleRate, bpm: recordedBPM,
                                       barFrames: barFrames, meter: meter) else { return nil }
        c.left.copy(from: left, range: 0..<frames); c.right.copy(from: right, range: 0..<frames)
        if includingUndo {
            c.undoLeft.copy(from: undoLeft, range: 0..<frames)
            c.undoRight.copy(from: undoRight, range: 0..<frames)
            for k in 0..<c.chunks { c.setChunkPass(k, chunkPass(k)) }
        }
        return c
    }

    /// Tauscht in allen Abschnitten des Durchlaufs `pass` Material und Undo-Kopie (Main, nur
    /// an einem noch nicht veröffentlichten Speicher).
    func swapPass(_ pass: UInt32) {
        for k in 0..<chunks where k * Self.chunkFrames < frames && chunkPass(k) == pass {
            let a = k * Self.chunkFrames, b = min(frames, a + Self.chunkFrames)
            for i in a..<b {
                let l = left[i]; left[i] = undoLeft[i]; undoLeft[i] = l
                let r = right[i]; right[i] = undoRight[i]; undoRight[i] = r
            }
        }
    }

    /// Größter Betrag (Main; für „hat Material").
    func peak() -> Float {
        var m: Float = 0
        for i in 0..<frames { m = max(m, abs(left[i]), abs(right[i])) }
        return m
    }
}

// MARK: - AudioLoopCore

/// Aufnahme und Wiedergabe eines Audio-Loop-Kanals. Ein fester Kern je Rack-Slot (wie die
/// Ereigniswarteschlangen), nie freigegeben, nur neu belegt.
///
/// **Threads.**
///   - Main: Einstellungen, Scharfschalten/Beenden, Bindung bzw. Austausch des Speichers
///     (Undo und Löschen sind Austausch, kein Schreiben in den veröffentlichten Speicher),
///     Belegung des Slots.
///   - Eingangs-Render (`consumeInput`): Mithören in den Ring, Aufnahme in den Speicher.
///     Alleiniger Besitzer des Aufnahmezustands und alleiniger Schreiber des gebundenen PCM.
///   - Ausgangs-Render (`renderOutput`): Mithören aus dem Ring, Wiedergabe (nur lesend).
///   - Tick-Thread (`markActive`/`closeWindow`): Zeitfenster, in dem die Spur klingt.
///   Im Audio-Pfad nur Atomics und vorab angelegter Speicher; kein Lock, keine Allokation,
///   kein Retain auf den Speicher (Zugriff über `_withUnsafeGuaranteedRef`).
///
/// **Speicherfreigabe (v1.15.1, Codex K1).** Dasselbe Protokoll wie der Playback-Snapshot
/// (S01), mit einem Hazard je Leser: Publizieren ist ein seq_cst-Store des Zeigers, danach
/// lädt Main die Hazards seq_cst; der Leser speichert seinen Hazard seq_cst und lädt den
/// Zeiger seq_cst erneut. In der gemeinsamen Totalordnung sieht entweder Main den Hazard oder
/// der Leser den neuen Zeiger — nie beides nicht.
///
/// **Belegung (v1.15.1, Codex H7).** `beginOccupancy(epoch)` übernimmt die Belegungsepoche der
/// Ereigniswarteschlange desselben Slots. Tick-Meldungen tragen die Epoche ihres Snapshots
/// und werden bei Abweichung verworfen; Eingangs- und Ausgangs-Render setzen ihren eigenen
/// Zustand zurück, sobald sie eine neue Epoche sehen.
///
/// **Ort im Loop.** Aus den Taktankern (`BarClock`): Takt n beginnt zur Host-Zeit t ⇒ ein
/// Sample zur Host-Zeit h liegt im Loop bei `(n mod bars) · barFrames + (h − t) / ticksPerFrame`
/// — solange ein Takt jetzt so lang ist wie bei der Aufnahme (samplegenau, unverändert).
///
/// **Zeitdehnung (v1.18.13).** Weicht die Taktlänge ab (Tempo oder Taktart), liest der Ausgang
/// über Signalsmith Stretch (Tonhöhe bleibt). Die Leseposition kommt in jedem Block aus der
/// Musikposition (`HostSync`: Beat zur Host-Zeit, pulsgenau) — `(Beat / Viertel je Takt) mod
/// bars · barFrames` —, nie aus aufsummierter Geschwindigkeit: keine Drift, ein Tempowechsel
/// gilt ab seinem Puls. Der Eingangscursor des Stretchers läuft um dessen Latenz voraus
/// (Eingang + Ausgang × Verhältnis, gemessen), damit die Ausgabe auf dem Takt liegt. Die Aufnahme rechnet mit
/// `Eingangszeit − Latenz`, damit Eingespieltes dort landet, wo es zur gehörten Wiedergabe lag.
final class AudioLoopCore {

    enum State: Int { case idle = 0, armed = 1, recording = 2, finishing = 3 }

    static let maxFrames = 8192
    static let fadeFrames = 128
    static let hostTicksPerSecond: Double = {
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
        return 1_000_000_000.0 * Double(tb.denom) / Double(tb.numer)
    }()

    let barClock: BarClock
    /// Gate am Eingang (vor Mithören und Aufnahme).
    let inputGate = GateControl()
    /// Mithören (Taktbrücke Eingang → Ausgang, eigener Baustein seit v1.20.321).
    let monitor = MonitorStream(maxFrames: AudioLoopCore.maxFrames)
    var ring: AudioSampleRing { monitor.ring }

    // MARK: Speicher-Veröffentlichung (Hazard-Pointer je Leser)
    private let storageRaw = UnsafeAtomic<UInt>.create(0)
    private let hazardIn   = UnsafeAtomic<UInt>.create(0)
    private let hazardOut  = UnsafeAtomic<UInt>.create(0)
    /// Vorberechnete Dehnung (v1.18.15), nur der Ausgangs-Render liest sie (eigener Hazard).
    private let renderedRaw    = UnsafeAtomic<UInt>.create(0)
    private let hazardRendered = UnsafeAtomic<UInt>.create(0)
    /// Main: gebundener Speicher (starke Referenz) und abgelöste, noch nicht freie Speicher.
    private(set) var storage: AudioLoopStorage?
    private(set) var rendered: AudioLoopStorage?
    private var retired: [AudioLoopStorage] = []
    private var reclaimScheduled = false

    // MARK: Main → Audio/Tick
    private let recordRequested = UnsafeAtomic<Bool>.create(false)
    private let monitorFlag     = UnsafeAtomic<Bool>.create(false)
    private let inputChannelA   = UnsafeAtomic<Int>.create(0)
    private let stereoFlag      = UnsafeAtomic<Bool>.create(false)
    private let latencyTicks    = UnsafeAtomic<Int>.create(0)
    private let occupancy       = UnsafeAtomic<UInt32>.create(0)
    /// Latenz der Kette hinter der Quelle (Gate, Effekte) in Host-Ticks: die Wiedergabe liest
    /// so viel voraus, dass der Kanalausgang auf dem Taktanker liegt (Codex T7).
    private let outputAdvance   = UnsafeAtomic<UInt64>.create(0)

    // MARK: Tick → Audio
    private let activeSince = UnsafeAtomic<UInt64>.create(0)
    private let activeUntil = UnsafeAtomic<UInt64>.create(0)

    // MARK: Audio → Main
    private let stateA         = UnsafeAtomic<Int>.create(0)
    private let playFrameA     = UnsafeAtomic<Int>.create(-1)
    private let hasMaterialA   = UnsafeAtomic<Bool>.create(false)
    private let materialSerial = UnsafeAtomic<Int>.create(0)
    /// Eingangs-Render → Main: erhöht, bevor ein Aufnahmeblock schreiben kann (v1.18.16, Codex
    /// R15-04). Unabhängig davon, wer den Transport startet (INT über Main, EXT auf dem MIDI-Thread).
    private let writeBeginsA   = UnsafeAtomic<Int>.create(0)
    private let undoPassA      = UnsafeAtomic<UInt32>.create(0)
    /// Abgeschlossene Aufnahmen, die geschrieben haben (v1.20.38, Codex R2-07): Main legt je
    /// Anstieg genau einen Rückgängig-Schritt an.
    private let takeSerialA    = UnsafeAtomic<Int>.create(0)
    private let undoAvailableA = UnsafeAtomic<Bool>.create(false)
    private let inputPeakBits  = UnsafeAtomic<UInt32>.create(0)
    private let rateMismatchA  = UnsafeAtomic<Bool>.create(false)
    private let skippedFramesA = UnsafeAtomic<Int>.create(0)
    /// Driftausgleich: Indexschritte ≠ 1 (Aufnahme und Wiedergabe) bzw. Mithörkorrekturen.
    private let driftSlipsA    = UnsafeAtomic<Int>.create(0)
    // Latenzmessung per Loopback (v1.15.2, Codex T4/M1): 0 aus, 1 angefordert, 2 Klick
    // gesendet, 3 Klick im Eingang erkannt.
    private let probeStateA    = UnsafeAtomic<Int>.create(0)
    private let probeOutHostA  = UnsafeAtomic<UInt64>.create(0)
    private let probeInHostA   = UnsafeAtomic<UInt64>.create(0)
    // Frames je Seite (Diagnose).
    private let inFramesA      = UnsafeAtomic<Int>.create(0)
    private let outFramesA     = UnsafeAtomic<Int>.create(0)
    // Abspielart (v1.20.30, `LoopPlayMap`): Main schreibt, Ausgangs-Render liest.
    private let playModeA      = UnsafeAtomic<Int>.create(0)
    private let playSliceA     = UnsafeAtomic<Int>.create(2)
    private let playAmountA    = UnsafeAtomic<UInt32>.create(Float(0.5).bitPattern)
    /// Gespielter Anteil des Materials in Millionsteln (v1.20.34; nur Diagnose, die Wiedergabe
    /// rechnet seit v1.20.38 in Sechzehnteln über `trimUnitsA`).
    private let trimPPMA       = UnsafeAtomic<Int>.create(1_000_000)
    /// Feste musikalische Länge der Verkürzung in Sechzehnteln (v1.20.35); 0 = keine.
    private let resetAtBar = ManagedAtomic<Bool>(false)
    private let trimUnitsA     = UnsafeAtomic<Int>.create(0)
    /// Tempo so weit vom Aufnahmetempo, dass nicht mehr gedehnt wird (v1.20.35): Loop schweigt.
    private let tempoOutOfRangeA = UnsafeAtomic<Bool>.create(false)
    /// Unterscheidet den Zufall der Kanäle.
    private let playSeed = UInt64.random(in: 1...UInt64.max)

    // MARK: Eingangs-Render (nur dieser Thread)
    private var rtState = State.idle
    private var lastBar = -1
    private var fadeCount = 0
    /// Overdub auf den Tritt (Looper Schritt 3, v1.20.464): Hostzeiten (Eingangszeit des Pedals) für Beginn und Ende;
    /// 0 = Taktraster wie bisher. Main setzt beide, der Eingangs-Render liest sie.
    private let punchInA = ManagedAtomic<UInt64>(0)
    private let punchOutA = ManagedAtomic<UInt64>(0)
    private var takeStartPulse = 0
    private var takeOrigin = 0
    private var takeLimit = 0
    private var takeCycle = 0
    private var firstMeterTake = false
    private var recStartHost: UInt64 = 0
    private var outGain: Float = 1
    private var passEpoch: UInt32 = 0
    private var passWrote = false
    private var seenOccupancyIn: UInt32 = 0
    private var gate = GateDSP()
    /// Aufnahme (v1.20.41): Lage und Werte des vorigen Eingangsframes für die Umrechnung.
    private var recPrevX: Double = -1
    private var recPrevL: Float = 0
    private var recPrevR: Float = 0
    /// Ab dieser Lücke zwischen zwei Eingangsframes (Materialframes) wird neu angesetzt.
    static let recordJumpFrames = 64
    private var inTicksPerFrame: Double = 0
    // Arbeitspuffer: genullt reserviert, real belegt erst mit `prefault` (Loop-Kanal angelegt).
    private let inL = ZeroedMemory.allocate(AudioLoopCore.maxFrames, of: Float.self)
    private let inR = ZeroedMemory.allocate(AudioLoopCore.maxFrames, of: Float.self)
    // MARK: Ausgangs-Render (nur dieser Thread)
    private var seenOccupancyOut: UInt32 = 0
    private var outLock = ChaseIndex()
    private var phaseAnchor = BarClock.Anchor.none
    private var phaseSession: UInt64 = 0
    private var phaseReset = false

    // MARK: Zeitdehnung (v1.18.13) — nur Ausgangs-Render; Stretcher angelegt auf Main (`prefault`)
    /// Musikposition für die Zeitdehnung (nil: nur der samplegenaue Weg).
    let musical: HostSync?
    private var stretcher: OpaquePointer?
    static let stretchBlock = 5760, stretchInterval = 1440
    /// Halbe bis doppelte Geschwindigkeit (v1.20.35; vorher ¼…4×, klang unten unbrauchbar).
    static let stretchRatioRange = 0.5...2.0
    /// Eingangsframes je Aufruf: höchstens 4 × Blocklänge plus Neuaufsetzen (Latenzen).
    static let stretchInCapacity = 4 * maxFrames + 3 * stretchBlock
    private let stInL  = ZeroedMemory.allocate(AudioLoopCore.stretchInCapacity, of: Float.self)
    private let stInR  = ZeroedMemory.allocate(AudioLoopCore.stretchInCapacity, of: Float.self)
    private let stOutL = ZeroedMemory.allocate(AudioLoopCore.maxFrames, of: Float.self)
    private let stOutR = ZeroedMemory.allocate(AudioLoopCore.maxFrames, of: Float.self)
    private let stInPtrs  = UnsafeMutablePointer<UnsafePointer<Float>?>.allocate(capacity: 2)
    private let stOutPtrs = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: 2)
    /// Nächster Eingangsframe im Material; −1 = neu aufsetzen.
    private var stCursor = -1
    private var stWasActive = false
    private var stFade = 0
    private var exactFade = 0
    /// Audio → Main/Tests: dehnt gerade; Zahl der Neuaufsetzer.
    private let stretchingA = UnsafeAtomic<Bool>.create(false)
    private let stretchSeeksA = UnsafeAtomic<Int>.create(0)
    var isStretching: Bool { stretchingA.load(ordering: .relaxed) }
    var stretchSeeks: Int { stretchSeeksA.load(ordering: .relaxed) }
    /// Audio → Main/Tests: spielt gerade die Vorberechnung; Host-Zeit des letzten Tauschs
    /// Echtzeit → Vorberechnung (Taktgrenze).
    private let prerenderedA = UnsafeAtomic<Bool>.create(false)
    private let swapHostA = UnsafeAtomic<UInt64>.create(0)
    var isPlayingPrerender: Bool { prerenderedA.load(ordering: .relaxed) }
    var lastPrerenderSwapHost: UInt64 { swapHostA.load(ordering: .relaxed) }
    /// Ausgangs-Render: zuletzt samplegenau gelesener Speicher (Wechsel → Index neu fassen).
    private var exactSource: UInt = 0
    /// Ergebnis des letzten `stretchRatio`: Tempo außerhalb des Dehnbereichs.
    private var stretchOutOfRange = false
    /// Abspielzustand (Körner, Slice-Stimmen, Auslöser), nur Ausgangs-Render (v1.20.35).
    let dsp = LoopPlaybackDSP()
    /// Überblendung Echtzeit → Vorberechnung: bereits vergangene Frames (−1 = keine). Läuft über
    /// Blockgrenzen weiter, bis beide Rampen 128 Frames erreicht haben (Codex R15-01).
    private var xfadeDone = -1

    init(barClock: BarClock, musical: HostSync? = nil) {
        self.barClock = barClock
        self.musical = musical
        stInPtrs[0] = UnsafePointer(stInL); stInPtrs[1] = UnsafePointer(stInR)
        stOutPtrs[0] = stOutL; stOutPtrs[1] = stOutR
    }

    private var prefaulted = false
    /// Main, wenn der Kanal ein Loop-Kanal wird: Arbeitspuffer real belegen (einmal).
    func prefault() {
        guard !prefaulted else { return }
        prefaulted = true
        monitor.prefault()
        dsp.prefault()
        ZeroedMemory.prefault(inL, count: Self.maxFrames)
        ZeroedMemory.prefault(inR, count: Self.maxFrames)
        if musical != nil {
            ZeroedMemory.prefault(stInL, count: Self.stretchInCapacity)
            ZeroedMemory.prefault(stInR, count: Self.stretchInCapacity)
            ZeroedMemory.prefault(stOutL, count: Self.maxFrames)
            ZeroedMemory.prefault(stOutR, count: Self.maxFrames)
            // Vor dem ersten Render des Kanals (die Quelle hängt erst danach im Graphen).
            stretcher = fof_stretch_create(2, Int32(Self.stretchBlock), Int32(Self.stretchInterval))
        }
    }

    deinit {
        for a in [storageRaw, hazardIn, hazardOut] { a.destroy() }
        for a in [recordRequested, monitorFlag, stereoFlag, hasMaterialA, undoAvailableA, rateMismatchA] { a.destroy() }
        for a in [inputChannelA, latencyTicks, stateA, playFrameA, materialSerial, skippedFramesA] { a.destroy() }
        occupancy.destroy(); undoPassA.destroy(); outputAdvance.destroy(); takeSerialA.destroy()
        driftSlipsA.destroy(); inFramesA.destroy(); outFramesA.destroy()
        playModeA.destroy(); playSliceA.destroy(); playAmountA.destroy(); trimPPMA.destroy()
        trimUnitsA.destroy(); tempoOutOfRangeA.destroy()
        probeStateA.destroy(); probeOutHostA.destroy(); probeInHostA.destroy()
        activeSince.destroy(); activeUntil.destroy(); inputPeakBits.destroy()
        ZeroedMemory.free(inL, count: Self.maxFrames); ZeroedMemory.free(inR, count: Self.maxFrames)
        if let stretcher { fof_stretch_destroy(stretcher) }
        ZeroedMemory.free(stInL, count: Self.stretchInCapacity); ZeroedMemory.free(stInR, count: Self.stretchInCapacity)
        ZeroedMemory.free(stOutL, count: Self.maxFrames); ZeroedMemory.free(stOutR, count: Self.maxFrames)
        stInPtrs.deallocate(); stOutPtrs.deallocate()
        stretchingA.destroy(); stretchSeeksA.destroy()
        renderedRaw.destroy(); hazardRendered.destroy(); prerenderedA.destroy(); swapHostA.destroy()
        writeBeginsA.destroy()
    }

    /// Identität eines Speichers für `prerenderSource` (Main).
    static func identity(_ s: AudioLoopStorage) -> UInt { raw(s) }

    @inline(__always)
    private static func raw(_ s: AudioLoopStorage) -> UInt {
        UInt(bitPattern: Unmanaged.passUnretained(s).toOpaque())
    }

    // MARK: - Main

    /// Bindet Speicher (oder nil). Der bisherige wird freigegeben, sobald kein Leser ihn hält.
    /// `keepUndo`: Undo-Stand bleibt gültig (Austausch beim Undo selbst).
    func bind(_ new: AudioLoopStorage?, keepUndo: Bool = false) {
        guard new !== storage else { return }
        bindRendered(nil, reclaiming: false)   // gehört zum alten Material (vor dessen Ablösung)
        if let old = storage { retired.append(old) }
        storage = new
        new?.boundOccupancy.store(occupancy.load(ordering: .relaxed), ordering: .relaxed)
        // S01-Ordnung: Publizieren seq_cst, danach Hazards seq_cst (in `reclaim`).
        storageRaw.store(new.map(Self.raw) ?? 0, ordering: .sequentiallyConsistent)
        hasMaterialA.store(new.map { !$0.pending && $0.peak() > 0 } ?? false, ordering: .relaxed)
        rateMismatchA.store(false, ordering: .relaxed)
        if !keepUndo { undoAvailableA.store(false, ordering: .releasing) }
        materialSerial.wrappingIncrement(ordering: .relaxed)
        reclaim()
    }

    /// Vorberechnete Dehnung des gebundenen Materials (oder nil). Gilt im Render nur, solange
    /// `prerenderSource`/`prerenderVersion` zum gebundenen Speicher und Materialstand passen.
    func bindRendered(_ new: AudioLoopStorage?, reclaiming: Bool = true) {
        guard new !== rendered else { return }
        if let old = rendered { retired.append(old) }
        rendered = new
        renderedRaw.store(new.map(Self.raw) ?? 0, ordering: .sequentiallyConsistent)
        if reclaiming { reclaim() }
    }

    /// Gibt abgelöste Speicher frei, auf die kein Hazard mehr zeigt; sonst später erneut.
    func reclaim() {
        let busyIn = hazardIn.load(ordering: .sequentiallyConsistent)
        let busyOut = hazardOut.load(ordering: .sequentiallyConsistent)
        let busyR = hazardRendered.load(ordering: .sequentiallyConsistent)
        retired.removeAll { s in let p = Self.raw(s); return p != busyIn && p != busyOut && p != busyR }
        if !retired.isEmpty, !reclaimScheduled {
            reclaimScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.reclaimScheduled = false
                self?.reclaim()
            }
        }
    }

    /// Neue Belegung des Slots (Main): Epoche der Warteschlange übernehmen, Aufnahme beenden,
    /// Zeitfenster schließen. Audio-Threads setzen ihren Zustand beim nächsten Block zurück.
    func beginOccupancy(_ epoch: UInt32) {
        recordRequested.store(false, ordering: .releasing)
        occupancy.store(epoch, ordering: .sequentiallyConsistent)
        activeUntil.store(0, ordering: .sequentiallyConsistent)
        activeSince.store(0, ordering: .relaxed)
    }
    var occupancyEpoch: UInt32 { occupancy.load(ordering: .acquiring) }

    func configure(_ s: AudioLoopSettings, latencyFrames: Int, sampleRate: Double) {
        monitorFlag.store(s.monitor, ordering: .relaxed)
        inputChannelA.store(s.inputChannel, ordering: .relaxed)
        stereoFlag.store(s.stereo, ordering: .relaxed)
        let sr = sampleRate > 0 ? sampleRate : 48_000
        let seconds = Double(latencyFrames) / sr + Double(s.latencyOffsetMs) / 1000
        latencyTicks.store(Int(seconds * Self.hostTicksPerSecond), ordering: .relaxed)
        inputGate.apply(s.gate, enabled: s.gate.position == .input)
        playModeA.store(s.play.mode.index, ordering: .relaxed)
        playSliceA.store(s.play.slice, ordering: .relaxed)
        playAmountA.store(s.play.amount.bitPattern, ordering: .relaxed)
        trimPPMA.store(Int((s.playedFraction * 1_000_000).rounded()), ordering: .relaxed)
        resetAtBar.store(s.resetAtBar == true, ordering: .relaxed)
        trimUnitsA.store(s.trim?.units ?? 0, ordering: .relaxed)
    }

    /// Scharfschalten (true) bzw. Aufnahme beenden (false: läuft bis zum Ende des Durchlaufs).
    func setRecording(_ on: Bool) { recordRequested.store(on, ordering: .releasing) }
    /// Main: Overdub beginnt/endet zur Hostzeit statt am Takt (0 = Takt). `in` vor `setRecording(true)` setzen.
    func setPunch(in t: UInt64, out o: UInt64 = 0) {
        punchOutA.store(o, ordering: .relaxed)
        punchInA.store(t, ordering: .releasing)
    }
    func punchOut(at o: UInt64) { punchOutA.store(o, ordering: .releasing) }
    var punchIn: UInt64 { punchInA.load(ordering: .acquiring) }
    var isRecordRequested: Bool { recordRequested.load(ordering: .acquiring) }

    var state: State { State(rawValue: stateA.load(ordering: .acquiring)) ?? .idle }
    /// Wiedergabeort in Frames (−1 = keine Wiedergabe).
    var playFrame: Int { playFrameA.load(ordering: .relaxed) }
    var hasMaterial: Bool { hasMaterialA.load(ordering: .relaxed) }
    /// Ändert sich, wenn neues Material geschrieben wurde (Anzeige der Wellenform).
    var materialVersion: Int { materialSerial.load(ordering: .relaxed) }
    var takeSerial: Int { takeSerialA.load(ordering: .acquiring) }
    /// Zahl der Aufnahmeblöcke, die schreiben durften (s. `writeBeginsA`).
    var writeGeneration: Int { writeBeginsA.load(ordering: .acquiring) }
    /// Ruhezustand: kein Wunsch und kein Aufnahmezustand — dann schreibt kein Audio-Thread.
    var isQuiescent: Bool { state == .idle && !isRecordRequested }
    var canUndo: Bool { undoAvailableA.load(ordering: .acquiring) && isQuiescent }

    /// Stand der UNDO-Taste (letzter Durchlauf) — gesichert beim Scharfschalten, wieder
    /// eingesetzt, wenn die Aufnahme ohne Schreiben endet (v1.20.39, Codex R3-06). Main.
    var passUndoState: (available: Bool, pass: UInt32) {
        (undoAvailableA.load(ordering: .acquiring), undoPassA.load(ordering: .acquiring))
    }
    func restorePassUndo(_ s: (available: Bool, pass: UInt32)) {
        undoPassA.store(s.pass, ordering: .relaxed)
        undoAvailableA.store(s.available, ordering: .releasing)
    }
    var rateMismatch: Bool { rateMismatchA.load(ordering: .relaxed) }
    var tempoOutOfRange: Bool { tempoOutOfRangeA.load(ordering: .relaxed) }
    /// Quellknoten, vor `renderOutput` im selben Renderaufruf: Ereignis der Warteschlange mit
    /// Frame-Offset ab Beginn des Aufrufs (v1.20.35).
    @inline(__always)
    func pushTrigger(offset: Int, packed: UInt32) { dsp.pushTrigger(offset: offset, packed: packed) }
    /// Überzählige Auslöser seit Start (Diagnose).
    var triggerOverflows: Int { dsp.overflows }
    /// Frames, die die Aufnahme wegen des Kopierbudgets ausgelassen hat (Diagnose).
    var skippedFrames: Int { skippedFramesA.load(ordering: .relaxed) }
    /// Neuansätze der Aufnahmeposition (Sprung > 2 Frames gegen den Taktanker, v1.20.39-Diagnose).
    var recordResyncs: Int { recResyncsA.load(ordering: .relaxed) }
    /// Sprünge des Mithörens (Stau abgebaut) und dabei verworfene Frames.
    var monitorSkips: Int { monitor.skips }
    var monitorExtraFrames: Int { monitor.extraFrames }
    private let recResyncsA = ManagedAtomic<Int>(0)
    /// Diagnose R5-03: übersprungene Eingangsframes (kein Anker / hinter dem Materialtakt) und
    /// größte Abweichung eines Taktbeginns von der fortlaufenden Lage (Frames, beim Lesen geleert).
    private let recGapFramesA = ManagedAtomic<Int>(0)
    // Lesepunkt gehört zu dieser Länge und Abspielart (Ausgangs-Render).
    private var chaseTotal = -1
    private var chaseMode: LoopPlayMode = .forward
    private let inClockResetsA = ManagedAtomic<Int>(0)
    private let recHeldFramesA = ManagedAtomic<Int>(0)
    // Take: Sitzung beim Beginn und ob er irgendwo geschrieben hat (Eingangs-Render).
    private var recSession: UInt64 = 0
    /// Scharf über einen Stopp hinweg neu geplant: der alte Tritt gilt nicht mehr (v1.20.479, nur Render).
    private var armReplanned = false
    private var takeWrote = false
    /// Aufnahmen, die wegen fehlender oder rückwärts springender Taktmarken endeten.
    private let recAbortsA = ManagedAtomic<Int>(0)
    var recordAborts: Int { recAbortsA.load(ordering: .relaxed) }
    // Letzter veröffentlichter Anker, den die Aufnahme gesehen hat (Eingangs-Render).
    private var recAnchorBar = -1
    private var recAnchorHost: UInt64 = 0
    /// Eingangsframes, die wegen eines verspäteten Ankers gehalten statt geschrieben wurden.
    var recordHeldFrames: Int { recHeldFramesA.load(ordering: .relaxed) }
    private let outClockResetsA = ManagedAtomic<Int>(0)
    var inputClockResets: Int { inClockResetsA.load(ordering: .relaxed) }
    var outputClockResets: Int { outClockResetsA.load(ordering: .relaxed) }
    private let recBarJumpMaxA = ManagedAtomic<Int>(0)
    var recordGapFrames: Int { recGapFramesA.load(ordering: .relaxed) }
    func takeRecordBarJumpMax() -> Int { recBarJumpMaxA.exchange(0, ordering: .relaxed) }
    #if DEBUG
    var barJumpMaxForTest: Int { recBarJumpMaxA.load(ordering: .relaxed) }
    #endif
    /// Fehlende Mithörframes durch Leerlauf (Summe, Diagnose R5-06).
    var monitorUnderrunFrames: Int { monitor.underrunFrames }
    /// Höchster Eingangspegel seit der letzten Abfrage.
    // MARK: Latenzmessung (Main)

    /// Fordert einen Messklick an: der Ausgang setzt ihn in den nächsten Block mit gültiger
    /// Host-Zeit, der Eingang sucht ihn auf dem gewählten Eingangskanal.
    func startLatencyProbe() {
        probeInHostA.store(0, ordering: .relaxed)
        probeOutHostA.store(0, ordering: .relaxed)
        probeStateA.store(1, ordering: .releasing)
    }
    func cancelLatencyProbe() { probeStateA.store(0, ordering: .releasing) }
    var isProbing: Bool { let s = probeStateA.load(ordering: .acquiring); return s == 1 || s == 2 }
    /// Rundlauf in Host-Ticks: Zeitstempel des Ausgangsblocks mit dem Klick → Zeitstempel
    /// des Eingangsframes, in dem er ankommt. nil, solange nichts erkannt ist.
    var latencyProbeTicks: UInt64? {
        guard probeStateA.load(ordering: .acquiring) == 3 else { return nil }
        let o = probeOutHostA.load(ordering: .relaxed), i = probeInHostA.load(ordering: .relaxed)
        return i > o ? i - o : nil
    }
    static let probeThreshold: Float = 0.2

    /// Driftausgleich bisher (Diagnose): Indexsprünge und Mithörkorrekturen.
    var driftSlips: Int { driftSlipsA.load(ordering: .relaxed) }
    /// Hörbare Brüche beim Mithören: Ring leer (Stille eingefügt) oder zu tief (Sprung).
    var monitorSlips: Int { monitor.slips }
    /// Aktuelle Korrektur der Mithör-Leserate in ppm (+ = schneller lesen).
    var monitorCorrectionPPM: Int { monitor.correctionPPM }
    /// Mittlerer Füllstand des Mithör-Rings in Frames.
    var monitorFill: Int { monitor.fill }
    /// Gezählte Frames Eingang/Ausgang seit dem Anlegen (Diagnose: Verhältnis der Takte).
    var inputFrames: Int { inFramesA.load(ordering: .relaxed) }
    var outputFrames: Int { outFramesA.load(ordering: .relaxed) }
    var inputSampleRate: Double { monitor.inputSampleRate }

    func takeInputPeak() -> Float { Float(bitPattern: inputPeakBits.exchange(0, ordering: .relaxed)) }

    /// Speicher mit vertauschtem letzten Durchlauf (Undo; erneut = Redo), noch nicht
    /// gebunden. Nur im Ruhezustand. Der Aufrufer bindet ihn mit `keepUndo: true`.
    func undoSwapped() -> AudioLoopStorage? {
        guard canUndo, let s = storage, let c = s.copy(includingUndo: true) else { return nil }
        c.swapPass(undoPassA.load(ordering: .acquiring))
        return c
    }

    // MARK: - Tick-Thread

    /// Die Spur klingt ab `tickTime` für `spanTicks` — wenn `epoch` die aktuelle Belegung ist.
    /// RT-sicher.
    @inline(__always)
    func markActive(tickTime: UInt64, spanTicks: UInt64, epoch: UInt32) {
        guard epoch == occupancy.load(ordering: .acquiring) else { return }
        if activeUntil.load(ordering: .relaxed) < tickTime {
            activeSince.store(tickTime, ordering: .relaxed)
        }
        activeUntil.store(tickTime &+ spanTicks, ordering: .sequentiallyConsistent)
        // Belegung währenddessen gewechselt (Main): eigenes Fenster wieder schließen.
        if occupancy.load(ordering: .sequentiallyConsistent) != epoch {
            activeUntil.store(0, ordering: .relaxed)
        }
    }

    /// Die Spur klingt ab `tickTime` nicht mehr (stumm, Patternwechsel ohne diese Spur,
    /// Songende). Schließt ein offenes Fenster exakt dort. RT-sicher.
    @inline(__always)
    func closeWindow(at tickTime: UInt64) {
        if activeUntil.load(ordering: .relaxed) > tickTime {
            activeUntil.store(tickTime, ordering: .releasing)
        }
    }

    // MARK: - Audio: Hazard-Erwerb

    /// Erwirbt den gebundenen Speicher unter `hazard`. Gibt ihn ohne Retain zurück; gültig, bis
    /// der Hazard gelöscht wird.
    @inline(__always)
    private func acquire(_ hazard: UnsafeAtomic<UInt>) -> Unmanaged<AudioLoopStorage>? {
        acquire(hazard, from: storageRaw)
    }

    @inline(__always)
    private func acquire(_ hazard: UnsafeAtomic<UInt>, from source: UnsafeAtomic<UInt>) -> Unmanaged<AudioLoopStorage>? {
        var candidate = source.load(ordering: .acquiring)
        for _ in 0..<4 {
            guard candidate != 0 else { hazard.store(0, ordering: .releasing); return nil }
            hazard.store(candidate, ordering: .sequentiallyConsistent)
            let now = source.load(ordering: .sequentiallyConsistent)
            if now == candidate, let p = UnsafeRawPointer(bitPattern: candidate) {
                return Unmanaged<AudioLoopStorage>.fromOpaque(p)
            }
            candidate = now
        }
        hazard.store(0, ordering: .releasing)
        return nil
    }

    // MARK: - Audio: Ausgang

    /// Latenzausgleich der Ausgangskette in Host-Ticks (Main).
    func setOutputAdvance(_ host: UInt64) { outputAdvance.store(host, ordering: .relaxed) }
    var outputAdvanceHost: UInt64 { outputAdvance.load(ordering: .relaxed) }

    /// Tatsächliche Host-Ticks je Frame: Nominalwert × `mRateScalar` des Zeitstempels
    /// (Codex T5). Unplausible Werte gelten als 1.
    @inline(__always)
    static func ticksPerFrame(_ sampleRate: Double, rateScalar: Double) -> Double {
        guard sampleRate > 0 else { return 0 }
        let r = rateScalar > 0.98 && rateScalar < 1.02 ? rateScalar : 1
        return hostTicksPerSecond / sampleRate * r
    }

    /// Füllt `l`/`r` (beliebige Länge, intern in Blöcken ≤ `maxFrames`) mit Mithören und
    /// Loop. `host` = Host-Zeit des ersten Frames (0 = ungültig: nur Mithören);
    /// `rateScalar` = Verhältnis tatsächlicher zu nominaler Gerätetakt (Zeitstempel). RT-sicher.
    func renderOutput(host: UInt64, frames: Int, sampleRate: Double, rateScalar: Double = 1,
                      discontinuity: Bool = false,
                      l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>) {
        if discontinuity { outLock.reset(); outClockResetsA.wrappingIncrement(ordering: .relaxed) }
        let occ = occupancy.load(ordering: .acquiring)
        if occ != seenOccupancyOut {
            seenOccupancyOut = occ; monitor.reset(); outLock.reset(); stCursor = -1; xfadeDone = -1
            dsp.reset()
        }
        outFramesA.wrappingIncrement(by: frames, ordering: .relaxed)
        monitor.noteOutputCall(frames: frames)
        let tpf = sampleRate > 0 ? Self.hostTicksPerSecond / sampleRate : 0
        let tpfActual = Self.ticksPerFrame(sampleRate, rateScalar: rateScalar)
        let base = host == 0 ? 0 : host &+ outputAdvance.load(ordering: .relaxed)
        var done = 0
        while done < frames {
            let n = min(frames - done, Self.maxFrames)
            let h = base == 0 ? 0 : base &+ UInt64(Double(done) * tpfActual)
            renderBlock(host: h, offset: done, frames: n, tpf: tpf, tpfActual: tpfActual, sampleRate: sampleRate,
                        l: l + done, r: r + done)
            done += n
        }
        dsp.endCall()                               // Auslöser gelten nur für diesen Aufruf
        // Messklick auf Frame 0 dieses Blocks; Bezug ist der unveränderte Ausgangszeitstempel.
        if host != 0, frames >= 4, probeStateA.load(ordering: .acquiring) == 1 {
            for f in 0..<4 { l[f] += 0.7; r[f] += 0.7 }
            probeOutHostA.store(host, ordering: .relaxed)
            probeStateA.store(2, ordering: .releasing)
        }
    }

    // Mithören: `MonitorStream` (Taktbrücke mit veränderlicher Leserate, bis v1.20.320 hier).

    private func renderBlock(host: UInt64, offset: Int, frames n: Int, tpf: Double, tpfActual: Double, sampleRate: Double,
                             l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>) {
        if monitorFlag.load(ordering: .relaxed) {
            monitor.render(frames: n, outputRate: sampleRate, l: l, r: r)
        } else {
            monitor.idle()
            l.update(repeating: 0, count: n); r.update(repeating: 0, count: n)
        }
        guard tpf > 0, host != 0 else { playFrameA.store(-1, ordering: .relaxed); outLock.reset(); return }
        defer { hazardOut.store(0, ordering: .releasing) }
        guard let u = acquire(hazardOut) else { playFrameA.store(-1, ordering: .relaxed); outLock.reset(); return }
        defer { hazardRendered.store(0, ordering: .releasing) }
        let w = barClock.window()
        let activeStart = activeSince.load(ordering: .relaxed)
        let until = activeUntil.load(ordering: .acquiring)
        let version = materialSerial.load(ordering: .relaxed)
        let last: Int = u._withUnsafeGuaranteedRef { st in
            guard !st.pending else { return -1 }
            let since = max(activeStart, st.audibleFrom.load(ordering: .relaxed))
            // Material mit anderer Rate nicht falsch schnell abspielen (Gerätewechsel, H6).
            guard abs(st.sampleRate - sampleRate) < 1 else {
                rateMismatchA.store(true, ordering: .relaxed); return -1
            }
            bp = BlockParams(mode: LoopPlayMode.from(index: playModeA.load(ordering: .relaxed)),
                             units: st.meter == nil ? max(0, trimUnitsA.load(ordering: .relaxed)) : 0,
                             slice: max(1, playSliceA.load(ordering: .relaxed)),
                             amount: Float(bitPattern: playAmountA.load(ordering: .relaxed)))
            // Slice-Spur: Stücke nur auf Auslöser der Step-Spuren, Originaltempo (v1.20.32).
            let mode = bp.mode
            // Material-, Art- oder Längenwechsel: Stimmen, Körner und Stretcher neu (Codex R2-06).
            if dsp.enter(material: Self.raw(st), mode: mode, variant: bp.units) {
                stCursor = -1
            }
            if mode == .steps {
                // Stücklänge in Sechzehnteln des Materials (LR-06), Originaltempo.
                let sf = Int(st.sixteenthFrames * Double(bp.slice))
                return dsp.renderTriggered(st, base: offset, frames: n, sliceFrames: sf, l: l, r: r)
            }
            guard let meter = st.meter else {
                return renderTimeline(st, w: w, host: host, frames: n, tpf: tpf, tpfActual: tpfActual,
                                      since: since, until: until, version: version, l: l, r: r)
            }
            // Auch der Stretcher bekommt nur Stücke innerhalb eines Ankers.
            // Das Fenster bleibt für beide Endpunkte eines Stücks identisch.
            let reset = resetAtBar.load(ordering: .relaxed)
            var from = 0, last = -1
            while from < n {
                let seg = w.segment(h0: host, tpf: tpfActual, from: from, count: n)
                let start = host &+ UInt64(Double(from) * tpfActual)
                var end = seg.end
                if seg.anchor.isValid {
                    stretchAnchor = seg.anchor
                    if reset {
                        let ticks = stretchAnchor.pulseTicks > 0 ? Double(stretchAnchor.pulseTicks)
                            : Self.hostTicksPerSecond * 2.5 / st.recordedBPM
                        let remaining = Double(meter.pulses) * ticks - Double(start - stretchAnchor.host)
                        end = min(end, from + max(0, Int((remaining / tpfActual).rounded(.up))))
                    }
                    if end > from {
                        last = renderTimeline(st, w: w, host: start, frames: end - from, tpf: tpf, tpfActual: tpfActual,
                                              since: since, until: until, version: version, l: l + from, r: r + from)
                    }
                }
                if !seg.anchor.isValid || end < seg.end { outLock.reset(); stCursor = -1; last = -1 }
                from = seg.end
            }
            return last
        }
        playFrameA.store(last, ordering: .relaxed)
    }

    private var stretchAnchor = BarClock.Anchor.none  // nur Ausgang
    private func renderTimeline(_ st: AudioLoopStorage, w: BarClock.Window, host: UInt64, frames n: Int,
                                tpf: Double, tpfActual: Double, since: UInt64, until: UInt64, version: Int,
                                l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>) -> Int {
        let sampleRate = st.sampleRate
        // Taktlänge weicht ab (Tempo/Taktart): Vorberechnung, falls sie zu dieser Taktlänge
        // passt, sonst Zeitdehnung in Echtzeit.
        let stretch = stretchRatio(st, host: host, sampleRate: sampleRate)
        if tempoOutOfRangeA.load(ordering: .relaxed) != stretchOutOfRange {
            tempoOutOfRangeA.store(stretchOutOfRange, ordering: .relaxed)
        }
        // Zu weit vom Aufnahmetempo (v1.20.35, Stephan: „kackt bei extrem langsamer
        // Abspielgeschwindigkeit ab“): schweigen statt falsch schnell.
        if stretchOutOfRange { outLock.reset(); return -1 }
        if bp.mode == .granular, stretch != nil {
            if stWasActive { stWasActive = false; stCursor = -1; stretchingA.store(false, ordering: .relaxed) }
            return renderGranularTimeline(st, host: host, frames: n, tpfActual: tpfActual,
                                          since: since, until: until, l: l, r: r)
        }
        guard let (ratio, barNow) = stretch else {
            if prerenderedA.load(ordering: .relaxed) { prerenderedA.store(false, ordering: .relaxed) }
            xfadeDone = -1
            if stWasActive {
                stWasActive = false; stCursor = -1; exactFade = Self.fadeFrames
                stretchingA.store(false, ordering: .relaxed)
            }
            return renderExact(st, w: w, host: host, frames: n, tpf: tpf, tpfActual: tpfActual,
                               since: since, until: until, l: l, r: r)
        }
        let pr = acquire(hazardRendered, from: renderedRaw)
        return pr.map { prU in prU._withUnsafeGuaranteedRef { p -> Int in
            guard p.prerenderSource == Self.raw(st), p.prerenderVersion == version,
                  abs(Double(p.barFrames) - barNow) <= 1, p.bars == st.bars,
                  abs(p.sampleRate - sampleRate) < 1 else {
                return realtimeStretch(st, ratio: ratio, host: host, frames: n, tpfActual: tpfActual,
                                       since: since, until: until, l: l, r: r)
            }
            return renderPrerendered(p, st: st, ratio: ratio, w: w, host: host, frames: n, tpf: tpf,
                                     tpfActual: tpfActual, since: since, until: until, l: l, r: r)
        } } ?? realtimeStretch(st, ratio: ratio, host: host, frames: n, tpfActual: tpfActual,
                               since: since, until: until, l: l, r: r)
    }

    // Pulsanker sind auch bei Cycle und Locate absolut im Song. Die Sitzung
    // läuft daneben monoton weiter und bestimmt die Dauer eines ersten Takes.
    @inline(__always)
    private static func position(_ a: BarClock.Anchor, at h: UInt64, ticks: Double,
                                 meter: LoopMeter, reset: Bool, total: Int) -> (pos: Double, cycle: Int)? {
        guard a.isValid, ticks > 0 else { return nil }
        let offset = Double(h - a.host) / ticks
        let span = Double(meter.pulses)
        if reset && offset >= span { return nil }
        let start = a.songPulse >= 0 ? a.songPulse : (a.pulse >= 0 ? a.pulse : a.bar * a.barPulses)
        let p = reset ? offset : Double(start - meter.origin) + offset
        let cycle = (p / span).rounded(.down)
        let x = (p - cycle * span) * Double(total) / span
        // Sonst wird z. B. 999,99999999999 beim Neuansatz zu Frame 999.
        let frame = abs(x - x.rounded()) < 1e-7 ? x.rounded() : x
        return (min(Double(total) - 1e-6, max(0, frame)), reset ? a.bar : Int(cycle))
    }

    /// Samplegenauer Weg: Index aus Taktanker und Abstand (Material oder Vorberechnung).
    @inline(__always)
    private func renderExact(_ st: AudioLoopStorage, w: BarClock.Window, host: UInt64, frames n: Int,
                             tpf: Double, tpfActual: Double, since: UInt64, until: UInt64,
                             xfade: (at: Int, done: Int)? = nil,
                             l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>) -> Int {
        let raw = Self.raw(st)
        if raw != exactSource { exactSource = raw; outLock.reset() }
        let bars = st.bars, bf = st.barFrames
        // Verkürzung (v1.20.34; feste musikalische Länge ab v1.20.38, Codex R2-03): Länge in
        // Sechzehnteln des Materials, Ort aus Pulsen seit Sitzungsbeginn modulo dieser Länge.
        let meter = st.meter
        let reset = resetAtBar.load(ordering: .relaxed)
        let fallback = Self.hostTicksPerSecond * 2.5 / st.recordedBPM
        if phaseSession != w.session || phaseReset != reset {
            phaseSession = w.session; phaseReset = reset
            phaseAnchor = .none; outLock.reset()
        }
        let trimUnits = bp.units
        let total = playLength(st, units: trimUnits)
        let trimmed = total < st.frames
        let mode = bp.mode
        // Neue Länge oder Abspielart: Lesepunkt frisch ansetzen statt die alte Phase in die neue
        // Länge zu übernehmen (v1.20.44, Codex R5-05).
        if total != chaseTotal || mode != chaseMode { chaseTotal = total; chaseMode = mode; outLock.reset() }
        // Stücklänge in Sechzehnteln des Materials (LR-06; 6/8 hat 12 je Takt).
        let sliceFrames = max(1, Int(Double(bf) / Double(max(1, st.sixteenthsPerBar)) * Double(bp.slice)))
        let amount = bp.amount
        let granularOn = mode == .granular
        let grainFrames = Int(LoopPlaySettings.grainMs(bp.slice) / 1000 * st.sampleRate)
        // Verkürzt mit Host-Takt (Codex R3-08): Viertel am Blockanfang und -ende aus HostSync —
        // stückweise nach den Tempoveröffentlichungen, auch bei Tempowechsel mitten im Takt.
        // Dazwischen linear (ein Block ≤ maxFrames). Ohne HostSync: Pulsdauer des Taktankers.
        var beatSpan: (b0: Double, db: Double)?
        if trimmed, let m = musical {
            let s0 = m.state(at: host), s1 = m.state(at: host &+ UInt64(Double(n) * tpfActual))
            if s0.moving, s1.moving, s0.session == s1.session, s0.session != 0, s1.beat >= s0.beat {
                beatSpan = (s0.beat, s1.beat - s0.beat)
            }
        }
        var last = -1
        for f in 0..<n {
            // Host-Zeit dieses Frames nach dem tatsächlichen Gerätetakt (T5).
            let h = host &+ UInt64(Double(f) * tpfActual)
            guard h >= since, h < until else { outLock.reset(); continue }
            let a = w.anchor(at: h)
            guard a.isValid else { outLock.reset(); continue }
            if (reset || meter != nil) && phaseAnchor.host != a.host {
                // Auch kleine Sprünge sind musikalische Kanten. ChaseIndex würde
                // sie sonst wie Gerätedrift über viele Blöcke nachführen.
                if reset || (phaseAnchor.songPulse >= 0 && a.songPulse != phaseAnchor.songPulse + phaseAnchor.barPulses) {
                    outLock.reset()
                }
                phaseAnchor = a
            }
            let eF = Double(h &- a.host) / tpf
            let ideal: Double, cycle: Int
            if let meter {
                let ticks = a.pulseTicks > 0 ? Double(a.pulseTicks) : fallback
                guard let point = Self.position(a, at: h, ticks: ticks, meter: meter, reset: reset, total: total)
                else { outLock.reset(); last = -1; continue }
                ideal = point.pos; cycle = point.cycle
            } else if reset {
                guard eF < Double(total) else { outLock.reset(); last = -1; continue }
                ideal = eF; cycle = a.bar
            } else if trimmed {
                // Feste musikalische Länge (Stephan 2026-11-22): Pulse seit Sitzungsbeginn
                // (Taktanker trägt Puls, Pulse je Takt und Pulsdauer seines Taktbeginns, auch über
                // Taktartwechsel), modulo Länge in Pulsen (96 je Ganze → 6 je Sechzehntel). Der
                // Abstand im Takt zählt in echten Pulsen, nicht in Materialframes.
                let barP = max(1, a.barPulses)
                let cum: Double
                if let span = beatSpan {
                    cum = max(0, (span.b0 + span.db * Double(f) / Double(n)) * 24)
                } else {
                    let fpp = a.pulseTicks > 0 ? Double(a.pulseTicks) / tpf : Double(bf) / Double(barP)
                    guard eF < fpp * Double(barP) else { outLock.reset(); continue }
                    cum = Double(a.pulse >= 0 ? a.pulse : a.bar * barP) + eF / fpp
                }
                let lp = Double(trimUnits * 6)
                cycle = Int(cum / lp)
                ideal = (cum - Double(cycle) * lp) / lp * Double(total)
            } else {
                // Verspäteter Anker: im nächsten Takt fortlaufend weiter (v1.20.44, R5-03).
                var e = eF, b = a.bar
                if e >= Double(bf) {
                    let k = Int(e / Double(bf))
                    guard k <= 1 else { outLock.reset(); continue }
                    b &+= k; e -= Double(k * bf)
                }
                ideal = Double((b % bars) * bf) + e; cycle = b / max(1, bars)
            }
            let chase = outLock.next(ideal: ideal, total: total)
            let tl = chase.pos
            // Durchlauf zum Lesepunkt, nicht zur Idealposition: am Umlauf kann einer kurz vor
            // dem anderen umschlagen (Pingpong, Zufall, R5-05).
            var cyc = cycle
            let q4 = Double(total) / 4
            if ideal < q4, Double(tl) > 3 * q4 { cyc -= 1 } else if ideal > 3 * q4, Double(tl) < q4 { cyc += 1 }
            // Abspielart: Zeitposition → Leseposition (v1.20.30). Durchlauf aus dem Taktzähler.
            let m0 = mode == .forward ? (pos: tl, gain: Float(1))
                : LoopPlayMap.map(pos: tl, total: total, cycle: cyc, mode: mode,
                                  sliceFrames: sliceFrames, amount: amount, seed: playSeed)
            // Verkürzt: Naht am Loop-Ende ein-/ausblenden (Material läuft dort meist weiter).
            let m = trimmed ? (pos: m0.pos, gain: m0.gain * LoopPlayMap.envelope(tl, len: total)) : m0
            let pos = granularOn ? tl : m.pos, mg = m.gain
            var (sl, sr): (Float, Float) = granularOn
                ? dsp.granular(st, tl: tl, total: total, grainFrames: grainFrames, spread: amount, seed: playSeed)
                : (st.left[pos], st.right[pos])
            // Bruchteil (Gangabweichung wird gelesen, nicht gesprungen; v1.20.41 vorwärts, v1.20.44
            // alle Abspielarten, R5-05): Nachbar ist die Leseposition des nächsten Zeitframes. Nur
            // wenn sie anschließt (±1, auch rückwärts); an Stückgrenzen wird ganzzahlig gelesen.
            if !granularOn, chase.frac > 0 {
                let q: Int
                if mode == .forward {
                    q = pos + 1 == total ? 0 : pos + 1
                } else {
                    let t1 = tl + 1 == total ? 0 : tl + 1
                    let c1 = t1 == 0 ? cyc + 1 : cyc
                    let n1 = LoopPlayMap.map(pos: t1, total: total, cycle: c1, mode: mode,
                                             sliceFrames: sliceFrames, amount: amount, seed: playSeed).pos
                    q = abs(n1 - pos) == 1 ? n1 : pos
                }
                if q != pos { sl += (st.left[q] - sl) * chase.frac; sr += (st.right[q] - sr) * chase.frac }
            }
            if let x = xfade {                  // Einblenden gegen die ausblendende Echtzeitdehnung
                guard f >= x.at else { continue }
                let g = min(1, Float(x.done + f - x.at) / Float(Self.fadeFrames)) * mg
                l[f] += sl * g; r[f] += sr * g
            } else if exactFade > 0 {           // Übergang aus der Zeitdehnung
                let g = Float(Self.fadeFrames - exactFade) / Float(Self.fadeFrames) * mg; exactFade -= 1
                l[f] += sl * g; r[f] += sr * g
            } else if mg < 1 {
                l[f] += sl * mg; r[f] += sr * mg
            } else {
                l[f] += sl; r[f] += sr
            }
            last = pos
        }
        if outLock.slips != 0 {
            driftSlipsA.wrappingIncrement(by: outLock.slips, ordering: .relaxed); outLock.slips = 0
        }
        return last
    }

    /// Kürzeste verkürzte Länge (Frames), damit die Nahtblende Platz hat.
    static let trimMinFrames = 256

    /// Gespielte Länge in Frames dieses Speichers: verkürzt `units` Sechzehntel des Materials
    /// (gedehnte Vorberechnung: ihre Sechzehntel), sonst alles.
    @inline(__always)
    private func playLength(_ st: AudioLoopStorage, units: Int) -> Int {
        guard units > 0 else { return st.frames }
        let n = Int((Double(units) * st.sixteenthFrames).rounded())
        return n >= st.frames ? st.frames : min(st.frames, max(Self.trimMinFrames, n))
    }

    #if DEBUG
    var _liveGrains: Int { dsp._liveGrains }
    #endif

    @inline(__always)
    private func realtimeStretch(_ st: AudioLoopStorage, ratio: Double, host: UInt64, frames n: Int,
                                 tpfActual: Double, since: UInt64, until: UInt64,
                                 l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>) -> Int {
        if prerenderedA.load(ordering: .relaxed) { prerenderedA.store(false, ordering: .relaxed) }
        exactSource = 0
        xfadeDone = -1
        return renderStretched(st, ratio: ratio, host: host, frames: n, tpfActual: tpfActual,
                               since: since, until: until, l: l, r: r)
    }

    /// Vorberechnung abspielen (samplegenau). Lief bis eben die Echtzeitdehnung, wird erst auf
    /// der nächsten Taktgrenze getauscht (auch auf Frame 0 eines Blocks, Codex R15-03): ab dort
    /// blenden beide Wege gegenläufig über 128 Frames, auch über Blockgrenzen (R15-01).
    private func renderPrerendered(_ p: AudioLoopStorage, st: AudioLoopStorage, ratio: Double, w: BarClock.Window,
                                   host: UInt64, frames n: Int, tpf: Double, tpfActual: Double,
                                   since: UInt64, until: UInt64,
                                   l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>) -> Int {
        let xf: (at: Int, done: Int)
        if xfadeDone >= 0 {
            xf = (0, xfadeDone)                               // Überblendung läuft weiter
        } else if stWasActive {
            // Jüngster Anker bis zum letzten Frame; liegt er in diesem Block, ist er die Grenze.
            let end = host &+ UInt64(Double(n) * tpfActual)
            let a = w.anchor(at: end &- 1)
            guard a.isValid, a.host >= host, a.host < end else {
                return renderStretched(st, ratio: ratio, host: host, frames: n, tpfActual: tpfActual,
                                       since: since, until: until, l: l, r: r)
            }
            let at = min(n - 1, max(0, Int((Double(a.host &- host) / tpfActual).rounded(.up))))
            xf = (at, 0)
            swapHostA.store(a.host, ordering: .relaxed)
        } else {
            if !prerenderedA.load(ordering: .relaxed) { prerenderedA.store(true, ordering: .relaxed) }
            return renderExact(p, w: w, host: host, frames: n, tpf: tpf, tpfActual: tpfActual,
                               since: since, until: until, l: l, r: r)
        }
        _ = renderStretched(st, ratio: ratio, host: host, frames: n, tpfActual: tpfActual,
                            since: since, until: until, fadeOutAt: xf.at, fadeOutDone: xf.done, l: l, r: r)
        let last = renderExact(p, w: w, host: host, frames: n, tpf: tpf, tpfActual: tpfActual,
                               since: since, until: until, xfade: xf, l: l, r: r)
        let progressed = xf.done + (n - xf.at)
        if progressed >= Self.fadeFrames {
            xfadeDone = -1; exactFade = 0
            stWasActive = false; stCursor = -1
            stretchingA.store(false, ordering: .relaxed)
            if !prerenderedA.load(ordering: .relaxed) { prerenderedA.store(true, ordering: .relaxed) }
        } else {
            xfadeDone = progressed
        }
        return last
    }

    // MARK: Zeitdehnung (v1.18.13)

    /// Verhältnis Material- zu Ausgabeframes, wenn ein Takt jetzt anders lang ist als im
    /// Material; nil = samplegenauer Weg (gleiche Länge, Transport steht, kein Stretcher).
    @inline(__always)
    private func stretchRatio(_ st: AudioLoopStorage, host: UInt64, sampleRate: Double) -> (Double, Double)? {
        stretchOutOfRange = false
        guard let m = musical, stretcher != nil else { return nil }
        let s = m.state(at: host)
        guard s.moving, s.tempo > 0 else { return nil }
        // Taktart des Abschnitts (v1.18.23); verkürzt (feste Länge, v1.20.38): Taktart des
        // Materials — gedehnt wird dann nur nach Tempo, nicht nach Taktart.
        let q = bp.units > 0 || st.meter != nil ? Double(st.sixteenthsPerBar) / 4 : s.quartersPerBar
        let barNow = q * 60 / s.tempo * sampleRate
        guard abs(barNow - Double(st.barFrames)) > 0.5 else { return nil }
        let ratio = Double(st.barFrames) / barNow
        guard Self.stretchRatioRange.contains(ratio) else { stretchOutOfRange = true; return nil }
        return (ratio, barNow)
    }

    /// Taktlänge in Frames, die eine Vorberechnung für Tempo `bpm` und `quartersPerBar` hat;
    /// nil, wenn keine Dehnung nötig oder sie außerhalb des Bereichs liegt (Main).
    static func prerenderBarFrames(_ st: AudioLoopStorage, bpm: Double, quartersPerBar: Double) -> Int? {
        guard bpm > 0, quartersPerBar > 0 else { return nil }
        let barNow = (st.meter?.quarters ?? quartersPerBar) * 60 / bpm * st.sampleRate
        guard abs(barNow - Double(st.barFrames)) > 0.5,
              stretchRatioRange.contains(Double(st.barFrames) / barNow) else { return nil }
        return Int(barNow.rounded())
    }

    /// Gedehnte Kopie von `st` mit `barFrames` je Takt (Hintergrund, allokiert). nil bei
    /// ungültigen Werten oder Budget.
    static func makePrerender(_ st: AudioLoopStorage, barFrames: Int) -> AudioLoopStorage? {
        guard barFrames > 0 else { return nil }
        let outFrames = barFrames * st.bars
        // Spitzenbedarf außer dem Ergebnis (Codex R15-02): Swift-Arbeitspuffer 2 × 4 B je Frame
        // und C++-Dreifachpuffer 2 Kanäle × 3 × 4 B je Frame, je Quelle und Ziel (ohne temporäre
        // Kopiervorlagen, s. LoopStretch.cpp); dazu die Bibliothek: STFT-Puffer je Kanal in
        // Blockgröße (120 ms). Gemessen (phys_footprint, 120-s-Loop, v1.18.19): Spitze 432,0 MiB
        // bei 32 B × Frames + Ergebnis + 8 MB = 431,9 MiB — Reserve deshalb 16 MB.
        let scratch = 32 * (st.frames + outFrames) + (16 << 20)
        guard AudioLoopStorage.reserve(bytes: scratch) else { return nil }
        defer { AudioLoopStorage.release(bytes: scratch) }
        guard AudioLoopStorage.fits(frames: outFrames),
              let out = AudioLoopStorage(bars: st.bars, sampleRate: st.sampleRate, bpm: st.recordedBPM,
                                         barFrames: barFrames, sixteenthsPerBar: st.sixteenthsPerBar, meter: st.meter) else { return nil }
        let inL = UnsafeMutablePointer<Float>.allocate(capacity: st.frames)
        let inR = UnsafeMutablePointer<Float>.allocate(capacity: st.frames)
        let oL = UnsafeMutablePointer<Float>.allocate(capacity: out.frames)
        let oR = UnsafeMutablePointer<Float>.allocate(capacity: out.frames)
        defer { inL.deallocate(); inR.deallocate(); oL.deallocate(); oR.deallocate() }
        st.left.read(into: inL, from: 0, count: st.frames); st.right.read(into: inR, from: 0, count: st.frames)
        var ins: [UnsafePointer<Float>?] = [UnsafePointer(inL), UnsafePointer(inR)]
        var outs: [UnsafeMutablePointer<Float>?] = [oL, oR]
        let ok = ins.withUnsafeMutableBufferPointer { i in outs.withUnsafeMutableBufferPointer { o in
            fof_stretch_render_loop(2, st.sampleRate, i.baseAddress, Int32(st.frames), o.baseAddress, Int32(out.frames))
        } }
        guard ok == 1 else { return nil }
        out.left.write(from: oL, at: 0, count: out.frames); out.right.write(from: oR, at: 0, count: out.frames)
        return out
    }

    /// Materialposition (Frames, 0 ..< frames) zur Host-Zeit `h`; nil, wenn der Transport steht.
    /// Absoluter Takt plus Phase im Takt des Abschnitts (v1.18.23, Codex KT-03) — nicht globale
    /// Viertel geteilt durch die jetzige Taktlänge, das liefe bei wechselnder Taktart falsch.
    @inline(__always)
    private func materialPosition(_ st: AudioLoopStorage, _ m: HostSync, at h: UInt64) -> (pos: Double, cycle: Int)? {
        if let meter = st.meter {
            var a = stretchAnchor
            // Der Endpunkt darf bereits im stummen Rest oder am nächsten Anker
            // liegen. Für die Steigung noch mit dem alten Tempo fortrechnen.
            if resetAtBar.load(ordering: .relaxed) { a.songPulse = meter.origin }
            let ticks = a.pulseTicks > 0 ? Double(a.pulseTicks) : Self.hostTicksPerSecond * 2.5 / st.recordedBPM
            return Self.position(a, at: h, ticks: ticks, meter: meter, reset: false, total: st.frames)
        }
        let s = m.state(at: h)
        guard s.moving else { return nil }
        // Verkürzt (v1.20.38): Viertel seit Start → Pulse, modulo feste Länge in Pulsen. Durchlauf
        // aus derselben Lage und Länge (Codex R3-07), wie in `renderExact`.
        let units = bp.units
        let len = playLength(st, units: units)
        if resetAtBar.load(ordering: .relaxed) {
            let x = (s.beat - s.barStart) / s.quartersPerBar * Double(st.barFrames)
            return x >= 0 && x < Double(len) ? (x, s.bar) : nil
        }
        if len < st.frames {
            let lp = Double(units * 6), pulses = max(0, s.beat * 24)
            let c = (pulses / lp).rounded(.down)
            let ph = pulses - c * lp
            return (min(ph / lp * Double(len), Double(len) - 1e-6), Int(c))
        }
        let phase = min(1, max(0, (s.beat - s.barStart) / s.quartersPerBar))
        let barIdx = ((s.bar % st.bars) + st.bars) % st.bars
        let p = (Double(barIdx) + phase) * Double(st.barFrames)
        return (min(p, Double(st.frames) - 1e-6), max(0, s.bar) / max(1, st.bars))
    }

    /// Kopiert `count` Materialframes ab `start` (mit Umlauf) in den Eingangspuffer.
    @inline(__always)
    private func gather(_ st: AudioLoopStorage, from start0: Int, count: Int) {
        let total = playLength(st, units: bp.units)
        let mode = bp.mode
        // Grenze am Kopierhelfer (zweite Sicherung; der Blockstand verhindert die Ursache).
        guard total > 0, count > 0 else { return }
        let start = start0 >= 0 && start0 < total ? start0 : ((start0 % total) + total) % total
        if mode != .forward && mode != .granular && mode != .steps {
            // Abspielart auch in der Echtzeitdehnung (v1.20.35, Stephan: Modi „funktionieren
            // nicht mehr“ — der Loop lief gedehnt): Eingang des Stretchers über dieselbe Abbildung;
            // Durchlauf aus dem Host-Takt, +1 hinter dem Umlauf.
            let sf = max(1, Int(st.sixteenthFrames * Double(bp.slice)))
            let amount = bp.amount
            for i in 0..<count {
                let raw = start + i
                let t = raw % total
                let c = stCycle + raw / total
                let m = LoopPlayMap.map(pos: t, total: total, cycle: c, mode: mode, sliceFrames: sf,
                                        amount: amount, seed: playSeed)
                stInL[i] = st.left[m.pos] * m.gain; stInR[i] = st.right[m.pos] * m.gain
            }
            return
        }
        var src = start, i = 0
        while i < count {
            let run = min(count - i, total - src)
            for k in 0..<run { stInL[i + k] = st.left[src + k]; stInR[i + k] = st.right[src + k] }
            i += run; src = 0
        }
    }

    /// Durchlauf des Stretcher-Cursors (Abspielarten in der Echtzeitdehnung).
    private var stCycle = 0

    /// Abspielparameter eines Renderblocks (v1.20.39, Codex R3-01): einmal je Block aus den
    /// Atomics gelesen; alle Helfer verwenden genau diesen Stand. Main kann zwischen zwei Loads
    /// veröffentlichen — getrennte Loads ergaben sonst z. B. Cursor alter Länge gegen neue Länge.
    private struct BlockParams {
        var mode: LoopPlayMode = .forward
        var units = 0
        var slice = 1
        var amount: Float = 0
    }
    private var bp = BlockParams()

    /// Granular ohne Stretcher (v1.20.35): Körner lesen das Material im Originaltempo an der
    /// Stelle, die der Host-Takt vorgibt — Granular dehnt von selbst.
    private func renderGranularTimeline(_ st: AudioLoopStorage, host: UInt64, frames n: Int, tpfActual: Double,
                                        since: UInt64, until: UInt64,
                                        l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>) -> Int {
        guard let m = musical else { return -1 }
        let total = playLength(st, units: bp.units)
        let end = host &+ UInt64(Double(n) * tpfActual)
        guard total > 0, end > since, host < until,
              let q0 = materialPosition(st, m, at: host), let q1 = materialPosition(st, m, at: end) else { return -1 }
        let p0 = q0.pos
        var d = q1.pos - p0
        if d < 0 { d += Double(total) }
        let amount = bp.amount
        let gf = Int(LoopPlaySettings.grainMs(bp.slice) / 1000 * st.sampleRate)
        for f in 0..<n {
            let h = host &+ UInt64(Double(f) * tpfActual)
            guard h >= since, h < until else { continue }
            let tl = Int(p0 + d * Double(f) / Double(n)) % total
            let (sl, sr) = dsp.granular(st, tl: tl, total: total, grainFrames: gf, spread: amount, seed: playSeed)
            l[f] += sl; r[f] += sr
        }
        return Int(p0)
    }

    /// Ein Block über den Stretcher. Rückgabe: Materialposition am Blockbeginn (Anzeige).
    private func renderStretched(_ st: AudioLoopStorage, ratio: Double, host: UInt64, frames n: Int,
                                 tpfActual: Double, since: UInt64, until: UInt64,
                                 fadeOutAt: Int = .max, fadeOutDone: Int = 0,
                                 l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>) -> Int {
        guard let m = musical, let s = stretcher else { return -1 }
        let total = playLength(st, units: bp.units)
        let end = host &+ UInt64(Double(n) * tpfActual)
        // Spur stumm bzw. außerhalb ihres Fensters: still, beim Wiedereinsetzen neu aufsetzen.
        guard end > since, host < until, total > 0 else { stCursor = -1; stWasActive = false; return -1 }
        guard let q0 = materialPosition(st, m, at: host),
              let q1 = materialPosition(st, m, at: end) else {
            stCursor = -1; stWasActive = false; return -1
        }
        let p0 = q0.pos, p1 = q1.pos
        // Ausgabe zur Zeit t zeigt das Material bei Cursor(t) − Latenz (gemessen, v1.18.13).
        let latency = Double(fof_stretch_input_latency(s)) + Double(fof_stretch_output_latency(s)) * ratio
        let totalD = Double(total)
        func ahead(_ target: Double, of cursor: Int) -> Double {
            var d = (target - Double(cursor)).truncatingRemainder(dividingBy: totalD)
            if d > totalD / 2 { d -= totalD } else if d <= -totalD / 2 { d += totalD }
            return d
        }
        let target = p1 + latency
        let maxFeed = Self.stretchInCapacity - Self.stretchBlock
        var k = -1
        if stCursor >= 0, stCursor < total {
            let d = ahead(target, of: stCursor).rounded()
            if d >= 0, d <= Double(min(maxFeed, 4 * n + 256)) { k = Int(d) }
        }
        if k < 0 {
            // Neu aufsetzen (Start, Sprung, neues Material): die Ausgabe beginnt bei p0.
            let len = min(Int(fof_stretch_output_seek_length(s, ratio)), maxFeed)
            let start = min(total - 1, Int(p0))
            stCycle = q0.cycle
            gather(st, from: start, count: len)
            fof_stretch_output_seek(s, stInPtrs, Int32(len))
            stCycle += (start + len) / total        // Seek über die Loopgrenze (Codex R2-05)
            stCursor = (start + len) % total
            stretchSeeksA.wrappingIncrement(ordering: .relaxed)
            stFade = Self.fadeFrames
            k = max(0, min(maxFeed, Int(ahead(target, of: stCursor).rounded())))
        }
        gather(st, from: stCursor, count: k)
        fof_stretch_process(s, stInPtrs, Int32(k), stOutPtrs, Int32(n))
        stCycle += (stCursor + k) / total
        stCursor = (stCursor + k) % total
        for f in 0..<n {
            let h = host &+ UInt64(Double(f) * tpfActual)
            guard h >= since, h < until else { continue }
            var g: Float = 1
            if stFade > 0 { g = Float(Self.fadeFrames - stFade) / Float(Self.fadeFrames); stFade -= 1 }
            // Ausblenden beim Tausch auf die Vorberechnung: Gegenstück zu `renderExact(xfade:)`.
            if f >= fadeOutAt {
                g *= max(0, 1 - Float(fadeOutDone + f - fadeOutAt) / Float(Self.fadeFrames))
            }
            l[f] += stOutL[f] * g; r[f] += stOutR[f] * g
        }
        if !stWasActive { stWasActive = true; stretchingA.store(true, ordering: .relaxed) }
        outLock.reset()
        return Int(p0)
    }

    // MARK: - Audio: Eingang

    /// Nimmt einen Eingangsblock entgegen (`channels` = Kanalzeiger des Geräts, nicht
    /// verschachtelt, beliebige Länge). `host` = Host-Zeit des ersten Frames. RT-sicher.
    func consumeInput(host: UInt64, frames: Int, sampleRate: Double, rateScalar: Double = 1,
                      discontinuity: Bool = false,
                      channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>, channelCount: Int) {
        // Geräteuhr setzt neu an (v1.20.44, R5-02): nicht über die Lücke interpolieren.
        if discontinuity { recPrevX = -1; inClockResetsA.wrappingIncrement(ordering: .relaxed) }
        let occ = occupancy.load(ordering: .acquiring)
        if occ != seenOccupancyIn {
            seenOccupancyIn = occ
            rtState = .idle; lastBar = -1; gate.reset(); recPrevX = -1
        }
        inTicksPerFrame = Self.ticksPerFrame(max(sampleRate, 1), rateScalar: rateScalar)
        inFramesA.wrappingIncrement(by: frames, ordering: .relaxed)
        monitor.noteInputBlock(frames: frames, sampleRate: sampleRate)
        let tpf = inTicksPerFrame
        if probeStateA.load(ordering: .acquiring) == 2 {
            detectProbe(host: host, frames: frames, tpf: tpf, channels: channels, channelCount: channelCount)
        }
        var done = 0
        while done < frames {
            let n = min(frames - done, Self.maxFrames)
            inputBlock(host: host &+ UInt64(Double(done) * tpf), frames: n, offset: done,
                       sampleRate: sampleRate, channels: channels, channelCount: channelCount)
            done += n
        }
    }

    /// Sucht den Messklick (erster Frame über der Schwelle nach dem Senden).
    private func detectProbe(host: UInt64, frames: Int, tpf: Double,
                             channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>, channelCount: Int) {
        let ch = inputChannelA.load(ordering: .relaxed)
        guard ch < channelCount, let src = channels[ch] else { return }
        let sent = probeOutHostA.load(ordering: .relaxed)
        for f in 0..<frames where abs(src[f]) > Self.probeThreshold {
            let h = host &+ UInt64(Double(f) * tpf)
            guard h > sent else { continue }
            probeInHostA.store(h, ordering: .relaxed)
            probeStateA.store(3, ordering: .releasing)
            return
        }
    }

    private func inputBlock(host: UInt64, frames n: Int, offset: Int, sampleRate: Double,
                            channels: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>, channelCount: Int) {
        let req = recordRequested.load(ordering: .acquiring)
        let monitoring = monitorFlag.load(ordering: .relaxed)
        // Zustand nach Wunsch fortschreiben (Beginn/Ende selbst erst an Takt-/Loopgrenzen).
        switch (rtState, req) {
        case (.idle, true):      rtState = .armed; lastBar = -1; armReplanned = false
        case (.armed, false):    rtState = .idle
        case (.recording, false): rtState = .finishing
        case (.finishing, true): rtState = .recording
        default: break
        }
        defer { stateA.store(rtState.rawValue, ordering: .releasing) }
        guard monitoring || rtState != .idle else { return }

        // Kanäle wählen: Mono → beide Seiten gleich.
        let ch = inputChannelA.load(ordering: .relaxed)
        guard ch < channelCount, let src = channels[ch] else { return }
        inL.update(from: src + offset, count: n)
        let stereo = stereoFlag.load(ordering: .relaxed) && ch + 1 < channelCount && channels[ch + 1] != nil
        if stereo { inR.update(from: channels[ch + 1]! + offset, count: n) }
        gate.process(inL, stereo ? inR : inL, frames: n, sampleRate: sampleRate, inputGate.values())
        if !stereo { inR.update(from: inL, count: n) }

        var peak: Float = 0
        for f in 0..<n { peak = max(peak, abs(inL[f]), abs(inR[f])) }
        if peak > Float(bitPattern: inputPeakBits.load(ordering: .relaxed)) {
            inputPeakBits.store(peak.bitPattern, ordering: .relaxed)
        }
        // Belegung inzwischen gewechselt (Main): nichts mehr in Ring oder Speicher.
        guard occupancy.load(ordering: .acquiring) == seenOccupancyIn else { return }
        if monitoring { self.monitor.write(l: inL, r: inR, frames: n) }
        guard rtState != .idle else { return }
        record(host: host, frames: n, sampleRate: sampleRate)
    }

    private func record(host: UInt64, frames n: Int, sampleRate: Double) {
        #if DEBUG
        if let pause = _inputPausePoint { _inputPausePoint = nil; pause() }
        #endif
        defer { hazardIn.store(0, ordering: .releasing) }
        guard let u = acquire(hazardIn) else { rtState = .idle; return }
        u._withUnsafeGuaranteedRef { st in
            // Speicher einer anderen Belegung (Main hat zwischen Epochen-Lesen und Erwerb
            // gewechselt): nicht schreiben; der nächste Block setzt den Zustand zurück.
            guard st.boundOccupancy.load(ordering: .relaxed) == seenOccupancyIn else {
                rtState = .idle; lastBar = -1; return
            }
            record(st, host: host, frames: n, sampleRate: sampleRate)
        }
    }

    private func record(_ st: AudioLoopStorage, host: UInt64, frames n: Int, sampleRate: Double) {
        guard abs(sampleRate - st.sampleRate) < 1 else {
            // Abweichende Eingangsrate: ein laufender Take endet als Schritt (R9-02), sonst aus.
            rateMismatchA.store(true, ordering: .relaxed)
            if rtState == .recording || rtState == .finishing {
                if st.captureUnit != 0 { closeInterruptedMeter(st) }
                finishRecording()
            } else { rtState = .idle }
            return
        }
        let tpf = Self.hostTicksPerSecond / sampleRate        // Materialraster (nominal)
        let tpfActual = inTicksPerFrame > 0 ? inTicksPerFrame : tpf   // Gerätetakt (T5)
        let lat = latencyTicks.load(ordering: .relaxed)
        let w = barClock.window()
        let blockStart = UInt64(max(0, Int64(bitPattern: host) - Int64(lat)))
        if w.unstable { recPrevX = -1; return }            // Sitzungswechsel im Gange (R9-02)
        if st.captureUnit != 0 || st.meter != nil {
            recordMeter(st, window: w, host: host, frames: n, latency: lat, tpf: tpf, actual: tpfActual)
            return
        }
        if w.isStopped(at: blockStart) {
            // Transport steht (oder Sitzungsende erreicht): laufende Aufnahme endet hier.
            if rtState == .recording || rtState == .finishing { finishRecording() }
            lastBar = -1; recPrevX = -1
            return
        }
        // Ein Take gehört zu seiner Transportsitzung (v1.20.49, Codex R8-05): neue Sitzung →
        // der alte Take endet, bevor ein Frame der neuen geschrieben wird.
        if rtState == .recording || rtState == .finishing, w.session != recSession {
            finishRecording(); recAbortsA.wrappingIncrement(ordering: .relaxed)
        }
        let bars = st.bars, bf = st.barFrames, total = st.frames, cf = AudioLoopStorage.chunkFrames
        // Vor jedem möglichen Schreiben sichtbar machen (Vorberechnung liest nebenher, R15-04).
        writeBeginsA.wrappingIncrement(ordering: .sequentiallyConsistent)
        // Kopierbudget je Block: so viele Abschnitte, wie ein zusammenhängender Block berühren
        // kann, plus Reserve für einen Takt-/Loopsprung. Darüber wird ausgelassen, nicht kopiert.
        // Kopier- und Schreibarbeit je Block begrenzt (Codex R5-07): im Regelfall ≈ eine Position
        // je Frame. Als Wert durchgereicht statt von lokalen Funktionen eingefangen (keine Boxen).
        var wb = RecordBudget(copy: n / cf + 3, write: 2 * n + Self.recordJumpFrames)
        let pin = punchInA.load(ordering: .acquiring), pout = punchOutA.load(ordering: .acquiring)
        // Schreiben nach Loop-Positionen (v1.20.41/44, „wie Logic“): jede ganze Position zwischen
        // der Lage des vorigen und dieses Eingangsframes bekommt genau einen Wert, linear aus den
        // beiden Eingangssamples gerechnet. Gangabweichung des Geräts ist so eine minimale
        // Umrechnung statt verdoppelter/ausgelassener Frames; ein echter Sprung (Aussetzer,
        // Fenster, Neuaufsetzen der Geräteuhr) setzt neu an und blendet ein.
        //
        // Durchlaufgrenze (v1.20.44, Codex R5-01): Positionen vor dem Taktbeginn gehören noch zum
        // alten Durchlauf (dessen Undo-Epoche und Ausblenden), erst danach wechselt der Zustand
        // (neuer Durchlauf, Ende, Beginn) und die Positionen ab dem Taktbeginn folgen.
        frames: for f in 0..<n {
            let hRaw = Int64(bitPattern: host &+ UInt64(Double(f) * tpfActual)) - Int64(lat)
            guard hRaw > 0 else { continue }
            let h = UInt64(hRaw)
            // Ende auf den Tritt (Schritt 3): ab hier nichts mehr, kurze Ausblende davor.
            outGain = 1
            if rtState == .recording || rtState == .finishing, pout != 0, pout >= recStartHost {
                if h >= pout { finishRecording(); break frames }
                let rem = Double(pout - h) / tpf
                if rem < Double(Self.fadeFrames) { outGain = Float(rem / Double(Self.fadeFrames)) }
            }
            let a = w.anchor(at: h)
            guard a.isValid else { recPrevX = -1; recGapFramesA.wrappingIncrement(ordering: .relaxed); continue }
            // Hinter dem Materialtakt, ohne dass der nächste Anker schon da ist (verspäteter Tick,
            // abweichende Taktlänge): fortlaufend im nächsten Takt weiterrechnen statt auslassen
            // (v1.20.44, Codex R5-03). Kommt der Anker, gleicht die Interpolation den Rest aus.
            var eF = Double(h &- a.host) / tpf
            var bar = a.bar
            // Ankerabweichung aus echten Hostzeiten aufeinanderfolgender Anker (Diagnose R6-04).
            if a.bar != recAnchorBar {
                if recAnchorBar >= 0, a.bar == recAnchorBar &+ 1, a.host > recAnchorHost {
                    let dev = Int(abs(Double(a.host - recAnchorHost) / tpf - Double(bf)).rounded())
                    if dev > recBarJumpMaxA.load(ordering: .relaxed) { recBarJumpMaxA.store(dev, ordering: .relaxed) }
                }
                recAnchorBar = a.bar; recAnchorHost = a.host
            }
            if eF >= Double(bf) {
                let k = Int(eF / Double(bf))
                guard k <= 1 else {
                    // Mehr als ein Takt ohne neuen Anker (Taktmarken fehlen): eine laufende
                    // Aufnahme endet hier sauber, statt unbegrenzt zu warten (v1.20.47, R7-06).
                    if rtState == .recording || rtState == .finishing {
                        finishRecording(); recAbortsA.wrappingIncrement(ordering: .relaxed); break frames
                    }
                    recPrevX = -1; recGapFramesA.wrappingIncrement(ordering: .relaxed); continue
                }
                // Zustandswechsel (Beginn, Durchlauf, Ende) nur am veröffentlichten Anker
                // (v1.20.46, Codex R6-04): liegt die Fortrechnung schon im nächsten Takt und wäre
                // dort ein Wechsel fällig, warten — nichts schreiben, Bezug behalten.
                if rtState == .armed || (bar &+ k) % bars == 0 {
                    recHeldFramesA.wrappingIncrement(ordering: .relaxed); continue
                }
                bar &+= k; eF -= Double(k * bf)
            }
            let prevBar = lastBar
            let crossed = lastBar >= 0 && bar != lastBar
            // Rücksprung des Takts (neue Sitzung, Neuverankerung): laufende Aufnahme endet.
            if crossed, bar < prevBar, rtState == .recording || rtState == .finishing {
                finishRecording(); recAbortsA.wrappingIncrement(ordering: .relaxed); break frames
            }
            // Loopgrenze auch dann, wenn ein Anker übersprungen wurde (Takt 3 → 5 bei 4 Takten).
            let passCrossed = crossed && bar / bars != prevBar / bars
            lastBar = bar
            // Absolute Lage in Materialframes (Takt im Loop × Taktlänge + Abstand).
            let x = Double((bar % bars) * bf) + eF
            let cl = inL[f], cr = inR[f]
            if rtState == .idle { break frames }
            // Lage relativ zum vorigen Frame, über das Loopende hinweg fortlaufend.
            var d = recPrevX < 0 ? -1 : x - recPrevX
            if d < -Double(total) / 2 { d += Double(total) }
            let valid = recPrevX >= 0 && d > 0 && d < Double(Self.recordJumpFrames)
            let x0 = recPrevX, xu = recPrevX + d
            let first = valid ? Int(x0.rounded(.down)) + 1 : 0
            let last = valid ? Int(xu.rounded(.down)) : -1
            // Taktbeginn in derselben fortlaufenden Lage (nur bei Taktwechsel).
            let barStart = crossed ? Int((xu - eF).rounded(.up)) : Int.max
            // 1. Rest des laufenden Durchlaufs (vor dem Taktbeginn).
            if valid, rtState == .recording || rtState == .finishing {
                recSpan(st, first, min(last, barStart - 1), x0, d, recPrevL, recPrevR, cl, cr, &wb)
            }
            // 2. Zustandswechsel am Taktbeginn.
            var startsHere = false
            switch rtState {
            case .idle:
                break frames
            case .armed:
                // Mit Tritt nur ab der Trittzeit, nie schon am Taktwechsel davor (Codex 172-4). Liegt das Ende schon
                // zurück (Main war beschäftigt), nichts aufnehmen (Codex 172-3).
                if pin != 0, pout > pin, h >= pout { finishRecording(); break frames }
                if pin != 0 ? h >= pin : crossed {                // Beginn auf der Taktgrenze bzw. auf den Tritt
                    rtState = .recording; fadeCount = 0; recStartHost = pin != 0 ? pin : h
                    undoAvailableA.store(false, ordering: .releasing)   // die Undo-Kopie wird jetzt überschrieben
                    recSession = w.session; takeWrote = false
                    beginPass()
                    startsHere = true
                }
            case .recording, .finishing:
                if passCrossed {                                    // Loop beginnt von vorn
                    if rtState == .finishing { finishRecording(); break frames }
                    beginPass()
                }
            }
            // 3. Ab dem Taktbeginn (bzw. ohne Taktwechsel nichts mehr) im neuen Zustand.
            if rtState == .recording || rtState == .finishing {
                if valid {
                    if crossed { recSpan(st, max(first, barStart), last, x0, d, recPrevL, recPrevR, cl, cr, &wb) }
                } else if recPrevX >= 0 && d > -Double(Self.recordJumpFrames) && d <= 0 {
                    // Rückschritt (Zittern < 1 Frame, oder ein Taktanker kam einige Frames später
                    // als die fortlaufende Lage): nichts schreiben, Lage halten, bis der Eingang sie
                    // wieder überholt — kein Doppeln, keine Lücke, kein Einblenden (v1.20.44, R5-03).
                    if d <= -1 { recHeldFramesA.wrappingIncrement(ordering: .relaxed) }
                } else {
                    // Neu ansetzen (Beginn ohne Vorgänger, Sprung): diese Position, einblenden.
                    if recPrevX >= 0, !startsHere { recResyncsA.wrappingIncrement(ordering: .relaxed); fadeCount = 0 }
                    recPut(st, Int(x.rounded(.down)), cl, cr, &wb)
                }
            }
            // Lage und Sample nur gemeinsam fortschreiben: beim Halten bleibt das Paar des
            // letzten geschriebenen Frames stehen (Codex R6-04).
            if valid || recPrevX < 0 || d <= -Double(Self.recordJumpFrames) || d >= Double(Self.recordJumpFrames) {
                recPrevX = x; recPrevL = cl; recPrevR = cr
            }
        }
        if wb.wrote {
            if !hasMaterialA.load(ordering: .relaxed) { hasMaterialA.store(true, ordering: .relaxed) }
            materialSerial.wrappingIncrement(ordering: .relaxed)
        }
    }

    /// Pedalzeiten liegen bereits in der Klangzeit. Die Latenz wird am
    /// Eingangsframe abgezogen, daher hier kein zweites Mal verschieben.
    static func boundary(_ time: UInt64, anchor a: BarClock.Anchor, ticks: Double, grid: Int) -> Int {
        let start = a.pulse >= 0 ? a.pulse : a.bar * a.barPulses
        let delta = Double(Int64(bitPattern: time &- a.host))
        return start + Int((delta / (ticks * Double(grid))).rounded(.up)) * grid
    }

    private func closeInterruptedMeter(_ st: AudioLoopStorage) {
        if st.pending {
            let unit = st.captureUnit
            let beatFrames = st.sampleRate * 240 / (Double(unit) * st.recordedBPM)
            let beats = max(1, min(takeLimit, Int((max(0, recPrevX) / beatFrames).rounded(.up))))
            let m = LoopMeter(beats: beats, unit: unit, origin: takeOrigin % (beats * (96 / unit)))
            st.publishMeter(m, count: Int((Double(beats) * beatFrames).rounded()), audible: 0)
        }
        st.audibleFrom.store(0, ordering: .relaxed)
    }

    private func recordMeter(_ st: AudioLoopStorage, window w: BarClock.Window, host: UInt64,
                             frames n: Int, latency: Int, tpf: Double, actual: Double) {
        let pin = punchInA.load(ordering: .acquiring), pout = punchOutA.load(ordering: .acquiring)
        let reset = resetAtBar.load(ordering: .relaxed)
        let nominal = Self.hostTicksPerSecond * 2.5 / st.recordedBPM
        let unit = max(1, st.captureUnit), grid = 96 / unit
        let beatFrames = nominal * Double(grid) / tpf
        var budget = RecordBudget(copy: n / AudioLoopStorage.chunkFrames + 3, write: 2 * n + Self.recordJumpFrames)
        writeBeginsA.wrappingIncrement(ordering: .sequentiallyConsistent)
        defer {
            if budget.wrote {
                hasMaterialA.store(true, ordering: .releasing)
                materialSerial.wrappingIncrement(ordering: .relaxed)
            }
        }
        for f in 0..<n {
            let h = UInt64(max(0, Int64(bitPattern: host &+ UInt64(Double(f) * actual)) - Int64(latency)))
            if rtState != .armed && (w.isStopped(at: h) || w.session != recSession) {
                closeInterruptedMeter(st)
                finishRecording(); break
            }
            // Scharf, aber Stopp oder neue Sitzung (v1.20.479): den Startpunkt in der neuen Sitzung neu bestimmen,
            // wie der Taktpfad (`lastBar = -1` beim Stopp); sonst wartet die Aufnahme auf den alten Puls.
            if rtState == .armed, lastBar >= 0, w.isStopped(at: h) || w.session != recSession { lastBar = -1; armReplanned = true }
            let a = w.anchor(at: h)
            guard a.isValid else { continue }
            let ticks = a.pulseTicks > 0 ? Double(a.pulseTicks) : nominal
            let base = a.pulse >= 0 ? a.pulse : a.bar * a.barPulses
            let offset = Double(h - a.host) / ticks
            if offset >= Double(a.barPulses * 2) {
                if rtState != .armed {
                    closeInterruptedMeter(st); finishRecording()
                    recAbortsA.wrappingIncrement(ordering: .relaxed)
                    break
                }
                recGapFramesA.wrappingIncrement(ordering: .relaxed)
                continue
            }
            let pulse = Double(base) + offset
            if rtState == .armed {
                let first = st.pending
                // „An der Eins neu“ spielt Frame 0 auf der Eins: dann beginnt auch die spontane Aufnahme dort (v1.20.479).
                let step = first && st.planned == nil && !reset ? grid : a.barPulses
                if lastBar < 0 {
                    // Ein Tritt aus einer früheren Sitzung zählt nicht; dann ab jetzt (v1.20.479).
                    let tap = pin != 0 && !armReplanned ? pin : h
                    takeStartPulse = Self.boundary(tap, anchor: a, ticks: ticks, grid: step)
                    // Ein Tritt vor dem ersten Anker beginnt auf der ersten Eins.
                    takeStartPulse = max(0, takeStartPulse)
                    lastBar = a.bar; recSession = w.session
                }
                if first || pin == 0 {
                    guard pulse >= Double(takeStartPulse) else { continue }
                } else {
                    if pout > pin && h >= pout { finishRecording(); break }
                    guard h >= pin else { continue }
                }
                firstMeterTake = first
                takeOrigin = max(0, (a.songPulse >= 0 ? a.songPulse : base) + takeStartPulse - base)
                takeLimit = st.planned.map { $0.beats * $0.repeats }
                    ?? min(2400, max(1, Int((Double(st.frames) + 0.49) / beatFrames)))
                rtState = .recording; recSession = w.session; recPrevX = -1
                fadeCount = 0; takeWrote = false
                undoAvailableA.store(false, ordering: .releasing)
                beginPass()
            }
            outGain = 1
            let x: Double
            if firstMeterTake {
                let elapsed = pulse - Double(takeStartPulse)
                if st.pending && (st.planned != nil || pout != 0 || rtState == .finishing
                    || elapsed >= Double((takeLimit - 1) * grid)) {
                    if st.planned == nil && (pout != 0 || rtState == .finishing) {
                        let stop = Self.boundary(pout == 0 ? h : pout, anchor: a, ticks: ticks, grid: grid)
                        takeLimit = min(takeLimit, max(1, (stop - takeStartPulse) / grid))
                    }
                    var m = st.planned ?? LoopMeter(beats: takeLimit, unit: unit)
                    m.origin = takeOrigin % m.pulses
                    let remaining = max(0, Double(m.pulses) - elapsed)
                    st.publishMeter(m, count: Int((Double(takeLimit) * beatFrames).rounded()),
                                    audible: h &+ UInt64((remaining * ticks).rounded()))
                }
                x = elapsed * nominal / tpf
                if elapsed >= Double(takeLimit * grid) || x >= Double(st.frames) {
                    st.audibleFrom.store(0, ordering: .relaxed)
                    finishRecording(); break
                }
                outGain = min(1, Float(Double(st.frames) - x) / Float(Self.fadeFrames))
            } else {
                if pout != 0 {
                    if h >= pout { finishRecording(); break }
                    outGain = min(1, Float(Double(pout - h) / tpf) / Float(Self.fadeFrames))
                }
                guard let m = st.meter else { finishRecording(); break }
                guard let point = Self.position(a, at: h, ticks: ticks, meter: m, reset: reset, total: st.frames)
                else {
                    if rtState == .finishing { finishRecording(); break }
                    recPrevX = -1; continue
                }
                if takeCycle != point.cycle && passWrote {
                    if rtState == .finishing { finishRecording(); break }
                    beginPass(); recPrevX = -1
                }
                takeCycle = point.cycle
                x = point.pos
            }
            let d = x - recPrevX
            if recPrevX >= 0 && d <= 0 && d > -Double(Self.recordJumpFrames) { continue }
            if recPrevX >= 0 && d > 0 && d < Double(Self.recordJumpFrames) {
                recSpan(st, Int(recPrevX) + 1, Int(x), recPrevX, d, recPrevL, recPrevR, inL[f], inR[f], &budget)
            } else {
                recPut(st, Int(x), inL[f], inR[f], &budget)
            }
            recPrevX = x; recPrevL = inL[f]; recPrevR = inR[f]
        }
    }

    struct RecordBudget { var copy: Int; var write: Int; var wrote = false }

    /// Eine Loop-Position schreiben: Undo-Abschnitt sichern (Epoche des laufenden Durchlaufs),
    /// Ein-/Ausblenden, addieren. Eingangs-Render.
    @inline(__always)
    private func recPut(_ st: AudioLoopStorage, _ p: Int, _ vl: Float, _ vr: Float, _ b: inout RecordBudget) {
        guard b.write > 0 else { skippedFramesA.wrappingIncrement(ordering: .relaxed); return }
        b.write -= 1
        let total = st.frames, cf = AudioLoopStorage.chunkFrames
        let pos = ((p % total) + total) % total
        let chunk = pos / cf
        if st.chunkPass(chunk) != passEpoch {
            guard b.copy > 0 else { skippedFramesA.wrappingIncrement(ordering: .relaxed); return }
            b.copy -= 1
            let a0 = chunk * cf
            let range = a0..<min(total, a0 + cf)
            st.undoLeft.copy(from: st.left, range: range)
            st.undoRight.copy(from: st.right, range: range)
            st.setChunkPass(chunk, passEpoch)
        }
        var g: Float = 1
        if fadeCount < Self.fadeFrames { g = Float(fadeCount) / Float(Self.fadeFrames); fadeCount += 1 }
        g *= outGain
        if rtState == .finishing {
            let toEnd = total - pos
            if toEnd < Self.fadeFrames { g *= Float(toEnd) / Float(Self.fadeFrames) }
        }
        st.left[pos] += vl * g
        st.right[pos] += vr * g
        passWrote = true; takeWrote = true; b.wrote = true
    }

    /// Ganze Positionen a…b, linear zwischen (x0; l0,r0) und (x0+dx; l1,r1).
    @inline(__always)
    private func recSpan(_ st: AudioLoopStorage, _ a: Int, _ b: Int, _ x0: Double, _ dx: Double,
                         _ l0: Float, _ r0: Float, _ l1: Float, _ r1: Float, _ w: inout RecordBudget) {
        guard a <= b else { return }
        var p = a
        while p <= b {
            let t = Float((Double(p) - x0) / dx)
            recPut(st, p, l0 + (l1 - l0) * t, r0 + (r1 - r0) * t, &w)
            p += 1
        }
    }

    private func beginPass() {
        passEpoch &+= 1
        if passEpoch == 0 { passEpoch = 1 }   // 0 = „nie gesichert"
        passWrote = false
    }

    private func finishRecording() {
        undoPassA.store(passEpoch, ordering: .relaxed)
        undoAvailableA.store(passWrote, ordering: .releasing)
        // Take-Beleg nach dem ganzen Take, nicht nur dem letzten Durchlauf (Codex R8-05).
        if takeWrote { takeSerialA.wrappingIncrement(ordering: .releasing) }
        takeWrote = false
        // Wunsch zurücksetzen: sonst würde der nächste Block sofort wieder scharf schalten.
        recordRequested.store(false, ordering: .releasing)
        rtState = .idle
        lastBar = -1
        recPrevX = -1
    }

    #if DEBUG
    /// Test: läuft einmalig im Eingangs-Render zwischen Belegungsprüfung und Speichererwerb.
    var _inputPausePoint: (() -> Void)?
    /// Hält den Hazard des Ausgangs-Lesers während `body` (Test der Freigabe).
    func _withOutputHazardHeld(_ body: () -> Void) {
        _ = acquire(hazardOut)
        body()
        hazardOut.store(0, ordering: .releasing)
    }
    var _retiredCount: Int { retired.count }
    var _activeWindow: (UInt64, UInt64) { (activeSince.load(ordering: .relaxed), activeUntil.load(ordering: .relaxed)) }
    #endif
}

// MARK: - ChaseIndex (v1.20.41, „wie Logic“)

/// Wiedergabeposition, die der Idealposition aus der Hostzeit weich folgt. Liegt die Abweichung
/// innerhalb eines Frames, läuft sie ganzzahlig (+1 je Frame, samplegenau). Darüber hinaus
/// gleicht sie mit leicht veränderter Lesegeschwindigkeit aus (höchstens 0,1 %, Bruchteil wird
/// interpoliert) statt einen Frame zu springen oder zu wiederholen. Nur echte Sprünge (neuer
/// Anker, Fenster) setzen neu an.
struct ChaseIndex {
    private var p: Double = -1
    /// Neuansätze seit dem letzten Abholen (Diagnose).
    var slips = 0
    static let timeConstant: Double = 1000
    /// Höchstens 0,1 % schneller/langsamer (≈ 1,7 Cent) beim Aufholen; im Betrieb nur die
    /// tatsächliche Gangabweichung des Geräts (typisch 0,002–0,01 %).
    static let maxStep: Double = 0.001
    static let jumpFrames = 192

    mutating func reset() { p = -1 }

    @inline(__always)
    mutating func next(ideal: Double, total: Int) -> (pos: Int, frac: Float) {
        guard total > 0 else { return (0, 0) }
        let t = Double(total)
        func wrap(_ x: Double) -> Double { let m = x.truncatingRemainder(dividingBy: t); return m < 0 ? m + t : m }
        guard p >= 0 else { p = wrap(ideal.rounded(.down)); return (Int(p), 0) }
        var c = p + 1
        if c >= t { c -= t }
        var d = ideal - c
        if d >= t / 2 { d -= t } else if d < -t / 2 { d += t }
        let limit = Double(min(Self.jumpFrames, max(2, total / 4)))
        if abs(d) >= limit {
            slips += 1
            p = wrap(ideal.rounded(.down)); return (Int(p), 0)
        }
        if d >= 1 { c += min(Self.maxStep, (d - 1) / Self.timeConstant + 1e-6) }
        else if d < 0 { c -= min(Self.maxStep, -d / Self.timeConstant + 1e-6) }
        p = wrap(c)
        let i = min(total - 1, Int(p))
        return (i, Float(p - Double(i)))
    }
}
