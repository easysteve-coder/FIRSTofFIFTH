import Foundation
import Testing
import AVFoundation
import AudioToolbox
@testable import VintageSequencer

/// Werkzeug-Schnittstelle 1 (v1.20.466–468): Beschreibung, Auftrag, Fortschritt, Ergebnis, Abbrechen, Übernahme –
/// mit Probe-Werkzeugen als Shell-Skript. v1.20.468: Fälle aus Codex 173.
@MainActor
struct ToolRunnerTests {
    private func tempDir() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("FoFToolTest-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.resolvingSymlinksInPath()
    }

    private func makeTool(in root: URL, script: String, command: String = "./run.sh") throws -> ToolDescriptor {
        let dir = root.appendingPathComponent("Tools/probe", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tool = #"{"format":1,"id":"test.probe","name":"Probe","command":["\#(command)"],"accepts":["audio"]}"#
        try tool.write(to: dir.appendingPathComponent("tool.json"), atomically: true, encoding: .utf8)
        let run = dir.appendingPathComponent("run.sh")
        try script.write(to: run, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: run.path)
        return try #require(ToolCatalog.scan(root: root).first)
    }

    private func makeInput(_ dir: URL, seconds: Double = 1) throws -> URL {
        let url = dir.appendingPathComponent("src-\(UUID().uuidString).wav")
        let fmt = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let f = try AVAudioFile(forWriting: url, settings: fmt.settings)
        let n = AVAudioFrameCount(seconds * 48_000)
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: n))
        buf.frameLength = n
        for i in 0..<Int(n) { buf.floatChannelData![0][i] = 0.25; buf.floatChannelData![1][i] = 0.25 }
        try f.write(from: buf)
        return url
    }

    private func failed(_ job: ToolJob) -> Bool { if case .failed = job.phase { return true }; return false }

    // MARK: Beschreibung und Ergebnis

    @Test func catalogReadsValidToolsOnlyAndProgramsInsideTheFolder() throws {
        let root = tempDir()
        _ = try makeTool(in: root, script: "#!/bin/sh\nexit 0\n")
        let bad = root.appendingPathComponent("Tools/bad"); try FileManager.default.createDirectory(at: bad, withIntermediateDirectories: true)
        try #"{"format":2,"id":"x","name":"x","command":["./x"]}"#.write(to: bad.appendingPathComponent("tool.json"), atomically: true, encoding: .utf8)
        for (n, cmd) in [("abs", "/bin/sh"), ("env", "sh"), ("up", "../probe/run.sh")] {
            let d = root.appendingPathComponent("Tools/\(n)"); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            try #"{"format":1,"id":"\#(n)","name":"\#(n)","command":["\#(cmd)"]}"#.write(to: d.appendingPathComponent("tool.json"), atomically: true, encoding: .utf8)
        }
        let tools = ToolCatalog.scan(root: root)
        #expect(tools.map(\.id) == ["test.probe"])
    }

    @Test func resultRejectsOutsideFilesLinksAndTimesBeyondInput() throws {
        let dir = tempDir(), outside = tempDir()
        try Data([1]).write(to: dir.appendingPathComponent("a.wav"))
        try Data([1]).write(to: outside.appendingPathComponent("x.wav"))
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("link.wav"),
                                                   withDestinationURL: outside.appendingPathComponent("x.wav"))
        let json = #"{"format":1,"tempo":[{"seconds":0,"bpm":96},{"seconds":1,"bpm":900}],"downbeats":[0.5,1e308],"markers":[{"seconds":50,"name":"weit"}],"stems":[{"file":"a.wav"},{"file":"../x.wav"},{"file":"link.wav"}],"meter":[4,3]}"#
        let r = try JSONDecoder().decode(ToolResult.self, from: Data(json.utf8)).validated(in: dir, duration: 10)
        #expect(r?.tempo?.map(\.bpm) == [96])
        #expect(r?.stems?.map(\.file) == ["a.wav"])
        #expect(r?.downbeats == [0.5])
        #expect(r?.markers == [])
        #expect(r?.meter == nil)
    }

    @Test func lineBufferJoinsSplitLinesAndUTF8() {
        var b = ToolLineBuffer()
        let bytes = Array(#"{"message":"Trenne Stimmen über"}"#.utf8) + [0x0A]
        let cut = bytes.firstIndex(of: 0xC3)! + 1                    // mitten im „ü“
        #expect(b.push(Data(bytes[..<cut])).isEmpty)
        #expect(b.push(Data(bytes[cut...])) == [#"{"message":"Trenne Stimmen über"}"#])
        #expect(b.push(Data("rest".utf8)).isEmpty)
        #expect(b.flush() == ["rest"])
    }

    // MARK: Lauf

    @Test func jobRunsToolAndDeliversResult() async throws {
        let root = tempDir()
        let tool = try makeTool(in: root, script: """
        #!/bin/sh
        printf '{"progress":0.5,'; sleep 0.2; echo '"message":"halb"}'
        test -f job.json || exit 3
        cp input.wav result/stem.wav
        printf '{"format":1,"tempo":[{"seconds":0,"bpm":96}],"stems":[{"file":"stem.wav","name":"Alles"}]}' > result/result.json
        """)
        let input = try makeInput(root)
        let job = ToolJob(tool: tool, workDir: root.appendingPathComponent("work"))
        var got: ToolResult?
        job.onResult = { got = $0 }
        job.start(input: input, startFrame: 12_000, frames: 24_000, projectBPM: 120, meter: (4, 4), language: "de")
        try await waitUntil(20) { got != nil || failed(job) }
        #expect(job.phase == .finished)
        #expect(job.message == "halb")                                   // Zeile über zwei Lesevorgänge
        #expect(got?.tempo?.first?.bpm == 96 && got?.stems?.first?.name == "Alles")
        let inFile = try AVAudioFile(forReading: root.appendingPathComponent("work/input.wav"))
        #expect(inFile.length == 24_000)
    }

    @Test func failingToolReportsMessageOrStderrAndCleansUp() async throws {
        let root = tempDir()
        let tool = try makeTool(in: root, script: "#!/bin/sh\necho 'kaputt: Demucs fehlt' >&2\nexit 2\n")
        let work = root.appendingPathComponent("work")
        let job = ToolJob(tool: tool, workDir: work)
        var settled = false
        job.onSettled = { job.removeWorkDir(); settled = true }
        job.start(input: try makeInput(root), startFrame: 0, frames: 4800, projectBPM: 120, meter: (4, 4), language: "de")
        try await waitUntil(20) { settled }
        #expect(job.phase == .failed("kaputt: Demucs fehlt"))
        try await waitUntil(10) { !FileManager.default.fileExists(atPath: work.path) }
    }

    /// Abbruch trifft auch Kinder des Werkzeugs, die SIGTERM ignorieren und deren Starter vorher endet.
    @Test func cancelKillsTheWholeProcessGroup() async throws {
        let root = tempDir()
        let tool = try makeTool(in: root, script: """
        #!/bin/sh
        sh -c 'trap "" TERM; echo $$ > worker.pid; while true; do sleep 0.1; done' &
        echo '{"progress":0.1}'
        wait
        """)
        let work = root.appendingPathComponent("work")
        let job = ToolJob(tool: tool, workDir: work)
        var settled = false, got = false
        job.onResult = { _ in got = true }
        job.onSettled = { settled = true }
        job.start(input: try makeInput(root), startFrame: 0, frames: 4800, projectBPM: 120, meter: (4, 4), language: "de")
        try await waitUntil(20) { job.progress > 0 && FileManager.default.fileExists(atPath: work.appendingPathComponent("worker.pid").path) }
        let pidText = try String(contentsOf: work.appendingPathComponent("worker.pid"), encoding: .utf8)
        let worker = try #require(pid_t(pidText.trimmingCharacters(in: .whitespacesAndNewlines)))
        job.cancel()
        #expect(job.phase == .cancelled)
        try await waitUntil(20) { settled }
        #expect(kill(worker, 0) != 0)                                    // Kind ist weg
        #expect(!got)
    }

    // MARK: Übernahme

    /// Engine mit Arrangement und einer linearen Audiospur samt Region ab `pulse`.
    private func engineWithSource(pulse: Double) throws -> (SequencerEngine, ToolSource) {
        let e = SequencerEngine()
        e.undoManager = e.documentUndo
        e.replaceSong(Song(enabled: true))
        e._installArrangement(ArrangementModel())
        e.setBPM(120)
        let track = try #require(e.addLinearAudioTrackUndoable(actionName: "x", name: "Quelle"))
        let file = try makeInput(tempDir(), seconds: 2)
        let reg = AudioRegionRef(file: file.path, start: pulse, length: 96_000, sampleRate: 48_000)
        e.setLinearRegionsUndoable(track, [reg], actionName: "x")
        e.documentUndo.removeAllActions()
        let src = ToolSource(track: track, region: reg.id, file: reg.file, offset: 0, length: 96_000, startPulse: pulse,
                             name: "Song", meter: .common)
        return (e, src)
    }

    private func makeMIDI(_ url: URL) throws {
        var seq: MusicSequence?
        NewMusicSequence(&seq)
        let sq = try #require(seq)
        var tempo: MusicTrack?
        MusicSequenceGetTempoTrack(sq, &tempo)
        MusicTrackNewExtendedTempoEvent(try #require(tempo), 0, 120)
        var tr: MusicTrack?
        MusicSequenceNewTrack(sq, &tr)
        for i in 0..<4 {                                               // Sekunde 0; 0,5; 1; 1,5
            var m = MIDINoteMessage(channel: 9, note: i % 2 == 0 ? 36 : 38, velocity: 100, releaseVelocity: 0, duration: 0.25)
            MusicTrackNewMIDINoteEvent(try #require(tr), MusicTimeStamp(i), &m)
        }
        var m = MIDINoteMessage(channel: 9, note: 42, velocity: 90, releaseVelocity: 0, duration: 0.25)
        MusicTrackNewMIDINoteEvent(try #require(tr), 8, &m)            // Sekunde 4
        #expect(MusicSequenceFileCreate(sq, url as CFURL, .midiType, .eraseFile, 960) == noErr)
        DisposeMusicSequence(sq)
    }

    @Test func midiReaderGivesSeconds() throws {
        let url = tempDir().appendingPathComponent("d.mid")
        try makeMIDI(url)
        let notes = try #require(ToolMIDIReader.read(url))
        #expect(Set(notes.map(\.channel)) == [10])
        #expect(notes.map(\.pitch) == [36, 38, 36, 38, 42])
        #expect(notes.map { ($0.seconds * 1000).rounded() } == [0, 500, 1000, 1500, 4000])
    }

    /// MIDI über die Projektkarte (Codex 173-3): ab Takt 2 gilt 60 BPM; Sekunde 4 liegt dann auf Puls 96 + 48 = 144.
    /// Markers, Tempo und MIDI kommen als genau ein Undo-Schritt, Redo stellt alles wieder her.
    @Test func midiFollowsTheTempoMapAndAllIsOneUndoStep() async throws {
        let (e, src) = try engineWithSource(pulse: 0)
        let um = e.documentUndo
        um.beginUndoGrouping()
        _ = e.applyArrangementEdit(.setTempi([TempoPoint(pulse: 96, bpm: 60)]), expectedRevision: e.arrangementRevision,
                                   document: e.documentEpoch, actionName: "t")
        um.endUndoGrouping()
        let folder = tempDir()
        try makeMIDI(folder.appendingPathComponent("drums.mid"))
        let r = ToolResult(markers: [.init(seconds: 4, name: "M")], midi: [.init(file: "drums.mid", name: "Drums (MIDI)")])
        let before = e.linearMIDI.tracks.count, marks = e.arrangementModel?.markers.count ?? 0
        var finished = false
        e.applyToolResult(r, folder: folder, source: src, toolName: "Probe") { finished = true }
        try await waitUntil(20) { finished }
        let t = try #require(e.linearMIDI.tracks.last)
        #expect(e.linearMIDI.tracks.count == before + 1)
        #expect(t.name.contains("Drums (MIDI)"))
        #expect(t.midiChannel == 10 && t.isDrum && t.output == .midi)
        let reg = try #require(t.lane.regions.first)
        #expect(reg.start == 0)
        #expect(reg.notes.map(\.start) == [0, 960, 1920, 2880, 144 * MIDITime.ticksPerPulse])
        #expect(e.arrangementModel?.markers.count == marks + 1)
        #expect(e.arrangementModel?.markers.last?.bar == 1)               // Puls 144 liegt in Takt 1 (0-basiert)
        um.undo()
        #expect(e.linearMIDI.tracks.count == before)
        #expect(e.arrangementModel?.markers.count == marks)
        #expect(e.arrangementModel?.tempi.count == 1)                     // der vorige Schritt bleibt
        um.redo()
        #expect(e.linearMIDI.tracks.count == before + 1)
        #expect(e.arrangementModel?.markers.count == marks + 1)
    }

    /// Tempo und Ausrichten: erkannter Taktanfang 0,25 s nach Beginn → Region rückt so, dass er auf einem Takt liegt;
    /// mit dem neuen Tempo und als ein Undo-Schritt.
    @Test func tempoAndAlignmentAreOneStep() async throws {
        let (e, src) = try engineWithSource(pulse: 100)
        let r = ToolResult(tempo: [.init(seconds: 0, bpm: 100)], downbeats: [0.3])
        var finished = false
        e.applyToolResult(r, folder: tempDir(), source: src, toolName: "Probe") { finished = true }
        try await waitUntil(20) { finished }
        #expect(e.projectBPM == 100)
        let reg = try #require(e.rack.channel(src.track)?.audioLinear?.regions.first)
        // Bei 100 BPM sind 0,3 s = 12 Pulse; Taktanfang bei 100 + 12 = 112 → nächster Takt 96 → Start 84.
        #expect(abs(reg.start - 84) < 0.001)
        e.documentUndo.undo()
        #expect(e.projectBPM == 120)
        #expect(e.rack.channel(src.track)?.audioLinear?.regions.first?.start == 100)
    }

    /// Codex 173-4: eine inzwischen verschobene Quelle verhindert die ganze Übernahme.
    @Test func changedSourceBlocksApply() async throws {
        let (e, src) = try engineWithSource(pulse: 96)
        let regID = src.region
        _ = e.editLinearRegion(src.track, region: regID, .init(start: 384), actionName: "x")
        let r = ToolResult(tempo: [.init(seconds: 0, bpm: 90)], downbeats: [0.25])
        var finished = false
        e.applyToolResult(r, folder: tempDir(), source: src, toolName: "Probe") { finished = true }
        try await waitUntil(20) { finished }
        #expect(e.projectBPM == 120)
        #expect(e.rack.channel(src.track)?.audioLinear?.regions.first?.start == 384)
    }

    /// Codex 173-9: eine unlesbare Datei verhindert alles, auch das Tempo.
    @Test func unreadableFileBlocksEverything() async throws {
        let (e, src) = try engineWithSource(pulse: 0)
        let folder = tempDir()
        try Data("kein midi".utf8).write(to: folder.appendingPathComponent("x.mid"))
        let r = ToolResult(tempo: [.init(seconds: 0, bpm: 90)], midi: [.init(file: "x.mid", name: "X")])
        let before = e.linearMIDI.tracks.count
        var finished = false
        e.applyToolResult(r, folder: folder, source: src, toolName: "Probe") { finished = true }
        try await waitUntil(20) { finished }
        #expect(e.projectBPM == 120)
        #expect(e.linearMIDI.tracks.count == before)
    }

    @Test func previewHalvesDoublesAndShiftsInCounts() {
        let r = ToolResult(tempo: [.init(seconds: 0, bpm: 90), .init(seconds: 4, bpm: 92), .init(seconds: 8, bpm: 92)],
                           downbeats: [0.3])
        var o = ToolApplyOptions()
        #expect(SequencerEngine.toolTempo(r, o) == 92)
        o.tempoFactor = 2
        #expect(SequencerEngine.toolTempo(r, o) == 184)
        o.tempoFactor = 1; o.beatShift = 1
        #expect(abs(SequencerEngine.toolDownbeat(r, o, bpm: 120, meter: .common)! - 0.8) < 1e-9)
        // 6/8 bei Viertel = 120: Zählzeit (Achtel) 0,25 s, Takt 1,5 s; von 0,3 einen Schlag zurück = 0,05.
        let six = TimeSignature(numerator: 6, denominator: 8)
        o.beatShift = -1
        #expect(abs(SequencerEngine.toolDownbeat(r, o, bpm: 120, meter: six)! - 0.05) < 1e-9)
        o.beatShift = -2                                                  // vor den Beginn: einen Takt später
        #expect(abs(SequencerEngine.toolDownbeat(r, o, bpm: 120, meter: six)! - 1.3) < 1e-9)
    }
}

extension ToolRunnerTests {
    @Test func localizedToolMetadataAndFallback() throws {
        let json = #"{"format":1,"id":"kit","name":"Schlagzeug","name_en":"Drums","description":"Text","description_en":"Details","command":["./run"]}"#
        let t = try JSONDecoder().decode(ToolDescriptor.self, from: Data(json.utf8))
        #expect(t.title(Str("de")) == "Schlagzeug" && t.title(Str("en")) == "Drums")
        #expect(t.detail(Str("de")) == "Text" && t.detail(Str("en")) == "Details")
        let old = try makeTool(in: tempDir(), script: "#!/bin/sh\nexit 0")
        #expect(old.title(Str("en")) == "Probe")
        #expect(ToolSetup.installCommand("demucs", root: URL(fileURLWithPath: "/tmp/A' B"))
            == "cd '/tmp/A'\\'' B/demucs' && ./install.sh && ./test.sh")
    }

    @Test func toolSplitsChannelsAndRejectsMissingOutputAtomically() async throws {
        let (e, src) = try engineWithSource(pulse: 0)
        let id = try #require(e.rack.addChannel(name: "Drums"))
        let notes = [10, 4].map { ToolMIDIReader.Note(seconds: 0, duration: 0.1, pitch: 36, velocity: 100, channel: $0) }
        let result = ToolResult(midi: [.init(file: "kit.mid")])
        let initial = e.linearMIDI.tracks.count
        var finished = false
        e.applyToolResult(result, folder: tempDir(), source: src, toolName: "T",
                          options: .init(destination: .existing(UUID())), parsed: [notes]) { finished = true }
        try await waitUntil(10) { finished }
        #expect(e.linearMIDI.tracks.count == initial)
        finished = false
        e.applyToolResult(result, folder: tempDir(), source: src, toolName: "T",
                          options: .init(destination: .existing(id)), parsed: [notes]) { finished = true }
        try await waitUntil(10) { finished }
        let added = e.linearMIDI.tracks.dropFirst(initial)
        #expect(added.map(\.midiChannel) == [4, 10])
        #expect(added.allSatisfy { $0.instrumentID == id })
        e.documentUndo.undo()
        #expect(e.linearMIDI.tracks.count == initial && e.rack.channel(id) != nil)
    }

    @Test func newInstrumentBelongsToOneUndoStep() throws {
        for linear in [true, false] {
            let e = SequencerEngine()
            let um = DocumentUndoManager()
            um.groupsByEvent = false
            e.undoManager = um
            e.rack.setMasterVolume(0)
            e.rack._instantiateOverride = { _, done in done(AVAudioUnitSampler()) }
            defer { e.rack._instantiateOverride = nil; e.rack.replaceAll([]) }
            let ref = PluginRef(description: AVAudioUnitSampler().audioComponentDescription, name: "Drum Kit")
            let info = InstrumentRack.ComponentInfo(ref: ref, manufacturer: "Apple")
            #expect(InstrumentChoice.suggested(drums: true, channels: [], installed: [info]) == .new(ref))
            let existing = try #require(e.rack.addChannel(name: "Existing"))
            let n = e.rack.channels.count
            let count = e.patterns[0].tracks.count
            um.beginUndoGrouping()
            e.addRoutedTrack(linear: linear, choice: .new(ref), action: "Track")
            um.endUndoGrouping()
            #expect(e.rack.channels.count == n + 1)
            let id = try #require(e.rack.channels.last?.id)
            let t = try #require(linear ? e.linearMIDI.tracks.last : e.patterns[0].tracks.last)
            #expect(t.instrumentID == id)
            um.undo()
            #expect(e.rack.channel(id) == nil && e.track(withID: t.id) == nil)
            #expect(e.patterns[0].tracks.count == count)
            um.redo()
            #expect(e.rack.channel(id) != nil && e.track(withID: t.id) === t)
            // Eine spätere Änderung ohne eigenen Undo-Eintrag darf keinen fremden Kanal mitnehmen.
            t.output = .instrument(existing)
            um.undo()
            #expect(e.rack.channel(existing) != nil && e.rack.channel(id) == nil)
        }
    }
}
