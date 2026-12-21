import Foundation
import Combine

// MARK: - Automation unter der Spur (Plan B2, v1.20.377)
//
// Automation gehört dem Mixerkanal. Im Arrangement steht sie unter der Spur, die diesen Kanal eindeutig spielt; alles
// andere (Busse, Aux, geteilte oder je Pattern wechselnde Kanäle) bleibt im Block am Ende. Reine Ableitung, nichts davon
// wird gespeichert oder erreicht den Snapshot.

struct AutomationOwners: Equatable {
    /// Pattern-Zeile (`TrackData.row`) → Kanal, dessen Automation unter ihr steht.
    var byRow: [UUID: UUID] = [:]
    /// Lineare Audiospuren, deren Kanal (= Zeilen-ID) die Automation unter sich trägt (v1.20.381).
    var linearAudio: Set<UUID> = []
    /// Lineare MIDI-Spur (Track-ID) → Kanal ihres Ausgangs (v1.20.381).
    var byLinearMIDI: [UUID: UUID] = [:]
    /// Kanäle im Restblock, in Rack-Reihenfolge.
    var rest: [UUID] = []

    /// Kanal unter einer Zeile: Schlüssel ist die Pattern-Zeile, der Kanal der linearen Audiospur oder die Track-ID der
    /// linearen MIDI-Spur.
    func channel(forKey key: UUID) -> UUID? {
        byRow[key] ?? (linearAudio.contains(key) ? key : nil) ?? byLinearMIDI[key]
    }
}

/// Beobachtbare Zuordnung (Codex 103-1/2): rechnet bei jeder Änderung von Song, Rack-Kanälen, Spurausgängen, linearen
/// Spuren und Struktur neu (gebündelt je Durchlauf der Hauptschleife) und veröffentlicht nur Änderungen. Kopf, Fläche,
/// Klappe und Kachelziel lesen alle denselben Stand.
final class AutomationPlacementState: ObservableObject {
    @Published private(set) var owners = AutomationOwners()
    private weak var engine: SequencerEngine?
    private var subs: Set<AnyCancellable> = []
    private var pending = false

    func bind(_ engine: SequencerEngine) {
        self.engine = engine
        subs = []
        let poke: () -> Void = { [weak self] in self?.schedule() }
        engine.songState.$song.sink { _ in poke() }.store(in: &subs)
        engine.songState.$arrangement.sink { _ in poke() }.store(in: &subs)
        // Nur Reihenfolge, Kennung und Art der Kanäle zählen (Architektur 12/2026 C4): Faderzüge, Pegel und Kurven
        // ändern die Zuordnung nicht und lösen keine Neuberechnung aus.
        engine.rack.$channels.map { $0.map { ChannelShape(id: $0.id, linear: $0.source.isAudioLinear) } }
            .removeDuplicates().sink { _ in poke() }.store(in: &subs)
        engine.linearMIDI.$tracks.sink { _ in poke() }.store(in: &subs)
        engine.objectWillChange.sink { _ in poke() }.store(in: &subs)
        refresh()
    }

    /// Nach der laufenden Änderung neu rechnen (die Meldungen kommen vor dem Schreiben).
    func schedule() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.async { [weak self] in
            self?.pending = false
            self?.refresh()
        }
    }

    func refresh() {
        guard let e = engine else { return }
        let now = e.automationOwners()
        if now != owners { owners = now }
    }
}

extension SequencerEngine {
    /// Zuordnung nach Codex 102: je sichtbarer Pattern-Zeile alle Spuren dieser Zeile in den Basispatterns der Abschnitte
    /// (auch dort, wo ein Clip sie überdeckt, damit ein Schnitt den Ort nicht verschiebt) und in den ausdrücklichen
    /// Regionsquellen dieser Zeile. Eindeutig ist eine Zeile nur mit genau einem vorhandenen Kanal und ohne externe
    /// MIDI-Spur; ein Kanal steht nur dann unter ihr, wenn ihn nichts anderes beansprucht (andere Zeile, lineare Spur).
    func automationOwners() -> AutomationOwners {
        let channelIDs = Set(rack.channels.map(\.id))
        var claims: [UUID: Int] = [:]
        var candidate: [UUID: UUID] = [:]
        if let a = arrangementModel {
            // Arrangement (Codex 118 §.404): keine Pattern-Zeilen. Die Basispatterns der Clips beanspruchen ihre Kanäle;
            // alles, was keine lineare Spur eindeutig trägt, steht einmal im Block unter der Pattern-Spur.
            var outputs: [UUID: Set<UUID>] = [:]
            for p in Set(a.clips.map(\.pattern)) where patterns.indices.contains(p) {
                for t in patterns[p].tracks {
                    if let ch = t.output.channelID, channelIDs.contains(ch) { outputs[t.row, default: []].insert(ch) }
                }
            }
            for chans in outputs.values { for id in chans { claims[id, default: 0] += 1 } }
        } else if !song.scenes.isEmpty {
            var outputs: [UUID: Set<TrackOutputClaim>] = [:]
            func collect(_ pattern: Int, row: UUID? = nil) {
                guard patterns.indices.contains(pattern) else { return }
                for t in patterns[pattern].tracks where row == nil || t.row == row {
                    let claim: TrackOutputClaim
                    if let ch = t.output.channelID { claim = channelIDs.contains(ch) ? .channel(ch) : .missing }
                    else { claim = .external }
                    outputs[t.row, default: []].insert(claim)
                }
            }
            for scene in song.scenes {
                collect(scene.pattern)
                for cell in scene.rows { for q in cell.sources { collect(q, row: cell.row) } }
            }
            for (row, set) in outputs {
                var chans = Set<UUID>()
                for c in set { if case .channel(let id) = c { chans.insert(id) } }
                for id in chans { claims[id, default: 0] += 1 }
                if set.count == 1, case .channel(let id)? = set.first { candidate[row] = id }
            }
        }
        // Lineare Spuren beanspruchen ihren Kanal ebenfalls; eindeutig beansprucht tragen sie die Automation selbst.
        for c in rack.channels where c.source.isAudioLinear { claims[c.id, default: 0] += 1 }
        for t in linearMIDI.tracks { if let ch = t.output.channelID { claims[ch, default: 0] += 1 } }

        var owners = AutomationOwners()
        for (row, ch) in candidate where claims[ch] == 1 { owners.byRow[row] = ch }
        for c in rack.channels where c.source.isAudioLinear && claims[c.id] == 1 { owners.linearAudio.insert(c.id) }
        for t in linearMIDI.tracks {
            if let ch = t.output.channelID, channelIDs.contains(ch), claims[ch] == 1 { owners.byLinearMIDI[t.id] = ch }
        }
        let placed = Set(owners.byRow.values).union(owners.linearAudio).union(owners.byLinearMIDI.values)
        owners.rest = rack.channels.map(\.id).filter { !placed.contains($0) }
        return owners
    }
}

extension SequencerEngine {
    /// Loop-Spur einer Arrangement-Zeile für ihren Kopf (15.12.2026): nur wenn alle Zellen der Zeile im Song genau diese
    /// eine Spur spielen (Codex 104-1). Spielt die Zeile mehrere Patterns, wären Stumm, Aufnahme und Eingang mehrdeutig —
    /// dann bleibt der einfache Kopf.
    func loopTrack(forRow row: UUID) -> TrackData? {
        let ids = Set(arrangementLayout().cells.flatMap { $0 }.filter { $0.row == row }.map(\.trackID))
        guard ids.count == 1, let id = ids.first, let t = track(withID: id), t.isAudioLoop else { return nil }
        return t
    }
}

private struct ChannelShape: Equatable { let id: UUID; let linear: Bool }

private enum TrackOutputClaim: Hashable {
    case channel(UUID), external, missing
}

extension SequencerEngine {
    /// Aufklappzustand zum Speichern (v1.20.381): nur Schlüssel, unter denen gerade ein Kanal steht (verwaiste fallen
    /// weg), sortiert für gleiche Dateien bei gleichem Stand.
    var automationOpenForSaving: [UUID] {
        let owners = automationOwners()
        return workspaceState.automationOpen.filter { owners.channel(forKey: $0) != nil }
            .sorted { $0.uuidString < $1.uuidString }
    }
}
