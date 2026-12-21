import SwiftUI
import AppKit

// MARK: - Positionsanzeige (v1.18.21, Tempo und Taktart darin seit v1.18.22)
//
// Wie in Logic: Takt.Schlag.Teil.Tick oder Laufzeit, Taktart und Tempo in EINER Anzeige. Das
// Tempo wird dort bedient (Ziehen, Doppelklick zum Eintippen, ▲▼, TAP) — der frühere
// BPM-Drehregler entfällt (Stephan: „der analoge drehregler für bpm wirkt jetzt ästhetisch
// deplatziert").
//
// Quelle der Position ist `HostSync.state(at: jetzt)` — dieselbe Musikposition, die Plug-ins
// bekommen. Die Anker liegen schon auf den geplanten Ausgabezeiten, daher kein weiterer
// Vorlaufabzug (Codex KT-04): angezeigt wird die nominelle FoF-Ausgabe, bei EXT die verzögerte
// FoF-Ausgabe, nicht die Position des Masters. Nach Stop bleibt die Endposition stehen.
//
// Nur die Positionsziffern laufen mit 30 Hz neu (TimelineView, nur bei laufendem Transport);
// sie lesen Atomics, kein `@Published` der Engine. Seit v1.20.10 als Textebenen am Anzeigetakt
// des Fensters (`PositionReadoutLayer.swift`): eine TimelineView weckte jedes Bild das ganze Fenster.

struct PositionDisplayView: View {
    let hostSync: HostSync
    @EnvironmentObject private var engine: SequencerEngine
    @EnvironmentObject private var ts: TransportState
    @AppStorage("positionShowsTime") private var showsTime = false
    @AppStorage("showTooltips") private var showTooltips = true
    @AppStorage("appLanguage") private var lang = "en"
    @State private var showGrouping = false
    private var s: Str { Str(lang) }
    private func tip(_ text: String) -> String { showTooltips ? text : "" }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Button { showsTime.toggle() } label: {
                    PositionReadoutHost(hostSync: hostSync, transport: ts, showsTime: showsTime, lang: lang)
                        .frame(width: PositionReadoutView.contentSize.width,
                               height: PositionReadoutView.contentSize.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.fullArea)
                .help(tip(showsTime ? s.positionTimeHelp : s.positionBarsHelp))
                .accessibilityIdentifier("positionDisplay")

                HStack(alignment: .center, spacing: 10) {
                    meterKey
                    TempoField(bpm: ts.bpm, set: { engine.setBPM($0) }, help: tip(s.tempoFieldHelp))
                    VStack(spacing: 0) {
                        Button("▲") { engine.setBPM(ts.bpm.rounded(.down) + 1) }
                            .buttonStyle(.fullArea)
                        Button("▼") { engine.setBPM(ts.bpm.rounded(.up) - 1) }
                            .buttonStyle(.fullArea)
                    }
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundColor(VintageTheme.textSecondary)
                    .fixedSize()
                    SectionTempoBadge(songState: engine.songState, transport: ts)
                }
            }
            TapButton(set: { engine.setBPM($0) })
                .help(tip(s.tapTempoTooltip))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(GlassDisplayBackground())
    }

    // MARK: Taktart

    /// Taktart des aktuellen Patterns (v1.18.24). Ab v1.20.62 nur im Stillstand änderbar
    /// (Entscheidung Stephan); während der Wiedergabe zeigt das Menü nur den Hinweis.
    private var meterKey: some View {
        let pending = ts.pendingTimeSignature
        let base = pending ?? ts.timeSignature
        @discardableResult func set(_ m: TimeSignature) -> Bool { engine.setTimeSignatureUndoable(m, actionName: s.undoTimeSignature) }
        return MenuKey(menu: {
            guard engine.canChangeMeter else { return .of([.note(s.meterStopFirst)]) }
            var items: [NSMenuItem] = TimeSignature.choices.map { m in
                ClosureMenuItem(title: m.label,
                                checked: m.numerator == base.numerator && m.denominator == base.denominator) { set(m) }
            }
            // Gruppierung (v1.18.30, Konzept §10 L5): gängige Aufteilungen, sonst „Eigene…".
            let choices = TimeSignature.groupingChoices(numerator: base.numerator)
            if base.numerator >= 4 {
                items += [.separator(), .note(s.groupingHeader),
                          ClosureMenuItem(title: s.groupingNone, checked: base.grouping == nil) {
                              var m = base; m.grouping = nil; set(m)
                          }]
                items += choices.map { g in
                    ClosureMenuItem(title: TimeSignature.groupingText(g), checked: base.grouping == g) {
                        var m = base; m.grouping = g; set(m)
                    }
                }
                let custom = base.grouping.map { g in !choices.contains(g) } ?? false
                items.append(ClosureMenuItem(title: s.groupingCustom, checked: custom) { showGrouping = true })
            }
            return .of(items)
        }) {
            HStack(spacing: 3) {
                Text(ts.timeSignature.displayLabel)
                if let pending {
                    Text("▸ " + pending.displayLabel).foregroundColor(VintageTheme.textSecondary)
                }
            }
            .font(.system(size: 13, weight: .semibold, design: .monospaced))
            .foregroundColor(VintageTheme.textAmber)
            .padding(.horizontal, 4)
            .overlay(RoundedRectangle(cornerRadius: 2)
                .stroke(VintageTheme.textAmber.opacity(0.35), lineWidth: 1))
        }
        .fixedSize()
        .popover(isPresented: $showGrouping, arrowEdge: .bottom) {
            GroupingPopover(meter: base, s: s) { g in var m = base; m.grouping = g; return set(m) }
        }
        .help(tip(pending.map { s.timeSignaturePending(ts.timeSignature, $0) }
                  ?? s.timeSignatureHelp + " — " + s.meterBeatUnit(ts.timeSignature)))
        .accessibilityLabel(s.undoTimeSignature)
        .accessibilityValue(ts.timeSignature.label)
    }
}

// MARK: - Gruppierung

/// Eigene Gruppierung eingeben, z. B. „5+2" (v1.18.30). Gültig, wenn die Summe den Zähler
/// ergibt (2…8 Gruppen); sonst bleibt das Feld offen mit Hinweis.
private struct GroupingPopover: View {
    let meter: TimeSignature
    let s: Str
    let apply: ([Int]) -> Bool
    @State private var text = ""
    @State private var invalid = false
    @State private var refused = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(s.groupingHeader).font(VintageTheme.monoBold).foregroundColor(VintageTheme.textAmber)
            TextField(meter.grouping.map(TimeSignature.groupingText) ?? "3+4", text: $text)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13, design: .monospaced))
                .frame(width: 160)
                .onSubmit(commit)
            Text(refused ? s.meterStopFirst : invalid ? s.groupingInvalid(meter.numerator) : s.groupingHint(meter.numerator))
                .font(VintageTheme.monoSmall)
                .foregroundColor(invalid || refused ? .red : VintageTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 200, alignment: .leading)
            HStack {
                Spacer()
                Button("OK", action: commit).keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
        .onAppear { text = meter.grouping.map(TimeSignature.groupingText) ?? "" }
    }

    private func commit() {
        guard let g = TimeSignature.parseGrouping(text),
              TimeSignature.isValidGrouping(g, numerator: meter.numerator) else { invalid = true; refused = false; return }
        invalid = false
        // Abgelehnt (Wiedergabe läuft): Text bleibt stehen, Hinweis im Feld (R18-03).
        guard apply(g) else { refused = true; return }
        dismiss()
    }
}

// MARK: - Tempofeld

/// Tempo wie in Logic: senkrecht ziehen ändert um 1 BPM je 4 Punkte (⇧: 0,1), Doppelklick
/// öffnet die Eingabe. 20…300 BPM (`SequencerEngine.setBPM` begrenzt).
private struct TempoField: View {
    let bpm: Double
    let set: (Double) -> Void
    let help: String
    @State private var dragStart: Double?
    @State private var editing = false
    @State private var text = ""

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(String(format: "%.2f", bpm))
                .font(.system(size: 15, weight: .semibold, design: .monospaced))
            Text("BPM").font(.system(size: 8, design: .monospaced))
        }
        .foregroundColor(VintageTheme.textAmber)
        .monospacedDigit()
        .fixedSize()
        .contentShape(Rectangle())
        .onHover { inside in inside ? NSCursor.resizeUpDown.push() : NSCursor.pop() }
        .gesture(DragGesture(minimumDistance: 2)
            .onChanged { v in
                let start = dragStart ?? bpm
                if dragStart == nil { dragStart = bpm }
                let fine = NSEvent.modifierFlags.contains(.shift)
                let delta = -Double(v.translation.height) / 4 * (fine ? 0.1 : 1)
                set(((start + delta) * (fine ? 10 : 1)).rounded() / (fine ? 10 : 1))
            }
            .onEnded { _ in dragStart = nil })
        .onTapGesture(count: 2) { text = String(format: "%.2f", bpm); editing = true }
        .popover(isPresented: $editing, arrowEdge: .bottom) {
            TextField("", text: $text, onCommit: {
                if let v = Double(text.replacingOccurrences(of: ",", with: ".")) { set(v) }
                editing = false
            })
            .font(.system(size: 13, design: .monospaced))
            .frame(width: 80)
            .padding(8)
        }
        .help(help)
        .accessibilityLabel("BPM")
        .accessibilityValue(String(format: "%.2f", bpm))
    }
}

// MARK: - Abschnittstempo

/// Tempo des spielenden Abschnitts, wenn es vom Projekttempo abweicht (v1.20.315). Blatt-View: beobachtet nur den
/// Song-Zustand (spielende Szene) und den Transport; die Engine liefert das Tempo der Sitzung (`sceneTempo`).
private struct SectionTempoBadge: View {
    @ObservedObject var songState: SongState
    @ObservedObject var transport: TransportState
    @EnvironmentObject private var engine: SequencerEngine
    @AppStorage("appLanguage") private var lang = "en"
    @AppStorage("showTooltips") private var showTooltips = true

    var body: some View {
        let s = Str(lang)
        let t = songState.playingScene.map { engine.sceneTempo($0) } ?? 0
        if transport.isPlaying, t > 0, abs(t - transport.bpm) > 0.005 {
            Text(s.sectionTempoBadge(t))
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(VintageTheme.textAmber)
                .fixedSize()
                .help(showTooltips ? s.sectionTempoBadgeTip : "")
        }
    }
}

// MARK: - TAP

private struct TapButton: View {
    let set: (Double) -> Void
    @State private var taps: [Date] = []

    var body: some View {
        Button("TAP") {
            let now = Date()
            taps = (taps + [now]).filter { now.timeIntervalSince($0) < 3.0 }
            guard taps.count >= 2 else { return }
            let intervals = zip(taps, taps.dropFirst()).map { $1.timeIntervalSince($0) }
            set(60.0 / (intervals.reduce(0, +) / Double(intervals.count)))
        }
        .buttonStyle(VintageSmallButtonStyle(isActive: false, accent: VintageTheme.amber))
        .fixedSize()
    }
}
