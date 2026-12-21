import Foundation

/// Eine Auswahl bleibt auch bei umsortiertem Mixer an dieselbe Kanal-ID gebunden.
enum InstrumentChoice: Equatable {
    case external
    case existing(UUID)
    case new(PluginRef)

    var createsChannel: Bool { if case .new = self { return true }; return false }

    static func suggested(drums: Bool, channels: [InstrumentChannelData],
                          installed: [InstrumentRack.ComponentInfo]) -> Self {
        guard drums else { return .external }
        let eligible = channels.filter { $0.source.isInstrument && $0.instrument?.bypassed == false && $0.frozen != true }
        if let kit = eligible.first(where: { $0.instrument?.drumMap?.hasGroups == true }) { return .existing(kit.id) }
        func looksLikeKit(_ name: String) -> Bool {
            let lower = name.lowercased()
            return ["drum", "schlagzeug", "battery", "addictive drums"].contains { lower.contains($0) }
        }
        if let kit = eligible.first(where: { looksLikeKit($0.name) || looksLikeKit($0.instrument?.name ?? "") }) {
            return .existing(kit.id)
        }
        if let kit = installed.first(where: { looksLikeKit($0.ref.name) }) { return .new(kit.ref) }
        return .external
    }

    func title(_ rack: InstrumentRack, _ s: Str) -> String {
        switch self {
        case .external: return s.linearMIDIExternal
        case .existing(let id): return rack.channel(id)?.name ?? s.missingOutput
        case .new(let ref): return s.newInstrument + " · " + ref.name
        }
    }

    func available(_ rack: InstrumentRack, reserving stems: Int = 0) -> Bool {
        guard rack.channels.count + stems + (createsChannel ? 1 : 0) <= InstrumentRack.maxChannels else { return false }
        switch self {
        case .external: return true
        case .existing(let id): return rack.channel(id)?.source.isInstrument == true
        case .new(let ref): return rack.installedInstruments().contains { $0.id == ref.componentKey }
        }
    }

    func makeOutput(_ rack: InstrumentRack) -> TrackOutput? {
        guard available(rack) else { return nil }
        switch self {
        case .external: return .midi
        case .existing(let id): return .instrument(id)
        case .new(let ref):
            guard let id = rack.addChannel(name: ref.name) else { return nil }
            rack.setInstrument(ref, for: id)
            return .instrument(id)
        }
    }
}

extension SequencerEngine {
    func addRoutedTrack(linear: Bool, choice: InstrumentChoice, action: String) {
        guard linear ? linearMIDI.tracks.count < LinearMIDIState.maxTracks : canGrowTracks else {
            showTransportHint(strings.dropNoMoreTracks); return
        }
        guard let output = choice.makeOutput(rack) else { showTransportHint(strings.missingOutput); return }
        if linear {
            addLinearMIDITrackUndoable(actionName: action, output: output, ownsInstrument: choice.createsChannel)
        } else {
            _ = addTrackUndoable(kind: .step, actionName: action, ownsInstrument: choice.createsChannel) { _, t in
                t.output = output
            }
        }
    }
}
