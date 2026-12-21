import Foundation
import AVFoundation
import Atomics

// MARK: - Freeze wie in Logic (v1.20.113) — Wiedergabe
//
// Ein eingefrorener Kanal spielt statt Instrument und Effekten das offline berechnete Audio je
// Pattern (`FreezeTake`). Der Tick meldet über die Warteschlange des Kerns, wann eine Schleife
// eines Patterns beginnt (Parameterereignis: Adresse = Pattern, Wert = Startlage in Pulsen, −1 =
// von vorn mit Vorlauf); der Render-Durchlauf rechnet den Zeitstempel wie bei Instrumenten in
// einen Sample-Offset um und startet eine Stimme. Jede Schleife ist eine eigene Stimme: der
// Ausklang der vorigen läuft unter der nächsten weiter, wie beim Plug-in.
//
// Abbruch: Beginnt eine neue Schleife (anderes Pattern, Neubeginn) oder meldet der Tick „aus“
// (Adresse `cutAddress`), blenden Stimmen, die noch im Inhalt stehen, in 10 ms aus; Stimmen im
// Ausklang laufen weiter. Transport-Ende (Taktanker): alle Stimmen blenden aus.
//
// RT: der Render-Durchlauf liest nur Atomics, den hazard-geschützten Take (ein Leser) und eigenen
// Zustand fester Größe — keine Allokation, kein Lock. Ab v1.20.116 (Codex R29-01/08): Erwerb
// höchstens `maxAttempts` Versuche (sonst ein Block Stille), ein zweiter gleichzeitiger Leser
// gibt Stille aus statt Stimmen und Warteschlange zu teilen, eine neue Transportsitzung blendet
// die Stimmen der alten aus.

/// Offline berechnetes Audio eines Kanals, je Pattern eine Schleife. Unveränderlich nach `init`.
final class FreezeTake {
    struct Entry {
        var left: UnsafeMutablePointer<Float>?
        var right: UnsafeMutablePointer<Float>?
        /// Frames insgesamt (Vorlauf + Inhalt + Ausklang).
        var frames: Int = 0
        /// Ende des Inhalts (Vorlauf + Schleife) in Frames.
        var contentEnd: Int = 0
    }
    static let patternCount = 16
    let sampleRate: Double
    let framesPerPulse: Double
    let prerollFrames: Int
    let entries: UnsafeMutablePointer<Entry>
    /// Belegter Speicher (Anzeige/Grenze).
    let bytes: Int
    /// Belegung der Warteschlange, mit der dieser Take eingesetzt wurde (R29c-01). Main setzt sie
    /// vor der Veröffentlichung; ein Auslöser einer anderen Belegung spielt nicht aus diesem Take.
    let bindEpoch = ManagedAtomic<UInt32>(0)

    /// Übernimmt fertige Puffer (Renderer, ohne Vollkopie; R29-05). `buffers[p]`: Zeiger mit
    /// `frames` gültigen Frames, `capacity` belegt; der Take gibt sie frei.
    struct Buffer { var left: UnsafeMutablePointer<Float>; var right: UnsafeMutablePointer<Float>
                    var frames: Int; var capacity: Int; var contentEnd: Int }
    init(sampleRate: Double, framesPerPulse: Double, prerollFrames: Int, buffers: [Int: Buffer]) {
        self.sampleRate = sampleRate
        self.framesPerPulse = framesPerPulse
        self.prerollFrames = prerollFrames
        entries = .allocate(capacity: Self.patternCount)
        entries.initialize(repeating: Entry(), count: Self.patternCount)
        var b = 0
        for (p, a) in buffers {
            guard p >= 0, p < Self.patternCount, a.frames > 0 else { a.left.deallocate(); a.right.deallocate(); continue }
            entries[p] = Entry(left: a.left, right: a.right, frames: a.frames, contentEnd: min(a.frames, max(0, a.contentEnd)))
            b += 8 * a.capacity
        }
        bytes = b
    }

    /// `audio[p]`: (links, rechts, Ende des Inhalts) oder nil (Tests).
    convenience init(sampleRate: Double, framesPerPulse: Double, prerollFrames: Int, audio: [Int: (l: [Float], r: [Float], contentEnd: Int)]) {
        var buffers: [Int: Buffer] = [:]
        for (p, a) in audio where !a.l.isEmpty {
            let n = min(a.l.count, a.r.count)
            let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
            a.l.withUnsafeBufferPointer { l.initialize(from: $0.baseAddress!, count: n) }
            a.r.withUnsafeBufferPointer { r.initialize(from: $0.baseAddress!, count: n) }
            buffers[p] = Buffer(left: l, right: r, frames: n, capacity: n, contentEnd: a.contentEnd)
        }
        self.init(sampleRate: sampleRate, framesPerPulse: framesPerPulse, prerollFrames: prerollFrames, buffers: buffers)
    }
    deinit {
        for p in 0..<Self.patternCount {
            entries[p].left?.deallocate(); entries[p].right?.deallocate()
        }
        entries.deallocate()
    }
    func hasPattern(_ p: Int) -> Bool { p >= 0 && p < Self.patternCount && entries[p].frames > 0 }
    #if DEBUG
    func _samples(_ p: Int) -> (l: [Float], r: [Float]) {
        let e = entries[p]
        guard let l = e.left, let r = e.right else { return ([], []) }
        return (Array(UnsafeBufferPointer(start: l, count: e.frames)), Array(UnsafeBufferPointer(start: r, count: e.frames)))
    }
    #endif
}

final class FreezeCore {
    static let cutAddress: UInt64 = 0xFFFF

    // MARK: Auslöser (Tick-Thread)

    /// Sitzung, an die ein Auslöser gebunden ist (R29g-02): obere 32 Bit der Adresse. Ein Auslöser
    /// einer abgelösten Sitzung wird beim Entnehmen verworfen — auch wenn er nach Stopp/Neustart
    /// noch in der Warteschlange stand.
    @inline(__always) var sessionTag: UInt32 { UInt32(truncatingIfNeeded: (barClock.sessionCounter &+ 1) >> 1) }

    /// Start des Patterns `pattern` an Lage `value` (Pulse, −1 = von vorn mit Vorlauf). RT-sicher.
    @inline(__always) @discardableResult
    func pushStart(pattern: Int, value: Float, at host: UInt64, epoch: UInt32?) -> Bool {
        queue.pushParameterFromTick(address: UInt64(pattern) | UInt64(sessionTag) << 32, value: value, at: host, epoch: epoch)
    }

    /// Schnitt (Stummschalten). RT-sicher.
    @inline(__always) @discardableResult
    func pushCut(at host: UInt64, epoch: UInt32?) -> Bool {
        queue.pushParameterFromTick(address: Self.cutAddress | UInt64(sessionTag) << 32, value: 0, at: host, epoch: epoch)
    }
    static let voiceCount = 4
    /// Plätze (R29j-02): doppelt so viele wie Stimmen — eine verdrängte Stimme blendet ab dem
    /// Zeitpunkt des verdrängenden Starts aus und belegt ihren Platz bis dahin weiter.
    static let slotCount = voiceCount * 2
    static let fadeSeconds = 0.010
    static let maxAttempts = 9

    /// Auslöser vom Tick (und von Main für Tests). Klein: höchstens ein Ereignis je Puls.
    let queue = AUEventQueue(ringCapacity: 64, pendingCapacity: 64)

    // Take: Main hält eine Referenz (`retain`), der Render-Durchlauf liest über den Hazard.
    private let current = ManagedAtomic<UInt>(0)
    private let hazard = ManagedAtomic<UInt>(0)
    private var retired: [UInt] = []                     // nur Main
    /// Speicher aller Takes, die dieser Kern noch hält (aktuell + zurückgezogen, R29b-03). Main.
    private(set) var heldBytes = 0

    // Nur Render-Durchlauf. Ab v1.20.122 (Codex R29f-01/02) ist eine Stimme in Host-Zeit verankert:
    // Beginn (`startHost`), Schnitt durch einen Folgestart (`cutHost`) und erzwungenes Ausblenden
    // (`forceHost`). Lage und Material bestimmt erst der Take ihrer Belegung (Epoche). Ein Block,
    // der nicht ausgeben kann (anderer Take, andere Rate, alte Quelle), ändert keine Stimme — der
    // nächste passende Block richtet die Lage nach der Host-Zeit aus. Ob ein Folgestart den
    // vorigen im Inhalt (ausblenden) oder im Ausklang (weiterklingen) trifft, entscheidet die Lage
    // zum Zeitpunkt des Folgestarts.
    private struct Voice {
        var active = false
        var pattern = 0
        var value: Float = -1    // Startlage in Pulsen, −1 = von vorn mit Vorlauf
        var epoch: UInt32 = 0
        var serial = 0
        var startHost: UInt64 = 0
        var cutHost: UInt64 = .max       // frühester Folgestart/Schnitt
        var forceHost: UInt64 = .max     // Transportende, Sitzungswechsel
        // Nach Auflösung (Take gleicher Belegung):
        var session: UInt32 = 0
        var resolved = false
        var sounded = false      // mindestens ein Sample ausgegeben (R29i-03)
        var stolen = false       // verdrängt: blendet ab `forceHost` aus, zählt nicht als Stimme
        var startFrame = 0
        var frames = 0
        var contentEnd = 0
        var pos = 0              // nächster Frame im Eintrag
        var nextHost: UInt64 = 0 // Host-Zeit, zu der `pos` erklingt
        var fade = -1            // −1 = keine Ausblendung, sonst verbleibende Frames
    }
    private let voices: UnsafeMutablePointer<Voice>
    /// Ereignisse des laufenden Blocks (R29h-02): Schnitte wirken nach der Entnahme in Zeitordnung,
    /// unabhängig von der Reihenfolge im Ring. Serien = Stimmenserie des Starts, `.max` = Schnitt.
    /// Vorrat = was die Warteschlange je Block höchstens liefert (64): die Arbeit des ersten
    /// ausgebenden Blocks nach einem Rückstand bleibt so begrenzt (gemessen, R29o-01). Bei längerem
    /// Rückstand ohne Ausgabe weichen die ältesten Meldungen.
    static let blockEventCapacity = 64
    /// Vorrat plus Neuankünfte eines Blocks (die Freeze-Warteschlange gibt je Block höchstens 64 aus).
    static let mergeCapacity = 128
    private struct BlockEvent {
        var time: UInt64 = 0, address: UInt64 = 0, value: Float = 0, epoch: UInt32 = 0, tag: UInt32 = 0, arrival = 0
    }
    private let blockEvents: UnsafeMutablePointer<BlockEvent>   // Vorrat über Blöcke
    private let workEvents: UnsafeMutablePointer<BlockEvent>    // zugelassen, nach Zeit
    private var carried = 0
    /// Ereignisse über `blockEventCapacity` in einem Block (Diagnose; praktisch nur nach Renderstau).
    let overflow = ManagedAtomic<Int>(0)
    /// Ereignisse ab dem Sitzungsende verworfen / Plätze erschöpft (Diagnose).
    let pastEnd = ManagedAtomic<Int>(0)
    let slotOverflow = ManagedAtomic<Int>(0)
    /// Berechtigte Quelle (R29e-01): nur der zuletzt angelegte Quellknoten darf entnehmen und
    /// Stimmen fortschreiben; ein auslaufender alter Knoten gibt Stille aus und berührt nichts.
    private let authorizedSource = ManagedAtomic<UInt64>(0)
    /// Blöcke ohne Host-Zeit (Diagnose).
    let noHost = ManagedAtomic<Int>(0)
    /// Verworfene Auslöser einer abgelösten Sitzung (Diagnose).
    let staleSession = ManagedAtomic<Int>(0)
    /// Main: neue Quelle berechtigen (vor dem Anschluss des Knotens). Rückgabe: ihre Kennung.
    func authorizeNewSource() -> UInt64 {
        let g = authorizedSource.load(ordering: .relaxed) &+ 1
        authorizedSource.store(g, ordering: .releasing)
        return g
    }
    #if DEBUG
    /// Tests: nach dem Entnehmen der Auslöser, vor der Nachbearbeitung der Stimmen.
    var _afterQueueRender: (() -> Void)?
    #endif
    private var serial = 0
    /// Ein Leser zur Zeit (Quelle eines alten und eines neuen Knotens beim Neuverdrahten).
    private let reading = ManagedAtomic<Bool>(false)
    private let barClock: BarClock
    /// Diagnose: gestartete Stimmen, Auslöser ohne Material, verdrängte Stimmen.
    let started = ManagedAtomic<Int>(0)
    let missing = ManagedAtomic<Int>(0)
    let stolen = ManagedAtomic<Int>(0)
    /// Diagnose: Blöcke ohne Erwerb (Take wechselte zu oft) bzw. mit zweitem Leser.
    let unacquired = ManagedAtomic<Int>(0)
    let contested = ManagedAtomic<Int>(0)

    init(barClock: BarClock) {
        self.barClock = barClock
        voices = .allocate(capacity: Self.slotCount)
        voices.initialize(repeating: Voice(), count: Self.slotCount)
        blockEvents = .allocate(capacity: Self.mergeCapacity)
        blockEvents.initialize(repeating: BlockEvent(), count: Self.mergeCapacity)
        workEvents = .allocate(capacity: Self.blockEventCapacity)
        workEvents.initialize(repeating: BlockEvent(), count: Self.blockEventCapacity)
    }
    deinit {
        let c = current.load(ordering: .acquiring)
        if c != 0 { Unmanaged<FreezeTake>.fromOpaque(UnsafeRawPointer(bitPattern: c)!).release() }
        for r in retired { Unmanaged<FreezeTake>.fromOpaque(UnsafeRawPointer(bitPattern: r)!).release() }
        voices.deallocate()
        blockEvents.deallocate()
        workEvents.deallocate()
    }

    // MARK: Main

    /// Setzt den Take (nil = keiner). Der alte wird freigegeben, sobald der Render-Durchlauf ihn
    /// nicht mehr hält (`reclaim`). Neue Belegung der Warteschlange: alte Auslöser verfallen.
    @discardableResult
    func bind(_ take: FreezeTake?) -> UInt32 {
        // Erst die Belegung der Warteschlange (alte Auslöser verfallen), dann der Take: ein neuer
        // Auslöser trägt die neue Belegung und kann nur den neuen Take treffen (R29b, Abgleich R29-01).
        queue.prefault()
        let epoch = queue.beginOccupancy()
        queue.invalidate()
        take?.bindEpoch.store(epoch, ordering: .releasing)
        let raw = take.map { UInt(bitPattern: Unmanaged.passRetained($0).toOpaque()) } ?? 0
        heldBytes += take?.bytes ?? 0
        let old = current.exchange(raw, ordering: .sequentiallyConsistent)
        if old != 0 { retired.append(old) }
        reclaim()
        queue.setActive(take != nil)
        return epoch
    }

    /// Main: zurückgezogene Takes freigeben, die der Render-Durchlauf nicht mehr hält.
    func reclaim() {
        let h = hazard.load(ordering: .sequentiallyConsistent)
        retired.removeAll { r in
            guard r != h else { return false }
            let u = Unmanaged<FreezeTake>.fromOpaque(UnsafeRawPointer(bitPattern: r)!)
            heldBytes -= u.takeUnretainedValue().bytes
            u.release()
            return true
        }
    }
    var hasRetired: Bool { !retired.isEmpty }
    var take: FreezeTake? {
        let c = current.load(ordering: .acquiring)
        return c == 0 ? nil : Unmanaged<FreezeTake>.fromOpaque(UnsafeRawPointer(bitPattern: c)!).takeUnretainedValue()
    }
    var occupancyEpoch: UInt32 { queue.occupancyEpoch }

    // MARK: Render-Durchlauf

    /// Rendert einen Block. `host` = geglättete Host-Zeit des ersten Frames (0 = unbekannt),
    /// `ticksPerFrame` Host-Ticks je Frame, `sampleRate` Rate des Knotens.
    func render(host: UInt64, ticksPerFrame: Double, sampleRate: Double, frames: Int,
                l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>, source: UInt64 = 0) {
        for i in 0..<frames { l[i] = 0; r[i] = 0 }
        guard source == authorizedSource.load(ordering: .acquiring) else { return }
        // Ohne gültige Host-Zeit (R29g-01): Stille, Warteschlange und Stimmen unberührt — der
        // nächste Block mit Zeit richtet alles nach der Host-Zeit aus.
        guard host != 0 else { noHost.wrappingIncrement(ordering: .relaxed); return }
        guard reading.compareExchange(expected: false, desired: true, ordering: .acquiring).exchanged else {
            contested.wrappingIncrement(ordering: .relaxed); return
        }
        defer { reading.store(false, ordering: .releasing) }
        // Take unter Hazard (ein Leser), begrenzt wie der Playback-Snapshot. Ohne Erwerb: dieser
        // Block ohne Material, Auslöser und Stimmen bleiben (nichts wird verworfen).
        var p = current.load(ordering: .sequentiallyConsistent)
        var acquired = false
        for _ in 0..<Self.maxAttempts {
            hazard.store(p, ordering: .sequentiallyConsistent)
            let q = current.load(ordering: .sequentiallyConsistent)
            if q == p { acquired = true; break }
            p = q
        }
        defer { hazard.store(0, ordering: .sequentiallyConsistent) }
        if !acquired { unacquired.wrappingIncrement(ordering: .relaxed); p = 0 }
        let fadeFrames = max(1, Int(Self.fadeSeconds * sampleRate))
        if p == 0 {
            mix(nil, host: host, ticksPerFrame: ticksPerFrame, sampleRate: sampleRate, frames: frames,
                fadeFrames: fadeFrames, l: l, r: r)
        } else {
            Unmanaged<FreezeTake>.fromOpaque(UnsafeRawPointer(bitPattern: p)!)._withUnsafeGuaranteedRef { take in
                mix(take, host: host, ticksPerFrame: ticksPerFrame, sampleRate: sampleRate, frames: frames,
                    fadeFrames: fadeFrames, l: l, r: r)
            }
        }
    }

    /// Frame-Raster (R29l-02): halbe Frames runden überall nach oben — gleiche Entscheidung, egal
    /// von welchem Blockanfang aus gerechnet wird.
    @inline(__always)
    static func raster(_ x: Double) -> Int { Int((x + 0.5).rounded(.down)) }

    /// Ist `a` älter als `b` (Belegungszähler mit Überlauf)?
    @inline(__always)
    private static func older(_ a: UInt32, than b: UInt32) -> Bool { Int32(bitPattern: b &- a) > 0 }

    @inline(__always)
    private func mix(_ take: FreezeTake?, host: UInt64, ticksPerFrame: Double, sampleRate: Double, frames: Int,
                     fadeFrames: Int, l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>) {
        let voices = self.voices
        let tpf = ticksPerFrame > 0 ? ticksPerFrame : 1
        @inline(__always) func hostAt(_ offset: Int) -> UInt64 { host &+ UInt64(Double(offset) * tpf) }
        // Ab v1.20.129 (R29m-01/03): jeder berechtigte Block mit Host-Zeit leert die Warteschlange in
        // den eigenen Vorrat (`blockEvents`, bleibt über Blöcke) — der Ring läuft nicht voll. Stimmen
        // ändert nur ein Block, der ausgeben kann (Take, gleiche Rate), und nur mit Ereignissen der
        // gehaltenen Belegung; Ereignisse einer neueren Belegung warten im Vorrat auf deren Take.
        let events = self.blockEvents
        // Ab v1.20.132 (R29p-01): Neuankünfte zuerst hinter den Vorrat (fester Puffer, ≤ 64 je Block),
        // dann EINE Sicht auf Sitzung, Ende und Belegung für alte und neue Meldungen; erst aus den
        // zulässigen bleiben höchstens `blockEventCapacity` (die ältesten weichen).
        var n = carried
        queue.render(hostStart: host, hostValid: true, frames: frames, ticksPerFrame: ticksPerFrame,
                     emit: { _, _ in }, emitParameterTimed: { offset, raw, value, epoch, evHost in
            guard n < Self.mergeCapacity else { self.overflow.wrappingIncrement(ordering: .relaxed); return }
            // Anker = eingereihte Zeit, nicht der Entnahmeblock (R29g-04).
            events[n] = BlockEvent(time: evHost != 0 ? evHost : hostAt(offset), address: raw & 0xFFFF_FFFF,
                                   value: value, epoch: epoch, tag: UInt32(truncatingIfNeeded: raw >> 32), arrival: n)
            n += 1
        })
        #if DEBUG
        _afterQueueRender?()
        #endif
        // 2. Sitzung und ihr Ende als ein Paar (Seqlock der BarClock); im Umbau gilt die neue Sitzung
        //    mit offenem Ende. Dazu die Belegung — eine Sicht für alles Folgende.
        var session: UInt32 = 0, end: UInt64 = .max
        var consistent = false
        for _ in 0..<4 {
            let c1 = barClock.sessionCounter
            let e = barClock.endHostTime
            let c2 = barClock.sessionCounter
            if c1 == c2, c1 & 1 == 0 { session = UInt32(truncatingIfNeeded: c1 >> 1); end = e; consistent = true; break }
        }
        if !consistent { session = UInt32(truncatingIfNeeded: (barClock.sessionCounter &+ 1) >> 1); end = .max }
        let occ = queue.currentEpoch
        var c = 0
        for k in 0..<n {
            let e = events[k]
            if Self.older(e.tag, than: session) { staleSession.wrappingIncrement(ordering: .relaxed); continue }
            if end != .max, e.time >= end { pastEnd.wrappingIncrement(ordering: .relaxed); continue }
            if Self.older(e.epoch, than: occ) { continue }
            events[c] = e; c += 1
        }
        if c > Self.blockEventCapacity {
            let drop = c - Self.blockEventCapacity
            for k in drop..<c { events[k - drop] = events[k] }
            c = Self.blockEventCapacity
            overflow.wrappingIncrement(by: drop, ordering: .relaxed)
        }
        n = c
        carried = n
        guard let take, abs(take.sampleRate - sampleRate) < 0.5 else { return }
        // 3. Stimmen älterer Sitzungen: nie erklungen → enden; erklungen → blenden ab hier aus.
        for v in 0..<Self.slotCount where voices[v].active && Self.older(voices[v].session, than: session) {
            if voices[v].sounded { voices[v].forceHost = min(voices[v].forceHost, host) }
            else { voices[v].active = false; staleSession.wrappingIncrement(ordering: .relaxed) }
        }
        // 4. Zulassen und stabil nach Zeit ordnen (Einfügesortierung). Ältere Sitzung, Zeit ab dem
        //    Ende (R29j-01) oder abgelöste Belegung: verworfen. Neuere Belegung als der Take: bleibt im
        //    Vorrat (R29m-01).
        let takeEpoch = take.bindEpoch.load(ordering: .acquiring)
        let work = self.workEvents
        var m = 0; c = 0
        for k in 0..<n {
            let e = events[k]
            // Sitzung, Ende und Belegung sind oben gemeinsam geprüft (R29q-03); hier nur die Zuordnung
            // zum gehaltenen Take und die stabile Sortierung.
            if e.epoch != takeEpoch { events[c] = e; c += 1; continue }
            var j = m
            while j > 0, work[j - 1].time > e.time { work[j] = work[j - 1]; j -= 1 }
            work[j] = e
            m += 1
        }
        carried = c
        // 5. Stimmen einer abgelösten Belegung enden; Ende der aktuellen Sitzung: erzwungenes
        //    Ausblenden ab dem Ende (beginnt eine Stimme erst am oder nach dem Ende, erklingt sie nie).
        for v in 0..<Self.slotCount where voices[v].active && Self.older(voices[v].epoch, than: occ) {
            voices[v].active = false
        }
        if end != .max {
            for v in 0..<Self.slotCount where voices[v].active && voices[v].session == session {
                voices[v].forceHost = min(voices[v].forceHost, max(end, 1))
            }
        }
        for v in 0..<Self.slotCount where voices[v].active && voices[v].forceHost <= voices[v].startHost {
            voices[v].active = false
        }
        // 6. Ab v1.20.127 (R29k-01/02): der Block wird in Abschnitten bis zum jeweils nächsten Ereignis
        //    gemischt; Schnitt und Platzvergabe wirken erst an dessen Sample-Offset — mit der Belegung
        //    dieses Zeitpunkts (natürlich beendete Stimmen sind dann frei).
        @inline(__always) func frameIn(_ h: UInt64) -> Int { Self.raster((Double(h) - Double(host)) / tpf) }
        var cursor = 0
        for k in 0..<m {
            let e = work[k]
            let at = frameIn(e.time)
            if at < cursor || at < 0 {
                // Verspätetes Ereignis: Stimmen ohne Ausgabe bis zu seinem Zeitpunkt nachführen
                // (natürliche Enden, Ausblendungen), damit Belegung und Verdrängung dieselben sind —
                // auf dem Blockraster (R29m-02), damit mehrere Nachholschritte nicht driften.
                let gridHost = at >= 0 ? hostAt(at) : host &- UInt64(Double(-at) * tpf)
                mixSegment(take, takeEpoch: takeEpoch, segHost: gridHost, frames: 0, blockHost: host, tpf: tpf,
                           fadeFrames: fadeFrames, l: l, r: r)
            } else {
                let off = min(frames, at)
                if off > cursor { mixSegment(take, takeEpoch: takeEpoch, segHost: hostAt(cursor), frames: off - cursor,
                                             blockHost: host, tpf: tpf, fadeFrames: fadeFrames, l: l + cursor, r: r + cursor) }
                cursor = off
            }
            apply(e, session: session, end: end, host: host, tpf: tpf,
                  prerollHost: UInt64(max(0, Double(take.prerollFrames) * tpf)))
        }
        if cursor < frames {
            mixSegment(take, takeEpoch: takeEpoch, segHost: hostAt(cursor), frames: frames - cursor,
                       blockHost: host, tpf: tpf, fadeFrames: fadeFrames, l: l + cursor, r: r + cursor)
        }
    }

    /// Ein Ereignis an seinem Zeitpunkt: schneidet die schon begonnenen Stimmen; ein Start belegt
    /// einen Platz, bei `voiceCount` lebenden Stimmen blendet die früheste ab hier aus.
    @inline(__always)
    private func apply(_ e: BlockEvent, session: UInt32, end: UInt64, host: UInt64, tpf: Double, prerollHost: UInt64) {
        let voices = self.voices
        // Start am Schleifenanfang mit Vorlauf (R9zj-01): die neue Stimme ist bis zum Schleifenanfang still — die alte
        // klingt bis dorthin weiter und wird erst dort geschnitten, nicht schon am früheren Startzeitpunkt.
        let cutAt = e.address != Self.cutAddress && e.value < 0 ? e.time &+ prerollHost : e.time
        for v in 0..<Self.slotCount where voices[v].active && voices[v].startHost <= e.time {
            voices[v].cutHost = min(voices[v].cutHost, cutAt)
        }
        guard e.address != Self.cutAddress else { return }
        var live = 0, victim = -1, oldest = Int.max, free = -1
        for v in 0..<Self.slotCount {
            guard voices[v].active else { if free < 0 { free = v }; continue }
            guard !voices[v].stolen else { continue }
            live += 1
            if voices[v].serial < oldest { oldest = voices[v].serial; victim = v }
        }
        if live >= Self.voiceCount, victim >= 0 {
            voices[victim].stolen = true
            voices[victim].forceHost = min(voices[victim].forceHost, e.time)
            stolen.wrappingIncrement(ordering: .relaxed)
            // Noch stumm und am eigenen Beginn verdrängt (gleichzeitige Starts, R29l-03): endet ohne On.
            // Gleichstand auf dem Ausgaberaster (R29m-02): derselbe Frame zählt als gleichzeitig.
            if !voices[victim].sounded,
               Self.raster((Double(voices[victim].forceHost) - Double(host)) / tpf)
                   <= Self.raster((Double(voices[victim].startHost) - Double(host)) / tpf) {
                voices[victim].active = false
                if free < 0 { free = victim }
            }
        }
        var slot = free
        if slot < 0 {                               // alle Plätze ausblendend: der früheste endet hier
            var first = UInt64.max
            for v in 0..<Self.slotCount where voices[v].forceHost < first { first = voices[v].forceHost; slot = v }
            if slot < 0 { slot = 0 }
            slotOverflow.wrappingIncrement(ordering: .relaxed)
        }
        serial &+= 1
        voices[slot] = Voice(active: true, pattern: Int(e.address), value: e.value, epoch: e.epoch,
                             serial: serial, startHost: e.time)
        voices[slot].session = session
        if end != .max { voices[slot].forceHost = max(end, 1) }
    }

    /// Mischt `frames` Frames ab Host-Zeit `segHost` nach `l`/`r` (bereits auf den Abschnitt
    /// versetzt). `frames == 0` führt die Stimmen ohne Ausgabe bis `segHost` nach.
    @inline(__always)
    private func mixSegment(_ take: FreezeTake, takeEpoch: UInt32, segHost host: UInt64, frames: Int, blockHost: UInt64,
                            tpf: Double, fadeFrames: Int, l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>) {
        let voices = self.voices
        let segEnd = host &+ UInt64(Double(frames) * tpf)
        for v in 0..<Self.slotCount where voices[v].active && voices[v].epoch == takeEpoch {
            if !voices[v].resolved {
                let pat = voices[v].pattern
                guard take.hasPattern(pat) else {
                    voices[v].active = false; missing.wrappingIncrement(ordering: .relaxed); continue
                }
                let e = take.entries[pat]
                voices[v].startFrame = voices[v].value < 0 ? 0
                    : take.prerollFrames + Int((Double(voices[v].value) * take.framesPerPulse).rounded())
                voices[v].frames = e.frames
                voices[v].contentEnd = e.contentEnd
                voices[v].pos = voices[v].startFrame
                // Einmal gerastert (R29l-02): Beginn auf den Frame des Blockrasters, auf den auch der
                // Abschnitt seines Ereignisses gerundet wurde — der Rundungsrest zählt nicht als Lücke.
                let snapped = Double(Self.raster((Double(voices[v].startHost) - Double(blockHost)) / tpf))
                voices[v].nextHost = snapped >= 0 ? blockHost &+ UInt64(snapped * tpf)
                                                  : blockHost &- UInt64(-snapped * tpf)
                voices[v].resolved = true
                guard voices[v].startFrame < e.frames else { voices[v].active = false; continue }
                started.wrappingIncrement(ordering: .relaxed)
            }
            // Erst ab ihrem Beginn; Lage nach der Host-Zeit ausrichten (lückenlos: keine Änderung).
            guard voices[v].nextHost < segEnd || (frames == 0 && voices[v].nextHost < host) else { continue }
            var i = 0
            let d = (Double(host) - Double(voices[v].nextHost)) / tpf
            if d < 0 { i = min(frames, Int((-d).rounded())) }
            else if d >= 0.5 {
                let gap = Int(d.rounded())
                voices[v].pos += gap
                // Laufende Ausblendung läuft in der Zeit weiter (R29g-03).
                if voices[v].fade >= 0 {
                    voices[v].fade -= gap
                    if voices[v].fade <= 0 { voices[v].active = false; continue }
                }
            }
            // Ausblenden: Schnitt (nur wenn er den Inhalt trifft) oder erzwungen.
            @inline(__always) func frameOf(_ h: UInt64) -> Int { Self.raster((Double(h) - Double(host)) / tpf) }
            var fadeAt = Int.max                       // Frame im Abschnitt, ab dem die Ausblendung läuft
            if voices[v].fade < 0 {
                if voices[v].forceHost != .max { fadeAt = frameOf(voices[v].forceHost) }
                // Schnitt relativ zum ausgerichteten Cursor (R29h-03: `pos` gehört zu Frame `i`);
                // entschieden, sobald der Schnitt in oder vor diesem Abschnitt liegt. Trifft er den
                // Ausklang, ist er erledigt.
                if voices[v].cutHost != .max {
                    let cf = frameOf(voices[v].cutHost)
                    if cf < frames {
                        if voices[v].pos + (cf - i) < voices[v].contentEnd { fadeAt = min(fadeAt, cf) }
                        else { voices[v].cutHost = .max }
                    }
                }
                if fadeAt < 0 {                         // lag davor: Rest der Ausblendung
                    let rest = fadeFrames + fadeAt
                    if rest <= 0 { voices[v].active = false; continue }
                    voices[v].fade = rest; fadeAt = Int.max
                }
            }
            if let el = take.entries[voices[v].pattern].left, let er = take.entries[voices[v].pattern].right {
                while i < frames {
                    if voices[v].pos >= voices[v].frames || voices[v].pos < 0 {
                        if voices[v].pos >= voices[v].frames { voices[v].active = false; break }
                        voices[v].pos += 1; i += 1; continue
                    }
                    if voices[v].fade < 0, i >= fadeAt { voices[v].fade = fadeFrames }
                    var g: Float = 1
                    if voices[v].fade >= 0 {
                        if voices[v].fade == 0 { voices[v].active = false; break }
                        g = Float(voices[v].fade) / Float(fadeFrames)
                        voices[v].fade -= 1
                    }
                    l[i] += el[voices[v].pos] * g; r[i] += er[voices[v].pos] * g
                    voices[v].sounded = true
                    voices[v].pos += 1; i += 1
                }
                // Abschnittsende konsistent (R29l-01): letztes Sample oder letzter Ausblendschritt
                // abgearbeitet → der Platz ist für ein Ereignis an dieser Stelle frei.
                if voices[v].pos >= voices[v].frames || voices[v].fade == 0 { voices[v].active = false }
            } else { voices[v].active = false }
            voices[v].nextHost = segEnd
        }
    }

    #if DEBUG
    var _carried: Int { carried }
    var _activeVoices: Int { (0..<Self.slotCount).filter { voices[$0].active }.count }
    #endif
}
