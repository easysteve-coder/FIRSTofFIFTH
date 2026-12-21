import Foundation
import AVFoundation
import AppKit
import Combine
import Atomics

// MARK: - Learn für CC-Ziele (v1.20.108)
//
// Stephan: „wenn ich eine cc spur öffne und ein instrument auswähle, brauche ich eine learn
// funktion um den regler zu finden, den ich brauche“.
//
// Ablauf: Learn beobachtet die Parameterbäume von Instrument und Effekten des Kanals. Der
// erste Parameter, den der Nutzer danach im Plug-in bewegt, wird das Ziel der CC-Spur
// (`ModelWriter .setCCLaneParameter`, ein Undo-Schritt). Parameter, die sich in der kurzen
// Anfangsruhe (`baseline`) von selbst bewegen (LFO, Hüllkurve, Automation), zählen nicht; ebenso
// die Ziele der CC-Spuren dieses Kanals (die schreibt FoF selbst). Esc, erneuter Klick, Ablauf
// der Frist oder Wegfall von Spur/Kanal brechen ab.
//
// Nur Main. Die Beobachter des Plug-ins melden auf beliebigen Threads, auch auf dem Renderthread
// (Automation im Plug-in). Ab v1.20.117 (Codex R29-12) schreiben sie nur skalar in einen festen
// Ring (`LearnRing`, ohne Allokation und Lock); Main liest ihn alle 20 ms. Vor dem Anwenden prüft
// die Engine, dass Kanal, Dokument und Parameterbaum noch dieselben sind; ein Plug-in-Tausch
// oder ein anderer Ausgang der Spur bricht die Sitzung ab.

/// Meldungen der Parameterbeobachter (mehrere Produzenten, ein Leser auf Main). Voll = verworfen.
final class LearnRing: @unchecked Sendable {
    static let capacity = 256
    private let claim = ManagedAtomic<Int>(0)
    private let read = ManagedAtomic<Int>(0)
    private let seq: UnsafeMutablePointer<ManagedAtomic<Int>>
    private let source: UnsafeMutablePointer<ManagedAtomic<Int>>
    private let address: UnsafeMutablePointer<ManagedAtomic<UInt64>>
    let dropped = ManagedAtomic<Int>(0)

    init() {
        seq = .allocate(capacity: Self.capacity); source = .allocate(capacity: Self.capacity)
        address = .allocate(capacity: Self.capacity)
        for i in 0..<Self.capacity {
            (seq + i).initialize(to: ManagedAtomic(-1)); (source + i).initialize(to: ManagedAtomic(0))
            (address + i).initialize(to: ManagedAtomic(0))
        }
    }
    deinit {
        seq.deinitialize(count: Self.capacity); source.deinitialize(count: Self.capacity)
        address.deinitialize(count: Self.capacity)
        seq.deallocate(); source.deallocate(); address.deallocate()
    }

    /// Beliebiger Thread, RT-sicher.
    @inline(__always)
    func push(source s: Int, address a: UInt64) {
        // Nur freie Plätze reservieren (R29b-01): eine Reservierung wird immer veröffentlicht,
        // ein voller Ring verwirft, ohne eine Lücke zu hinterlassen. Begrenzte Versuche.
        var i = claim.load(ordering: .acquiring)
        for _ in 0..<Self.maxAttempts {
            guard i - read.load(ordering: .acquiring) < Self.capacity else { break }
            let r = claim.compareExchange(expected: i, desired: i + 1, ordering: .acquiringAndReleasing)
            if r.exchanged {
                let k = i & (Self.capacity - 1)
                source[k].store(s, ordering: .relaxed)
                address[k].store(a, ordering: .relaxed)
                seq[k].store(i, ordering: .releasing)
                return
            }
            i = r.original
        }
        dropped.wrappingIncrement(ordering: .relaxed)
    }
    static let maxAttempts = 8

    /// Main: fertige Einträge in Reihenfolge.
    func drain(_ body: (Int, UInt64) -> Void) {
        var r = read.load(ordering: .relaxed)
        for _ in 0..<Self.capacity {                       // Arbeit je Abruf begrenzt
            let k = r & (Self.capacity - 1)
            guard seq[k].load(ordering: .acquiring) == r else { break }
            body(source[k].load(ordering: .relaxed), address[k].load(ordering: .relaxed))
            r += 1
            read.store(r, ordering: .releasing)
        }
    }

    /// Main, ohne Beobachter: alles verwerfen.
    func reset() {
        let c = claim.load(ordering: .acquiring)
        read.store(c, ordering: .releasing)
    }
}

final class ParameterLearn: ObservableObject {

    /// Eine Quelle der Sitzung: Plug-in des Kanals mit Baum und schreibbaren Parametern.
    struct Source {
        let source: ParameterCatalog.Source
        let tree: AUParameterTree?
        let parameters: [ParameterCatalog.Info]
        /// Identität der Plug-in-Instanz (Prüfung beim Anwenden, R29-12).
        var unit: ObjectIdentifier? = nil
        /// Kanal der Quelle, wenn eine Sitzung mehrere Kanäle beobachtet (Controller-Zuweisung, v1.20.453).
        var channel: UUID? = nil
    }

    /// Spur, für die gerade gelernt wird (nil = keine Sitzung).
    @Published private(set) var trackID: UUID?

    static let baseline: TimeInterval = 0.4
    static let limit: TimeInterval = 30

    private var channelID: UUID?
    private var sources: [Source] = []
    private var observers: [(tree: AUParameterTree, token: AUParameterObserverToken)] = []
    private var session = 0
    private var started = Date.distantPast
    private var ignored: Set<String> = []
    private var excluded: Set<String> = []
    private var escape: Any?
    private var timeout: DispatchWorkItem?
    private var onLearned: ((UUID, ParameterRef, UUID?) -> Void)?
    /// Sitzung über mehrere Kanäle (Controller-Zuweisung): aktuelle Plug-in-Instanzen der beobachteten Kanäle.
    private var unitsNow: (() -> [ObjectIdentifier?])?
    private var onEnd: ((Bool) -> Void)?
    /// Ring je Sitzung (R29b-08): ein spät eintreffender alter Beobachter schreibt in den Ring
    /// seiner Sitzung, nie unter einem Quellenindex der neuen.
    private var ring = LearnRing()
    private var poll: DispatchSourceTimer?

    deinit { stopObserving() }

    private static func key(_ source: String, _ address: UInt64) -> String { "\(source)|\(address)" }
    /// Kennung einer Quelle in Ausschluss und Meldung; mit Kanal, wenn die Sitzung mehrere Kanäle beobachtet.
    private static func sourceKey(_ s: Source) -> String { s.channel.map { "\($0)/\(s.source.id)" } ?? s.source.id }

    /// Beginnt eine Sitzung. `exclude`: schon belegte Ziele (Quelle, Adresse) dieses Kanals.
    /// `learned` bekommt Spur und Ziel; `ended(true)` nach dem Lernen, `ended(false)` beim Abbruch.
    func start(track: UUID, channel: UUID, sources: [Source], exclude: [(String, UInt64)],
               learned: @escaping (UUID, ParameterRef) -> Void, ended: @escaping (Bool) -> Void) {
        begin(track: track, channel: channel, sources: sources, exclude: exclude, units: nil,
              learned: { id, ref, _ in learned(id, ref) }, ended: ended)
    }

    /// Sitzung über die Plug-ins mehrerer Kanäle (v1.20.453): jede Quelle trägt ihren Kanal, `learned` bekommt ihn.
    /// `exclude` als (Kanal, Quelle, Adresse). `units`: aktuelle Instanzen der Quellen; weicht sie ab, bricht die
    /// Sitzung bei der nächsten Strukturänderung ab.
    func startAcrossChannels(key: UUID, sources: [Source], exclude: [(UUID, String, UInt64)],
                             units: @escaping () -> [ObjectIdentifier?],
                             learned: @escaping (ParameterRef, UUID) -> Void, ended: @escaping (Bool) -> Void) {
        begin(track: key, channel: nil, sources: sources, exclude: exclude.map { ("\($0.0)/\($0.1)", $0.2) }, units: units,
              learned: { _, ref, ch in if let ch { learned(ref, ch) } }, ended: ended)
    }

    private func begin(track: UUID, channel: UUID?, sources: [Source], exclude: [(String, UInt64)],
                       units: (() -> [ObjectIdentifier?])?,
                       learned: @escaping (UUID, ParameterRef, UUID?) -> Void, ended: @escaping (Bool) -> Void) {
        cancel()
        unitsNow = units
        session &+= 1
        trackID = track; channelID = channel
        self.sources = sources
        excluded = Set(exclude.map { Self.key($0.0, $0.1) })
        ignored = []
        started = now()
        onLearned = learned; onEnd = ended
        let s = session
        ring = LearnRing()
        let ring = self.ring
        for (index, src) in sources.enumerated() {
            guard let tree = src.tree else { continue }
            let token = tree.token(byAddingParameterObserver: { address, _ in ring.push(source: index, address: address) })
            observers.append((tree, token))
        }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + .milliseconds(20), repeating: .milliseconds(20))
        t.setEventHandler { [weak self] in self?.drainReports(session: s) }
        t.resume()
        poll = t
        escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53, self?.trackID != nil else { return event }
            self?.cancel(); return nil
        }
        let w = DispatchWorkItem { [weak self] in if self?.session == s { self?.cancel() } }
        timeout = w
        var limit = Self.limit
        #if DEBUG
        if let l = _limit { limit = l }
        #endif
        DispatchQueue.main.asyncAfter(deadline: .now() + limit, execute: w)
    }

    /// Abbruch ohne Ergebnis (Esc, erneuter Klick, Frist, Spur/Kanal weg).
    func cancel() {
        guard trackID != nil else { return }
        let end = onEnd
        finish()
        end?(false)
    }

    /// Spur oder Kanal der Sitzung gibt es nicht mehr bzw. Plug-ins wurden getauscht
    /// (`units`: aktuelle Plug-in-Instanzen des Kanals; andere als beim Start = abbrechen, R29-12).
    func structureDidChange(trackAlive: (UUID) -> Bool, channelOf: (UUID) -> UUID?,
                            units: ((UUID) -> [ObjectIdentifier?])? = nil) {
        guard let t = trackID else { return }
        if let u = unitsNow { if u() != sources.map(\.unit) { cancel() }; return }
        if !trackAlive(t) || channelOf(t) != channelID { cancel(); return }
        if let units, let ch = channelID, units(ch) != sources.map(\.unit) { cancel() }
    }

    /// Main: Ring lesen (Timer; Tests rufen es auch direkt über `_drain`).
    private func drainReports(session s: Int) {
        guard s == session else { return }
        var hits: [(Int, UInt64)] = []
        ring.drain { hits.append(($0, $1)) }
        for (i, a) in hits where s == session && sources.indices.contains(i) {
            report(session: s, source: Self.sourceKey(sources[i]), address: a)
        }
    }


    private func report(session s: Int, source: String, address: UInt64) {
        #if DEBUG
        _reports += 1
        #endif
        guard s == session, trackID != nil else { return }
        let k = Self.key(source, address)
        guard !excluded.contains(k) else { return }
        if now().timeIntervalSince(started) < Self.baseline { ignored.insert(k); return }
        guard !ignored.contains(k),
              let src = sources.first(where: { Self.sourceKey($0) == source }),
              let p = src.parameters.first(where: { $0.address == address }),
              let track = trackID else { return }
        let ref = ParameterCatalog.ref(p, of: src.source)
        let done = onLearned, end = onEnd
        finish()
        done?(track, ref, src.channel)
        end?(true)
    }

    private func finish() {
        stopObserving()
        if let e = escape { NSEvent.removeMonitor(e) }
        escape = nil
        timeout?.cancel(); timeout = nil
        trackID = nil; channelID = nil
        sources = []; ignored = []; excluded = []
        onLearned = nil; onEnd = nil; unitsNow = nil
        session &+= 1
    }

    private func stopObserving() {
        for o in observers { o.tree.removeParameterObserver(o.token) }
        observers = []
        poll?.cancel(); poll = nil
        ring.reset()
    }

    private func now() -> Date {
        #if DEBUG
        if let c = _now { return c() }
        #endif
        return Date()
    }

    #if DEBUG
    /// Tests: Uhr der Anfangsruhe.
    var _now: (() -> Date)?
    /// Tests: Frist statt `limit` (Volllauf unter Last).
    var _limit: TimeInterval?
    /// Tests: Zahl der auf Main angekommenen Meldungen.
    var _reports = 0
    func _drain() { drainReports(session: session) }
    #endif
}
