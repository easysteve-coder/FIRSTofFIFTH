import Foundation

extension SequencerEngine {
    func setChannelOutputUndoable(_ bus: UUID?, for id: UUID) {
        guard let source = rack.channel(id), source.out != bus, !source.source.isBus else { return }
        guard withQuiescentTransport(rearmExternal: true, { rack.setChannelOutput(bus, for: id) }) else {
            showTransportHint(strings.channelOutputStop)
            return
        }
        guard rack.channel(id)?.out == bus else { showTransportHint(strings.channelOutputFailed); return }
        guard let um = undoManager else { return }
        registerReversibleUndo(um: um, target: self, actionName: strings.channelOutput, tag: .quiet,
                               forward: { $0.rack.setChannelOutput(bus, for: id) },
                               backward: { [old = source.out] in $0.rack.setChannelOutput(old, for: id) })
    }

    private struct RemovedBus {
        let data: InstrumentChannelData
        let index: Int
        let outputs: [UUID]
        let sends: [(UUID, Int, ChannelSend)]

        init?(_ rack: InstrumentRack, id: UUID) {
            guard let index = rack.channels.firstIndex(where: { $0.id == id && $0.source.isBus }) else { return nil }
            rack.captureStates()
            self.index = index
            data = rack.channels[index]
            outputs = rack.channels.filter { $0.out == id }.map(\.id)
            sends = rack.channels.compactMap { c in
                guard let i = c.sends.firstIndex(where: { $0.bus == id }) else { return nil }
                return (c.id, i, c.sends[i])
            }
            rack.removeChannel(id)
        }

        func restore(_ rack: InstrumentRack) {
            rack.restoreBus(data, at: index)
            for id in outputs { rack.setChannelOutput(data.id, for: id) }
            for (id, slot, send) in sends {
                guard var current = rack.channel(id)?.sends else { continue }
                current.insert(send, at: min(slot, current.count))
                rack.setSends(current, for: id)
            }
        }
    }

    func removeBusUndoable(_ id: UUID) {
        var removed: RemovedBus?
        guard withQuiescentTransport(rearmExternal: true, { removed = RemovedBus(rack, id: id) }) else {
            showTransportHint(strings.channelOutputStop)
            return
        }
        guard removed != nil, let um = undoManager else { return }
        registerReversibleUndo(um: um, target: self, actionName: strings.rackRemoveChannel, tag: .quiet,
                               forward: { removed = RemovedBus($0.rack, id: id) },
                               backward: { removed?.restore($0.rack) })
    }
}
