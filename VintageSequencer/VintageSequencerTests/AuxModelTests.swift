import Testing
import Foundation
@testable import VintageSequencer

// v1.19.0 — Multi-Out, Schritt 2: Kanalart Aux im Presetformat, Prüfungen beim Laden, keine Spur
// spielt auf einen Aux (Entwurf `.agent_handoff/design_multiout_v1.19.md`, §2).

@MainActor @Suite(.serialized) struct AuxModelTests {

    private func decode(_ json: String) throws -> InstrumentChannelData {
        try JSONDecoder().decode(InstrumentChannelData.self, from: Data(json.utf8))
    }
    private let parent = UUID()

    @Test func auxSourceRoundTrips() throws {
        var c = InstrumentChannelData(name: "Out 1", source: .aux(AuxInput(channel: parent, bus: 1)))
        c.effects = []
        let data = try JSONEncoder().encode(c)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"aux\""))
        let back = try JSONDecoder().decode(InstrumentChannelData.self, from: data)
        #expect(back.source == .aux(AuxInput(channel: parent, bus: 1)))
        #expect(back.auxInput?.bus == 1)
        #expect(back.instrument == nil && back.audioLoop == nil)
    }

    @Test func auxNeedsChannelAndBusAtLeastOne() {
        let id = UUID().uuidString
        let base = #"{"id":"\#(id)","name":"A","source":{"aux":%@}}"#
        for body in [#"{"channel":"\#(parent.uuidString)","bus":0}"#,
                     #"{"channel":"\#(parent.uuidString)","bus":-2}"#,
                     #"{"channel":"\#(parent.uuidString)"}"#,
                     #"{"bus":2}"#, #"{}"#] {
            #expect(throws: (any Error).self) { try decode(String(format: base, body)) }
        }
    }

    /// Aux folgt der Rate des Instruments: `renderRate` wird weder gelesen noch geschrieben.
    @Test func auxCarriesNoRenderRate() throws {
        let id = UUID().uuidString
        let c = try decode(#"{"id":"\#(id)","name":"A","renderRate":44100,"source":{"aux":{"channel":"\#(parent.uuidString)","bus":2}}}"#)
        #expect(c.renderRate == nil)
        var d = c; d.renderRate = 44_100
        let text = String(decoding: try JSONEncoder().encode(d), as: UTF8.self)
        #expect(!text.contains("renderRate"))
        d.clampToValidRanges()
        #expect(d.renderRate == nil)
    }

    /// Ein Aux ist kein Spurziel: die Ausgangswahl ändert nichts, Laden lehnt solche Spuren ab
    /// (unten). `route` liefert −1, das ist der externe MIDI-Weg — die Sicherheit kommt aus den
    /// geschlossenen Schreibwegen, nicht aus der Route.
    @Test func tracksNeverPlayOnAnAux() {
        let engine = SequencerEngine()
        let inst = InstrumentChannelData(name: "Inst")
        let aux = InstrumentChannelData(name: "Out 1", source: .aux(AuxInput(channel: inst.id, bus: 1)))
        engine.rack.replaceAll([inst, aux])
        #expect(engine.rack.route(for: .instrument(aux.id)) == -1)
        #expect(engine.rack.route(for: .audioLoop(aux.id)) == -1)
        #expect(engine.rack.route(for: .instrument(inst.id)) >= 0)
        let td = engine.currentPattern.tracks[0]
        let before = td.output
        engine.setOutput(of: td, to: aux.id)
        #expect(td.output == before)
        #expect(engine.rack.directory.entries.first { $0.id == aux.id }?.isAux == true)
        engine.rack.replaceAll([])
    }

    @Test func auxIsNotDuplicated() {
        let rack = InstrumentRack()
        let inst = InstrumentChannelData(name: "Inst")
        let aux = InstrumentChannelData(name: "Out 1", source: .aux(AuxInput(channel: inst.id, bus: 1)))
        rack.replaceAll([inst, aux])
        #expect(rack.duplicateChannel(aux.id, name: "Kopie") == nil)
        #expect(rack.channels.count == 2)
        rack.replaceAll([])
    }

    /// Laden lehnt Track→Aux und mehr als 64 Kanäle ab, bevor sich etwas ändert.
    @Test func loadRejectsRackViolationsBeforeMutation() throws {
        let engine = SequencerEngine()
        let originalPatterns = engine.patterns.map { ObjectIdentifier($0) }
        let inst = InstrumentChannelData(name: "Inst")
        let aux = InstrumentChannelData(name: "Out 1", source: .aux(AuxInput(channel: inst.id, bus: 1)))
        let p = Pattern(name: "A", trackCount: 1)
        p.tracks[0].output = .instrument(aux.id)
        let bad = try #require(PresetManager().encode(bpm: 120, swing: 0, patterns: [p], instruments: [inst, aux]))
        #expect(!engine.loadData(bad))
        #expect(engine.lastErrorMessage?.isEmpty == false)
        #expect(engine.patterns.map { ObjectIdentifier($0) } == originalPatterns)
        #expect(engine.rack.channels.isEmpty)

        let many = (0...InstrumentRack.maxChannels).map { InstrumentChannelData(name: "C\($0)") }
        let p2 = Pattern(name: "A", trackCount: 1)
        let tooMany = try #require(PresetManager().encode(bpm: 120, swing: 0, patterns: [p2], instruments: many))
        #expect(!engine.loadData(tooMany))
        #expect(engine.patterns.map { ObjectIdentifier($0) } == originalPatterns)

        // Gültig: Spur auf dem Instrument, Aux daneben.
        let p3 = Pattern(name: "A", trackCount: 1)
        p3.tracks[0].output = .instrument(inst.id)
        let good = try #require(PresetManager().encode(bpm: 120, swing: 0, patterns: [p3], instruments: [inst, aux]))
        #expect(engine.loadData(good))
        #expect(engine.rack.channels.map(\.id) == [inst.id, aux.id])
        engine.rack.replaceAll([])
    }
}
