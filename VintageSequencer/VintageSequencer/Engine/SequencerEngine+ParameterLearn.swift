import Foundation

// MARK: - Learn für CC-Ziele (v1.20.108)
//
// Die Engine verbindet Sitzung (`ParameterLearn`), Rack (Plug-ins des Kanals) und Schreibweg
// (`ModelWriter .setCCLaneParameter` mit Projekt-Undo). Vertrag in ENGINEERING „CC-Learn“.

extension SequencerEngine {

    /// Learn ein/aus für die CC-Spur `trackID` (gleiche Spur: Abbruch).
    func toggleParameterLearn(trackID: UUID) {
        if parameterLearn.trackID == trackID { parameterLearn.cancel(); return }
        guard let td = track(withID: trackID), td.lane.kind == .cc, let channel = td.instrumentID else { return }
        let sources = rack.learnSources(channel)
        guard !sources.isEmpty else { showTransportHint(strings.ccLearnNoPlugins); return }
        // Ziele, die FoF selbst schreibt: alle CC-Spuren dieses Kanals.
        var exclude: [(String, UInt64)] = []
        for p in patterns {
            for t in p.tracks where t.lane.kind == .cc && t.instrumentID == channel {
                if let ref = t.lane.ccParameter, let src = rack.parameterSource(of: ref, in: channel) {
                    exclude.append((src.id, ref.address))
                }
            }
        }
        if !rack.anyEditorOpen(channel) { rack.openInstrumentEditor(channel) }
        let document = documentEpoch
        let units = sources.map(\.unit)
        parameterLearn.start(track: trackID, channel: channel, sources: sources, exclude: exclude,
                             learned: { [weak self] id, ref in
                                 // Gleiches Dokument, gleicher Kanal, gleiche Plug-ins wie beim Start (R29-12).
                                 guard let self, self.documentEpoch == document, self.track(withID: id)?.instrumentID == channel,
                                       self.rack.learnSources(channel).map(\.unit) == units else { return }
                                 self.applyLearnedParameter(ref, to: id)
                             },
                             ended: { [weak self] ok in if !ok { self?.showTransportHint(self?.strings.ccLearnCancelled ?? "", beep: false) } })
        showTransportHint(strings.ccLearnStart, beep: false)
    }

    func applyLearnedParameter(_ ref: ParameterRef, to trackID: UUID) {
        guard let td = track(withID: trackID) else { return }
        let old = td.lane.ccParameter
        guard old != ref else { showTransportHint(strings.ccLearned(ref.name), beep: false); return }
        ModelWriter().apply(.setCCLaneParameter(trackID: trackID, old: old, new: ref), to: td, undoManager: documentUndo)
        showTransportHint(strings.ccLearned(ref.name), beep: false)
    }

    func parameterLearnStructureDidChange() {
        parameterLearn.structureDidChange(trackAlive: { [weak self] in self?.track(withID: $0) != nil },
                                          channelOf: { [weak self] in self?.track(withID: $0)?.instrumentID },
                                          units: { [weak self] in self?.rack.learnSources($0).map(\.unit) ?? [] })
    }
}
