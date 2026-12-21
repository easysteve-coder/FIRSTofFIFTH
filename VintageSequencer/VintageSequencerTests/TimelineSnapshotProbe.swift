import Testing
import Foundation
import SwiftUI
import AppKit
@testable import VintageSequencer

/// Nur lokal: rendert die Zeitachse in ein Bild (Umgebungsvariable FOF_SHOT_DIR), ohne Prüfung.
@MainActor @Suite(.serialized) struct TimelineSnapshotProbe {
    @Test func render() async throws {
        guard let dir = ProcessInfo.processInfo.environment["FOF_SHOT_DIR"] else { return }
        let e = SequencerEngine()
        var a = ArrangementModel()
        a.clips = [ArrangementClip(startBar: 2, bars: 4, pattern: 0), ArrangementClip(startBar: 6, bars: 2, pattern: 1, phase: .continuous)]
        a.markers = [ArrangementMarker(bar: 0, name: "Intro"), ArrangementMarker(bar: 6, name: "Chorus")]
        a.meters = [MeterPoint(bar: 0, meter: .common), MeterPoint(bar: 6, meter: TimeSignature(numerator: 7, denominator: 8))]
        a.tempi = [TempoPoint(pulse: 0, bpm: 120), TempoPoint(pulse: 4 * 96, bpm: 96)]
        a.cycle = SongCycle(startBar: 2, endBar: 6, enabled: true)
        e._installArrangement(a)
        _ = e.rack.addLinearChannel(name: "FTFR")
        let view = ArrangementTimelineView(songState: e.songState).environmentObject(e)
            .frame(width: 1100, height: 420)
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: 1100, height: 420)
        let win = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 300_000_000)
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("timeline.png"))
    }
}

/// Der Kopf einer linearen Audiospur passt in die Kopfspalte (18.12.2026: zu breit schob die ganze Spalte nach links).
@MainActor @Suite(.serialized) struct LinearHeaderWidthTests {
    @Test func audioHeaderFitsTheHeaderColumn() async throws {
        let e = SequencerEngine()
        _ = try #require(e.rack.addLinearChannel(name: "FTFR"))
        let saved = UserDefaults.standard.string(forKey: "appLanguage")
        defer { UserDefaults.standard.set(saved, forKey: "appLanguage") }
        for lang in ["en", "de"] {
            UserDefaults.standard.set(lang, forKey: "appLanguage")
            let host = NSHostingView(rootView: LinearHeaders(rows: e.rack.linear.rows, transport: e.transportState)
                .environmentObject(e))
            host.layoutSubtreeIfNeeded()
            #expect(host.fittingSize.width <= VintageTheme.trackHeaderWidth, "\(lang): \(host.fittingSize.width)")
        }
    }
}

/// Spurhöhe im Arrangement (v1.20.440): Kopf und Spur jeder linearen Spur haben bei jedem Faktor dieselbe Höhe, sonst
/// verrutschen die Zeilen gegeneinander.
@MainActor @Suite(.serialized) struct ArrangementTrackHeightTests {
    private func height<V: View>(_ v: V, _ e: SequencerEngine, _ scale: CGFloat) -> CGFloat {
        let host = NSHostingView(rootView: v.frame(width: 400).environment(\.arrangementTrackScale, scale).environmentObject(e))
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    @Test func headersAndLanesKeepTheSameHeight() throws {
        let e = SequencerEngine()
        _ = try #require(e.rack.addLinearChannel(name: "FTFR"))
        e.undoManager = nil
        _ = try #require(e.addLinearMIDITrackUndoable(actionName: "x"))
        let r = ArrangementView.trackScaleRange
        for scale in [CGFloat(r.lowerBound), 1, 1.7, CGFloat(r.upperBound)] {
            let layout = e.playbackLayout()
            let audioHead = height(LinearHeaders(rows: e.rack.linear.rows, transport: e.transportState), e, scale)
            let audioLane = height(LinearLanes(rows: e.rack.linear.rows, transport: e.transportState, pointsPerPulse: 1,
                                               startPulse: 0, layout: layout, song: e.playSong,
                                               selection: e.regionSelection), e, scale)
            let midiHead = height(LinearMIDIHeaders(state: e.linearMIDI, record: e.midiRecorder.state,
                                                    transport: e.transportState), e, scale)
            let midiLane = height(LinearMIDILanes(state: e.linearMIDI, layout: layout, pointsPerPulse: 1,
                                                          selection: e.regionSelection), e, scale)
            #expect(audioHead == audioLane, "Audio bei \(scale): \(audioHead) / \(audioLane)")
            #expect(midiHead == midiLane, "MIDI bei \(scale): \(midiHead) / \(midiLane)")
            #expect(audioLane == ArrangementView.linearRowHeight(scale) && midiLane == ArrangementView.rowHeight(scale))
            // Unabhängige Untergrenze (Codex 157/158): der Audio-Kopf braucht seine volle Höhe für die zweite Reihe.
            #expect(audioLane >= 62, "Audio bei \(scale): \(audioLane)")
            let natural = NSHostingView(rootView: LinearHeaders(rows: e.rack.linear.rows, transport: e.transportState)
                .environment(\.arrangementTrackScale, 1).environmentObject(e).fixedSize())
            natural.layoutSubtreeIfNeeded()
            #expect(audioHead >= natural.fittingSize.height - 0.5, "Kopfinhalt \(natural.fittingSize.height) passt in \(audioHead)")
        }
    }
}
