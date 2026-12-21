import Testing
import Foundation
@testable import VintageSequencer

// Puls↔Zeit-Abbildung (Etappe 8a Schritt 3): Sollwerte unabhängig aus BPM und Pulsen gerechnet.

@MainActor struct TempoMapTests {

    private func spp(_ bpm: Double) -> Double { 60.0 / (bpm * 24.0) }

    @Test func constantTempoIsLinear() {
        let m = TempoMap(version: 1, bpm: 120)
        #expect(m.seconds(atPulse: 96) == 2.0)
        #expect(m.pulse(atSeconds: 2.0) == 96)
        #expect(m.frame(atPulse: 96, sampleRate: 48_000) == 96_000)
        #expect(m.seconds(atPulse: -24) == -0.5, "vor dem Anfang: erste Steigung")
    }

    /// 120→60 mit Taktartwechsel 4/4 → 3/4: Kante bei P96, stetig; rechts doppelte Pulsdauer.
    @Test func aTempoEdgeWithAMeterChangeIsContinuous() {
        let e = SequencerEngine()
        e.patterns[1].timeSignature = TimeSignature(numerator: 3, denominator: 4)
        var b = SongScene(pattern: 1, bars: 2); b.bpm = 60
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), b], enabled: true))
        let layout = e.arrangementLayout()
        let m = TempoMap(version: 7, layout: layout, tempo: { e.song.tempo(at: $0) > 0 ? e.song.tempo(at: $0) : 120 })
        #expect(m.segments.count == 2 && m.totalPulses == 96 + 2 * 72)
        let edge = 96 * spp(120)
        #expect(abs(m.seconds(atPulse: 96) - edge) < 1e-12)
        #expect(abs(m.seconds(atPulse: 95) - (edge - spp(120))) < 1e-12, "links im alten Tempo")
        #expect(abs(m.seconds(atPulse: 97) - (edge + spp(60))) < 1e-12, "rechts im neuen Tempo")
        #expect(abs(m.seconds(atPulse: 240) - (edge + 144 * spp(60))) < 1e-12)
        #expect(abs(m.seconds(atPulse: 250) - (edge + 154 * spp(60))) < 1e-12, "hinter dem Ende: letzte Steigung")
        for p in stride(from: -10.0, through: 260.0, by: 0.37) {
            #expect(abs(m.pulse(atSeconds: m.seconds(atPulse: p)) - p) < 1e-9, "Umkehrung bei \(p)")
        }
        #expect(m.bpm(atPulse: 95.9) == 120 && m.bpm(atPulse: 96) == 60)
        // Frames je Seite: 48 kHz, an der Kante genau 96 000.
        #expect(m.frame(atPulse: 96, sampleRate: 48_000) == 96_000)
        #expect(m.frame(atPulse: 97, sampleRate: 48_000) == Int64(98_000))
        #expect(m.frame(atPulse: 95, sampleRate: 48_000) == Int64(95_000))
    }

    /// Gleiche Tempi benachbarter Abschnitte verschmelzen; die Zeit bleibt dieselbe.
    @Test func equalNeighboursMerge() {
        var layout = ArrangementLayout()
        layout = ArrangementLayout.build(song: Song(scenes: [SongScene(pattern: 0, bars: 1), SongScene(pattern: 0, bars: 1),
                                                             SongScene(pattern: 0, bars: 1)], enabled: true),
                                         patterns: SequencerEngine().patterns, fallbackPattern: 0)
        let m = TempoMap(version: 1, layout: layout, tempo: { [90, 90, 45][$0] })
        #expect(m.segments.map(\.startPulse) == [0, 192])
        #expect(abs(m.seconds(atPulse: 200) - (192 * spp(90) + 8 * spp(45))) < 1e-12)
    }

    /// Die Sitzung legt die Abbildung beim Start fest und verwirft sie beim Stopp.
    @Test func theSessionOwnsItsMap() {
        let e = SequencerEngine()
        e.sceneTemposEnabled = true
        e.setBPM(120)
        var b = SongScene(pattern: 0, bars: 1); b.bpm = 60
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), b], enabled: true))
        e._detachClockSource()
        #expect(e.sessionTempoMap == nil)
        e.play()
        let m = e.sessionTempoMap
        #expect(m?.segments.count == 2 && m?.bpm(atPulse: 0) == 120 && m?.bpm(atPulse: 96) == 60)
        e.setBPM(90)
        #expect(e.sessionTempoMap == m, "Projekttempo im Lauf ändert die Fassung nicht")
        e.stop()
        #expect(e.sessionTempoMap == nil)
        e.play()
        #expect(e.sessionTempoMap?.bpm(atPulse: 0) == 90 && e.sessionTempoMap?.version != m?.version, "neue Fassung")
        e.stop()
    }

    /// 44,1 kHz und 97 BPM: Frames aus unabhängig gerechneten Sekunden, ungültige Raten im Fehlerpfad.
    @Test func framesAtAnOddRateAndTempo() {
        let m = TempoMap(version: 1, bpm: 97)
        for p in [0.0, 1.0, 13.5, 96.0, 1234.25, -7.0] {
            let expected = Int64((p * spp(97) * 44_100).rounded())
            #expect(m.frame(atPulse: p, sampleRate: 44_100) == expected, "P\(p)")
            if let f = m.frame(atPulse: p, sampleRate: 44_100), let back = m.pulse(atFrame: f, sampleRate: 44_100) {
                #expect(abs(back - p) * spp(97) <= 0.5 / 44_100 + 1e-12, "höchstens ein halber Frame")
            }
        }
        #expect(m.frame(atPulse: 1, sampleRate: 0) == nil && m.frame(atPulse: .nan, sampleRate: 48_000) == nil)
        #expect(m.frame(atPulse: 1e300, sampleRate: 48_000) == nil && m.pulse(atFrame: 5, sampleRate: -1) == nil)
        #expect(m.pulse(atFrame: 1, sampleRate: .leastNonzeroMagnitude) == nil && m.pulse(atFrame: .max, sampleRate: 48_000) == nil,
                "Umkehrung im selben Bereich wie der Hinweg (R46-04)")
    }

    /// Codex 45: eine Karte nur für einen Song-Lauf — ein Pattern-Lauf (Song aus) hat keine.
    @Test func onlyASongRunHasAMap() {
        let e = SequencerEngine()
        e.sceneTemposEnabled = true
        var b = SongScene(pattern: 0, bars: 1); b.bpm = 60
        e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), b], enabled: false))
        e._detachClockSource()
        e.play()
        #expect(e.sessionTempoMap == nil && e.sceneTempo(1) == 0)
        e.stop()
    }
}

/// R63-01: eine unter EXT vorbereitete Sitzung (ohne Karte) behält ihre Erfassung über einen wiederholten EXT-Befehl in
/// `armed`, den Start per 0xFA und den Wechsel auf INT im Lauf: Abschnittstempi bleiben 0, die erste INT-Antwort hat
/// das Projekttempo. Ein neuer INT-Start erfasst danach regulär.
@MainActor struct PreparedExternalSessionTests {
    @Test func aPreparedExternalSessionKeepsItsCapture() {
        let e = SequencerEngine()
        e.sceneTemposEnabled = true
        e.setBPM(120)
        var a = SongScene(pattern: 0, bars: 1); a.bpm = 60
        e.replaceSong(Song(scenes: [a, SongScene(pattern: 0, bars: 1)], enabled: true))
        e._detachClockSource()
        e.setClockMode(.external)
        e.setClockMode(.external)                                   // gleicher Befehl in `armed`
        #expect(e.sessionTempiCaptured && e.sessionTempoMap == nil)
        e._receive(.start)
        #expect(e.isPlaying)
        e.setClockMode(.internal)                                   // im Lauf, ohne Karte: Sitzung läuft weiter
        #expect(e.isPlaying && e.sessionTempiCaptured && e.sessionTempoMap == nil)
        #expect(e.sceneTempo(0) == 0, "kein Modelltempo in der kartenlosen Sitzung")
        let reply = e.clockTick(at: mach_absolute_time() + 50_000_000)
        #expect(reply.bpm == 120, "erste INT-Antwort im Projekttempo, war \(reply.bpm)")
        e.stop()
        #expect(!e.isPlaying && !e.sessionTempiCaptured && e.sessionTempoMap == nil, "Stopp räumt die Erfassung ab")
        e.play()
        #expect(e.sessionTempoMap?.bpm(atPulse: 0) == 60, "neuer INT-Start erfasst das Modell")
        e.stop()
    }

    /// R64-01: EXT bei 120 vorbereitet, Projekttempo unter EXT auf 100, Start per 0xFA ohne UI-Übernahme, dann INT. Die
    /// erste INT-Antwort des Ticks muss das neue Wiedergabetempo (100) tragen, nicht das alte Bundle-Tempo.
    @Test func switchingToInternalBeforeTheTakeOverPublishesTheTempo() {
        let e = SequencerEngine()
        e.setBPM(120)
        e._detachClockSource()
        e.setClockMode(.external)
        e.setBPM(100)                                               // unter EXT: nur Projektwert
        #expect(e._receiveRT(.start))                               // läuft, UI noch nicht übernommen
        let session = e._transportSession
        e.setClockMode(.internal)
        #expect(e._transportSession == session && e.sessionTempoMap == nil)
        let reply = e.clockTick(at: mach_absolute_time() + 50_000_000)
        #expect(reply.bpm == 100, "erste INT-Antwort im neuen Wiedergabetempo, war \(reply.bpm)")
        e.stop()
    }

    /// R65-01: die EXT-Schätzung erreicht den Projektwert schon in `armed` (Bundle bleibt beim alten Wert); nach Start
    /// per 0xFA und Wechsel auf INT trägt das Bundle trotzdem das Wiedergabetempo.
    @Test func switchingToInternalAtTheSameTempoStillPublishes() {
        let e = SequencerEngine()
        e.setBPM(120)
        e._detachClockSource()
        e.setClockMode(.external)
        e.setBPM(100)
        e.applyExternalBPMEstimate(100)                             // Schätzung im Stillstand: Anzeige 100, Bundle 120
        #expect(e._receiveRT(.start))
        e.setClockMode(.internal)                                   // gleicher Wert: der Sink feuert nicht
        let reply = e.clockTick(at: mach_absolute_time() + 50_000_000)
        #expect(reply.bpm == 100, "erste INT-Antwort 100, war \(reply.bpm)")
        e.stop()
    }

    /// R65-02: ein EXT-Tick, der zwischen der INT-Publikation und dem Quellen-CAS eintritt, übernimmt nicht das
    /// Projekttempo, sondern bleibt beim EXT-Tempo; der erste INT-Tick danach hat das Projekttempo.
    @Test func aLastExternalTickKeepsTheExternalTempo() {
        let e = SequencerEngine()
        e.setBPM(120)
        e._detachClockSource()
        e.setClockMode(.external)
        e.setBPM(100)                                               // Projektwert, Wiedergabe bleibt 120
        #expect(e._receiveRT(.start))
        let t0 = mach_absolute_time() + 50_000_000
        e._rt3aDriveOneExternalTick(at: t0)
        #expect(e._lastTickBPM == 120)
        var extTempo = 0.0, ran = false
        e._beforeModeCAS = {
            let n = e._tempoDecisions
            e._rt3aDriveOneExternalTick(at: t0 + 1_000_000); extTempo = e._lastTickBPM; ran = e._tempoDecisions == n + 1
        }
        e.setClockMode(.internal)
        #expect(ran && extTempo == 120, "letzter EXT-Tick lief mit dem EXT-Tempo, war \(extTempo)")
        let reply = e.clockTick(at: t0 + 2_000_000)
        #expect(reply.bpm == 100, "erster INT-Tick mit dem Projekttempo, war \(reply.bpm)")
        e.stop()
    }

    /// R65-02 Rest: der erste EXT-Tick der Sitzung, unmittelbar vor dem Quellen-CAS EXT → INT (Bundle schon für INT
    /// veröffentlicht), nimmt das vorbereitete EXT-Tempo, nicht das Projekttempo; die Box trägt beide.
    @Test func theFirstExternalTickBeforeTheSwitchKeepsTheExternalTempo() {
        let e = SequencerEngine()
        e.setBPM(120)
        e._detachClockSource()
        e.setClockMode(.external)
        e.setBPM(100)
        #expect(e._receiveRT(.start))
        let t0 = mach_absolute_time() + 50_000_000
        var extTempo = 0.0, box: (Double, Double)?
        e._beforeModeCAS = {
            box = e._rt1PublishedBundle().map { ($0.bpm, $0.extBPM) }
            e._rt3aDriveOneExternalTick(at: t0); extTempo = e._lastTickBPM
        }
        e.setClockMode(.internal)
        #expect(box.map { $0 == (100, 120) } == true, "Box vor dem CAS: INT 100, EXT 120, war \(String(describing: box))")
        #expect(extTempo == 120, "erster EXT-Tick mit dem EXT-Tempo, war \(extTempo)")
        #expect(e.clockTick(at: t0 + 1_000_000).bpm == 100)
        e.stop()
    }

    /// R66-01: EXT 120 → INT 100 → zurück auf EXT in derselben Sitzung, der Master liefert danach genau 100: der EXT-Tick
    /// spielt 100 (angezeigter Wert als Ausgangsschätzung), nicht das frühere EXT-Tempo 120.
    @Test func switchingBackToExternalStartsFromTheShownTempo() {
        let e = SequencerEngine()
        e.setBPM(120)
        e._detachClockSource()
        e.setClockMode(.external)
        e.setBPM(100)
        #expect(e._receiveRT(.start))
        let t0 = mach_absolute_time() + 50_000_000
        e._rt3aDriveOneExternalTick(at: t0)
        #expect(e._lastTickBPM == 120)
        e.setClockMode(.internal)
        #expect(e.clockTick(at: t0 + 1_000_000).bpm == 100)
        e.setClockMode(.external)
        e.applyExternalBPMEstimate(100)                             // gleicher Wert: kein Sink
        #expect(e._rt1PublishedBundle()?.extBPM == 100, "Box trägt EXT 100")
        let n = e._tempoDecisions
        e._rt3aDriveOneExternalTick(at: t0 + 2_000_000)
        #expect(e._tempoDecisions == n + 1, "EXT-Tick lief")
        #expect(e._lastTickBPM == 100, "EXT nach dem Rückweg mit 100, war \(e._lastTickBPM)")
        e.stop()
    }

    /// R66-02: nach INT → EXT veröffentlicht Main eine neue EXT-Schätzung; die Box trägt für einen noch zugelassenen
    /// INT-Tick weiter das Projekttempo.
    @Test func anExternalEstimateLeavesTheInternalTempoInTheBox() {
        let e = SequencerEngine()
        e.setBPM(100)
        e._detachClockSource()
        e.play()
        e.setClockMode(.external)
        e.applyExternalBPMEstimate(130)
        let b = e._rt1PublishedBundle()
        #expect(b?.bpm == 100 && b?.extBPM == 130, "INT 100, EXT 130, war \(String(describing: b?.bpm)) / \(String(describing: b?.extBPM))")
        e.stop()
    }

    /// R67-01: EXT bei 120 vorbereitet, Projekttempo in `armed` auf 100, dann INT; ein 0xFA gewinnt zwischen der
    /// Phasenprüfung und dem Quellen-CAS. Das Bundle der so gestarteten Sitzung trägt danach INT 100.
    @Test func aStartBetweenCheckAndSwitchStillPublishes() {
        let e = SequencerEngine()
        e.setBPM(120)
        e._detachClockSource()
        e.setClockMode(.external)
        e.setBPM(100)
        let armed = e._transportSession
        #expect(e._rt1PublishedBundle()?.bpm == 120, "alte Box in armed")
        e._beforeModeCAS = { _ = e._receiveRT(.start) }
        e.setClockMode(.internal)
        #expect(e._transportSession == armed && e._rt1PublishedBundle()?.bpm == 100)
        #expect(e.clockTick(at: mach_absolute_time() + 50_000_000).bpm == 100)
        e.stop()
    }

    /// R68-01: ein F8, dessen Transportwort vor EXT → INT → EXT gelesen wurde, beginnt keine Messung für die neue
    /// Aktivierung. Danach 25 F8 im Abstand von 25 ms (100 BPM): die Schätzung ist 100, nicht ein Mischwert.
    @Test func aStaleClockPulseDoesNotStartTheNewMeasurement() async throws {
        let e = SequencerEngine()
        e.setBPM(120)
        e._detachClockSource()
        e.setClockMode(.external)
        #expect(e._receiveRT(.start))
        let ms = { (x: Double) in HostTime.nanosToMachTime(UInt64(x * 1_000_000)) }
        let base = mach_absolute_time() + ms(200)
        e._afterF8Capture = { e.setClockMode(.internal); e.setClockMode(.external) }
        e.midi.onClockPulse?(base)                                  // alte Aktivierung, Zeit 0
        for k in 0..<25 { e.midi.onClockPulse?(base + ms(125 + 25 * Double(k))) }
        try await Task.sleep(nanoseconds: 100_000_000)              // Schätzung erreicht Main
        #expect(e.bpm == 100, "Schätzung der neuen Aktivierung 100, war \(e.bpm)")
        e.stop()
    }

    /// R69-01: dasselbe im Stillstand (`armed`, gleiche Aktivierung): ein alter F8 über EXT → INT → EXT beginnt keine
    /// Messung der neuen Vorbereitung; eine schon eingereihte alte Schätzung wird nach den Wechseln verworfen.
    @Test func aStaleClockPulseInTheArmedStateIsSeparated() async throws {
        let e = SequencerEngine()
        e.setBPM(120)
        e._detachClockSource()
        e.setClockMode(.external)
        let ms = { (x: Double) in HostTime.nanosToMachTime(UInt64(x * 1_000_000)) }
        let base = mach_absolute_time() + ms(200)
        e._afterF8Capture = { e.setClockMode(.internal); e.setClockMode(.external) }
        e.midi.onClockPulse?(base)
        for k in 0..<25 { e.midi.onClockPulse?(base + ms(125 + 25 * Double(k))) }
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(e.bpm == 100, "Schätzung 100 statt Mischwert, war \(e.bpm)")
        // Eingereihte Schätzung (50 BPM-Folge), dann zwei Wechsel vor ihrer Ausführung: verworfen.
        for k in 0..<25 { e.midi.onClockPulse?(base + ms(2_000 + 50 * Double(k))) }
        e.setClockMode(.internal); e.setClockMode(.external)
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(e.bpm == 120, "alte Schätzung (50) verworfen, Projekttempo nach dem Wechsel über INT, war \(e.bpm)")
    }

    /// R69-03: ein lückenloser F8-Strom über 0xFA: der Messvorlauf aus `armed` zählt, der erste F8 im Lauf schließt
    /// die Messung (100 BPM) ab.
    @Test func aStartKeepsTheMeasurementLeadIn() async throws {
        let e = SequencerEngine()
        e.setBPM(120)
        e._detachClockSource()
        e.setClockMode(.external)
        let ms = { (x: Double) in HostTime.nanosToMachTime(UInt64(x * 1_000_000)) }
        let base = mach_absolute_time() + ms(200)
        for k in 0..<24 { e.midi.onClockPulse?(base + ms(25 * Double(k))) }
        #expect(e._receiveRT(.start))
        e.midi.onClockPulse?(base + ms(600))
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(e.bpm == 100, "Schätzung mit dem ersten F8 im Lauf, war \(e.bpm)")
        e.stop()
    }

    /// R70-01: Taktlücke an FA (24 F8 bis 575 ms, Start, weiter ab 700 ms): der erste F8 im Lauf schließt kein
    /// Mischfenster (85,7), das Fenster beginnt bei 700 ms neu und misst 100.
    @Test func aGapAtTheStartBeginsANewMeasurement() async throws {
        let e = SequencerEngine()
        e.setBPM(120)
        e._detachClockSource()
        e.setClockMode(.external)
        let ms = { (x: Double) in HostTime.nanosToMachTime(UInt64(x * 1_000_000)) }
        let base = mach_absolute_time() + ms(200)
        for k in 0..<24 { e.midi.onClockPulse?(base + ms(25 * Double(k))) }
        #expect(e._receiveRT(.start))
        e.midi.onClockPulse?(base + ms(700))
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(e.bpm == 120, "kein Mischwert nach der Lücke, war \(e.bpm)")
        for k in 1...24 { e.midi.onClockPulse?(base + ms(700 + 25 * Double(k))) }
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(e.bpm == 100, "neue Messung ab der Lücke, war \(e.bpm)")
        e.stop()
    }

    /// R70-02: ein Paket mit Zeit vor dem Wechsel, das erst danach verarbeitet wird (0 ms, dann 125 ms und alle
    /// 25 ms): das Fenster beginnt nach dem Sprung neu und misst 100.
    @Test func aLatePacketFromBeforeTheSwitchIsSeparated() async throws {
        let e = SequencerEngine()
        e.setBPM(120)
        e._detachClockSource()
        e.setClockMode(.external)
        let ms = { (x: Double) in HostTime.nanosToMachTime(UInt64(x * 1_000_000)) }
        let base = mach_absolute_time() + ms(200)
        e.setClockMode(.internal); e.setClockMode(.external)
        e.midi.onClockPulse?(base)
        for k in 0..<24 { e.midi.onClockPulse?(base + ms(125 + 25 * Double(k))) }
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(e.bpm == 120, "kein Mischwert aus dem Fenster mit Lücke, war \(e.bpm)")
        for k in 24..<48 { e.midi.onClockPulse?(base + ms(125 + 25 * Double(k))) }
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(e.bpm == 100, "nächstes Fenster misst 100, war \(e.bpm)")
    }

    /// Gleichmäßigkeitsprüfung (R70-01/02): Paketjitter von ±3 ms bei 25 ms Abstand beginnt kein Fenster neu.
    @Test func aJitteryStreamStillMeasures() async throws {
        let e = SequencerEngine()
        e.setBPM(120)
        e._detachClockSource()
        e.setClockMode(.external)
        let ms = { (x: Double) in HostTime.nanosToMachTime(UInt64(x * 1_000_000)) }
        let base = mach_absolute_time() + ms(200)
        for k in 0..<25 { e.midi.onClockPulse?(base + ms(10 + 25 * Double(k) + (k % 2 == 0 ? -3 : 3))) }
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(e.bpm == 100, "Schätzung trotz Jitter, war \(e.bpm)")
    }

    /// R71-03: dauerhaft ungleichmäßige (5/45 ms) und gebündelte Folgen (zwei F8 mit gleicher Zeit alle 50 ms)
    /// liefern weiter Schätzungen aus dem Mittel.
    @Test(arguments: [0, 1]) func anUnevenStreamStillMeasures(bundled: Int) async throws {
        let e = SequencerEngine()
        e.setBPM(120)
        e._detachClockSource()
        e.setClockMode(.external)
        let ms = { (x: Double) in HostTime.nanosToMachTime(UInt64(x * 1_000_000)) }
        let base = mach_absolute_time() + ms(200)
        for k in 0..<49 {
            let pair = Double(k / 2) * 50, second = k % 2 == 1
            e.midi.onClockPulse?(base + ms(pair + (second ? (bundled == 1 ? 0 : 5) : 0)))
        }
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(e.bpm == 100, "Schätzung aus dem Mittel, war \(e.bpm)")
    }

    /// R71-01/02: der Wechsel des Clock-Eingangs trennt die vorherige Quelle und beginnt eine neue Messung; eine
    /// eingereihte Schätzung des alten Masters wird verworfen.
    @Test func changingTheClockInputStartsANewMeasurement() async throws {
        let e = SequencerEngine()
        e.setBPM(120)
        e._detachClockSource()
        e.setClockMode(.external)
        let ms = { (x: Double) in HostTime.nanosToMachTime(UInt64(x * 1_000_000)) }
        let base = mach_absolute_time() + ms(200)
        for k in 0..<25 { e.midi.onClockPulse?(base + ms(25 * Double(k))) }
        e.midi.connectInput(0)                                      // anderer Master
        #expect(e.midi._connectedInput == 0 && e.midi.selectedInput == 0)
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(e.bpm == 120, "Schätzung des alten Masters verworfen, war \(e.bpm)")
    }

    /// R72-01/03: nur der gewählte Clock-Eingang gibt Takt. Beim Start ist es der virtuelle Eingang; nach der Wahl eines
    /// Geräts oder „Keiner“ reicht er keinen F8 mehr weiter. Ein gescheiterter Anschluss hinterlässt keine
    /// vermeintliche Verbindung (Wunsch bleibt, wirksam 0).
    @Test func onlyTheChosenClockInputClocks() {
        let e = SequencerEngine()
        let v = e.midi.virtualInput
        #expect(v != 0 && e.midi.selectedInput == v && e.midi._connectedInput == v)
        var pulses = 0
        let original = e.midi.onClockPulse
        e.midi.onClockPulse = { _ in pulses += 1 }
        e.midi._receiveSystem(0xF8, time: mach_absolute_time(), virtual: true)
        #expect(pulses == 1, "virtueller Eingang gewählt: F8 kommt an")
        e.midi.connectInput(0x7FFF_0001)                            // Gerät ohne Endpunkt: Anschluss scheitert
        #expect(e.midi.selectedInput == 0x7FFF_0001 && e.midi._connectedInput == 0)
        e.midi._receiveSystem(0xF8, time: mach_absolute_time(), virtual: true)
        #expect(pulses == 1, "Gerät gewählt: virtueller F8 gesperrt")
        e.midi.connectInput(0)
        e.midi._receiveSystem(0xF8, time: mach_absolute_time(), virtual: true)
        #expect(pulses == 1, "Keiner: virtueller F8 gesperrt")
        e.midi.connectInput(v)
        e.midi._receiveSystem(0xF8, time: mach_absolute_time(), virtual: true)
        #expect(pulses == 2, "virtueller Eingang wieder gewählt")
        e.midi.onClockPulse = original
    }

    /// R72-02: unter EXT gilt nach einem Eingangswechsel bis zur ersten Messung das Projekttempo, nicht das gemessene
    /// Tempo des alten Masters; im Lauf erreicht es das EXT-Feld.
    @Test func changingTheClockInputDropsTheOldMastersTempo() async throws {
        let e = SequencerEngine()
        e.setBPM(120)
        e._detachClockSource()
        e.setClockMode(.external)
        #expect(e._receiveRT(.start))
        e.applyExternalBPMEstimate(100)
        #expect(e._rt1PublishedBundle()?.extBPM == 100)
        e.midi.connectInput(0)
        #expect(e.bpm == 120 && e._rt1PublishedBundle()?.extBPM == 120, "war \(e.bpm)")
        e.stop()
    }

    /// R70-04: eine gültige eingereihte Schätzung überlebt eine Neuvorbereitung (Positionieren) beim selben Master.
    @Test func aRePreparationKeepsAQueuedEstimate() async throws {
        let e = SequencerEngine()
        e.setBPM(120)
        e._detachClockSource()
        e.setClockMode(.external)
        let ms = { (x: Double) in HostTime.nanosToMachTime(UInt64(x * 1_000_000)) }
        let base = mach_absolute_time() + ms(200)
        for k in 0..<25 { e.midi.onClockPulse?(base + ms(25 * Double(k))) }
        e.armExternalStart()                                        // vor dem Main-Rückruf
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(e.bpm == 100, "Schätzung bleibt gültig, war \(e.bpm)")
    }

    /// R68-02: unter EXT ändert das Projekttempo das INT-Feld einer EXT-Publikation nicht (ein noch zugelassener
    /// INT-Tick behält das INT-Tempo seiner Aktivierung); der Wechsel zurück auf INT publiziert das Projekttempo.
    @Test func aProjectTempoChangeUnderExternalStaysOutOfTheInternalField() {
        let e = SequencerEngine()
        e.setBPM(120)
        e._detachClockSource()
        e.play()
        e.setClockMode(.external)
        e.setBPM(100)
        e.applyExternalBPMEstimate(130)
        let b = e._rt1PublishedBundle()
        #expect(b?.bpm == 120 && b?.extBPM == 130, "INT 120, EXT 130, war \(String(describing: b?.bpm)) / \(String(describing: b?.extBPM))")
        e.setClockMode(.internal)
        #expect(e._rt1PublishedBundle()?.bpm == 100)
        e.stop()
    }

    /// R64-02: Quellenwechsel EXT → INT in einem schon gehaltenen `mainBusy` lässt im Stillstand keine Erfassung stehen.
    @Test func aSourceChangeUnderHeldOwnershipLeavesNoCapture() {
        let e = SequencerEngine()
        e.sceneTemposEnabled = true
        var a = SongScene(pattern: 0, bars: 1); a.bpm = 60
        e.replaceSong(Song(scenes: [a, SongScene(pattern: 0, bars: 1)], enabled: true))
        e._detachClockSource()
        e.setClockMode(.external)
        #expect(e.sessionTempiCaptured)
        _ = e.withQuiescentTransport { e.setClockMode(.internal) }
        #expect(!e.isPlaying && !e.sessionTempiCaptured && e.sessionTempoMap == nil)
        #expect(e.sceneTempo(0) == 60, "Vorschau im Stillstand liest wieder das Modell")
        // Mit Neubereitstellung: nach dem Wechsel auf INT wird nichts mehr erfasst.
        e.setClockMode(.external)
        let armed = e._transportSession
        _ = e.withQuiescentTransport(rearmExternal: true) { e.setClockMode(.internal) }
        #expect(!e.isPlaying && !e.sessionTempiCaptured && e.sessionTempoMap == nil, "keine Karte im Stillstand")
        #expect(e._transportSession == armed, "keine neue Vorbereitung nach dem Wechsel auf INT")
    }
}

/// R62-01: ein Quellenbefehl während eines aufgeschobenen Stopps (Tick geparkt, Abschluss wartet) trennt die
/// Sitzungskarte nicht von ihren Lesern — weder derselbe INT-Befehl noch INT → EXT. Erst der Abschluss räumt sie ab.
/// Nicht auf Main isoliert: Main wird per `DispatchQueue.main.sync` bedient wie in `RT3bDeferredCleanupTests`.
struct SessionMapDuringDeferredStopTests {
    @Test(arguments: [false, true]) func aSourceCommandKeepsTheMapUntilCompletion(toExternal: Bool) {
        let e = DispatchQueue.main.sync { () -> SequencerEngine in
            let e = SequencerEngine()
            e.sceneTemposEnabled = true
            e.setBPM(120)
            var b = SongScene(pattern: 0, bars: 1); b.bpm = 60
            e.replaceSong(Song(scenes: [SongScene(pattern: 0, bars: 1), b], enabled: true))
            e._detachClockSource()
            e.play()
            return e
        }
        let (map, timeline) = DispatchQueue.main.sync { (e.sessionTempoMap, e.linearTimeline()?.map) }
        #expect(map != nil && timeline == map)
        let inside = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        e._rt3aPausePoint = { inside.signal(); resume.wait() }
        DispatchQueue.global().async { e._rt3aDriveOneExternalTick(at: mach_absolute_time() + 50_000_000); done.signal() }
        inside.wait()                                                   // Tick zugelassen und geparkt
        DispatchQueue.main.sync { e.stop() }                            // Sync-Spin läuft ab: Abschluss aufgeschoben
        let state = DispatchQueue.main.sync { () -> (Bool, TempoMap?, TempoMap?, Double) in
            e.setClockMode(toExternal ? .external : .internal)
            return (e._rt3bCleanupPending, e.sessionTempoMap, e.linearTimeline()?.map, e.sceneTempo(1))
        }
        #expect(state.0, "Abschluss steht noch aus")
        #expect(state.1 == map && state.2 == map, "Karte bleibt bis zur Quieszenz bei der Sitzung")
        #expect(state.3 == 60, "Abschnittstempo der Sitzung, auch unter neuer Quelle")
        resume.signal(); done.wait()
        let deadline = DispatchTime.now() + 5
        while DispatchQueue.main.sync(execute: { e._rt3bCleanupPending }), DispatchTime.now() < deadline { usleep(10_000) }
        let after = DispatchQueue.main.sync { (e._rt3bCleanupPending, e.linearTimeline()?.map, e.isPlaying) }
        #expect(!after.0, "Abschluss nach dem Tick")
        // Danach: die nächste Sitzung erfasst neu; ohne Start keine Karte der alten Sitzung mehr.
        #expect(toExternal || (after.1 == nil && !after.2), "nach dem Abschluss ohne alte Karte")
        DispatchQueue.main.sync { e.stop() }
    }
}
