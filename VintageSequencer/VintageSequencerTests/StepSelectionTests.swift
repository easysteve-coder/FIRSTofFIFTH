import Foundation
import Testing
@testable import VintageSequencer

/// Fensterweite Step-Markierung (v1.20.17): eine Spur, ⌘A, Hinweis in der Statusleiste.
@MainActor
struct StepSelectionTests {
    private func row(_ state: StepSelectionState, steps: Int = 16) -> (StepGridCoordinator, TrackViewModel) {
        let td = TrackData(name: "T")
        td.lane.stepCount = steps
        let vm = TrackViewModel(data: td)
        let grid = StepGridCoordinator()
        grid.connectSelection(state, track: vm)
        return (grid, vm)
    }

    @Test func markingReportsTrackAndCount() {
        let state = StepSelectionState()
        let (g, vm) = row(state)
        g.selectedSteps = [1, 3, 5]
        #expect(state.trackID == vm.id)
        #expect(state.count == 3)
        #expect(state.active === g)
        g.selectedSteps = []
        #expect(state.trackID == nil)
        #expect(state.count == 0)
        #expect(state.active == nil)
        #expect(state.target === g)            // zuletzt berührt bleibt Ziel für ⌘A
    }

    @Test func markingAnotherTrackClearsThePrevious() {
        let state = StepSelectionState()
        let (a, _) = row(state)
        let (b, vmB) = row(state)
        a.selectedSteps = [0, 1]
        b.selectedSteps = [2]
        #expect(a.selectedSteps.isEmpty)
        #expect(state.trackID == vmB.id)
        #expect(state.count == 1)
        #expect(state.active === b)
    }

    @Test func selectAllMarksEveryStepOfTheLane() {
        let state = StepSelectionState()
        let (g, vm) = row(state, steps: 12)   // die Zeile hält ihr ViewModel (schwache Referenz)
        g.selectedSteps = [4]                  // ⇧-Klick
        state.target?.selectAll()              // ⌘A
        #expect(g.selectedSteps == Set(0..<12))
        #expect(state.count == 12)
        withExtendedLifetime(vm) {}
    }

    @Test func selectAllWithoutMarkingUsesTheTouchedLane() {
        let state = StepSelectionState()
        let (a, vmA) = row(state, steps: 8)
        let (b, vmB) = row(state, steps: 5)
        a.touchSelection()
        b.touchSelection()
        state.target?.selectAll()
        #expect(b.selectedSteps == Set(0..<5))
        #expect(a.selectedSteps.isEmpty)
        withExtendedLifetime((vmA, vmB)) {}
    }

    @Test func releaseOnlyForTheMarkedTrack() {
        let state = StepSelectionState()
        let (g, vm) = row(state)
        g.selectedSteps = [1]
        state.release(trackID: UUID())
        #expect(state.count == 1)
        state.release(trackID: vm.id)
        #expect(state.count == 0)
        #expect(state.trackID == nil)
    }

    @Test func statusTextNamesCountAndShortcuts() {
        let en = Str("en")
        #expect(en.stepSelectionStatus(1, canPaste: false).hasPrefix("1 step selected"))
        let three = en.stepSelectionStatus(3, canPaste: true)
        #expect(three.hasPrefix("3 steps selected"))
        for k in ["⌘C", "⌘V", "⌫", "⌘I", "⌘A"] { #expect(three.contains(k)) }
        #expect(!en.stepSelectionStatus(3, canPaste: false).contains("⌘V"))
        #expect(Str("de").stepSelectionStatus(2, canPaste: false).hasPrefix("2 Steps markiert"))
    }

    @Test func touchedLaneIsShownAndSurvivesRowRebuild() {
        let state = StepSelectionState()
        let (a, vmA) = row(state)
        let (b, vmB) = row(state)
        a.touchSelection()
        #expect(state.laneFocus.trackID == vmA.id)
        b.selectedSteps = [2]                  // Markieren macht die Spur ebenfalls zur berührten
        #expect(state.laneFocus.trackID == vmB.id)
        // Zeile von B wird neu gebaut (faule Liste): neue Zeile ist wieder Ziel für ⌘A.
        b.selectedSteps = []
        let rebuilt = StepGridCoordinator()
        rebuilt.connectSelection(state, track: vmB)
        #expect(state.target === rebuilt)
        withExtendedLifetime((vmA, vmB)) {}
    }

    @Test func ccLaneIsNeverTarget() {
        let state = StepSelectionState()
        let vm = TrackViewModel(data: TrackData(name: "CC", lane: LaneData(kind: .cc)))
        let g = StepGridCoordinator()
        g.connectSelection(state, track: vm)
        g.touchSelection()
        // Ab v1.20.36 bekommt jede Spur den Rahmen (Ziel des MIDI-Keyboards); ⌘A-Ziel bleibt leer.
        #expect(state.laneFocus.trackID == vm.id)
        #expect(state.target == nil)
        withExtendedLifetime(vm) {}
    }
}
