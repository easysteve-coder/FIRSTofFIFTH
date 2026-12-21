import Foundation
import Testing
@testable import VintageSequencer

/// Plan B3, Schritt 1 (v1.20.385): MIDI-CC als Automationsziel — ganze Werte, Endpunkte, eigener Speicherschlüssel,
/// diskretes Überschreiben (Codex 105 B3b-4, Entscheide Stephan 16.12.2026).
@Suite struct CCAutomationModelTests {
    private func lane(_ pts: [(Double, Double, AutomationPoint.Curve)], cc: UInt8 = 74) -> AutomationLane {
        AutomationLane(target: .midiCC(cc), points: pts.map { .init(pulse: $0.0, value: $0.1, curve: $0.2) })
    }
    private func pass(_ from: Int, _ to: Int, _ v: [(Int, UInt8)]) -> AutomationLane.CCPass {
        .init(from: from, to: to, values: v.map { (pulse: $0.0, value: $0.1) })
    }
    private func merged(_ l: inout AutomationLane, _ p: [AutomationLane.CCPass]) -> Bool { l.mergeCC(p) }
    private func shape(_ l: AutomationLane) -> [String] {
        l.points.map { "\(Int($0.pulse)):\($0.curve == .end ? "end" : String(Int($0.value)))" }
    }

    @Test func allowedNumbers() {
        #expect(AutomationTarget.allowedCCs.count == 5 + 25 + 31)
        for n in [0, 6, 32, 63, 64, 96, 120, 127] { #expect(!AutomationTarget.isAllowedCC(n)) }
        for n in [1, 5, 7, 31, 65, 95] { #expect(AutomationTarget.isAllowedCC(n)) }
        #expect(AutomationTarget.midiCC(7).key == "cc-7")
        #expect(AutomationTarget.midiCC(7).same(as: .midiCC(7)) && !AutomationTarget.midiCC(7).same(as: .midiCC(8)))
        #expect(!AutomationTarget.midiCC(7).isMixer)
    }

    @Test func pointsAreWholeAndHold() {
        let l = lane([(10.4, 63.6, .linear), (20.6, 200, .hold), (30, 5, .end)])
        #expect(shape(l) == ["10:64", "21:127", "30:end"])
        #expect(l.points.allSatisfy { $0.curve != .linear })
    }

    @Test func noValueBeforeFirstAndAfterEnd() {
        let l = lane([(10, 40, .hold), (20, 0, .end), (30, 90, .hold)])
        #expect(l.value(at: 9) == nil)
        #expect(l.value(at: 10) == 40 && l.value(at: 19) == 40)
        #expect(l.value(at: 20) == nil && l.value(at: 29) == nil)
        #expect(l.value(at: 30) == 90 && l.value(at: 10_000) == 90)
    }

    @Test func mergeIntoEmptyEndsAfterThePass() throws {
        var l = AutomationLane(target: .midiCC(1))
        #expect(merged(&l, [pass(48, 96, [(48, 10), (49, 10), (60, 40), (72, 40)])]))
        #expect(shape(l) == ["48:10", "60:40", "96:end"])
        #expect(l.value(at: 47) == nil && l.value(at: 95) == 40 && l.value(at: 96) == nil)
    }

    @Test func collinearStairsSurvive() {
        var l = AutomationLane(target: .midiCC(1))
        #expect(merged(&l, [pass(0, 192, [(0, 0), (64, 40), (128, 80)])]))
        #expect(shape(l) == ["0:0", "64:40", "128:80", "192:end"])
    }

    @Test func mergeRestoresOldValueAtTheRightEdge() {
        var l = lane([(0, 20, .hold), (100, 70, .hold)])
        #expect(merged(&l, [pass(10, 50, [(10, 90)])]))
        #expect(shape(l) == ["0:20", "10:90", "50:20", "100:70"])
        // Alter Punkt genau bei b bleibt unverändert.
        var k = lane([(0, 20, .hold), (50, 33, .hold)])
        #expect(merged(&k, [pass(10, 50, [(10, 90)])]))
        #expect(shape(k) == ["0:20", "10:90", "50:33"])
    }

    @Test func passBeforeTheOldStartEndsRatherThanInventing() {
        var l = lane([(100, 70, .hold)])
        #expect(merged(&l, [pass(10, 50, [(10, 90)])]))
        #expect(shape(l) == ["10:90", "50:end", "100:70"])
        #expect(l.value(at: 60) == nil)
    }

    @Test func laterCyclePassReplacesOnlyItsPulses() {
        var l = AutomationLane(target: .midiCC(1))
        // Durchgang 1 schreibt 0 ..< 96, Durchgang 2 (kürzer, später gestoppt) 0 ..< 40.
        #expect(merged(&l, [pass(0, 96, [(0, 10), (48, 20)]), pass(0, 40, [(0, 99)])]))
        #expect(shape(l) == ["0:99", "40:10", "48:20", "96:end"])
    }

    @Test func invalidPassesChangeNothing() {
        var l = lane([(0, 20, .hold)])
        let before = l
        #expect(!merged(&l, [pass(10, 10, [(10, 1)])]))
        #expect(!merged(&l, [pass(10, 20, [(11, 1)])]))           // erster Wert nicht bei from
        #expect(!merged(&l, [pass(10, 20, [(10, 1), (20, 2)])]))  // Wert außerhalb [from, to)
        #expect(!merged(&l, [pass(10, 20, [(10, 1), (10, 2)])]))  // nicht streng steigend
        #expect(l == before)
        var vol = AutomationLane(target: .volume, points: [.init(pulse: 0, value: 1)])
        #expect(!merged(&vol, [pass(0, 10, [(0, 1)])]))
    }

    @Test func pointLimitRejectsWholeMerge() {
        var l = AutomationLane(target: .midiCC(1))
        let vals = (0..<AutomationLane.maxPoints).map { (pulse: $0, value: UInt8($0 % 2)) }
        #expect(!merged(&l, [.init(from: 0, to: AutomationLane.maxPoints, values: vals)]))   // plus Endpunkt = 10 001
        #expect(l.points.isEmpty)
        #expect(merged(&l, [.init(from: 0, to: AutomationLane.maxPoints - 1,
                                  values: Array(vals.prefix(AutomationLane.maxPoints - 1)))]))
        #expect(l.points.count == AutomationLane.maxPoints)
    }

    @Test func storedUnderOwnKeyOldReadersSkipIt() throws {
        var ch = InstrumentChannelData(name: "Synth")
        ch.automation = [AutomationLane(target: .volume, points: [.init(pulse: 0, value: 1)]),
                         lane([(0, 10, .hold), (24, 0, .end)], cc: 11)]
        let data = try JSONEncoder().encode(ch)
        let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let plain = try #require(obj["automation"] as? [[String: Any]])
        #expect(plain.count == 1 && (plain[0]["target"] as? [String: Any])?["kind"] as? String == "volume")
        #expect((obj["ccAutomation"] as? [[String: Any]])?.count == 1)
        let back = try JSONDecoder().decode(InstrumentChannelData.self, from: data)
        #expect(back.automation == ch.automation)
        // Ein Leser ohne den Schlüssel (älterer Stand) sieht dieselbe Datei ohne die CC-Kurve.
        var stripped = obj; stripped.removeValue(forKey: "ccAutomation")
        let old = try JSONDecoder().decode(InstrumentChannelData.self,
                                           from: try JSONSerialization.data(withJSONObject: stripped))
        #expect(old.automation.map(\.target) == [.volume])
        // Ohne CC: kein neuer Schlüssel.
        ch.automation.removeLast()
        let none = try #require(try JSONSerialization.jsonObject(with: try JSONEncoder().encode(ch)) as? [String: Any])
        #expect(none["ccAutomation"] == nil)
    }

    private func decodeCC(_ lanes: String, automation: String? = nil) throws -> InstrumentChannelData {
        var obj = try #require(try JSONSerialization.jsonObject(
            with: try JSONEncoder().encode(InstrumentChannelData(name: "S"))) as? [String: Any])
        obj["ccAutomation"] = try JSONSerialization.jsonObject(with: Data(lanes.utf8))
        if let automation { obj["automation"] = try JSONSerialization.jsonObject(with: Data(automation.utf8)) }
        return try JSONDecoder().decode(InstrumentChannelData.self, from: try JSONSerialization.data(withJSONObject: obj))
    }

    @Test func strictDecodeOfCCLanes() throws {
        let ok = try decodeCC(#"[{"target":{"kind":"cc","number":74},"points":[{"p":0,"v":10,"c":"hold"},{"p":5,"v":0,"c":"end"}]}]"#)
        #expect(ok.automation.count == 1 && ok.automation[0].points.count == 2)
        let bad = [
            #"[{"target":{"kind":"cc","number":64},"points":[]}]"#,                          // Pedal
            #"[{"target":{"kind":"cc","number":74},"points":[{"p":0.5,"v":10,"c":"hold"}]}]"#, // Bruchlage
            #"[{"target":{"kind":"cc","number":74},"points":[{"p":0,"v":10.5,"c":"hold"}]}]"#, // Bruchwert
            #"[{"target":{"kind":"cc","number":74},"points":[{"p":0,"v":10}]}]"#,              // linear
            #"[{"target":{"kind":"cc","number":74},"points":[{"p":0,"v":200,"c":"hold"}]}]"#,  // Bereich
            #"[{"target":{"kind":"cc","number":74},"points":[{"p":5,"v":1,"c":"hold"},{"p":5,"v":2,"c":"hold"}]}]"#,
            #"[{"target":{"kind":"cc","number":74},"points":[]},{"target":{"kind":"cc","number":74},"points":[]}]"#,
            #"[{"target":{"kind":"volume"},"points":[]}]"#,                                  // falscher Schlüssel
        ]
        for b in bad { #expect(throws: (any Error).self) { try decodeCC(b) } }
        // CC unter `automation` (bräche ältere Leser) und Ende auf einem Mixerziel werden abgelehnt.
        #expect(throws: (any Error).self) {
            try decodeCC("[]", automation: #"[{"target":{"kind":"cc","number":74},"points":[]}]"#)
        }
        #expect(throws: (any Error).self) {
            try decodeCC("[]", automation: #"[{"target":{"kind":"volume"},"points":[{"p":0,"v":1,"c":"end"}]}]"#)
        }
        // 33. Kurve über die CC-Liste: abgelehnt statt still gekürzt.
        let many = (0..<33).map { i in #"{"target":{"kind":"cc","number":\#(AutomationTarget.allowedCCs[i])},"points":[]}"# }
        #expect(throws: (any Error).self) { try decodeCC("[" + many.joined(separator: ",") + "]") }
        let fine = (0..<32).map { i in #"{"target":{"kind":"cc","number":\#(AutomationTarget.allowedCCs[i])},"points":[]}"# }
        #expect(try decodeCC("[" + fine.joined(separator: ",") + "]").automation.count == 32)
    }

    @Test func edgesAtTheEndOfTheSong() {
        let top = Int(AutomationLane.maxPulse)
        var l = AutomationLane(target: .midiCC(1))
        #expect(merged(&l, [pass(top - 10, top + 1, [(top - 10, 5)])]))
        #expect(shape(l) == ["\(top - 10):5"], "bis ans Ende: kein Punkt außerhalb des Modells")
        var k = AutomationLane(target: .midiCC(1))
        #expect(merged(&k, [pass(top - 10, top, [(top - 10, 5)])]))
        #expect(shape(k) == ["\(top - 10):5", "\(top):end"])
        var bad = AutomationLane(target: .midiCC(64))
        #expect(!merged(&bad, [pass(0, 10, [(0, 5)])]), "unzulässige Nummer")
    }

    @Test func overlappingPassesReturnIntoAGap() {
        var l = lane([(0, 10, .hold), (20, 0, .end)])
        // Zweiter Durchgang überdeckt das Ende und endet in der Lücke: dort wieder Ende.
        #expect(merged(&l, [pass(10, 30, [(10, 50)]), pass(25, 40, [(25, 60)])]))
        #expect(shape(l) == ["0:10", "10:50", "25:60", "40:end"])
    }

    @Test func endWithAValueAndInvalidNumberAreNotWritten() throws {
        #expect(throws: (any Error).self) {
            try decodeCC(#"[{"target":{"kind":"cc","number":74},"points":[{"p":0,"v":90,"c":"end"}]}]"#)
        }
        var ch = InstrumentChannelData(name: "S")
        ch.automation = [AutomationLane(target: .midiCC(64))]
        #expect(throws: (any Error).self) { try JSONEncoder().encode(ch) }
    }
}
