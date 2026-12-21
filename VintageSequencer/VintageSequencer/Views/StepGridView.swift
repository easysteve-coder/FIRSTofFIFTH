import SwiftUI
import AppKit

// MARK: - StepGridView

/// Scrollbarer Step-Grid-Bereich einer Track-Lane.
///
/// Enthält:
///   - Tastenreihe als eine Zeichnung (`StepRowCanvas`, v1.20.14), laufender Step darüber
///   - eine Lane-Geste für Klick, Pitch-/Velocity-Drag, Step-Swap und Rubber-Band
///   - CornerHandlesView (Ratio- + Step-Count-Handle)
///   - (ehem. TrackCCKnobSectionView — mit Step-Lane-Purify P1 entfernt)
///   - RubberBandOverlayView (sichtbares Auswahlrechteck)
///   - Rubber-Band-Drag-Geste auf dem ZStack
///   - Edge-Auto-Scroll-Logik
///   - StretchHandleView (rechts, außerhalb des scrollbaren Inhalts)
///
/// **State-Zugriff:** Alle transienten Drag-/Selektion-Zustände kommen
/// über `@ObservedObject var grid: StepGridCoordinator` vom Parent.
/// Der Parent (`TrackRowView`) hält die Lifetime via `@StateObject`.
///
/// **Engine-Zugriff:** Über `@EnvironmentObject` — kein Durchreichen als Parameter.
///
/// **Arch-Slice-3 — RubberBand-Migration:**
/// Der Rubber-Band-Pfad läuft vollständig über `InteractionController`:
///   - `.onChanged` startet via `beginRubberBand` oder aktualisiert via `updateRubberBand`.
///   - `.onEnded` committet via `commitRubberBand`.
///   - Step-Button-Gesten canceln via `cancelRubberBand`.
///   - Overlay-Koordinaten kommen aus `grid.rubberAnchorContentX` / `rubberCurrentContentX`
///     (beide Content-Space, kein gemischter Koordinatenraum mehr).
///   - Scroll-Sync läuft intern in IC via Combine-Subscription auf hScrollOffset.
///   - `updateRubberSelection()` und `connectScrollState()` entfernt.
///   - `engine.activeSelectionTrack` nicht mehr gesetzt (Arch-Slice-3).
///
/// Extracted from `TrackRowView` as part of E2 (TrackRowView decomposition, step E2.3b).
struct StepGridView: View {

    @ObservedObject var track: TrackViewModel
    @ObservedObject var grid:  StepGridCoordinator
    var accentColor:    Color
    var trackIndex:     Int

    // Nur Aktionsziel, nicht beobachtet (EngineEnvironment.swift, v1.20.8).
    @Environment(\.sequencerEngine) private var engineRef
    private var engine: SequencerEngine {
        guard let engineRef else { fatalError("\\.sequencerEngine fehlt in der Umgebung (MainView setzt sie)") }
        return engineRef
    }
    @Environment(\.projectMeter) private var projectMeter
    @EnvironmentObject private var stepWidthState:       StepWidthState
    // v1.12.20 — Beobachtungshygiene: Diese View beobachtet weder Playhead noch Scroll noch
    // den InteractionController. Playhead und Scroll-Offset beobachten nur die Blatt-Views
    // in LaneLeafViews.swift (laneScrollShift, RubberBandLayer); sonst liefe
    // der gesamte Lane-Body samt aller Gesten-Closures bei jedem Tick, Scroll-Event und
    // jeder Mausbewegung einer Drag-Session neu.
    // Der InteractionController wird nur aufgerufen, nie dargestellt → einfache Referenz.
    private var interactionController: InteractionController { engine.interactionController }
    /// Scroll-Offset zum Ereigniszeitpunkt (Gesten) — bewusst ohne Beobachtung.
    private var scrollOffsetNow: CGFloat { engine.scrollState.hScrollOffset }
    @Environment(\.documentUndo) private var undoManager
    @AppStorage("appLanguage") private var lang: String = "en"
    private var s: Str { Str(lang) }
    /// Step, dessen Edit-Card offen ist (Rechtsklick, ctrl+Klick, ⌥+Klick).
    @State private var editIndex: Int?
    /// Sichtbarer Step-Ausschnitt (v1.20.10, `StepWindow`); nil = noch nicht gemessen → alle.
    @State private var stepWindow: Range<Int>?
    /// Learn-Ring der Tasten (selten: Learn an/aus, Zielwechsel).
    @EnvironmentObject private var mls: MIDILearnState
    /// Laufender Druck auf die Lane (Referenz: Änderungen lösen keinen Neuaufbau aus).
    @State private var press = LanePress()
    /// Einzelne Elemente für VoiceOver nur, wenn es läuft (Codex R15-04, `LaneAccessibility.swift`).
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.laneAccessibilityForced) private var a11yForced
    private let writer = ModelWriter()

    /// Step unter einem Punkt des sichtbaren Lane-Bereichs (Bildschirm-x, Scroll eingerechnet).
    private func stepIndex(at p: CGPoint) -> Int? {
        LaneGeometry.stepIndex(contentX: p.x + scrollOffsetNow, y: p.y,
                               rowHeight: stepRowHeight, cellHeight: CGFloat(engine.stepDisplaySize),
                               stepCount: track.lane.stepCount,
                               num: track.lane.displayNumerator, den: track.lane.displayDenominator,
                               stepWidthSize: stepWidthState.size)
    }

    // isPinching entfernt (P3 — Pinch-Zoom-Fix):
    // Die @Binding-Verbindung zu PinchZoomModifier schrieb im .onChanged-Callback
    // auf @State in StepGridView → SwiftUI-Invalidierung des Parent während Gesture-
    // Verarbeitung → "Publishing changes from within view updates"-Warnung.
    // PinchZoomModifier verwaltet seinen Session-Guard jetzt vollständig intern
    // via pinchStartWidth == 0 (lokaler @State des Modifiers, kein @Binding nötig).

    // MARK: - Layout helpers (gespiegelt aus TrackRowView)

    private var stepRowHeight: CGFloat {
        max(90, CGFloat(engine.stepDisplaySize) + 12)
    }

    // Step-Lane-Purify P1 (v1.10.0): ccRowH / totalScrollHeight entfernt —
    // Step-Lanes rendern keine CC-Knob-Reihen mehr. Die Scroll-Höhe ist
    // jetzt immer `stepRowHeight`.

    // MARK: - Body

    var body: some View {
        #if DEBUG
        let _ = BodyRunCounter.shared.count("StepGrid")
        #endif
        HStack(spacing: 0) {

            // GeometryReader für Rubber-Band-Overlay-Position + Edge-Scroll-Breite
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {

                    // Unsichtbarer Hintergrund der vollen Breite —
                    // macht den leeren Bereich rechts der Steps für die
                    // Rubber-Band-Gesture (outer ZStack) hittestbar.
                    Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)

                    // ── Step Content Container ─────────────────────────────
                    // Enthält alle horizontal-positionsabhängigen Elemente:
                    //   1. StepBeatLinesView  — Beat-Linien im Step-Koordinatenraum
                    //   2. VStack (Steps+CC)  — der eigentliche Step-Content
                    //   3. isCurrentStep in StepButtonView — zellbasiertes LED-Highlight
                    // Arch-Slice-20: Pinch-Zoom läuft global in MainView.GlobalPinchZoomModifier.
                    // RubberBandOverlay liegt bewusst AUSSERHALB (screen-space).
                    ZStack(alignment: .topLeading) {

                    // ── Beat-Linien (P3/Zoom-Fix) ─────────────────────────
                    // Kein Scroll im Canvas selbst — .offset(x:) übernimmt das,
                    // analog zur VStack-Gruppe darunter.
                    StepBeatLinesView(stepWidthSize: stepWidthState.size, meter: projectMeter,
                                      lane: track.lane)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .laneScrollShift(stepWidthState.preview)
                        .allowsHitTesting(false)

                    // ── Sync'd via scrollState.hScrollOffset ──────────────
                    // Global scrollbar (MainView) drives this offset;
                    // all lanes clip & shift together — no per-lane scroll.
                    VStack(alignment: .leading, spacing: 0) {

                        // Step buttons row
                        HStack(spacing: VintageTheme.stepSpacing) {
                            // Nur der sichtbare Ausschnitt (v1.20.10); Platzhalter halten die Breite.
                            let n = track.lane.stepCount
                            let slot = StepWindow.slot(num: track.lane.displayNumerator,
                                                       den: track.lane.displayDenominator,
                                                       stepWidthSize: stepWidthState.size)
                            // Aktive Zellen (offene Edit-Card, laufender Pitch-/Swap-Drag) bleiben
                            // gebaut, bis ihre Sitzung regulär endet (Codex LH-02).
                            let win = StepWindow.including((stepWindow ?? 0..<n).clamped(to: 0..<n),
                                                           [editIndex, grid.dragSourceIndex], count: n)
                            if win.lowerBound > 0 {
                                Color.clear.frame(width: max(0, StepWindow.x(win.lowerBound, slot: slot)
                                                             - VintageTheme.stepSpacing), height: 1)
                            }
                            if !win.isEmpty {
                                stepRow(win: win, slot: slot)
                            }
                            if win.upperBound < n {
                                Color.clear.frame(width: max(0, StepWindow.x(n, slot: slot)
                                                             - StepWindow.x(win.upperBound, slot: slot)
                                                             - VintageTheme.stepSpacing), height: 1)
                            }

                            // ── Corner-Handles nach dem letzten Step ─────────
                            // Arch-Slice-2: both handles fully on new architecture.
                            // No Bindings — all session state lives inside InteractionController.
                            CornerHandlesView(
                                track:           track,
                                accentColor:     accentColor,
                                stepWidthSize:   CGFloat(stepWidthState.size),
                                stepDisplaySize: CGFloat(engine.stepDisplaySize)
                            )
                        }
                        .padding(.horizontal, VintageTheme.stepGridLeadingPad)
                        .padding(.vertical, 6)
                        .frame(height: stepRowHeight)
                        #if DEBUG
                        .background(LaneGeometryProbeView(key: "\(track.id)/content"))
                        #endif

                        // Step-Lane-Purify P1 (v1.10.0): TrackCCKnobSectionView
                        // entfernt — Step-Lanes zeigen keine Per-Step-CC-Knob-
                        // Reihen mehr. CC-Verläufe laufen über eigene CC-Lanes.
                    }
                    .laneScrollShift(stepWidthState.preview)

                    // Zellbasiertes Highlight: isCurrentStep direkt in StepButtonView.
                    // Kein separates Overlay mehr nötig.

                    } // ── Ende Step Content Container ────────────────────────
                    .background(StepWindowReader(preview: stepWidthState.preview,
                        viewport: geo.size.width, count: track.lane.stepCount,
                        slot: StepWindow.slot(num: track.lane.displayNumerator,
                                              den: track.lane.displayDenominator,
                                              stepWidthSize: stepWidthState.size),
                        window: $stepWindow))
                    .frame(width:  LaneGeometry.sane(geo.size.width),
                           height: LaneGeometry.sane(geo.size.height),
                           alignment: .topLeading)
                    // contentShape: gesamte Fläche für RubberBand-Geste hittestbar.
                    // Pinch-Zoom läuft global in MainView (GlobalPinchZoomModifier).
                    .contentShape(Rectangle())

                    // ── Rubber-band overlay (Arch-Slice-3) ───────────────────
                    // Screen-Space-Koordinaten, außerhalb des Step Content Containers.
                    // Non-nil only during phase == .active (coordinator clears on commit/cancel).
                    RubberBandLayer(grid: grid, height: CGFloat(engine.stepDisplaySize))

                }
                // G01: Der scrollende Bereich wird auf die gemessene Größe des GeometryReaders gelayoutet.
                // Ohne festen Rahmen wächst der ZStack auf die Inhaltsbreite; dann clippt `.clipped()`
                // erst an der Inhaltsbreite und Steps malen/treffen in Count-/Ratiozone und Außenrand.
                // Clip und contentShape beziehen sich auf genau diesen Rahmen.
                .frame(width:  LaneGeometry.sane(geo.size.width),
                       height: LaneGeometry.sane(geo.size.height),
                       alignment: .topLeading)
                #if DEBUG
                .background(LaneGeometryProbeView(key: "\(track.id)/clipContainer"))
                #endif
                .clipped()
                // contentShape macht den gesamten geclippten Bereich hittestbar —
                // auch leere Stellen zwischen Steps. Ohne das startet die
                // Rubber-Band-Gesture nicht in Lücken.
                .contentShape(Rectangle())
                // Rechtsklick / ctrl+Klick auf einen Step öffnet dessen Edit-Card; auf einen
                // markierten Step den Mehrfacheditor der Markierung (v1.20.17).
                .overlay(SecondaryClickCatcher(accepts: { stepIndex(at: $0) != nil },
                                               action:  { secondaryClick(at: $0) }))

                // ── Rubber-band gesture (Arch-Slice-3) ──────────────────────
                //
                // Koordinatenmodell: ALL X-Werte werden sofort in Content-Space
                // konvertiert (screenX + scrollOffset). IC speichert beide Werte,
                // damit bei Auto-Scroll ohne Pointer-Bewegung currentContentX neu
                // berechnet werden kann (= currentScreenX + neuer Offset).
                //
                // Session-Steuerung:
                //   .rubberBand aktiv → updateRubberBand (kein Re-Start)
                //   kein Session      → beginRubberBand (neue Session)
                //   Handle-Session    → ignorieren (modal-Invariante)
                //
                // Scroll-Sync: IC subscribiert intern auf scrollState.$hScrollOffset.
                // Kein connectScrollState mehr nötig.
                // Eine Geste für die ganze Lane (v1.20.14): Klick auf eine Taste, Ziehen an einer
                // Taste (Tonhöhe/Velocity senkrecht, Tausch waagerecht) oder Rubber-Band aus einer
                // Lücke. Wer gemeint ist, entscheidet der Startpunkt (`LaneGeometry.stepIndex`).
                // Eck- und Streckgriffe haben eigene Gesten und gehen als Kinder vor.
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { value in
                            // Ziel beim Drücken festhalten (Codex R15-01): Scrollen oder Zoomen
                            // während des Drucks lenkt ihn nicht auf eine andere Taste um. Ein
                            // neuer Startpunkt heißt neue Geste, auch wenn die alte nie endete.
                            if press.start != value.startLocation {
                                press = LanePress()
                                press.start = value.startLocation
                                press.step = stepIndex(at: value.startLocation)
                                grid.touchSelection()   // jede Berührung macht die Spur zum Ziel (⌘A)
                            }
                            if !press.moved {
                                guard hypot(value.translation.width, value.translation.height) >= 8 else { return }
                                press.moved = true
                            }
                            if let i = press.step {
                                stepDragChanged(i, value)
                            } else {
                                rubberBandChanged(value, viewWidth: geo.size.width)
                            }
                        }
                        .onEnded { value in
                            defer { press = LanePress() }
                            if !press.moved {
                                // Klick: losgelassen auf derselben Taste, auf der gedrückt wurde.
                                if let i = press.step, stepIndex(at: value.location) == i { tap(i) }
                            } else if press.step != nil {
                                stepDragEnded()
                            } else {
                                interactionController.endEdgeScroll()
                                interactionController.commitRubberBand()
                            }
                        }
                )
                // Pinch-Zoom: GlobalPinchZoomModifier in MainView — nicht mehr per Lane.
                // Nur step-positionsabhängige Elemente werden gezoomt.
                // Scroll-sync für Rubber-Band: läuft intern in InteractionController
                // via Combine-Subscription auf scrollState.$hScrollOffset.
                // Kein per-Lane .onChange(of: hScrollOffset) mehr nötig.
            }
            .background(LaneViewportReporter())
            #if DEBUG
            .background(LaneGeometryProbeView(key: "\(track.id)/viewport"))
            #endif
            // GeometryReader height = total scroll column height.
            // Grows when CC rows are expanded.
            .frame(height: stepRowHeight)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())

            // Stretch handle spans the full scroll height
            StretchHandleView(track: track,
                              accentColor: accentColor,
                              baseStepWidth: CGFloat(engine.stepDisplaySize))
                .frame(width: StretchHandleView.width)
                .frame(height: stepRowHeight)
        }
        // Arch-Slice-3: Verbindet StepGridCoordinator mit InteractionController.
        // Empfängt RubberBandUpdate-Werte via Combine und überträgt sie in die
        // Render-State-Properties des Koordinators (rubberAnchorContentX, selectedSteps …).
        // Ersetzt: grid.connectScrollState(scrollState, track: track, engine: engine)
        .onAppear {
            grid.connectInteractionController(interactionController, track: track.data)
        }
        // Zeile verschwindet mitten in einer Geste (faule Liste, Fensterwechsel): eigene Sitzung
        // abbrechen, Vorschau aus, Druck vergessen (Codex R15-05).
        .onDisappear { abortOwnSession() }
        // Edit-Card einer Taste, die es nicht mehr gibt, schließen (Codex R15, Anker).
        .onValueChange(of: track.lane.stepCount) { n in
            if let e = editIndex, e >= n { editIndex = nil }
        }
        // Topologie der Lanes kommt seit v1.20.10 aus dem Modell (`SequencerEngine.modelLaneShapes`),
        // nicht mehr als Preference: mit der faulen Spurliste fehlten sonst unsichtbare Zeilen.
    }

    // MARK: - Tastenreihe (v1.20.14)

    /// Breite der Taste `i` (verteilte Rundung wie die Lage, `StepWindow.x`).
    private func cellWidth(_ i: Int) -> CGFloat {
        VintageTheme.distributedStepWidth(index: i, num: track.lane.displayNumerator,
                                          den: track.lane.displayDenominator,
                                          stepWidthSize: stepWidthState.size)
    }

    private func lengthLabel(_ i: Int) -> String? {
        guard track.lane.isLongStep else { return nil }
        // „Gruppe": jeder Step zeigt seine eigene Länge (3/8, 4/8 …).
        return track.lane.stepGroup
            ? s.noteValue(num: Int(track.lane.sixteenths(ofStep: i, meter: projectMeter)), den: 1, meter: projectMeter)
            : s.laneLength(track.lane, meter: projectMeter)
    }

    /// Sichtbare Tasten als eine Zeichnung; laufender Step und Edit-Card darüber.
    @ViewBuilder
    private func stepRow(win: Range<Int>, slot: CGFloat) -> some View {
        let originX = StepWindow.x(win.lowerBound, slot: slot)
        let height = CGFloat(engine.stepDisplaySize)
        let source = grid.dragSourceIndex
        let target = grid.dragTargetIndex
        let learn: Int? = mls.learnMode && mls.learnTarget?.track == trackIndex ? mls.learnTarget?.step : nil
        let cells: [StepRowCell] = win.map { i in
            StepRowCell(
                model: .make(track: track, index: i, isCurrent: false, isSelected: grid.selectedSteps.contains(i),
                             isLearnTarget: learn == i, accent: accentColor, size: height),
                x: StepWindow.x(i, slot: slot) - originX,
                width: cellWidth(i),
                dimmed: source == i,
                targetRing: target == i && source != nil && source != i,
                learnRing: learn == i,
                lengthLabel: lengthLabel(i))
        }
        let editAnchor = editIndex.flatMap { win.contains($0) ? $0 : nil } ?? win.lowerBound
        StepRowCanvas(cells: cells, height: height)
            .equatable()
            .frame(width: max(0, StepWindow.x(win.upperBound, slot: slot) - originX - VintageTheme.stepSpacing),
                   height: height)
            .help(s.stepTip)
            .overlay(alignment: .topLeading) {
                if voiceOver || a11yForced {
                    LaneA11yElements(
                        items: LaneA11yItem.steps(cells, first: win.lowerBound, selected: grid.selectedSteps, s: s),
                        height: height,
                        activate: { toggleActive($0) },
                        adjust: { transpose($0, by: $1) },
                        editName: s.a11yEditStep, edit: { editIndex = $0 },
                        selectName: s.a11ySelectStep, select: { toggleSelect($0) })
                }
            }
            // Laufender Step: nur seine LED (und bei langen Steps der Fortschritt) liegt über der
            // Zeichnung; nur diese Ebene folgt dem Playhead. Kein zweites Tastenbild darüber, sonst
            // deckten sich halbtransparente Zustände doppelt (Codex R15-03).
            .overlay(alignment: .topLeading) {
                PlayheadReader(trackID: track.id) { hit in
                    // Ausdrücklicher Stapel (v1.20.25): LED und Balken sind zwei Ansichten. Unter
                    // macOS 12 stapelte SwiftUI sie ohne ihn senkrecht und mittig — der Balken eines
                    // Takt-Steps stand 1,5 Steps zu weit rechts (Stephan, iMac, Bildschirmfoto).
                    ZStack(alignment: .topLeading) {
                    if let hit, win.contains(hit.step) {
                        let step = hit.step
                        let x = StepWindow.x(step, slot: slot) - originX
                        StepPlayheadLED(center: CGPoint(x: x + cellWidth(step) / 2, y: StepFaceModel.ledCenterY),
                                        dimmed: source == step)
                        let sixteenths = track.lane.sixteenths(ofStep: step, meter: projectMeter)
                        if PadProgressBar.shows(sixteenths: sixteenths, meter: projectMeter) {
                            Color.clear
                                .frame(width: cellWidth(step), height: height)
                                .overlay(alignment: .bottom) {
                                    PadProgressBar(seconds: 60.0 / max(1, engine.bpm) * sixteenths / 4.0,
                                                   start: hit.start,
                                                   color: accentColor)
                                }
                                .padding(.leading, x)
                                // Neuer Anschlag (auch derselbe Step wieder) → Fortschritt von vorn;
                                // Erscheinen mitten im Step → ab verstrichener Zeit (Codex R15-06).
                                .id(hit.generation)
                        }
                    }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .allowsHitTesting(false)
            }
            // Anker der Edit-Card: immer vorhanden, liegt auf der offenen Taste.
            .overlay(alignment: .topLeading) {
                Color.clear
                    .frame(width: cellWidth(editAnchor), height: height)
                    .popover(isPresented: Binding(get: { editIndex == editAnchor },
                                                  set: { if !$0, editIndex == editAnchor { editIndex = nil } }),
                             arrowEdge: .bottom) {
                        StepDetailView(track: track, index: editAnchor, accentColor: accentColor)
                    }
                    .padding(.leading, StepWindow.x(editAnchor, slot: slot) - originX)
                    .allowsHitTesting(false)
            }
    }

    /// Eigene Sitzung (Tonhöhe, Tausch, Rubber-Band dieser Spur) abbrechen.
    private func abortOwnSession() {
        switch interactionController.activeSession {
        case .pitchDrag(let x) where x.trackID == track.id:
            engine.stopPreview()
            interactionController.cancelPitchDrag(track: track.data)
        case .stepSwap(let x) where x.trackID == track.id:
            interactionController.cancelStepSwap()
        case .rubberBand(let x) where x.trackID == track.id:
            interactionController.cancelRubberBand()
        default:
            break
        }
        press = LanePress()
    }

    // MARK: - Klick und Ziehen

    private func secondaryClick(at point: CGPoint) {
        guard let i = stepIndex(at: point) else { return }
        grid.touchSelection()
        if grid.selectedSteps.contains(i) { grid.showMultiEdit = true } else { editIndex = i }
    }

    private func toggleSelect(_ i: Int) {
        if grid.selectedSteps.contains(i) { grid.selectedSteps.remove(i) } else { grid.selectedSteps.insert(i) }
    }

    /// Klick auf Taste `i`: ⌥ Edit-Card, ⇧ markieren, Learn-Ziel, markierte Taste abwählen,
    /// sonst an/aus (Schreibweg ModelWriter mit Undo).
    private func tap(_ i: Int) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.option) {
            editIndex = i
        } else if flags.contains(.shift) {
            toggleSelect(i)
        } else if engine.midiLearnState.learnMode {
            engine.setLearnTarget(track: trackIndex, step: i)
        } else if grid.selectedSteps.contains(i) {
            toggleSelect(i)
        } else {
            toggleActive(i)
        }
    }

    /// Step an/aus (Schreibweg ModelWriter mit Undo).
    private func toggleActive(_ i: Int) {
        guard track.lane.steps.indices.contains(i) else { return }
        let old = track.lane.steps
        var updated = old
        updated[i].isActive.toggle()
        writer.apply(.setSteps(trackID: track.id, oldSteps: old, newSteps: updated, actionName: s.undoStep),
                     to: track.data, undoManager: undoManager)
    }

    /// Tonhöhe eines Steps um `semis` (Bedienungshilfe; mit Undo). Spuren mit festem Ton und
    /// Steps am Rand des Tonumfangs bleiben unverändert.
    private func transpose(_ i: Int, by semis: Int) {
        guard track.lane.fixedNotes == nil, track.lane.steps.indices.contains(i) else { return }
        let old = track.lane.steps
        let shifted = old[i].notes.map { $0 + semis }
        guard shifted.allSatisfy({ (0...127).contains($0) }) else { return }
        var updated = old
        updated[i].notes = shifted
        writer.apply(.setSteps(trackID: track.id, oldSteps: old, newSteps: updated, actionName: s.undoStep),
                     to: track.data, undoManager: undoManager)
    }

    /// Ziehen an Taste `i`: senkrecht Tonhöhe (⌥ Velocity), waagerecht Tausch (Arch-Slice-4+5).
    private func stepDragChanged(_ i: Int, _ value: DragGesture.Value) {
        let dx = abs(value.translation.width)
        let dy = abs(value.translation.height)
        let hasOwnSession: Bool = {
            if case .pitchDrag = interactionController.activeSession { return true }
            if case .stepSwap  = interactionController.activeSession { return true }
            return false
        }()
        if !hasOwnSession {
            // Laufendes Rubber-Band abbrechen, damit der Sitzungsplatz frei ist. begin* tun nichts,
            // solange eine Griff-Sitzung läuft.
            if case .rubberBand = interactionController.activeSession {
                interactionController.cancelRubberBand()
            }
            if dy > dx {
                // ⌥ beim Beginn: Velocity statt Tonhöhe. Der Anker hält den ersten Schritt bei ±1
                // (die Geste meldet erst nach 8 pt).
                interactionController.beginPitchDrag(
                    track: track.data, stepIndex: i,
                    anchorY: value.translation.height,
                    velocity: NSEvent.modifierFlags.contains(.option))
            } else {
                let sw = (CGFloat(stepWidthState.size) + VintageTheme.stepSpacing)
                         * CGFloat(track.lane.displayNumerator) / CGFloat(track.lane.displayDenominator)
                interactionController.beginStepSwap(track: track.data, sourceIndex: i, stepWidth: sw)
            }
        }
        if case .pitchDrag = interactionController.activeSession {
            // Halbtonwechsel → MIDI-Vorschau.
            if let newNotes = interactionController.updatePitchDrag(totalY: value.translation.height,
                                                                    track: track.data),
               let route = engine.previewRoute(for: track.data) {        // verwaist: kein Vorhören (R27-01)
                engine.previewPlay(notes: newNotes, channel: track.midiChannel,
                                   velocity: track.lane.steps[i].velocity, route: route)
            }
        } else if case .stepSwap = interactionController.activeSession {
            // Nur Darstellungshinweis; das Modell ändert sich erst beim Loslassen.
            interactionController.updateStepSwap(translationX: value.translation.width, track: track.data)
        }
    }

    private func stepDragEnded() {
        if case .pitchDrag = interactionController.activeSession {
            engine.stopPreview()
            interactionController.commitPitchDrag(track: track.data, undoManager: undoManager)
        } else if case .stepSwap = interactionController.activeSession {
            let isCopy = NSEvent.modifierFlags.contains(.option)
            interactionController.commitStepSwap(track: track.data, isCopy: isCopy, undoManager: undoManager)
        }
    }

    /// Rubber-Band aus einer Lücke (Arch-Slice-3): alle x sofort in Content-Space
    /// (screenX + Scroll); IC hält beide Werte für Auto-Scroll ohne Zeigerbewegung.
    private func rubberBandChanged(_ value: DragGesture.Value, viewWidth: CGFloat) {
        guard value.startLocation.y < stepRowHeight else { return }
        // Während einer Step-Sitzung (Tonhöhe/Tausch) kein Rubber-Band und kein Edge-Scroll.
        if case .pitchDrag = interactionController.activeSession { return }
        if case .stepSwap  = interactionController.activeSession { return }
        if case .rubberBand = interactionController.activeSession {
            interactionController.updateRubberBand(contentX: value.location.x + scrollOffsetNow,
                                                   screenX: value.location.x, y: value.location.y)
        } else if interactionController.activeSession == nil {
            let stepW = (CGFloat(stepWidthState.size) + VintageTheme.stepSpacing)
                        * CGFloat(track.lane.displayNumerator) / CGFloat(track.lane.displayDenominator)
            interactionController.beginRubberBand(trackID: track.id,
                                                  contentX: value.startLocation.x + scrollOffsetNow,
                                                  screenX: value.startLocation.x, y: value.startLocation.y,
                                                  stepWidth: stepW, stepCount: track.lane.stepCount)
        }
        // else: Griff-Sitzung aktiv — Rubber-Band blockiert.
        // Edge-Auto-Scroll (Arch-Slice-7): IC besitzt den Timer, die Lane meldet nur den Zeiger.
        interactionController.updateEdgeScrollPointer(x: value.location.x, viewWidth: viewWidth)
    }
}

/// Zustand eines Drucks auf die Lane (Klick oder Ziehen, v1.20.14).
final class LanePress {
    /// Startpunkt der Geste, zu der dieser Zustand gehört.
    var start: CGPoint?
    /// Über 8 pt bewegt — ab da Ziehen statt Klick.
    var moved = false
    /// Taste unter dem Startpunkt beim Drücken (nil = Lücke → Rubber-Band).
    var step: Int?
}

// MARK: - StepBeatLinesView

/// Per-Track Beat-Linien im Step-Koordinatenraum.
///
/// **Warum hier statt in BPMGridView?**
/// `BPMGridView` ist ein globales Overlay in `MainView` — außerhalb jedes `scaleEffect`.
/// Beat-Linien sind step-positionsabhängig und müssen während Pinch-Zoom
/// denselben `scaleEffect` erfahren wie der Step-Content.
/// Daher werden sie pro Track innerhalb des Scaled Content Containers gezeichnet.
///
/// **Koordinatenraum:** Canvas-Koordinaten sind Content-Space ohne Scroll-Korrektur.
/// Der Aufrufer wendet `.offset(x: -hScrollOffset)` auf diese View an (analog zur VStack-Gruppe),
/// sodass Scroll genau einmal und konsistent angewendet wird.
///
/// **Kein Loop-Abbruch bei positivem x nötig:** Canvas clipped sich selbst.
///
/// CC-Lane Slice 1.1 (v1.8.1): nicht mehr `private` — wird von `CCLaneBodyView`
/// wiederverwendet, damit die CC-Lane dieselben Beat-Linien wie die Step-Lane
/// zeigt. Kein Verhalten geändert.
struct StepBeatLinesView: View {

    let stepWidthSize: Double
    /// Taktart (v1.18.12): Linie je Schlag, kräftiger auf dem Taktstrich.
    var meter: TimeSignature = .common
    /// Lane, deren Steps die Linien folgen (v1.19.0, Stephan: „wenn ich 5/4 als Takt wähle,
    /// sollten auch 4 5er Takte markiert sein und nicht 5 4er Takte"). Lange Steps sind in
    /// eigener Breite gezeichnet, nicht zeitgetreu: das Sechzehntelraster passt dort nicht —
    /// die Linien sitzen dann an den Stepgrenzen, die auf einen Schlag bzw. eine Gruppengrenze
    /// fallen, kräftig auf dem Taktstrich. nil oder zeitgetreue Steps: Sechzehntelraster.
    var lane: LaneData? = nil

    /// Linien einer Lane mit langen Steps: (Slot-Index, Taktstrich?) je Stepgrenze bis
    /// `slots`, über die Spurlänge hinaus mit derselben Steplängenfolge fortgesetzt.
    static func longStepLines(_ lane: LaneData, meter: TimeSignature, slots: Int) -> [(slot: Double, bar: Bool)] {
        let beat = Double(max(1, meter.sixteenthsPerBeat))
        let bar  = Double(max(1, meter.sixteenthsPerBar))
        // Grenzen innerhalb eines Takts, an denen eine Linie steht (Gruppen oder Schläge).
        var edges: [Double] = []
        if meter.grouping != nil {
            var e = 0.0
            for g in meter.groupSixteenths { edges.append(e); e += Double(max(1, g)) }
        }
        func onLine(_ t: Double) -> Bool {
            let inBar = t.truncatingRemainder(dividingBy: bar)
            func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.001 }
            if near(inBar, 0) || near(inBar, bar) { return true }
            if !edges.isEmpty { return edges.contains { near($0, inBar) } }
            let r = inBar.truncatingRemainder(dividingBy: beat)
            return near(r, 0) || near(r, beat)
        }
        func onBar(_ t: Double) -> Bool {
            let r = t.truncatingRemainder(dividingBy: bar)
            return abs(r) < 0.001 || abs(r - bar) < 0.001
        }
        // Breite eines Steps in Slots; bei 1:1/halb (v1.20.23) auch gebrochen (3/16 halb = 1,5).
        let width = Double(max(1, lane.displayNumerator)) / Double(max(1, lane.displayDenominator))
        var out: [(Double, Bool)] = []
        var t = 0.0, k = 0
        while Double(k) * width <= Double(slots) {
            if onLine(t) { out.append((Double(k) * width, onBar(t))) }
            t += lane.sixteenths(ofStep: k, meter: meter)
            k += 1
        }
        return out
    }

    private var naturalSlotSize: CGFloat {
        CGFloat(stepWidthSize) + VintageTheme.stepSpacing
    }

    var body: some View {
        let slotSize  = naturalSlotSize
        let lineColor = Color(red: 0.55, green: 0.42, blue: 0.20).opacity(0.45)
        let barColor  = Color(red: 0.75, green: 0.56, blue: 0.24).opacity(0.75)
        let style     = StrokeStyle(lineWidth: 1.0)
        let beat      = max(1, meter.sixteenthsPerBeat)
        let bar       = max(beat, meter.sixteenthsPerBar)
        // Gruppierung (v1.18.30): Linien an den Gruppengrenzen statt je Schlag.
        let groups    = meter.grouping == nil ? nil : meter.groupSixteenths

        if let lane, lane.isLongStep {
            let meter = self.meter
            Canvas { ctx, size in
                let slots = Int(size.width / max(1, slotSize)) + 2
                for line in Self.longStepLines(lane, meter: meter, slots: slots) {
                    let x = VintageTheme.stepGridLeadingPad + slotSize * CGFloat(line.slot) - VintageTheme.stepSpacing / 2
                    guard x >= 0 else { continue }
                    var path = Path()
                    path.move(to:    CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                    ctx.stroke(path, with: .color(line.bar ? barColor : lineColor), style: style)
                }
            }
        } else {
        Canvas { ctx, size in
            // Beat-Linien je Schlag der Taktart (4/4: alle 4 Steps), Taktstrich kräftiger;
            // linksbündig zur HStack-Padding-Grenze (8px).
            // Kein Scroll-Abzug: wird per .offset(x: -hScrollOffset) auf dem Container erledigt.
            var i = 0
            while true {
                // Position identisch zur BPMGridView-Formel, angepasst auf lokalen Koordinatenraum:
                //   BPMGridView: stepAreaX + slotSize*i − stepSpacing/2   (stepAreaX = header + 8)
                //   Hier:        8         + slotSize*i − stepSpacing/2   (bereits im Step-Bereich)
                let x = VintageTheme.stepGridLeadingPad + slotSize * CGFloat(i) - VintageTheme.stepSpacing / 2
                if x > size.width + slotSize { break }
                if x >= 0 {
                    var path = Path()
                    path.move(to:    CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                    ctx.stroke(path, with: .color(i % bar == 0 ? barColor : lineColor), style: style)
                }
                if let groups {
                    // Nächste Gruppengrenze im Takt: Summe der Gruppen bis über die Lage im Takt.
                    let inBar = i % bar
                    var edge = 0
                    for g in groups { edge += max(1, g); if edge > inBar { break } }
                    i += max(1, edge - inBar)
                } else {
                    i += beat
                }
            }
        }
        }
    }
}

// Pinch-Zoom-Handler wurde in Arch-Slice-20 nach MainView.GlobalPinchZoomModifier
// verschoben — ein globaler Handler statt N per-Lane-Instanzen.
