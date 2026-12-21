import SwiftUI
import Combine

// MARK: - Lineare Spuren in der Pattern-Ansicht (v1.20.318)
//
// Stephan: „wenn ich einen linearen Track erzeuge, soll der auch in der Pattern View angezeigt werden“. Unter den
// Spuren des Patterns je lineare Audio- und MIDI-Spur eine Zeile: links derselbe Kopf wie im Arrangement, rechts
// der Ausschnitt des Abschnitts, der gerade spielt (im Stillstand der an der Startposition) — Audio als Wellenform,
// MIDI als Noten. Die Zeilen beobachten nur Spurlisten, Song und Transport; der Ausschnitt wechselt mit dem
// Abschnitt, nicht mit jedem Bild.

/// Ausschnitt des Stücks, den die Zeilen zeigen: ein Abschnitt in Pulsen.
struct PatternSectionWindow: Equatable {
    let start: Int
    let pulses: Int

    /// Abschnitt, der spielt; im Stillstand der an der Startposition; nil ohne Song.
    static func current(_ layout: ArrangementLayout, playingScene: Int?, startBar: Int) -> PatternSectionWindow? {
        let sections = layout.sections
        guard !sections.isEmpty else { return nil }
        let sec = playingScene.flatMap { p in sections.first { $0.scene == p } }
            ?? sections.first { startBar >= $0.startBar && startBar < $0.startBar + $0.bars }
            ?? sections[0]
        return PatternSectionWindow(start: sec.startPulse, pulses: max(1, sec.pulses))
    }

    /// Arrangement (Codex 118 §.404): der Clip an der Stelle über seine ganze Dauer, auch über Kartenpunkte hinweg.
    /// In einer Lücke kein erfundener Pattern-Bezug: die Lücke bis zum nächsten Clip, hinter dem letzten der Takt
    /// an der Stelle. `pulse`: spielende Stelle, im Stillstand der Startpunkt.
    static func current(_ a: ArrangementModel, pulse: Int) -> PatternSectionWindow {
        let bar = a.barContaining(Double(max(0, pulse)))
        func window(_ from: Int, _ to: Int) -> PatternSectionWindow {
            let s = a.pulse(ofBar: from) ?? 0, e = a.pulse(ofBar: max(from + 1, to)) ?? s + 1
            return PatternSectionWindow(start: s, pulses: max(1, e - s))
        }
        if let c = a.clips.first(where: { $0.startBar <= bar && bar < $0.endBar }) { return window(c.startBar, c.endBar) }
        let before = a.clips.filter { $0.endBar <= bar }.map(\.endBar).max() ?? 0
        if let next = a.clips.filter({ $0.startBar > bar }).map(\.startBar).min() { return window(before, next) }
        return window(bar, bar + 1)
    }

    /// Lage `x` (0…1) eines Pulses im Ausschnitt.
    func fraction(_ pulse: Double) -> Double { (pulse - Double(start)) / Double(pulses) }
}

struct LinearPatternRows: View {
    @ObservedObject var rows: LinearRowsState
    @ObservedObject var midi: LinearMIDIState
    @ObservedObject var songState: SongState
    @ObservedObject var transport: TransportState
    @ObservedObject var record: MIDIRecordState
    @EnvironmentObject private var engine: SequencerEngine
    /// Hörbare Stelle im Lauf (Arrangement), gemeldet vom Abspielpunkt, sobald sie den Ausschnitt verlässt.
    @StateObject private var follow = PatternWindowFollow()

    var body: some View {
        content
            .onChange(of: transport.isPlaying) { _ in follow.reset() }
    }

    @ViewBuilder private var content: some View {
        let layout = engine.arrangementLayout()
        // Gemeldete Stelle nur für einen laufenden Song mit Anker (Codex 141): eine Pattern-Schleife zeigt den Startpunkt.
        let audible = transport.isPlaying && engine.songRunAnchor != nil ? follow.pulse : nil
        let window = engine.patternSectionWindow(layout, audible: audible)
        let time = RegionTime(bpm: transport.bpm, map: engine.displayTempoMap(layout, song: songState.song))
        ForEach(rows.rows) { row in
            LinearPatternRow(height: ArrangementView.linearRowHeight, color: row.color,
                             window: window, follow: follow, drop: { urls, pulse, doc in engine.dropFiles(urls, onAudioTrack: row.id, atPulse: pulse, document: doc) }) {
                LinearAudioHeaderRow(row: row, armed: rows.armed.contains(row.id), playing: transport.isPlaying)
            } content: {
                if let window {
                    LinearPatternAudioBody(row: row, window: window, time: time)
                    if rows.armed.contains(row.id) {
                        LinearLiveTakeHost(wave: engine.rack.linear.liveTake(row.id),
                                           time: engine.liveTakeTime(bpm: transport.bpm, stored: time),
                                           origin: Double(window.start), windowPulses: Double(window.pulses), color: row.color)
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        ForEach(midi.tracks, id: \.id) { t in
            LinearPatternRow(height: ArrangementView.linearRowHeight, color: LinearMIDILanes.color(t),
                             window: window, follow: follow, drop: { urls, pulse, doc in engine.dropFiles(urls, onMIDITrack: t.id, atPulse: pulse, document: doc) }) {
                LinearMIDIHeaderRow(t: t, armed: record.armedTrackID == t.id, playing: transport.isPlaying)
                    .frame(maxHeight: .infinity, alignment: .top)
            } content: {
                if let window { LinearPatternMIDIBody(track: t, regions: t.lane.regions, window: window) }
            }
        }
    }
}

/// Rahmen einer Zeile wie bei den Loop-Spuren: Kopf, Trennlinie, Inhalt.
private struct LinearPatternRow<Header: View, Content: View>: View {
    let height: CGFloat
    let color: Color
    /// Dateien hineinziehen (v1.20.319): Lage im gezeigten Abschnitt.
    let window: PatternSectionWindow?
    let follow: PatternWindowFollow
    /// Dateien, Puls und Projekt beim Loslassen (R74-09).
    let drop: ([URL], Double, UInt64) -> Void
    @EnvironmentObject private var engine: SequencerEngine
    @State private var targeted = false
    @ViewBuilder let header: () -> Header
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 0) {
            header()
                .frame(width: VintageTheme.trackHeaderWidth, height: height)
            Rectangle().fill(color.opacity(0.45)).frame(width: 1)
            ZStack(alignment: .topLeading) { content() }
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .background(GridWellSurface())
                .overlay(playhead)
                .clipped()
                .overlay(dropTarget)
        }
        .background(VintageTheme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(color.opacity(0.35), lineWidth: 1))
    }

    /// Abspielpunkt im gezeigten Abschnitt (v1.20.332), wie im Arrangement.
    @ViewBuilder private var playhead: some View {
        if let window {
            // Arrangement: Wiedergabefassung und Modell-Cycle (Codex 118 §.404).
            let layout = engine.arrangementModel != nil ? engine.playbackLayout() : engine.arrangementLayout()
            let cycle = engine.arrangementModel?.cycle ?? engine.songState.song.cycle
            ArrangementPlayheadHost(hostSync: engine.rack.hostSync, engine: engine, layout: layout, pointsPerPulse: 0,
                                    cycle: layout.cyclePulses(cycle), window: window,
                                    onOutside: engine.arrangementModel == nil ? nil : { [follow] p in follow.report(p) })
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder private var dropTarget: some View {
        if let window {
            GeometryReader { geo in
                Color.clear
                    .contentShape(Rectangle())
                    .modifier(DropHighlight(active: targeted))
                    .onDrop(of: FileDrop.types, isTargeted: $targeted) { providers, loc in
                        let pulse = Double(window.start) + Double(loc.x / max(1, geo.size.width)) * Double(window.pulses)
                        let document = engine.rack.linear.document
                        return FileDrop.load(providers) { drop($0, pulse, document) }
                    }
            }
        }
    }
}

/// Regionen der Audiospur im Ausschnitt, mit Wellenform.
private struct LinearPatternAudioBody: View {
    let row: LinearRowsState.Row
    let window: PatternSectionWindow
    let time: RegionTime

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .topLeading) {
                ForEach(row.regions) { reg in
                    let len = time.pulses(Double(reg.length), at: reg.start, rate: reg.sampleRate)
                    let x0 = window.fraction(reg.start), x1 = window.fraction(reg.start + len)
                    if x1 > 0, x0 < 1 {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(row.color.opacity(0.3))
                            .overlay(RegionWaveform(file: reg.file, offset: reg.offset, length: reg.length, gain: reg.gain,
                                                    fadeIn: reg.fadeIn, fadeOut: reg.fadeOut))
                            .overlay(RoundedRectangle(cornerRadius: 3).stroke(row.color.opacity(0.8), lineWidth: 1))
                            .frame(width: max(2, CGFloat(x1 - x0) * w), height: geo.size.height - 8)
                            .offset(x: CGFloat(x0) * w, y: 4)
                    }
                }
            }
            .frame(width: w, height: geo.size.height, alignment: .topLeading)
        }
        .allowsHitTesting(false)
    }
}

/// Noten der MIDI-Spur im Ausschnitt.
private struct LinearPatternMIDIBody: View {
    let track: TrackData
    let regions: [MIDIRegion]
    let window: PatternSectionWindow

    var body: some View {
        WideCanvas { ctx, size in
            let tpp = Double(MIDITime.ticksPerPulse)
            let lo = Double(window.start) * tpp, hi = Double(window.start + window.pulses) * tpp
            var notes: [(start: Double, end: Double, pitch: Int, muted: Bool)] = []
            for r in regions where Double(r.end) > lo && Double(r.start) < hi {
                // Region als Kasten im Ausschnitt.
                let rx0 = max(0, (Double(r.start) - lo) / (hi - lo)), rx1 = min(1, (Double(r.end) - lo) / (hi - lo))
                let box = CGRect(x: rx0 * size.width, y: 3, width: max(1, (rx1 - rx0) * size.width), height: size.height - 6)
                ctx.fill(Path(roundedRect: box, cornerRadius: 3),
                         with: .color(LinearMIDILanes.color(track).opacity(r.isMuted ? 0.1 : 0.22)))
                for n in r.notes where n.start < r.length {
                    let a = Double(r.start + n.start), b = Double(r.start + min(r.length, n.start + n.length))
                    if b > lo, a < hi { notes.append((a, b, n.pitch, r.isMuted)) }
                }
            }
            guard let pLo = notes.map(\.pitch).min(), let pHi = notes.map(\.pitch).max() else { return }
            let span = CGFloat(max(12, pHi - pLo + 1))
            let h = size.height - 12
            for n in notes {
                let x = CGFloat((n.start - lo) / (hi - lo)) * size.width
                let len = max(1.5, CGFloat((n.end - n.start) / (hi - lo)) * size.width)
                let y = 6 + h - CGFloat(n.pitch - pLo + 1) / span * h
                ctx.fill(Path(CGRect(x: x, y: y, width: len, height: 2.5)),
                         with: .color(.white.opacity(n.muted ? 0.3 : 0.85)))
            }
        }
        .allowsHitTesting(false)
    }
}

extension SequencerEngine {
    /// Ausschnitt der linearen Zeilen in der Pattern-Ansicht: im Arrangement aus den Clips des Modells an der spielenden
    /// Stelle (im Stillstand am Startpunkt), sonst der Abschnitt des Songs.
    /// `audible`: hörbare Stelle im Lauf (samt Eintritt, Sprung, Cycle), gemeldet vom Abspielpunkt; sonst der Startpunkt.
    func patternSectionWindow(_ layout: ArrangementLayout, audible: Int? = nil) -> PatternSectionWindow? {
        let st = songState
        guard let a = arrangementModel else {
            return PatternSectionWindow.current(layout, playingScene: st.playingScene, startBar: st.startBar)
        }
        return PatternSectionWindow.current(a, pulse: audible ?? a.pulse(ofBar: st.startBar) ?? 0)
    }
}

/// Hörbare Stelle für den Ausschnitt der Pattern-Zeilen (Arrangement, Codex 140). Gemeldet nur, wenn der Abspielpunkt
/// den gezeigten Ausschnitt verlässt; der neue Ausschnitt enthält sie, die Meldungen hören damit auf.
final class PatternWindowFollow: ObservableObject {
    @Published private(set) var pulse: Int? = nil
    func reset() { if pulse != nil { pulse = nil } }
    func report(_ p: Int) {
        guard p != pulse else { return }
        DispatchQueue.main.async { [weak self] in if self?.pulse != p { self?.pulse = p } }
    }
}
