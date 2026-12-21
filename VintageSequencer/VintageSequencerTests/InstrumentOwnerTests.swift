import Testing
import Foundation
import AVFoundation
@testable import VintageSequencer

@MainActor @Suite(.serialized) struct InstrumentOwnerTests {
    private func engine() -> SequencerEngine {
        let e = SequencerEngine()
        e.documentUndo.groupsByEvent = false
        e.undoManager = e.documentUndo
        return e
    }

    private func edit(_ e: SequencerEngine, _ body: () -> Void) {
        e.documentUndo.beginUndoGrouping()
        body()
        e.documentUndo.endUndoGrouping()
    }

    @Test func lastRowRoundTrip() throws {
        let e = engine()
        let bus = InstrumentChannelData(name: "Hall", source: .bus)
        let out = InstrumentChannelData(name: "Mix", source: .bus)
        var ref = PluginRef(description: AudioComponentDescription(componentType: kAudioUnitType_MusicDevice,
            componentSubType: 0x46414B45, componentManufacturer: 0x54455354, componentFlags: 0, componentFlagsMask: 0), name: "Fake")
        ref.state = Data([1, 2, 3])
        var c = InstrumentChannelData(name: "Bass", source: .instrument(ref))
        c.sends = [ChannelSend(bus: bus.id, level: 0.4)]
        c.out = out.id
        c.controls = [ControllerMapping(cc: 64, target: ParameterRef(address: 1, name: "Kick"), mode: .button, a: 1, b: 0)]
        c.automation = [AutomationLane(target: .send(bus: bus.id), points: [.init(pulse: 0, value: 0.4)])]
        e.rack.replaceAll([bus, c, out])
        let t = e.editedPattern.tracks[0]
        t.output = .instrument(c.id)
        let before = e.rack.channels
        edit(e) { e.removeTrackUndoable(at: 0, actionName: "Delete") }
        #expect(e.rack.channel(c.id) == nil)
        let f = engine()
        let data = try #require(e.saveData())
        #expect(f.loadData(data))
        #expect(f.rack.channel(c.id) == nil)
        e.documentUndo.undo()
        #expect(e.editedPattern.tracks.first === t)
        #expect(e.rack.channels == before)
        e.documentUndo.redo()
        #expect(e.rack.channel(c.id) == nil)
    }

    @Test func sharedAndLinear() throws {
        let e = engine()
        let id = try #require(e.rack.addChannel(name: "Bass"))
        e.editedPattern.tracks[0].output = .instrument(id)
        e.documentUndo.beginUndoGrouping()
        let t = try #require(e.addLinearMIDITrackUndoable(actionName: "Add"))
        e.documentUndo.endUndoGrouping()
        edit(e) { e.removeTrackUndoable(at: 0, actionName: "Delete") }
        #expect(e.rack.channel(id) != nil)
        edit(e) { e.removeLinearMIDITrackUndoable(t.id, actionName: "Delete") }
        #expect(e.rack.channel(id) == nil)
        e.documentUndo.undo()
        #expect(e.linearMIDI.tracks.first === t)
        #expect(e.rack.channel(id) != nil)
        e.documentUndo.redo()
        #expect(e.rack.channel(id) == nil)
    }

    @Test func frozenStays() {
        let e = engine()
        var c = InstrumentChannelData(name: "Bass")
        c.frozen = true
        e.rack.replaceAll([c])
        e.editedPattern.tracks[0].output = .instrument(c.id)
        edit(e) { e.removeTrackUndoable(at: 0, actionName: "Delete") }
        #expect(e.rack.channel(c.id) != nil)
    }

    @Test func reloadsLiveUnits() throws {
        let e = engine()
        let rack = e.rack
        rack.setMasterVolume(0)
        var instruments = [AVAudioUnitSampler]()
        var effects = [AVAudioUnitDelay]()
        rack._instantiateOverride = { ref, done in
            if ref.type == kAudioUnitType_MusicDevice {
                let au = AVAudioUnitSampler()
                instruments.append(au)
                done(au)
            } else {
                let au = AVAudioUnitDelay()
                effects.append(au)
                done(au)
            }
        }
        defer { rack._instantiateOverride = nil; rack.replaceAll([]) }
        let id = try #require(rack.addChannel(name: "Keys"))
        rack.setInstrument(PluginRef(description: AVAudioUnitSampler().audioComponentDescription, name: "Sampler"), for: id)
        rack.addEffect(PluginRef(description: AVAudioUnitDelay().audioComponentDescription, name: "Delay"), to: id)
        let fx = try #require(effects.first)
        fx.feedback = 27
        e.editedPattern.tracks[0].output = .instrument(id)
        edit(e) { e.removeTrackUndoable(at: 0, actionName: "Delete") }
        #expect(rack.channel(id) == nil)
        e.documentUndo.undo()
        #expect(instruments.count == 2 && effects.count == 2)
        #expect(rack.channel(id)?.instrument?.state != nil)
        #expect(rack.channel(id)?.effects.first?.state != nil)
        let restored = try #require(effects.last)
        #expect(abs(restored.feedback - 27) < 0.1)
    }

    @Test func patternAndSharedRows() throws {
        let e = engine()
        let id = try #require(e.rack.addChannel(name: "Bass"))
        let old = e.patterns[15]
        old.tracks[1].output = .instrument(id)
        e.patterns[0].tracks[0].output = .instrument(id)
        edit(e) { e.removeTrackUndoable(at: 0, actionName: "Delete") }
        #expect(e.rack.channel(id) != nil)
        let empty = Pattern(name: "Empty", trackCount: 0)
        edit(e) { #expect(e.replacePatternUndoable(at: 15, with: empty, actionName: "Replace")) }
        #expect(e.rack.channel(id) == nil)
        e.documentUndo.undo()
        #expect(e.patterns[15] === old)
        #expect(e.rack.channel(id) != nil)
        e.documentUndo.redo()
        #expect(e.rack.channel(id) == nil)
    }

    @Test func mixerLeavesTracksSilent() throws {
        let e = engine()
        let id = try #require(e.rack.addChannel(name: "Bass"))
        let t = e.patterns[0].tracks[0]
        t.output = .instrument(id)
        edit(e) { e.addLinearMIDITrackUndoable(actionName: "Add") }
        edit(e) { e.removeMixerChannelUndoable(id) }
        #expect(t.output == .instrument(id))
        #expect(e._buildPatternSnapshot(0).tracks[0].isMuted)
        #expect(e.linearMIDISnapshots().first?.isMuted == true)
        let f = engine()
        let data = try #require(e.saveData())
        #expect(f.loadData(data))
        #expect(f._buildPatternSnapshot(0).tracks[0].isMuted)
        e.documentUndo.undo()
        #expect(e.rack.channel(id) != nil)
        #expect(!e._buildPatternSnapshot(0).tracks[0].isMuted)
        #expect(e.linearMIDISnapshots().first?.isMuted == false)
        e.documentUndo.redo()
        #expect(e.rack.channel(id) == nil)
    }

    @Test func auxProtectsParent() {
        let e = engine()
        let c = InstrumentChannelData(name: "Bass")
        let aux = InstrumentChannelData(name: "Aux", source: .aux(.init(channel: c.id, bus: 1)))
        e.rack.replaceAll([c, aux])
        e.editedPattern.tracks[0].output = .instrument(c.id)
        edit(e) { e.removeTrackUndoable(at: 0, actionName: "Delete") }
        #expect(e.rack.channels.map(\.id) == [c.id, aux.id])
    }

    @Test func runningTransportAndMultipleChannels() throws {
        let e = engine()
        let a = try #require(e.rack.addChannel(name: "A"))
        let keep = try #require(e.rack.addChannel(name: "Keep"))
        let b = try #require(e.rack.addChannel(name: "B"))
        let tracks = e.patterns.map { $0.tracks[0] }
        tracks[0].output = .instrument(a)
        tracks[15].output = .instrument(b)
        let epoch = e.rack.routeEpoch(for: a)
        e.replaceSong(Song(enabled: false))
        e.setClockMode(.external)
        e.play()
        defer { e.stop() }
        e._rt3aDriveOneExternalTick(at: mach_absolute_time())
        try #require(e._isPlayingRT)
        edit(e) { e.removeTrackUndoable(at: 0, actionName: "Delete") }
        #expect(e.rack.channels.map(\.id) == [keep])
        e.documentUndo.undo()
        #expect(e.rack.channels.map(\.id) == [a, keep, b])
        #expect(e.rack.routeEpoch(for: a) != epoch)
        #expect(zip(e.patterns, tracks).allSatisfy { $0.tracks.first === $1 })
        e.documentUndo.redo()
        #expect(e.rack.channels.map(\.id) == [keep])
        #expect(e._isPlayingRT)
    }

    @Test func arrangementRowsWithoutEditorCounterpart() throws {
        let e = engine()
        let id = try #require(e.rack.addChannel(name: "Shared"))
        let p = e.patterns[15]
        let before = p.tracks
        let rows: Set<UUID> = [UUID(), UUID()]
        for (i, row) in zip([0, 2], rows) {
            before[i].row = row
            before[i].output = .instrument(id)
        }
        let editor = e.editedPattern.tracks
        edit(e) { e.removeRowsUndoable(rows, actionName: "Delete") }
        #expect(e.editedPattern.tracks.elementsEqual(editor, by: ===))
        #expect(p.tracks.count == before.count - 2)
        #expect(e.rack.channel(id) == nil)
        e.documentUndo.undo()
        #expect(p.tracks.elementsEqual(before, by: ===))
        #expect(e.rack.channel(id) != nil)
        e.documentUndo.redo()
        #expect(e.rack.channel(id) == nil)
    }
}
