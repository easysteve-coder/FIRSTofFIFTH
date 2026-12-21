import Testing
import Foundation
import AVFoundation
@testable import VintageSequencer

// v1.20.158 — Bus-Kanäle mit Sends (Send/Return wie in Logic): Format, Verdrahtung, Pegel ohne
// Umbau, Solo, Löschen, Laden und hörbares Signal über den Bus.

@MainActor @Suite(.serialized) struct BusSendTests {

    private static let sampler = PluginRef(description: AVAudioUnitSampler().audioComponentDescription, name: "Sampler")

    @Test func busAndSendsTravelWithTheProject() throws {
        let bus = InstrumentChannelData(name: "Hall", source: .bus)
        let json = String(decoding: try JSONEncoder().encode(bus), as: UTF8.self)
        #expect(json.contains("\"bus\":{}") && !json.contains("sends"))
        let back = try JSONDecoder().decode(InstrumentChannelData.self, from: try JSONEncoder().encode(bus))
        #expect(back.source == .bus)
        var a = InstrumentChannelData(name: "A")
        a.sends = [ChannelSend(bus: bus.id, level: 0.3)]
        let a2 = try JSONDecoder().decode(InstrumentChannelData.self, from: try JSONEncoder().encode(a))
        #expect(a2.sends == a.sends)
        // Bereinigung: Busse senden nicht, je Bus einer, nie auf sich selbst, höchstens `maxSendsPerChannel` (8), Pegel begrenzt.
        var b = InstrumentChannelData(name: "B")
        let x = UUID(), y = UUID()
        let more = (0..<InstrumentRack.maxSendsPerChannel).map { _ in ChannelSend(bus: UUID(), level: 0.5) }
        b.sends = [ChannelSend(bus: x, level: 9), ChannelSend(bus: x, level: 0.2), ChannelSend(bus: b.id, level: 0.5),
                   ChannelSend(bus: y, level: -1)] + more
        b.clampToValidRanges()
        #expect(b.sends.count == InstrumentRack.maxSendsPerChannel)
        #expect(Array(b.sends.map(\.bus).prefix(2)) == [x, y] && b.sends[0].level == InstrumentRack.maxSendLevel && b.sends[1].level == 0)
        var c = bus; c.sends = [ChannelSend(bus: x, level: 0.5)]; c.clampToValidRanges()
        #expect(c.sends.isEmpty)
    }

    private func rackWithChannel() throws -> (InstrumentRack, UUID) {
        let rack = InstrumentRack()
        rack.setMasterVolume(0)
        rack._instantiateOverride = { _, done in done(AVAudioUnitSampler()) }
        let a = try #require(rack.addChannel(name: "A"))
        rack.setInstrument(Self.sampler, for: a)
        return (rack, a)
    }

    @Test func sendConnectsToTheBusAndLevelsChangeWithoutRewiring() throws {
        let (rack, a) = try rackWithChannel()
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        let hall = try #require(rack.addBusChannel(name: "Bus 1"))
        #expect(rack.channel(hall)?.source == .bus && rack._busInput(hall) != nil)
        #expect(rack.route(for: .instrument(hall)) == -1, "keine Spur spielt auf einen Bus")
        rack.setSend(0, bus: hall, for: a)
        #expect(rack.channel(a)?.sends == [ChannelSend(bus: hall, level: InstrumentRack.defaultSendLevel)])
        guard rack._isHooked(a) else { Issue.record("Kanal nicht an der Summe"); return }
        #expect(rack._sendTargets(a).map(\.bus) == [hall])
        #expect(rack._sendTargets(a).first?.volume == InstrumentRack.defaultSendLevel)
        #expect(rack._isHooked(hall), "der Send speist den Bus: er hängt an der Summe")
        let restarts = rack._engineStarts, pauses = rack._pausedRebuilds
        rack.setSendLevel(0, 0.25, for: a)
        #expect(rack._sendTargets(a).first?.volume == 0.25)
        #expect(rack._engineStarts == restarts && rack._pausedRebuilds == pauses, "Pegel ohne Umbau")
        rack.setSendLevel(0, 7, for: a)
        #expect(rack.channel(a)?.sends.first?.level == InstrumentRack.maxSendLevel)
        // Ein Bus nur einmal; zweiter Platz auf einen zweiten Bus.
        rack.setSend(1, bus: hall, for: a)
        #expect(rack.channel(a)?.sends.count == 1)
        let delay = try #require(rack.addBusChannel(name: "Bus 2"))
        rack.setSend(1, bus: delay, for: a)
        #expect(Set(rack._sendTargets(a).map(\.bus)) == [hall, delay])
        // Ein Bus sendet nicht.
        rack.setSend(0, bus: delay, for: hall)
        #expect(rack.channel(hall)?.sends.isEmpty == true)
        // Send entfernen.
        rack.setSend(0, bus: nil, for: a)
        #expect(rack._sendTargets(a).map(\.bus) == [delay] && rack.channel(a)?.sends.map(\.bus) == [delay])
        // Bus löschen: Send entfällt.
        rack.removeChannel(delay)
        #expect(rack.channel(a)?.sends.isEmpty == true && rack._sendTargets(a).isEmpty)
        #expect(rack._isHooked(a), "Kanal bleibt an der Summe")
    }

    @Test func soloFollowsTheSends() throws {
        let (rack, a) = try rackWithChannel()
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        let other = try #require(rack.addChannel(name: "C"))
        let hall = try #require(rack.addBusChannel(name: "Bus 1"))
        rack.setSend(0, bus: hall, for: a)
        rack.setSoloed(a, true)
        #expect(rack._channelAudible(a) && rack._channelAudible(hall), "Solo auf dem Kanal: sein Bus klingt mit")
        #expect(!rack._channelAudible(other))
        rack.setSoloed(a, false)
        rack.setSoloed(hall, true)
        #expect(rack._channelAudible(hall) && rack._channelAudible(a), "Solo auf dem Bus: seine Quellen klingen")
        #expect(!rack._channelAudible(other))
        rack.setSoloed(hall, false)
        #expect(rack._channelAudible(other))
    }

    @Test func loadingWiresSendsToBussesLaterInTheList() throws {
        let rack = InstrumentRack()
        rack.setMasterVolume(0)
        rack._instantiateOverride = { _, done in done(AVAudioUnitSampler()) }
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        let bus = InstrumentChannelData(name: "Hall", source: .bus)
        var a = InstrumentChannelData(name: "A", source: .instrument(Self.sampler))
        a.sends = [ChannelSend(bus: bus.id, level: 0.4), ChannelSend(bus: UUID(), level: 0.4)]   // zweiter ins Leere
        rack.replaceAll([a, bus])
        #expect(rack.channel(a.id)?.sends == [ChannelSend(bus: bus.id, level: 0.4)], "Send ins Leere entfällt")
        guard rack._isHooked(a.id) else { Issue.record("Kanal nicht an der Summe"); return }
        #expect(rack._sendTargets(a.id).map(\.bus) == [bus.id])
        #expect(abs((rack._sendTargets(a.id).first?.volume ?? 0) - 0.4) < 1e-6)
    }

    /// Abbau in jeder Reihenfolge und Neuaufbau (Gerätewechsel) ohne Absturz; danach stehen die Sends wieder.
    @Test func teardownAndRebuildKeepTheGraphSound() throws {
        for senderFirst in [true, false] {
            let (rack, a) = try rackWithChannel()
            let hall = try #require(rack.addBusChannel(name: "Bus 1"))
            rack.addEffect(PluginRef(description: AVAudioUnitDelay().audioComponentDescription, name: "Delay"), to: hall)
            rack.setSend(0, bus: hall, for: a)
            let copy = try #require(rack.duplicateChannel(a, name: "A 2"))
            #expect(rack.channel(copy)?.sends.map(\.bus) == [hall], "Kopie sendet mit")
            rack._rebuildGraph()
            if rack._isHooked(a) { #expect(rack._sendTargets(a).map(\.bus) == [hall], "nach dem Neuaufbau verbunden") }
            if senderFirst { rack.removeChannel(a); rack.removeChannel(hall) }
            else { rack.removeChannel(hall); rack.removeChannel(a) }
            #expect(rack.channel(copy)?.sends.isEmpty == true)
            #expect(rack._outputQueryFaults == 0, "Bus gelöst, bevor er abgelöst wird (v1.20.159)")
            rack._instantiateOverride = nil
            rack.replaceAll([])
        }
    }

    /// Hörbar: eine gehaltene Note auf A kommt über den Send am Bus an; ohne Send bleibt er still.
    @Test func signalReachesTheBus() async throws {
        LateLoadTestInstrument.register()
        let rack = InstrumentRack()
        rack.setMasterVolume(0)
        rack._instantiateOverride = { _, done in
            AVAudioUnit.instantiate(with: LateLoadTestInstrument.desc, options: []) { u, _ in done(u) }
        }
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        let a = try #require(rack.addChannel(name: "A"))
        rack.setInstrument(PluginRef(description: LateLoadTestInstrument.desc, name: "Late"), for: a)
        let deadline = Date().addingTimeInterval(5)
        while rack.instrumentStatus[a] != .ready, Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        try #require(rack.instrumentStatus[a] == .ready)
        guard rack.outputSampleRate != nil, rack._graphIsRunning else { Issue.record("kein Audiogerät"); return }
        let hall = try #require(rack.addBusChannel(name: "Bus 1"))
        let meter = try #require(rack.meter(for: hall))
        try await Task.sleep(nanoseconds: 400_000_000)               // Instrument klingt erst nach 0,3 s
        let route = rack.route(for: a)
        _ = rack.sendFromMain(route: route, 0x90, 60, 100)
        try await Task.sleep(nanoseconds: 300_000_000)
        _ = meter.take()
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(meter.take().left == 0, "ohne Send still")
        rack.setSend(0, bus: hall, for: a)
        rack.setSendLevel(0, 1, for: a)
        try await Task.sleep(nanoseconds: 300_000_000)
        _ = meter.take()
        try await Task.sleep(nanoseconds: 300_000_000)
        let level = meter.take()
        // Meldung 30.11.: mit Post-Send schlug die Anzeige des Kanals selbst nicht mehr aus.
        let own = try #require(rack.meter(for: a))
        _ = own.take()
        try await Task.sleep(nanoseconds: 300_000_000)
        let ownLevel = own.take()
        _ = rack.sendFromMain(route: route, 0x80, 60, 0)
        #expect(level.left > 0.01 && level.right > 0.01, "Signal über den Send am Bus: \(level)")
        #expect(ownLevel.left > 0.01, "Anzeige des sendenden Kanals: \(ownLevel)")
    }

    // MARK: Pre-Fader (v1.20.159)

    @Test func preFlagTravelsOnlyWhenSet() throws {
        let bus = UUID()
        let post = String(decoding: try JSONEncoder().encode(ChannelSend(bus: bus, level: 0.5)), as: UTF8.self)
        #expect(!post.contains("pre"), "Post bleibt im alten Format")
        let pre = ChannelSend(bus: bus, level: 0.5, pre: true)
        let json = String(decoding: try JSONEncoder().encode(pre), as: UTF8.self)
        #expect(json.contains("\"pre\":true"))
        #expect(try JSONDecoder().decode(ChannelSend.self, from: Data(json.utf8)) == pre)
        var a = InstrumentChannelData(name: "A")
        a.sends = [pre]
        a.clampToValidRanges()
        #expect(a.sends.first?.pre == true, "Bereinigung behält Pre")
    }

    @Test func preSendTapsBeforeTheFaderAndFollowsMute() throws {
        let (rack, a) = try rackWithChannel()
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        let hall = try #require(rack.addBusChannel(name: "Bus 1"))
        rack.setSend(0, bus: hall, for: a)
        guard rack._isHooked(a) else { Issue.record("Kanal nicht an der Summe"); return }
        #expect(!rack._preStage(a).present, "ohne Pre-Send keine Zusatzstufe")
        rack.setSendPre(0, true, for: a)
        #expect(rack.channel(a)?.sends.first?.pre == true)
        let stage = rack._preStage(a)
        #expect(stage.present && stage.feedsMixer && stage.volume == 1)
        let targets = rack._sendTargets(a)
        #expect(targets.count == 1 && targets.first?.pre == true && targets.first?.bus == hall)
        #expect(targets.first?.volume == InstrumentRack.defaultSendLevel)
        #expect(rack._isHooked(a) && rack._isHooked(hall))
        // Pegel ohne Umbau, Fader ändert die Stufe nicht.
        let starts = rack._engineStarts
        rack.setSendLevel(0, 0.3, for: a)
        #expect(rack._sendTargets(a).first?.volume == 0.3 && rack._engineStarts == starts)
        rack.setVolume(a, 0)
        #expect(rack._preStage(a).volume == 1, "Fader zu: Pre-Send speist weiter")
        rack.setMuted(a, true)
        #expect(rack._preStage(a).volume == 0, "Mute gilt auch für Pre-Sends")
        rack.setMuted(a, false)
        #expect(rack._preStage(a).volume == 1)
        // Zurück auf Post: Stufe entfällt, Send hängt wieder am Kanalmixer.
        rack.setSendPre(0, false, for: a)
        #expect(!rack._preStage(a).present)
        #expect(rack._sendTargets(a).map(\.bus) == [hall] && rack._sendTargets(a).first?.pre == false)
        // Gemischt: ein Pre-, ein Post-Send.
        let delay = try #require(rack.addBusChannel(name: "Bus 2"))
        rack.setSend(1, bus: delay, for: a)
        rack.setSendPre(1, true, for: a)
        let mixed = Dictionary(uniqueKeysWithValues: rack._sendTargets(a).map { ($0.bus, $0.pre) })
        #expect(mixed == [hall: false, delay: true])
        // Bus des Pre-Sends löschen: Stufe entfällt, der Kanal bleibt an der Summe.
        rack.removeChannel(delay)
        #expect(!rack._preStage(a).present && rack._isHooked(a))
        #expect(rack._sendTargets(a).map(\.bus) == [hall])
        #expect(rack._outputQueryFaults == 0)
    }

    @Test func preSendSurvivesTeardownRebuildAndLoading() throws {
        for senderFirst in [true, false] {
            let (rack, a) = try rackWithChannel()
            let hall = try #require(rack.addBusChannel(name: "Bus 1"))
            rack.setSend(0, bus: hall, for: a)
            rack.setSendPre(0, true, for: a)
            let copy = try #require(rack.duplicateChannel(a, name: "A 2"))
            #expect(rack.channel(copy)?.sends.first?.pre == true, "Kopie sendet Pre mit")
            rack._rebuildGraph()
            if rack._isHooked(a) {
                #expect(rack._preStage(a).feedsMixer && rack._sendTargets(a).first?.pre == true, "nach dem Neuaufbau verbunden")
            }
            if senderFirst { rack.removeChannel(a); rack.removeChannel(hall) }
            else { rack.removeChannel(hall); rack.removeChannel(a) }
            #expect(rack.channel(copy)?.sends.isEmpty == true && !rack._preStage(copy).present)
            #expect(rack._outputQueryFaults == 0, "keine werfende Abfrage nach dem Abbau")
            rack._instantiateOverride = nil
            rack.replaceAll([])
        }
        // Laden: Pre-Send auf einen Bus weiter hinten in der Liste.
        let rack = InstrumentRack()
        rack.setMasterVolume(0)
        rack._instantiateOverride = { _, done in done(AVAudioUnitSampler()) }
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        let bus = InstrumentChannelData(name: "Hall", source: .bus)
        var a = InstrumentChannelData(name: "A", source: .instrument(Self.sampler))
        a.sends = [ChannelSend(bus: bus.id, level: 0.4, pre: true)]
        rack.replaceAll([a, bus])
        guard rack._isHooked(a.id) else { Issue.record("Kanal nicht an der Summe"); return }
        #expect(rack._preStage(a.id).feedsMixer)
        #expect(rack._sendTargets(a.id).map(\.bus) == [bus.id] && rack._sendTargets(a.id).first?.pre == true)
    }

    /// Hörbar: Fader zu, der Pre-Send bringt das Signal trotzdem zum Bus; Post schweigt dann.
    @Test func preSendReachesTheBusWithTheFaderDown() async throws {
        LateLoadTestInstrument.register()
        let rack = InstrumentRack()
        rack.setMasterVolume(0)
        rack._instantiateOverride = { _, done in
            AVAudioUnit.instantiate(with: LateLoadTestInstrument.desc, options: []) { u, _ in done(u) }
        }
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        let a = try #require(rack.addChannel(name: "A"))
        rack.setInstrument(PluginRef(description: LateLoadTestInstrument.desc, name: "Late"), for: a)
        let deadline = Date().addingTimeInterval(5)
        while rack.instrumentStatus[a] != .ready, Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        try #require(rack.instrumentStatus[a] == .ready)
        guard rack.outputSampleRate != nil, rack._graphIsRunning else { Issue.record("kein Audiogerät"); return }
        let hall = try #require(rack.addBusChannel(name: "Bus 1"))
        let meter = try #require(rack.meter(for: hall))
        rack.setSend(0, bus: hall, for: a)
        rack.setSendLevel(0, 1, for: a)
        rack.setVolume(a, 0)
        try await Task.sleep(nanoseconds: 400_000_000)               // Instrument klingt erst nach 0,3 s
        let route = rack.route(for: a)
        _ = rack.sendFromMain(route: route, 0x90, 60, 100)
        try await Task.sleep(nanoseconds: 300_000_000)
        _ = meter.take()
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(meter.take().left < 0.001, "Post mit Fader zu: still")
        rack.setSendPre(0, true, for: a)
        try await Task.sleep(nanoseconds: 300_000_000)
        _ = meter.take()
        try await Task.sleep(nanoseconds: 300_000_000)
        let level = meter.take()
        _ = rack.sendFromMain(route: route, 0x80, 60, 0)
        #expect(level.left > 0.01 && level.right > 0.01, "Pre-Send mit Fader zu am Bus: \(level)")
    }

    /// v1.20.159: Bus löschen, dann am selben Kanal wieder senden. In 1.20.158 ließ das Löschen einen
    /// Verteiler mit nur einem Zweig zurück; die nächste Abfrage warf, AppKit fing es still ab.
    @Test func sendingAgainAfterDeletingABusKeepsTheGraphQueryable() throws {
        let (rack, a) = try rackWithChannel()
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        let one = try #require(rack.addBusChannel(name: "Bus 1"))
        let two = try #require(rack.addBusChannel(name: "Bus 2"))
        rack.setSend(0, bus: one, for: a)
        rack.setSend(1, bus: two, for: a)
        guard rack._isHooked(a) else { Issue.record("Kanal nicht an der Summe"); return }
        rack.removeChannel(one)
        rack.setSend(0, bus: nil, for: a)                     // letzter Send weg: nur noch die Summe
        #expect(rack._sendTargets(a).isEmpty && rack._isHooked(a))
        let three = try #require(rack.addBusChannel(name: "Bus 3"))
        rack.setSend(0, bus: three, for: a)
        rack.setSendPre(0, true, for: a)
        rack.setSendPre(0, false, for: a)
        #expect(rack._sendTargets(a).map(\.bus) == [three])
        rack.removeChannel(two); rack.removeChannel(three)
        #expect(rack._sendTargets(a).isEmpty && rack._isHooked(a))
        #expect(rack._outputQueryFaults == 0)
    }

    /// Meldung 30.11.: Audio-Spur mit Send auf einen Bus klingt wie Tremolo (Pre und Post). Ursache: der Bus
    /// hing mit 44,1 kHz an der Summe (Anschluss über Verbindungspunkte bei laufender Engine übernimmt das
    /// Format nicht); die Summe rechnete um und rief über den
    /// Verteiler die Quelle zusätzlich mit versetzter Zeit ab — der Loop-Spieler sprang, ~35 % zu viele Frames.
    @Test func loopSourceIsPulledOncePerCycleWithSends() async throws {
        let rack = InstrumentRack()
        rack.setMasterVolume(0)
        defer { rack.replaceAll([]) }
        let loop = try #require(rack.addAudioLoopChannel(name: "Loop"))
        let core = try #require(rack.loopCore(for: loop))
        try await Task.sleep(nanoseconds: 300_000_000)
        guard let rate = rack.outputSampleRate, rack._graphIsRunning else { Issue.record("kein Audiogerät"); return }
        func framesPerSecond() async throws -> Double {
            let t0 = Date(), f0 = core.outputFrames
            try await Task.sleep(nanoseconds: 1_000_000_000)
            return Double(core.outputFrames - f0) / Date().timeIntervalSince(t0)
        }
        let alone = try await framesPerSecond()
        let bus = try #require(rack.addBusChannel(name: "Bus 1"))
        rack.setSend(0, bus: bus, for: loop)
        try await Task.sleep(nanoseconds: 200_000_000)
        let post = try await framesPerSecond()
        rack.setSendPre(0, true, for: loop)
        try await Task.sleep(nanoseconds: 200_000_000)
        let pre = try await framesPerSecond()
        let text = "Gerät \(rate) Hz; Loop allein \(Int(alone)), Post-Send \(Int(post)), Pre-Send \(Int(pre)) Frames/s"
        #expect(abs(alone / rate - 1) < 0.1, "\(text)")
        #expect(abs(post / rate - 1) < 0.1, "\(text)")
        #expect(abs(pre / rate - 1) < 0.1, "\(text)")
        // Ursache (v1.20.162): Bus mit 44,1 kHz an der Summe; alle Kanalausgänge laufen in der Gerätefrequenz.
        for id in [loop, bus] { #expect(rack._liveMixer(id)?.outputFormat(forBus: 0).sampleRate == rate) }
        // Kanal mit Post-Send bei laufender Engine neu angeschlossen (Kopie): Gerätefrequenz und Send verbunden.
        rack.setSendPre(0, false, for: loop)
        let copy = try #require(rack.duplicateChannel(loop, name: "Loop 2"))
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(rack._isHooked(copy))
        #expect(rack._sendTargets(copy).map(\.bus) == [bus])
        #expect(rack._liveMixer(copy)?.outputFormat(forBus: 0).sampleRate == rate)
        #expect(rack._outputQueryFaults == 0)
    }
}

/// Meldung 30.11.: Audio-Spur mit Post-Send — die Anzeige der Spur selbst schlägt nicht mehr aus.
@MainActor @Suite(.serialized) struct LoopSendMeterTests {
    @Test func loopChannelMeterKeepsMovingWithAPostSend() async throws {
        let engine = SequencerEngine()
        let rack = engine.rack
        rack.setMasterVolume(0)
        defer { engine.stop(); rack.replaceAll([]) }
        let td = try #require(engine.addAudioLoopTrack().first { $0.pattern === engine.currentPattern }?.track)
        let ch = try #require(td.instrumentID)
        // Material in der Frequenz des Geräts (das MacBook wechselt zwischen 44,1 und 48 kHz; mit 48-kHz-Material bei 44,1 kHz blieb die Anzeige im Test auf 0, auch in v1.20.162).
        try await Task.sleep(nanoseconds: 300_000_000)
        guard let rate = rack.outputSampleRate else { Issue.record("kein Audiogerät"); return }
        let st = try #require(AudioLoopStorage(bars: 2, sampleRate: rate, bpm: 120))
        for i in 0..<st.frames { let v = Float(sin(Double(i) * 0.05)) * 0.5; st.left[i] = v; st.right[i] = v }
        rack._setLoopStorage(st, for: ch)
        engine.play()
        try await Task.sleep(nanoseconds: 800_000_000)
        guard rack._graphIsRunning else { Issue.record("kein Audiogerät"); return }
        let meter = try #require(rack.meter(for: ch))
        func level() async throws -> Float {
            _ = meter.take(); try await Task.sleep(nanoseconds: 400_000_000); return meter.take().left
        }
        let before = try await level()
        let bus = try #require(rack.addBusChannel(name: "Bus 1"))
        rack.setSend(0, bus: bus, for: ch)
        rack.setSendLevel(0, 1, for: ch)
        try await Task.sleep(nanoseconds: 300_000_000)
        let after = try await level()
        let busLevel = try #require(rack.meter(for: bus)).take().left
        let meterNow = try #require(rack.meter(for: ch))
        #expect(before > 0.01, "vor dem Send: \(before)")
        #expect(after > 0.01, "mit Post-Send: \(after), Bus \(busLevel), gleiche Anzeige \(meterNow === meter)")
    }
}
