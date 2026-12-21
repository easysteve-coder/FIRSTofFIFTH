import Foundation
import AVFoundation
import Atomics
import os

// MARK: - Schweres Instrument auf eigenem Rechenstrang (v1.20.226 Stufe 1, v1.20.228 Stufe 2, v1.20.229/230 Codex 13a/b)
//
// Konzept `Docs/KONZEPT_PARALLEL_RENDERN_2026-12-06.md`, Abstimmung 13, Review 13a. Eine Teil-Engine im Manual-Modus
// (.realtime) rechnet Instrument und Inserts auf einem eigenen Echtzeit-Strang, einen Block voraus:
//
//   Audio-Thread, Zyklus k:  pull(S_k) liest den Block für S_k (vom Strang in Zyklus k−1 gerechnet) und bestellt S_k+n.
//   Strang:                  nimmt die Bestellungen in Reihenfolge, rechnet, legt ab.
//
// Besitz (13a-01/02): ein fester Ring von Plätzen. Der Audio-Thread ist der einzige Besteller und der einzige Leser,
// er schreibt Aufträge nur in freie Plätze, immer am nächsten Index; der Strang arbeitet denselben Ring streng in
// Indexreihenfolge ab und fasst einen Platz nach „fertig“ nicht mehr an. Ein Platz wird nur vom Audio-Thread frei,
// und nur aus „fertig“. Damit gibt es keine Freigabe während eines Zugriffs und keine Überholung.
//
// Stromregel (13a-04, 13b-01/02/03/05): der Kern rechnet einen lückenlosen Strom fester Blocklänge (`periodFrames`) in
// Reihenfolge. Ein verspäteter Block ist nur verpasste Ausgabe (Stille, gezählt) — der DSP-Strom bleibt lückenlos. Jeder
// Bruch des Stroms legt den Kern dagegen endgültig still: Sprung vor oder zurück, andere Blocklänge, Wiederholung,
// Hostzeit weicht von der Vorhersage ab oder fehlt, Ring voll (Bestellung abgewiesen), Renderfehler, `invalidate` von
// Main. Danach gibt `pull` nur Stille aus und bestellt nichts; der Strang rechnet keinen noch offenen Auftrag mehr. Ein
// schon zugelassener Auftrag kann seine AU-Aufrufe noch beenden — sein Klang wird nie mehr gehört. Der Besitzer (Rack)
// sieht `brokenReason`, stoppt den Kern, schickt dem Instrument Not-Aus und baut neu auf oder spielt direkt weiter. Eine
// Neuaufnahme im selben Kern gibt es nicht, weil der AU- und Warteschlangenzustand nach einem Bruch unbestimmt ist.
//
// Echtzeitvertrag von `pull`: keine Allokation, kein Lock, kein Warten; Zustand des Stroms in festen Feldern.
//
// Lebensdauer (13a-03, 13b-04): Strang und Audio-Thread teilen `Core`; der Strang hält ihn stark. Beim Beenden stoppt der
// Strang die Teil-Engine selbst, löst Instrument und Inserts aus ihr und meldet erst danach „beendet“. `stop()` wartet höchstens `stopTimeout` und liefert true
// genau dann, wenn der Strang beendet und die Teil-Engine gestoppt ist — bei jeder Wiederholung. Erst dann darf ein
// Besitzer Instrument und Inserts wieder anderswo einhängen. Noch nicht im Rack eingebaut (Stufe 3).
//
// Zeit (13a-05, 13b): `Job.hostTime` ist der vorhergesagte Ausgabebeginn T des Blocks. Den Vertrag für den Einbau
// (Queue-Zyklusbeginn T − D + δ, Ereigniszeit Z − (D + A_u), HostSync T + δ + A_u) beschreibt ENGINEERING.

final class ParallelVoice: @unchecked Sendable {

    /// Auftrag für einen Block: Geräte-Sampleposition, vorhergesagter Ausgabebeginn (Hostzeit), Länge.
    struct Job: Equatable { var sampleTime: Int64; var hostTime: UInt64; var frames: Int }

    fileprivate enum Phase: Int { case free = 0, requested = 1, rendering = 2, ready = 3 }

    fileprivate final class Slot {
        let phase = ManagedAtomic<Int>(Phase.free.rawValue)
        var job = Job(sampleTime: -1, hostTime: 0, frames: 0)
        /// Vom Strang vor `ready` geschrieben: gerechnet und fehlerfrei; false = verworfen (alte Epoche) oder Fehler.
        var ok = false
        var failed = false
        var requestedAt: UInt64 = 0
        let left: UnsafeMutablePointer<Float>
        let right: UnsafeMutablePointer<Float>
        let list: UnsafeMutableAudioBufferListPointer
        init(capacity: Int) {
            left = .allocate(capacity: capacity); left.initialize(repeating: 0, count: capacity)
            right = .allocate(capacity: capacity); right.initialize(repeating: 0, count: capacity)
            list = AudioBufferList.allocate(maximumBuffers: 2)
        }
        deinit { left.deallocate(); right.deallocate(); free(list.unsafeMutablePointer) }
    }

    fileprivate final class Core: @unchecked Sendable {
        let engine: AVAudioEngine
        let slots: ContiguousArray<Slot>
        let render: AVAudioEngineManualRenderingBlock
        var semaphore = semaphore_t()
        let running = ManagedAtomic<Bool>(true)
        let finished = ManagedAtomic<Bool>(false)
        let exited = DispatchSemaphore(value: 0)
        let ticksPerFrame: Double
        let maxFrames: Int
        /// Stilllegung (`ParallelVoiceBreak`): einmal gesetzt, endgültig. Audio-Thread, Strang oder Main setzen per CAS.
        let broken = ManagedAtomic<Int>(0)
        let units: [AVAudioNode]
        /// Main setzt vor dem Start; danach nur vom Strang gelesen.
        var prepare: ((Job) -> Void)?

        // Zustand des Stroms: nur Audio-Thread (bzw. `prime` vor dem ersten `pull`).
        var writeIdx = 0
        var readIdx = 0
        var outstanding = 0
        var expected: Int64 = .min
        var expectedHost: UInt64 = 0
        var primed = false
        let periodFrames: Int
        // Strang
        var workIdx = 0

        let missed = ManagedAtomic<Int>(0)
        let overrun = ManagedAtomic<Int>(0)
        let stale = ManagedAtomic<Int>(0)
        let skipped = ManagedAtomic<Int>(0)
        let failed = ManagedAtomic<Int>(0)
        let rendered = ManagedAtomic<Int>(0)
        let renderMax = ManagedAtomic<UInt64>(0)
        let turnaroundMax = ManagedAtomic<UInt64>(0)
        /// Start des Strangs: 0 offen, sonst Bit 0 = Echtzeit bewilligt, Bit 1 = Workgroup beigetreten, Bit 2 = gemeldet.
        let startReport = ManagedAtomic<Int>(0)
        let started = DispatchSemaphore(value: 0)

        init(engine: AVAudioEngine, units: [AVAudioNode], render: @escaping AVAudioEngineManualRenderingBlock, slots: Int,
             maxFrames: Int, periodFrames: Int, ticksPerFrame: Double) throws {
            self.engine = engine
            self.units = units
            self.periodFrames = periodFrames
            self.render = render
            self.slots = ContiguousArray((0..<slots).map { _ in Slot(capacity: maxFrames) })
            self.maxFrames = maxFrames
            self.ticksPerFrame = ticksPerFrame
            guard semaphore_create(mach_task_self_, &semaphore, SYNC_POLICY_FIFO, 0) == KERN_SUCCESS else {
                throw ParallelVoiceError.engine("semaphore")
            }
        }

        deinit { semaphore_destroy(mach_task_self_, semaphore) }

        // MARK: Audio-Thread

        /// Vorhersage-Toleranz der Hostzeit: ein Viertel Block (Gerätetakt-Drift je Block ist viel kleiner).
        private var hostTolerance: UInt64 { UInt64(Double(periodFrames) * ticksPerFrame / 4) }

        func stall(_ reason: ParallelVoiceBreak) {
            _ = broken.compareExchange(expected: 0, desired: reason.rawValue, ordering: .acquiringAndReleasing)
        }

        func pull(sampleTime s: Int64, hostTime: UInt64, frames: Int,
                  left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
            if running.load(ordering: .relaxed), broken.load(ordering: .acquiring) == 0, primed {
                if frames != periodFrames { stall(.blockSize) }
                else if s != expected { stall(.discontinuity) }
                else if hostTime == 0 || (hostTime > expectedHost ? hostTime - expectedHost : expectedHost - hostTime) > hostTolerance {
                    stall(.hostTime)
                }
            }
            guard running.load(ordering: .relaxed), broken.load(ordering: .acquiring) == 0, primed else {
                left.update(repeating: 0, count: frames); right.update(repeating: 0, count: frames)
                releaseReady()
                return
            }
            var found = false
            // Fertige Plätze in Ringreihenfolge: verspätete (vor `s`) freigeben, den passenden ausgeben.
            while outstanding > 0 {
                let slot = slots[readIdx]
                guard slot.phase.load(ordering: .acquiring) == Phase.ready.rawValue else { break }
                let j = slot.job
                if j.sampleTime > s { break }
                if slot.failed { stall(.renderFailure); failed.wrappingIncrement(ordering: .relaxed) }
                else if j.sampleTime == s, slot.ok {
                    left.update(from: slot.left, count: frames)
                    right.update(from: slot.right, count: frames)
                    found = true
                } else { stale.wrappingIncrement(ordering: .relaxed) }
                slot.phase.store(Phase.free.rawValue, ordering: .releasing)
                readIdx = (readIdx + 1) % slots.count
                outstanding -= 1
                if found || slot.failed { break }
            }
            if !found || broken.load(ordering: .acquiring) != 0 {
                left.update(repeating: 0, count: frames)
                right.update(repeating: 0, count: frames)
                missed.wrappingIncrement(ordering: .relaxed)
            }
            expected = s + Int64(frames)
            expectedHost = hostTime &+ UInt64(Double(frames) * ticksPerFrame)
            guard broken.load(ordering: .acquiring) == 0 else { return }
            request(Job(sampleTime: expected, hostTime: expectedHost, frames: frames))
        }

        /// Nach der Stilllegung: fertige Plätze freigeben (nur Ordnung, nichts wird ausgegeben).
        private func releaseReady() {
            while outstanding > 0 {
                let slot = slots[readIdx]
                guard slot.phase.load(ordering: .acquiring) == Phase.ready.rawValue else { break }
                slot.phase.store(Phase.free.rawValue, ordering: .releasing)
                readIdx = (readIdx + 1) % slots.count
                outstanding -= 1
            }
        }

        /// Bestellt den nächsten Block. Kein freier Platz bricht den Strom (13b-02): eine abgewiesene Bestellung wäre eine
        /// Lücke im DSP-Strom.
        func request(_ job: Job) {
            let slot = slots[writeIdx]
            guard outstanding < slots.count, slot.phase.load(ordering: .acquiring) == Phase.free.rawValue else {
                overrun.wrappingIncrement(ordering: .relaxed); stall(.overrun); return
            }
            slot.job = job
            slot.requestedAt = mach_absolute_time()
            slot.phase.store(Phase.requested.rawValue, ordering: .releasing)
            writeIdx = (writeIdx + 1) % slots.count
            outstanding += 1
            semaphore_signal(semaphore)
        }

        /// Beginn des Stroms; nur einmal je Kern.
        func prime(sampleTime: Int64, hostTime: UInt64) {
            guard !primed, broken.load(ordering: .acquiring) == 0 else { return }
            primed = true
            expected = sampleTime
            expectedHost = hostTime
            request(Job(sampleTime: sampleTime, hostTime: hostTime, frames: periodFrames))
        }

        // MARK: Strang

        func run(periodFrames: Int, workgroup: os_workgroup_t?) {
            let rt = ParallelVoice.requestRealtime(periodMach: Double(periodFrames) * ticksPerFrame)
            let token = workgroup.flatMap { FoFWorkgroupJoin($0) }
            startReport.store((rt ? 1 : 0) | (token != nil ? 2 : 0) | 4, ordering: .releasing)
            started.signal()
            while running.load(ordering: .acquiring) {
                semaphore_wait(semaphore)
                while running.load(ordering: .acquiring) {
                    let slot = slots[workIdx]
                    guard slot.phase.compareExchange(expected: Phase.requested.rawValue, desired: Phase.rendering.rawValue,
                                                     ordering: .acquiringAndReleasing).exchanged else { break }
                    process(slot)
                    workIdx = (workIdx + 1) % slots.count
                }
            }
            if let wg = workgroup, let token { FoFWorkgroupLeave(wg, token) }
            // Instrument und Inserts frei, bevor „beendet“ gemeldet wird (13b-04): stoppen und aus der Teil-Engine lösen.
            engine.stop()
            for u in units where u.engine === engine { engine.detach(u) }
            finished.store(true, ordering: .releasing)
            exited.signal()
        }

        private func process(_ slot: Slot) {
            let j = slot.job
            slot.failed = false
            // Stillgelegt: nicht mehr rechnen — kein `prepare`, keine Ereignisse, kein DSP-Fortschritt.
            guard broken.load(ordering: .acquiring) == 0 else {
                slot.ok = false
                skipped.wrappingIncrement(ordering: .relaxed)
                slot.phase.store(Phase.ready.rawValue, ordering: .releasing)
                return
            }
            let t0 = mach_absolute_time()
            prepare?(j)
            let n = j.frames
            slot.list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(n * 4), mData: UnsafeMutableRawPointer(slot.left))
            slot.list[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(n * 4), mData: UnsafeMutableRawPointer(slot.right))
            var err = noErr
            let status = render(AVAudioFrameCount(n), slot.list.unsafeMutablePointer, &err)
            let ok = err == noErr && status == .success
            slot.ok = ok
            slot.failed = !ok
            if !ok { stall(.renderFailure) }            // vor `ready`: kein späterer Block wird mehr hörbar (13b-03)
            let t1 = mach_absolute_time()
            Self.raise(renderMax, t1 &- t0)
            Self.raise(turnaroundMax, t1 &- slot.requestedAt)
            rendered.wrappingIncrement(ordering: .relaxed)
            slot.phase.store(Phase.ready.rawValue, ordering: .releasing)
        }

        private static func raise(_ a: ManagedAtomic<UInt64>, _ v: UInt64) {
            var cur = a.load(ordering: .relaxed)
            while v > cur {
                let (ok, now) = a.compareExchange(expected: cur, desired: v, ordering: .relaxed)
                if ok { break }
                cur = now
            }
        }
    }

    let format: AVAudioFormat
    let maxFrames: Int
    let periodFrames: Int
    private let core: Core
    /// Höchstens so lange wartet `stop()` auf den Strang (ein hängendes Plug-in blockiert Main nicht).
    static let stopTimeout: TimeInterval = 0.5

    var engine: AVAudioEngine { core.engine }
    /// Vom Strang vor jedem gerechneten Block aufgerufen (auf dem Strang). Nur vor dem ersten `prime`/`pull` setzen.
    var prepare: ((Job) -> Void)? {
        get { core.prepare }
        set { core.prepare = newValue }
    }

    var missed: ManagedAtomic<Int> { core.missed }
    var overrun: ManagedAtomic<Int> { core.overrun }
    var stale: ManagedAtomic<Int> { core.stale }
    /// Aufträge alter Epoche, die der Strang gar nicht gerechnet hat.
    var skipped: ManagedAtomic<Int> { core.skipped }
    var failed: ManagedAtomic<Int> { core.failed }
    var rendered: ManagedAtomic<Int> { core.rendered }
    var renderMaxSeconds: Double { Double(core.renderMax.load(ordering: .relaxed)) / Self.hostTicksPerSecond }
    var turnaroundMaxSeconds: Double { Double(core.turnaroundMax.load(ordering: .relaxed)) / Self.hostTicksPerSecond }
    /// Strang beendet und Teil-Engine gestoppt.
    var isFinished: Bool { core.finished.load(ordering: .acquiring) }

    /// Warum der Kern stillgelegt ist; `.none` solange er läuft. Der Besitzer stoppt dann, schickt Not-Aus an das
    /// Instrument und baut neu auf oder spielt direkt weiter.
    var brokenReason: ParallelVoiceBreak { ParallelVoiceBreak(rawValue: core.broken.load(ordering: .acquiring)) ?? .none }

    /// `units`: Instrument zuerst, dann Inserts. `maxFrames`: Kapazität je Block; `periodFrames`: erwartete Blocklänge
    /// des Geräts (Frist des Strangs, 13a-07). Startet die Teil-Engine und den Strang.
    init(units: [AVAudioUnit], sampleRate: Double, maxFrames: Int = 4096, periodFrames: Int = 512, slots count: Int = 4,
         workgroup: os_workgroup_t? = nil) throws {
        precondition(!units.isEmpty && count >= 2)
        guard periodFrames > 0, periodFrames <= maxFrames else { throw ParallelVoiceError.engine("periodFrames") }
        format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        self.maxFrames = maxFrames
        self.periodFrames = periodFrames
        let engine = AVAudioEngine()
        try engine.enableManualRenderingMode(.realtime, format: format, maximumFrameCount: AVAudioFrameCount(maxFrames))
        var chain: [AVAudioNode] = []
        for u in units {
            if let f = FoFEngineAttach(engine, u) { throw ParallelVoiceError.engine(f) }
            chain.append(u)
        }
        let pre = AVAudioMixerNode()          // Umrechnung der Instrumentenrate wie im Hauptgraphen
        engine.attach(pre)
        chain.insert(pre, at: 1)
        chain.append(engine.mainMixerNode)
        for i in 0..<(chain.count - 1) {
            if let f = FoFEngineConnect(engine, chain[i], chain[i + 1], i == 0 ? nil : format) { throw ParallelVoiceError.engine(f) }
        }
        if let f = FoFEnginePrepareAndStart(engine, nil) { throw ParallelVoiceError.engine(f) }
        do {
            core = try Core(engine: engine, units: units, render: engine.manualRenderingBlock, slots: count,
                            maxFrames: maxFrames, periodFrames: periodFrames, ticksPerFrame: Self.hostTicksPerSecond / sampleRate)
        } catch {
            engine.stop(); units.forEach { engine.detach($0) }; throw error
        }
        let c = core, period = self.periodFrames
        let t = Thread { c.run(periodFrames: period, workgroup: workgroup) }      // hält den Kern bis zum Ende
        t.name = "FoF.ParallelVoice"
        t.qualityOfService = .userInteractive
        t.start()
    }

    /// Ohne Warten: der Strang endet von selbst und räumt auf. Besitzer rufen vorher `stop()` auf Main.
    deinit {
        if core.running.exchange(false, ordering: .sequentiallyConsistent) { semaphore_signal(core.semaphore) }
    }

    /// Echtzeit-Bewilligung und Workgroup-Beitritt des Strangs (13a-07); wartet höchstens `timeout` auf den Start.
    /// nil = Strang noch nicht gestartet.
    func startStatus(timeout: TimeInterval = 1) -> (realtime: Bool, workgroup: Bool)? {
        if core.startReport.load(ordering: .acquiring) == 0 {
            guard core.started.wait(timeout: .now() + timeout) == .success else { return nil }
            core.started.signal()
        }
        let r = core.startReport.load(ordering: .acquiring)
        return (r & 1 != 0, r & 2 != 0)
    }

    /// Strang beenden (Main), höchstens `stopTimeout` warten. true genau dann, wenn der Strang beendet und die Teil-Engine
    /// gestoppt ist — auch bei jeder Wiederholung (13a-03). Danach liefert `pull` nur noch Stille.
    @discardableResult
    func stop(timeout: TimeInterval = ParallelVoice.stopTimeout) -> Bool {
        core.stall(.stopped)
        if core.running.exchange(false, ordering: .sequentiallyConsistent) { semaphore_signal(core.semaphore) }
        if core.finished.load(ordering: .acquiring) { return true }
        guard core.exited.wait(timeout: .now() + timeout) == .success else { return false }
        core.exited.signal()                      // weitere Wartende kommen ebenfalls durch
        return true
    }

    /// Legt den Kern still (Main: Graphwechsel, Not-Aus). Ändert keinen Platz; der Strang rechnet nichts Offenes mehr.
    func invalidate() { core.stall(.invalidated) }

    // MARK: Audio-Thread

    /// Block für `sampleTime` ausgeben (Ausgabe-Hostzeit seines ersten Samples `hostTime`, 0 = ungültig) und den nächsten
    /// bestellen. Schreibt immer genau `frames` Samples je Kanal (Puffer des Aufrufers); `frames` ≠ `periodFrames` legt
    /// still.
    @inline(__always)
    func pull(sampleTime: Int64, hostTime: UInt64, frames: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        core.pull(sampleTime: sampleTime, hostTime: hostTime, frames: frames, left: left, right: right)
    }

    /// Ersten Block bestellen (einmal, vor dem ersten `pull`, auf dem Thread, der danach `pull` ruft, oder vor dessen
    /// Start). Ohne `prime` gibt `pull` nur Stille aus.
    func prime(sampleTime: Int64, hostTime: UInt64) {
        core.prime(sampleTime: sampleTime, hostTime: hostTime)
    }

    static let hostTicksPerSecond: Double = {
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
        return 1e9 * Double(tb.denom) / Double(tb.numer)
    }()

    /// Echtzeit-Priorität mit der Blockdauer des Geräts als Periode; true = bewilligt.
    fileprivate static func requestRealtime(periodMach: Double) -> Bool {
        let period = max(1, periodMach)
        var policy = thread_time_constraint_policy_data_t(
            period:      UInt32(min(period, Double(UInt32.max))),
            computation: UInt32(min(period * 0.5, Double(UInt32.max))),
            constraint:  UInt32(min(period * 0.9, Double(UInt32.max))),
            preemptible: 1)
        let count = mach_msg_type_number_t(
            MemoryLayout<thread_time_constraint_policy_data_t>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &policy) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                thread_policy_set(pthread_mach_thread_np(pthread_self()),
                                  thread_policy_flavor_t(THREAD_TIME_CONSTRAINT_POLICY), $0, count)
            }
        }
        return r == KERN_SUCCESS
    }

    #if DEBUG
    /// Tests: wartet (nicht echtzeit-sicher), bis kein Block mehr bestellt oder in Arbeit ist.
    func _waitIdle(timeout: TimeInterval = 2) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if _allReady { return true }
            usleep(200)
        }
        return false
    }
    /// Messung: nichts mehr bestellt oder in Arbeit.
    var _allReady: Bool {
        !core.slots.contains { let p = $0.phase.load(ordering: .acquiring); return p == Phase.requested.rawValue || p == Phase.rendering.rawValue }
    }
    /// Tests: Anzahl belegter Plätze (bestellt, in Arbeit oder fertig).
    var _openSlots: Int { core.slots.filter { $0.phase.load(ordering: .acquiring) != Phase.free.rawValue }.count }
    #endif
}

enum ParallelVoiceError: Error { case engine(String) }

/// Warum ein Rechenkern stillgelegt ist (0 = läuft).
enum ParallelVoiceBreak: Int {
    case none = 0, discontinuity, blockSize, hostTime, overrun, renderFailure, invalidated, stopped
}
