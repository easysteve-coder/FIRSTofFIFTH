import Testing
import Foundation
@testable import VintageSequencer

// v1.20.237 — Automation, Grundbaustein: Auswertung, Ordnung, Grenzen, Dateiform.

@Suite struct AutomationModelTests {

    /// Zwei Punkte auf einer Lage: Sprung statt Ersetzen (Stephan, 14.12.2026). Am Anfang und bei gleichem Wert ersetzen.
    @Test func samePulseMakesAJump() {
        let base = [AutomationPoint(pulse: 0, value: 0.2), AutomationPoint(pulse: 96, value: 0.8)]
        var l = AutomationLane(target: .pan)
        l.replaceAll(AutomationLane.placing(.init(pulse: 96, value: -0.5), among: base, target: .pan))
        #expect(l.points.count == 3)
        #expect(l.value(at: 96 - 0.5) ?? 0 > 0.7, "Rampe kommt oben an")
        #expect(abs((l.value(at: 96) ?? 0) + 0.5) < 1e-9, "ab der Lage der neue Wert")
        #expect(abs((l.value(at: 200) ?? 0) + 0.5) < 1e-9)
        l.replaceAll(AutomationLane.placing(.init(pulse: 0, value: 0.9), among: base, target: .pan))
        #expect(l.points.count == 2, "Lage 0 ersetzt")
        l.replaceAll(AutomationLane.placing(.init(pulse: 96, value: 0.8), among: base, target: .pan))
        #expect(l.points.count == 2, "gleicher Wert ersetzt")
    }

    @Test func evaluatesLinearAndHold() {
        let lane = AutomationLane(target: .pan, points: [
            .init(pulse: 96, value: 1), .init(pulse: 0, value: -1), .init(pulse: 192, value: 0, curve: .hold),
            .init(pulse: 288, value: 0.5)])
        #expect(lane.points.map(\.pulse) == [0, 96, 192, 288])
        #expect(lane.value(at: -10) == -1)                  // vor dem ersten Punkt
        #expect(lane.value(at: 48) == 0)                    // linear zwischen −1 und 1
        #expect(lane.value(at: 144) == 0.5)
        #expect(lane.value(at: 250) == 0)                   // gehalten bis zum nächsten Punkt
        #expect(lane.value(at: 288) == 0.5)
        #expect(lane.value(at: 10_000) == 0.5)              // nach dem letzten Punkt
        #expect(AutomationLane(target: .pan).value(at: 0) == nil)
    }

    @Test func clampsSortsAndReplacesSamePulse() {
        var lane = AutomationLane(target: .send(bus: UUID()), points: [
            .init(pulse: 10, value: 3), .init(pulse: -5, value: 0.2), .init(pulse: .nan, value: 1), .init(pulse: 10, value: 0.4)])
        #expect(lane.points.map(\.pulse) == [0, 10])
        #expect(lane.points.map(\.value) == [0.2, 0.4])     // gleiche Lage: der später übergebene
        #expect(lane.set(.init(pulse: 10, value: 0.9)) == .ok)
        #expect(lane.points.map(\.value) == [0.2, 0.9])
        #expect(lane.set(.init(pulse: .infinity, value: 0.1)) == .notFinite)
        // Nach dem Klemmen dieselbe Lage: der zuletzt übergebene gewinnt.
        let clamped = AutomationLane(target: .pan, points: [.init(pulse: -3, value: 0.1), .init(pulse: -9, value: 0.7)])
        #expect(clamped.points.map(\.value) == [0.7])
        lane.remove(atPulse: 0)
        #expect(lane.points.count == 1)
        let vol = AutomationLane(target: .volume, points: [.init(pulse: 0, value: 9)])
        #expect(abs(vol.points[0].value - Double(InstrumentRack.maxGain)) < 1e-6)
    }

    @Test func roundTripsThroughJSON() throws {
        let ref = ParameterRef(address: 42, name: "Cutoff", component: "aumu:abcd:efgh")
        let lanes = [AutomationLane(target: .volume, points: [.init(pulse: 0, value: 0.5), .init(pulse: 96, value: 1, curve: .hold)]),
                     AutomationLane(target: .parameter(ref), points: [.init(pulse: 12, value: 0.25)], enabled: false)]
        let data = try JSONEncoder().encode(lanes)
        let back = try JSONDecoder().decode([AutomationLane].self, from: data)
        #expect(back == lanes)
        #expect(back[1].target.same(as: .parameter(ParameterRef(address: 42, name: "anders", component: "aumu:abcd:efgh"))))
        #expect(!back[1].target.same(as: .parameter(ParameterRef(address: 43, name: "Cutoff", component: "aumu:abcd:efgh"))))
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(AutomationTarget.self, from: Data(#"{"kind":"tempo"}"#.utf8)) }
        // Fehlerhaftes bekanntes Feld: abgelehnt statt still „aktiv“.
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(AutomationLane.self, from: Data(#"{"target":{"kind":"pan"},"points":[],"enabled":"ja"}"#.utf8))
        }
    }
}

// v1.20.241 — Modi und geschriebene Abschnitte.
@Suite struct AutomationWriteModelTests {
    @Test func modeTravelsOnlyWhenNotRead() throws {
        var lane = AutomationLane(target: .volume, points: [.init(pulse: 0, value: 1)])
        #expect(!String(decoding: try JSONEncoder().encode(lane), as: UTF8.self).contains("mode"))
        lane.mode = .latch
        let back = try JSONDecoder().decode(AutomationLane.self, from: try JSONEncoder().encode(lane))
        #expect(back.mode == .latch)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(AutomationLane.self, from: Data(#"{"target":{"kind":"volume"},"points":[],"mode":"trim"}"#.utf8))
        }
    }

    @Test func overwriteReplacesTheRangeAndReturnsToTheCurve() {
        var lane = AutomationLane(target: .volume, points: [.init(pulse: 0, value: 1), .init(pulse: 96, value: 1),
                                                           .init(pulse: 192, value: 0.5)])
        let ok1 = lane.overwrite(from: 24, to: 72, samples: [(24, 0.2), (30, 0.2), (48, 0.4), (72, 0.4)]); #expect(ok1)
        #expect(lane.value(at: 10) == 1, "davor unverändert")
        #expect(abs((lane.value(at: 24) ?? 0) - 0.2) < 1e-9)
        #expect(abs((lane.value(at: 60) ?? 0) - 0.4) < 1e-9)
        #expect(abs((lane.value(at: 96) ?? 0) - 1) < 1e-9, "danach wieder die alte Kurve")
        #expect(abs((lane.value(at: 144) ?? 0) - 0.75) < 1e-9, "alte Rampe unverändert")
    }

    /// R19-04: Ränder behalten Wert und Kurvenart der alten Kurve; Stufen im Geschriebenen bleiben an ihrer Stelle.
    @Test func overwriteKeepsHoldStepsAndPlateaus() {
        var lane = AutomationLane(target: .volume, points: [.init(pulse: 0, value: 0.2, curve: .hold),
                                                           .init(pulse: 100, value: 0.8)])
        let ok2 = lane.overwrite(from: 20, to: 30, samples: [(20, 0.5), (30, 0.5)]); #expect(ok2)
        #expect(abs((lane.value(at: 19) ?? 0) - 0.2) < 1e-9)
        #expect(abs((lane.value(at: 65) ?? 0) - 0.2) < 1e-9, "Haltestufe bis 100 bleibt")
        #expect(abs((lane.value(at: 100) ?? 0) - 0.8) < 1e-9)
        var w = AutomationLane(target: .volume, points: [.init(pulse: 0, value: 1)])
        let ok3 = w.overwrite(from: 0, to: 41, samples: [(0, 0), (20, 0), (40, 0), (41, 1)]); #expect(ok3)
        #expect(abs(w.value(at: 30) ?? 1) < 1e-9, "leises Plateau bleibt leise")
        #expect(w.points.contains { $0.pulse == 40 })
    }

    /// R19-10: Übernahme über der Punktgrenze wird abgelehnt, nichts geändert.
    @Test func overwriteRejectsWhenFull() {
        var lane = AutomationLane(target: .volume, points: (0..<AutomationLane.maxPoints).map { .init(pulse: Double($0), value: 0.5) })
        let before = lane
        let ok4 = lane.overwrite(from: 5000.2, to: 5000.6, samples: [(5000.2, 0.1), (5000.4, 0.9), (5000.6, 0.1)]); #expect(!ok4)
        #expect(lane == before)
    }

    /// R20-06: alte Punkte knapp vor dem Abschnitt bleiben; ein langer Stillstand vor einer schleichenden Änderung
    /// bleibt still.
    @Test func overwriteKeepsNearbyPointsAndSlowChanges() {
        var lane = AutomationLane(target: .pan, points: [.init(pulse: 0, value: 0, curve: .hold),
                                                        .init(pulse: 19.995, value: 0.6, curve: .hold)])
        let ok = lane.overwrite(from: 20, to: 30, samples: [(20, -0.5), (30, -0.5)])
        #expect(ok)
        #expect(lane.points.contains { $0.pulse == 19.995 && $0.value == 0.6 }, "Haltesprung vor dem Abschnitt bleibt")
        var samples: [(pulse: Double, value: Double)] = (0..<100).map { (Double($0), 0) }
        samples += (1...100).map { (Double(99 + $0), Double($0) * 0.001) }
        let thin = AutomationLane.simplify(samples, tolerance: 0.002)
        var w = AutomationLane(target: .pan, points: [.init(pulse: 0, value: 0)])
        _ = w.overwrite(from: 0, to: 199, samples: samples)
        #expect(abs(w.value(at: 80) ?? 1) < 0.002, "Stillstand bleibt still: \(w.value(at: 80) ?? 1)")
        #expect(thin.count < samples.count / 4)
    }
}
