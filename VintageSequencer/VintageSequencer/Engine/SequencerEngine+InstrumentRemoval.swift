import Foundation

extension SequencerEngine {
    /// Main, Lebensdauer eines Strukturbefehls. Nur tatsächlich entfernte Ausgänge
    /// prüfen, niemals verwaiste oder gerade erst angelegte Kanäle einsammeln.
    final class InstrumentRemoval {
        // Beim Rückgängigmachen einer Neuanlage gehört nur der damals erzeugte Kanal zum Befehl.
        var createdChannel: UUID?
        private var candidates = Set<UUID>()
        private var protected = Set<UUID>()
        private var taken: [(index: Int, data: InstrumentChannelData)] = []
        var count: Int { taken.count }

        func prepare(_ e: SequencerEngine, tracks: [TrackData]) {
            candidates = createdChannel.map { Set([$0]) } ?? Set(tracks.compactMap {
                guard case .instrument(let id) = $0.output else { return nil }
                return id
            })
            // Der Spureingriff selbst kann einen Freeze ungültig machen.
            protected.formUnion(candidates.filter { isFrozen(e.rack, $0) })
        }

        private func isFrozen(_ rack: InstrumentRack, _ id: UUID) -> Bool {
            rack.isFrozen(id) || rack.channel(id)?.frozen == true || rack.freezeProgress[id] != nil
        }

        func take(_ e: SequencerEngine, mixer: UUID? = nil) {
            guard taken.isEmpty else { return }
            let rack = e.rack
            let ids = mixer.map { Set([$0]) } ?? candidates
            guard !ids.isEmpty else { return }
            var remaining = Set<UUID>()
            if mixer == nil {
                for p in e.patterns { remaining.formUnion(p.tracks.compactMap(\.instrumentID)) }
                remaining.formUnion(e.linearMIDI.tracks.compactMap(\.instrumentID))
            }
            // Von hinten entnehmen, damit die ursprünglichen Mixerplätze gültig bleiben.
            for c in rack.channels.reversed() where ids.contains(c.id) && c.source.isInstrument {
                let id = c.id
                guard !remaining.contains(id), !protected.contains(id), !isFrozen(rack, id),
                      !rack.channels.contains(where: {
                          $0.auxInput?.channel == id || $0.feeds(id) || $0.automation.contains { $0.target.sendBus == id }
                      }) else {
                    e.showTransportHint(e.strings.instrumentRetained(c.name), beep: false)
                    continue
                }
                rack.captureStates(only: id)
                guard let index = rack.channels.firstIndex(where: { $0.id == id }) else { continue }
                taken.append((index, rack.channels[index]))
                rack.removeChannel(id, preserveTrackOutputs: true)
            }
        }

        @discardableResult
        func restore(_ e: SequencerEngine) -> Bool {
            guard e.rack.channels.count + count <= InstrumentRack.maxChannels,
                  taken.allSatisfy({ e.rack.channel($0.data.id) == nil }) else {
                e.showTransportHint(e.strings.mixerAuxRackFull)
                return false
            }
            for item in taken.reversed() { e.rack.restoreInstrument(item.data, at: item.index) }
            taken.removeAll()
            return true
        }
    }

    /// Wie bei linearMIDIChanged: ein bereits vorbereiteter externer Start
    /// braucht die neue Belegung. Ein zeitgleicher Start übernimmt sie auf Main.
    func refreshInstrumentStart() {
        guard clockMode == .external, !isPlaying else { return }
        republishOnTakeOver = true
        armExternalStart()
    }

    func removeMixerChannelUndoable(_ id: UUID) {
        guard rack.channel(id)?.source.isInstrument == true else { rack.removeChannel(id); return }
        let removal = InstrumentRemoval()
        removal.take(self, mixer: id)
        guard removal.count > 0 else { return }
        refreshInstrumentStart()
        guard let um = undoManager else { return }
        registerReversibleUndo(um: um, target: self, actionName: strings.rackRemoveChannel,
                               forward: { removal.take($0, mixer: id); $0.refreshInstrumentStart() },
                               backward: { if removal.restore($0) { $0.refreshInstrumentStart() } })
    }
}
