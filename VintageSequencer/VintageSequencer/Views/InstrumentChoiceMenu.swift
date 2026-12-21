import AppKit

enum InstrumentChoiceMenu {
    static func items(_ rack: InstrumentRack, _ s: Str, selected: InstrumentChoice? = nil,
                      choose: @escaping (InstrumentChoice) -> Void) -> [NSMenuItem] {
        let instruments = rack.installedInstruments()
        let byMaker = Dictionary(grouping: instruments, by: \.manufacturer)
        let new = NSMenuItem(title: s.newInstrument, action: nil, keyEquivalent: "")
        new.submenu = .of(byMaker.keys.sorted().map { maker in
            let parent = NSMenuItem(title: maker.isEmpty ? s.otherMaker : maker, action: nil, keyEquivalent: "")
            parent.submenu = .of((byMaker[maker] ?? []).map { info in
                ClosureMenuItem(title: info.ref.name, checked: selected == .new(info.ref)) { choose(.new(info.ref)) }
            })
            return parent
        })
        new.isEnabled = rack.canAddChannel && !instruments.isEmpty
        var result: [NSMenuItem] = rack.channels.filter { $0.source.isInstrument }.map { c in
            ClosureMenuItem(title: c.name, checked: selected == .existing(c.id)) { choose(.existing(c.id)) }
        }
        if !result.isEmpty { result.append(.separator()) }
        result.append(new)
        result.append(ClosureMenuItem(title: s.linearMIDIExternal, checked: selected == .external) { choose(.external) })
        return result
    }

    static func addTrack(_ engine: SequencerEngine, _ s: Str, linear: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: linear ? s.addLinearMIDITrack : s.addStepTrack, action: nil, keyEquivalent: "")
        let document = engine.documentEpoch
        item.submenu = .of(items(engine.rack, s) { choice in
            guard document == engine.documentEpoch else { return }
            engine.addRoutedTrack(linear: linear, choice: choice, action: s.undoAddTrack)
        })
        return item.with(image: linear ? "pianokeys.inverse" : "square.grid.3x2",
                         enabled: linear ? engine.linearMIDI.tracks.count < LinearMIDIState.maxTracks : engine.canGrowTracks)
    }
}
