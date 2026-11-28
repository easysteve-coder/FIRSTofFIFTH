import Testing
import Foundation
import AppKit
import SwiftUI
@testable import VintageSequencer

/// v1.20.13: ein Faderzug baut nur den eigenen Kanalzug neu, nicht alle (Vergleichsgrenze
/// `ChannelStrip: Equatable`); der Summenfader keinen.
@MainActor
struct MixerObservationTests {
    @Test func faderMoveRebuildsOnlyItsStrip() async throws {
        let engine = SequencerEngine()
        var ids: [UUID] = []
        for i in 0..<6 { if let id = engine.rack.addChannel(name: "K\(i)") { ids.append(id) } }
        try #require(ids.count == 6)
        let host = NSHostingView(rootView: MixerDock()
            .environmentObject(engine)
            .environment(\.sequencerEngine, engine))
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 460),
                           styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = host
        defer { win.contentView = nil }
        func frame() async throws {
            host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        // Einschwingen: Plug-in-Liste und Audiostart kommen verzögert (unter Last spät) und bauen
        // berechtigt alle Züge neu. Gemessen wird erst, wenn fünf Bilder lang nichts mehr läuft.
        var last = -1, quiet = 0, waited = 0
        while quiet < 5, waited < 250 {
            try await frame(); waited += 1
            let now = BodyRunCounter.shared.total("ChannelStrip")
            quiet = now == last ? quiet + 1 : 0
            last = now
        }
        let before = BodyRunCounter.shared.total("ChannelStrip")
        #expect(before >= 6, "alle Kanalzüge gebaut")

        for f in 0..<5 {
            engine.rack.setVolume(ids[2], 0.3 + Float(f) / 10)
            try await frame()
        }
        let afterFader = BodyRunCounter.shared.total("ChannelStrip")
        #expect(afterFader - before <= 5, "je Faderbild höchstens der bewegte Zug (\(afterFader - before))")

        for f in 0..<5 {
            engine.rack.setMasterVolume(0.3 + Float(f) / 10)
            try await frame()
        }
        #expect(BodyRunCounter.shared.total("ChannelStrip") == afterFader, "Summenfader baut keinen Kanalzug")
    }
}
