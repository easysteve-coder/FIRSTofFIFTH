import Foundation
import AppKit
import SwiftUI
import Combine

// MARK: - Werkzeuge auf Regionen (v1.20.466–468, Docs/WERKZEUGE.md)
//
// Rechtsklick auf eine lineare Audio-Region ▸ Werkzeuge ▸ <Name>: FoF schreibt den Ausschnitt der Region als
// Eingabe, startet das Werkzeug (Fortschritt im eigenen Fenster, Abbrechen) und zeigt danach immer eine Vorschau
// (was entsteht; mit Tempo: halbes/doppeltes Tempo, Taktanfang verschieben, Region ausrichten). „Übernehmen“ schreibt
// alles als **einen** Undo-Schritt oder gar nichts.
//
// Nach Codex 173 (v1.20.468): ein Lauf besitzt Werkzeug und Vorschau bis zum Schluss (kein zweiter Start); Zeiten über
// die Projektkarte (Projekttempo und Tempopunkte), nie das Transporttempo; Quelle vor der Übernahme gegen den
// analysierten Stand geprüft; Dateien vorab vollständig gelesen (sonst nichts übernehmen); Arbeitsordner entfernt.

/// Einstellungen der Vorschau, die die Übernahme verändert.
struct ToolApplyOptions: Equatable {
    /// Faktor auf das erkannte Tempo (½, 1, 2).
    var tempoFactor: Double = 1
    /// Verschiebung des ersten Taktanfangs in Zählzeiten (1/Nenner).
    var beatShift: Int = 0
    /// Quell-Region so verschieben, dass der erste Taktanfang auf einem Takt liegt.
    var alignRegion = true
    var destination: InstrumentChoice = .external
}

/// Quelle eines Werkzeuglaufs: die analysierte Fassung der Region.
struct ToolSource {
    let track: UUID
    let region: UUID
    let file: String
    let offset: Int
    let length: Int
    let startPulse: Double
    let name: String
    let meter: TimeSignature
}

extension SequencerEngine {
    /// Werkzeuge, die Audio annehmen (Main; liest den Werkzeugordner).
    var audioTools: [ToolDescriptor] { ToolCatalog.scan().filter { $0.accepts.contains("audio") } }

    /// Taktart an der Lage `pulse` (Arrangement, sonst Projekt).
    func meterAt(pulse: Double) -> TimeSignature {
        guard let model = songState.arrangement else { return timeSignature }
        return model.meter(atBar: model.barContaining(pulse))
    }

    /// Werkzeug auf eine Audio-Region der linearen Spur `track` anwenden (Main).
    func runTool(_ tool: ToolDescriptor, onRegion regionID: UUID, track: UUID) {
        let s = strings
        guard toolJob == nil else { showTransportHint(s.toolBusy); return }
        guard let reg = rack.channel(track)?.audioLinear?.regions.first(where: { $0.id == regionID }) else { return }
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("FoF-Werkzeug-" + UUID().uuidString)
        let job = ToolJob(tool: tool, workDir: base)
        let document = documentEpoch
        let meter = meterAt(pulse: reg.start)
        let source = ToolSource(track: track, region: regionID, file: reg.file, offset: reg.offset, length: reg.length,
                                startPulse: reg.start,
                                name: URL(fileURLWithPath: reg.file).deletingPathExtension().lastPathComponent, meter: meter)
        job.onResult = { [weak self, weak job] result in
            guard let self, let job, self.toolJob === job else { return }
            guard self.documentEpoch == document else { self.endTool(); return }
            let folder = job.resultFolder
            let files = (result.midi ?? []).map { folder.appendingPathComponent($0.file) }
            Task { @MainActor [weak self, weak job] in
                let parsed = await Task.detached(priority: .userInitiated) { files.map(ToolMIDIReader.read) }.value
                guard let self, let job, self.toolJob === job else { return }
                guard self.documentEpoch == document else { self.endTool(); return }
                let channels = parsed.compactMap { $0 }.map { Set($0.map(\.channel)).sorted() }.flatMap { $0 }
                let choice = InstrumentChoice.suggested(drums: channels.contains(10), channels: self.rack.channels,
                                                        installed: channels.contains(10) ? self.rack.installedInstruments() : [])
                let tempo = !channels.isEmpty && self.audioTools.contains { $0.produces.contains("tempo") }
                let preview = ToolResultPreview(result: result, meter: meter, s: s, rack: self.rack,
                                               channels: channels, tempoAvailable: tempo, apply: { [weak self] opts in
                    self?.applyToolResult(result, folder: folder, source: source, toolName: tool.title(s), options: opts,
                                          document: document, parsed: parsed) { [weak self] in self?.endTool() }
                }, discard: { [weak self] in self?.endTool() }, o: ToolApplyOptions(destination: choice))
                self.showToolPanel(title: tool.title(s), preview)
            }
        }
        job.onSettled = { [weak job] in job?.removeWorkDir() }
        toolJob = job
        showToolPanel(title: tool.title(s), ToolProgressView(job: job, s: s, cancel: { [weak self] in
            job.cancel(); self?.endTool(cancelled: true)
        }, close: { [weak self] in self?.endTool() }))
        job.start(input: URL(fileURLWithPath: reg.file), startFrame: Int64(reg.offset), frames: Int64(reg.length),
                  projectBPM: projectBPM, meter: (meter.numerator, meter.denominator),
                  language: UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
    }

    /// Lauf beenden (Main): Fenster zu, Werkzeug frei. Nach Erfolg/Verwerfen räumt FoF den Arbeitsordner hier ab,
    /// nach Fehler/Abbruch der Lauf selbst, sobald der Prozess beendet ist (`onSettled`).
    private func endTool(cancelled: Bool = false) {
        toolWindow?.close(); toolWindow = nil
        if let job = toolJob, job.phase == .finished { job.removeWorkDir() }
        toolJob = nil
    }

    private func showToolPanel<V: View>(title: String, _ view: V) {
        toolWindow?.close()
        let host = NSHostingView(rootView: view)
        let w = NSPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                        styleMask: [.titled, .utilityWindow], backing: .buffered, defer: false)
        w.title = title
        w.contentView = host
        w.isReleasedWhenClosed = false
        w.center()
        w.makeKeyAndOrderFront(nil)
        toolWindow = w
    }

    /// Erkanntes Tempo nach der Vorschau (Median der Tempokurve × Faktor), begrenzt wie das Projekttempo. Viertel/min.
    static func toolTempo(_ r: ToolResult, _ o: ToolApplyOptions) -> Double? {
        guard let t = r.tempo, !t.isEmpty else { return nil }
        let sorted = t.map(\.bpm).sorted()
        return (sorted[sorted.count / 2] * o.tempoFactor).clamped(to: 20...300)
    }

    /// Erster Taktanfang in Sekunden ab Beginn der Eingabe nach der Verschiebung um Zählzeiten (1/Nenner der Taktart),
    /// vor dem Beginn um einen Takt nach hinten gelegt.
    static func toolDownbeat(_ r: ToolResult, _ o: ToolApplyOptions, bpm: Double, meter: TimeSignature) -> Double? {
        guard let first = r.downbeats?.first ?? r.beats?.first, bpm > 0 else { return nil }
        let count = 60 / bpm * 4 / Double(max(1, meter.denominator))
        let bar = count * Double(max(1, meter.numerator))
        var d = first + Double(o.beatShift) * count
        if d < 0 { d += (-d / bar).rounded(.up) * bar }
        return d
    }

    /// Ergebnis übernehmen (Main): alles als ein Undo-Schritt oder nichts. `done` immer genau einmal (Main).
    func applyToolResult(_ r: ToolResult, folder: URL, source: ToolSource, toolName: String,
                         options: ToolApplyOptions = ToolApplyOptions(), document: Int? = nil,
                         parsed: [[ToolMIDIReader.Note]?]? = nil, done: (() -> Void)? = nil) {
        let s = strings
        let doc = document ?? documentEpoch
        let rate = linearImportRate
        let stems = (r.stems ?? []).map { (url: folder.appendingPathComponent($0.file), name: $0.name ?? $0.file) }
        let midis = (r.midi ?? []).map { (url: folder.appendingPathComponent($0.file), name: $0.name ?? $0.file) }
        let audioFolder = FoFFolders.folder(.audio, german: FoFFolders.german)
        func fail(_ why: String) { showTransportHint(s.toolFailed(why)); done?() }
        guard documentEpoch == doc else { done?(); return }
        guard stems.isEmpty || (rate > 0 && audioFolder != nil) else { fail("audio"); return }
        guard sourceUnchanged(source) else { fail(s.toolSourceChanged); return }
        guard rack.channels.count + stems.count <= InstrumentRack.maxChannels,
              linearMIDI.tracks.count + midis.count <= LinearMIDIState.maxTracks else { fail(s.dropNoMoreTracks); return }
        Task { @MainActor [weak self] in
            let (converted, notes) = await Task.detached(priority: .userInitiated) {
                (stems.map { st in audioFolder.flatMap { try? LinearAudioImport.convert(st.url, rate: rate, into: $0) } },
                 parsed ?? midis.map { ToolMIDIReader.read($0.url) })
            }.value
            func discardFiles() { for c in converted.compactMap({ $0 }) { try? FileManager.default.removeItem(at: c.url) } }
            guard let self else { discardFiles(); done?(); return }
            // Alles oder nichts: eine unlesbare Datei oder zu viele Noten verhindern die ganze Übernahme.
            if let i = converted.firstIndex(where: { $0 == nil }) { discardFiles(); fail(stems[i].name); return }
            guard notes.count == midis.count else { discardFiles(); fail(toolName); return }
            if let i = notes.firstIndex(where: { $0?.isEmpty != false || $0!.count > MIDITime.maxNotesPerRegion }) {
                discardFiles(); fail(midis[i].name); return
            }
            guard self.documentEpoch == doc, self.sourceUnchanged(source), abs(self.linearImportRate - rate) < 0.5 || stems.isEmpty else {
                discardFiles(); fail(s.toolSourceChanged); return
            }
            // FoF hat einen Ausgangskanal pro Spur. Gemischte Dateien je Kanal aufteilen.
            var groups: [([ToolMIDIReader.Note], String)] = []
            for (file, list) in zip(midis, notes) {
                let split = Dictionary(grouping: list ?? [], by: \.channel)
                for channel in split.keys.sorted() {
                    let suffix = split.count > 1 ? " · " + s.linearMIDIChannel(channel) : ""
                    groups.append((split[channel] ?? [], file.name + suffix))
                }
            }
            guard self.linearMIDI.tracks.count + groups.count <= LinearMIDIState.maxTracks,
                  self.rack.channels.count + stems.count <= InstrumentRack.maxChannels else {
                discardFiles(); fail(s.dropNoMoreTracks); return
            }
            guard groups.isEmpty || options.destination.available(self.rack, reserving: stems.count) else {
                discardFiles(); fail(s.missingOutput); return
            }
            let skipped = self.commitToolResult(r, source: source, toolName: toolName, options: options,
                                                stems: zip(converted.map { $0! }, stems.map(\.name)).map { ($0.0, $0.1) },
                                                midis: groups,
                                                rate: rate)
            self.showTransportHint(skipped > 0 ? s.toolDoneSkipped(toolName, skipped) : s.toolDone(toolName), beep: false)
            done?()
        }
    }

    /// Quell-Region unverändert seit der Analyse (Datei, Ausschnitt, Lage)?
    private func sourceUnchanged(_ src: ToolSource) -> Bool {
        guard let reg = rack.channel(src.track)?.audioLinear?.regions.first(where: { $0.id == src.region }) else { return false }
        return reg.file == src.file && reg.offset == src.offset && reg.length == src.length && reg.start == src.startPulse
    }

    /// Projektkarte Puls ↔ Sekunde (Projekttempo und Tempopunkte, nie das Transporttempo).
    private var projectTimeMap: TempoMap {
        displayTempoMap(arrangementLayout(), song: song) ?? TempoMap(version: 0, bpm: projectBPM)
    }

    /// Synchrone Übernahme als ein eigener Undo-Schritt. Rückgabe: Zahl übergangener Marker.
    private func commitToolResult(_ r: ToolResult, source: ToolSource, toolName: String, options: ToolApplyOptions,
                                  stems: [((url: URL, frames: Int), String)], midis: [([ToolMIDIReader.Note], String)],
                                  rate: Double) -> Int {
        let action = strings.toolApplied(toolName)
        let um = undoManager
        (um as? DocumentUndoManager)?.closeUsedEventGroup()
        um?.beginUndoGrouping()
        defer {
            um?.setActionName(action); um?.endUndoGrouping()
            (um as? DocumentUndoManager)?.sealGroup()
        }

        // 1. Tempo (Faktor aus der Vorschau); alle folgenden Zeiten über die Projektkarte danach.
        if let bpmNew = Self.toolTempo(r, options) {
            let bpmOld = projectBPM
            if abs(bpmNew - bpmOld) > 0.001 {
                setBPM(bpmNew)
                if let um {
                    registerReversibleUndo(um: um, target: self, actionName: action,
                                           forward: { e in e.setBPM(bpmNew) }, backward: { e in e.setBPM(bpmOld) })
                }
            }
        }
        let map = projectTimeMap

        // 2. Quell-Region auf den Taktanfang legen (nur mit Tempo und Arrangement): nächster Taktstrich zum erkannten
        //    Taktanfang, in Sekunden zurückgerechnet, nie vor 0.
        var startPulse = source.startPulse
        if options.alignRegion, let bpmNew = Self.toolTempo(r, options), let model = songState.arrangement,
           let d = Self.toolDownbeat(r, options, bpm: bpmNew, meter: source.meter) {
            let downbeatPulse = map.pulse(atSeconds: map.seconds(atPulse: startPulse) + d)
            var bar = model.barContaining(downbeatPulse)
            if let a = model.pulse(ofBar: bar), let b = model.pulse(ofBar: bar + 1),
               Double(b) - downbeatPulse < downbeatPulse - Double(a) { bar += 1 }
            for candidate in [bar, bar + 1] {
                guard let p = model.pulse(ofBar: candidate) else { break }
                let newSeconds = map.seconds(atPulse: Double(p)) - d
                guard newSeconds >= 0 else { continue }
                let newStart = map.pulse(atSeconds: newSeconds)
                if abs(newStart - startPulse) > 0.0001,
                   editLinearRegion(source.track, region: source.region, .init(start: newStart), actionName: action) {
                    startPulse = newStart
                }
                break
            }
        }
        let startSeconds = map.seconds(atPulse: startPulse)
        func pulse(_ t: Double) -> Double { map.pulse(atSeconds: startSeconds + t) }

        // 3. Stems als neue Audiospuren an der Lage der Quelle.
        for (file, name) in stems {
            guard let id = addLinearAudioTrackUndoable(actionName: action, name: source.name + " – " + name) else {
                try? FileManager.default.removeItem(at: file.url); continue
            }
            setLinearRegionsUndoable(id, [AudioRegionRef(file: file.url.path, start: startPulse, length: file.frames,
                                                         sampleRate: rate)], actionName: action)
        }

        // 4. MIDI als neue lineare MIDI-Spuren, eine Region ab der Lage der Quelle (Noten relativ, in Ticks über die Karte).
        let tpp = Double(MIDITime.ticksPerPulse)
        let startTick = Int((startPulse * tpp).rounded())
        // Erste Spur besitzt den neuen Kanal. Undo entfernt die übrigen Spuren zuerst.
        let output = midis.isEmpty ? nil : options.destination.makeOutput(rack)
        for (index, group) in midis.enumerated() {
            let (list, name) = group
            guard let output, let first = list.first,
                  let t = addLinearMIDITrackUndoable(actionName: action, output: output, channel: first.channel,
                                                    ownsInstrument: index == 0 && options.destination.createsChannel) else { break }
            renameLinearMIDITrack(t.id, source.name + " – " + name, actionName: action)
            let midiNotes = list.map { n -> MIDINote in
                let a = Int((pulse(n.seconds) * tpp).rounded()) - startTick
                let b = Int((pulse(n.seconds + n.duration) * tpp).rounded()) - startTick
                return MIDINote(start: max(0, a), length: max(1, b - a), pitch: n.pitch, velocity: n.velocity)
            }
            let end = midiNotes.map { $0.start + $0.length }.max() ?? MIDITime.ticksPerQuarter
            let q = MIDITime.ticksPerQuarter
            var region = MIDIRegion(name: name, start: max(0, startTick), length: max(q, (end + q - 1) / q * q), notes: midiNotes)
            region.clamp(maxTicks: MIDITime.maxLinearTicks)
            ModelWriter().apply(.setRegions(trackID: t.id, old: t.lane.regions, new: [region], actionName: action),
                                to: t, undoManager: um)
        }

        // 5. Marker auf den Takt, in dem sie liegen.
        var skipped = 0
        if let markers = r.markers, !markers.isEmpty {
            if let model = songState.arrangement {
                for m in markers {
                    let bar = model.barContaining(pulse(m.seconds))
                    let res = applyArrangementEdit(.setMarker(ArrangementMarker(bar: bar, name: m.name)),
                                                   expectedRevision: arrangementRevision, document: documentEpoch,
                                                   actionName: action)
                    if case .applied = res {} else { skipped += 1 }
                }
            } else { skipped += markers.count }
        }
        return skipped
    }
}

struct ToolProgressView: View {
    @ObservedObject var job: ToolJob
    let s: Str
    let cancel: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProgressView(value: job.progress)
            Text(status).font(VintageTheme.monoMedium).foregroundColor(VintageTheme.textPrimary)
                .lineLimit(4).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                if ended { Button(s.toolClose, action: close).keyboardShortcut(.defaultAction) }
                else { Button(s.toolCancel, action: cancel).keyboardShortcut(.cancelAction) }
            }
        }
        .padding(14)
        .frame(width: 440)
        .background(VintageTheme.background)
    }

    private var ended: Bool {
        if case .failed = job.phase { return true }
        return job.phase == .cancelled
    }

    private var status: String {
        switch job.phase {
        case .preparing: return s.toolPreparing
        case .running, .finished: return job.message.isEmpty ? s.toolRunning : job.message
        case .cancelled: return s.toolCancelled
        case .failed(let why): return s.toolFailed(why)
        }
    }
}

/// Vorschau jedes Ergebnisses: was entsteht; mit Tempo zusätzlich halbes/doppeltes Tempo, Taktanfang um eine Zählzeit
/// verschieben, Region ausrichten.
struct ToolResultPreview: View {
    let result: ToolResult
    let meter: TimeSignature
    let s: Str
    @ObservedObject var rack: InstrumentRack
    let channels: [Int]
    let tempoAvailable: Bool
    let apply: (ToolApplyOptions) -> Void
    let discard: () -> Void
    @State var o: ToolApplyOptions
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(s.toolSummary(stems: result.stems?.count ?? 0, midi: channels.count,
                                  markers: result.markers?.count ?? 0), id: \.self) { line in
                Text(line).font(VintageTheme.monoMedium).foregroundColor(VintageTheme.textPrimary)
            }
            if !channels.isEmpty {
                Text("MIDI · " + Set(channels).sorted().map(s.linearMIDIChannel).joined(separator: ", "))
                    .font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textSecondary)
                MenuKey(menu: {
                    .of(InstrumentChoiceMenu.items(rack, s, selected: o.destination) { o.destination = $0 })
                }) {
                    HStack {
                        Text(s.linearMIDIOutput)
                        Text(o.destination.title(rack, s)).lineLimit(1)
                        Spacer()
                        Image(systemName: "chevron.down")
                    }
                    .font(VintageTheme.monoMedium).foregroundColor(VintageTheme.textAmber)
                    .padding(6).background(VintageTheme.panel).cornerRadius(4)
                }
                .disabled(busy)
                if tempoAvailable { Text(s.toolTempoFirst).font(VintageTheme.monoSmall).foregroundColor(VintageTheme.textPrimary) }
                if !o.destination.available(rack, reserving: result.stems?.count ?? 0) {
                    Text(s.missingOutput).foregroundColor(.orange)
                }
            }
            if let bpm = SequencerEngine.toolTempo(result, o) {
                Text(s.toolTempoFound(bpm, varies: Set(result.tempo?.map(\.bpm) ?? []).count > 1))
                    .font(VintageTheme.monoLarge).foregroundColor(VintageTheme.textPrimary)
                HStack(spacing: 6) {
                    Button("½×") { o.tempoFactor /= 2 }.disabled(bpm / 2 < 20)
                    Button("2×") { o.tempoFactor *= 2 }.disabled(bpm * 2 > 300)
                    Divider().frame(height: 16)
                    Button("◀︎ " + s.toolBeat) { o.beatShift -= 1 }
                    Button(s.toolBeat + " ▶︎") { o.beatShift += 1 }
                }
                if let d = SequencerEngine.toolDownbeat(result, o, bpm: bpm, meter: meter) {
                    Text(s.toolDownbeatAt(d)).font(VintageTheme.monoMedium).foregroundColor(VintageTheme.textSecondary)
                    Toggle(s.toolAlignRegion, isOn: $o.alignRegion).font(VintageTheme.monoMedium)
                }
            }
            HStack {
                Spacer()
                Button(s.toolDiscard, action: discard).keyboardShortcut(.cancelAction).disabled(busy)
                Button(s.toolApply) { busy = true; apply(o) }.keyboardShortcut(.defaultAction)
                    .disabled(busy || (!channels.isEmpty && !o.destination.available(rack, reserving: result.stems?.count ?? 0)))
            }
        }
        .padding(14)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .background(VintageTheme.background)
    }
}
