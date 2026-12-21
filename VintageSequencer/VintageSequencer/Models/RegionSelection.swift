import Foundation
import AppKit
import Combine

/// Auswahl von Regionen auf linearen Spuren (v1.20.447, Plan kleine DAW Schritt 3). Eigenes Zustandsobjekt (CLAUDE.md
/// Prinzip 4): nur die Spuren und das Menü „Region“ beobachten es. Eine Auswahl liegt immer auf genau einer Spur, wie
/// die Befehle sie brauchen (Teilen, Verbinden, Wiederholen wirken je Spur). Klick ersetzt, ⇧- oder ⌘-Klick schaltet
/// eine Region dazu oder weg; ein Klick auf einer anderen Spur beginnt dort neu.
final class RegionSelectionState: ObservableObject {
    enum Kind: Equatable { case audio, midi }
    @Published private(set) var track: UUID?
    @Published private(set) var kind: Kind = .audio
    @Published private(set) var ids: Set<UUID> = []
    /// Laufender Zug einer Mehrfachauswahl (Vorschau der mitgezogenen Regionen).
    @Published var groupDrag: RegionGroupDrag? = nil
    /// Zwischenablage der Regionen und ihre Herkunftsspur.
    @Published var clipboard: RegionClipboard? = nil
    var clipboardSource: UUID? = nil

    func contains(_ id: UUID) -> Bool { ids.contains(id) }
    /// ⇧ oder ⌘ beim Klick: Auswahl ergänzen (Logic).
    static var extendKey: Bool { !NSEvent.modifierFlags.intersection([.shift, .command]).isEmpty }
    var isEmpty: Bool { ids.isEmpty }

    /// Klick auf eine Region; `extend` (⇧/⌘) schaltet sie auf derselben Spur hinzu bzw. weg.
    func click(_ id: UUID, track t: UUID, kind k: Kind, extend: Bool) {
        if extend, track == t, kind == k {
            if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
            if ids.isEmpty { track = nil }
        } else {
            set([id], track: t, kind: k)
        }
    }

    /// Auswahl wählen, ohne eine schon gewählte Region abzuwählen (Beginn einer Geste: eine Mehrfachauswahl bleibt).
    func ensure(_ id: UUID, track t: UUID, kind k: Kind) {
        if track == t, kind == k, ids.contains(id) { return }
        set([id], track: t, kind: k)
    }

    func set(_ new: [UUID], track t: UUID, kind k: Kind) {
        if kind != k { kind = k }
        if track != t { track = t }
        let s = Set(new)
        if ids != s { ids = s }
        if s.isEmpty { track = nil }
    }

    func clear() {
        if !ids.isEmpty { ids = [] }
        if track != nil { track = nil }
    }

    /// Auswahl auf die noch vorhandenen Regionen der Spur beschränken (nach Undo, Löschen, Laden).
    func prune(track t: UUID, existing: Set<UUID>) {
        guard track == t else { return }
        let s = ids.intersection(existing)
        if s != ids { ids = s }
        if s.isEmpty { track = nil }
    }
}

/// Region unter einem Rechtsklick: Ziel der Befehle im Kontextmenü (Codex 162-1).
struct RegionTarget: Equatable {
    let track: UUID
    let id: UUID
    let kind: RegionSelectionState.Kind
}

/// Wirksame Auswahl eines Befehls: Spur, Art und nur noch vorhandene Regionen.
struct RegionScope: Equatable {
    let track: UUID
    let kind: RegionSelectionState.Kind
    let ids: Set<UUID>
}

extension SequencerEngine {
    /// Wirksame Auswahl, ohne etwas zu ändern (auch im Ansichtsaufbau lesbar). Mit Ziel (Rechtsklick): die Auswahl, wenn
    /// sie das Ziel enthält, sonst nur das Ziel (wie Logic). Kennungen, die es nicht mehr gibt (Undo, Löschen), fallen
    /// weg; ohne die Spur gibt es keine Auswahl (Codex 162-5).
    func regionScope(target: RegionTarget? = nil) -> RegionScope? {
        let sel = regionSelection
        let track: UUID, kind: RegionSelectionState.Kind, ids: Set<UUID>
        if let t = target, !(sel.track == t.track && sel.kind == t.kind && sel.ids.contains(t.id)) {
            (track, kind, ids) = (t.track, t.kind, [t.id])
        } else if let tr = sel.track {
            (track, kind, ids) = (tr, sel.kind, sel.ids)
        } else { return nil }
        guard let existing = existingRegionIDs(track: track, kind: kind) else { return nil }
        let live = ids.intersection(existing)
        return live.isEmpty ? nil : RegionScope(track: track, kind: kind, ids: live)
    }

    /// Rechtsklick-Ziel als Auswahl übernehmen (wie `takeScope`, für Befehle ohne eigenes Ziel).
    func selectTarget(_ target: RegionTarget?) { _ = takeScope(target) }

    /// Auswahl für einen Befehl festlegen: wirksamer Bereich, auch als sichtbare Auswahl.
    private func takeScope(_ target: RegionTarget?) -> RegionScope? {
        guard let sc = regionScope(target: target) else { return nil }
        regionSelection.set(Array(sc.ids), track: sc.track, kind: sc.kind)
        return sc
    }

    /// Befehle des Menüs „Region“ auf der aktuellen Auswahl bzw. dem Rechtsklick-Ziel. Ergebnis wird neu ausgewählt.
    func splitSelectedRegions(target: RegionTarget? = nil) {
        guard let sc = takeScope(target) else { return }
        let at = editPositionPulse
        let made = sc.kind == .audio ? splitLinearRegions(sc.track, regions: sc.ids, atPulse: at)
                                     : splitLinearMIDIRegions(sc.track, regions: sc.ids, atPulse: at)
        if !made.isEmpty { regionSelection.set(made, track: sc.track, kind: sc.kind) }
    }

    func joinSelectedRegions(target: RegionTarget? = nil) {
        guard let sc = takeScope(target), sc.ids.count >= 2 else { return }
        let j = sc.kind == .audio ? joinLinearRegions(sc.track, regions: sc.ids) : joinLinearMIDIRegions(sc.track, regions: sc.ids)
        if let j { regionSelection.set([j], track: sc.track, kind: sc.kind) }
    }

    func repeatSelectedRegions(target: RegionTarget? = nil) {
        guard let sc = takeScope(target) else { return }
        let made = sc.kind == .audio ? repeatLinearRegions(sc.track, regions: sc.ids)
                                     : repeatLinearMIDIRegions(sc.track, regions: sc.ids)
        if !made.isEmpty { regionSelection.set(made, track: sc.track, kind: sc.kind) }
    }

    /// Entfernen; die Auswahl leert sich nur, wenn wirklich entfernt wurde (Codex 162-6). Liefert den Erfolg.
    @discardableResult
    func removeSelectedRegions(target: RegionTarget? = nil) -> Bool {
        guard let sc = takeScope(target) else { return false }
        let removed = sc.kind == .audio ? removeLinearRegions(sc.track, regions: sc.ids)
                                        : removeLinearMIDIRegions(sc.track, regions: sc.ids, actionName: strings.undoRemoveRegion)
        if removed { regionSelection.clear() }
        return removed
    }
}

// MARK: - Gemeinsames Ziehen und Zwischenablage (v1.20.450)

/// Kopierte Regionen einer Spurart, Lagen relativ zur frühesten (0).
enum RegionClipboard: Equatable {
    case audio([AudioRegionRef])
    case midi([MIDIRegion])
    var kind: RegionSelectionState.Kind { if case .audio = self { return .audio }; return .midi }
}

/// Laufender Zug einer Mehrfachauswahl: die gezogene Region zeigt ihre eigene Vorschau, die übrigen gewählten derselben
/// Spur verschieben sich um `pulses` mit.
struct RegionGroupDrag: Equatable {
    let track: UUID
    let dragger: UUID
    var pulses: Double
}

extension RegionSelectionState {
    /// Verschiebung einer gewählten Region während eines Gruppenzugs, auch der gezogenen selbst (Codex 164-4: alle zeigen
    /// denselben für die Auswahl zulässigen Versatz).
    func groupShift(_ id: UUID, track t: UUID) -> Double {
        guard let g = groupDrag, g.track == t, ids.contains(id) else { return 0 }
        return g.pulses
    }
    /// Läuft für diese Region gerade ein Gruppenzug? Dann gilt nur `groupShift`, nicht die eigene Vorschau.
    func inGroupDrag(_ id: UUID, track t: UUID) -> Bool {
        guard let g = groupDrag, g.track == t else { return false }
        return ids.contains(id)
    }
    /// Zieht die Region `id` gerade eine Mehrfachauswahl mit?
    func movesGroup(_ id: UUID, track t: UUID) -> Bool { track == t && ids.count > 1 && ids.contains(id) }
}

extension SequencerEngine {
    /// Für die wirksame Auswahl zulässiger Versatz in Pulsen (Audio: früheste ≥ 0; MIDI: ganze Ticks, früheste ≥ 0,
    /// späteste endet ≤ Höchstlage). nil, wenn sich nichts bewegen darf (Codex 164-5).
    func groupMoveRange() -> ClosedRange<Double>? {
        guard let sc = regionScope() else { return nil }
        switch sc.kind {
        case .audio:
            guard let regs = rack.channel(sc.track)?.audioLinear?.regions.filter({ sc.ids.contains($0.id) }),
                  let lo = regs.map(\.start).min(), let hi = regs.map(\.start).max() else { return nil }
            let up = AudioRegionRef.maxStartPulses - hi
            return up >= -lo ? -lo...up : nil
        case .midi:
            guard let regs = linearMIDITrack(sc.track)?.lane.regions.filter({ sc.ids.contains($0.id) }),
                  let lo = regs.map(\.start).min(), let hi = regs.map(\.end).max() else { return nil }
            let tpp = Double(MIDITime.ticksPerPulse)
            let a = -Double(lo) / tpp, b = Double(MIDITime.maxLinearTicks - hi) / tpp
            return b >= a ? a...b : nil
        }
    }

    /// Versatz eines Gruppenzugs auf den zulässigen Bereich (Vorschau und Schreiben gleich); 0 ohne Bereich, bei
    /// Nullzug und wenn die Grenze die Richtung umkehren würde (Codex 165: eine geladene Region hinter der Höchstlage
    /// darf einen Rechtszug nicht in einen Linkszug verwandeln).
    func clampedGroupMove(_ pulses: Double) -> Double {
        guard pulses.isFinite, pulses != 0, let r = groupMoveRange() else { return 0 }
        let c = min(max(pulses, r.lowerBound), r.upperBound)
        return c * pulses > 0 ? c : 0
    }

    /// Gewählte Regionen gemeinsam um `pulses` verschieben (ein Undo-Schritt), begrenzt wie `clampedGroupMove`. Liefert,
    /// ob sich etwas bewegt hat.
    @discardableResult
    func moveSelectedRegions(byPulses pulses: Double) -> Bool {
        guard let sc = regionScope() else { return false }
        let d = clampedGroupMove(pulses)
        guard d != 0 else { return false }
        switch sc.kind {
        case .audio:
            guard let old = rack.channel(sc.track)?.audioLinear?.regions else { return false }
            let new = old.map { r -> AudioRegionRef in var c = r; if sc.ids.contains(r.id) { c.start += d }; return c }
            guard new.allSatisfy(\.isValid) else { return false }
            setLinearRegionsUndoable(sc.track, new, actionName: strings.undoMoveRegion)
            return true
        case .midi:
            guard let t = linearMIDITrack(sc.track) else { return false }
            guard t.lane.regionsFree(for: self) else { showTransportHint(strings.midiTrackRecording); return false }
            let ticks = Int((d * Double(MIDITime.ticksPerPulse)).rounded())
            guard ticks != 0 else { return false }
            let new = t.lane.regions.map { r -> MIDIRegion in var c = r; if sc.ids.contains(r.id) { c.start += ticks }; return c }
            ModelWriter().apply(.setRegions(trackID: t.id, old: t.lane.regions, new: new, actionName: strings.undoRegionEdit),
                                to: t, undoManager: undoManager)
            return true
        }
    }

    /// Inhalt der Zwischenablage für die wirksame Auswahl (ohne sie zu setzen).
    private func clipboardForSelection() -> (RegionClipboard, UUID)? {
        guard let sc = regionScope() else { return nil }
        switch sc.kind {
        case .audio:
            guard let regs = rack.channel(sc.track)?.audioLinear?.regions.filter({ sc.ids.contains($0.id) }),
                  let lo = regs.map(\.start).min() else { return nil }
            return (.audio(regs.map { var c = $0; c.start -= lo; return c }), sc.track)
        case .midi:
            guard let regs = linearMIDITrack(sc.track)?.lane.regions.filter({ sc.ids.contains($0.id) }),
                  let lo = regs.map(\.start).min() else { return nil }
            return (.midi(regs.map { var c = $0; c.start -= lo; return c }), sc.track)
        }
    }

    /// Gewählte Regionen in die Zwischenablage (Lagen relativ zur frühesten).
    @discardableResult
    func copySelectedRegions() -> Bool {
        guard let (clip, src) = clipboardForSelection() else { return false }
        regionSelection.clipboard = clip
        regionSelection.clipboardSource = src
        return true
    }

    /// Ausschneiden: die Zwischenablage wechselt erst, wenn das Entfernen gelang (Codex 164-1: eine Aufnahmesperre darf
    /// die vorige Zwischenablage nicht ersetzen).
    func cutSelectedRegions() {
        guard let (clip, src) = clipboardForSelection() else { return }
        guard removeSelectedRegions() else { return }
        regionSelection.clipboard = clip
        regionSelection.clipboardSource = src
    }

    /// Spur für „Einsetzen“: das Rechtsklick-Ziel gleicher Art, sonst die wirksame Auswahl gleicher Art (nur vorhandene
    /// Regionen, Codex 164-3), sonst die Herkunftsspur, wenn es sie noch gibt.
    func pasteTarget(_ target: RegionTarget? = nil) -> UUID? {
        guard let clip = regionSelection.clipboard else { return nil }
        if let t = target {
            return t.kind == clip.kind && existingRegionIDs(track: t.track, kind: t.kind) != nil ? t.track : nil
        }
        if let sc = regionScope(), sc.kind == clip.kind { return sc.track }
        if let src = regionSelection.clipboardSource, existingRegionIDs(track: src, kind: clip.kind) != nil { return src }
        return nil
    }

    /// Zwischenablage an der Startposition einsetzen (neue Kennungen, ein Undo-Schritt); die Kopien sind danach gewählt.
    func pasteRegions(target: RegionTarget? = nil) {
        guard let clip = regionSelection.clipboard, let t = pasteTarget(target) else { return }
        let at = editPositionPulse
        switch clip {
        case .audio(let regs):
            guard let old = rack.channel(t)?.audioLinear?.regions else { return }
            guard old.count + regs.count <= LinearAudioSettings.maxRegions else { showTransportHint(strings.linearRegionLimitTake); return }
            let copies = regs.map { r -> AudioRegionRef in var c = r; c.id = UUID(); c.start = at + r.start; return c }
            guard copies.allSatisfy(\.isValid) else { return }
            setLinearRegionsUndoable(t, old + copies, actionName: strings.undoPasteRegions)
            regionSelection.set(copies.map(\.id), track: t, kind: .audio)
        case .midi(let regs):
            guard let track = linearMIDITrack(t) else { return }
            guard track.lane.regionsFree(for: self) else { showTransportHint(strings.midiTrackRecording); return }
            let base = Int((at * Double(MIDITime.ticksPerPulse)).rounded())
            guard (regs.map(\.end).max() ?? 0) + base <= MIDITime.maxLinearTicks else {
                showTransportHint(strings.linearMIDIBeyondEnd); return
            }
            guard track.lane.regions.count + regs.count <= MIDITime.maxRegionsPerLane else {
                showTransportHint(strings.midiLimitReached); return
            }
            let copies = regs.map { RegionOps.copy($0, by: base) }
            ModelWriter().apply(.setRegions(trackID: track.id, old: track.lane.regions, new: track.lane.regions + copies,
                                            actionName: strings.undoPasteRegions),
                                to: track, undoManager: undoManager)
            regionSelection.set(copies.map(\.id), track: t, kind: .midi)
        }
    }
}
