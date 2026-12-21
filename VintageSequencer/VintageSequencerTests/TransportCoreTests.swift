import Testing
@testable import VintageSequencer

// Entwurf v5 (`.agent_handoff/design_transport_phase.md`): reiner Transportkern.
//
// Prüfbereich (Codex TP5-03): die Übergangsfunktionen unter beliebiger Verschränkung von
// MIDI-Befehlen und Main-Schritten, beide als Laden/Entscheiden → CAS mit Neuentscheidung bei
// Verlust (auch wiederholt), No-ops am Laden linearisiert (TP5-02), Main-Arbeitsaufträge,
// gescheiterte Vorbereitung, erfasste Pulse. Durchsucht werden die erreichbaren unterschiedlichen
// Zustände bis zur Tiefe 12 (Breitensuche mit Duplikatfilter). Ausdrücklich NICHT hier geprüft und
// Gate der Engine-Integration: Tickbesitz (`activeTick`, Dekker, Off-Wächter), aufgeschobene
// Quieszenz, Ausgaben/Songende, CoreMIDI-Serialität, RT-Laufzeiten.
//
// Referenz: unabhängige Wirkungstabelle (`ref*`: Spielabsicht und Quelle am Linearisierungspunkt),
// getrennt von `TransportCore` — kein Äquivalenzbeweis zweier Automaten; Sitzung, Folgestart und
// Aktivierung prüfen weitere Eigenschaften und `transitionTableIsExact`.
//
// Gegenprobe (16.11.2026, je ein Kernfehler eingebaut, Suche rot): Folgestart bleibt bei
// Quellenwechsel (Endzustand ≠ Referenz); keine neue Aktivierung bei Quellenwechsel bzw. Folgestart
// (alter Puls zugelassen); Start trotz gescheiterter Vorbereitung (Referenz); FC löscht Folgestart
// nicht; MIDI wirkt in INT; FA im Lauf ohne Neustart; Play während Abschluss verloren (alle
// Referenz). Verhaltensgleich und daher grün: `enterMainBusy` ohne `follow = false` — aus
// stopped/armed ist f stets 0 (`leaveMainBusy` und `midi` setzen dort nie f).

struct TransportCoreTests {

    typealias W = TransportWord

    @Test func packingRoundTripsAllFieldsIncludingWrap() {
        for phase in W.Phase.allCases {
            for (src, f, l) in [(W.Source.int, false, false), (.ext, true, false), (.ext, true, true)] {
                for a in [0, 1, W.activationMask] as [UInt32] {
                    for s in [0, 7, .max] as [UInt32] {
                        let v = W(phase: phase, source: src, follow: f, followLocal: l, activation: a, session: s)
                        #expect(W(packed: v.packed) == v, "\(v)")
                    }
                }
            }
        }
        #expect(W(activation: W.activationMask).nextActivation() == 0, "Aktivierung läuft um")
    }

    // MARK: Modell

    enum Step: String, CaseIterable {
        case faRead, fbRead, fcRead, midiCommit       // MIDI: laden+entscheiden, später CAS
        case play, stop, toInt, toExt, plan            // lokal: laden+entscheiden (Main frei)
        case main, mainFail                            // Nachbereitung bzw. Arbeitsauftrag beenden
        case mainCommit                                // CAS des ausstehenden Main-Schritts
        case pulse, tick                               // Puls erfassen, später Tickzutritt
    }

    enum Work: Hashable { case finish(UInt32), play, mode, plan(fromArmed: Bool) }

    /// Ausstehender Main-CAS: Ziel aus erwartetem Wert, Buchführung bei Erfolg.
    enum MainOp: Hashable {
        case local(Step)
        case enterPlan
        case leave(prepared: UInt32?)
        case finishStopping(UInt32)
    }

    struct World: Hashable {
        var core: W
        var work: Work?
        var uiSession: UInt32?
        var finishing: UInt32?
        var takeovers: [UInt32: Int] = [:]
        var cleanups: [UInt32: Int] = [:]
        var ran: Set<UInt32> = []
        var nextSession: UInt32 = 10
        var midiPending: (event: TransportCore.MIDIEvent, expected: W, target: W)?
        var mainPending: (op: MainOp, expected: W, target: W)?
        var epoch = 0
        var pulsePending: (token: UInt32, source: W.Source, epoch: Int)?
        var staleTickAdmitted = false
        var planSkipped = 0
        var refPlaying: Bool
        var refSource: W.Source
        var log: [String] = []

        // Hashable ohne Protokoll; Tupel einzeln.
        static func == (a: World, b: World) -> Bool { a.key == b.key }
        func hash(into h: inout Hasher) { h.combine(key) }
        private var key: [AnyHashable] {
            [core, work, uiSession, finishing, takeovers, cleanups, ran, nextSession,
             midiPending.map { [AnyHashable($0.event), $0.expected, $0.target] },
             mainPending.map { [AnyHashable($0.op), $0.expected, $0.target] },
             epoch, pulsePending.map { [AnyHashable($0.token), $0.source, $0.epoch] },
             staleTickAdmitted, planSkipped, refPlaying, refSource]
        }

        mutating func set(_ n: W) {
            if n.phase == .running, core.phase != .running || n.source != core.source { epoch += 1 }
            core = n
            if n.phase == .running { ran.insert(n.session) }
        }

        // MARK: Referenz (unabhängige Tabelle)

        /// Wirkung eines externen Befehls am Linearisierungspunkt, aus Phase/Quelle des dort
        /// gelesenen Werts: in INT keine; Stop → spielt nicht; Start/Continue → spielt, außer im
        /// unvorbereiteten Stopp.
        mutating func refMIDI(_ e: TransportCore.MIDIEvent, at w: W) {
            guard w.source == .ext else { return }
            if e == .stop { refPlaying = false } else if w.phase != .stopped { refPlaying = true }
        }

        mutating func refLocal(_ s: Step, at w: W) {
            switch s {
            case .play: refPlaying = true
            case .stop: refPlaying = false
            case .toInt, .toExt:
                let q: W.Source = s == .toInt ? .int : .ext
                // Quellenwechsel im Lauf: Sitzung läuft weiter; sonst kein Folgestart (TP4-03).
                if q != w.source, w.phase != .running { refPlaying = false }
                refSource = q
            default: break
            }
        }

        // MARK: MIDI

        mutating func midiRead(_ e: TransportCore.MIDIEvent) {
            if let n = TransportCore.midi(e, core) { midiPending = (e, core, n) }
            else { refMIDI(e, at: core) }                        // No-op: linearisiert am Laden
        }

        mutating func midiCommit() {
            guard let p = midiPending else { return }
            midiPending = nil
            if core == p.expected { refMIDI(p.event, at: p.expected); set(p.target) }
            else { midiRead(p.event) }                           // verloren: neu laden, neu entscheiden
        }

        // MARK: Main

        static func localAction(_ s: Step) -> TransportCore.LocalAction? {
            switch s {
            case .play: .play
            case .stop: .stop
            case .toInt: .mode(.int)
            case .toExt: .mode(.ext)
            default: nil
            }
        }

        mutating func decide(_ op: MainOp) {
            let target: W?
            switch op {
            case .local(let s): target = TransportCore.local(Self.localAction(s)!, core)
            case .enterPlan: target = TransportCore.enterMainBusy(core)
            case .leave(let p): target = TransportCore.leaveMainBusy(core, prepared: p)
            case .finishStopping: target = TransportCore.finishStopping(core)
            }
            if let t = target { mainPending = (op, core, t) }
            else if case .local(let s) = op { refLocal(s, at: core) }   // No-op am Laden
            else if case .enterPlan = op { planSkipped += 1 }            // nicht mehr ruhend: Plan beim nächsten Stopp
            else { preconditionFailure("Main-Abschluss ohne Übergang: \(op) bei \(core)") }
        }

        mutating func mainCommit() {
            guard let p = mainPending else { return }
            mainPending = nil
            guard core == p.expected else { decide(p.op); return }      // verloren: neu entscheiden
            let before = core
            set(p.target)
            switch p.op {
            case .local(let s):
                refLocal(s, at: before)
                if p.target.phase == .mainBusy, before.phase != .mainBusy { work = s == .play ? .play : .mode }
            case .enterPlan:
                work = .plan(fromArmed: before.phase == .armed)
            case .leave(let prepared):
                if prepared == nil { refPlaying = false }
                work = nil; finishing = nil
            case .finishStopping(let s):
                work = .finish(s)
            }
        }

        /// Nachbereitung bzw. Arbeitsauftrag; false = nichts zu tun.
        mutating func main(fail: Bool = false) -> Bool {
            guard mainPending == nil else { return false }
            if let w = work {
                switch w {
                case .plan(let fromArmed):
                    guard !fail else { return false }
                    decide(.leave(prepared: fromArmed ? core.session : nil))
                default:
                    if fail { decide(.leave(prepared: nil)) }
                    else { nextSession &+= 1; decide(.leave(prepared: nextSession)) }
                }
                return true
            }
            guard !fail else { return false }
            switch TransportCore.reconcile(core, uiSession: uiSession, finishing: finishing) {
            case .takeOverUI(let s):
                uiSession = s; takeovers[s, default: 0] += 1
            case .beginFinishStop(let s):
                // Quieszenz und Abschluss (Gate der Integration) einmal je Transaktion, dann CAS.
                finishing = s
                cleanups[s, default: 0] += 1
                if uiSession == s { uiSession = nil }
                decide(.finishStopping(s))
            case .none:
                return false
            }
            return true
        }

        mutating func apply(_ step: Step) {
            switch step {
            case .faRead, .fbRead, .fcRead:
                guard midiPending == nil else { return }            // MIDI-Eingang seriell
                midiRead(step == .faRead ? .start : step == .fbRead ? .cont : .stop)
            case .midiCommit: midiCommit()
            case .play, .stop, .toInt, .toExt:
                guard work == nil, mainPending == nil else { return }
                decide(.local(step))
            case .plan:
                guard work == nil, mainPending == nil, TransportCore.enterMainBusy(core) != nil else { return }
                decide(.enterPlan)
            case .main: _ = main()
            case .mainFail: _ = main(fail: true)
            case .mainCommit: mainCommit()
            case .pulse:
                guard pulsePending == nil, core.phase == .running else { return }
                pulsePending = (core.activation, core.source, epoch)
            case .tick:
                guard let p = pulsePending else { return }
                pulsePending = nil
                if TransportCore.tickAllowed(core, source: p.source, activation: p.token),
                   p.epoch != epoch { staleTickAdmitted = true }
            }
            log.append("\(step.rawValue)→\(core)")
        }

        /// Faire Nachbereitung ohne weitere Konkurrenz.
        mutating func drain() {
            var n = 0
            while true {
                n += 1; precondition(n < 200, "Nachbereitung endet nicht")
                if midiPending != nil { midiCommit(); continue }
                if mainPending != nil { mainCommit(); continue }
                if !main() { break }
            }
        }
    }

    static func worlds() -> [World] {
        [World(core: W(phase: .stopped, source: .int), refPlaying: false, refSource: .int),
         World(core: W(phase: .stopped, source: .ext), refPlaying: false, refSource: .ext),
         World(core: W(phase: .armed, source: .ext, session: 1), refPlaying: false, refSource: .ext),
         World(core: W(phase: .running, source: .ext, activation: 1, session: 1), uiSession: 1,
               takeovers: [1: 1], ran: [1], refPlaying: true, refSource: .ext),
         // laufend, UI noch nicht übernommen (RT-Start vor jeder Nachbereitung)
         World(core: W(phase: .running, source: .ext, activation: 1, session: 1),
               ran: [1], refPlaying: true, refSource: .ext),
         World(core: W(phase: .running, source: .int, activation: 1, session: 1), uiSession: 1,
               takeovers: [1: 1], ran: [1], refPlaying: true, refSource: .int),
         // Stopp mit Folgestart, Abschluss noch nicht begonnen
         World(core: W(phase: .stopping, source: .ext, follow: true, activation: 1, session: 1),
               uiSession: 1, takeovers: [1: 1], ran: [1], refPlaying: true, refSource: .ext)]
    }

    static func violations(_ w: World) -> [String] {
        var e = w
        e.drain()
        e.apply(.tick)          // ein erfasster Puls darf auch nach der Nachbereitung nicht eintreten
        var bad: [String] = []
        let playing = e.core.phase == .running
        if playing != e.refPlaying { bad.append("spielt \(playing), erwartet \(e.refPlaying)") }
        if e.core.phase == .mainBusy || e.work != nil { bad.append("mainBusy bleibt") }
        if e.core.phase == .stopping { bad.append("Abschluss hängt") }
        if e.core.source != e.refSource { bad.append("Quelle \(e.core.source)") }
        if playing, e.uiSession != e.core.session { bad.append("laufende Sitzung nicht übernommen") }
        if e.takeovers.values.contains(where: { $0 > 1 }) { bad.append("UI doppelt übernommen") }
        if e.cleanups.values.contains(where: { $0 > 1 }) { bad.append("Sitzung doppelt abgeschlossen") }
        for s in e.ran where s != e.core.session || !playing {
            if e.cleanups[s] != 1 { bad.append("Sitzung \(s) ohne Abschluss") }
        }
        if e.staleTickAdmitted { bad.append("alter Puls zugelassen") }
        if e.core.phase == .armed, e.core.source != .ext { bad.append("armed in INT") }
        return bad
    }

    static let depth = 12

    @Test func everyReachableStateSatisfiesTheContract() {
        var seen = Set<World>(), frontier = Self.worlds(), failures: [String] = []
        var transitions = Set<String>()
        seen.formUnion(frontier)
        for _ in 0..<Self.depth {
            var next: [World] = []
            for w in frontier {
                let bad = Self.violations(w)
                if !bad.isEmpty, failures.count < 8 {
                    failures.append(bad.joined(separator: ", ") + " — " + w.log.joined(separator: " "))
                }
                for s in Step.allCases {
                    var n = w
                    let what = s == .midiCommit ? "\(w.midiPending.map { "\($0.event)" } ?? "-")"
                             : s == .mainCommit ? "\(w.mainPending.map { "\($0.op)" } ?? "-")" : s.rawValue
                    n.apply(s)
                    if n.core != w.core {
                        transitions.insert("\(what):\(w.core.phase)\(w.core.follow ? "f" : "")→\(n.core.phase)\(n.core.follow ? "f" : "")")
                    }
                    if seen.insert(n).inserted { next.append(n) }
                }
            }
            frontier = next
        }
        for w in frontier {
            let bad = Self.violations(w)
            if !bad.isEmpty, failures.count < 8 {
                failures.append(bad.joined(separator: ", ") + " — " + w.log.joined(separator: " "))
            }
        }
        #expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
        // Abdeckung: unterschiedliche erreichbare Zustände und Übergänge (Schritt:Phase→Phase).
        print("TransportCore-Modell: \(seen.count) Zustände, \(transitions.count) Übergangsarten")
        #expect(seen.count > 20_000)
        #expect(transitions.count >= 25)
    }

    /// Fachliche Übergangstabelle direkt (Codex TP5B-01/02): Sitzung, f, Quelle, Aktivierung.
    @Test func transitionTableIsExact() {
        let armed = W(phase: .armed, source: .ext, activation: 4, session: 2)
        let run = W(phase: .running, source: .ext, activation: 5, session: 2)
        let m = TransportCore.self
        #expect(m.midi(.start, armed) == W(phase: .running, source: .ext, activation: 5, session: 2))
        #expect(m.midi(.cont, armed) == W(phase: .running, source: .ext, activation: 5, session: 2))
        #expect(m.midi(.stop, armed) == nil)
        #expect(m.midi(.start, run) == W(phase: .stopping, source: .ext, follow: true, activation: 5, session: 2, extStop: true))
        #expect(m.midi(.cont, run) == nil)
        #expect(m.midi(.stop, run) == W(phase: .stopping, source: .ext, activation: 5, session: 2, extStop: true))
        let stopF = W(phase: .stopping, source: .ext, follow: true, activation: 5, session: 2)
        #expect(m.midi(.stop, stopF) == W(phase: .stopping, source: .ext, activation: 5, session: 2))
        #expect(m.midi(.start, stopF) == nil)
        #expect(m.midi(.start, W(phase: .stopped, source: .ext)) == nil)
        for p in W.Phase.allCases {
            for e in [TransportCore.MIDIEvent.start, .cont, .stop] {
                #expect(m.midi(e, W(phase: p, source: .int, follow: true, activation: 1, session: 1)) == nil)
            }
        }
        // Quellenwechsel: im Lauf neue Aktivierung, Sitzung bleibt; im Abschluss f gelöscht.
        #expect(m.local(.mode(.int), run) == W(phase: .running, source: .int, activation: 6, session: 2))
        #expect(m.local(.mode(.int), stopF) == W(phase: .stopping, source: .int, activation: 5, session: 2))
        #expect(m.local(.mode(.ext), run) == nil)
        #expect(m.local(.play, run) == nil && m.local(.stop, armed) == nil)
        #expect(m.local(.play, armed) == W(phase: .mainBusy, source: .ext, follow: true, followLocal: true, activation: 4, session: 2))
        // Herkunft des Folgestarts (Codex TIR2-02): wandert mit f im selben Übergang.
        let stopping = W(phase: .stopping, source: .ext, activation: 5, session: 2)
        let localF = m.local(.play, stopping)!
        #expect(localF.follow && localF.followLocal)
        let cleared = m.midi(.stop, localF)!
        #expect(!cleared.follow && !cleared.followLocal)
        let external = m.midi(.start, cleared)!
        #expect(external.follow && !external.followLocal, "FA nach FC: Folgestart vom Master")
        #expect(!m.local(.mode(.int), localF)!.followLocal)
        #expect(!m.leaveMainBusy(W(phase: .mainBusy, source: .ext, follow: true, followLocal: true,
                                   activation: 1, session: 1), prepared: 2).followLocal)
        // Verlassen: neue Sitzung, Aktivierung nur beim Start.
        let busy = W(phase: .mainBusy, source: .ext, follow: true, activation: 4, session: 2)
        #expect(m.leaveMainBusy(busy, prepared: 3) == W(phase: .running, source: .ext, activation: 5, session: 3))
        #expect(m.leaveMainBusy(busy, prepared: nil) == W(phase: .stopped, source: .ext, activation: 4, session: 2))
        var b0 = busy; b0.follow = false
        #expect(m.leaveMainBusy(b0, prepared: 3) == W(phase: .armed, source: .ext, activation: 4, session: 3))
        b0.source = .int
        #expect(m.leaveMainBusy(b0, prepared: 3) == W(phase: .stopped, source: .int, activation: 4, session: 3))
    }

    // MARK: Feste Regressionen aus den Codex-Prüfungen

    private func run(_ w: World, _ steps: [Step]) -> World {
        var w = w; for s in steps { w.apply(s) }; w.drain(); return w
    }

    @Test func fcLosingAgainstLeavingMainBusyStillStops() {          // TP4-01
        var w = Self.worlds()[2]
        w = run(w, [.plan, .mainCommit, .faRead, .midiCommit])       // armed → mainBusy·f1 …
        // … drain hat schon verlassen; gezielt ohne drain:
        w = Self.worlds()[2]
        for s: Step in [.plan, .mainCommit, .faRead, .midiCommit, .fcRead, .main, .mainCommit] { w.apply(s) }
        #expect(w.core.phase == .running, "\(w.core)")                // Main hat verlassen, FC liest noch mainBusy·f1
        w = run(w, [.midiCommit])                                     // CAS verloren → neu: stoppt
        #expect(w.core.phase == .armed, "\(w.core)")
    }

    @Test func repeatedLossesAreDecidedAgainEachTime() {             // TP5-03
        var w = Self.worlds()[3]                                      // running·EXT
        w.apply(.fcRead)                                              // FC will stoppen
        w.apply(.toInt); w.apply(.mainCommit)                         // verliert gegen Quellenwechsel
        w.apply(.midiCommit)                                          // neu: in INT keine Wirkung
        #expect(w.midiPending == nil && w.core.phase == .running && w.core.source == .int)
        w = Self.worlds()[6]                                          // stopping·f1
        w.apply(.main)                                                // Abschluss: CAS ausstehend
        w.apply(.fcRead); w.apply(.midiCommit)                        // f0 → Main verliert
        w.apply(.mainCommit)                                          // neu entschieden, wieder ausstehend
        #expect(w.mainPending != nil)
        w.apply(.faRead); w.apply(.midiCommit)                        // f1 → Main verliert erneut
        w = run(w, [])
        #expect(w.core.phase == .running && w.cleanups[1] == 1, "\(w.core)")
    }

    @Test func noOpsKeepTheirMeaningAtTheirRead() {                   // TP5-02
        var w = Self.worlds()[2]                                      // armed: FC wirkungslos
        w.apply(.fcRead)
        #expect(w.midiPending == nil)
        w = run(w, [.play])
        #expect(w.core.phase == .running)
        w = Self.worlds()[1]                                          // stopped·EXT: FA wirkungslos
        w.apply(.faRead)
        #expect(w.midiPending == nil)
        w = run(w, [.play])
        #expect(w.core.phase == .running)
        w = Self.worlds()[3]                                          // running: FB wirkungslos
        w.apply(.fbRead)
        #expect(w.midiPending == nil)
        w = run(w, [.stop])
        #expect(w.core.phase == .armed)
    }

    @Test func modeSwitchDuringCleanupDropsTheExternalFollowStart() { // TP4-03
        let w = run(Self.worlds()[3], [.fcRead, .midiCommit, .faRead, .midiCommit, .toInt])
        #expect(w.core.phase == .stopped && w.core.source == .int, "\(w.core)")
    }

    @Test func failedPreparationNeverReleasesASession() {             // TP4-04
        var w = Self.worlds()[0]
        for s: Step in [.play, .mainCommit, .mainFail, .mainCommit] { w.apply(s) }
        #expect(w.core.phase == .stopped, "\(w.core)")
        w = Self.worlds()[3]
        for s: Step in [.faRead, .midiCommit, .main, .mainCommit, .mainFail, .mainCommit] { w.apply(s) }
        #expect(w.core.phase == .stopped, "\(w.core)")
    }

    @Test func planInstallationLosingAgainstAnExternalStartIsSkipped() {
        var w = Self.worlds()[2]
        w.apply(.plan)                                                // liest armed
        w.apply(.faRead); w.apply(.midiCommit)                        // RT-Start gewinnt
        w.apply(.mainCommit)                                          // verloren → nicht ruhend
        #expect(w.planSkipped == 1 && w.work == nil && w.core.phase == .running)
    }

    @Test func planInstallationKeepsThePreparedSessionAndAStartDuringIt() {
        var w = Self.worlds()[2]
        for s: Step in [.plan, .mainCommit, .faRead, .midiCommit] { w.apply(s) }
        w = run(w, [])
        #expect(w.core.phase == .running && w.core.session == 1, "\(w.core)")
    }

    /// Ein erfasster Puls gilt nur in seiner Aktivierung: nach Neustart oder doppeltem
    /// Quellenwechsel abgewiesen. Externe Befehle wirken in INT nicht.
    @Test func capturedPulsesDieWithTheirActivation() {
        var s = W(phase: .armed, source: .ext, session: 1)
        s = TransportCore.midi(.start, s)!
        let captured = s.activation
        #expect(TransportCore.tickAllowed(s, source: .ext, activation: captured))
        var r = TransportCore.midi(.start, s)!
        r = TransportCore.finishStopping(r)!
        r = TransportCore.leaveMainBusy(r, prepared: 2)
        #expect(r.phase == .running)
        #expect(!TransportCore.tickAllowed(r, source: .ext, activation: captured), "alter Puls in neuer Sitzung")
        var m = TransportCore.local(.mode(.int), s)!
        m = TransportCore.local(.mode(.ext), m)!
        #expect(m.session == s.session, "Sitzung läuft weiter")
        #expect(!TransportCore.tickAllowed(m, source: .ext, activation: captured), "alter Puls nach EXT→INT→EXT")
        let i = W(phase: .running, source: .int, activation: 3, session: 4)
        for e in [TransportCore.MIDIEvent.start, .cont, .stop] { #expect(TransportCore.midi(e, i) == nil) }
    }
}

/// Herkunft des Stopps im Transportwort (v1.20.189, Codex R9n-01/02).
@Suite struct TransportStopOriginTests {
    typealias W = TransportWord
    @Test func extStopTravelsWithTheStopOnly() {
        let run = W(phase: .running, source: .ext, activation: 7, session: 3)
        let ext = TransportCore.midi(.stop, run)!
        #expect(ext.extStop && W(packed: ext.packed) == ext)
        let local = TransportCore.local(.stop, run)!
        #expect(!local.extStop)
        // Nach dem Abschluss und außerhalb von `stopping` nie gesetzt.
        #expect(!TransportCore.finishStopping(ext)!.extStop)
        #expect(!W(phase: .running, extStop: true).extStop)
        // Größte Aktivierung bleibt neben dem Zeichen erhalten.
        let big = W(phase: .stopping, activation: W.activationMask, session: .max, extStop: true)
        #expect(W(packed: big.packed) == big)
    }
}
