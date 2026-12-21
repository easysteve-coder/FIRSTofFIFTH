import Foundation
import Atomics
import AVFoundation

// Lineare Audiospur, Etappe 3a: Wiedergabe langer Aufnahmen von der Platte, Aufnahme auf die Platte.
//
// Vorladen in Paketen (v1.20.173, ersetzt den Blockvorrat nach Codex-Prüfungen 1–6b): Ein Lese-Thread
// (`AudioStreamReader`) schreibt den fertig gemischten Klang jeder Spur in Abspielreihenfolge in Pakete
// fester Größe; die Wiedergabe (`AudioStreamTrack.render`) liest nur Pakete, die sie besitzt. Jedes
// Paket hat genau einen Besitzer; übergeben wird über zwei Warteschlangen mit je einem Schreiber und
// einem Leser. Sprungziele (Cycle, Positionieren, Start) werden vorab als eigene Paketsätze gefüllt.
// Die Wiedergabe allokiert nicht, sperrt nicht, berührt weder Datei noch Regionenkarte.

// MARK: - Regionen

/// Regionen einer Spur als lückenhafte Folge überlappungsfreier Abschnitte, nach Anfang sortiert,
/// unveränderlich (Codex STR-05). Lage und Material sind durch `AudioRegionRef.isValid` begrenzt
/// (keine Überläufe bei Umrechnung und Endframe, Codex R2-08). Überlappen sich Regionen, gewinnt die später in der Liste
/// stehende (zuletzt gelegte, wie in Logic); die verdeckte klingt dort nicht. Lage in Frames des
/// Stücks, Material in Frames der Datei.
final class AudioRegionMap {
    struct Region: Equatable {
        var songStart: Int
        var length: Int
        var file: Int
        var fileOffset: Int
        var gain: Float = 1
        var fadeIn = 0
        var fadeOut = 0
        /// Hüllkurve gehört zur ursprünglichen Region (R9u-01): Lage dieses Stücks in ihr und ihre Länge (0 = eigene
        /// Länge). Überdeckung teilt Stücke, die Blenden bleiben an den Grenzen der ganzen Region.
        var envOffset = 0
        var envLength = 0
        var songEnd: Int { songStart + length }

        /// Pegel und Blenden auf `n` gelesene Frames ab Lage `pos` in diesem Stück anwenden (Lese-Thread).
        @inline(__always) func shape(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, from pos: Int, count n: Int) {
            let total = envLength > 0 ? envLength : length
            let p0 = envOffset + pos
            let tailStart = total - fadeOut
            if p0 >= fadeIn, fadeOut == 0 || p0 + n <= tailStart {
                if gain != 1 { for j in 0..<n { l[j] *= gain; r[j] *= gain } }
                return
            }
            for j in 0..<n {
                let k = p0 + j
                var g = gain
                if k < fadeIn { g *= (Float(k) + 0.5) / Float(fadeIn) }
                if k >= tailStart { g *= (Float(total - k) - 0.5) / Float(fadeOut) }
                l[j] *= g; r[j] *= g
            }
        }
    }

    let count: Int
    private let items: UnsafeMutablePointer<Region>

    /// `regions` in Lagereihenfolge (spätere decken frühere ab).
    /// Fortlaufende Nummer der Veröffentlichung (Main), 0 = ungezählt.
    private(set) var gen: UInt64 = 0

    convenience init(_ regions: [Region], gen: UInt64) { self.init(regions); self.gen = gen }

    init(_ regions: [Region]) {
        let segs = Self.flatten(regions.filter { $0.length > 0 })
        count = segs.count
        items = .allocate(capacity: max(1, segs.count))
        items.initialize(from: segs, count: segs.count)
    }
    deinit { items.deinitialize(count: count); items.deallocate() }

    @inline(__always) subscript(i: Int) -> Region { items[i] }

    /// Erster Abschnitt, der nach `frame` endet (binäre Suche; Abschnitte überlappen nicht).
    @inline(__always)
    func first(endingAfter frame: Int) -> Int {
        var lo = 0, hi = count
        while lo < hi { let m = (lo + hi) / 2; if items[m].songEnd <= frame { lo = m + 1 } else { hi = m } }
        return lo
    }

    /// Spätere Regionen schneiden die bereits gelegten Abschnitte zurecht (Main, beim Bau).
    static func flatten(_ regions: [Region]) -> [Region] {
        var segs: [Region] = []
        for r in regions {
            var next: [Region] = []
            next.reserveCapacity(segs.count + 2)
            for s in segs {
                if s.songEnd <= r.songStart || s.songStart >= r.songEnd { next.append(s); continue }
                if s.songStart < r.songStart {
                    var a = s; a.length = r.songStart - s.songStart; next.append(a)
                }
                if s.songEnd > r.songEnd {
                    var b = s
                    let cut = r.songEnd - s.songStart
                    b.songStart = r.songEnd; b.fileOffset += cut; b.length -= cut; b.envOffset += cut
                    next.append(b)
                }
            }
            var whole = r; whole.envLength = r.envLength > 0 ? r.envLength : r.length
            next.append(whole)
            segs = next
        }
        return segs.sorted { $0.songStart < $1.songStart }
    }
}

// MARK: - Pakete (v1.20.173)

/// Warteschlange von Paketnummern mit genau einem Schreiber und einem Leser (Muster `AudioSampleRing`):
/// der Schreiber legt die Nummer ab und veröffentlicht den Index mit Release, der Leser erwirbt ihn
/// mit Acquire. Kapazität ≥ Vorrat, also nie voll (jedes Paket liegt an höchstens einer Stelle).
final class AudioPacketQueue {
    private let slots: UnsafeMutablePointer<Int32>
    private let mask: Int
    private let head = ManagedAtomic<Int>(0)          // nur Leser
    private let tail = ManagedAtomic<Int>(0)          // nur Schreiber

    init(capacity: Int) {
        var c = 1; while c < capacity { c <<= 1 }
        mask = c - 1
        slots = .allocate(capacity: c); slots.initialize(repeating: -1, count: c)
    }
    deinit { slots.deallocate() }

    @discardableResult
    func push(_ p: Int32) -> Bool {
        let t = tail.load(ordering: .relaxed)
        guard t &- head.load(ordering: .acquiring) <= mask else { return false }
        slots[t & mask] = p
        tail.store(t &+ 1, ordering: .releasing)
        return true
    }

    func pop() -> Int32? {
        let h = head.load(ordering: .relaxed)
        guard h != tail.load(ordering: .acquiring) else { return nil }
        let p = slots[h & mask]
        head.store(h &+ 1, ordering: .releasing)
        return p
    }

    var count: Int { tail.load(ordering: .acquiring) &- head.load(ordering: .acquiring) }

    #if DEBUG
    /// Nur Tests, im Ruhezustand: die Nummern in der Warteschlange.
    var _contents: [Int32] {
        var out: [Int32] = []
        var h = head.load(ordering: .acquiring)
        let t = tail.load(ordering: .acquiring)
        while h != t { out.append(slots[h & mask]); h &+= 1 }
        return out
    }
    #endif
}

// MARK: - Spur

/// Größen einer linearen Spur, aus der Abtastrate der Ausgabe abgeleitet.
struct AudioStreamConfig {
    let sampleRate: Double
    let packetFrames: Int
    /// Vorlauf der Hauptfolge (Ziel), fälliger Mindestvorlauf, Vorlauf einer Regionenänderung.
    let lead: Int, minLead: Int, editLead: Int
    /// Länge eines Sprungziel-Satzes (höchstens; das Ende der Zielfolge kürzt ihn).
    let cueFrames: Int
    /// Aufträge, die die Wiedergabe je Aufruf höchstens erteilt.
    let jobsPerRender = 8
    /// Größter Aufruf der Wiedergabe (größere teilt der Aufrufer).
    let maxCall = 4096
    /// Vorrat: Hauptfolge und neue Fassung (je Vorlauf + größter Aufruf + ein Paket Rundung), vier Sprungziele,
    /// Aufträge eines Aufrufs. Pakete sind immer voll außer am Ende einer Folge, also keine Zersplitterung.
    var packetCount: Int {
        let lp = (lead + maxCall + packetFrames - 1) / packetFrames + 1
        let cp = (cueFrames + packetFrames - 1) / packetFrames
        return 2 * lp + AudioStreamTrack.cueSlots * cp + jobsPerRender
    }

    init(sampleRate: Double = 48_000, packetFrames: Int = 1024, leadSeconds: Double = 0.5, minLeadSeconds: Double = 0.1,
         editLeadSeconds: Double = 0.1, cueSeconds: Double = 0.25) {
        self.sampleRate = sampleRate
        self.packetFrames = packetFrames
        lead = Int(sampleRate * leadSeconds)
        minLead = Int(sampleRate * minLeadSeconds)
        editLead = Int(sampleRate * editLeadSeconds)
        cueFrames = Int(sampleRate * cueSeconds)
    }
}

/// Auftrag und Ergebnis eines Pakets. Den Auftrag schreibt die Wiedergabe vor der Übergabe an den
/// Lese-Thread, das Ergebnis der Lese-Thread vor der Rückgabe; dazwischen gehört das Paket allein ihm.
struct AudioPacketHeader {
    enum Kind: UInt8 { case main, edit, cue }
    enum Cause: UInt8 { case failed, rateMismatch }
    // Auftrag
    var kind: Kind = .main
    /// Folge (Haupt/Edit) bzw. Nummer des Sprungziels.
    var seq: UInt64 = 0
    /// Satz eines Sprungziels (jede Neuanforderung zählt weiter).
    var batch: UInt64 = 0
    var start = 0
    var frames = 0
    /// Auftrag: gewünschte Generation der Karte (0 = neueste). Ergebnis: Generation, mit der gefüllt wurde
    /// (0 = keine Karte, also keine Regionen).
    var gen: UInt64 = 0
    // Ergebnis
    /// Stille Frames mit Ursache stehen in den Bitfeldern der Spur (`markBad`/`countBad`); hier nur, ob es welche gibt.
    var hasBad = false
    /// Nicht gefüllt (Codex R9a-02): 1 = Folge abgelöst oder Bereich schon vorbei, 2 = Karte nicht gehalten.
    var skipped: UInt8 = 0
}

/// Eine lineare Spur (Vertrag in ENGINEERING „Lineare Audiospur — Vorladen“).
///
/// **Die Wiedergabe entscheidet allein.** Sie besitzt alle freien Pakete, erteilt Aufträge (je Auftrag ein
/// Paket mit Lage, Länge, Art und Folge) über `jobs` an den Lese-Thread und bekommt sie gefüllt über `done`
/// zurück. Der Lese-Thread führt nur aus; er liest weder Spielstelle noch Folge noch Sprungziele. Jedes
/// Paket gehört zu jedem Zeitpunkt genau einer Seite.
final class AudioStreamTrack {
    static let cueSlots = 4
    /// Größte Abweichung von der erwarteten Lage, die als Gleichlauf-Korrektur gilt (kein Sprung); so viele
    /// Frames hinter der Spielstelle bleiben Pakete gehalten.
    static let slipLimit = 4
    let config: AudioStreamConfig
    var packetFrames: Int { config.packetFrames }
    let packetCount: Int
    private let samplesL: UnsafeMutablePointer<Float>
    private let samplesR: UnsafeMutablePointer<Float>
    private let headers: UnsafeMutablePointer<AudioPacketHeader>
    /// Bitfelder stiller Frames je Paket und Ursache (Lesefehler, falsche Rate); gehören dem Besitzer des Pakets.
    private let badBits: UnsafeMutablePointer<UInt64>
    private let badWords: Int
    /// Aufträge: dringend (Hauptfolge, neue Fassung) vor Vorbereitung (Sprungziele) — Wiedergabe → Lese-Thread.
    let urgent: AudioPacketQueue
    let background: AudioPacketQueue
    let done: AudioPacketQueue                         // Lese-Thread → Wiedergabe
    /// Genau ein Lese-Thread je Spur (Kennung des Lesers, 0 = keiner).
    let owner = ManagedAtomic<Int>(0)
    /// Namensraum der Dateikennungen dieser Spur (fest; ein Leserwechsel behält ihn, Codex R8-02).
    let files: AudioStreamFiles
    /// Laufende Folgen der Wiedergabe: Aufträge älterer Folgen führt der Lese-Thread ohne Lesen aus.
    let liveMainSeq = ManagedAtomic<UInt64>(0)
    let liveEditSeq = ManagedAtomic<UInt64>(0)
    /// Folge einer übernommenen neuen Fassung (ihre ausstehenden Aufträge gelten weiter).
    let liveEditMerged = ManagedAtomic<UInt64>(0)
    /// Nächster Frame der Wiedergabe: Aufträge, die davor enden, sind verfallen.
    let livePos = ManagedAtomic<Int>(Int.min)

    // Main → Lese-Thread (Karten) und Wiedergabe (Revision). Karten bleiben gehalten, solange die Wiedergabe
    // Aufträge mit ihrer Generation erteilen oder annehmen kann (`inUse`, Codex R8-01, R9a-04).
    private let mapsLock = NSLock()
    private var maps: [AudioRegionMap] = []           // nach Generation aufsteigend, unter mapsLock
    let mapRev = ManagedAtomic<UInt64>(0)
    /// Generationen, die die Wiedergabe benutzt (Hauptfolge, neue Fassung, vier Sätze, gelesene Revision; 0 = leer).
    let inUse = (0..<7).map { _ in ManagedAtomic<UInt64>(0) }
    /// Seqlock über die Plätze 0–5 (ungerade = Meldung läuft): Main liest sie als einen Satz (Codex R9c-02).
    /// Platz 6 ist die gesicherte Revision dieses Aufrufs (Hazard, `acquireRev`).
    let inUseEpoch = ManagedAtomic<UInt64>(0)
    /// Tempo je Kartengeneration (Ring der jüngsten, Codex R9d-05).
    static let tempoRing = 16
    private let genAtSlot = (0..<AudioStreamTrack.tempoRing).map { _ in ManagedAtomic<UInt64>(0) }
    private let tempoOfGen = (0..<AudioStreamTrack.tempoRing).map { _ in ManagedAtomic<Int>(0) }
    /// Frames je Puls je Kartengeneration: die Fassung ist das volle Paar, kein Schlüssel (R9i-08).
    private let fppOfGen = (0..<AudioStreamTrack.tempoRing).map { _ in ManagedAtomic<UInt64>(0) }
    private var acceptedFpp: UInt64 = 0
    /// Zuletzt übernommene Revision und ihr Tempo (nur Wiedergabe).
    private var acceptedRev: UInt64 = 0
    private var acceptedTempo = 0
    /// Frames, die still blieben, weil keine Karte zum gelesenen Tempo vorlag (Codex R9e-03).
    let tempoMissFrames = ManagedAtomic<Int>(0)
    private var mapCount: UInt64 = 0                  // nur Main
    /// Ende der laufenden Folge (Cycle-Ende), `Int.max` = offen.
    let runEnd = ManagedAtomic<Int>(Int.max)
    // Main → Wiedergabe: Sprungziele, je Platz eine Folgesperre (gerade = gültig) über Nummer, Lage, Ende.
    private let cueVer = (0..<AudioStreamTrack.cueSlots).map { _ in ManagedAtomic<UInt64>(0) }
    private let cueIDs = (0..<AudioStreamTrack.cueSlots).map { _ in ManagedAtomic<UInt64>(0) }
    private let cueStarts = (0..<AudioStreamTrack.cueSlots).map { _ in ManagedAtomic<Int>(0) }
    private let cueEnds = (0..<AudioStreamTrack.cueSlots).map { _ in ManagedAtomic<Int>(0) }
    private var cueCounter: UInt64 = 0                // nur Main
    // Zähler (Wiedergabe): fehlende Frames, still ausgegebene Frames nach Ursache.
    let underrunFrames = ManagedAtomic<Int>(0)
    let failedFrames = ManagedAtomic<Int>(0)
    let mismatchFrames = ManagedAtomic<Int>(0)
    /// Aufträge unterwegs (Diagnose, Tests).
    let inFlight = ManagedAtomic<Int>(0)
    /// Aufträge, die mangels freier Pakete nicht erteilt werden konnten (Größenprüfung).
    let poolExhausted = ManagedAtomic<Int>(0)

    // MARK: Zustand der Wiedergabe (nur sie)

    /// Paketliste mit nutzbarem Bereich je Eintrag, nach `from` geordnet, überlappungsfrei.
    private struct List {
        let packets: UnsafeMutablePointer<Int32>, from: UnsafeMutablePointer<Int>, to: UnsafeMutablePointer<Int>
        var count = 0
        init(_ n: Int) {
            packets = .allocate(capacity: n); packets.initialize(repeating: -1, count: n)
            from = .allocate(capacity: n); from.initialize(repeating: 0, count: n)
            to = .allocate(capacity: n); to.initialize(repeating: 0, count: n)
        }
        func free() { packets.deallocate(); from.deallocate(); to.deallocate() }
        /// Ende der lückenlosen Abdeckung ab `x` (x selbst, wenn sie dort fehlt).
        func covered(from x: Int) -> Int {
            var c = x
            for i in 0..<count where from[i] <= c && to[i] > c { c = to[i] }
            return c
        }
        mutating func insert(_ p: Int32, _ a: Int, _ b: Int) -> Bool {
            var a = a, b = b
            for i in 0..<count where from[i] < b && to[i] > a {
                if from[i] <= a { a = max(a, to[i]) } else { b = min(b, from[i]) }
            }
            guard a < b else { return false }
            var i = count
            while i > 0, from[i - 1] > a { packets[i] = packets[i - 1]; from[i] = from[i - 1]; to[i] = to[i - 1]; i -= 1 }
            packets[i] = p; from[i] = a; to[i] = b; count += 1
            return true
        }
    }
    private struct CueSet {
        var id: UInt64 = 0, start = 0, end = 0, batch: UInt64 = 0, next = 0
        var gen: UInt64 = 0                           // Karte des Satzes (Auftrag und alle Pakete)
        var hasBad = false
        var retryAt = 0                               // Aufrufzähler für erneute Anforderung bei Fehlern
        var list: List
    }
    private var freeStack: UnsafeMutablePointer<Int32>
    private var freeCount = 0
    private var rSession: UInt64 = 0
    private var rExpected = Int.min
    private var heldRev: UInt64 = 0                    // in diesem Aufruf gesicherte Revision
    private var calls = 0
    private var main: List
    private var mainSeq: UInt64 = 0
    private var mainNext = Int.min                     // nächste anzufordernde Lage der Hauptfolge
    private var mainGen: UInt64 = 0                    // Karte der laufenden Abdeckung (0 = noch keine)
    private var edit: List
    private var editSeq: UInt64 = 0
    private var editActive = false
    private var editEdge = 0, editNext = 0
    private var editRev: UInt64 = 0
    /// Folge einer übernommenen neuen Fassung: ihre noch ausstehenden Pakete gehören zur Hauptfolge.
    private var editMerged: UInt64 = 0
    private var sets: [CueSet]
    private var batchCounter: UInt64 = 0
    /// Übernommener Satz: noch ausstehende Pakete dieses Satzes gehören zur Hauptfolge.
    private var adopted: (id: UInt64, batch: UInt64, seq: UInt64)?

    init(config: AudioStreamConfig = AudioStreamConfig(), files: AudioStreamFiles = AudioStreamFiles()) {
        self.config = config
        self.files = files
        packetCount = config.packetCount
        let n = config.packetFrames * packetCount
        samplesL = .allocate(capacity: n); samplesL.initialize(repeating: 0, count: n)   // Seiten belegt
        samplesR = .allocate(capacity: n); samplesR.initialize(repeating: 0, count: n)
        headers = .allocate(capacity: packetCount); headers.initialize(repeating: AudioPacketHeader(), count: packetCount)
        urgent = AudioPacketQueue(capacity: packetCount)
        background = AudioPacketQueue(capacity: packetCount)
        done = AudioPacketQueue(capacity: packetCount)
        badWords = (config.packetFrames + 63) / 64
        badBits = .allocate(capacity: packetCount * 2 * badWords)
        badBits.initialize(repeating: 0, count: packetCount * 2 * badWords)
        freeStack = .allocate(capacity: packetCount)
        for p in 0..<packetCount { freeStack[p] = Int32(p) }
        freeCount = packetCount
        let pc = config.packetCount
        main = List(pc); edit = List(pc)
        sets = (0..<Self.cueSlots).map { _ in CueSet(list: List(pc)) }
    }

    deinit {
        samplesL.deallocate(); samplesR.deallocate(); headers.deallocate(); freeStack.deallocate(); badBits.deallocate()
        main.free(); edit.free(); for s in sets { s.list.free() }
    }

    // MARK: Main

    /// Regionen in Frames der Ausgabe (später gelegte verdecken frühere). `tempo`: Tempo, für das die Frames
    /// gelten (Host-Ticks je Puls; 0 = ohne Bindung). Die Wiedergabe übernimmt nur Fassungen ihres Tempos.
    func setRegions(_ list: [AudioRegionMap.Region], tempo: Int = 0, framesPerPulse: Double = 0) {
        mapCount &+= 1
        let m = AudioRegionMap(list, gen: mapCount)
        mapsLock.lock(); maps.append(m); mapsLock.unlock()
        let k = Int(mapCount % UInt64(Self.tempoRing))
        tempoOfGen[k].store(tempo, ordering: .relaxed)
        fppOfGen[k].store(framesPerPulse.bitPattern, ordering: .relaxed)
        genAtSlot[k].store(mapCount, ordering: .releasing)
        mapRev.store(mapCount, ordering: .sequentiallyConsistent)
        pruneMaps()
    }

    /// Main: Karten freigeben, die die Wiedergabe nicht benutzt (die neueste bleibt immer). Gehalten werden so
    /// höchstens die neueste und die sieben gemeldeten Generationen. Fehlt dem Lese-Thread dennoch eine (zwischen
    /// Auftrag und Meldung abgelöst), kommt das Paket als nicht gefüllt zurück und die Wiedergabe fordert neu an.
    ///
    /// Gelesen wird ein zusammenhängender Satz (Seqlock `inUseEpoch`): eine Fassung, die im selben Aufruf von der
    /// neuen Fassung in die Hauptfolge wechselt, steht darin an einer der beiden Stellen. Die Revision, die ein
    /// Aufruf gerade benutzt, ist vor ihrer Benutzung gesichert (Platz 6, `acquireRev`). Gelingt kein ruhiger
    /// Satz, wird diesmal nichts freigegeben.
    func pruneMaps() {
        var keep: [UInt64] = []
        var stable = false
        for _ in 0..<64 {
            let e1 = inUseEpoch.load(ordering: .sequentiallyConsistent)
            guard e1 & 1 == 0 else { continue }
            keep = inUse.map { $0.load(ordering: .sequentiallyConsistent) }
            if inUseEpoch.load(ordering: .sequentiallyConsistent) == e1 { stable = true; break }
        }
        guard stable else { return }
        mapsLock.lock()
        if let newest = maps.last?.gen { keep.append(newest) }
        maps.removeAll { !keep.contains($0.gen) }
        mapsLock.unlock()
    }

    /// Lese-Thread: Karte der Generation `gen` (0 = keine Regionen). nil = nicht (mehr) gehalten.
    func map(gen: UInt64) -> AudioRegionMap? {
        mapsLock.lock(); defer { mapsLock.unlock() }
        if gen == 0 { return nil }
        return maps.first { $0.gen == gen }
    }

    #if DEBUG
    var _heldMaps: Int { mapsLock.lock(); defer { mapsLock.unlock() }; return maps.count }
    /// Nur Tests: läuft in `render` nach den Aufträgen, vor der Nutzungsmeldung.
    var _afterIssue: (() -> Void)?
    /// Nur Tests: Rückläufer, deren Karte fehlte.
    var _missingMaps = 0
    #endif

    /// Sprungziel an Platz `slot` ankündigen (neue Nummer) bzw. leeren (nil). `end`: Ende der Folge ab dem
    /// Ziel (z. B. Cycle-Ende). Rückgabe: die Nummer für `render(…, jump:)`. Gleiche Lagen sollen nicht doppelt
    /// angekündigt werden (der Inhalt hängt nur an Lage und Karte).
    @discardableResult
    func setCue(slot: Int, start: Int?, end: Int = Int.max) -> UInt64 {
        guard (0..<Self.cueSlots).contains(slot) else { return 0 }
        var id: UInt64 = 0
        if start != nil { cueCounter &+= 1; id = cueCounter }
        let v = cueVer[slot].load(ordering: .relaxed)
        cueVer[slot].store(v &+ 1, ordering: .sequentiallyConsistent)          // ungerade: im Umbau
        cueIDs[slot].store(id, ordering: .sequentiallyConsistent)
        cueStarts[slot].store(start ?? 0, ordering: .sequentiallyConsistent)
        cueEnds[slot].store(end, ordering: .sequentiallyConsistent)
        cueVer[slot].store(v &+ 2, ordering: .sequentiallyConsistent)          // gerade: gültig
        return id
    }

    /// Nummer des angekündigten Ziels, das höchstens `tolerance` Frames von `f` beginnt (0 = keins), und seine
    /// Lage. Echtzeit: die Kante eines Cycle- oder Song-Sprungs liegt am Taktanker, gerundet wie die Ankündigung.
    @inline(__always)
    static let cueTolerance = 2
    func cue(near f: Int, tolerance: Int = AudioStreamTrack.cueTolerance) -> (id: UInt64, start: Int)? {
        for slot in 0..<Self.cueSlots {
            if let c = cue(slot), abs(c.start - f) <= tolerance { return (c.id, c.start) }
        }
        return nil
    }

    /// Ankündigung an Platz `slot` (Nummer, Lage, Ende) oder nil; nil auch, wenn gerade umgebaut wird.
    @inline(__always)
    func cue(_ slot: Int) -> (id: UInt64, start: Int, end: Int)? {
        let v1 = cueVer[slot].load(ordering: .sequentiallyConsistent)
        guard v1 & 1 == 0 else { return nil }
        let id = cueIDs[slot].load(ordering: .sequentiallyConsistent)
        let s = cueStarts[slot].load(ordering: .sequentiallyConsistent)
        let e = cueEnds[slot].load(ordering: .sequentiallyConsistent)
        guard cueVer[slot].load(ordering: .sequentiallyConsistent) == v1, id != 0 else { return nil }
        return (id, s, e)
    }

    // MARK: Lese-Thread

    @inline(__always) func header(_ p: Int32) -> UnsafeMutablePointer<AudioPacketHeader> { headers + Int(p) }

    @inline(__always) private func bits(_ p: Int32, _ cause: AudioPacketHeader.Cause) -> UnsafeMutablePointer<UInt64> {
        badBits + (Int(p) * 2 + (cause == .failed ? 0 : 1)) * badWords
    }

    /// Lese-Thread: Bitfelder des Pakets leeren.
    func clearBad(_ p: Int32) {
        bits(p, .failed).update(repeating: 0, count: 2 * badWords)
        headers[Int(p)].hasBad = false
    }

    /// Lese-Thread: Frames `[from, to)` des Pakets (relativ) als still mit Ursache markieren.
    func markBad(_ p: Int32, _ from: Int, _ to: Int, _ cause: AudioPacketHeader.Cause) {
        guard to > from else { return }
        let b = bits(p, cause)
        for i in from..<to { b[i >> 6] |= 1 << UInt64(i & 63) }
        headers[Int(p)].hasBad = true
    }

    /// Markierte Frames in `[from, to)` (relativ). Echtzeit: höchstens `packetFrames / 64` Wörter.
    @inline(__always)
    func countBad(_ p: Int32, _ from: Int, _ to: Int, _ cause: AudioPacketHeader.Cause) -> Int {
        guard to > from else { return 0 }
        let b = bits(p, cause)
        var n = 0, i = from
        while i < to {
            let w = i >> 6, lo = i & 63
            let hi = min(64, to - (w << 6))
            var m = b[w] >> UInt64(lo)
            if hi - lo < 64 { m &= (1 << UInt64(hi - lo)) - 1 }
            n += m.nonzeroBitCount
            i = (w + 1) << 6
        }
        return n
    }
    @inline(__always) func left(_ p: Int32) -> UnsafeMutablePointer<Float> { samplesL + Int(p) * packetFrames }
    @inline(__always) func right(_ p: Int32) -> UnsafeMutablePointer<Float> { samplesR + Int(p) * packetFrames }

    // MARK: Wiedergabe (Echtzeit)

    /// Stillstand: Rückläufer abholen und Sprungziele vorbereiten (der Quellknoten ruft das je Aufruf, wenn der
    /// Transport steht). Keine Ausgabe.
    func idle(tempo: Int = 0, framesPerPulse: Double = 0) {
        calls &+= 1
        let rev = acquireRev(tempo: tempo, fpp: framesPerPulse.bitPattern).rev
        collect()
        refreshCues(rev: rev)
        rExpected = Int.min                                  // die nächste Wiedergabe beginnt mit einem Sprung
        var budget = config.jobsPerRender
        requestCues(&budget, firstOnly: false)
        publishUse(main: false)
    }

    /// Generationen und Folgen, die die Wiedergabe noch benutzt, für Main (Karten freigeben) und Lese-Thread
    /// (veraltete Aufträge ohne Lesen zurückgeben).
    /// Im Stillstand (`idle`) zählt die Hauptfolge nicht: eine spätere Wiedergabe beginnt mit einem Sprung
    /// (neue Sitzung oder neue Lage) und der aktuellen Generation; fehlt sie doch, beginnt die Folge neu.
    private func publishUse(main running: Bool) {
        inUseEpoch.wrappingIncrement(ordering: .sequentiallyConsistent)
        inUse[0].store(running && mainNext != Int.min ? mainGen : 0, ordering: .sequentiallyConsistent)
        inUse[1].store(editActive ? editRev : 0, ordering: .sequentiallyConsistent)
        for k in 0..<Self.cueSlots { inUse[2 + k].store(sets[k].id != 0 ? sets[k].gen : 0, ordering: .sequentiallyConsistent) }
        inUseEpoch.wrappingIncrement(ordering: .sequentiallyConsistent)
        // Verfallsgrenze mit dem Spielraum des Gleichlaufs: Frames bis `slipLimit` hinter der Spielstelle können
        // noch gespielt werden (Codex R9c-01).
        livePos.store(running && rExpected != Int.min ? rExpected - Self.slipLimit : Int.min, ordering: .releasing)
    }

    /// Revision der Karte für diesen Aufruf, gesichert, bevor sie benutzt wird (Hazard, Codex R9c-02): erst
    /// melden, dann prüfen, ob sie noch die neueste ist. Main liest die Meldung nach dem Veröffentlichen einer
    /// neueren und behält sie. Höchstens drei Versuche; sonst bleibt die zuletzt gemeldete (der Rückweg über nicht
    /// gefüllte Rückläufer fängt den Rest).
    ///
    /// `tempo > 0`: nur eine Fassung dieses Tempos (Codex R9d-05, R9e-03). Übernommen wird die neueste, wenn sie
    /// dieses Tempo trägt und die Prüfung besteht; sonst bleibt die zuletzt übernommene — `fits` sagt, ob deren
    /// Tempo passt (sonst bleibt der Abschnitt gezählt still). `tempo == 0`: ohne Bindung (neueste). `tempo < 0`:
    /// Tempo unbekannt (Stempel wird gerade geschrieben): die zuletzt übernommene behalten, nur im Stillstand.
    /// `fpp` (Bitmuster, 0 = ohne): Frames je Puls gehören zur Fassung dazu (R9i-08).
    @inline(__always) private func acquireRev(tempo: Int = 0, fpp: UInt64 = 0) -> (rev: UInt64, fits: Bool) {
        if tempo >= 0 {
            var cand = mapRev.load(ordering: .sequentiallyConsistent)
            for _ in 0..<3 {
                let (t, f) = versionOf(cand)
                if tempo > 0, t != tempo || (fpp != 0 && f != fpp) { break }   // neueste gehört zu einer anderen Fassung
                inUse[6].store(cand, ordering: .sequentiallyConsistent)
                let again = mapRev.load(ordering: .sequentiallyConsistent)
                if again == cand {
                    acceptedRev = cand; acceptedTempo = t; acceptedFpp = f; heldRev = cand
                    return (cand, true)
                }
                cand = again
            }
        }
        // Zuletzt übernommene (fehlt ihre Karte inzwischen, greift der Rückweg über nicht gefüllte Rückläufer).
        inUse[6].store(acceptedRev, ordering: .sequentiallyConsistent)
        heldRev = acceptedRev
        return (acceptedRev, tempo <= 0 || (acceptedTempo == tempo && (fpp == 0 || acceptedFpp == fpp)))
    }

    @inline(__always) private func versionOf(_ gen: UInt64) -> (Int, UInt64) {
        let k = Int(gen % UInt64(Self.tempoRing))
        let t = tempoOfGen[k].load(ordering: .relaxed), f = fppOfGen[k].load(ordering: .relaxed)
        return genAtSlot[k].load(ordering: .acquiring) == gen ? (t, f) : (-1, 0)
    }

    /// Folgen für den Lese-Thread sichtbar machen, bevor ihre ersten Aufträge erteilt werden (Codex R9a-02).
    @inline(__always) private func publishSeqs() {
        liveMainSeq.store(mainSeq, ordering: .releasing)
        liveEditSeq.store(editSeq, ordering: .releasing)
        liveEditMerged.store(editMerged, ordering: .releasing)
    }

    /// Addiert den Klang der Spur über `[frame, frame + n)` auf `l`/`r`. Der Bereich ist zusammenhängend;
    /// Kanten (Start, Sprung, Stopp) teilt der Aufrufer, eine Kante am exklusiven Ende gehört zum nächsten
    /// Aufruf. `jump`: Nummer des Sprungziels, das der Transport an genau dieser Kante ausführt (0 = keins).
    /// Sprung ist jede neue Sitzung, jede Abweichung von der erwarteten Lage und jedes `jump ≠ 0`.
    func render(session: UInt64, frame f: Int, frames n: Int, jump: UInt64 = 0, tempo: Int = 0, framesPerPulse: Double = 0,
                l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>) {
        guard n > 0 else { return }
        calls &+= 1
        if session != rSession { rSession = session; rExpected = Int.min }
        let (rev, fits) = acquireRev(tempo: tempo, fpp: framesPerPulse.bitPattern)
        guard fits else {
            // Keine Karte zum Tempo der Quelle: gezählt still, Neuansatz mit der passenden Fassung (R9e-03).
            tempoMissFrames.wrappingIncrement(by: n, ordering: .relaxed)
            collect()
            rExpected = Int.min
            publishUse(main: false)
            return
        }
        collect()
        refreshCues(rev: rev)
        // Kleine Abweichungen (Gleichlauf zur Hostuhr, höchstens `slipLimit`) sind kein Sprung.
        if jump != 0 || rExpected == Int.min || abs(f - rExpected) > Self.slipLimit { jumpTo(f, n, cue: jump, rev: rev) }
        updateEdit(f, n, rev: rev)
        mix(f, n, l, r)
        rExpected = f + n
        // Wiederanlauf (Codex R9a-03): was vor dem nächsten Aufruf liegt, ist vorbei; angefordert wird ab dort.
        if mainNext != Int.min, mainNext < rExpected { mainNext = rExpected }
        var budget = config.jobsPerRender
        requestMain(&budget, upTo: f + n + config.minLead)
        requestEdit(&budget, pos: f + n)
        requestCues(&budget, firstOnly: true)
        requestMain(&budget, upTo: f + n + config.lead)
        requestCues(&budget, firstOnly: false)
        #if DEBUG
        _afterIssue?()                                       // Tests: Lese-Thread bzw. Main zwischen Auftrag und Meldung
        #endif
        publishUse(main: true)
    }

    // MARK: Pakete

    private func recycle(_ p: Int32) { freeStack[freeCount] = p; freeCount += 1 }
    private func recycle(_ list: inout List) {
        for i in 0..<list.count { recycle(list.packets[i]) }
        list.count = 0
    }

    /// Erledigte Aufträge abholen (höchstens die beim Eintritt vorhandenen) und einordnen.
    private func collect() {
        var budget = done.count
        while budget > 0, let p = done.pop() {
            budget -= 1
            inFlight.wrappingDecrement(ordering: .relaxed)
            let h = headers[Int(p)]
            if h.skipped != 0 {
                #if DEBUG
                if h.skipped == 2 { _missingMaps += 1 }
                #endif
                requeue(h); recycle(p); continue
            }
            switch h.kind {
            case .main:
                // Nur Pakete der laufenden Folge aus ihrer Karte; eine neuere Karte kommt über die Edit-Kante.
                if !(h.seq == mainSeq && h.gen == mainGen && main.insert(p, h.start, h.start + h.frames)) { recycle(p) }
            case .edit:
                if editActive, h.seq == editSeq, h.gen == editRev, h.start + h.frames > editEdge,
                   edit.insert(p, max(h.start, editEdge), h.start + h.frames) {
                } else if editMerged != 0, h.seq == editMerged, h.gen == mainGen, main.insert(p, h.start, h.start + h.frames) {
                } else { recycle(p) }
            case .cue:
                if let a = adopted, a.id == h.seq, a.batch == h.batch, a.seq == mainSeq {
                    if !(h.gen == mainGen && main.insert(p, h.start, h.start + h.frames)) { recycle(p) }
                    continue
                }
                guard let k = sets.firstIndex(where: { $0.id == h.seq && $0.batch == h.batch }) else { recycle(p); continue }
                if h.gen != sets[k].gen { recycle(p); restartSet(k); continue }    // Karte nicht mehr gehalten: neu
                if h.hasBad { sets[k].hasBad = true; sets[k].retryAt = calls &+ 500 }
                if !sets[k].list.insert(p, h.start, h.start + h.frames) { recycle(p) }
            }
        }
    }

    /// Nicht gefüllter Rückläufer (Codex R9a-02): ist sein Bereich noch nötig, wird er neu angefordert. Fehlt der
    /// Hauptfolge ihre Karte (Stillstand dazwischen), beginnt sie mit dem nächsten Aufruf neu.
    private func requeue(_ h: AudioPacketHeader) {
        // Zuerst zuordnen, dann den Bedarf im Zeitbereich der Folge prüfen (Codex R9c-04). Ein vorbereiteter Satz
        // liegt in der Zukunft (Sprungziel): er wird immer neu angefordert.
        if h.kind == .cue, !(adopted.map { $0.id == h.seq && $0.batch == h.batch && $0.seq == mainSeq } ?? false) {
            if let k = sets.firstIndex(where: { $0.id == h.seq && $0.batch == h.batch }) { restartSet(k) }
            return
        }
        if h.kind == .edit, editActive, h.seq == editSeq {
            editNext = min(editNext, max(h.start, editEdge))
            return
        }
        // Hauptfolge (auch übernommene Fassung bzw. übernommener Satz).
        let inMain = (h.kind == .main && h.seq == mainSeq)
            || (h.kind == .edit && editMerged != 0 && h.seq == editMerged)
            || h.kind == .cue
        guard inMain else { return }
        let pos = rExpected == Int.min ? Int.min : rExpected - Self.slipLimit
        guard pos == Int.min || h.start + h.frames > pos else { return }
        if h.skipped == 2 { rExpected = Int.min; return }
        mainNext = min(mainNext, pos == Int.min ? h.start : max(h.start, pos))
    }

    /// Sprungziele mit der Tabelle abgleichen. Zurückgezogene Sätze bleiben übernehmbar, bis ihr Platz für eine
    /// neue Ankündigung gebraucht wird; Sätze aus älterer Karte oder mit Fehlern (nach Wartezeit) neu.
    private func refreshCues(rev: UInt64) {
        for slot in 0..<Self.cueSlots {
            guard let c = cue(slot) else { continue }
            if sets.contains(where: { $0.id == c.id }) { continue }
            // Platz: freier, sonst einer, der nicht mehr angekündigt ist (ohne Speicheranforderung).
            var k = -1
            for j in 0..<Self.cueSlots where sets[j].id == 0 { k = j; break }
            if k < 0 {
                for j in 0..<Self.cueSlots where !isAnnounced(sets[j].id) { k = j; break }
            }
            guard k >= 0 else { continue }
            recycle(&sets[k].list)
            batchCounter &+= 1
            sets[k].id = c.id; sets[k].start = c.start
            sets[k].end = c.start + min(config.cueFrames, max(0, c.end - c.start))
            sets[k].batch = batchCounter; sets[k].next = c.start; sets[k].gen = rev; sets[k].hasBad = false
        }
        for k in 0..<Self.cueSlots where sets[k].id != 0 {
            if sets[k].gen != rev { restartSet(k) }
            else if sets[k].hasBad, calls >= sets[k].retryAt { restartSet(k) }
        }
    }

    private func isAnnounced(_ id: UInt64) -> Bool {
        for slot in 0..<Self.cueSlots where cue(slot)?.id == id { return true }
        return false
    }

    /// Satz neu anfordern (mit der aktuellen Karte).
    private func restartSet(_ k: Int) {
        recycle(&sets[k].list)
        batchCounter &+= 1
        sets[k].batch = batchCounter; sets[k].next = sets[k].start; sets[k].hasBad = false
        sets[k].gen = heldRev                                // gesichert in diesem Aufruf (R9c-02)
    }

    /// Neue Folge. Übernommen wird nur der Satz mit genau der Nummer `id`, der an `f` beginnt, mit der aktuellen
    /// Karte gefüllt ist und ab `f` ein lückenloses Präfix hat. Das Präfix klingt; fehlt im ersten Aufruf mehr,
    /// ist der Rest still und gezählt. Die Hauptfolge fordert ab dem Ende des Präfixes dringend an.
    private func jumpTo(_ f: Int, _ n: Int, cue id: UInt64, rev: UInt64) {
        recycle(&main)
        recycle(&edit); editActive = false; editMerged = 0
        adopted = nil
        mainSeq &+= 1
        // Die alte Spielstelle gilt nicht für die neue Folge: Verfall aus, bis `publishUse` die neue meldet; erst
        // dann die Folge veröffentlichen (Codex R9c-01).
        livePos.store(Int.min, ordering: .releasing)
        publishSeqs()
        // Ohne Satz klingt dieser Aufruf nicht; angefordert wird ab dem nächsten (Codex R9a-03).
        mainNext = f + n; mainGen = rev
        // Ein Satz, der höchstens `cueTolerance` Frames vor der Lage beginnt, deckt sie mit (Kartenpfad, R47-03: die
        // berechnete Lage gilt, nicht die Lage des Ziels).
        guard id != 0, let k = sets.firstIndex(where: { $0.id == id }), sets[k].start <= f, f - sets[k].start <= Self.cueTolerance,
              sets[k].gen == rev, sets[k].list.count > 0, sets[k].list.covered(from: f) > f else { return }
        // Satz wird Hauptfolge (Besitz bleibt bei der Wiedergabe).
        swap(&main, &sets[k].list)
        mainGen = sets[k].gen
        // Fortsetzung am Ende der fertigen Deckung, dringend angefordert (Codex R8-03): der noch ausstehende
        // Rest des Satzes steht in der Vorbereitungs-Warteschlange und käme womöglich zu spät. Trifft er doch
        // ein, nimmt die Hauptfolge, was noch fehlt (Überlappung wird verworfen).
        mainNext = main.covered(from: f)
        adopted = (id, sets[k].batch, mainSeq)
        // Für den nächsten Durchgang (Cycle) neu vorbereiten.
        restartSet(k)
    }

    /// Regionenänderung: die neue Fassung gilt sicher ab der Kante `editEdge` (Spielstelle + editLead). Sie wird
    /// erst übernommen, wenn sie ab der Kante lückenlos bis zum Ende dieses Aufrufs vorliegt; sonst rückt die
    /// Kante weiter (die alte Fassung bleibt bis dahin hörbar). Pakete, die der Lese-Thread nach der Änderung
    /// schon mit der neuen Karte gefüllt hat, können davor gelten.
    private func updateEdit(_ f: Int, _ n: Int, rev: UInt64) {
        if rev > mainGen, !editActive || editRev < rev {
            recycle(&edit)
            editActive = true; editSeq &+= 1; editRev = rev
            publishSeqs()
            editEdge = max(f, f + config.editLead); editNext = editEdge
        }
        guard editActive, f + n > editEdge else { return }
        let need = f + n
        if edit.covered(from: editEdge) >= need {
            // Übernahme: alte Abdeckung ab der Kante weg, neue Fassung hinein.
            var i = 0
            while i < main.count {
                if main.from[i] >= editEdge {
                    recycle(main.packets[i])
                    for j in i..<(main.count - 1) {
                        main.packets[j] = main.packets[j + 1]; main.from[j] = main.from[j + 1]; main.to[j] = main.to[j + 1]
                    }
                    main.count -= 1
                } else {
                    if main.to[i] > editEdge { main.to[i] = editEdge }
                    i += 1
                }
            }
            for j in 0..<edit.count where !main.insert(edit.packets[j], edit.from[j], edit.to[j]) { recycle(edit.packets[j]) }
            edit.count = 0
            mainSeq &+= 1                                  // ausstehende alte Aufträge sind überholt
            adopted = nil
            mainNext = editNext; mainGen = editRev
            editMerged = editSeq                           // ausstehende Pakete der neuen Fassung gehören jetzt dazu
            editActive = false
            publishSeqs()
        } else {
            // Verspätet: die Kante rückt an das Ende dieses Aufrufs (die alte Fassung spielt bis dahin);
            // bereits Gefülltes ab der neuen Kante bleibt.
            let newEdge = need
            var i = 0
            while i < edit.count {
                if edit.to[i] <= newEdge {
                    recycle(edit.packets[i])
                    for j in i..<(edit.count - 1) {
                        edit.packets[j] = edit.packets[j + 1]; edit.from[j] = edit.from[j + 1]; edit.to[j] = edit.to[j + 1]
                    }
                    edit.count -= 1
                } else {
                    if edit.from[i] < newEdge { edit.from[i] = newEdge }
                    i += 1
                }
            }
            editEdge = newEdge
            if editNext < newEdge { editNext = newEdge }
        }
    }

    private func issue(_ kind: AudioPacketHeader.Kind, seq: UInt64, batch: UInt64 = 0, gen: UInt64, start: Int, frames: Int) -> Bool {
        guard frames > 0 else { return false }
        guard freeCount > 0 else { poolExhausted.wrappingIncrement(ordering: .relaxed); return false }
        freeCount -= 1
        let p = freeStack[freeCount]
        headers[Int(p)] = AudioPacketHeader()
        headers[Int(p)].kind = kind; headers[Int(p)].seq = seq; headers[Int(p)].batch = batch
        headers[Int(p)].start = start; headers[Int(p)].frames = frames; headers[Int(p)].gen = gen
        inFlight.wrappingIncrement(ordering: .relaxed)
        if !(kind == .cue ? background : urgent).push(p) { inFlight.wrappingDecrement(ordering: .relaxed); recycle(p); return false }
        return true
    }

    private func requestMain(_ budget: inout Int, upTo target: Int) {
        guard mainNext != Int.min else { return }
        // Die alte Fassung läuft weiter, bis die neue übernommen ist (verspätete Edits lassen keine Lücke).
        let stop = runEnd.load(ordering: .relaxed)
        let end = min(target, stop)
        while budget > 0, mainNext < end {
            // Schon gedeckt (nach einer Rückforderung): nicht noch einmal lesen (Codex R9c-04).
            let have = main.covered(from: mainNext)
            if have > mainNext { mainNext = have; continue }
            let len = min(packetFrames, stop - mainNext)
            guard issue(.main, seq: mainSeq, gen: mainGen, start: mainNext, frames: len) else { return }
            mainNext += len; budget -= 1
        }
    }

    private func requestEdit(_ budget: inout Int, pos: Int) {
        guard editActive else { return }
        // Volle Pakete (nur das Folgenende kürzt), sonst zersplittert der Vorlauf bei kleinen Aufrufen.
        let stop = runEnd.load(ordering: .relaxed)
        let end = min(pos + config.lead, stop)
        while budget > 0, editNext < end {
            let len = min(packetFrames, stop - editNext)
            guard issue(.edit, seq: editSeq, gen: editRev, start: editNext, frames: len) else { return }
            editNext += len; budget -= 1
        }
    }

    /// Erst je Ziel ein Paket (reihum), dann der Rest.
    private func requestCues(_ budget: inout Int, firstOnly: Bool) {
        var progressed = true
        while budget > 0, progressed {
            progressed = false
            for k in 0..<Self.cueSlots where budget > 0 && sets[k].id != 0 && sets[k].next < sets[k].end {
                if firstOnly, sets[k].next > sets[k].start { continue }
                let len = min(packetFrames, sets[k].end - sets[k].next)
                guard issue(.cue, seq: sets[k].id, batch: sets[k].batch, gen: sets[k].gen, start: sets[k].next, frames: len) else { return }
                sets[k].next += len; budget -= 1; progressed = true
            }
            if firstOnly { return }
        }
    }

    // MARK: Mischen

    private func mix(_ f: Int, _ n: Int, _ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>) {
        let end = f + n
        var cursor = f
        var drop = 0
        for i in 0..<main.count {
            let from = main.from[i], to = main.to[i]
            if to <= f { if to <= f - Self.slipLimit, drop == i { drop = i + 1 }; continue }
            if from >= end { break }
            if from > cursor { underrunFrames.wrappingIncrement(by: from - cursor, ordering: .relaxed) }
            let a = max(cursor, from), b = min(end, to)
            if a < b {
                let p = main.packets[i]
                let h = headers[Int(p)]
                let off = a - h.start, dst = a - f
                let pl = left(p) + off, pr = right(p) + off
                for j in 0..<(b - a) { l[dst + j] += pl[j]; r[dst + j] += pr[j] }
                if h.hasBad {
                    let nf = countBad(p, off, off + (b - a), .failed), nm = countBad(p, off, off + (b - a), .rateMismatch)
                    if nf > 0 { failedFrames.wrappingIncrement(by: nf, ordering: .relaxed) }
                    if nm > 0 { mismatchFrames.wrappingIncrement(by: nm, ordering: .relaxed) }
                }
                cursor = b
            }
            if to <= end - Self.slipLimit, drop == i { drop = i + 1 }
        }
        if cursor < end { underrunFrames.wrappingIncrement(by: end - cursor, ordering: .relaxed) }
        if drop > 0 {
            for i in 0..<drop { recycle(main.packets[i]) }
            for i in drop..<main.count {
                main.packets[i - drop] = main.packets[i]; main.from[i - drop] = main.from[i]; main.to[i - drop] = main.to[i]
            }
            main.count -= drop
        }
    }

    #if DEBUG
    /// Nur Tests: jedes Paket genau einmal — frei, unterwegs (Auftrag oder Rückgabe) oder in einer Liste.
    /// Im Ruhezustand (kein Durchlauf, keine Wiedergabe): jede Nummer genau einmal — frei, in einer Liste der
    /// Wiedergabe oder in einer der drei Warteschlangen; `inFlight` gleich der Zahl in den Warteschlangen.
    var _ownershipIsExact: Bool {
        var seen = [Int](repeating: 0, count: packetCount)
        for i in 0..<freeCount { seen[Int(freeStack[i])] += 1 }
        for i in 0..<main.count { seen[Int(main.packets[i])] += 1 }
        for i in 0..<edit.count { seen[Int(edit.packets[i])] += 1 }
        for s in sets { for i in 0..<s.list.count { seen[Int(s.list.packets[i])] += 1 } }
        let queued = urgent._contents + background._contents + done._contents
        for p in queued { seen[Int(p)] += 1 }
        return seen.allSatisfy { $0 == 1 } && queued.count == inFlight.load(ordering: .relaxed)
    }
    #endif
}

// MARK: - Dateien

/// Dateien der linearen Spuren. Main meldet an, der Lese-Thread öffnet und liest.
final class AudioStreamFiles: @unchecked Sendable {
    /// `frames`: gelesen, ein Rest liegt hinter dem Dateiende. `partial(got, expected)`: weniger gelesen, als
    /// die Datei bis zu ihrem Ende zusagt (`expected`); dahinter Dateiende.
    /// `thrown(expected, length)`: der Read warf nach der Längenprüfung; Fehler bis zum bekannten Dateiende
    /// (`length` Frames), dann Wartezeit.
    enum ReadResult: Equatable { case frames(Int), partial(Int, Int), thrown(Int, Int), endOfFile, failed, rateMismatch }
    /// Leser, dem die Kapsel gehört (geöffnete Dateien, Puffer; 0 = keiner).
    let owner = ManagedAtomic<Int>(0)

    private let lock = NSLock()
    private var urls: [Int: URL] = [:]
    private var nextID = 1
    private var open: [Int: AVAudioFile] = [:]        // nur Lese-Thread
    private var buffer: AVAudioPCMBuffer?             // nur Lese-Thread

    /// Main: Datei anmelden; Rückgabe ist die Kennung für Regionen.
    func register(_ url: URL) -> Int {
        lock.lock(); defer { lock.unlock() }
        if let (id, _) = urls.first(where: { $0.value == url }) { return id }
        let id = nextID; nextID += 1; urls[id] = url
        return id
    }

    func url(_ id: Int) -> URL? { lock.lock(); defer { lock.unlock() }; return urls[id] }

    /// Lese-Thread: `frames` Frames ab `start` lesen (Mono wird verdoppelt). Hinter dem Dateiende
    /// `.endOfFile` (gilt als Stille), nicht lesbar `.failed`.
    func read(_ id: Int, start: Int, frames: Int, l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>,
              expectedRate: Double? = nil) -> ReadResult {
        guard let f = file(id), start >= 0 else { return .failed }
        // Keine Umrechnung der Abtastrate in diesem Schritt (Aufnahmen entstehen in der Rate des Geräts).
        if let want = expectedRate, abs(f.processingFormat.sampleRate - want) > 0.5 { return .rateMismatch }
        guard Int64(start) < f.length else { return .endOfFile }
        let n = AVAudioFrameCount(min(Int64(frames), f.length - Int64(start)))
        if buffer == nil || buffer!.format != f.processingFormat || buffer!.frameCapacity < n {
            buffer = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(max(Int(n), frames)))
        }
        guard let buf = buffer else { return .failed }
        f.framePosition = AVAudioFramePosition(start)
        var k = n
        #if DEBUG
        if let lim = _limitRead { k = AVAudioFrameCount(max(0, min(Int(n), lim(Int(n))))) }
        #endif
        if k > 0 {
            do {
                #if DEBUG
                if _throwRead?(Int(n)) == true { throw CocoaError(.fileReadUnknown) }
                #endif
                try f.read(into: buf, frameCount: k)
            } catch { open[id] = nil; return .thrown(Int(n), Int(f.length)) }
        } else { buf.frameLength = 0 }
        guard let ch = buf.floatChannelData else { return .failed }
        let got = Int(buf.frameLength)
        let right = buf.format.channelCount > 1 ? ch[1] : ch[0]
        l.update(from: ch[0], count: got)
        r.update(from: right, count: got)
        if got == Int(n) { return .frames(got) }
        open[id] = nil                                   // neu öffnen beim nächsten Versuch
        return .partial(got, Int(n))                     // auch null Frames: das bekannte Dateiende gilt (R9a-05)
    }

    /// Lese-Thread: geöffnete Datei schließen (nach einem Fehler neu öffnen).
    func close(_ id: Int) { open[id] = nil }

    #if DEBUG
    /// Nur Tests: höchstens so viele Frames liefern (simuliert einen kurzen Read ohne Fehler).
    var _limitRead: ((Int) -> Int)?
    /// Nur Tests: jeder Read wirft (nach der Längenprüfung).
    var _throwRead: ((Int) -> Bool)?
    /// Nur Tests: Zahl der geöffneten Dateien.
    var _openCount: Int { open.count }
    #endif

    private func file(_ id: Int) -> AVAudioFile? {
        if let f = open[id] { return f }
        guard let u = url(id), let f = try? AVAudioFile(forReading: u, commonFormat: .pcmFormatFloat32, interleaved: false)
        else { return nil }
        open[id] = f
        return f
    }
}

// MARK: - Lese-Thread

/// Führt die Aufträge aller angemeldeten Spuren aus (Vertrag in ENGINEERING „Lineare Audiospur — Vorladen“).
/// Er entscheidet nichts über Lage, Folge oder Ziele: je Auftrag füllt er das Paket aus genau der verlangten
/// Karte der Spur und schreibt Generation und stille Frames mit Ursache. Genau ein Arbeiter (Codex STR-03);
/// je Spur und je Dateinamensraum genau ein Leser (`owner`).
///
/// Zuteilung: Spuren reihum mit wechselndem Anfang, je Runde ein Auftrag je Spur, dringende Aufträge
/// (Hauptfolge, neue Fassung) vor Vorbereitung (Ziele). Aufträge einer abgelösten Folge gehen ohne Lesen
/// zurück. Arbeitsgrenze je Durchlauf: `maxPacketsPerPass` Pakete und `maxReadsPerPass` Dateizugriffe, wobei
/// das Paket, in dem die Lesegrenze erreicht wird, noch fertig gefüllt wird (höchstens so viele weitere
/// Zugriffe, wie Abschnitte in ein Paket fallen, also ≤ `packetFrames`).
final class AudioStreamReader: @unchecked Sendable {
    let sampleRate: Double
    let maxPacketsPerPass: Int
    let maxReadsPerPass: Int
    /// Entnommene Aufträge je Durchlauf, gefüllt oder nicht (harte Grenze, Codex R9c-03).
    let maxTakesPerPass: Int
    /// Wartezeit nach einem Lesefehler einer Datei (Durchläufe).
    let retryPasses: Int
    private let id: Int
    private static let ids = ManagedAtomic<Int>(1)
    private let lock = NSLock()
    private var tracks: [AudioStreamTrack] = []
    private let lifecycle = NSLock()
    private var shouldRun = false
    private var workerAlive = false
    private let passLock = NSLock()
    /// Gefüllte Pakete seit dem Anlegen (Diagnose, Tests).
    let produced = ManagedAtomic<Int>(0)
    /// Dateizugriffe seit dem Anlegen (Diagnose, Tests).
    let readCount = ManagedAtomic<Int>(0)
    /// Ohne Lesen zurückgegebene Aufträge (abgelöst, verfallen, Karte fehlt).
    let skippedCount = ManagedAtomic<Int>(0)
    // nur unter passLock
    private struct FileKey: Hashable { let space: ObjectIdentifier; let file: Int }
    /// Datei → Durchlauf des Fehlers und, wenn bekannt, ihre Länge in Frames (Fehler nur bis dorthin, R9c-05).
    private var failedFiles: [FileKey: (pass: Int, length: Int?)] = [:]
    private var passNumber = 0
    private var reads = 0
    private var rotation = 0

    init(sampleRate: Double = 48_000, maxPacketsPerPass: Int = 96, maxReadsPerPass: Int = 512, retryPasses: Int = 500,
         maxTakesPerPass: Int? = nil) {
        self.sampleRate = sampleRate
        self.maxPacketsPerPass = maxPacketsPerPass
        self.maxTakesPerPass = maxTakesPerPass ?? 4 * maxPacketsPerPass
        self.maxReadsPerPass = maxReadsPerPass
        self.retryPasses = retryPasses
        id = Self.ids.loadThenWrappingIncrement(ordering: .relaxed)
    }

    /// Ein zerstörter Leser gibt seine Spuren und Namensräume frei (Codex R8-06).
    deinit {
        for t in tracks {
            _ = t.owner.compareExchange(expected: id, desired: 0, ordering: .releasing)
            _ = t.files.owner.compareExchange(expected: id, desired: 0, ordering: .releasing)
        }
    }

    /// Anmelden. Scheitert, wenn die Spur oder ihr Dateinamensraum einem anderen Leser gehört oder die Rate
    /// nicht passt.
    @discardableResult
    func add(_ t: AudioStreamTrack) -> Bool {
        guard abs(t.config.sampleRate - sampleRate) < 0.5 else { return false }
        lock.lock(); defer { lock.unlock() }
        if tracks.contains(where: { $0 === t }) { return true }
        let filesMine = t.files.owner.load(ordering: .acquiring) == id
        if !filesMine, !t.files.owner.compareExchange(expected: 0, desired: id, ordering: .acquiringAndReleasing).exchanged {
            return false
        }
        guard t.owner.compareExchange(expected: 0, desired: id, ordering: .acquiringAndReleasing).exchanged else {
            if !filesMine, !tracks.contains(where: { $0.files === t.files }) { t.files.owner.store(0, ordering: .releasing) }
            return false
        }
        tracks.append(t)
        return true
    }

    /// Abmelden; kehrt erst zurück, wenn kein Durchlauf die Spur mehr benutzt (auch bei gleichzeitigen
    /// Aufrufen: alle warten auf denselben Durchlauf). Wartende Aufträge bleiben in den Warteschlangen und
    /// führt der nächste Leser aus; der Dateinamensraum geht mit der Spur.
    func remove(_ t: AudioStreamTrack) {
        passLock.lock(); defer { passLock.unlock() }
        // „Letzte Spur des Namensraums“ und Freigabe unter derselben Sperre wie `add` (Codex R9a-01).
        lock.lock(); defer { lock.unlock() }
        guard tracks.contains(where: { $0 === t }) else { return }
        tracks.removeAll { $0 === t }
        if !tracks.contains(where: { $0.files === t.files }) {
            let space = ObjectIdentifier(t.files)
            failedFiles = failedFiles.filter { $0.key.space != space }      // Fehlerwartezeit endet mit dem Namensraum
            t.files.owner.store(0, ordering: .releasing)
        }
        t.owner.store(0, ordering: .releasing)
    }

    var isWorkerAlive: Bool { lifecycle.lock(); defer { lifecycle.unlock() }; return workerAlive }

    func start() {
        lifecycle.lock(); defer { lifecycle.unlock() }
        shouldRun = true
        guard !workerAlive else { return }
        workerAlive = true
        let t = Thread { [self] in
            while true {
                lifecycle.lock()
                if !shouldRun { workerAlive = false; lifecycle.unlock(); return }
                lifecycle.unlock()
                if pass() == 0 { usleep(2_000) }
            }
        }
        t.name = "FoF Audio-Lesen"
        t.qualityOfService = .userInitiated
        t.start()
    }

    func stop() { lifecycle.lock(); shouldRun = false; lifecycle.unlock() }

    #if DEBUG
    /// Nur Tests: läuft vor dem Füllen jedes Pakets.
    var _beforeFill: (() -> Void)?
    #endif

    /// Ein Durchlauf. Rückgabe: ausgeführte Aufträge.
    @discardableResult
    func pass() -> Int {
        passLock.lock(); defer { passLock.unlock() }
        passNumber &+= 1
        reads = 0
        lock.lock(); let list = tracks; lock.unlock()
        guard !list.isEmpty else { return 0 }
        rotation = (rotation &+ 1) % list.count
        var n = 0, taken = 0, progressed = true
        while progressed, n < maxPacketsPerPass, reads < maxReadsPerPass, taken < maxTakesPerPass {
            progressed = false
            for j in 0..<list.count where n < maxPacketsPerPass && reads < maxReadsPerPass && taken < maxTakesPerPass {
                let t = list[(rotation + j) % list.count]
                guard let p = t.urgent.pop() ?? t.background.pop() else { continue }
                taken += 1
                // Nicht gefüllte Rückläufer (abgelöst, verfallen) kosten kein Lesen und zählen nicht gegen die
                // Paketgrenze (Codex R9a-03); ihre Zahl ist durch den Vorrat der Spur begrenzt.
                switch fill(t, p) {
                case .filled: n += 1
                case .tail: break                            // nur der Spielraum des Gleichlaufs gelesen
                case .skipped: skippedCount.wrappingIncrement(ordering: .relaxed)
                }
                t.done.push(p)
                progressed = true
            }
        }
        produced.wrappingIncrement(by: n, ordering: .relaxed)
        return n
    }

    enum FillResult { case filled, tail, skipped }

    /// Paket `p` mit dem gemischten Klang der Regionen über den Auftragsbereich füllen. Liegt der Auftrag ganz vor
    /// der nächsten Spielstelle, wird nur der Spielraum des Gleichlaufs (`slipLimit` Frames) gelesen; das zählt
    /// nicht gegen die Paketgrenze (sonst hinge die Wiedergabe bei knappem Budget dauerhaft ein Paket zurück).
    @discardableResult
    private func fill(_ t: AudioStreamTrack, _ p: Int32) -> FillResult {
        #if DEBUG
        _beforeFill?()
        #endif
        let h = t.header(p)
        t.clearBad(p)
        h.pointee.skipped = 0
        // Abgelöste Folge oder Bereich schon vorbei: ohne Lesen zurück, ausdrücklich als nicht gefüllt. Erst die
        // Folge (Erwerb), dann die Spielstelle: wer die neue Folge sieht, sieht auch die beim Sprung gelöschte
        // Spielstelle oder eine spätere (Codex R9c-01).
        let mainSeq = t.liveMainSeq.load(ordering: .acquiring)
        let editSeq = t.liveEditSeq.load(ordering: .acquiring), merged = t.liveEditMerged.load(ordering: .acquiring)
        let pos = t.livePos.load(ordering: .acquiring)
        let expired = pos != Int.min && h.pointee.start + h.pointee.frames <= pos
        switch h.pointee.kind {
        case .main where h.pointee.seq != mainSeq || expired:
            h.pointee.skipped = 1; return .skipped
        case .edit where (h.pointee.seq != editSeq && h.pointee.seq != merged) || expired:
            h.pointee.skipped = 1; return .skipped
        default: break
        }
        // Nur noch der Spielraum: Frames vor `pos` spielt diese Folge nie mehr (sie bleiben still).
        let tailOnly = h.pointee.kind != .cue && pos != Int.min
            && h.pointee.start + h.pointee.frames <= pos + AudioStreamTrack.slipLimit
        let start = h.pointee.start, frames = h.pointee.frames
        let from = tailOnly ? max(start, pos) : start
        let result: FillResult = tailOnly ? .tail : .filled
        let l = t.left(p), r = t.right(p)
        l.update(repeating: 0, count: t.packetFrames); r.update(repeating: 0, count: t.packetFrames)
        let want = h.pointee.gen
        guard want != 0 else { return result }               // Generation 0: keine Regionen, Stille
        guard let map = t.map(gen: want) else {
            h.pointee.skipped = 2                            // nicht gehalten: die Wiedergabe fordert neu an
            return .skipped
        }
        let space = ObjectIdentifier(t.files)
        let end = start + frames
        var i = map.first(endingAfter: from)
        while i < map.count {
            let reg = map[i]; i += 1
            if reg.songStart >= end { break }
            let a = max(from, reg.songStart), b = min(end, reg.songEnd)
            guard a < b else { continue }
            let dl = l + (a - start), dr = r + (a - start)
            let key = FileKey(space: space, file: reg.file)
            if let f = failedFiles[key], passNumber &- f.pass < retryPasses {
                // Hinter dem bekannten Dateiende ist es Stille, kein Fehler.
                var stop = b
                if let len = f.length { stop = min(b, max(a, reg.songStart + (len - reg.fileOffset))) }
                if stop > a { t.markBad(p, a - start, stop - start, .failed) }
                continue
            }
            reads += 1
            readCount.wrappingIncrement(ordering: .relaxed)
            switch t.files.read(reg.file, start: reg.fileOffset + (a - reg.songStart), frames: b - a, l: dl, r: dr,
                                expectedRate: sampleRate) {
            case .frames(let got):
                failedFiles[key] = nil
                reg.shape(dl, dr, from: a - reg.songStart, count: got)
            case .partial(let got, let expected):            // kürzer als die Datei zusagt: nur das Fehlende
                reg.shape(dl, dr, from: a - reg.songStart, count: got)
                t.markBad(p, a - start + got, a - start + expected, .failed)
            case .thrown(let expected, let length):          // Fehler bis zum bekannten Ende, dann Wartezeit (R9c-05)
                failedFiles[key] = (passNumber, length)
                t.markBad(p, a - start, a - start + expected, .failed)
            case .endOfFile: failedFiles[key] = nil
            case .failed:
                failedFiles[key] = (passNumber, nil)
                t.files.close(reg.file)
                t.markBad(p, a - start, b - start, .failed)
            case .rateMismatch:
                t.markBad(p, a - start, b - start, .rateMismatch)
            }
        }
        return result
    }
}

// MARK: - Aufnahme auf die Platte

/// Schreibt eine Aufnahme über einen Ring auf die Platte (Codex STR-01/02 überarbeitet).
///
/// - Zutritt des Eingangs-Renders: `push` meldet sich an (`inFlight`), prüft danach die Annahme,
///   schreibt, meldet sich ab — beides sequentiell konsistent. `finish` schließt erst die Annahme
///   und wartet (im Schreib-Thread) auf `inFlight == 0`, bevor er den Ring endgültig leert. Kein
///   angenommener Block geht verloren, kein alter Aufruf schreibt in eine spätere Sitzung.
/// - Überlauf: Ist der Ring voll, endet die Annahme dort (`truncated`). Die Datei bleibt ein
///   lückenloses Anfangsstück der Aufnahme; die Lage im Stück stimmt bis zum Ende.
/// - Fehler: Schreibfehler beenden das Schreiben; gemeldet werden geschriebene Frames und Fehler.
/// - Sitzung: `begin` nur im Ruhezustand; ein zweites `finish` wartet auf dasselbe Ergebnis. Die
///   Datei gehört dem Schreib-Thread und ist geschlossen, bevor das Ergebnis zurückkommt. Der
///   Ruhezustand ist erreicht, bevor irgendein Wartender sein Ergebnis bekommt (Codex R2-07).
/// - Take-Bindung (Codex R2-01): der Eingangs-Render liest `currentSession` zu Beginn seines
///   Aufrufs und übergibt sie an `push`; nur die laufende Sitzung nimmt an. Ein Aufruf, der vor dem
///   Beginn eines Folgetakes eintrat, schreibt nie in dessen Datei.
final class AudioStreamWriter: @unchecked Sendable {
    struct Result: Equatable {
        var frames: Int
        /// Annahme wegen vollen Rings beendet (die Datei ist das Anfangsstück).
        var truncated: Bool = false
        /// Schreibfehler (Platte voll, …); `frames` sind die bis dahin geschriebenen.
        var failed: Bool = false
    }
    enum WriterError: Error { case busy }

    private let ring: AudioSampleRing
    private let chunk = 1024
    private let scratch: UnsafeMutablePointer<Float>         // nur Render (ein Eingangs-Render)
    private let accepting = ManagedAtomic<Bool>(false)
    private let inFlight = ManagedAtomic<Int>(0)
    private let truncatedA = ManagedAtomic<Bool>(false)
    private let finishing = ManagedAtomic<Bool>(false)
    private let sessionA = ManagedAtomic<UInt64>(0)
    /// Sitzung, die ein Eingangs-Render zu Beginn seines Aufrufs liest (RT-sicher).
    var currentSession: UInt64 { sessionA.load(ordering: .sequentiallyConsistent) }
    #if DEBUG
    /// Nur Tests: ein Schreiben, das über so viele Frames hinausginge, scheitert (und jedes weitere).
    var _failWritesAfterFrames: Int?
    /// Nur Tests: höchstens so viele Frames je Schreibschritt (feste Schrittgröße, Codex R4-05).
    var _writeChunkFrames: Int?
    #endif
    /// Frames, die `push` angenommen hat (Render), seit `begin`.
    let acceptedFrames = ManagedAtomic<Int>(0)

    // Main
    private var active = false
    private var pendingFinish: Task<Result, Never>?
    private var completion: CheckedContinuation<Result, Never>?
    private var finished: Result?
    private let completionLock = NSLock()

    init(capacityFrames: Int = 1 << 18) {
        ring = AudioSampleRing(capacityFrames: capacityFrames, channelCount: 2)
        scratch = .allocate(capacity: chunk * 2); scratch.initialize(repeating: 0, count: chunk * 2)
    }
    deinit { scratch.deallocate() }

    var isRecording: Bool { accepting.load(ordering: .relaxed) }
    var isActive: Bool { active }

    /// Main: Datei anlegen und Schreib-Thread starten. Nur im Ruhezustand.
    @MainActor
    func begin(url: URL, sampleRate: Double) throws {
        guard !active else { throw WriterError.busy }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate,
                                       AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 32,
                                       AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096) else { throw WriterError.busy }
        ring.prefault()
        ring.reset()                                       // kein Produzent im Zutritt (vorige Sitzung quittiert)
        truncatedA.store(false, ordering: .relaxed)
        finishing.store(false, ordering: .relaxed)
        acceptedFrames.store(0, ordering: .relaxed)
        finished = nil
        active = true
        sessionA.wrappingIncrement(ordering: .sequentiallyConsistent)
        accepting.store(true, ordering: .sequentiallyConsistent)
        var owned: AVAudioFile? = file
        #if DEBUG
        let failAfter = _failWritesAfterFrames
        let chunk = _writeChunkFrames
        #else
        let failAfter: Int? = nil
        let chunk: Int? = nil
        #endif
        let t = Thread { [self] in
            let r = drain(&owned, buf, failAfter: failAfter, chunk: chunk)  // schließt die Datei (letzte Referenz)
            completionLock.lock(); finished = r; let c = completion; completion = nil; completionLock.unlock()
            c?.resume(returning: r)
        }
        t.name = "FoF Audio-Schreiben"
        t.qualityOfService = .userInitiated
        t.start()
    }

    /// Render: Frames anhängen. Allokationsfrei, sperrfrei.
    func push(l: UnsafePointer<Float>, r: UnsafePointer<Float>, frames n: Int, session: UInt64) {
        inFlight.wrappingIncrement(ordering: .sequentiallyConsistent)
        defer { inFlight.wrappingDecrement(ordering: .sequentiallyConsistent) }
        guard accepting.load(ordering: .sequentiallyConsistent),
              sessionA.load(ordering: .sequentiallyConsistent) == session else { return }
        var done = 0
        while done < n {
            let k = min(chunk, n - done)
            for i in 0..<k { scratch[2 * i] = l[done + i]; scratch[2 * i + 1] = r[done + i] }
            let w = ring.write(scratch, frameCount: k)
            acceptedFrames.wrappingIncrement(by: w, ordering: .relaxed)
            if w < k {
                // Voll: Annahme beenden, die Datei bleibt lückenlos.
                truncatedA.store(true, ordering: .relaxed)
                accepting.store(false, ordering: .sequentiallyConsistent)
                return
            }
            done += k
        }
    }

    /// Main: Aufnahme beenden; liefert, sobald alles Angenommene geschrieben und die Datei
    /// geschlossen ist. Ohne laufende Aufnahme das letzte Ergebnis (oder leer).
    @MainActor
    func finish() async -> Result {
        if let p = pendingFinish { return await p.value }
        guard active else { return finished ?? Result(frames: 0) }
        accepting.store(false, ordering: .sequentiallyConsistent)
        let task = Task { @MainActor () -> Result in
            let r = await withCheckedContinuation { c in
                completionLock.lock()
                if let r = finished { completionLock.unlock(); c.resume(returning: r); return }
                completion = c
                completionLock.unlock()
                finishing.store(true, ordering: .sequentiallyConsistent)
            }
            // Ruhezustand im gemeinsamen Abschluss, vor jedem Wartenden (R2-07).
            pendingFinish = nil
            active = false
            return r
        }
        pendingFinish = task
        return await task.value
    }

    private func drain(_ file: inout AVAudioFile?, _ buf: AVAudioPCMBuffer, failAfter: Int?, chunk: Int?) -> Result {
        let frames = min(Int(buf.frameCapacity), chunk ?? .max)
        let inter = UnsafeMutablePointer<Float>.allocate(capacity: frames * 2)
        defer { inter.deallocate() }
        let ch = buf.floatChannelData!
        var written = 0, failed = false
        while true {
            let avail = ring.fill / 2
            if avail == 0 {
                // Ende erst, wenn die Annahme zu ist UND kein Produzent mehr im Zutritt steckt.
                if finishing.load(ordering: .sequentiallyConsistent),
                   inFlight.load(ordering: .sequentiallyConsistent) == 0, ring.fill == 0 { break }
                usleep(2_000); continue
            }
            let got = ring.read(into: inter, frameCount: min(frames, avail))
            guard !failed, let f = file else { continue }   // nach Fehler nur noch leeren
            for i in 0..<got { ch[0][i] = inter[2 * i]; ch[1][i] = inter[2 * i + 1] }
            buf.frameLength = AVAudioFrameCount(got)
            do {
                if let k = failAfter, written + got > k { throw AVError(.unknown) }
                try f.write(from: buf); written += got
            } catch { failed = true }
        }
        file = nil                                          // letzte Referenz: schließt die Datei
        return Result(frames: written, truncated: truncatedA.load(ordering: .relaxed), failed: failed)
    }
}
