import Foundation
import AVFoundation
import Testing
import Atomics
@testable import VintageSequencer

/// v1.20.37: Effekte ziehen, Gate Ein/Aus, Learn mit Akkorden, Loop-Aufnahme als Undo-Schritt.
@Suite(.serialized) struct LoopHeaderAndLearnTests {
    private func fx(_ name: String) -> PluginRef { PluginRef(description: AudioComponentDescription(), name: name) }

    @MainActor @Test func effectsMoveSwapAndCopy() async throws {
        let engine = SequencerEngine()
        var loadOK = false
        // Kein fremdes Plug-in laden: entweder scheitern oder ein eingebauter Apple-EQ.
        engine.rack._instantiateOverride = { _, done in done(loadOK ? AVAudioUnitEQ(numberOfBands: 1) : nil) }
        let a = try #require(engine.rack.addChannel(name: "A"))
        let b = try #require(engine.rack.addChannel(name: "B"))
        _ = engine.rack._addReadyEffect(fx("X"), parameters: [], to: a)
        _ = engine.rack._addReadyEffect(fx("Y"), parameters: [], to: a)
        func names(_ id: UUID) -> [String] { engine.rack.channel(id)?.effects.map(\.name) ?? [] }
        // Im selben Kanalzug: die Plug-ins selbst wandern, kein Laden.
        engine.rack.transferEffect(from: a, index: 0, to: a, index: 1, copy: false)
        #expect(names(a) == ["Y", "X"], "belegter Platz: tauschen")
        engine.rack.transferEffect(from: a, index: 0, to: a, index: 3, copy: false)
        #expect(names(a) == ["X", "Y"], "leerer Platz: ans Ende")
        // Laden scheitert (Codex R2-10): Original bleibt, Ziel bleibt leer.
        engine.rack.transferEffect(from: a, index: 0, to: b, index: 0, copy: false)
        #expect(names(a) == ["X", "Y"] && names(b).isEmpty, "gescheitert: nichts verloren")
        engine.rack.transferEffect(from: a, index: 1, to: b, index: 0, copy: true)
        #expect(names(b).isEmpty)
        // Laden gelingt: verschieben in den anderen Kanalzug, Original erst danach weg.
        loadOK = true
        engine.rack.transferEffect(from: a, index: 0, to: b, index: 0, copy: false)
        for _ in 0..<50 where names(a) != ["Y"] { try await Task.sleep(nanoseconds: 20_000_000) }
        #expect(names(b) == ["X"] && names(a) == ["Y"], "verschoben (Codex R3: Erfolg zwingend geprüft)")
        engine.rack.transferEffect(from: a, index: 0, to: b, index: 1, copy: true)
        for _ in 0..<50 where names(b).count < 2 { try await Task.sleep(nanoseconds: 20_000_000) }
        #expect(names(a) == ["Y"] && names(b) == ["X", "Y"], "⌥: kopieren")
        #expect(engine.rack._openEffectTransfers == 0)
    }

    /// Transfer mit zwei zurückgehaltenen Ladevorgängen (Codex R3-05): die schon fertige neue
    /// Instanz wird entfernt → Abbruch, beide Originale bleiben; Kanalabbau während des Ladens
    /// bricht ebenfalls ab und lässt keinen offenen Transfer zurück.
    @MainActor @Test func effectTransferAbortsWhenANewInstanceVanishes() throws {
        let engine = SequencerEngine()
        var held: [(AVAudioUnit?) -> Void] = []
        engine.rack._instantiateOverride = { _, done in held.append(done) }
        let a = try #require(engine.rack.addChannel(name: "A"))
        let b = try #require(engine.rack.addChannel(name: "B"))
        _ = engine.rack._addReadyEffect(fx("X"), parameters: [], to: a)
        _ = engine.rack._addReadyEffect(fx("Y"), parameters: [], to: b)
        func names(_ id: UUID) -> [String] { engine.rack.channel(id)?.effects.map(\.name) ?? [] }
        engine.rack.transferEffect(from: a, index: 0, to: b, index: 0, copy: false)     // tauschen
        #expect(held.count == 2)
        #expect(names(a) == ["Y", "X"] && names(b) == ["X", "Y"], "neu geladen neben den Originalen")
        held[0](AVAudioUnitEQ(numberOfBands: 1))                // neue X in B fertig
        engine.rack.removeEffect(at: 0, from: b)                // … und gleich wieder entfernt
        held[1](AVAudioUnitEQ(numberOfBands: 1))                // neue Y in A fertig
        #expect(names(a) == ["X"] && names(b) == ["Y"], "Originale bleiben, neue weg")
        #expect(engine.rack._openEffectTransfers == 0)

        held = []
        engine.rack.transferEffect(from: a, index: 0, to: b, index: 1, copy: false)     // verschieben
        #expect(held.count == 1 && names(b) == ["Y", "X"])
        engine.rack.removeChannel(b)                            // Ziel weg, bevor das Laden endet
        held[0](AVAudioUnitEQ(numberOfBands: 1))
        #expect(names(a) == ["X"], "Original bleibt")
        #expect(engine.rack._openEffectTransfers == 0)
    }

    @Test func gateTogglesAndRemembersPosition() throws {
        var g = GateSettings(); g.position = .preFader
        g.toggle(); #expect(!g.isOn && g.resume == .preFader)
        g.toggle(); #expect(g.position == .preFader)
        var fresh = GateSettings(); fresh.toggle()
        #expect(fresh.position == .input, "erstes Einschalten: Eingang")
        g.toggle()
        let back = try JSONDecoder().decode(GateSettings.self, from: JSONEncoder().encode(g))
        #expect(back.resume == .preFader && back.position == .off)
    }

    @MainActor @Test func learnStoresChordAndAdvances() throws {
        let engine = SequencerEngine()
        let td = engine.currentPattern.tracks[0]
        engine.learnMode = true
        engine.learnTarget = (0, 2)
        engine.handleLearnKey(64, velocity: 90, on: true)
        engine.handleLearnKey(60, velocity: 110, on: true)
        engine.handleLearnKey(64, velocity: 0, on: false)
        #expect(td.lane.steps[2].notes != [60, 64], "noch gehalten: nichts geschrieben")
        engine.handleLearnKey(60, velocity: 0, on: false)
        #expect(td.lane.steps[2].notes == [60, 64] && td.lane.steps[2].isActive && td.lane.steps[2].velocity == 110)
        #expect(engine.learnTarget?.step == 3)
        engine.handleLearnKey(67, velocity: 80, on: true)
        engine.handleLearnKey(67, velocity: 0, on: false)
        #expect(td.lane.steps[3].notes == [67])
    }

    /// Spontane Schlaglänge fällt mit dem Material weg, eine Vorgabe aus dem Menü bleibt (v1.20.479).
    @MainActor @Test func spontaneousMeterLeavesWithMaterialPresetStays() throws {
        let engine = SequencerEngine()
        engine.undoManager = nil
        let id = try #require(engine.rack.addAudioLoopChannel(name: "L"))
        let st = try #require(AudioLoopStorage(bars: 1, sampleRate: 1000, bpm: 120))
        st.publishMeter(LoopMeter(beats: 5, unit: 4), count: 2500, audible: 0)
        #expect(engine.rack.exchangeLoop(id, expected: nil, with: st, keepUndo: false))
        #expect(engine.rack.channel(id)?.audioLoop?.meter?.beats == 5)
        #expect(engine.rack.exchangeLoop(id, expected: st, with: nil, keepUndo: false))
        #expect(engine.rack.channel(id)?.audioLoop?.meter == nil, "leere Spur: freie Aufnahme wieder möglich")

        var s = try #require(engine.rack.channel(id)?.audioLoop)
        s.meter = LoopMeter(beats: 5, unit: 4, preset: true)
        engine.rack.setAudioLoopSettings(s, for: id)
        #expect(engine.rack.exchangeLoop(id, expected: nil, with: st, keepUndo: false))
        #expect(engine.rack.channel(id)?.audioLoop?.meter?.preset == true)
        #expect(engine.rack.clearLoop(id) != nil)
        #expect(engine.rack.channel(id)?.audioLoop?.meter == LoopMeter(beats: 5, unit: 4, preset: true))
    }

    /// Aufnahmerevisionen (v1.20.38, Codex R2-01): drei Aufnahmen, dreimal ⌘Z bis leer, dreimal
    /// Redo bis zur letzten — jeder Stand unverändert (Aufnahmen schreiben in Kopien).
    @MainActor @Test func loopTakesFormAFullUndoHistory() throws {
        let engine = SequencerEngine()
        let um = DocumentUndoManager(); um.groupsByEvent = false; engine.undoManager = um
        let id = try #require(engine.rack.addAudioLoopChannel(name: "L"))
        let s1 = try #require(AudioLoopStorage(bars: 1, sampleRate: 1000, bpm: 120))
        s1.left[10] = 1
        let s2 = try #require(s1.copy()); s2.left[20] = 2
        let s3 = try #require(s2.copy()); s3.left[30] = 3
        var prev: AudioLoopStorage? = nil
        for st in [s1, s2, s3] {
            #expect(engine.rack.exchangeLoop(id, expected: prev, with: st, keepUndo: false))
            um.beginUndoGrouping(); engine.registerLoopTake(id, before: prev, after: st); um.endUndoGrouping()
            prev = st
        }
        #expect(um.undoActionName == engine.strings.undoLoopTake)
        um.undo(); #expect(engine.rack.loopMaterial(id) === s2)
        um.undo(); #expect(engine.rack.loopMaterial(id) === s1)
        um.undo(); #expect(engine.rack.loopMaterial(id) == nil, "erste Aufnahme zurück: leer, Spur bleibt")
        #expect(engine.rack.channel(id) != nil)
        um.redo(); um.redo(); um.redo()
        #expect(engine.rack.loopMaterial(id) === s3)
        #expect(s1.left[20] == 0 && s2.left[30] == 0 && s3.left[10] == 1, "Stände unverändert")
    }

    /// Learn an Pattern und Spur gebunden (Codex R2-04): Patternwechsel bei gehaltener Taste
    /// schreibt nicht ins neue Pattern.
    @MainActor @Test func learnDropsChordAfterPatternSwitch() throws {
        let engine = SequencerEngine()
        engine.learnMode = true
        engine.setLearnTarget(track: 0, step: 1)
        engine.handleLearnKey(60, velocity: 100, on: true)
        engine.switchPattern(1)
        let other = engine.currentPattern
        engine.handleLearnKey(60, velocity: 0, on: false)
        #expect(other.tracks[0].lane.steps[1].isActive == false, "nicht ins neue Pattern")
        #expect(engine.learnTarget == nil)
    }

    /// Zwei Geräte halten denselben Ton: erst das zweite Loslassen schließt den Akkord (R2-08);
    /// Panik verwirft ihn.
    @MainActor @Test func learnCountsKeysPerSourceAndPanicDiscards() throws {
        let engine = SequencerEngine()
        let td = engine.currentPattern.tracks[0]
        engine.learnMode = true
        engine.setLearnTarget(track: 0, step: 0)
        engine.handleLearnKey(60, velocity: 90, on: true, source: 1)
        engine.handleLearnKey(60, velocity: 90, on: true, source: 2)
        engine.handleLearnKey(64, velocity: 90, on: true, source: 2)
        engine.handleLearnKey(60, velocity: 0, on: false, source: 1)
        engine.handleLearnKey(64, velocity: 0, on: false, source: 2)
        #expect(!td.lane.steps[0].isActive, "Gerät 2 hält C noch")
        engine.handleLearnKey(60, velocity: 0, on: false, source: 2)
        #expect(td.lane.steps[0].isActive && td.lane.steps[0].notes == [60, 64])
        let gen = Int(Int32(truncatingIfNeeded: engine.midi.learnGeneration.load(ordering: .relaxed)))
        engine.handleLearnKey(67, velocity: 90, on: true)
        // Panik einer älteren Sitzung verwirft den laufenden Akkord nicht (R3-09).
        engine.handleLearnEvent(LearnKeyEvent(kind: .panic, source: 1, channel: 0, note: 120, velocity: 0, generation: gen - 1))
        #expect(engine.learnHeld.count == 1)
        engine.handleLearnEvent(LearnKeyEvent(kind: .panic, source: 1, channel: 0, note: 120, velocity: 0, generation: gen))
        engine.handleLearnKey(67, velocity: 0, on: false)
        #expect(!td.lane.steps[1].isActive, "nach Panik nichts geschrieben")
    }

    /// Überlauf der Übergabe beendet die Sitzung (R3-04): Ereignisse von davor werden nicht mehr
    /// verarbeitet, auch wenn sie noch im Ring standen; Ziel bleibt.
    @MainActor @Test func learnOverflowEndsTheSession() throws {
        let engine = SequencerEngine()
        let td = engine.currentPattern.tracks[0]
        engine.learnMode = true
        engine.setLearnTarget(track: 0, step: 0)
        let gen = Int(Int32(truncatingIfNeeded: engine.midi.learnGeneration.load(ordering: .relaxed)))
        let ring = LearnKeyRing()
        for n in 0..<LearnKeyRing.capacity + 1 {          // voll, das letzte (ein Off) fällt weg
            ring.push(LearnKeyEvent(kind: n < 3 ? .on : .off, source: 1, channel: 0, note: 60 + n % 3,
                                    velocity: 100, generation: gen))
        }
        ring.drain { engine.handleLearnEvent($0) }
        #expect(engine.learnHeld.isEmpty && !td.lane.steps[0].isActive)
        #expect(engine.learnTarget?.step == 0, "Ziel bleibt")
        // Nachzügler der alten Sitzung: ignoriert.
        engine.handleLearnEvent(LearnKeyEvent(kind: .on, source: 1, channel: 0, note: 60, velocity: 100, generation: gen))
        #expect(engine.learnHeld.isEmpty)
        // Neue Sitzung lernt wieder.
        engine.handleLearnKey(62, velocity: 80, on: true)
        engine.handleLearnKey(62, velocity: 0, on: false)
        #expect(td.lane.steps[0].isActive && td.lane.steps[0].notes == [62])
    }

    /// Gerät weg (R3-09): eingereihte Ons des Geräts halten danach nicht mehr.
    @MainActor @Test func learnSourceLossEndsTheSession() throws {
        let engine = SequencerEngine()
        engine.learnMode = true
        engine.setLearnTarget(track: 0, step: 0)
        let gen = Int(Int32(truncatingIfNeeded: engine.midi.learnGeneration.load(ordering: .relaxed)))
        engine.midi.onKeySourcesChanged?()
        engine.handleLearnEvent(LearnKeyEvent(kind: .on, source: 9, channel: 0, note: 60, velocity: 100, generation: gen))
        #expect(engine.learnHeld.isEmpty)
    }

    @Test func learnRingDeliversInOrderAndReportsOverflow() {
        let ring = LearnKeyRing()
        for n in 0..<LearnKeyRing.capacity + 3 {
            ring.push(LearnKeyEvent(kind: .on, source: 7, channel: 1, note: n % 128, velocity: 100, generation: 5))
        }
        var got: [LearnKeyEvent] = []
        ring.drain { got.append($0) }
        #expect(got.map(\.kind) == [.abort], "Überlauf: alles verworfen, genau ein Abbruch")
        got = []
        ring.push(LearnKeyEvent(kind: .on, source: 7, channel: 1, note: 5, velocity: 100, generation: 6))
        ring.drain { got.append($0) }
        #expect(got.count == 1 && got[0].note == 5 && got[0].source == 7 && got[0].generation == 6 && got[0].channel == 1)
    }

    /// Mehrere Produzenten gleichzeitig (R3-10): nichts geht verloren, nichts doppelt.
    @Test func learnRingIsSafeForConcurrentProducers() async {
        let ring = LearnKeyRing()
        var seen = Set<Int>()
        await withTaskGroup(of: Void.self) { g in
            for p in 0..<4 {
                g.addTask {
                    for i in 0..<40 {
                        ring.push(LearnKeyEvent(kind: .on, source: UInt32(p), channel: 0, note: i, velocity: 1, generation: 0))
                    }
                }
            }
        }
        ring.drain { seen.insert(Int($0.source) * 1000 + $0.note) }
        #expect(seen.count == 160)
    }
}
