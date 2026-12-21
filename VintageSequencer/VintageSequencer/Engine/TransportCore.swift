import Foundation

// MARK: - TransportCore (Entwurf v5, abgenommen von Codex 16.11.2026; ENGINEERING „Transportbesitz“)
//
// Reiner Kern des Transportbesitzes: ein gepackter Zustand, und jeder Transportbefehl — extern auf
// dem MIDI-Thread wie lokal auf Main — ist ein Übergang dieses Werts (in der Engine ein CAS). Die
// Reihenfolge der CAS ist die Reihenfolge der Befehle. Main deutet keine externen Befehle; es bereitet
// nur nach (`reconcile`, Abschluss, Vorbereitung). Hier nur Werte und reine Funktionen, ohne Atomics
// und ohne AVAudioEngine — vollständig prüfbar (Modellprüfung in `TransportCoreTests`).

struct TransportWord: Hashable, CustomStringConvertible {
    enum Phase: UInt64, CaseIterable { case stopped, armed, mainBusy, running, stopping }
    enum Source: UInt64 { case int, ext }

    var phase: Phase
    var source: Source
    /// Folgestart: nach dem Abschluss (`stopping`) bzw. beim Verlassen von `mainBusy` starten.
    var follow: Bool
    /// Herkunft des Folgestarts: lokales Play (true) oder externes FA/FB (false). Wird mit `follow`
    /// im selben CAS gesetzt/gelöscht (Codex TIR2-02); bestimmt nur die Transportausgabe (0xFA).
    var followLocal: Bool
    /// Aktivierung (26 Bit): neu bei jedem Übergang nach `running` und jedem Quellenwechsel
    /// während `running`; einzige Vergabestelle ist `nextActivation` (ClockSource bekommt das
    /// Token beim Start und reicht es durch). Nur Gleichheit wird geprüft. Annahme: kein erfasster
    /// Puls überlebt 2²⁶ Aktivierungen (sonst könnte ein wiederverwendetes Token ihn zulassen).
    var activation: UInt32
    /// Sitzung (32 Bit): neu bei jeder Vorbereitung unter `mainBusy`.
    var session: UInt32
    /// Nur in `stopping`: diesen Stopp hat ein externer Befehl (0xFC/0xFA) gewonnen (v1.20.189, R9n-01/02). Wer den
    /// Wert in `stopping` liest, weiß damit, dass die vorab eingetragene Kante dieser Sitzung gilt.
    var extStop: Bool

    /// Aktivierung 25 Bit (ab v1.20.189; Bit 31 trägt `extStop`).
    static let activationMask: UInt32 = (1 << 25) - 1

    init(phase: Phase = .stopped, source: Source = .int, follow: Bool = false, followLocal: Bool = false,
         activation: UInt32 = 0, session: UInt32 = 0, extStop: Bool = false) {
        self.phase = phase; self.source = source; self.follow = follow
        self.followLocal = follow && followLocal
        self.activation = activation & Self.activationMask; self.session = session
        self.extStop = phase == .stopping && extStop
    }

    // Packung: Bits 0–2 Phase, 3 Quelle, 4 Folgestart, 5 Herkunft lokal, 6–30 Aktivierung,
    // 31 externer Stopp (nur in `stopping`), 32–63 Sitzung.
    var packed: UInt64 {
        phase.rawValue | source.rawValue << 3 | (follow ? 1 << 4 : 0) | (followLocal ? 1 << 5 : 0)
            | UInt64(activation & Self.activationMask) << 6 | (phase == .stopping && extStop ? 1 << 31 : 0)
            | UInt64(session) << 32
    }
    init(packed v: UInt64) {
        phase = Phase(rawValue: v & 0b111) ?? .stopped
        source = Source(rawValue: (v >> 3) & 1) ?? .int
        follow = (v >> 4) & 1 == 1
        followLocal = (v >> 5) & 1 == 1
        activation = UInt32((v >> 6) & UInt64(Self.activationMask))
        extStop = phase == .stopping && (v >> 31) & 1 == 1
        session = UInt32(truncatingIfNeeded: v >> 32)
    }

    var description: String {
        "\(phase)·\(source)\(follow ? (followLocal ? "·fL" : "·f") : "")\(extStop ? "·x" : "")·a\(activation)·s\(session)"
    }

    /// Folgestart setzen bzw. löschen, Herkunft immer mit.
    mutating func setFollow(_ on: Bool, local: Bool) { follow = on; followLocal = on && local }

    /// Nächste Aktivierung (umlaufend).
    func nextActivation() -> UInt32 { (activation &+ 1) & Self.activationMask }
}

enum TransportCore {

    // MARK: Externe Ereignisse (MIDI-Thread)
    //
    // Jeder Befehl: laden → `midi` → CAS; bei Verlust mit dem gelesenen Wert neu entscheiden
    // (v5, TP4-01). Linearisierung am erfolgreichen CAS bzw. am Laden, das „keine Wirkung“ ergab
    // (dann gibt es keinen CAS und keine Neuentscheidung). Die Schleife wartet nie auf eine Phase;
    // sie wiederholt nur nach einer konkurrierenden Änderung. Ihre Durchlaufzahl ist eine
    // Lastannahme (Main ändert den Wert nur bei Bedien-/Abschlussschritten), kein Zeitgrenzwert;
    // die Engine misst sie (Codex TP5-04).

    enum MIDIEvent: Equatable { case start, cont, stop }

    /// Übergang für ein externes Steuerereignis; nil = keine Wirkung. Externe Befehle wirken nur
    /// bei Quelle EXT (heutige Semantik, Codex TP3-04).
    static func midi(_ e: MIDIEvent, _ s: TransportWord) -> TransportWord? {
        guard s.source == .ext else { return nil }
        var n = s
        switch (e, s.phase) {
        case (.start, .armed), (.cont, .armed):
            n.phase = .running; n.setFollow(false, local: false); n.activation = s.nextActivation()
        case (.start, .running):
            n.phase = .stopping; n.setFollow(true, local: false); n.extStop = true   // Neustart (Entscheidung A)
        case (.cont, .running):
            return nil                                                    // Continue während Wiedergabe
        case (.start, .stopping), (.cont, .stopping), (.start, .mainBusy), (.cont, .mainBusy):
            guard !s.follow else { return nil }
            n.setFollow(true, local: false)
        case (.stop, .running):
            n.phase = .stopping; n.setFollow(false, local: false); n.extStop = true
        case (.stop, .stopping), (.stop, .mainBusy):
            guard s.follow else { return nil }
            n.setFollow(false, local: false)
        default:
            return nil                                                    // stopped; stop aus armed
        }
        return n
    }

    /// Darf ein Tick mit der erfassten Aktivierung eintreten? (EXT: beim Empfang erfasst,
    /// INT: das Token, das ClockSource beim Start bekam.)
    static func tickAllowed(_ s: TransportWord, source: TransportWord.Source, activation: UInt32) -> Bool {
        s.phase == .running && s.source == source && s.activation == activation & TransportWord.activationMask
    }

    // MARK: Lokale Aktionen (Main)

    enum LocalAction: Equatable { case play, stop, mode(TransportWord.Source) }

    /// Übergang einer lokalen Aktion; nil = keine Wirkung. `play` aus `stopped/armed` und ein
    /// Moduswechsel im Stopp führen nach `mainBusy` — Main bereitet dann vor und verlässt
    /// `mainBusy` mit `leaveMainBusy` (Folgestart gesetzt bei `play`).
    static func local(_ a: LocalAction, _ s: TransportWord) -> TransportWord? {
        var n = s
        switch (a, s.phase) {
        case (.play, .stopped), (.play, .armed):
            n.phase = .mainBusy; n.setFollow(true, local: true)
        case (.play, .stopping):
            guard !s.follow else { return nil }
            n.setFollow(true, local: true)
        case (.stop, .running):
            n.phase = .stopping; n.setFollow(false, local: false); n.extStop = false
        case (.stop, .stopping), (.stop, .mainBusy):
            guard s.follow else { return nil }
            n.setFollow(false, local: false)
        case (.mode(let q), .running):
            guard q != s.source else { return nil }
            n.source = q; n.activation = s.nextActivation()               // Sitzung läuft weiter
        case (.mode(let q), .stopped), (.mode(let q), .armed):
            guard q != s.source else { return nil }
            n.phase = .mainBusy; n.source = q; n.setFollow(false, local: false)
        case (.mode(let q), .stopping), (.mode(let q), .mainBusy):
            guard q != s.source else { return nil }
            // Quelle gilt ab diesem CAS (MIDI weist danach fremde Befehle ab); ein gemerkter
            // Folgestart verfällt — gespielt wird danach nur auf Play (v5, Codex TP4-03).
            n.source = q; n.setFollow(false, local: false)
        default:
            return nil
        }
        return n
    }

    /// Main nimmt den ruhenden Transport für Arbeit ohne Sitzungswechsel (Planinstallation).
    static func enterMainBusy(_ s: TransportWord) -> TransportWord? {
        guard s.phase == .stopped || s.phase == .armed else { return nil }
        var n = s; n.phase = .mainBusy; n.setFollow(false, local: false)
        return n
    }

    /// Abschluss: Quieszenz bewiesen, Sitzung abgeschlossen → `mainBusy` (Folgestart bleibt).
    static func finishStopping(_ s: TransportWord) -> TransportWord? {
        guard s.phase == .stopping else { return nil }
        var n = s; n.phase = .mainBusy; n.extStop = false
        return n
    }

    /// Verlassen von `mainBusy` mit vorbereiteter Sitzung `prepared` (nil: nicht vorbereitet oder
    /// Vorbereitung gescheitert → immer `stopped`). Folgestart → `running` (neue Aktivierung), sonst
    /// EXT → `armed`, INT → `stopped`. Planinstallation übergibt die schon vorbereitete Sitzung
    /// (aus `armed`) bzw. nil (aus `stopped`) — sie erzeugt keine neue Sitzung (v5, TP4-04).
    /// Die Engine ruft das als Schleife laden → berechnen → CAS auf dem aktuellen Wert (TP4-01).
    static func leaveMainBusy(_ s: TransportWord, prepared: UInt32?) -> TransportWord {
        precondition(s.phase == .mainBusy)
        var n = s
        if let p = prepared { n.session = p }
        if s.follow, prepared != nil {
            n.phase = .running; n.activation = s.nextActivation()
        } else if s.source == .ext, prepared != nil {
            n.phase = .armed
        } else {
            n.phase = .stopped
        }
        n.setFollow(false, local: false)
        return n
    }

    // MARK: Nachbereitung (Main)

    enum Reconcile: Equatable { case takeOverUI(UInt32), beginFinishStop(UInt32), none }

    /// Was Main beim Nachsehen tun muss. `uiSession`: Sitzung, deren UI übernommen ist;
    /// `finishing`: Sitzung, deren Abschluss schon läuft.
    static func reconcile(_ s: TransportWord, uiSession: UInt32?, finishing: UInt32?) -> Reconcile {
        switch s.phase {
        case .running where uiSession != s.session: return .takeOverUI(s.session)
        case .stopping where finishing != s.session: return .beginFinishStop(s.session)
        default: return .none
        }
    }
}
