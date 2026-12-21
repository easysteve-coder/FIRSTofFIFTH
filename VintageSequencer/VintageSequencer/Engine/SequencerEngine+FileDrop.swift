import Foundation
import UniformTypeIdentifiers

// MARK: - Dateien hineinziehen (v1.20.319)
//
// Stephan: „kann man Audio und MIDI-Dateien auf FoF ziehen zum Einfügen/Importieren?“ Audiodateien auf eine lineare
// Audiospur, MIDI-Dateien auf eine lineare MIDI-Spur — an die Stelle unter dem Zeiger (auf die Sechzehntel gerastet);
// mehrere Dateien liegen hintereinander. Unter die letzte Spur gezogen entsteht je Datei eine neue Spur (MIDI: je
// Spur der Datei mit Noten). Schreibwege wie beim Import über das Menü: Audio über `importLinearAudio` (ein
// Undo-Schritt je Ablegen und Spur), MIDI über `ModelCommand.setRegions`; neue Spuren mit ihrem Anlege-Undo.

enum DroppedFileKind: Equatable {
    case audio, midi, other

    static func of(_ url: URL) -> DroppedFileKind {
        let ext = url.pathExtension.lowercased()
        if ["mid", "midi", "smf", "kar"].contains(ext) { return .midi }
        guard let t = UTType(filenameExtension: ext) else { return .other }
        if t.conforms(to: .midi) { return .midi }        // MIDI zählt bei UTType auch als Audio: zuerst prüfen
        return t.conforms(to: .audio) ? .audio : .other
    }
}

extension SequencerEngine {

    /// Rasterung beim Ablegen: Sechzehntel.
    static func dropPulse(_ raw: Double) -> Double {
        let q = Double(MIDITime.pulsesPerQuarter / 4)
        return max(0, (raw / q).rounded() * q)
    }

    private var dropStrings: Str { Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en") }

    /// Ablegen gilt nur im Projekt, in dem losgelassen wurde (Codex R74-09): die URLs kommen verzögert an.
    private func dropStillValid(_ document: UInt64?) -> Bool { document == nil || document == rack.linear.document }

    /// Audiodateien auf eine lineare Audiospur; anderes wird mit Hinweis übergangen.
    func dropFiles(_ urls: [URL], onAudioTrack id: UUID, atPulse: Double, document: UInt64? = nil) {
        guard dropStillValid(document) else { return }
        let audio = urls.filter { DroppedFileKind.of($0) == .audio }
        if audio.count < urls.count { showTransportHint(dropStrings.dropOnlyAudio) }
        importLinearAudio(audio, into: id, atPulse: Self.dropPulse(atPulse))
    }

    /// MIDI-Dateien auf eine lineare MIDI-Spur: je Datei eine Region (alle Spuren der Datei zusammen).
    func dropFiles(_ urls: [URL], onMIDITrack id: UUID, atPulse: Double, document: UInt64? = nil) {
        guard dropStillValid(document) else { return }
        let s = dropStrings
        let midi = urls.filter { DroppedFileKind.of($0) == .midi }
        if midi.count < urls.count { showTransportHint(s.dropOnlyMIDI) }
        guard !midi.isEmpty, let t = linearMIDITrack(id) else { return }
        guard t.lane.regionsFree(for: self) else { showTransportHint(s.midiTrackRecording); return }
        var tick = Int(Self.dropPulse(atPulse)) * MIDITime.ticksPerPulse
        var regions = t.lane.regions
        var failed = false
        for url in midi {
            guard let c = try? MIDIFileReader.read(url) else { failed = true; continue }
            let notes = c.tracks.flatMap(\.notes).sorted { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
            guard let r = Self.midiRegion(notes, length: c.lengthTicks, at: tick,
                                          name: url.deletingPathExtension().lastPathComponent) else { failed = true; continue }
            regions.append(r)
            tick = r.end
        }
        if failed { showTransportHint(s.dropMIDIFailed) }
        guard regions.count != t.lane.regions.count else { return }
        guard regions.count <= MIDITime.maxRegionsPerLane else { showTransportHint(s.midiLimitReached); return }
        ModelWriter().apply(.setRegions(trackID: t.id, old: t.lane.regions, new: regions, actionName: s.undoDropFiles),
                            to: t, undoManager: undoManager)
    }

    /// Unter die letzte Spur gezogen: je Audiodatei eine neue lineare Audiospur, je MIDI-Spur mit Noten eine neue
    /// lineare MIDI-Spur, alle an derselben Stelle. Audio: Spur und Region entstehen nach dem Umrechnen in einem
    /// Undo-Schritt (R74-08).
    func dropFilesAsNewTracks(_ urls: [URL], atPulse: Double, document: UInt64? = nil, audioDone: ((UUID?) -> Void)? = nil) {
        guard dropStillValid(document) else { return }
        let doc = document ?? rack.linear.document
        let s = dropStrings
        let pulse = Self.dropPulse(atPulse)
        var skipped = false
        for url in urls {
            let name = String(url.deletingPathExtension().lastPathComponent.prefix(40))
            switch DroppedFileKind.of(url) {
            case .audio:
                guard rack.canAddChannel else { showTransportHint(s.dropNoMoreTracks); return }
                importLinearAudioAsNewTrack(url, atPulse: pulse, name: name, document: doc, done: audioDone)
            case .midi:
                guard let c = try? MIDIFileReader.read(url), !c.tracks.isEmpty else { showTransportHint(s.dropMIDIFailed); continue }
                let tick = Int(pulse) * MIDITime.ticksPerPulse
                let um = undoManager
                um?.beginUndoGrouping()
                defer { um?.setActionName(s.undoDropFiles); um?.endUndoGrouping() }
                for (i, tr) in c.tracks.enumerated() {
                    let trackName = c.tracks.count > 1 ? String((tr.name ?? "\(name) \(i + 1)").prefix(40)) : name
                    guard let r = Self.midiRegion(tr.notes, length: c.lengthTicks, at: tick, name: trackName) else {
                        showTransportHint(s.dropMIDIFailed); continue
                    }
                    guard let t = addLinearMIDITrackUndoable(actionName: s.undoDropFiles) else {
                        showTransportHint(s.dropNoMoreTracks); return
                    }
                    t.name = trackName
                    ModelWriter().apply(.setRegions(trackID: t.id, old: t.lane.regions, new: [r], actionName: s.undoDropFiles),
                                        to: t, undoManager: um)
                }
            case .other:
                skipped = true
            }
        }
        if skipped { showTransportHint(s.dropUnknownFile) }
    }

    /// Region aus Noten ab Dateianfang: Länge auf ganze 4/4-Takte aufgerundet (mindestens einer). nil, wenn sie die
    /// Grenzen der linearen Spur sprengt (Notenzahl, Ende).
    static func midiRegion(_ notes: [MIDINote], length: Int, at tick: Int, name: String) -> MIDIRegion? {
        guard !notes.isEmpty, notes.count <= MIDITime.maxNotesPerRegion else { return nil }
        let bar = MIDITime.ticksPerQuarter * 4
        let end = max(length, notes.map(\.end).max() ?? 0)
        let len = max(bar, (end + bar - 1) / bar * bar)
        guard tick >= 0, tick + len <= MIDITime.maxLinearTicks else { return nil }
        return MIDIRegion(name: name, start: tick, length: len, notes: notes)
    }
}
