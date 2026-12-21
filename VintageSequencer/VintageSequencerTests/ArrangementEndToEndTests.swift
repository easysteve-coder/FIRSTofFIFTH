import Testing
import Foundation
import AVFoundation
@testable import VintageSequencer

/// Z2a-5b Punkt 3 (Codex 118 §.405, verschärft nach Codex 150): Ende-zu-Ende über den Dateiweg. Das Altfixture entsteht
/// gezielt mit dem Altcodec (Dokument ohne Arrangement); geöffnet wird es wie ein Benutzer es öffnet (`loadData` im Modus
/// des Schalters), gespeichert über den produktiven Weg „Speichern unter“ (nur der Dialog ist ersetzt).
@MainActor @Suite(.serialized) struct ArrangementEndToEndTests {

    private func notes(_ e: SequencerEngine) {
        for (i, pitch) in [(0, 60), (1, 72)] {
            for t in e.patterns[i].tracks.prefix(3) {
                t.lane.steps[0].isActive = true; t.lane.steps[0].notes = [pitch]; t.lane.steps[0].probability = 1
            }
        }
    }

    private func temp(_ name: String, _ ext: String = "fof") -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("fof-e2e-\(UUID().uuidString)-\(name).\(ext)")
    }

    /// Musikalischer Inhalt beider Exportwege: SMF-Bytes, alle Noten/Controller je Spur, Marker, Taktarten, Tempi und das
    /// DAWproject-XML (IDs zählen fortlaufend, also bei gleichem Inhalt gleich).
    private struct Exported: Equatable {
        let smf: Data
        let notes: [[LogicExport.Note]]
        let controls: [[LogicExport.Control]]
        let markers: [String]
        let meters: [LogicExport.MeterChange]
        let tempos: [LogicExport.Tempo]
        let end: Int
        let xml: String
    }
    private func exported(_ e: SequencerEngine) -> Exported {
        let x = e.renderForLogic()
        return Exported(smf: x.midiFile(), notes: x.lanes.map(\.notes), controls: x.lanes.map(\.controls),
                        markers: x.markers.map { "\($0.tick):\($0.name)" }, meters: x.meterChanges, tempos: x.tempos,
                        end: x.endTick, xml: e.dawProject(title: "T").build().project)
    }

    /// Speichern unter mit vorgegebenem Ziel über `savePreset` (Kodieren, Schreiben, aktuelle Datei) bis zum Abschluss.
    private func saveAs(_ e: SequencerEngine, to url: URL) async throws {
        e._chooseSaveURL = { url }
        defer { e._chooseSaveURL = nil }
        var result: Bool?
        e.savePreset { result = $0 }
        try await waitUntil(10) { result != nil }
        #expect(result == true)
    }

    /// Altdatei mit Zeilenverlust → genau ein Hinweis → Clip ändern → Undo → Kopie mit ausstehendem Editorfokus →
    /// wieder öffnen → beide Exporte musikalisch gleich, Original bytegleich.
    @Test func legacyFileRoundTrip() async throws {
        let old = SequencerEngine()
        notes(old)
        let rows = old.patterns[0].tracks.map(\.row)
        old.patterns[1].timeSignature = TimeSignature(numerator: 7, denominator: 8, grouping: [2, 2, 3])
        old.replaceSong(Song(scenes: [
            SongScene(pattern: 0, bars: 2),
            SongScene(pattern: 0, bars: 2, rows: [SongRowCell(row: rows[1], pattern: 1)]),
            SongScene(pattern: 1, bars: 2),
        ], enabled: true, loops: false))
        let original = try #require(old.saveData())
        let url = temp("original"), copyURL = temp("copy")
        try original.write(to: url)
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: copyURL) }

        // Öffnen: Umwandlung mit genau einem Hinweis.
        let e = SequencerEngine()
        let um = e.documentUndo; um.groupsByEvent = false
        e.undoManager = um
        e._hintLog = []
        #expect(e.loadData(try Data(contentsOf: url)))
        e.currentPresetURL = url
        #expect(e._hintLog == [e.strings.arrangementConversionLosses(rows: 1, bindings: 0)])
        let converted = try #require(e.arrangementModel)
        #expect(converted.clips.last?.pattern == 1 && converted.clipsEndBar == 6)
        let before = exported(e)
        #expect(before.notes.flatMap { $0 }.contains { $0.pitch == 60 } && before.notes.flatMap { $0 }.contains { $0.pitch == 72 })
        #expect(before.xml.contains("<Note ") && before.xml.contains("TimeSignatureAutomation"))

        // Clip ändern und zurücknehmen.
        let id = try #require(converted.clips.first?.id)
        um.beginUndoGrouping()
        #expect(e.applyArrangementEdit(.setPhase(id, phase: .continuous), expectedRevision: e.arrangementRevision,
                                       document: e.documentEpoch, actionName: "x") == .applied)
        um.endUndoGrouping()
        #expect(e.arrangementModel != converted)
        um.undo()
        #expect(e.arrangementModel == converted)

        // Ausstehender Editorfokus (im Lauf gewählt, noch nicht übernommen): die Datei trägt den gewählten Modus.
        #expect(e.song.enabled)
        e.pendingFocusSong = false
        try await saveAs(e, to: copyURL)
        #expect(e.currentPresetURL == copyURL)
        #expect(try Data(contentsOf: url) == original)
        e.pendingFocusSong = nil

        // Wieder öffnen: kein Hinweis, Editorfokus, Modell/Marker/Gruppierung und Exporte unverändert.
        let f = SequencerEngine()
        f._hintLog = []
        f.pendingFocusSong = true                                  // alter Wunsch darf den geladenen Modus nicht überstimmen
        #expect(f.loadData(try Data(contentsOf: copyURL)))
        #expect(f._hintLog.isEmpty)
        #expect(!f.song.enabled && f.workspaceState.focus == .editor && f.pendingFocusSong == nil)
        #expect(f.workspaceState.showsEditor)
        #expect(f.arrangementModel == converted)
        #expect(f.patterns[1].timeSignature.grouping == [2, 2, 3])
        #expect(exported(f) == before)
    }

    /// Rein linear (keine Clips): MIDI und Audio mit versetzten Enden, einmal reicht Audio weiter, einmal MIDI. Kein
    /// Pattern-Rückfall, letzte Note samt Ende, Exportende unabhängig berechnet, beide Exportwege vor/nach dem Laden gleich.
    @Test func linearOnlyRoundTrip() async throws {
        for audioLonger in [true, false] {
            let e = SequencerEngine()
            notes(e)                                                   // Pattern-Noten dürfen nicht erscheinen
            e.replaceSong(Song(enabled: true))
            let a = ArrangementModel()
            e._installArrangement(a)
            let tpp = MIDITime.ticksPerPulse
            // MIDI: Region Takt 2–6, letzte Note (99) in Takt 5.
            let t = try #require(e.addLinearMIDITrackUndoable(actionName: "x"))
            let start = a.pulse(ofBar: 2)! * tpp, len = (a.pulse(ofBar: 6)! - a.pulse(ofBar: 2)!) * tpp
            let last = MIDINote(start: 3 * 96 * tpp, length: 24 * tpp, pitch: 99, velocity: 100)
            let region = MIDIRegion(name: "R", start: start, length: len,
                                    notes: [MIDINote(start: 0, length: 24 * tpp, pitch: 50, velocity: 80), last])
            ModelWriter().apply(.setRegions(trackID: t.id, old: t.lane.regions, new: [region], actionName: "x"), to: t,
                                undoManager: nil)
            // Audio ab Takt 1: 8 Takte (16 s bei 120) bzw. 2 Takte (4 s).
            let ch = try #require(e.rack.addLinearChannel(name: "A"))
            let frames = (audioLonger ? 16 : 4) * 48_000
            let file = try caf(frames: frames)
            defer { try? FileManager.default.removeItem(at: file) }
            e.setLinearRegionsUndoable(ch, [AudioRegionRef(file: file.path, start: 96, length: frames, sampleRate: 48_000)],
                                       actionName: "x")
            let endBar = audioLonger ? 9 : 6
            let before = exported(e)
            #expect(before.end == a.pulse(ofBar: endBar)! * tpp, "audioLonger \(audioLonger)")
            let all = before.notes.flatMap { $0 }
            #expect(!all.contains { $0.pitch == 60 || $0.pitch == 72 })
            #expect(all.contains { $0.pitch == 99 && $0.tick == start + last.start && $0.length == last.length })
            #expect(before.xml.contains("key=\"99\""))
            // Unabhängig vom Renderer: lineare Clipdauer im XML bis zum Projektende, Spurenden im SMF.
            let quarters = Double(a.pulse(ofBar: endBar)!) / 24
            #expect(before.xml.contains("duration=\"\(DAWProjectExport.num(quarters))\" playStart"), "Clip \(quarters)")
            // Je Spur aus den Bytes: genau ein Ende am Solltick als letztes Ereignis, Note-ons der einzigen MIDI-Spur.
            let q = LogicExport.ppq
            let tracks = Self.smfTracks(before.smf)
            #expect(tracks.count == 1 + before.notes.count && Self.smfHeaderCount(before.smf) == tracks.count)
            #expect(tracks.first?.tempos == before.tempos.map(\.tick) && tracks.first?.ons.isEmpty == true)
            #expect(tracks.allSatisfy { $0.ends == [before.end] && $0.endIsLast })
            #expect(tracks.filter { !$0.ons.isEmpty }.map(\.ons) == [[[8 * q, 50], [20 * q, 99]]])
            let clips = Self.xmlClips(before.xml).filter { !$0.notes.isEmpty }
            #expect(clips.count == 1 && clips.first?.duration == quarters && clips.first?.notes == [[8, 50], [20, 99]])
            #expect(clips.allSatisfy { $0.time == 0 && $0.playStart == 0 && Self.noteTracks(before.xml).contains($0.track) })

            let url = temp("linear")
            defer { try? FileManager.default.removeItem(at: url) }
            try await saveAs(e, to: url)
            let f = SequencerEngine()
            #expect(f.loadData(try Data(contentsOf: url)))
            #expect(f.arrangementModel == a && f.arrangementModel?.clips.isEmpty == true)
            // Regionen bekommen beim Laden frische Kennungen; Lage, Länge und Noten bleiben.
            func content(_ r: [MIDIRegion]) -> [[Int]] {
                r.map { [$0.start, $0.length] + $0.notes.flatMap { [$0.start, $0.length, $0.pitch, $0.velocity] } }
            }
            #expect(content(f.linearMIDI.tracks.first?.lane.regions ?? []) == content([region]))
            let loaded = try #require(f.rack.channels.first { $0.source.isAudioLinear }?.audioLinear?.regions.first)
            #expect(loaded.file == file.path && FileManager.default.isReadableFile(atPath: loaded.file))
            #expect(loaded.start == 96 && loaded.offset == 0 && loaded.sampleRate == 48_000 && loaded.length == frames)
            #expect(exported(f) == before)
        }
    }

    /// Mehr als 64 technische Strecken in einem Clip und eine lange Lücke: jeder Takt des ersten Clips klingt, die Lücke
    /// schweigt, der zweite Clip und der Marker sitzen exakt, alle Tempopunkte mit Lage und Wert; verlustfrei gespeichert.
    @Test func manySegmentsAndLongGapRoundTrip() async throws {
        let e = SequencerEngine()
        notes(e)
        e.replaceSong(Song(enabled: true))
        var a = ArrangementModel()
        a.clips = [ArrangementClip(startBar: 0, bars: 70, pattern: 0), ArrangementClip(startBar: 1070, bars: 1, pattern: 1)]
        a.tempi = (0..<64).map { TempoPoint(pulse: (1 + $0) * 96, bpm: 80 + Double($0)) }
        a.markers = [ArrangementMarker(bar: 1070, name: "Late")]
        e._installArrangement(a)
        let tpp = MIDITime.ticksPerPulse
        let before = exported(e)
        #expect(before.end == a.pulse(ofBar: 1071)! * tpp)
        #expect(before.tempos.map(\.tick) == [0] + (1...64).map { $0 * 96 * tpp })
        #expect(before.tempos.map(\.bpm) == [e.projectBPM] + (0..<64).map { 80 + Double($0) })
        #expect(before.markers == ["\(1070 * 96 * tpp):Late"])
        let all = before.notes.flatMap { $0 }
        // Jeder der 70 Takte: drei Spuren mit 60 am Taktanfang.
        for bar in 0..<70 {
            #expect(all.filter { $0.pitch == 60 && $0.tick == bar * 96 * tpp }.count == 3, "Takt \(bar)")
        }
        #expect(!all.contains { $0.tick >= 70 * 96 * tpp && $0.tick < 1070 * 96 * tpp })
        #expect(all.filter { $0.pitch == 72 }.map(\.tick) == Array(repeating: 1070 * 96 * tpp, count: 3))
        // DAWproject unabhängig vom Renderer: 210 Noten 60, drei späte 72, Marker und Spurenden im SMF.
        // Je Spur aus Bytes bzw. XML: 70 × 60 bei Viertel 0, 4, …, 276 und genau eine 72 bei Viertel 4280; Clips bis 4284.
        let expectedQ: [[Double]] = stride(from: 0, through: 276, by: 4).map { [Double($0), 60] } + [[4280, 72]]
        let q = LogicExport.ppq
        let tracks = Self.smfTracks(before.smf)
        #expect(tracks.count == 1 + before.notes.count && Self.smfHeaderCount(before.smf) == tracks.count)
        #expect(tracks.first?.tempos == [0] + (1...64).map { $0 * 96 * tpp } && tracks.first?.ons.isEmpty == true)
        #expect(tracks.first?.markers == [1070 * 96 * tpp] && tracks.first?.meters.first == 0)
        #expect(tracks.allSatisfy { $0.ends == [before.end] && $0.endIsLast })
        let music = tracks.filter { !$0.ons.isEmpty }
        #expect(music.count == 3 && music.allSatisfy { $0.ons == expectedQ.map { [Int($0[0]) * q, Int($0[1])] } })
        let clips = Self.xmlClips(before.xml).filter { !$0.notes.isEmpty }
        #expect(clips.count == 3 && clips.allSatisfy { $0.duration == 4284 && $0.notes == expectedQ })
        // Jede Referenz löst auf eine in Structure deklarierte Notenspur auf (nicht etwa auf einen Channel).
        let targets = Self.noteTracks(before.xml)
        #expect(clips.allSatisfy { $0.time == 0 && $0.playStart == 0 && targets.contains($0.track) })
        #expect(Set(clips.map(\.track)).count == 3, "drei verschiedene gültige Spuren")
        #expect(before.xml.contains("<Marker time=\"\(DAWProjectExport.num(Double(1070 * 4)))\" name=\"Late\""))
        let url = temp("segments")
        defer { try? FileManager.default.removeItem(at: url) }
        try await saveAs(e, to: url)
        let f = SequencerEngine()
        #expect(f.loadData(try Data(contentsOf: url)))
        #expect(f.arrangementModel == a)
        #expect(exported(f) == before)
    }

    /// Eine MTrk-Spur aus den Bytes, ohne den Renderer: Zeiten aller End-of-Track-Ereignisse, ob das Ende das letzte
    /// Ereignis der Spur ist, Note-ons als [Tick, Tonhöhe] in Zeitfolge.
    struct SMFTrack { var ends: [Int] = []; var endIsLast = false; var ons: [[Int]] = []
                      var tempos: [Int] = []; var meters: [Int] = []; var markers: [Int] = [] }
    /// Spurzahl laut Kopf (MThd) und die gelesenen Spuren.
    static func smfHeaderCount(_ d: Data) -> Int { d.count >= 12 ? Int(d[10]) << 8 | Int(d[11]) : -1 }
    static func smfTracks(_ d: Data) -> [SMFTrack] {
        let b = [UInt8](d)
        var i = 14, out: [SMFTrack] = []
        func vlq(_ j: inout Int) -> Int { var v = 0; while true { let c = b[j]; j += 1; v = (v << 7) | Int(c & 0x7F); if c < 0x80 { return v } } }
        while i + 8 <= b.count {
            let len = Int(b[i+4]) << 24 | Int(b[i+5]) << 16 | Int(b[i+6]) << 8 | Int(b[i+7])
            var j = i + 8, t = 0, status: UInt8 = 0, tr = SMFTrack()
            let stop = j + len
            if b[i] == 0x4D, b[i+1] == 0x54, b[i+2] == 0x72, b[i+3] == 0x6B {
                while j < stop {
                    t += vlq(&j)
                    var s = b[j]
                    if s >= 0x80 { j += 1; status = s } else { s = status }
                    tr.endIsLast = false
                    if s == 0xFF {
                        let type = b[j]; j += 1
                        let l = vlq(&j); j += l
                        if type == 0x2F { tr.ends.append(t); tr.endIsLast = true }
                        if type == 0x51 { tr.tempos.append(t) }
                        if type == 0x58 { tr.meters.append(t) }
                        if type == 0x06 { tr.markers.append(t) }
                    } else if s == 0xF0 || s == 0xF7 {
                        let l = vlq(&j); j += l
                    } else if (s & 0xF0) == 0xC0 || (s & 0xF0) == 0xD0 {
                        j += 1
                    } else {
                        if (s & 0xF0) == 0x90, b[j + 1] > 0 { tr.ons.append([t, Int(b[j])]) }
                        j += 2
                    }
                }
                tr.endIsLast = tr.endIsLast && j == stop
                tr.ons.sort { ($0[0], $0[1]) < ($1[0], $1[1]) }
                out.append(tr)
            }
            i = stop
        }
        return out
    }

    /// IDs der in `<Structure>` deklarierten Notenspuren (`<Track … contentType="notes">`).
    static func noteTracks(_ xml: String) -> Set<String> {
        guard let st = xml.range(of: "<Structure>"), let en = xml.range(of: "</Structure>") else { return [] }
        let structure = xml[st.upperBound..<en.lowerBound]
        var ids: Set<String> = []
        for part in structure.components(separatedBy: "<Track ").dropFirst() {
            let tag = " " + part.prefix { $0 != ">" }
            guard tag.contains(" contentType=\"notes\""), let r = tag.range(of: " id=\"") else { continue }
            ids.insert(String(tag[r.upperBound...].prefix { $0 != "\"" }))
        }
        return ids
    }

    /// Clips des DAWproject-XML ohne den Renderer: Dauer in Vierteln und Noten als [Viertel, Taste] in Zeitfolge.
    struct XMLClip { var track: String; var time: Double; var playStart: Double; var duration: Double; var notes: [[Double]] }
    static func xmlClips(_ xml: String) -> [XMLClip] {
        func attr(_ name: String, _ tag: Substring) -> Double? {
            guard let r = tag.range(of: " \(name)=\"") else { return nil }
            return Double(tag[r.upperBound...].prefix { $0 != "\"" })
        }
        func track(before idx: String.Index) -> String {
            guard let r = xml[..<idx].range(of: "<Lanes id=\"", options: .backwards) else { return "" }
            let tag = xml[r.lowerBound...].prefix { $0 != ">" }
            guard let t = tag.range(of: " track=\"") else { return "" }
            return String(tag[t.upperBound...].prefix { $0 != "\"" })
        }
        var starts: [String.Index] = []
        var from = xml.startIndex
        while let r = xml.range(of: "<Clip ", range: from..<xml.endIndex) { starts.append(r.lowerBound); from = r.upperBound }
        return starts.map { idx in
            let part = String(xml[xml.index(idx, offsetBy: 6)...])
            let body = part.components(separatedBy: "</Clip>").first ?? ""
            let head = Substring(" " + body.prefix { $0 != ">" })
            let notes = body.components(separatedBy: "<Note ").dropFirst().map { n -> [Double] in
                let tag = Substring(" " + n.prefix { $0 != ">" })
                return [attr("time", tag) ?? -1, attr("key", tag) ?? -1]
            }.sorted { ($0[0], $0[1]) < ($1[0], $1[1]) }
            return XMLClip(track: track(before: idx), time: attr("time", head) ?? -1, playStart: attr("playStart", head) ?? -1,
                           duration: attr("duration", head) ?? -1, notes: notes)
        }
    }

    private func caf(frames: Int) throws -> URL {
        let u = temp("audio", "caf")
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let f = try AVAudioFile(forWriting: u, settings: fmt.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(frames))!
        b.frameLength = AVAudioFrameCount(frames)
        try f.write(from: b)
        return u
    }
}
