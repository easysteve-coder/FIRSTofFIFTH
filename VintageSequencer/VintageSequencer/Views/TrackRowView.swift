import SwiftUI
import Combine
import AppKit

// MARK: - TrackRowView

struct TrackRowView: View {
    @ObservedObject var track: TrackViewModel
    /// Spurfarbe, aufgelöst hier — diese View beobachtet das TrackViewModel, also folgt sie
    /// jeder Farbänderung sofort (v1.18.25).
    private var accentColor: Color { VintageTheme.color(for: track.data) }
    var trackIndex:   Int        = 0
    /// Spurzahl des Patterns (Menü: Verschieben/Löschen). Als Wert, weil die Zeile die Engine
    /// nicht beobachtet (v1.20.8).
    var trackCount:   Int        = 1
    var onRandomize:  (() -> Void)?
    var onClear:      (() -> Void)?
    var onDelete:     (() -> Void)?

    // Nur Aktionsziel, nicht beobachtet (EngineEnvironment.swift, v1.20.8).
    @Environment(\.sequencerEngine) private var engineRef
    private var engine: SequencerEngine {
        guard let engineRef else { fatalError("\\.sequencerEngine fehlt in der Umgebung (MainView setzt sie)") }
        return engineRef
    }
    @Environment(\.documentUndo) private var undoManager
    @AppStorage("appLanguage")    private var lang:           String = "en"
    @AppStorage("showTooltips")   private var showTooltips:   Bool   = true
    private var s: Str { Str(lang) }
    private func tip(_ t: String) -> String { showTooltips ? t : "" }
    // CC-Lane draw mode (nur für kind == .cc).
    // Step-Lane-Purify P1 (v1.10.0): cc1DrawMode/cc2DrawMode entfernt —
    // Step-Lanes haben keine CC-Knob-Reihen mehr.
    @State private var ccLaneDrawMode: Bool = false
    // Grid-Interaktionszustände: Rubber-Band, Step-Drag, Pitch-Drag, Handles, Auto-Scroll.
    // Gebündelt in StepGridCoordinator (E2.3a) als Vorstufe für StepGridView-Extraktion (E2.3b).
    @StateObject private var grid = StepGridCoordinator()

    // MARK: - Layout helpers

    /// Height of the step row — used by TrackHeaderView.
    private var stepRowHeight: CGFloat {
        max(90, CGFloat(engine.stepDisplaySize) + 12)
    }

    // MARK: - Context menu

    // Spurfarbe (Track-Farben-Slice v1.12.1, Palette 16 + Farbrad seit v1.18.25, Farbfeld-Fenster
    // seit v1.20.28). Schreibweg `ModelCommand.setTrackColor` + `ModelWriter` (Undo).

    /// Ein Eintrag öffnet das Farbfeld-Fenster (v1.20.28): ältere macOS zeigen in Menüs keine
    /// Farbkreise, nur „Farbe 1, 2 …“.
    @ViewBuilder
    private var trackColorSubmenu: some View {
        Button {
            TrackColorPalette.shared.open(for: track.data, undoManager: undoManager, s: s, engine: engine)
        } label: {
            Label {
                Text(s.trackColorMenu + " …")
            } icon: {
                Image(nsImage: TrackColorPanel.swatch(NSColor(accentColor), selected: false))
            }
        }
    }

    @ViewBuilder
    private var trackContextMenu: some View {
        Button(s.insertTrackBelow + " …") {
            NSMenu.popUpAtMouse {
                .of([ClosureMenuItem(title: s.addStepTrack, checked: false) { insertTrackBelow(kind: .step) },
                     ClosureMenuItem(title: s.addCCTrack, checked: false) { insertTrackBelow(kind: .cc) },
                     ClosureMenuItem(title: s.addMIDITrack, checked: false) { insertTrackBelow(kind: .midi) },
                     ClosureMenuItem(title: s.addAudioLoopTrack, checked: false) {
                         engine.addAudioLoopTrackUndoable(actionName: s.undoAddTrack)
                     }.with(enabled: engine.rack.canAddChannel)])
            }
        }

        if !track.data.isAudioLoop {
            Button(s.trackOutputMenu + " …") {
                NSMenu.popUpAtMouse {
                    TrackOutputMenu.makeMenu(track: track, directory: engine.rack.directory, engine: engine, s: s) {
                        UserDefaults.standard.set(true, forKey: "showMixer")
                    }
                }
            }
        }
        if track.data.isAudioLoop, let id = track.data.instrumentID {
            PedalMenuItems(engine: engine, channel: id, s: s)
            Divider()
            // Aufnahme löschen (Stephan, v1.20.39): wie CLR, auch im Rechtsklick; mit ⌘Z zurück.
            Button(role: .destructive) {
                engine.clearAudioLoopUndoable(id, actionName: s.undoLoopClear)
            } label: {
                Label(s.loopDeleteRecording, systemImage: "trash")
            }
            .disabled(engine.rack.loopMaterial(id) == nil || engine.rack.loopCore(for: id)?.isQuiescent != true)
        }

        if !track.data.isAudioLoop, track.lane.kind == .step {
            // Markieren (v1.20.17): alle Steps, z. B. um sie mit ⌘I auf eine Tonhöhe zu setzen.
            Button {
                grid.selectAll()
            } label: {
                Label(s.selectAllStepsMenu, systemImage: "checkmark.rectangle.stack")
            }
            Button {
                grid.showMultiEdit = true
            } label: {
                Label(s.editSelectedStepsMenu, systemImage: "slider.horizontal.3")
            }
            .disabled(grid.selectedSteps.isEmpty)
            // Transponieren mit zwei Klicks (v1.20.225): markierte Steps, sonst alle.
            TransposeMenu(track: track.data, indices: grid.selectedSteps.isEmpty ? nil : Array(grid.selectedSteps).sorted(),
                          engine: engine, s: s)
            Divider()
        }

        if !track.data.isAudioLoop, track.lane.kind == .step {
            Toggle(isOn: Binding(
                get: { track.isDrum },
                set: { on in
                    ModelWriter().apply(.setDrumMode(trackID: track.id, old: track.isDrum, new: on),
                                        to: track.data, undoManager: engine.undoManager)
                })) {
                Label(s.drumTrackMenu, systemImage: "circle.grid.2x2")
            }
        }

        Button {
            engine.duplicateTrackUndoable(at: trackIndex, actionName: s.undoDuplicateTrack)
        } label: {
            Label(s.duplicateTrack, systemImage: "plus.square.on.square")
        }

        // Zeile verschieben und einklappen (v1.17.3) — gilt in allen Patterns.
        Button {
            engine.moveTrackUndoable(from: trackIndex, to: trackIndex - 1, actionName: s.undoMoveTrack)
        } label: {
            Label(s.moveTrackUp, systemImage: "arrow.up")
        }
        .disabled(trackIndex == 0)
        Button {
            engine.moveTrackUndoable(from: trackIndex, to: trackIndex + 1, actionName: s.undoMoveTrack)
        } label: {
            Label(s.moveTrackDown, systemImage: "arrow.down")
        }
        .disabled(isLastTrack)
        Button {
            let c = track.data.isCollapsed
            engine.setTrackCollapsedUndoable(at: trackIndex, !c, actionName: c ? s.expandTrack : s.collapseTrack)
        } label: {
            Label(track.data.isCollapsed ? s.expandTrack : s.collapseTrack,
                  systemImage: track.data.isCollapsed ? "chevron.down" : "chevron.right")
        }

        Divider()

        trackColorSubmenu

        Divider()

        Button(role: .destructive) {
            engine.removeTrackUndoable(at: trackIndex, actionName: s.undoDeleteTrack)
        } label: {
            Label(s.deleteTrack, systemImage: "trash")
        }
    }

    private func insertTrackBelow(kind: LaneKind) {
        engine.insertTrackUndoable(after: trackIndex, kind: kind, actionName: s.undoInsertTrack)
    }

    // MARK: - Body

    var body: some View {
        Group {
            if track.data.isCollapsed {
                // Eingeklappt (v1.17.3): schmale Leiste, die Spur spielt weiter.
                CollapsedTrackRow(track: track, accentColor: accentColor,
                                  trackIndex: trackIndex) { trackContextMenu }
            } else if track.data.isAudioLoop {
                // Audio-Loop-Spur (v1.15.0): eigener Kopf und Wellenform statt Steps.
                AudioLoopRowView(track: track, rack: engine.rack, accentColor: accentColor,
                                 height: stepRowHeight,
                                 edge: { rowEdge }) { trackContextMenu }
            } else {
                stepRow
            }
        }

    }

    private var rowEdge: TrackRowEdge {
        TrackRowEdge(trackID: track.id, trackIndex: trackIndex, collapsed: false,
                     accentColor: accentColor, s: s, tip: tip)
    }

    @ViewBuilder
    private var stepRow: some View {
        #if DEBUG
        let _ = BodyRunCounter.shared.count("TrackRow")
        #endif
        HStack(spacing: 0) {

            // ── LEFT: fixed column — kind-dispatched via TrackSideHeaderView.
            TrackSideHeaderView(
                track:            track,
                accentColor:      accentColor,
                stepRowHeight:    stepRowHeight,
                ccLaneDrawMode:   $ccLaneDrawMode,
                onRandomize:      onRandomize,
                onClear:          onClear,
                onDelete:         onDelete,
                headerContextMenu: { AnyView(trackContextMenu) }
            )
            .frame(width: VintageTheme.trackHeaderWidth)
            // Klick in den Spurkopf hebt im Mixer den Kanal hervor, den die Spur spielt.
            .simultaneousGesture(TapGesture().onEnded {
                grid.touchSelection()
                engine.rack.highlightedChannel = track.instrumentID.flatMap { engine.rack.channel($0)?.id }
            })

            // Thin separator — Amber-Farbe übernommen aus ehem. BPMGridView-Null-Linie.
            // BPMGridView wurde als globales Overlay entfernt (Pinch-Zoom-Fix);
            // dieser Layout-Separator ist jetzt die einzige Grenzlinie Header ↔ Step-Bereich.
            Rectangle()
                .fill(Color(red: 0.55, green: 0.42, blue: 0.20).opacity(0.55))
                .frame(width: 1)

            // ── RIGHT: step grid VStack — ruhige, versenkte Rasterfläche (GUI-01) ──
            VStack(spacing: 0) {

                // Markierung: Hinweis in der Statusleiste, Befehle in `StepSelectionCommands`
                // (v1.20.17; vorher Aktionsleiste über den Steps).

                // ── Lane body — lane-kind-dispatched via LaneBodyView (Lane Slice 4) ──
                // Track-Rahmen bleibt kind-neutral; der konkrete Body-View wird in
                // LaneBodyView per `switch track.lane.kind` ausgewählt. Für den heute
                // einzigen Case (`.step`) ist das StepGridView.
                LaneBodyView(
                    track:          track,
                    grid:           grid,
                    accentColor:    accentColor,
                    trackIndex:     trackIndex,
                    ccLaneDrawMode: $ccLaneDrawMode
                )
            }
            .background(GridWellSurface())
            // Eigenes Fenster statt Sheet (v1.20.225, Stephan): kommt nach vorn wie die Einstellungen, verschiebbar.
            .onValueChange(of: grid.showMultiEdit) { show in
                guard show else { return }
                grid.showMultiEdit = false
                let indices = Array(grid.selectedSteps).sorted()
                guard !indices.isEmpty else { return }
                MultiStepEditWindow.shared.open(track: track, indices: indices, accentColor: accentColor, engine: engine,
                                                onClosed: { [weak grid] in grid?.selectedSteps = [] })
            }
            .onDisappear { MultiStepEditWindow.shared.closeIfEditing(track.data) }

            // Rechter Rand (v1.17.3): Einklappen und Ziehgriff, gleiche Breite für alle Arten.
            rowEdge
        }
        .onAppear { grid.connectSelection(engine.stepSelection, track: track) }
        // Wird die Spur kürzer, fallen nicht mehr vorhandene Steps aus der Markierung.
        .onValueChange(of: track.lane.stepCount) { count in
            let valid = grid.selectedSteps.filter { $0 < count }
            if valid.count != grid.selectedSteps.count { grid.selectedSteps = valid }
        }
        // GUI-01: gleicher Modulrahmen für Step- und CC-Spuren — gebürstetes dunkles Metall.
        .background(MetalSurface(tone: .darkMetal))
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(Color.black.opacity(0.65), lineWidth: 1)
        )
        // Berührte Spur (Ziel von ⌘A) mit Rahmen in der Markierungsfarbe (v1.20.17).
        .overlay(LaneFocusRing(focus: engine.stepSelection.laneFocus, trackID: track.id))
        // Arch-Slice-3: .onChange(of: engine.activeSelectionTrack) entfernt.
        // Das Löschen der Selektion auf nicht-aktiven Tracks übernimmt jetzt
        // StepGridCoordinator.connectInteractionController via Combine:
        // Wenn IC einen RubberBandUpdate für eine andere Track-ID publiziert,
        // löscht der Koordinator selbstständig seine selectedSteps.
        // engine.activeSelectionTrack ist ebenfalls entfernt (SequencerEngine).
    }
}

// EdgeAutoScroller   — extracted to EdgeAutoScroller.swift   (E2.4)
// CornerDotHandle    — extracted to CornerDotHandle.swift    (E2.4)
// HandleNSView       — extracted to CornerDotHandle.swift    (E2.4)

// MARK: - Vergleichsgrenze (v1.20.8, Codex GUI-P04)

/// `MainView` baut die Zeilen bei jedem Engine-Signal neu; ohne diese Grenze liefe jeder
/// Zeilen-Body mit (Closures sind nicht vergleichbar). Eigene Abhängigkeiten der Zeile
/// (TrackViewModel, Koordinator, Umgebungswerte) wirken unabhängig davon.
///
/// Verglichen: Identität des ViewModels, Position und der Menüzustand, der von der Spurzahl
/// abhängt (letzte Spur → nicht nach unten verschiebbar). Auch die einzige Spur ist seit v1.20.439
/// löschbar. Die Spurzahl selbst zählt nicht: sonst liefen beim Anhängen alle Zeilen neu.
/// Die Closures fangen nur Track und Position ein und sind bei gleichen Werten gleichwertig.
extension TrackRowView: Equatable {
    var isLastTrack: Bool { trackIndex >= trackCount - 1 }
    static func == (lhs: TrackRowView, rhs: TrackRowView) -> Bool {
        lhs.track === rhs.track &&
        lhs.trackIndex == rhs.trackIndex &&
        lhs.isLastTrack == rhs.isLastTrack
    }
}
