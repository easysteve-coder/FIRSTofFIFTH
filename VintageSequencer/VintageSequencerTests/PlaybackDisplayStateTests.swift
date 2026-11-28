import AppKit
import Combine
import Foundation
import Testing
@testable import VintageSequencer

/// Playhead je Spur und begrenzte Zustellung (v1.20.7, Codex GUI-P02/P03).
@MainActor
struct PlaybackDisplayStateTests {
    private func make() -> (PlaybackDisplayState, () -> UInt64, (UInt64) -> Void) {
        let d = PlaybackDisplayState()
        var clock: UInt64 = 1_000
        d.now = { clock }
        return (d, { clock }, { clock = $0 })
    }

    @Test func updatesWaitForTheirTickTime() {
        let (d, _, setNow) = make()
        let a = UUID()
        d.schedule(a, step: 3, at: 2_000)
        d.deliverDue()
        #expect(d.step(of: a) == -1, "noch nicht fällig")
        setNow(2_000)
        d.deliverDue()
        #expect(d.step(of: a) == 3)
        #expect(d.pending.isEmpty)
    }

    @Test func backlogShowsOnlyTheNewestStepPerTrack() {
        let (d, _, setNow) = make()
        let a = UUID(), b = UUID()
        var published = 0
        let sub = d.playhead(for: a).objectWillChange.sink { published += 1 }
        for i in 0..<10 { d.schedule(a, step: i, at: 1_100 + UInt64(i)) }
        d.schedule(b, step: 7, at: 1_105)
        setNow(5_000)                       // Main war beschäftigt: alles auf einmal fällig
        d.deliverDue()
        #expect(d.step(of: a) == 9 && d.step(of: b) == 7)
        #expect(published == 1, "ein Zwischenbild statt zehn")
        #expect(d.deliveries == 1)
        _ = sub
    }

    /// Codex R15-06: ein wiederholter Step (Ein-Step-Spur) ist ein neuer Anschlag.
    @Test func repeatedStepIsANewHit() {
        let (d, _, setNow) = make()
        let a = UUID()
        d.schedule(a, step: 0, at: 1_100)
        setNow(1_100); d.deliverDue()
        let first = d.playhead(for: a).hit
        #expect(first.step == 0 && first.start == 1_100)
        d.schedule(a, step: 0, at: 900_000_000)       // nächster Durchlauf, derselbe Step
        setNow(900_000_000); d.deliverDue()
        let second = d.playhead(for: a).hit
        #expect(second.step == 0 && second.start == 900_000_000)
        #expect(second.generation != first.generation)
        // Ohne Beginn (Stop, Tests) bleibt es bei „nur bei Änderung“.
        var published = 0
        let sub = d.playhead(for: a).objectWillChange.sink { published += 1 }
        d.set(a, step: 0)
        #expect(published == 0)
        _ = sub
    }

    /// Balken erst ab einem Takt (v1.20.22).
    @Test func progressBarOnlyFromOneBar() {
        let four = TimeSignature(numerator: 4, denominator: 4)
        #expect(!PadProgressBar.shows(sixteenths: 4, meter: four))     // Viertel
        #expect(!PadProgressBar.shows(sixteenths: 8, meter: four))     // halbe
        #expect(PadProgressBar.shows(sixteenths: 16, meter: four))     // Takt
        #expect(PadProgressBar.shows(sixteenths: 32, meter: four))
        let seven = TimeSignature(numerator: 7, denominator: 8)
        #expect(!PadProgressBar.shows(sixteenths: 8, meter: seven))    // 4/8-Gruppe
        #expect(PadProgressBar.shows(sixteenths: 14, meter: seven))    // ganzer 7/8-Takt
    }

    /// Erscheint der Fortschritt mitten im Step, beginnt er beim verstrichenen Anteil.
    @Test func progressStartsAtElapsedFraction() {
        let sec = HostTime.nanosToMachTime(1_000_000_000)
        #expect(PadProgressBar.elapsedFraction(start: 1_000, now: 1_000 + sec / 4, seconds: 1) == 0.25)
        #expect(PadProgressBar.elapsedFraction(start: 1_000, now: 1_000 + sec * 3, seconds: 1) == 1)
        #expect(PadProgressBar.elapsedFraction(start: 0, now: 5_000, seconds: 1) == 0)
        #expect(PadProgressBar.elapsedFraction(start: 9_000, now: 5_000, seconds: 1) == 0)
    }

    /// Fortschritt als Ebenen-Animation (v1.20.23): Streckung vom verstrichenen Anteil bis 1,
    /// Restzeit als Dauer, Ebene am linken Rand verankert; Layout ändert die Streckung nicht.
    @Test func progressLayerAnimatesScaleFromLeft() throws {
        let sec = HostTime.nanosToMachTime(1_000_000_000)
        let v = PadProgressNSView(frame: NSRect(x: 0, y: 0, width: 100, height: 3))
        v.run(seconds: 2, start: 1_000, now: 1_000 + sec / 2, color: .red)
        v.layout()
        let a = try #require(v.bar.animation(forKey: PadProgressNSView.animationKey) as? CABasicAnimation)
        #expect(a.keyPath == "transform.scale.x")
        #expect((a.fromValue as? Double) == 0.25)
        #expect((a.toValue as? Double) == 1)
        #expect(abs(a.duration - 1.5) < 1e-9)
        #expect(v.bar.anchorPoint == CGPoint(x: 0, y: 0.5))
        #expect(v.bar.position.x == 0 && v.bar.bounds.width == 100)
        // Schon abgelaufen: keine Animation, voller Balken.
        let full = PadProgressNSView(frame: .zero)
        full.run(seconds: 1, start: 1_000, now: 1_000 + sec * 2, color: .red)
        #expect(full.bar.animation(forKey: PadProgressNSView.animationKey) == nil)
        #expect((full.bar.value(forKeyPath: "transform.scale.x") as? Double) == 1)
    }

    @Test func otherTracksAreNotPublished() {
        let (d, _, setNow) = make()
        let a = UUID(), b = UUID()
        d.set(b, step: 4)
        var bPublished = 0
        let sub = d.playhead(for: b).objectWillChange.sink { bPublished += 1 }
        d.schedule(a, step: 1, at: 1_000)
        setNow(1_000)
        d.deliverDue()
        #expect(bPublished == 0)
        _ = sub
    }

    @Test func cancelDropsEverythingNotYetShown() {
        let (d, _, setNow) = make()
        let a = UUID()
        d.schedule(a, step: 5, at: 1_500)
        d.cancelPending()
        setNow(9_000)
        d.deliverDue()
        #expect(d.step(of: a) == -1)
    }

    @Test func patternSwitchKeepsTheNewPatternsHeadsAndPending() {
        let (d, _, setNow) = make()
        let old = UUID(), new = UUID()
        d.set(old, step: 2); d.set(new, step: 0)
        d.schedule(old, step: 3, at: 1_200)
        d.schedule(new, step: 1, at: 1_200)
        d.clearAll(except: [new])
        #expect(d.step(of: old) == -1 && d.step(of: new) == 0)
        setNow(1_200)
        d.deliverDue()
        #expect(d.step(of: old) == -1, "verspätetes Update des alten Patterns verworfen")
        #expect(d.step(of: new) == 1)
    }

    @Test func outOfOrderUpdatesAreSorted() {
        let (d, _, setNow) = make()
        let a = UUID()
        d.schedule(a, step: 2, at: 1_300)
        d.schedule(a, step: 1, at: 1_200)
        setNow(1_250)
        d.deliverDue()
        #expect(d.step(of: a) == 1)
        setNow(1_300)
        d.deliverDue()
        #expect(d.step(of: a) == 2)
    }

    @Test func queueIsBounded() {
        let (d, _, _) = make()
        let a = UUID()
        for i in 0..<(PlaybackDisplayState.capacity + 100) { d.schedule(a, step: i % 200, at: 10_000 + UInt64(i)) }
        #expect(d.pending.count <= PlaybackDisplayState.capacity)
        // Überlast zieht nichts vor: alle Updates liegen in der Zukunft (Codex AR-04).
        #expect(d.step(of: a) == -1)
    }

    /// Codex AR-03: ein ausstehendes Update einer gelöschten Spur legt deren Playhead nicht
    /// wieder an.
    @Test func pruneAlsoDropsPendingUpdates() {
        let (d, _, setNow) = make()
        let a = UUID(), b = UUID()
        d.schedule(a, step: 2, at: 5_000)
        d.schedule(b, step: 3, at: 5_000)
        d.prune(keeping: [a])
        setNow(6_000)
        d.deliverDue()
        #expect(d.step(of: a) == 2)
        #expect(d.step(of: b) == -1)
        #expect(d.pending.isEmpty)
    }

    @Test func pruneRemovesGoneTracks() {
        let (d, _, _) = make()
        let a = UUID(), b = UUID()
        let ha = d.playhead(for: a)
        d.set(b, step: 1)
        d.prune(keeping: [a])
        #expect(d.playhead(for: a) === ha)
        #expect(d.step(of: b) == -1)
    }
}

/// Codex AR-02: der Clear nach Gate-Dauer trifft nur den Anschlag, der ihn geplant hat.
@MainActor
struct FiredNotesGenerationTests {
    @Test func identicalNewerHitSurvivesOlderClear() {
        let vm = TrackViewModel(data: TrackData(name: "T"))
        let g1 = vm.setFiredNotes([60])
        let g2 = vm.setFiredNotes([60])
        vm.clearFiredNotes(generation: g1)
        #expect(vm.lastFiredNotes == [60])
        vm.clearFiredNotes(generation: g2)
        #expect(vm.lastFiredNotes.isEmpty)
    }
}

/// Wiedergabe ohne Ton (kein Rack-Kanal, kein Audiogerät): Einfügen einer Spur schaltet die
/// LEDs der übrigen Spuren nicht mehr dunkel (Codex GUI-P04), die neue Spur leuchtet mit.
@MainActor
@Suite(.serialized) struct PlaybackDisplayEngineTests {
    @Test func insertingATrackKeepsTheOthersLit() async throws {
        let engine = SequencerEngine()
        engine.play()
        defer { engine.stop() }
        let before = engine.currentPattern.tracks.map(\.id)
        func lit(_ ids: [UUID]) -> Bool { ids.allSatisfy { engine.playbackDisplay.step(of: $0) >= 0 } }
        var waited = 0
        while !lit(before), waited < 60 { try await Task.sleep(nanoseconds: 50_000_000); waited += 1 }
        #expect(lit(before), "Playheads laufen")
        _ = engine.addTrack(kind: .step)
        #expect(lit(before), "übrige Spuren bleiben beleuchtet")
        let added = try #require(engine.currentPattern.tracks.map(\.id).first { !before.contains($0) })
        waited = 0
        while engine.playbackDisplay.step(of: added) < 0, waited < 60 {
            try await Task.sleep(nanoseconds: 50_000_000); waited += 1
        }
        #expect(engine.playbackDisplay.step(of: added) >= 0, "neue Spur leuchtet mit")
        engine.stop()
        #expect(engine.currentPattern.tracks.allSatisfy { engine.playbackDisplay.step(of: $0.id) == -1 })
    }
}
