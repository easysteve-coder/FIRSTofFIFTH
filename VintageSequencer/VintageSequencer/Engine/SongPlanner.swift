import Foundation

// MARK: - SongPlanner (v1.16.0, Codex M6)
//
// Main-seitige Songplanung als eigener Werttyp: aus Song, laufender Szene und deren
// Startpuls die nächsten Wechsel (Pattern, Szene, absoluter Puls) bzw. das Songende. Kennt
// weder Engine noch Snapshot; die Engine übernimmt das erste geplante Pattern als
// Vormerkung und publiziert. Verhalten unverändert gegenüber v1.15.2.

struct SongPlanner {
    /// `offset` (v1.20.164): Einstieg so viele Pulse nach dem Szenenanfang (Cycle-Sprung,
    /// Positionieren während der Wiedergabe); 0 = am Szenenanfang.
    /// `sequential` (v1.20.165): die Szene folgt direkt auf den vorigen Lauf (kein Sprung, kein
    /// Umlauf zum Songanfang) — nur dann laufen Spuren, die in beiden Abschnitten liegen, durch.
    struct Step: Equatable {
        var pattern: Int; var scene: Int; var pulse: Int; var offset = 0
        var sequential = false
        static func == (a: Step, b: Step) -> Bool {
            a.pattern == b.pattern && a.scene == b.scene && a.pulse == b.pulse && a.offset == b.offset
        }
        // `sequential` gehört nicht zur Gleichheit der Planungsschritte (Tests, Plan-Vergleiche), wohl
        // aber zur Identität der Plan-Linie (`PlanLedger.Entry`, Codex ARR-05).
    }

    /// Szene, deren Lauf gerade spielt; nil = kein Song-Lauf.
    private(set) var runStart: Int?
    /// Puls, auf dem dieser Lauf am Szenenanfang begonnen hätte (Sitzungspulse; liegt vor dem
    /// Einstieg, wenn der Lauf mitten in der Szene begann, v1.20.164, auch negativ).
    private(set) var runStartPulse = 0
    /// Lage des Einstiegs in den Lauf, Pulse nach dem Szenenanfang (v1.20.164).
    private(set) var runOffset = 0
    /// Lauf vor einem noch nicht erreichten Sprung (v1.20.164): für den Abspielpunkt bis zum
    /// Sprungpuls. nil ohne ausstehenden Sprung.
    private(set) var previousRun: (scene: Int, startPulse: Int, offset: Int)?
    /// Sprung mit Pflichtkanten (Codex 119-1, 120-1): der Plan läuft vom bestätigten Lauf (`previousRun`) natürlich bis
    /// zum Auftrag — Abschnitte, Taktart, Tempo, Cycle, Ende —, der Sprung folgt dahinter auf einem Taktstrich des dann
    /// gespielten Abschnitts. Bei jedem Nachfüllen neu eingeordnet; hinter einer ungeklärten Lücke wartet er.
    private(set) var keepEdges = false
    /// Der Plan endet am Horizont vor dem Sprung selbst (Codex 120-3): ein Bedienschritt, keine Pflichtkante.
    private(set) var planEndIsJump = false
    private var orderCounter: UInt32 = 0
    /// Vorausgeplante Wechsel; das erste Element ist die aktuelle Vormerkung.
    private(set) var plan: [Step] = []
    /// Puls des Songendes (−1 = keins im Plan).
    private(set) var stopAtPulse = -1
    /// Puls, auf dem nach dem letzten geplanten Schritt der nächste Wechsel fällig wäre
    /// (Horizont abgeschnitten); −1 = Plan reicht bis zum Ende bzw. Loop ohne Wechsel.
    private(set) var planEndPulse = -1
    /// Einstieg in den Song während der Wiedergabe (v1.20.155): erster Wechsel auf die Szene des
    /// Laufs, auf diesem Puls; danach gilt der Lauf wie gewohnt. nil = Lauf spielt schon.
    /// `offset`/`force` (v1.20.164): Sprung mitten in eine Szene; auch auf dasselbe Pattern ein
    /// Wechsel (die Spuren steigen an der Lage neu ein).
    /// `order`: Kennung des Auftrags (Codex 120-2); nur seine Bestätigung verbraucht ihn.
    private(set) var entry: (scene: Int, pulse: Int, offset: Int, force: Bool, order: UInt32)?

    private mutating func nextOrder() -> UInt32 {
        orderCounter &+= 1
        if orderCounter == 0 { orderCounter = 1 }
        return orderCounter
    }

    /// Höchstens so viele Wechsel plant ein Song mit Loop voraus (ohne Loop: bis zum Ende,
    /// begrenzt durch die Runtime-Slots).
    static let horizon = 16

    var isRunning: Bool { runStart != nil }

    /// Planbares Ziel: ein vorhandenes Pattern oder ein stiller Abschnitt (Zeitachse Z1a).
    static func playable(_ p: Int, _ patternCount: Int) -> Bool { (0..<patternCount).contains(p) || p == SongScene.silentPattern }
    var nextScene: Int? { plan.first?.scene }
    var switchAtPulse: Int { plan.first?.pulse ?? -1 }

    /// Neuer Lauf ab Szene `scene`, begonnen auf `pulse`, `offset` Pulse nach dem Szenenanfang.
    mutating func beginRun(scene: Int, pulse: Int, offset: Int = 0) {
        runStart = scene
        runStartPulse = pulse - offset
        runOffset = offset
        entry = nil
        previousRun = nil
        keepEdges = false
    }

    /// Song während der Wiedergabe einschalten (v1.20.155): auf `pulse` (nächster Taktstrich) zur
    /// Szene `scene` wechseln; ihr Lauf beginnt dort.
    mutating func enterRun(scene: Int, pulse: Int) {
        runStart = scene
        runStartPulse = pulse
        runOffset = 0
        entry = (scene, pulse, 0, false, nextOrder())
        previousRun = nil
        keepEdges = false
    }

    /// Positionieren während der Wiedergabe (v1.20.164): auf `pulse` (Taktstrich) in Szene `scene`
    /// springen, `offset` Pulse nach ihrem Anfang; immer ein Wechsel, auch auf dasselbe Pattern.
    mutating func jump(scene: Int, offset: Int, at pulse: Int, keepEdges: Bool = false) {
        // Steht schon ein Sprung oder Einstieg aus, spielt der Tick noch den Lauf davor (Codex ARR-01):
        // der bleibt der bestätigte Ausgang, nur das Ziel wird ersetzt.
        if entry == nil { previousRun = runStart.map { ($0, runStartPulse, runOffset) } }
        runStart = scene
        runStartPulse = pulse - offset
        runOffset = offset
        entry = (scene, pulse, offset, true, nextOrder())
        self.keepEdges = keepEdges && previousRun != nil
    }

    /// Ein natürlicher Schritt vor dem Sprung ist vollzogen (Codex 119-1): er ist der bestätigte Ausgang, der Sprung bleibt.
    mutating func passBridge(scene: Int, pulse: Int, offset: Int) {
        previousRun = (scene, pulse - offset, offset)
    }

    /// Sprungtermin verschieben (Main, auf einen Taktstrich des vor ihm gespielten Abschnitts).
    private mutating func retime(_ pulse: Int) {
        guard let e = entry else { return }
        entry = (e.scene, pulse, e.offset, e.force, e.order)
        runStartPulse = pulse - e.offset
    }

    /// Lauf auf eine gültige Szene begrenzen (Song wurde geändert).
    mutating func clampRun(sceneCount: Int) {
        if let r = runStart { runStart = min(r, max(0, sceneCount - 1)) }
    }

    mutating func clear() {
        runStart = nil
        entry = nil
        previousRun = nil
        keepEdges = false
        planEndIsJump = false
        plan = []
        stopAtPulse = -1
        planEndPulse = -1
    }

    /// Plant ab dem laufenden Lauf voraus. `playing` = gerade aktives Pattern,
    /// `maxDistinct` = so viele verschiedene Patterns passen in die Runtime-Slots.
    /// `ppb` = Pulse je Takt eines Patterns (v1.18.24: Taktart je Pattern) — ein Lauf zählt
    /// seine Takte in der Taktart seines Patterns.
    /// Rückgabe: false, wenn kein gültiger Lauf besteht (Plan dann leer).
    /// `cycle` (v1.20.164): Cycle-Bereich in Pulsen des Stücks, `sceneStarts` die Lage jeder Szene;
    /// mit Cycle plant `scheduleCycle`.
    /// Zulassung geplanter Schritte gegen die Runtime-Slots. Mit `identities` (v1.20.167, Codex
    /// ARR-02) zählen die tatsächlich gebundenen Identitäten je Abschnitt (zusammengesetzte Zeilen,
    /// Freeze-Spuren) gegen `slotBudget`; sonst wie bisher verschiedene Patterns gegen `maxDistinct`.
    /// Der erste Schritt (laufender + nächster Abschnitt) wird immer zugelassen.
    struct Admission {
        var distinct: Set<Int>
        var used: Set<UUID>
        let identities: ((Int) -> Set<UUID>)?
        let slotBudget: Int
        let maxDistinct: Int

        mutating func admit(_ st: Step, first: Bool) -> Bool {
            if let ids = identities {
                let u = used.union(ids(st.scene))
                if u.count > slotBudget, !first { return false }
                used = u; return true
            }
            if distinct.contains(st.pattern) { return true }
            if distinct.count >= maxDistinct, !first { return false }
            distinct.insert(st.pattern); return true
        }
    }

    @discardableResult
    mutating func schedule(song: Song, playing current: Int, patternCount: Int, maxDistinct: Int,
                           pulsesPerBar ppb: (Int) -> Int = { _ in Song.pulsesPerBar },
                           scenePulses: ((Int) -> Int)? = nil,
                           cycle: Range<Int>? = nil, sceneStarts: [Int] = [],
                           identities: ((Int) -> Set<UUID>)? = nil, occupied: Set<UUID> = [],
                           slotBudget: Int = .max) -> Bool {
        guard let start0 = runStart, song.isActive, song.scenes.indices.contains(start0) else {
            clear(); return false
        }
        var admission = Admission(distinct: [current], used: occupied, identities: identities,
                                  slotBudget: slotBudget, maxDistinct: maxDistinct)
        // Länge je Szene (Lineare Basis L2a): aus der Zeitkarte, sonst Takte × Taktlänge des Patterns.
        let sizes = song.scenes.indices.map { scenePulses?($0) ?? song.scenes[$0].bars * ppb(song.scenes[$0].pattern) }
        let sp: (Int) -> Int = { sizes.indices.contains($0) ? sizes[$0] : 0 }
        var out: [Step] = []
        var playing = current
        planEndIsJump = false
        if var e = entry, e.scene == start0 {
            if e.force, keepEdges, let pr = previousRun, song.scenes.indices.contains(pr.scene) {
                // Natürlicher Weg vom bestätigten Lauf bis zum Auftrag (Codex 120-1).
                var natural = self
                natural.runStart = pr.scene; natural.runStartPulse = pr.startPulse; natural.runOffset = pr.offset
                natural.entry = nil; natural.previousRun = nil; natural.keepEdges = false
                natural.schedule(song: song, playing: current, patternCount: patternCount, maxDistinct: maxDistinct,
                                 pulsesPerBar: ppb, scenePulses: scenePulses, cycle: cycle, sceneStarts: sceneStarts,
                                 identities: identities, occupied: occupied, slotBudget: slotBudget)
                var before = natural.plan.filter { $0.pulse < e.pulse }
                // Termin auf einen Taktstrich des zuletzt davor erreichten Abschnitts (wirksames Raster); ohne Schritt davor
                // der bestätigte Lauf selbst (Codex 121: ein alter Taktanker kann mitten in dessen Takt zeigen).
                if natural.planEndPulse < 0 || natural.planEndPulse >= e.pulse {
                    let (anchor, sceneIndex) = before.last.map { ($0.pulse - $0.offset, $0.scene) } ?? (pr.startPulse, pr.scene)
                    let sc = song.scenes[sceneIndex]
                    let bar = max(1, sc.meter?.pulsesPerBar ?? ppb(sc.pattern))
                    let at = anchor + max(1, (e.pulse - anchor + bar - 1) / bar) * bar
                    if at != e.pulse {
                        retime(at); e = entry!
                        return schedule(song: song, playing: current, patternCount: patternCount, maxDistinct: maxDistinct,
                                        pulsesPerBar: ppb, scenePulses: scenePulses, cycle: cycle, sceneStarts: sceneStarts,
                                        identities: identities, occupied: occupied, slotBudget: slotBudget)
                    }
                    before = natural.plan.filter { $0.pulse < e.pulse }
                }
                // Lücke vor dem Auftrag (Horizont, Slots) oder Ende davor: nur der natürliche Weg; der Sprung wartet.
                if natural.planEndPulse >= 0, natural.planEndPulse < e.pulse {
                    plan = before; stopAtPulse = -1; planEndPulse = natural.planEndPulse
                    return true
                }
                // Gleichstand: der rechtzeitige Sprung gewinnt (Codex 121), wie ohne Karte.
                if natural.stopAtPulse >= 0, natural.stopAtPulse < e.pulse {
                    plan = before; stopAtPulse = natural.stopAtPulse; planEndPulse = -1
                    return true
                }
                for b in before {
                    guard admission.admit(b, first: out.isEmpty) else {
                        plan = out; stopAtPulse = -1; planEndPulse = b.pulse
                        return true
                    }
                    out.append(b)
                    playing = b.pattern
                }
            }
            let p = song.scenes[e.scene].pattern
            if p != current || e.force, Self.playable(p, patternCount) {
                let st = Step(pattern: p, scene: e.scene, pulse: e.pulse, offset: e.offset)
                // Der Auftrag selbst braucht Slots, sobald Schritte davor liegen (Codex 120-3): sonst endet der Plan vor ihm.
                guard admission.admit(st, first: out.isEmpty) else {
                    plan = out; stopAtPulse = -1; planEndPulse = st.pulse; planEndIsJump = true
                    return true
                }
                out.append(st)
                playing = p
            }
        }
        if let cycle, sceneStarts.count == song.scenes.count {
            scheduleCycle(song: song, playing: playing, patternCount: patternCount,
                          cycle: cycle, sceneStarts: sceneStarts, scenePulses: sp, admission: admission, out: out)
            return true
        }
        var stopAt = -1, truncatedAt = -1
        var start = start0, pulse = runStartPulse
        // Ohne Loop bis zum Ende (+ stiller Nachlauf, Z1a), im Arrangement nach Zahl der Abschnitte; unter dem
        // 12-Bit-Bestätigungsfenster (Codex 120-6). Das reguläre Ende zählt nicht gegen die Grenze.
        let limit = song.loops ? Self.horizon : min(2000, max(Song.maxScenes, song.scenes.count) + 1)
        planning: while true {
            let run = song.run(from: start, playing: playing)
            // Lauf einer Szene, deren Pattern nicht (mehr) klingt (Song im Lauf geändert, R76-01): wie bisher im Raster des
            // klingenden Patterns zu Ende rechnen.
            let stale = song.scenes[start].pattern != playing && song.scenes[start].meter == nil
            let end = pulse + (stale ? run.bars * ppb(playing)
                                     : Self.runPulses(song, from: start, then: run.then, scenePulses: sp))
            switch run.then {
            case .scene(let i) where Self.playable(song.scenes[i].pattern, patternCount):
                guard out.count < limit else { truncatedAt = end; break planning }
                let p = song.scenes[i].pattern
                // Im normalen Lauf tritt die Wiedergabe immer aus Szene i−1 in i ein, auch nach einem über die Naht
                // verschmolzenen Lauf (Codex 93-1); nur der Eintritt in Szene 0 ist der Umlauf mit eigener Regel.
                let st = Step(pattern: p, scene: i, pulse: end, sequential: i > 0 || song.windowSplit(i))
                guard admission.admit(st, first: out.isEmpty) else { truncatedAt = end; break planning }
                out.append(st)
                start = i; playing = p; pulse = end
            case .scene, .end:
                stopAt = end
                break planning
            case .never:
                break planning
            }
        }
        plan = out
        stopAtPulse = stopAt
        planEndPulse = truncatedAt
        return true
    }
    /// Pulse eines Laufs ab `start` bis zur Folgeszene `then` (zyklisch), bis zum Songende bzw. einmal rundum
    /// (L2a: Summe der Szenenlängen aus der Zeitkarte; für Altprojekte gleich Takte × Taktlänge des Patterns).
    static func runPulses(_ song: Song, from start: Int, then: Song.RunEnd, scenePulses: (Int) -> Int) -> Int {
        let n = song.scenes.count
        guard song.scenes.indices.contains(start) else { return 0 }
        var i = start, sum = 0, k = 0
        repeat {
            sum += scenePulses(i)
            i = (i + 1) % n
            k += 1
            if case .scene(let j) = then, i == j { break }
            if case .end = then, i == 0 { break }
        } while k < n
        return sum
    }

    /// Planung mit Cycle (v1.20.164). Läufe gleicher Patterns wie ohne Cycle; erreicht die Lage das
    /// Cycle-Ende (und lag sie davor), springt der Plan auf den Cycle-Anfang: Wechsel in dessen
    /// Szene mit Versatz, auch auf dasselbe Pattern. Am Songende ohne Cycle-Treffer wie ohne Cycle
    /// (von vorn mit einem Wechsel auf Szene 1, oder Ende). Der Cycle endet nie von selbst.
    private mutating func scheduleCycle(song: Song, playing current: Int, patternCount: Int,
                                        cycle: Range<Int>, sceneStarts: [Int], scenePulses: (Int) -> Int,
                                        admission initial: Admission, out initialOut: [Step]) {
        let n = song.scenes.count
        let total = sceneStarts[n - 1] + scenePulses(n - 1)
        func sceneAt(_ p: Int) -> Int { sceneStarts.lastIndex { $0 <= p } ?? 0 }
        var admission = initial, out = initialOut
        var start = runStart ?? 0, playing = current, base = runStartPulse
        // Lage im Stück, an der die Wiedergabe in diesen Lauf eintritt (Einstieg mitten in der Szene).
        var pos = sceneStarts[start] + runOffset
        var stopAt = -1, truncatedAt = -1
        planning: while true {
            let s0 = sceneStarts[start]
            var j = start + 1
            // Gleiche Regel wie `Song.run`: ein anderes wirksames Tempo trennt (Codex 43).
            while j < n, !song.scenes[j].restart, song.windowsRepeat(j, start), song.scenes[j].pattern == playing,
                  song.scenes[j].rows == song.scenes[start].rows,
                  song.tempo(at: j) == song.tempo(at: start), song.scenes[j].meter == song.scenes[start].meter { j += 1 }
            let runEnd = j < n ? sceneStarts[j] : total
            let next: Step
            if pos < cycle.upperBound, cycle.upperBound <= runEnd {
                let i = sceneAt(cycle.lowerBound)
                next = Step(pattern: song.scenes[i].pattern, scene: i, pulse: base + (cycle.upperBound - s0),
                            offset: cycle.lowerBound - sceneStarts[i])
            } else if j < n {
                next = Step(pattern: song.scenes[j].pattern, scene: j, pulse: base + (runEnd - s0), sequential: true)
            } else if song.loops {
                next = Step(pattern: song.scenes[0].pattern, scene: 0, pulse: base + (total - s0),
                            sequential: song.windowSplit(0))
            } else {
                stopAt = base + (total - s0)
                break planning
            }
            // Hinter dem Cycle (unerreichbar) ohne Stückloop: endliches Limit wie ohne Cycle (Codex 121).
            let reach = song.loops || pos < cycle.upperBound ? Self.horizon : min(2000, max(Song.maxScenes, n) + 1)
            guard out.count < reach, Self.playable(next.pattern, patternCount) else {
                truncatedAt = next.pulse; break planning
            }
            guard admission.admit(next, first: out.isEmpty) else { truncatedAt = next.pulse; break planning }
            out.append(next)
            start = next.scene; playing = next.pattern
            base = next.pulse - next.offset
            pos = sceneStarts[start] + next.offset
        }
        plan = out
        stopAtPulse = stopAt
        planEndPulse = truncatedAt
    }
}

// MARK: - PlanLedger (v1.16.0, Codex M6; Verträge R1/R6 aus v1.15.2)
//
// Sitzungen und Plan-Linien auf Main: welche Schritte unter welcher Linie geplant waren,
// nach absoluter Aktivierungsnummer. Die letzten vier Linien bleiben, damit ein Wechsel,
// den der Tick-Thread noch unter einer abgelösten Linie vollzogen hat, zuordenbar bleibt.

struct PlanLedger {
    /// `offset` und `sequential` gehören zur Identität (Codex ARR-05): ein anderer Einstieg oder
    /// Übergang auf demselben Puls ist eine neue Plan-Linie.
    /// `content` (v1.20.168, Codex R2-04): Fingerabdruck des Abschnittsinhalts (Spuren, Vorlauf) —
    /// eine geänderte Zeilenquelle auf demselben Schritt ist eine neue Linie.
    typealias Entry = (pattern: Int, scene: Int?, pulse: Int, offset: Int, sequential: Bool, content: Int)
    /// `bindings`: Runtime-Identitäten, mit denen der Schritt veröffentlicht wurde. Bis der Übergang
    /// bestätigt ist, hält Main genau diese (nicht die aus dem aktuellen Modell neu berechneten).
    struct Line {
        var id: UInt32; var steps: [Int: Entry]; var bindings: [Int: Set<UUID>] = [:]
        /// Aktivierungen, die als technische Grenze veröffentlicht wurden (Z2a-2d, Codex 119-4).
        var technical: Set<Int> = []
        /// Auftragskennung des Sprungs je Aktivierung (Codex 120-2).
        var orders: [Int: UInt32] = [:]
        /// Tick-Zähler (`tickStarted`), gelesen NACH der Veröffentlichung des ablösenden Bundles
        /// (v1.20.170, Codex R4-02); nil = aktuelle oder noch nicht veröffentlicht abgelöste Linie.
        var supersededAtTick: UInt64?
    }

    /// Wiedergabe-Sitzung (nie 0 im unteren Byte: 0 im Stempel = „keine Sitzung").
    private(set) var session: UInt32 = 0
    private(set) var currentID: UInt32 = 0
    private var idCounter: UInt32 = 0
    private(set) var lines: [Line] = []
    /// Unerreichbare Linien darüber hinaus fallen weg; erreichbare nie (R4-02).
    static let keptLines = 4
    /// Rückstau (R4-02): so viele erreichbare abgelöste Linien höchstens; darüber wartet Main mit
    /// einer neuen Linie, bis der Tick weitergezogen ist.
    static let maxReachableLines = 32

    mutating func beginSession() {
        session &+= 1
        if session & 0xFF == 0 { session &+= 1 }
        lines.removeAll()
        currentID = 0
    }

    /// Stimmt das Sitzungsbyte eines Stempels mit der laufenden Sitzung überein?
    func matchesSession(stampByte: UInt32) -> Bool { stampByte == session & 0xFF }

    /// Schritte der aktuellen Linie fortschreiben, solange jeder schon geplante künftige
    /// Schritt gleich bleibt; sonst neue Linie. Rückgabe: true = neue Linie begonnen.
    /// Schreibt `steps` die aktuelle Linie fort (kein geplanter künftiger Schritt ändert sich)?
    /// Eintrittsart (technisch) und Auftrag gehören zur Identität (Codex 120-2): ein Sprung mit gleichen Werten wie ein
    /// natürlicher Schritt ist eine neue Linie.
    func continuesCurrent(_ steps: [Int: Entry], serial: Int, technical: Set<Int> = [], orders: [Int: UInt32] = [:]) -> Bool {
        guard let l = lines.first(where: { $0.id == currentID }) else { return false }
        return l.steps.allSatisfy { known in
            known.key <= serial || steps[known.key].map { e in
                e.pattern == known.value.pattern && e.scene == known.value.scene
                    && e.pulse == known.value.pulse && e.offset == known.value.offset
                    && e.sequential == known.value.sequential && e.content == known.value.content
                    && technical.contains(known.key) == l.technical.contains(known.key)
                    && orders[known.key] == l.orders[known.key] } ?? false }
    }

    mutating func record(_ steps: [Int: Entry], serial: Int, bindings: [Int: Set<UUID>] = [:], technical: Set<Int> = [],
                         orders: [Int: UInt32] = [:], tickDone: UInt64 = 0, stampPlan: UInt32? = nil) -> Bool {
        if continuesCurrent(steps, serial: serial, technical: technical, orders: orders),
           let i = lines.firstIndex(where: { $0.id == currentID }) {
            lines[i].steps.merge(steps) { _, new in new }
            lines[i].bindings.merge(bindings) { _, new in new }
            for k in steps.keys {
                if technical.contains(k) { lines[i].technical.insert(k) } else { lines[i].technical.remove(k) }
                lines[i].orders[k] = orders[k]
            }
            return false
        }
        idCounter &+= 1
        if idCounter & 0xFFF == 0 { idCounter &+= 1 }   // 0 im 12-Bit-Feld = keine Linie
        currentID = idCounter
        lines.append(Line(id: currentID, steps: steps, bindings: bindings, technical: technical, orders: orders))
        // Nur unerreichbare Linien fallen weg (R4-02), älteste zuerst.
        while lines.count > Self.keptLines,
              let i = lines.firstIndex(where: { !isReachable($0, tickDone: tickDone, stampPlan: stampPlan) }) {
            lines.remove(at: i)
        }
        return true
    }

    /// Bestätigte Vergangenheit verwerfen (Architektur 12/2026 A7): Schritte und Bindungen vor `serial` liest niemand
    /// mehr — Stempel zeigen auf `serial + k` mit k ≥ 1, Main liest danach `serial` selbst, `continuesCurrent` und
    /// `plannedBindings` übergehen alles bis `serial`. So wächst eine lang fortgeschriebene Linie nicht mit der Spielzeit.
    mutating func prune(before serial: Int) {
        for i in lines.indices {
            lines[i].steps = lines[i].steps.filter { $0.key >= serial }
            lines[i].bindings = lines[i].bindings.filter { $0.key >= serial }
            lines[i].technical = lines[i].technical.filter { $0 >= serial }     // Codex 120-5
            lines[i].orders = lines[i].orders.filter { $0.key >= serial }
        }
    }

    /// Nach der Veröffentlichung (R4-02): abgelöste, noch unmarkierte Linien bekommen den danach
    /// gelesenen Tick-Zähler. Erst ab hier zählt der Fortschritt des Ticks für ihre Freigabe.
    mutating func markPublished(tickStarted: UInt64) {
        for i in lines.indices where lines[i].id != currentID && lines[i].supersededAtTick == nil {
            lines[i].supersededAtTick = tickStarted
        }
    }

    /// Linie zum 12-Bit-Planfeld eines Stempels.
    func line(stampPlan: UInt32) -> Line? { lines.first { $0.id & 0xFFF == stampPlan } }

    /// Veröffentlichte Bindungen aller Schritte nach `serial` in allen bekannten Linien (R2-04):
    /// der Tick kann jeden davon noch erreichen, bevor Main nachzieht.
    func plannedBindings(after serial: Int, tickDone: UInt64 = 0, stampPlan: UInt32? = nil) -> Set<UUID> {
        var out = Set<UUID>()
        for l in lines {
            if l.id == currentID {
                for (s, b) in l.bindings where s > serial { out.formUnion(b) }
            } else if isReachable(l, tickDone: tickDone, stampPlan: stampPlan), let b = l.bindings[serial + 1] {
                // Abgelöste Linie (R3-01): der Tick erreicht höchstens ihren nächsten Schritt.
                out.formUnion(b)
            }
        }
        return out
    }

    /// Kann der Tick eine abgelöste Linie noch erreichen? Ja, solange kein nach ihrer Ablösung
    /// begonnener Tick abgeschlossen ist (`+ 2`: ein Tick kann sein Bundle vor dem Zählen erworben
    /// haben), oder wenn der letzte Stempel auf sie zeigt (Main hat noch nicht nachgezogen).
    func isReachable(_ l: Line, tickDone: UInt64, stampPlan: UInt32?) -> Bool {
        guard l.id != currentID else { return true }
        if let p = stampPlan, l.id & 0xFFF == p { return true }
        guard let at = l.supersededAtTick else { return true }
        return tickDone < at &+ 2
    }

    /// Erreichbare abgelöste Linien, jüngste zuerst (für die Vorgängerliste des Bundles).
    func reachableSuperseded(tickDone: UInt64, stampPlan: UInt32?) -> [UInt32] {
        lines.reversed().filter { $0.id != currentID && isReachable($0, tickDone: tickDone, stampPlan: stampPlan) }.map(\.id)
    }

}
