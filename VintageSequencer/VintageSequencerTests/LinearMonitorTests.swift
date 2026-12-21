import Testing
import Foundation
import AVFoundation
import Atomics
@testable import VintageSequencer

/// Mithören und Gate auf der linearen Audiospur (v1.20.321): derselbe Baustein wie beim Loop-Kanal (`MonitorStream`).
struct LinearMonitorTests {

    /// Eingangsblöcke mit konstantem Wert auf Kanal 0 an die Aufnahmeseite des Platzes.
    private func feed(_ rec: LinearRecorder, value: Float, blocks: Int, frames: Int = 512) {
        let buf = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        defer { buf.deallocate() }
        buf.initialize(repeating: value, count: frames)
        let chans = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: 2)
        defer { chans.deallocate() }
        chans[0] = buf; chans[1] = buf
        for _ in 0..<blocks {
            rec.consume(host: 0, frames: frames, tpf: 0, sampleRate: 48_000, channels: chans, channelCount: 2)
        }
    }

    /// Ein Ausgangsblock der Quelle (Stillstand: ohne Host-Zeit), Rückgabe der linken Seite.
    private func render(_ s: LinearSource, frames: Int = 512) -> [Float] {
        let l = UnsafeMutablePointer<Float>.allocate(capacity: frames), r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        defer { l.deallocate(); r.deallocate() }
        l.initialize(repeating: 0, count: frames); r.initialize(repeating: 0, count: frames)
        s.render(host: 0, frames: frames, tpf: 0, l: l, r: r)
        return Array(UnsafeBufferPointer(start: l, count: frames))
    }

    private func setup(monitor: Bool, gate: GateSettings = GateSettings())
        -> (LinearAudioController, LinearSource, LinearRecorder, UUID)? {
        let c = LinearAudioController(barClock: BarClock())
        let s = c.source(slot: 4, rate: 48_000)
        let id = UUID()
        var settings = LinearAudioSettings(); settings.monitor = monitor; settings.gate = gate
        c.occupy(id, slot: 4, settings: settings)
        guard let rec = c._recorder(slot: 4) else { return nil }
        _ = render(s)                                   // erster Block übernimmt die Belegung (leert den Ring)
        return (c, s, rec, id)
    }

    /// Mithören an: der Eingang klingt im Kanal, auch im Stillstand und ohne Scharfschalten; Eingang gebraucht.
    @Test func monitoringPlaysTheInputWhileStopped() throws {
        let (c, s, rec, id) = try #require(setup(monitor: true))
        #expect(c.isInputNeeded)
        #expect(c.isMonitoring(id))
        var out: [Float] = []
        for _ in 0..<6 { feed(rec, value: 0.5, blocks: 1); out = render(s) }     // Quittung, Startgatter, Einblenden
        #expect(abs((out.last ?? 0) - 0.5) < 1e-4, "\(out.last ?? 0)")
        // Aus: Stille, Eingang nicht mehr gebraucht.
        var off = LinearAudioSettings(); off.monitor = false
        c.settingsChanged(id, off)
        #expect(!c.isInputNeeded)
        feed(rec, value: 0.5, blocks: 2)
        #expect(render(s).allSatisfy { $0 == 0 })
    }

    /// Gate am Eingang: leiser als die Schwelle bleibt still, lauter klingt.
    @Test func inputGateClosesBelowTheThreshold() throws {
        var g = GateSettings(); g.position = .input; g.thresholdDB = -20
        let (_, s, rec, _) = try #require(setup(monitor: true, gate: g))
        var low: [Float] = []
        for _ in 0..<6 { feed(rec, value: 0.01, blocks: 1); low = render(s) }    // −40 dBFS
        #expect(low.allSatisfy { abs($0) < 1e-6 }, "unter der Schwelle")
        var open: [Float] = []
        for _ in 0..<6 { feed(rec, value: 0.5, blocks: 1); open = render(s) }   // Takt wie Ein- und Ausgang
        #expect(abs((open.last ?? 0) - 0.5) < 1e-3, "\(open.last ?? 0)")
    }

    /// Gate vor oder nach dem Fader sitzt im Kanal, nicht am Eingang: der Eingang geht ungegated in den Mithörring.
    @Test func faderGateLeavesTheInputAlone() throws {
        var g = GateSettings(); g.position = .preFader; g.thresholdDB = -20
        let (_, s, rec, _) = try #require(setup(monitor: true, gate: g))
        var out: [Float] = []
        for _ in 0..<6 { feed(rec, value: 0.01, blocks: 1); out = render(s) }
        #expect(abs((out.last ?? 0) - 0.01) < 1e-5)
    }

    /// Codex R74-03: Was vor einer neuen Belegung bzw. vor dem Einschalten im Ring lag, klingt nicht mehr. Die Quelle
    /// wartet auf die Quittung der Aufnahmeseite und leert den Ring erst dann.
    @Test func renewDropsWhatTheOldOccupancyWrote() throws {
        let (c, s, rec, id) = try #require(setup(monitor: true))
        for _ in 0..<6 { feed(rec, value: 0.9, blocks: 1); _ = render(s) }
        feed(rec, value: 0.9, blocks: 2)                // alter Rest im Ring
        c.vacate(id)
        var settings = LinearAudioSettings(); settings.monitor = true
        c.occupy(UUID(), slot: 4, settings: settings)
        #expect(render(s).allSatisfy { $0 == 0 }, "vor der Quittung still")
        var out: [Float] = []
        for _ in 0..<6 { feed(rec, value: 0.2, blocks: 1); out = render(s) }
        #expect(out.allSatisfy { abs($0) <= 0.2 + 1e-6 }, "kein Rest der alten Belegung (0,9)")
        #expect(abs((out.last ?? 0) - 0.2) < 1e-4)
    }

    /// Codex R74-06: Ausgangsaufruf größer als der Ring bei vierfacher Eingangsrate — das Startgatter bleibt erreichbar.
    @Test func startGateStaysReachable() {
        let m = MonitorStream(maxFrames: 8192)
        m.prefault()
        m.noteInputBlock(frames: 512, sampleRate: 192_000)
        m.noteOutputCall(frames: 4096)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 4096), r = UnsafeMutablePointer<Float>.allocate(capacity: 4096)
        defer { l.deallocate(); r.deallocate() }
        let one = [Float](repeating: 1, count: 512)
        var heard = false
        for _ in 0..<64 {
            for _ in 0..<32 { one.withUnsafeBufferPointer { m.write(l: $0.baseAddress!, r: $0.baseAddress!, frames: 512) } }
            m.render(frames: 4096, outputRate: 48_000, l: l, r: r)
            if l[4095] > 0.5 || l[100] > 0.5 { heard = true }
        }
        #expect(heard)
    }

    /// Codex R74-07 (v1.20.323): Das Gate „nach dem Fader“ sitzt hinter der Stufe, die den Fader trägt — ein gesenkter
    /// Fader senkt den Pegel, den das Gate sieht. Ohne das Gate fällt die Stufe wieder weg.
    @Test func postFaderGateSitsBehindTheFader() throws {
        let rack = InstrumentRack()
        rack.setMasterVolume(0)
        defer { rack.replaceAll([]) }
        let id = try #require(rack.addLinearChannel(name: "L"))
        #expect(rack._liveAutoStageNode(id) == nil)
        var s = try #require(rack.channel(id)?.audioLinear)
        s.gate.position = .postFader
        rack.setLinearSettings(s, for: id)
        let stage = try #require(rack._liveAutoStageNode(id))
        let gate = try #require(rack._liveGatePost(id))
        let mixer = try #require(rack._liveMixer(id))
        let e = try #require(stage.engine)
        #expect(e.outputConnectionPoints(for: stage, outputBus: 0).contains { $0.node === gate }, "Fader → Gate")
        #expect(e.outputConnectionPoints(for: gate, outputBus: 0).contains { $0.node === mixer }, "Gate → Mixer")
        let gain = try #require(rack._liveGain(id))
        #expect(!e.outputConnectionPoints(for: gain, outputBus: 0).contains { $0.node === gate }, "nicht mehr vor dem Fader")
        // Fader in der Stufe, der Mixer regelt nur Stumm/Solo.
        rack.setVolume(id, 0.5)
        let r = rack.automationRing(try #require(rack._slot(id)))
        #expect(Float(bitPattern: r.hand.load(ordering: .relaxed)) == InstrumentRack.mixerVolume(0.5))
        s.gate.position = .preFader
        rack.setLinearSettings(s, for: id)
        #expect(rack._liveGatePost(id) == nil && rack._liveAutoStageNode(id) == nil)
        #expect(e.outputConnectionPoints(for: gain, outputBus: 0).contains { $0.node === mixer })
    }

    /// Format: Mithören und Gate als optionale Schlüssel; ohne sie wie bisher.
    @Test func settingsKeepMonitorAndGate() throws {
        var a = LinearAudioSettings(input: 2, stereo: true)
        a.monitor = true
        a.gate.position = .postFader; a.gate.thresholdDB = -30
        let data = try JSONEncoder().encode(a)
        let b = try JSONDecoder().decode(LinearAudioSettings.self, from: data)
        #expect(b == a)
        let plain = try JSONEncoder().encode(LinearAudioSettings())
        let text = String(decoding: plain, as: UTF8.self)
        #expect(!text.contains("monitor") && !text.contains("gate"), "\(text)")
        let old = try JSONDecoder().decode(LinearAudioSettings.self, from: Data(#"{"input":1}"#.utf8))
        #expect(!old.monitor && old.gate == GateSettings())
    }
}
