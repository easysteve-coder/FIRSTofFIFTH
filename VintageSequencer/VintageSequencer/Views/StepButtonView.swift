import SwiftUI
import AppKit
import Combine

/// Eine Step-Taste als Ansicht — nur Anzeige (ab v1.20.14). Die Spur zeichnet ihre Tasten
/// gesammelt (`StepRowCanvas`) und wertet Klicks/Ziehen zentral aus (`StepGridView`); als
/// einzelne Ansicht erscheint die Taste nur noch für den laufenden Step (Playhead-Ebene) und in
/// Bild-Tests.
struct StepButtonView: View {
    @ObservedObject var track: TrackViewModel
    let index: Int
    var trackIndex:      Int        = 0
    var isCurrentStep:   Bool       = false
    var isSelected:      Bool       = false
    var accentColor:     Color      = VintageTheme.amber
    var size:            CGFloat    = VintageTheme.stepSize   // Höhe + Basis-Skalierung
    var width:          CGFloat?   = nil                      // falls gesetzt: andere Breite (Stretch)

    @EnvironmentObject  private var mls: MIDILearnState

    private var isLearnTarget: Bool {
        StepFaceModel.isLearnTarget(mls, track: trackIndex, step: index)
    }

    var body: some View {
        #if DEBUG
        let _ = BodyRunCounter.shared.count("StepButton")
        let _ = Self._debugRender(track: trackIndex, step: index)
        #endif
        StepFace(model: .make(track: track, index: index, isCurrent: isCurrentStep, isSelected: isSelected,
                              isLearnTarget: isLearnTarget, accent: accentColor, size: size))
        .frame(width: width ?? size, height: size)
        .overlay {
            if isLearnTarget {
                RoundedRectangle(cornerRadius: 5).stroke(Color.white, lineWidth: 2).opacity(0.9)
            }
        }
    }
}

extension StepFaceModel {
    static func isLearnTarget(_ mls: MIDILearnState, track: Int, step: Int) -> Bool {
        mls.learnMode && mls.learnTarget?.track == track && mls.learnTarget?.step == step
    }

    /// Bild einer Taste aus Spur und Zustand (Farben GUI-01/GUI-02; Playback nur über die LED).
    static func make(track: TrackViewModel, index: Int, isCurrent: Bool, isSelected: Bool,
                     isLearnTarget: Bool, accent: Color, size: CGFloat) -> StepFaceModel {
        let lane = track.lane
        let st = lane.steps[index]
        let label: String = {
            if !track.isDrum, let named = track.chordLabels[index] { return named }   // v1.20.89
            if let fixed = lane.fixedNotes {         // fester Ton/Akkord der Spur (v1.13.16/v1.16.2)
                if track.isDrum, fixed.count == 1, let drumName = GMDrumMap.name(for: fixed[0]) { return drumName }
                var shown = Step(); shown.notes = fixed
                return shown.shortChordName
            }
            if track.isDrum, let drumName = GMDrumMap.name(for: st.note) { return drumName }
            return st.shortChordName   // Einzelnote: "C4", Akkord: "Cmaj7", "Dm7" etc.
        }()
        let fontSize: CGFloat = {
            if track.isDrum { return 8 }
            let len = label.count
            if len <= 3 { return size < 44 ? 9 : 10 }
            if len <= 5 { return size < 44 ? 7 : 8 }
            return size < 44 ? 6 : 7
        }()
        var m = StepFaceModel()
        m.isActive = st.isActive
        m.isHold = st.isHold
        m.isDrone = st.isDrone
        m.ratchet = st.ratchet != .x1 ? st.ratchet.label : nil
        m.probability = st.probability < 1.0 ? Int(st.probability * 100) : nil
        m.noteLabel = label
        m.noteFontSize = fontSize
        m.isLongStep = lane.isLongStep
        m.showsSelection = isSelected || isLearnTarget
        m.accent = accent
        // Learn-Ziel in der Markierungsfarbe (v1.20.37, Stephan: „weiß statt blau“).
        m.background = isLearnTarget || isSelected ? Color(red: 0.15, green: 0.35, blue: 0.65).opacity(0.45)
            : st.isActive ? accent.opacity(0.07) : VintageTheme.stepInactive
        m.border = isLearnTarget || isSelected ? Color(red: 0.3, green: 0.6, blue: 1.0)
            : st.isActive ? accent.opacity(0.35) : VintageTheme.stepBorder
        m.led = isCurrent ? VintageTheme.amberBright : st.isActive ? accent : VintageTheme.amberDim.opacity(0.4)
        m.ledGlow = isCurrent ? 1.0 : (st.isActive ? 0.5 : 0)
        m.ledGlowRadius = isCurrent ? 8 : 4
        m.velocity = st.velocity
        m.size = size
        return m
    }
}

// MARK: - Debug render counter (P3 — Equatable-Verifikation)
#if DEBUG
extension StepButtonView {
    /// Gibt für jede tatsächliche `StepButtonView.body`-Auswertung eine Zeile aus.
    ///
    /// Standardmäßig `false` — würde sonst den Debug-Output fluten.
    ///
    /// **Aktivierung:** Hier im Code auf `true` setzen und neu bauen.
    ///   Kein LLDB nötig.
    ///
    /// **Erwartetes Ergebnis bei korrektem `.equatable()`-Verhalten:**
    ///   Pro Step-Advance erscheinen genau 2 Zeilen:
    ///   - die Zelle, die `isCurrentStep` verliert (alt)
    ///   - die Zelle, die `isCurrentStep` bekommt (neu)
    ///
    /// Erscheinen mehr Zeilen, ist das Equatable-Gating unwirksam.
    static var logBodyRenders: Bool = false

    /// GUI-01: Zähler für body-Auswertungen (UI-Regression unter Playhead-Last, nur Main).
    static var renderCount = 0

    @discardableResult
    static func _debugRender(track: Int, step: Int) -> Bool {
        renderCount &+= 1
        guard logBodyRenders else { return false }
        print("🔵 StepButtonView.body t=\(track) s=\(step)")
        return true
    }
}
#endif

// MARK: - Equatable (P3 — SwiftUI Diffing)

/// Vergleicht nur die Properties, die visuell unterscheidbare Zustände erzeugen.
///
/// SwiftUI ruft `==` auf, wenn der Parent-Body neu ausgeführt wurde und entscheidet
/// anhand des Ergebnisses, ob `StepButtonView.body` erneut ausgewertet werden muss.
///
/// **isCurrentStep:** Seit P3-Rückbau data-driven via `playbackDisplay.steps[trackIndex]`.
/// StepGridView übergibt `true` genau für den aktiven Step jedes Tracks. Das `.equatable()`
/// Diffing stellt sicher, dass nur die 2 betroffenen Zellen (an/aus) neu gerendert werden.
///
/// **isSelected:** Ändert sich bei Rubber-Band- und ⇧+Klick-Selektion.
///
/// **width:** Ändert sich bei Zoom (engine.stepWidthSize) → body muss neu evaluiert werden.
///
/// **Bewusst ausgeschlossen:**
/// - `track`, `index` — strukturell stabil innerhalb einer ForEach-Identität; Änderungen an
///   Track-Inhalten treiben `@ObservedObject`-Updates, nicht den Parent-Body-Pfad.
///   `trackIndex` zählt dagegen mit (v1.20.8): Einfügen in der Mitte oder Verschieben ändert ihn
///   bei gleicher Identität, und Learn-Ring/-Aktion lesen ihn.
/// - `size` — ändert sich nicht während Playback oder Zoom. `accentColor` zählt seit v1.18.25 mit
///   (Farbwahl muss sofort sichtbar sein; ändert sich nie pro Tick).
extension StepButtonView: Equatable {
    static func == (lhs: StepButtonView, rhs: StepButtonView) -> Bool {
        lhs.track         === rhs.track        &&   // neues ViewModel bei gleicher UUID (Restore)
        lhs.trackIndex    == rhs.trackIndex    &&   // Einfügen/Verschieben ändert ihn (Codex IR-03)
        lhs.isCurrentStep == rhs.isCurrentStep &&
        lhs.isSelected    == rhs.isSelected    &&
        lhs.width         == rhs.width         &&
        lhs.accentColor   == rhs.accentColor     // Spurfarbe (v1.18.25): sonst erst beim nächsten Playhead
    }
}
