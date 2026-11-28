import Foundation
import AppKit

// MARK: - Export für Logic (v1.20.112) — Engine-Seite
//
// Main: Klangzustand zurücklesen, Snapshots je Pattern bauen, Abschnittsfolge bestimmen, Dateien
// schreiben. Liest nur das Modell, ändert nichts (kein Undo-Eintrag).

extension SequencerEngine {

    struct LogicExportResult { let folder: URL; let tracks: Int; let presets: Int; let loops: Int }

    /// Abschnittsfolge: Song-Szenen oder (ohne Song) jedes Pattern mit Inhalt, bis alle Spuren
    /// einmal durch sind (1…16 Takte).
    func logicExportOrder() -> [(pattern: Int, pulses: Int)] {
        if song.enabled, !song.scenes.isEmpty {
            return song.scenes.compactMap { s in
                guard patterns.indices.contains(s.pattern) else { return nil }
                return (s.pattern, max(1, s.bars) * patterns[s.pattern].timeSignature.pulsesPerBar)
            }
        }
        var out: [(Int, Int)] = []
        for (i, p) in patterns.enumerated() {
            let snap = buildPatternSnapshot(for: p, index: i, bindRuntime: false, freezeAware: false)
            var longest = 0.0, content = false
            for (k, t) in snap.tracks.enumerated() where !t.isMuted {
                let td = p.tracks[k]
                switch td.lane.kind {
                case .step: if td.lane.steps.contains(where: \.isActive) { content = true }
                case .midi: if !td.lane.regions.isEmpty { content = true }
                case .cc: break
                }
                if case let .midi(_, loop) = t.lane.payload { longest = max(longest, Double(loop)) }
                else { longest = max(longest, t.lane.cyclePulses()) }
            }
            guard content else { continue }
            let ppb = Double(p.timeSignature.pulsesPerBar)
            let bars = max(1, min(LogicExport.maxFreeBars, Int((longest / ppb).rounded(.up))))
            out.append((i, bars * p.timeSignature.pulsesPerBar))
        }
        return out
    }

    func renderForLogic() -> LogicExport {
        var snaps: [Int: PatternSnapshot] = [:], names: [Int: [String]] = [:], rows: [Int: [UUID]] = [:]
        var pnames: [Int: String] = [:]
        for (i, p) in patterns.enumerated() {
            snaps[i] = buildPatternSnapshot(for: p, index: i, bindRuntime: false, freezeAware: false)
            names[i] = p.tracks.map(\.name)
            rows[i] = p.tracks.map(\.row)
            pnames[i] = p.name
        }
        return LogicExport.render(patterns: snaps, names: names, rows: rows, patternNames: pnames,
                                  order: logicExportOrder(), bpm: bpm, swing: swing)
    }

    /// Schreibt den Export in einen neuen Ordner unter `parent`.
    func exportForLogic(into parent: URL, name: String) throws -> LogicExportResult {
        rack.captureStates()
        let fm = FileManager.default
        var folder = parent.appendingPathComponent(LogicExport.safe(name + " – Logic"), isDirectory: true)
        var n = 2
        while fm.fileExists(atPath: folder.path) {
            folder = parent.appendingPathComponent(LogicExport.safe("\(name) – Logic \(n)"), isDirectory: true); n += 1
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let export = renderForLogic()
        try export.midiFile().write(to: folder.appendingPathComponent(LogicExport.safe(name) + ".mid"))

        let s = strings
        var lines: [String] = [s.logicExportOverviewTitle(name), "", s.logicExportTempo(bpm, swing), ""]
        var presets = 0
        let presetDir = folder.appendingPathComponent("Presets", isDirectory: true)
        for (ci, ch) in rack.channels.enumerated() {
            let prefix = String(format: "%02d %@", ci + 1, LogicExport.safe(ch.name))
            lines.append(String(format: "%02d  %@", ci + 1, ch.name))
            if let inst = ch.instrument {
                var file = ""
                if let d = LogicExport.aupreset(inst.state) {
                    try fm.createDirectory(at: presetDir, withIntermediateDirectories: true)
                    file = "\(prefix) – \(LogicExport.safe(inst.name)).aupreset"
                    try d.write(to: presetDir.appendingPathComponent(file)); presets += 1
                }
                lines.append("    \(s.logicExportInstrument): \(inst.name)" + (file.isEmpty ? "" : "  → Presets/\(file)"))
            }
            for (ei, fx) in ch.effects.enumerated() {
                var file = ""
                if let d = LogicExport.aupreset(fx.state) {
                    try fm.createDirectory(at: presetDir, withIntermediateDirectories: true)
                    file = "\(prefix) – FX\(ei + 1) \(LogicExport.safe(fx.name)).aupreset"
                    try d.write(to: presetDir.appendingPathComponent(file)); presets += 1
                }
                lines.append("    \(s.logicExportEffect(ei + 1)): \(fx.name)" + (fx.bypassed ? " (\(s.logicExportBypassed))" : "")
                             + (file.isEmpty ? "" : "  → Presets/\(file)"))
            }
            let db = ch.volume > 0 ? 20 * log10(Double(ch.volume)) : -96
            lines.append("    " + s.logicExportMix(db, Double(ch.pan)) + (ch.isMuted ? " · \(s.logicExportMuted)" : ""))
            // Spuren und CC-Ziele dieses Kanals (über alle Patterns, je Zeile einmal).
            var seen: Set<UUID> = []
            for p in patterns {
                for t in p.tracks where !seen.contains(t.row) {
                    guard case .instrument(let id) = t.output, id == ch.id else { continue }
                    seen.insert(t.row)
                    if t.lane.kind == .cc {
                        let target = t.lane.ccParameter.map { "\(rack.parameterSource(of: $0, in: ch.id)?.name ?? "?") · \($0.name)" }
                        lines.append("    " + s.logicExportCCLane(t.name, t.lane.ccNumber, target))
                    } else {
                        lines.append("    " + s.logicExportTrack(t.name))
                    }
                }
            }
            lines.append("")
        }
        var loops = 0
        if let files = rack.loopFiles(), !files.isEmpty {
            let dir = folder.appendingPathComponent("Loops", isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            var used = Set<String>()
            for f in files {
                let ch = rack.channel(f.channel)?.name ?? "Loop"
                // Eindeutiger Dateiname (R29-06): gleiche oder gleich bereinigte Namen bekommen eine Nummer.
                let file = LogicExport.uniqueName(LogicExport.safe(ch), ext: "caf", used: &used)
                try f.audio.write(to: dir.appendingPathComponent(file)); loops += 1
                lines.append(s.logicExportLoop(ch, f.bars, f.recordedBPM) + " — Loops/\(file)")
            }
            lines.append("")
        }
        lines.append(s.logicExportHowTo)
        try (lines.joined(separator: "\n") + "\n").write(to: folder.appendingPathComponent(s.logicExportOverviewFile),
                                                         atomically: true, encoding: .utf8)
        return LogicExportResult(folder: folder, tracks: export.lanes.count, presets: presets, loops: loops)
    }

    /// Menü: Ordner wählen, exportieren, im Finder zeigen.
    func exportForLogicInteractive() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.prompt = strings.logicExportChoose
        panel.message = strings.logicExportMessage
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        let name = presetEditorState.currentPresetURL?.deletingPathExtension().lastPathComponent ?? "FIRSTofFIFTH"
        do {
            let r = try exportForLogic(into: parent, name: name)
            NSWorkspace.shared.activateFileViewerSelecting([r.folder])
            showTransportHint(strings.logicExportDone(r.tracks, r.presets), beep: false)
        } catch {
            lastErrorMessage = strings.logicExportFailed("\(error.localizedDescription)")
        }
    }
}
