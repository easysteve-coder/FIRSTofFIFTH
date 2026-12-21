// Str.swift — All user-facing strings, English (default) / German.
//
// Usage in SwiftUI views:
//   @AppStorage("appLanguage") private var lang: String = "en"
//   private var s: Str { Str(lang) }
//
// Usage in non-SwiftUI code (AppDelegate, Engine):
//   let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")

import Foundation

struct Str {
    let de: Bool
    init(_ lang: String = "en") { de = lang == "de" }

    /// Pick English or German string.
    private func e(_ en: String, _ de: String) -> String { self.de ? de : en }

    // MARK: - App / Menus / Alerts

    var showTooltips:        String { e("Show Tooltips", "Tooltips anzeigen") }
    var languageToggle:      String { de ? "Language: English" : "Sprache: Deutsch" }

    var savePreset:          String { e("Save Project…",       "Projekt speichern…") }
    var openPreset:          String { e("Open Project…",       "Projekt öffnen…") }
    var openRecent:          String { e("Open Recent",         "Zuletzt geöffnet") }
    var clearRecent:         String { e("Clear Recent Files",  "Liste leeren") }
    var newProject:         String { e("New Project",         "Neues Projekt") }
    var newProjectMenuItem: String { e("New",                 "Neu") }
    var saveAsPreset:       String { e("Save As…",            "Speichern unter…") }
    var savePresetInPlace:  String { e("Save",                "Speichern") }
    var copyPattern:         String { e("Copy Pattern",   "Pattern kopieren") }
    var pastePattern:        String { e("Paste Pattern",  "Pattern einfügen") }
    var playMenuItem:        String { e("Play",  "Abspielen") }
    var stopMenuItem:        String { e("Stop",  "Stop") }

    var unsavedTitle:        String { e("Unsaved Changes",
                                        "Ungespeicherte Änderungen") }
    var unsavedMessage:      String { e("Save the current preset before quitting?",
                                        "Soll das aktuelle Preset vor dem Beenden gespeichert werden?") }
    var save:                String { e("Save",    "Speichern") }
    var discard:             String { e("Discard", "Verwerfen") }
    var cancel:              String { e("Cancel",  "Abbrechen") }
    var newProjectUnsavedMessage: String {
        e("Save the current preset before creating a new project?",
          "Soll das aktuelle Preset vor dem Anlegen eines neuen Projekts gespeichert werden?")
    }

    var saveDialogTitle:     String { e("Save Project", "Projekt speichern") }
    var loadDialogTitle:     String { e("Open Project", "Projekt öffnen") }
    var defaultPreset:       String { "MyPreset.fof" }

    func trackName(_ n: Int)    -> String { e("Track \(n)", "Spur \(n)") }
    func audioLoopTrackName(_ n: Int) -> String { e("Loop \(n)", "Loop \(n)") }

    // Audio-Loop (v1.15.0)
    var addAudioLoopTrack:   String { e("Add Audio Loop Track", "Audio-Loop-Spur hinzufügen") }
    var mixerAudioLoopSource: String { "AUDIO-LOOP" }
    // Lineare Audiospur (v1.20.175)
    func linearTrackName(_ n: Int) -> String { e("Audio \(n)", "Audio \(n)") }
    var addLinearAudioTrack: String { e("Add Linear Audio Track", "Lineare Audiospur hinzufügen") }
    var mixerLinearSource:   String { "AUDIO" }
    var linearImport:        String { e("Import Audio File…", "Audiodatei importieren…") }
    var linearImportMessage: String { e("The file is copied at the output's sample rate into the FoF folder “Audio Files” and placed at the start position.",
                                        "Die Datei wird in der Abtastrate des Ausgangs in den FoF-Ordner „Audiodateien“ kopiert und an der Startposition eingesetzt.") }
    var linearImportFailed:  String { e("Audio file could not be imported", "Audiodatei ließ sich nicht importieren") }
    /// Grund eines gescheiterten Imports (15.12.2026).
    func importFailureReason(_ error: Error?) -> String {
        switch error as? LinearAudioImport.Failure {
        case .unreadable: return e("file cannot be read, or its format is not supported",
                                   "Datei nicht lesbar oder Format nicht unterstützt")
        case .conversion: return e("converting to the project's sample rate failed", "Umrechnen in die Abtastrate des Projekts fehlgeschlagen")
        case .empty:      return e("the file contains no audio", "die Datei enthält keinen Ton")
        case .noFolder:   return e("the FoF audio folder is not reachable", "der FoF-Ordner „Audiodateien“ ist nicht erreichbar")
        case .noOutput:   return e("no audio output is active", "kein Audioausgang aktiv")
        case nil:         return e("unknown error", "unbekannter Fehler")
        }
    }
    var undoLinearImport:    String { e("Import Audio", "Audio importieren") }
    // Dateien hineinziehen (v1.20.319)
    var undoDropFiles:       String { e("Import Files", "Dateien importieren") }
    var dropOnlyAudio:       String { e("Only audio files go onto an audio track", "Auf eine Audiospur passen nur Audiodateien") }
    var dropOnlyMIDI:        String { e("Only MIDI files go onto a MIDI track", "Auf eine MIDI-Spur passen nur MIDI-Dateien") }
    var dropMIDIFailed:      String { e("MIDI file could not be read or is too long", "MIDI-Datei ließ sich nicht lesen oder ist zu lang") }
    var dropNoMoreTracks:    String { e("No more tracks possible", "Keine weiteren Spuren möglich") }
    var dropUnknownFile:     String { e("Only audio and MIDI files can be dropped", "Nur Audio- und MIDI-Dateien lassen sich hineinziehen") }
    var dropZoneLabel:       String { e("Drop audio or MIDI files here for new tracks", "Audio- oder MIDI-Dateien hierher ziehen: neue Spuren") }
    var linearRemoveTrack: String { deleteTrack }
    var undoRemoveLinear:    String { e("Delete Audio Track", "Audiospur löschen") }
    var linearRemoveRegion: String { midiDeleteRegion }
    var undoRemoveRegion: String { midiDeleteRegion }
    var regionMenu:          String { e("Region", "Region") }
    var undoSplitRegion:     String { e("Split Region", "Region teilen") }
    var undoJoinRegions:     String { e("Join Regions", "Regionen verbinden") }
    var undoRepeatRegions:   String { e("Repeat Regions", "Regionen wiederholen") }
    var regionSplitAtStart:  String { e("Split at Start Position", "An der Startposition teilen") }
    var regionJoin:          String { e("Join", "Verbinden") }
    var regionRepeat:        String { e("Repeat", "Wiederholen") }
    var regionSplitOutside:  String { e("The start position is not inside a selected region.",
                                        "Die Startposition liegt in keiner gewählten Region.") }
    var regionCopy: String { e("Copy (⌘C)", "Kopieren (⌘C)") }
    var regionCut: String { e("Cut (⌘X)", "Ausschneiden (⌘X)") }
    var regionPaste: String { e("Paste at Start Position (⌘V)", "An der Startposition einsetzen (⌘V)") }
    var undoPasteRegions: String { e("Paste Regions", "Regionen einsetzen") }
    var regionSnapLabel: String { e("Snap", "Raster") }
    var regionSnapTip: String { e("Grid for moving and trimming regions; hold ⌥ while dragging to move freely.",
                                  "Raster beim Verschieben und Kürzen von Regionen; ⌥ beim Ziehen schaltet es ab.") }
    func regionSnapName(_ v: RegionSnap) -> String {
        switch v {
        case .off: return e("Snap: Off", "Raster: Aus")
        case .sixteenth: return e("Snap: 1/16", "Raster: 1/16")
        case .beat: return e("Snap: Beat", "Raster: Schlag")
        case .bar: return e("Snap: Bar", "Raster: Takt")
        }
    }
    var regionSplitTooShort: String { e("Both parts must be at least a sixteenth long.",
                                        "Beide Teile müssen mindestens eine Sechzehntel lang sein.") }
    var regionJoinMixedMute: String { e("Muted and unmuted regions cannot be joined.",
                                        "Stumme und klingende Regionen lassen sich nicht verbinden.") }
    var regionJoinAudioOnlySame: String { e("Only seamless parts of the same recording can be joined.",
                                            "Verbinden geht nur bei lückenlosen Teilen derselben Aufnahme.") }
    var undoMoveRegion:      String { e("Move Region", "Region verschieben") }
    var undoTrimRegion:      String { e("Trim Region", "Region kürzen") }
    var linearMoveLeft:      String { e("Move left", "Nach links verschieben") }
    var linearMoveRight:     String { e("Move right", "Nach rechts verschieben") }
    var linearRegionEditTip: String { e("Drag to move (⌥ without grid), drag an edge to trim, drag a top corner to fade; click to select, ⌫ removes, ← → move",
                                        "Ziehen verschiebt (⌥ ohne Raster), Ziehen an einer Kante kürzt, an einer oberen Ecke blendet ein/aus; Klick wählt aus, ⌫ entfernt, ← → verschieben") }
    var undoFadeRegion:      String { e("Fade Region", "Region blenden") }
    var undoGainRegion:      String { e("Region Gain", "Pegel der Region") }
    var linearGainUp:        String { e("Gain +1 dB", "Pegel +1 dB") }
    var linearGainDown:      String { e("Gain −1 dB", "Pegel −1 dB") }
    var linearGainReset:     String { e("Gain 0 dB", "Pegel 0 dB") }
    var linearFadeReset:     String { e("Remove Fades", "Blenden entfernen") }
    func linearRegionA11yValue(_ fadeIn: String, _ fadeOut: String, _ gain: String) -> String {
        e("Fade in \(fadeIn), fade out \(fadeOut), gain \(gain)", "Einblendung \(fadeIn), Ausblendung \(fadeOut), Pegel \(gain)")
    }
    var linearGainSilent:    String { e("silent", "stumm") }
    var linearFadeInLonger:  String { e("Longer Fade In", "Einblendung länger") }
    var linearFadeInShorter: String { e("Shorter Fade In", "Einblendung kürzer") }
    var linearFadeOutLonger: String { e("Longer Fade Out", "Ausblendung länger") }
    var linearFadeOutShorter: String { e("Shorter Fade Out", "Ausblendung kürzer") }
    var linearEmptyTip:      String { e("Linear audio track: right-click to import an audio file. Plays while the song runs.",
                                        "Lineare Audiospur: Rechtsklick, um eine Audiodatei zu importieren. Spielt, solange der Song läuft.") }
    var linearArmTip:        String { e("Arm: records from the input while the song runs; cycle passes become selectable takes",
                                        "Scharf: nimmt vom Eingang auf, solange der Song läuft; Cycle-Durchgänge werden wählbare Takes") }
    var linearMonitorTip:    String { e("Monitor the input through this channel (before its effects), also while stopped",
                                        "Eingang über diesen Kanal mithören (vor seinen Effekten), auch im Stillstand") }
    var linearGateTip:       String { e("Noise gate: at the input (before monitoring and recording), before or after the fader",
                                        "Rauschgate: am Eingang (vor Mithören und Aufnahme), vor oder nach dem Fader") }
    func linearInputMono(_ n: Int) -> String { e("Input \(n)", "Eingang \(n)") }
    func linearInputStereo(_ n: Int) -> String { e("Inputs \(n)+\(n + 1) (stereo)", "Eingänge \(n)+\(n + 1) (Stereo)") }
    var undoLinearTake:      String { e("Recording", "Aufnahme") }
    var linearRecordNoFolder: String { e("Recording: no folder for audio files", "Aufnahme: kein Ordner für Audiodateien") }
    var linearRecordFileFailed: String { e("Recording: file could not be created", "Aufnahme: Datei ließ sich nicht anlegen") }
    var linearRecordWriteFailed: String { e("Recording: writing to disk failed, take shortened", "Aufnahme: Schreiben auf die Platte gescheitert, Take gekürzt") }
    var linearRecordInputMismatch: String { e("Recording: input not available or at a different sample rate than the output",
                                              "Aufnahme: Eingang fehlt oder läuft mit anderer Abtastrate als der Ausgang") }
    var linearRecordInputFailed: String { e("Recording: the audio input could not be started, track disarmed",
                                            "Aufnahme: Audioeingang ließ sich nicht starten, Spur entschärft") }
    var linearRecordNoWriter: String { e("Recording: passes too short or disk too slow, material missing",
                                         "Aufnahme: Durchgänge zu kurz oder Platte zu langsam, Material fehlt") }
    func linearRateMismatch(file: Double, device: Double) -> String {
        e("Audio file at \(sampleRateLabel(file)), device at \(sampleRateLabel(device)): the file stays silent. Settings ▸ Audio ▸ Sample rate.",
          "Audiodatei mit \(sampleRateLabel(file)), Gerät mit \(sampleRateLabel(device)): die Datei bleibt still. Einstellungen ▸ Audio ▸ Abtastrate.")
    }
    var linearRegionLimit: String { e("Linear track: region limit reached", "Lineare Spur: Höchstzahl an Regionen erreicht") }
    var linearRecordTruncated: String { e("Recording: disk too slow, take shortened", "Aufnahme: Platte zu langsam, Take gekürzt") }
    func linearRegionA11y(_ name: String, _ at: Double, _ seconds: Double) -> String {
        e("Region \(name), at \(String(format: "%.1f", at)) s, length \(String(format: "%.1f", seconds)) s",
          "Region \(name), ab \(String(format: "%.1f", at)) s, Länge \(String(format: "%.1f", seconds)) s")
    }
    func linearRegionTip(_ name: String, _ seconds: Double) -> String {
        e("\(name) · \(String(format: "%.1f", seconds)) s · right-click to remove",
          "\(name) · \(String(format: "%.1f", seconds)) s · Rechtsklick zum Entfernen")
    }
    var loopBadge:           String { "LOOP" }
    var loopRecLabel:        String { "REC" }
    var loopEndLabel:        String { e("END", "ENDE") }
    func recordKeyAccessibility(_ p: RecordPhase) -> String {
        switch p {
        case .idle: return e("Record", "Aufnahme")
        case .armed: return e("Record, armed", "Aufnahme, scharf")
        case .recording: return e("Record, recording", "Aufnahme, nimmt auf")
        case .finishing: return e("Record, finishing", "Aufnahme, wird abgeschlossen")
        }
    }
    var loopUndoLabel:       String { "UNDO" }
    var loopClearLabel:      String { "CLR" }
    var loopMonLabel:        String { "MON" }
    var loopGateLabel:       String { "GATE" }
    // Abspielart der Loop-Spur (v1.20.30)
    var loopPlayHeader:      String { e("PLAY MODE", "ABSPIELART") }
    var loopPlaySliceHeader: String { e("Slice length", "Stücklänge") }
    var loopPlayAmountHeader: String { e("Amount", "Stärke") }
    func trackOutputLoopSlices(_ name: String) -> String { e("\(name) (slices)", "\(name) (Stücke)") }
    var loopGrainSizeHeader: String { e("Grain size", "Korngröße") }
    var loopGrainSpreadHeader: String { e("Spread", "Streuung") }
    var loopPlayTip:         String { e("How the loop plays: forward, reverse, ping-pong, random slices, glitch or granular. Always in time; the recording itself is unchanged.",
                                        "Wie der Loop abläuft: vorwärts, rückwärts, Pingpong, zufällige Stücke, Glitch oder Granular. Immer im Takt; die Aufnahme bleibt unverändert.") }
    func loopPlayName(_ m: LoopPlayMode) -> String {
        switch m {
        case .forward:  return e("Forward", "Vorwärts")
        case .reverse:  return e("Reverse", "Rückwärts")
        case .pingpong: return e("Ping-pong", "Pingpong")
        case .slices:   return e("Random slices", "Zufällige Stücke")
        case .glitch:   return e("Glitch (stutter, reverse, jump)", "Glitch (Stottern, rückwärts, Sprung)")
        case .granular: return e("Granular (cloud of grains)", "Granular (Klangwolke)")
        case .steps:    return e("Slices from a step track (C1 = slice 1)", "Stücke per Step-Spur (C1 = Stück 1)")
        }
    }
    func loopPlayShort(_ m: LoopPlayMode) -> String {
        switch m {
        case .forward:  return "▶"
        case .reverse:  return "◀"
        case .pingpong: return "◀▶"
        case .slices:   return "RND"
        case .glitch:   return "GLT"
        case .granular: return "GRN"
        case .steps:    return "STP"
        }
    }
    var loopRecTip:          String { e("Arm recording (R): starts on the next bar and keeps overdubbing every pass",
                                        "Aufnahme scharf schalten (R): beginnt am nächsten Takt und schichtet in jedem Durchlauf weiter") }
    var loopArmedTip:        String { e("Armed — recording starts on the next bar. Click (R): cancel",
                                        "Scharf — die Aufnahme beginnt am nächsten Takt. Klick (R): abbrechen") }
    var loopRecordingTip:    String { e("Recording (overdub). Click (R): stop at the end of this pass",
                                        "Nimmt auf (Overdub). Klick (R): am Ende dieses Durchlaufs beenden") }
    var loopFinishingTip:    String { e("Stops at the end of this pass. Click (R): keep recording",
                                        "Endet am Ende dieses Durchlaufs. Klick (R): weiter aufnehmen") }
    var loopA11yEmpty: String { e("empty", "leer") }
    func loopA11yLength(_ l: String) -> String { e("recorded, \(l)", "aufgenommen, \(l)") }
    var loopUndoTip:         String { e("Undo only the last pass of this loop (click again: redo). ⌘Z undoes the last step of the whole project.",
                                        "Nur den letzten Durchlauf dieser Loop zurücknehmen (erneut: wiederherstellen). ⌘Z nimmt den letzten Schritt im ganzen Projekt zurück.") }
    var loopClearTip:        String { e("Erase the loop", "Loop löschen") }
    var loopTempoOutOfRange: String { e("Tempo too far from the recording (half to double speed) — loop is silent.",
                                        "Tempo zu weit weg von der Aufnahme (halbe bis doppelte Geschwindigkeit) — Loop schweigt.") }
    // Verkürzung (v1.20.34)
    var loopTrimHeader:      String { e("Length", "Länge") }
    var loopTrimFull:        String { e("Full length", "Ganze Länge") }
    var loopTrimShorter:     String { e("Shorten to", "Verkürzen auf") }
    // Audiodatei laden/speichern (v1.20.33)
    var loopFileLabel:       String { "FILE" }
    var loopFileTip:         String { e("Load an audio file into the loop or save the loop as WAV. You can also drop a file onto the loop track.",
                                        "Audiodatei in den Loop laden oder den Loop als WAV speichern. Eine Datei lässt sich auch auf die Loop-Spur ziehen.") }
    var loopImportItem:      String { e("Import Audio File…", "Audiodatei importieren…") }
    var loopExportItem:      String { e("Save Loop as WAV…", "Loop als WAV sichern …") }
    var loopImportTip:       String { e("The loop takes the file's length in bars (up to 16) and plays it in the project tempo.",
                                        "Der Loop übernimmt die Länge der Datei in Takten (bis 16) und spielt sie im Projekttempo.") }
    var undoLoopTake:        String { e("Loop Recording", "Loop-Aufnahme") }
    var undoLoopImport:      String { e("Import Audio File", "Audiodatei importieren") }
    var loopExportFailed:    String { e("The WAV file could not be written.", "Die WAV-Datei konnte nicht geschrieben werden.") }
    func loopImportFailed(_ name: String) -> String { e("\(name) could not be loaded.", "\(name) ließ sich nicht laden.") }
    func loopImportReason(_ r: AudioLoopFileIO.ImportError) -> String {
        switch r {
        case .unreadable: return e("Unknown or damaged audio format.", "Unbekanntes oder beschädigtes Audioformat.")
        case .tooShort:   return e("The file is too short.", "Die Datei ist zu kurz.")
        case .budget:     return e("Not enough memory left for loops in this project.", "Für Loops ist in diesem Projekt kein Speicher mehr frei.")
        case .busy:       return e("The loop is recording or has changed meanwhile.", "Der Loop nimmt gerade auf oder hat sich inzwischen geändert.")
        }
    }
    var loopBarsTip: String { e("Loop length and phase", "Loop-Länge und Phase") }
    var loopAnnounce: String { e("Preset beat length", "Schlaglänge vorgeben") }
    var loopThrough: String { e("Continuous", "Durchlaufend") }
    var loopReset: String { e("Restart on each downbeat", "An der Eins neu") }
    var loopSpontaneous: String { e("Pedal determines length", "Pedal bestimmt Länge") }
    var loopBarsLockedTip:   String { e("Loop length — erase the loop to change it",
                                        "Loop-Länge — zum Ändern erst den Loop löschen") }
    var loopMonitorTip:      String { e("Monitor the input through this channel",
                                        "Eingang über diesen Kanal mithören") }
    var loopInputTip:        String { e("Audio input, channels and latency", "Audioeingang, Kanäle und Latenz") }
    var loopInputLevelTip:   String { e("Input level (dBFS, peak hold). Active while monitoring, armed or recording",
                                        "Eingangspegel (dBFS, Spitze gehalten). Aktiv beim Mithören, scharf oder bei der Aufnahme") }
    var loopGateTip:         String { e("Noise gate: at the input, before or after the fader",
                                        "Rauschgate: am Eingang, vor oder nach dem Fader") }
    var loopInputHeader:     String { e("INPUT", "EINGANG") }
    func loopInputChannel(_ c: Int, stereo: Bool) -> String { stereo ? "IN \(c + 1)-\(c + 2)" : "IN \(c + 1)" }
    var loopStereo:          String { "Stereo" }
    // Abtastrate des Instruments (v1.18.9)
    var renderRateMenu: String { e("Plug-in sample rate", "Abtastrate des Plug-ins") }

    // Kanal-EQ (v1.18.11)
    var eqTitle:        String { e("Channel EQ", "Kanal-EQ") }
    var eqOpenHelp:     String { e("Channel EQ — click to edit", "Kanal-EQ — Klick zum Bearbeiten") }
    var eqFlat:         String { e("flat", "neutral") }
    var eqOnHelp:       String { e("Turn the EQ on", "EQ einschalten") }
    var eqOffHelp:      String { e("Turn the EQ off (bypass)", "EQ ausschalten (überbrücken)") }
    var eqReset:        String { e("Reset", "Zurücksetzen") }
    var eqResetHelp:    String { e("Reset all bands to their defaults", "Alle Bänder auf Grundeinstellung") }
    var eqBandOnHelp:   String { e("Turn band on", "Band einschalten") }
    var eqBandOffHelp:  String { e("Turn band off", "Band ausschalten") }
    var eqFrequencyHelp: String { e("Frequency — drag or scroll (⌥ fine), double-click resets",
                                    "Frequenz — ziehen oder scrollen (⌥ fein), Doppelklick setzt zurück") }
    var eqGainHelp:     String { e("Gain — drag or scroll (⌥ fine), double-click = 0 dB",
                                   "Pegel — ziehen oder scrollen (⌥ fein), Doppelklick = 0 dB") }
    var eqQHelp:        String { e("Q (bandwidth) — drag or scroll (⌥ fine), double-click resets",
                                   "Güte (Bandbreite) — ziehen oder scrollen (⌥ fein), Doppelklick setzt zurück") }
    var eqSlopeHelp:    String { e("Slope", "Flankensteilheit") }
    var eqGestureHint:  String { e("Drag a point: frequency/gain · ⌘-drag: Q · ⌥: fine · double-click: band on/off · ⌥-click: reset band",
                                   "Punkt ziehen: Frequenz/Pegel · ⌘-Ziehen: Güte · ⌥: fein · Doppelklick: Band ein/aus · ⌥-Klick: Band zurücksetzen") }
    func eqBandShort(_ kind: ChannelEQ.Kind, index: Int) -> String {
        switch kind {
        case .lowCut: return e("Low Cut", "Low Cut")
        case .lowShelf: return e("Low Shelf", "Low Shelf")
        case .bell: return "\(index - 1)"
        case .highShelf: return e("High Shelf", "High Shelf")
        case .highCut: return e("High Cut", "High Cut")
        }
    }
    private func decimal(_ v: Double, digits: Int) -> String {
        let p: Double = digits >= 2 ? 100 : (digits == 1 ? 10 : 1)
        let r = (abs(v) * p).rounded()
        let whole = Int(r / p), frac = Int(r) % Int(p)
        let body = digits == 0 ? "\(whole)" : "\(whole)\(de ? "," : ".")" + String(repeating: "0", count: max(0, digits - String(frac).count)) + "\(frac)"
        return (v < 0 && r > 0 ? "−" : "") + body
    }
    func eqFrequency(_ f: Double) -> String {
        f >= 1000 ? decimal(f / 1000, digits: f >= 10_000 ? 1 : 2) + " kHz" : decimal(f, digits: 0) + " Hz"
    }
    func eqFrequencyShort(_ f: Double) -> String { f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))" }
    func eqGain(_ g: Double) -> String { (g > 0.04 ? "+" : "") + decimal(g, digits: 1) + " dB" }
    func eqQ(_ q: Double) -> String { "Q " + decimal(q, digits: 2) }
    func eqSlope(_ s: Int) -> String { e("\(s) dB/oct", "\(s) dB/Okt.") }
    func kHz(_ rate: Double) -> String {
        let tenths = Int((rate / 100).rounded())
        let v = tenths % 10 == 0 ? "\(tenths / 10)" : (de ? "\(tenths / 10),\(tenths % 10)" : "\(tenths / 10).\(tenths % 10)")
        return "\(v) kHz"
    }
    func renderRateDevice(_ rate: Double?) -> String {
        let r = rate.map { " (\(kHz($0)))" } ?? ""
        return e("Device rate\(r)", "Geräterate\(r)")
    }
    // Geräte von Aufnahme und Wiedergabe (v1.18.7)
    var deviceInputRole:     String { e("RECORDING FROM (input)", "AUFNAHME VON (Eingang)") }
    var deviceOutputRole:    String { e("PLAYBACK TO (output)", "WIEDERGABE ÜBER (Ausgang)") }
    var deviceActive:        String { e("active", "aktiv") }
    var deviceUnknown:       String { e("unknown device", "unbekanntes Gerät") }
    var deviceNone:          String { e("no device", "kein Gerät") }
    func deviceFormat(channels: Int, sampleRate: Double) -> String {
        let tenths = Int((sampleRate / 100).rounded())
        let khz = tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10).\(tenths % 10)"
        let sr = sampleRate > 0 ? " · \(khz) kHz" : ""
        return e("\(channels) ch\(sr)", "\(channels) Kan.\(sr)")
    }
    func deviceInputOff(defaultName: String?) -> String {
        let d = defaultName ?? deviceNone
        return e("Input off — starts when a loop is armed, monitored or measured. It will then use the system default input: \(d).",
                 "Eingang aus — startet beim Scharfschalten, Mithören oder Messen. Er nimmt dann vom Systemstandard-Eingang auf: \(d).")
    }
    func deviceOutputOff(defaultName: String?) -> String {
        let d = defaultName ?? deviceNone
        return e("Output off — starts when an instrument or loop is loaded. It will then use the system default output: \(d).",
                 "Ausgang aus — startet, sobald ein Instrument oder Loop geladen ist. Er spielt dann über den Systemstandard-Ausgang: \(d).")
    }
    func deviceDiffers(defaultName: String?) -> String {
        e("System default is now \(defaultName ?? deviceNone) — still running on the device above until the audio restarts.",
          "Systemstandard ist jetzt \(defaultName ?? deviceNone) — läuft bis zum Neustart des Audios weiter über das Gerät oben.")
    }
    func loopChannelSelection(_ c: Int, stereo: Bool) -> String {
        stereo ? e("Channels \(c + 1)–\(c + 2) · stereo", "Kanäle \(c + 1)–\(c + 2) · Stereo")
               : e("Channel \(c + 1) · mono", "Kanal \(c + 1) · Mono")
    }
    func loopChannelMissing(_ c: Int, stereo: Bool, available: Int) -> String {
        let need = stereo ? c + 2 : c + 1
        return e("This device has \(available) input channel(s) — channel \(need) does not exist; the loop records silence.",
                 "Dieses Gerät hat \(available) Eingangskanal/-kanäle — Kanal \(need) gibt es nicht; der Loop nimmt Stille auf.")
    }
    var deviceInputOffShort: String { e("input off", "Eingang aus") }
    func deviceHeaderTip(input: String, output: String) -> String {
        e("Input: \(input) · Output: \(output)", "Eingang: \(input) · Ausgang: \(output)")
    }
    var loopLatency:         String { e("Latency offset", "Latenzausgleich") }
    var loopLatencyHelp:     String { e("Device latency is compensated automatically. If recordings land late, raise the value; early, lower it.",
                                        "Die Gerätelatenz wird automatisch ausgeglichen. Liegt Aufgenommenes zu spät, Wert erhöhen; zu früh, verringern.") }
    // Latenzmessung per Loopback (v1.15.2)
    var loopMeasureLabel:    String { e("MEASURE", "MESSEN") }
    var loopMeasureRunning:  String { e("measuring…", "misst…") }
    var loopMeasureFailed:   String { e("no click received", "kein Klick empfangen") }
    func loopMeasureResult(roundTripMs: Double, offsetMs: Double, clamped: Bool) -> String {
        let rt = "\((roundTripMs * 10).rounded() / 10)"
        let o = Int(offsetMs.rounded()), off = o >= 0 ? "+\(o)" : "\(o)"
        return clamped ? e("\(rt) ms — offset limited to \(off) ms", "\(rt) ms — Ausgleich begrenzt auf \(off) ms")
                       : e("\(rt) ms → offset \(off) ms", "\(rt) ms → Ausgleich \(off) ms")
    }
    var loopMeasureHelp:     String { e("Connect this channel's output to the selected input with a cable (channel not muted), then measure. The offset is set so recordings land on the beat.",
                                        "Ausgang dieses Kanals per Kabel mit dem gewählten Eingang verbinden (Kanal nicht stumm), dann messen. Der Ausgleich wird so gesetzt, dass Aufnahmen auf dem Schlag liegen.") }
    var gateHeader:          String { "GATE" }
    func gatePosition(_ p: GatePosition) -> String {
        switch p {
        case .off:       return e("Off", "Aus")
        case .input:     return e("Input", "Eingang")
        case .preFader:  return "Pre-Fader"
        case .postFader: return "Post-Fader"
        }
    }
    func gatePositionShort(_ p: GatePosition) -> String {
        switch p {
        case .off:       return e("OFF", "AUS")
        case .input:     return e("IN", "EIN")
        case .preFader:  return "PRE"
        case .postFader: return "POST"
        }
    }
    var gateThreshold:       String { e("Threshold", "Schwelle") }
    var gateRelease:         String { e("Release", "Ausklingen") }
    var gateHold:            String { e("Hold", "Halten") }
    var gateHelp:            String { e("Input: noise never reaches the loop. Pre-fader: after the effects. Post-fader: after the fader.",
                                        "Eingang: Störgeräusche gelangen gar nicht in den Loop. Pre-Fader: nach den Effekten. Post-Fader: nach dem Fader.") }
    var loopEmptyHint:       String { e("Empty — REC or R: recording starts on the next bar",
                                        "Leer — REC oder R: die Aufnahme beginnt am nächsten Takt") }
    var loopNoChannel:       String { e("No audio loop channel — choose one with the output button",
                                        "Kein Audio-Loop-Kanal — über die Ausgangstaste zuweisen") }
    func loopError(_ code: String) -> String {
        switch code {
        case "denied":  return e("Microphone access denied — allow FIRSTofFIFTH in System Settings › Privacy & Security › Microphone.",
                                 "Mikrofonzugriff verweigert — FIRSTofFIFTH in Systemeinstellungen › Datenschutz & Sicherheit › Mikrofon erlauben.")
        case "noInput": return e("No audio input available.", "Kein Audioeingang verfügbar.")
        case "stretched": return e("Overdub only at the loop's own tempo and time signature — it is time-stretched now.",
                                   "Overdub nur im Tempo und in der Taktart des Loops — er wird gerade gedehnt.")
        case "tooLong": return e("Loop too long at this tempo (max. 120 s).", "Loop bei diesem Tempo zu lang (höchstens 120 s).")
        case "budget":  return e("Audio loop memory budget reached (1 GB for all loops of the project).",
                                 "Speicherbudget der Audio-Loops erreicht (1 GB für alle Loops des Projekts).")
        case "noOutput": return e("No audio output — the audio engine is not running.", "Kein Audioausgang — die Audio-Engine läuft nicht.")
        default:        return code
        }
    }
    var loopRateMismatch:    String { e("Input and output run at different sample rates — set both devices to the same rate (Audio MIDI Setup).",
                                        "Ein- und Ausgang laufen mit verschiedenen Abtastraten — beide Geräte auf dieselbe Rate stellen (Audio-MIDI-Setup).") }
    var recordMenuItem:      String { e("Record / Stop (MIDI or Audio Loop track)", "Aufnahme / Ende (MIDI- oder Audio-Loop-Spur)") }

    func muteMenuItem(_ n: Int, isMuted: Bool) -> String {
        isMuted ? e("Unmute Track \(n)", "Spur \(n) einschalten")
                : e("Mute Track \(n)",   "Spur \(n) stummschalten")
    }
    func patternMenuItem(_ letter: String) -> String { "Pattern \(letter)" }
    var patternMenuMore: String { e("Patterns J–P", "Patterns J–P") }

    // MARK: - Transport

    var playTooltip:         String { e("Play (Space)",  "Abspielen (Leertaste)") }
    var stopTooltip:         String { e("Stop (Space)",  "Stop (Leertaste)") }
    var tapTempoTooltip:     String { e("Tap Tempo: click 2× or more to detect BPM",
                                        "Tap Tempo: 2× oder öfter klicken um BPM zu ermitteln") }
    var swingTooltip:        String { e("Swing: 0% = straight, 100% = maximum swing (odd steps delayed). Double-click: 0%",
                                        "Swing: 0% = gerade, 100% = maximaler Swing (ungerade Steps werden verzögert). Doppelklick: 0 %") }
    var intClockTooltip:     String { e("Internal clock — sequencer runs at its own BPM",
                                        "Interner Clock — Sequencer läuft mit eigenem BPM-Takt") }
    var extClockTooltip:     String { e("External MIDI clock — sequencer syncs to incoming clock signal",
                                        "Externer MIDI-Clock — Sequencer synchronisiert sich auf eingehenden Clock-Signal") }
    var learnActiveTooltip:  String { e("MIDI Learn active — assign next incoming note or CC to a parameter · click to deactivate",
                                        "MIDI Learn aktiv — nächste eingehende Note oder CC einem Parameter zuweisen · klicken zum Deaktivieren") }
    var learnInactiveTooltip: String { e("MIDI Learn — assign parameters via incoming MIDI messages",
                                         "MIDI Learn — Parameter per eingehender MIDI-Nachricht belegen") }
    var settingsTooltip:     String { e("Settings — MIDI output, step size and more",
                                        "Einstellungen — MIDI-Ausgang, Step-Größe und weitere Optionen") }
    func patternQueuedTip(_ letter: String) -> String {
        e("Pattern \(letter) — waiting for Track 1 end (cyan)",
          "Pattern \(letter) — wartet auf Track-1-Ende (cyan)")
    }
    func patternSwitchTip(_ letter: String, _ n: Int) -> String {
        e("Switch to Pattern \(letter) (⌘\(n)) · switches at end of Track 1",
          "Pattern \(letter) wechseln (⌘\(n)) · Wechsel erfolgt am Ende von Track 1")
    }

    // MARK: - Status bar

    var running:             String { e("RUNNING", "LÄUFT") }
    var stopped:             String { e("STOPPED", "GESTOPPT") }
    /// StatusBar: Ticks, die ausgelassen wurden (Snapshot nicht erwerbbar) — seit dem letzten Start.
    func timingDropouts(_ n: Int) -> String { e("TIMING: \(n) dropped", "TAKT: \(n) ausgelassen") }
    func timingDropoutsA11y(_ n: Int) -> String {
        e("Timing dropouts since start: \(n)", "Ausgelassene Takte seit dem Start: \(n)")
    }
    /// Transport: Faderlabel für die Step-Breite (Accessibility).
    var stepWidthLabel: String { e("Step width", "Step-Breite") }
    var noMidiOutput:        String { e("No MIDI output selected", "Kein MIDI-Ausgang ausgewählt") }

    // MARK: - Track Header

    var mutedTooltip:        String { e("Track muted (click to unmute)",    "Spur stumm (klicken zum Einschalten)") }
    var muteTooltip:         String { e("Mute this track",                   "Spur stummschalten") }
    var soloActiveTooltip:   String { e("Solo active (all others muted)",    "Solo aktiv (alle anderen stumm)") }
    var soloTooltip:         String { e("Solo — mute all other tracks",      "Nur diesen Track Solo spielen") }
    var deleteTooltip:       String { e("Delete track",                      "Spur löschen") }
    var feelTooltip:         String { e("Set timing offset (feel)",          "Timing-Versatz (Feel) einstellen") }
    var scaleTooltip:        String { e("Set key and mode",                  "Tonart und Modus einstellen") }
    var randomizeTooltip:    String { e("Randomize steps (single notes, chords or mixed, as chosen with ▾)",
                                        "Steps zufällig belegen (Einzeltöne, Akkorde oder gemischt, wie mit ▾ gewählt)") }
    var clearTooltip:        String { e("Clear all steps in this track",     "Alle Steps dieses Tracks löschen") }

    var forwardDirTip:       String { e("Forward: Step 1 → N",               "Vorwärts: Step 1 → N") }
    var reverseDirTip:       String { e("Reverse: Step N → 1",               "Rückwärts: Step N → 1") }
    var pingPongDirTip:      String { e("Ping-Pong: 1→N→1→N…",              "Ping-Pong: 1→N→1→N…") }
    var randomDirTip:        String { e("Random: steps in random order",     "Zufällig: Steps in zufälliger Reihenfolge") }

    // Context menu
    var insertTrackBelow:    String { e("Insert Track Below",  "Spur darunter einfügen") }
    var duplicateTrack:      String { e("Duplicate Track",     "Spur duplizieren") }
    var moveTrackUp:         String { e("Move Up",             "Nach oben") }
    var moveTrackDown:       String { e("Move Down",           "Nach unten") }
    var collapseTrack:       String { e("Collapse Track",      "Spur einklappen") }
    var expandTrack:         String { e("Expand Track",        "Spur aufklappen") }
    var undoMoveTrack:       String { e("Move Track",          "Spur verschieben") }
    var collapseTrackTip:    String { e("Collapse or expand this track (keeps playing)",
                                        "Spur ein- oder aufklappen (spielt weiter)") }
    var dragTrackTip:        String { e("Drag to move the track", "Ziehen verschiebt die Spur") }
    var deleteTrack:         String { e("Delete Track",        "Spur löschen") }

    // Feel popover
    var feelHeader:          String { "FEEL" }
    var feelReset:           String { e("RESET", "RESET") }
    var humanizeHeader:      String { "HUMANIZE" }
    var diceHeader:          String { e("DICE", "WÜRFEL") }
    var diceLive:            String { e("LIVE", "LEBENDIG") }
    var diceFixed:           String { e("FIXED", "FEST") }
    var undoDice:            String { e("Dice", "Würfelart") }
    var diceFixedShort:      String { e("FIX", "FEST") }
    var diceLiveShort:       String { e("LIVE", "LEB.") }
    var diceReroll:          String { e("REROLL", "NEU WÜRFELN") }
    var diceHelp:            String { e("Live: random direction, probability and humanize change on every play. Fixed: the same place always plays the same, also after a jump and in the export.",
                                        "Lebendig: Zufallsrichtung, Wahrscheinlichkeit und Humanize ändern sich bei jedem Abspielen. Fest: dieselbe Stelle klingt immer gleich, auch nach einem Sprung und im Export.") }
    var humanizeHelp:        String { e("Random deviation per note: timing (± ms) and velocity.",
                                        "Zufällige Abweichung je Anschlag: Timing (± ms) und Anschlagstärke.") }
    var nudgeHelp:           String { e("Moves this step earlier or later, in percent of its length (earliest 50 ms before the step).",
                                        "Setzt diesen Step früher oder später, in Prozent seiner Länge (frühestens 50 ms vor dem Step).") }
    var pushed:              String { e("− pushed",   "− pushed") }
    var laidBack:            String { e("laid back +", "laid back +") }

    // Scale picker
    var scaleHeader:         String { e("KEY / SCALE",  "TONART / SCALE") }
    var rootNote:            String { e("ROOT NOTE",    "GRUNDTON") }
    var modeLabel:           String { e("MODE",         "MODUS") }
    func scaleHint(_ root: String, _ scale: String) -> String {
        e("Key: \(root) \(scale) — dimmed = out of scale",
          "Tonart: \(root) \(scale) — abgedunkelt = außerhalb")
    }

    // MARK: - Track Row (selection bar)

    /// Statusleiste bei markierten Steps (v1.20.17); Kürzel wie im Finder (⌘I = Informationen).
    func stepSelectionStatus(_ n: Int, canPaste: Bool) -> String {
        let paste = canPaste ? e(" · ⌘V paste", " · ⌘V einfügen") : ""
        return e(n == 1 ? "1 step selected" : "\(n) steps selected",
                 n == 1 ? "1 Step markiert" : "\(n) Steps markiert")
            + e(" — ⌘C copy", " — ⌘C kopieren") + paste
            + e(" · ⌫ clear · ⌘I edit · ⌘A all · esc deselect",
                " · ⌫ leeren · ⌘I bearbeiten · ⌘A alle · esc aufheben")
    }
    // Bedienungshilfe der gezeichneten Reihen (v1.20.19)
    func a11yStep(_ n: Int) -> String { e("Step \(n)", "Step \(n)") }
    func a11yStepValue(active: Bool, hold: Bool, note: String, velocity: Int) -> String {
        guard active else { return e("Off", "Aus") }
        if hold { return e("On, hold", "An, gehalten") }
        return e("On, \(note), velocity \(velocity)", "An, \(note), Anschlag \(velocity)")
    }
    var a11yEditStep:   String { e("Edit", "Bearbeiten") }
    var a11ySelectStep: String { e("Select", "Markieren") }
    func a11yKnob(_ n: Int) -> String { e("Step \(n) value", "Wert Step \(n)") }
    var selectAllStepsMenu:    String { e("Select All Steps", "Alle Steps markieren") }
    var editSelectedStepsMenu: String { e("Edit Selected Steps…", "Markierte Steps bearbeiten …") }

    // MARK: - CC Row

    var ccRandomizeLabel:    String { e("RND",  "RND") }
    var ccResetLabel:        String { e("CENTER", "MITTE") }
    var ccResetTooltip:      String { e("Set all steps to the center value 64", "Alle Steps auf den Mittelwert 64 setzen") }

    // MARK: - Undo action names

    var undoRandomize:       String { e("Randomize", "Randomize") }
    var undoClear:           String { e("Clear",      "Leeren") }
    var undoPasteSteps:      String { e("Paste Steps", "Steps einfügen") }
    var undoLearnNote:       String { e("Learn Note",  "Note lernen") }
    var undoStep:            String { e("Step",       "Step") }
    var undoStepEdit:        String { e("Edit Step",  "Step ändern") }
    var undoRename:          String { e("Rename Track",    "Spur umbenennen") }
    var undoAddTrack:        String { e("Add Track",       "Spur hinzufügen") }
    var undoDeleteTrack: String { deleteTrack }
    var undoInsertTrack:     String { e("Insert Track",    "Spur einfügen") }
    var undoLoopPass:        String { e("Loop Pass", "Loop-Durchlauf") }
    var undoLoopClear:       String { e("Erase Loop", "Loop löschen") }
    var loopDeleteRecording: String { e("Delete Recording", "Aufnahme löschen") }
    var undoDuplicateTrack: String { duplicateTrack }
    var trackColorMenu:       String { e("Track Color",        "Spurfarbe") }

    // CC-Lane Slice 1 (v1.8.0)
    var ccNumberLabel:       String { e("CC#", "CC#") }
    var undoCCLaneDraw:      String { e("Draw CC Lane",  "CC-Lane zeichnen") }
    var undoCCLaneRandomize: String { e("Randomize CC",  "CC randomisieren") }
    var undoCCLaneReset:     String { e("Reset CC Lane", "CC-Lane zurücksetzen") }
    var addStepTrack:        String { e("Add Step Track", "Step-Spur hinzufügen") }
    var addCCTrack:          String { e("Add CC Track",   "CC-Spur hinzufügen") }
    // MIDI-Spur mit Regionen und Piano Roll (v1.20.93)
    var addMIDITrack:        String { e("Add MIDI Track", "MIDI-Spur hinzufügen") }
    var midiRecordHelp:      String { e("Record: while playing, notes from the MIDI keyboard go into this track (overdub in the loop). Click again to finish the take.",
                                        "Aufnahme: Während der Wiedergabe gehen die Noten vom MIDI-Keyboard in diese Spur (Overdub in der Schleife). Nochmal klicken beendet die Aufnahme.") }
    var midiLengthHelp:      String { e("Length of this track's loop in bars", "Länge der Schleife dieser Spur in Takten") }
    func midiBars(_ n: Int) -> String { de ? (n == 1 ? "1 Takt" : "\(n) Takte") : (n == 1 ? "1 bar" : "\(n) bars") }
    func midiBarsShort(_ n: Int) -> String { de ? "\(n) T" : "\(n) bar" + (n == 1 ? "" : "s") }
    var midiLaneHint:        String { e("Double-click: new region · double-click a region: Piano Roll · drag: move (⌘ finer, ⌥ copy) · right edge: length",
                                        "Doppelklick: neue Region · Doppelklick auf Region: Piano Roll · Ziehen: verschieben (⌘ feiner, ⌥ kopieren) · rechter Rand: Länge") }
    var midiRegionName:      String { e("Region", "Region") }
    var midiRecordingName:   String { e("Recording", "Aufnahme") }
    var undoMIDIRecording:   String { e("MIDI Recording", "MIDI-Aufnahme") }
    var undoRegionEdit:      String { e("Edit Region", "Region bearbeiten") }
    var undoNotesEdit:       String { e("Edit Notes", "Noten bearbeiten") }
    var midiNewRegion:       String { e("New Region", "Neue Region") }
    var midiOpenPianoRoll:   String { e("Open in Piano Roll", "In Piano Roll öffnen") }
    var midiDuplicateRegion: String { e("Duplicate Region", "Region duplizieren") }
    var midiMuteRegion:      String { e("Mute Region", "Region stummschalten") }
    var midiUnmuteRegion:    String { e("Unmute Region", "Region wieder hörbar") }
    var midiDeleteRegion:    String { e("Delete Region", "Region löschen") }
    var midiLoopRegion:      String { e("Fill Loop", "Schleife füllen") }
    func patternCopyFailed(_ why: String) -> String { e("Pattern not copied: \(why)", "Pattern nicht kopiert: \(why)") }
    func patternPasteFailed(_ why: String) -> String { e("Pattern not pasted: \(why)", "Pattern nicht eingefügt: \(why)") }
    var undoWhileEditing:    String { e("Undo waits: finish the edit in the MIDI track first", "Rückgängig wartet: erst die Bearbeitung der MIDI-Spur beenden") }
    var undoWhileRecordingSettles: String { e("Undo waits: the MIDI recording is still being completed, try again in a moment", "Rückgängig wartet: die MIDI-Aufnahme wird noch abgeschlossen, gleich noch einmal versuchen") }
    var replaceWhileRecordingSettles: String {
        e("The MIDI recording is still being completed. Try again in a moment.",
          "Die MIDI-Aufnahme wird noch abgeschlossen. Gleich noch einmal versuchen.")
    }
    var midiTrackRecording:  String { e("This MIDI track is recording — edit it after the take", "Diese MIDI-Spur nimmt gerade auf – nach der Aufnahme bearbeiten") }
    var midiRecordIncomplete: String { e("MIDI recording incomplete: some notes could not be placed in time and were lost", "MIDI-Aufnahme unvollständig: einige Noten ließen sich zeitlich nicht einordnen und gingen verloren") }
    var midiRecordBeforeStart: String { e("Notes played before playback became audible were not recorded", "Noten vor dem hörbaren Beginn wurden nicht aufgenommen") }
    var midiLimitReached:    String { e("MIDI track full: at most \(MIDITime.maxRegionsPerLane) regions and \(MIDITime.maxNotesPerRegion) notes per region",
                                        "MIDI-Spur voll: höchstens \(MIDITime.maxRegionsPerLane) Regionen und \(MIDITime.maxNotesPerRegion) Noten je Region") }
    var pianoRoll:           String { e("Piano Roll", "Piano Roll") }
    var pianoRollSnap:       String { e("Snap", "Raster") }
    var pianoRollSnapOff:    String { e("Off", "Aus") }
    var pianoRollQuantize:   String { e("Quantize", "Quantisieren") }
    var pianoRollQuantizeHelp: String { e("Quantize the selected notes (all if none is selected) to the grid — Q",
                                          "Gewählte Noten (ohne Auswahl alle) aufs Raster setzen — Q") }
    var pianoRollVelocity:   String { e("Velocity", "Anschlag") }
    var pianoRollLength:     String { e("Region length", "Länge der Region") }
    var pianoRollHint:       String { e("Double-click or ⌘-click: note · drag: move · right edge: length · ⌥-drag: copy · ⌫ delete · ↑↓ transpose (⇧ octave) · ←→ by grid · velocity: draw in the lower lane",
                                        "Doppelklick oder ⌘-Klick: Note · Ziehen: verschieben · rechter Rand: Länge · ⌥-Ziehen: kopieren · ⌫ löschen · ↑↓ transponieren (⇧ Oktave) · ←→ ums Raster · Anschlag: in der unteren Leiste zeichnen") }
    var pianoRollNoRegion:   String { e("The region no longer exists.", "Die Region gibt es nicht mehr.") }
    var padLengthHelp:       String { e("Long step: beats and bars of the pattern's time signature. Every step sounds legato with RND.",
                                        "Langer Step: Schläge und Takte der Taktart des Patterns. RND lässt jeden Step legato klingen.") }
    var stepWidthAuto:       String { e("Auto", "Auto") }
    var holdLabel:           String { e("HOLD", "HALTEN") }
    var padWidthHeader:      String { e("STEP WIDTH", "STEP-BREITE") }
    // Song (v1.14.0)
    var songLoopLabel:       String { "LOOP" }
    var songEndLabel:        String { e("END", "ENDE") }
    var songPatternHeader:   String { "PATTERN" }
    var songBarsHeader:      String { e("BARS", "TAKTE") }
    func songBars(_ n: Int) -> String { barsShort(n) }
    /// Zugängliche Beschriftung eines Abschnitts, unabhängig vom Zoom (Codex 103-4).
    func sectionAccessibility(_ number: Int, pattern: String, bars: Int, bpm: Double?, meter: String?) -> String {
        var parts = [e("Section \(number)", "Abschnitt \(number)"), e("pattern \(pattern)", "Pattern \(pattern)"),
                     e("\(bars) bars", "\(bars) Takte")]
        if let bpm { parts.append(songTempoShort(bpm)) }
        if let meter { parts.append(meter) }
        return parts.joined(separator: ", ")
    }
    /// Kurze Taktangabe (Song, Loop-Länge, Pad-Länge).
    func barsShort(_ n: Int) -> String { de ? "\(n) T" : (n == 1 ? "1 bar" : "\(n) bars") }
    /// Anzeige einer Pad-Steplänge in Takten und Schlägen der Taktart (v1.18.12), sonst
    /// „n/d" (Codex N2: Darstellung gehört nicht ins Modell).
    func stepLength(num: Int, den: Int, meter: TimeSignature) -> String {
        guard den == 1 else { return "\(num)/\(den)" }
        let bar = meter.sixteenthsPerBar, beat = meter.sixteenthsPerBeat
        guard num % beat == 0 else { return "\(num)/16" }
        let bars = num / bar, beats = (num % bar) / beat
        if beats == 0 { return barsShort(bars) }
        let b = de ? "\(beats) Sl." : (beats == 1 ? "1 beat" : "\(beats) beats")
        return bars == 0 ? b : barsShort(bars) + " " + b
    }
    // Positionsanzeige und Spurangaben (v1.18.21)
    var positionBarsHelp:  String { e("Position: bar . beat . sixteenth . tick (240 per sixteenth) of what FoF is playing now — click: show time",
                                      "Position: Takt . Schlag . Sechzehntel . Tick (240 je Sechzehntel) dessen, was FoF gerade ausgibt — Klick: Zeit anzeigen") }
    var positionTimeHelp:  String { e("Time since play — click: show bars and beats",
                                      "Zeit seit Start — Klick: Takte und Schläge anzeigen") }
    var tempoFieldHelp:    String { e("Tempo — drag up/down (⇧: fine), double-click to type",
                                      "Tempo — nach oben/unten ziehen (⇧: fein), Doppelklick zum Eintippen") }
    var positionPatternLegend: String { e("PATTERN", "PATTERN") }
    var positionBarsLegend: String { e("BAR BEAT DIV TICK", "TAKT SCHLAG TEIL TICK") }
    var positionTimeLegend: String { e("H MIN SEC MS", "STD MIN SEK MS") }
    func meterBeatUnit(_ m: TimeSignature) -> String {
        let unit: String
        switch m.denominator {
        case 2:  unit = e("halves", "Halbe")
        case 8:  unit = e("eighths", "Achtel")
        case 16: unit = e("sixteenths", "Sechzehntel")
        default: unit = e("quarters", "Viertel")
        }
        return "\(m.numerator) \(unit)"
    }
    var infoNoteValue:     String { e("Note value", "Notenwert") }
    var infoTrackLength:   String { e("Track length", "Spurlänge") }
    var infoAtTempo:       String { e("at the current tempo, without swing and offsets",
                                      "beim aktuellen Tempo, ohne Swing und Versatz") }
    func seconds(_ s: Double) -> String {
        s < 1 ? String(format: "%.1f ms", s * 1000).replacingOccurrences(of: ".", with: de ? "," : ".")
              : String(format: "%.3f s", s).replacingOccurrences(of: ".", with: de ? "," : ".")
    }
    func stepsCount(_ n: Int) -> String { n == 1 ? e("1 step", "1 Step") : e("\(n) steps", "\(n) Steps") }
    /// „1 T 2 Sl. 1/16" bzw. „1 bar 2 beats 1/16"; gebrochen „10/3 /16".
    func span(_ s: (num: Int, den: Int), meter m: TimeSignature) -> String {
        guard let p = TimingInfo.split(sixteenths: s, meter: m) else { return "\(s.num)/\(s.den * 16)" }
        var parts: [String] = []
        if p.bars > 0 { parts.append(barsShort(p.bars)) }
        if p.beats > 0 { parts.append(de ? "\(p.beats) Sl." : (p.beats == 1 ? "1 beat" : "\(p.beats) beats")) }
        if p.sixteenths > 0 { parts.append("\(p.sixteenths)/16") }
        return parts.isEmpty ? "0" : parts.joined(separator: " ")
    }
    // Taktart (v1.18.12)
    var timeSignatureHelp:   String { e("Time signature of this pattern — bars of the song, audio loops, pad lengths, the grid and the plug-in transport follow it",
                                        "Taktart dieses Patterns — Takte im Song, Audio-Loops, Pad-Längen, Raster und der Takt für Plug-ins folgen ihr") }
    /// Länge einer Lane als Text: „Gruppe 3+4", ganze Takte „2 T", sonst Notenwert „1/16"
    /// (v1.18.31).
    func laneLength(_ lane: LaneData, meter: TimeSignature) -> String {
        if lane.stepGroup { return stepGroupLabel + " " + TimeSignature.groupingText(lane.effectiveGroups(meter)) }
        return noteValue(num: lane.stepLengthNumerator, den: lane.stepLengthDenominator, meter: meter)
    }
    /// Länge (in Sechzehnteln) als Notenwert: ganze Takte „2 T", sonst Bruch der ganzen Note.
    func noteValue(num: Int, den: Int, meter: TimeSignature) -> String {
        if den == 1, num % meter.sixteenthsPerBar == 0, num >= meter.sixteenthsPerBar {
            return barsShort(num / meter.sixteenthsPerBar)
        }
        let f = TrackData.wholeFraction(num: num, den: den)
        return "\(f.p)/\(f.q)"
    }
    /// Hilfetext eines Notenwerts: Name und wie viele Steps eine Viertel/Halbe/Ganze füllen.
    func noteValueHelp(p: Int, q: Int) -> String {
        let names: [String: (String, String)] = [
            "1/32": ("thirty-second", "Zweiunddreißigstel"), "1/16": ("sixteenth", "Sechzehntel"),
            "1/8": ("eighth", "Achtel"), "1/4": ("quarter", "Viertel"), "1/2": ("half note", "Halbe"),
            "1/1": ("whole note", "Ganze"), "3/32": ("dotted 32nd", "punktierte Zweiunddreißigstel"),
            "3/16": ("dotted sixteenth", "punktierte Sechzehntel"), "3/8": ("dotted eighth", "punktierte Achtel"),
            "3/4": ("dotted quarter", "punktierte Viertel"), "1/24": ("sixteenth triplet", "Sechzehnteltriole"),
            "1/12": ("eighth triplet", "Achteltriole"), "1/6": ("quarter triplet", "Vierteltriole"),
            "1/3": ("half-note triplet", "Halbetriole"), "1/20": ("sixteenth quintuplet", "Sechzehntelquintole"),
            "1/10": ("eighth quintuplet", "Achtelquintole"), "1/5": ("quarter quintuplet", "Viertelquintole"),
            "1/28": ("sixteenth septuplet", "Sechzehntelseptole"), "1/14": ("eighth septuplet", "Achtelseptole"),
            "1/7": ("quarter septuplet", "Viertelseptole"),
        ]
        let name = names["\(p)/\(q)"].map { e($0.0, $0.1) } ?? "\(p)/\(q)"
        // Wie viele Steps füllen eine Viertel, Halbe oder Ganze genau?
        for (x, en, deName) in [(4, "a quarter", "eine Viertel"), (2, "a half note", "eine Halbe"), (1, "a whole note", "eine Ganze")]
        where q % (x * p) == 0 {
            let n = q / (x * p)
            return e("\(p)/\(q) = \(name): \(n) steps fill \(en)", "\(p)/\(q) = \(name): \(n) Steps füllen \(deName)")
        }
        return "\(p)/\(q) = \(name)"
    }
    func noteRowLabel(_ r: TrackData.NoteRow) -> String {
        switch r {
        case .straight:   return e("STRAIGHT", "GERADE")
        case .dotted:     return e("DOTTED", "PUNKTIERT")
        case .triplet:    return e("TRIPLET", "TRIOLE")
        case .quintuplet: return e("QUINTUPLET", "QUINTOLE")
        case .septuplet:  return e("SEPTUPLET", "SEPTOLE")
        }
    }
    var barsRowLabel:        String { e("BARS", "TAKTE") }
    var groupRowLabel:       String { e("GROUP", "GRUPPE") }
    var customFractionLabel: String { e("OWN VALUE", "EIGENER BRUCH") }
    var customFractionHelp:  String { e("Any note value as a fraction of a whole note, e.g. 5/16 or 1/9 (Return).",
                                        "Jeder Notenwert als Bruch der ganzen Note, z. B. 5/16 oder 1/9 (Return).") }
    var customFractionInvalid: String { e("Not valid (from 1/96 up to 8 bars).", "Ungültig (von 1/96 bis 8 Takte).") }
    var groupsFieldHelp:     String { e("Groups of this track in eighths, separated by + (e.g. 3+4, 3+3+2), Return.",
                                        "Gruppen dieser Spur in Achteln, mit + getrennt (z. B. 3+4, 3+3+2), Return.") }
    var groupsInvalid:       String { e("Not valid: 1–8 groups of 1–64 eighths.", "Ungültig: 1–8 Gruppen zu 1–64 Achteln.") }
    func groupsFit(_ g: [Int], meter: TimeSignature) -> String {
        let sum16 = g.reduce(0, +) * 2, bar = meter.sixteenthsPerBar
        if sum16 % bar == 0 {
            let n = sum16 / bar
            return e(n == 1 ? "fits one bar" : "fits \(n) bars", n == 1 ? "passt in einen Takt" : "passt in \(n) Takte")
        }
        return e("runs against the bar (\(g.reduce(0, +))/8 against \(meter.label))",
                 "läuft gegen den Takt (\(g.reduce(0, +))/8 gegen \(meter.label))")
    }
    var groupingHeader:      String { e("GROUPING", "GRUPPIERUNG") }
    var groupingNone:        String { e("None (even)", "Keine (gleichmäßig)") }
    var groupingCustom:      String { e("Custom…", "Eigene …") }
    func groupingHint(_ n: Int) -> String {
        e("Groups in beats, separated by +; they must add up to \(n) (e.g. 5+2).",
          "Gruppen in Schlägen, mit + getrennt; Summe muss \(n) ergeben (z. B. 5+2).")
    }
    func groupingInvalid(_ n: Int) -> String {
        e("Not valid: 2–8 groups that add up to \(n).", "Ungültig: 2–8 Gruppen mit der Summe \(n).")
    }
    var stepGroupLabel:      String { e("Group", "Gruppe") }
    var stepGroupHelp:       String { e("Each step lasts one group of the time signature's grouping, in turn (3+4: 3/8, 4/8, 3/8 …). Without grouping: one bar.",
                                        "Jeder Step dauert reihum eine Gruppe der Gruppierung der Taktart (3+4: 3/8, 4/8, 3/8 …). Ohne Gruppierung: ein Takt.") }
    func timeSignaturePending(_ now: TimeSignature, _ next: TimeSignature) -> String {
        e("Playing in \(now.label) · \(next.label) applies when this pattern starts again (after a change or stop)",
          "Läuft in \(now.label) · \(next.label) gilt beim nächsten Start dieses Patterns (nach Wechsel oder Stop)")
    }
    var patternSwitchMenu:   String { e("Pattern change without song", "Patternwechsel ohne Song") }
    var patternSwitchOnBar:  String { e("At the next bar line", "Am nächsten Taktstrich") }
    var patternSwitchTrack1: String { e("At the end of track 1", "Am Ende von Spur 1") }
    var patternSwitchHelp:   String { e("Click: when a chosen pattern takes over without song mode",
                                        "Klick: wann ein gewähltes Pattern ohne Song-Modus übernimmt") }
    var undoTimeSignature:   String { e("Time Signature", "Taktart") }
    var songLoopTip:         String { e("At the end the song starts again — click: stop at the end",
                                        "Am Ende beginnt der Song von vorn — klicken: am Ende anhalten") }
    var songEndTip:          String { e("At the end the song stops — click: loop",
                                        "Am Ende hält der Song an — klicken: Schleife") }
    var songAddTip:          String { e("Add scene", "Szene hinzufügen") }
    var songSceneTip:        String { e("Click: choose pattern and length · right-click: menu",
                                        "Klick: Pattern und Länge wählen · Rechtsklick: Menü") }
    var songDeleteScene:     String { e("Delete Scene", "Szene löschen") }
    // Tempo je Abschnitt (v1.20.315)
    var songTempoHeader:     String { "TEMPO" }
    var songTempoAsBefore:   String { e("As before", "Wie vorher") }
    var songTempoAsBeforeTip: String { e("No own tempo: this section keeps the tempo of the one before (the first one the project tempo)",
                                         "Kein eigenes Tempo: der Abschnitt behält das Tempo des vorigen (der erste das Projekttempo)") }
    var songTempoFieldTip:   String { e("Own tempo from this section on — type a value (20–300) and press Return",
                                        "Eigenes Tempo ab diesem Abschnitt — Wert eingeben (20–300) und Return drücken") }
    var songTempoUp:         String { e("Tempo up", "Tempo höher") }
    var songTempoDown:       String { e("Tempo down", "Tempo tiefer") }
    var songTempoExternal:   String { e("With external clock the device sets the tempo.",
                                        "Bei externer Clock gibt das Gerät das Tempo vor.") }
    // Taktart je Abschnitt (v1.20.337, Lineare Basis L2b)
    var songMeterHeader:     String { e("TIME SIGNATURE", "TAKTART") }
    var songMeterAsPattern:  String { e("As pattern", "Wie Pattern") }
    var songMeterAsPatternTip: String { e("No own time signature: the section counts in the time signature of its pattern",
                                          "Keine eigene Taktart: der Abschnitt zählt in der Taktart seines Patterns") }
    var songMeterTip:        String { e("Own time signature of this section. The tracks keep their own grid and run against it as a polyrhythm",
                                        "Eigene Taktart dieses Abschnitts. Die Spuren behalten ihr Raster und laufen als Polyrhythmus dagegen") }
    var loopOwnMeter:        String { e("Loop recording needs a song whose sections all count in the time signature of the pattern.",
                                        "Loop-Aufnahme braucht einen Song, dessen Abschnitte alle in der Taktart des Patterns zählen.") }
    var loopDisarmedPlayTarget: String { e("Loop recording disarmed: Play now plays something else.",
                                          "Loop-Aufnahme entschärft: Play spielt jetzt etwas anderes.") }
    var focusNotTaken: String { e("The play mode could not change just now — click again.",
                                  "Der Wiedergabemodus ließ sich gerade nicht wechseln – bitte noch einmal klicken.") }
    var loopBusyMeter:       String { e("A loop recording is running: the song would change its bar length.",
                                        "Eine Loop-Aufnahme läuft: der Song würde ihre Taktlänge ändern.") }
    var loopMeterChanged:    String { e("Loop recording switched off: time signature changed.",
                                        "Loop-Aufnahme abgeschaltet: Taktart geändert.") }
    var songTimeStopped:     String { e("Songs with sections in their own time signature change their timing while stopped.",
                                        "Songs mit eigener Abschnittstaktart ändern ihre Zeit im Stillstand.") }
    /// Lineare Basis L3a: Songs mit Regionen über einen Teil eines Abschnitts.
    var songWindowsStopped:  String { e("Songs with regions inside a section change while stopped.",
                                        "Songs mit Regionen innerhalb eines Abschnitts ändern sich im Stillstand.") }
    var arrangementStopped:  String { e("Change the arrangement while stopped.", "Arrangement im Stillstand ändern.") }
    var arrangementInvalid:  String { e("This change does not fit the arrangement.", "Diese Änderung passt nicht ins Arrangement.") }
    var arrangementStale:    String { e("The arrangement changed in the meantime.", "Das Arrangement hat sich inzwischen geändert.") }
    var arrangementNoSlots:  String { e("Too many tracks for one pass: the change needs more playback slots.",
                                        "Zu viele Spuren auf einmal: die Änderung braucht mehr Wiedergabeplätze.") }
    // Zeitachse (Z2a-5a)
    var timelineMarkers: String { e("Markers", "Marker") }
    var timelineTempo: String { e("Tempo", "Tempo") }
    var timelineMeter: String { e("Time signature", "Taktart") }
    var timelinePatterns: String { e("Patterns", "Patterns") }
    var timelineAddMarker: String { e("Add a marker at the start position", "Marker am Startpunkt setzen") }
    var timelineAddTempo: String { e("Add a tempo change at the start position", "Tempowechsel am Startpunkt setzen") }
    var timelineAddMeter: String { e("Add a time signature change at the start position", "Taktartwechsel am Startpunkt setzen") }
    var timelineAddClip: String { e("Place the shown pattern at the start position", "Gezeigtes Pattern am Startpunkt einsetzen") }
    var timelineLoopWhole: String { e("Repeat the whole piece", "Ganzes Stück wiederholen") }
    var timelineEmptyHint: String {
        e("Drop audio or MIDI files here, or add a track with +. Right-click the Patterns row to place a pattern.",
          "Audio- oder MIDI-Dateien hierher ziehen oder mit + eine Spur anlegen. Rechtsklick in die Pattern-Zeile setzt ein Pattern ein.")
    }
    var timelineInspectorHint: String { e("Select a clip, marker, tempo or time signature (↑ ↓).",
                                          "Clip, Marker, Tempo oder Taktart wählen (↑ ↓).") }
    var timelineClipTip: String {
        e("Drag to move, ⌥-drag to copy, drag the right edge to change the length. Double-click opens the pattern.",
          "Ziehen verschiebt, mit ⌥ kopiert, die rechte Kante ändert die Länge. Doppelklick öffnet das Pattern.")
    }
    func timelineMarkerName(_ n: Int) -> String { e("Marker \(n)", "Marker \(n)") }
    func timelineMarkerA11y(_ name: String, _ bar: Int) -> String { e("Marker \(name), bar \(bar)", "Marker \(name), Takt \(bar)") }
    func timelineTempoA11y(_ bpm: String, _ bar: Int) -> String { e("Tempo \(bpm) BPM from bar \(bar)", "Tempo \(bpm) BPM ab Takt \(bar)") }
    func timelineMeterA11y(_ m: String, _ bar: Int) -> String { e("Time signature \(m) from bar \(bar)", "Taktart \(m) ab Takt \(bar)") }
    func timelineClipA11y(_ p: String, _ bar: Int, _ bars: Int) -> String {
        e("Pattern \(p), bar \(bar), \(bars) bars", "Pattern \(p), Takt \(bar), \(bars) Takte")
    }
    var arrangementAliasTip: String {
        e("Alias of the pattern clip: click selects it, double-click opens the pattern. Move and copy in the pattern track.",
          "Alias des Pattern-Clips: Klick wählt ihn, Doppelklick öffnet das Pattern. Verschieben und Kopieren in der Pattern-Spur.")
    }
    func arrangementAliasA11y(_ track: String, _ p: String, _ bar: Int, _ bars: Int) -> String {
        e("\(track): alias of pattern \(p), bar \(bar), \(bars) bars", "\(track): Alias von Pattern \(p), Takt \(bar), \(bars) Takte")
    }
    var arrangementOpenPattern: String { e("Open pattern", "Pattern öffnen") }
    func arrangementStepRowA11y(_ name: String) -> String { e("Step track \(name)", "Step-Spur \(name)") }
    var arrangementShowStepRows: String { e("Show step tracks", "Step-Spuren zeigen") }
    var arrangementHideStepRows: String { e("Hide step tracks", "Step-Spuren ausblenden") }
    var timelineStart: String { e("Start", "Start") }
    var timelineLength: String { e("Length", "Länge") }
    var timelinePattern: String { e("Pattern", "Pattern") }
    var timelinePhase: String { e("Phase", "Phase") }
    var timelinePhaseLikePiece: String { e("Like the piece", "Wie Stück") }
    var timelineDuplicate: String { e("Duplicate", "Duplizieren") }
    var timelineDelete: String { e("Delete", "Löschen") }
    var timelineOpenPattern: String { e("Open pattern", "Pattern öffnen") }
    var timelineName: String { e("Name", "Name") }
    var timelineBar: String { e("Bar", "Takt") }
    var timelineNumerator: String { e("Beats", "Schläge") }
    var timelineDenominator: String { e("Note value", "Notenwert") }
    var linearMIDIBeyondEnd: String { e("No room for a MIDI region this late in the piece",
                                        "So spät im Stück ist kein Platz für eine MIDI-Region") }
    var timelineGrouping: String { e("Grouping", "Gruppierung") }
    var timelinePosition: String { e("Position", "Position") }
    func timelineRulerValue(_ bar: Int, _ start: Int, _ cycle: (Int, Int, Bool)?) -> String {
        let pos = e("Position bar \(bar), plays from bar \(start)", "Position Takt \(bar), spielt ab Takt \(start)")
        guard let (a, b, on) = cycle else { return pos + e(", no cycle", ", kein Cycle") }
        return pos + (on ? e(", cycle bars \(a) to \(b)", ", Cycle Takt \(a) bis \(b)")
                         : e(", cycle off (bars \(a) to \(b))", ", Cycle aus (Takt \(a) bis \(b))"))
    }

    func arrangementConversionLosses(rows: Int, bindings: Int) -> String {
        e("Converted to the arrangement. Track variations in \(rows) section(s) and \(bindings) stored link(s) were dropped.",
          "Ins Arrangement umgewandelt. Spurabweichungen in \(rows) Abschnitt(en) und \(bindings) gespeicherte Bindung(en) entfallen.")
    }
    var arrangementLinearOnly: String { e("In the arrangement this comes later, with the pattern part.",
                                          "Im Arrangement kommt das später, mit dem Pattern-Teil.") }
    var songMeterStopped:    String { e("Change the time signature while stopped.", "Taktart im Stillstand ändern.") }
    /// Kurzform im Abschnitt: ganze Zahl ohne Nachkommastellen.
    func songTempoShort(_ bpm: Double) -> String {
        bpm == bpm.rounded() ? String(format: "%.0f BPM", bpm) : String(format: "%.2f BPM", bpm)
    }
    func sectionTempoBadge(_ bpm: Double) -> String { e("Section ", "Abschnitt ") + songTempoShort(bpm) }
    var sectionTempoBadgeTip: String { e("Tempo of the section playing now; the field on the left is the project tempo",
                                         "Tempo des gerade spielenden Abschnitts; das Feld links ist das Projekttempo") }
    var songDuplicateScene:  String { e("Duplicate Scene", "Szene duplizieren") }
    var songMoveLeft:        String { e("Move Left", "Nach links") }
    var songMoveRight:       String { e("Move Right", "Nach rechts") }
    var undoSong:            String { e("Edit Song", "Song bearbeiten") }
    // Arrangement (v1.20.163)
    var splitDividerLabel: String { e("Divider between arrangement and pattern", "Trenner zwischen Arrangement und Pattern") }
    func splitDividerValue(_ percent: Int) -> String { e("Pattern \(percent) %", "Pattern \(percent) %") }
    var arrangementSections: String { e("SECTIONS", "ABSCHNITTE") }
    // Automation (v1.20.240)
    var automationSection: String { e("AUTOMATION", "AUTOMATION") }
    var automationOtherChannels: String { e("BUSES & OTHER CHANNELS", "BUSSE & WEITERE KANÄLE") }
    var automationShowTip: String { e("Show or hide this track's automation", "Automation dieser Spur zeigen oder ausblenden") }
    var automationAddTip: String { e("Add an envelope for a channel", "Hüllkurve für einen Kanal anlegen") }
    var automationVolume: String { e("Volume", "Lautstärke") }
    var automationPan: String { e("Pan", "Panorama") }
    func automationTargetName(_ t: AutomationTarget) -> String {
        if case .parameter(let p) = t { return p.name }
        if let n = t.ccNumber { return automationCCName(n) }
        return t == .pan ? automationPan : automationVolume
    }
    /// MIDI-Controller mit gebräuchlichem Namen (B3, v1.20.385).
    func automationCCName(_ n: UInt8) -> String {
        let names: [UInt8: (String, String)] = [1: ("Mod Wheel", "Modulationsrad"), 2: ("Breath", "Blaswandler"),
                                                4: ("Foot", "Fußregler"), 5: ("Portamento Time", "Portamento-Zeit"),
                                                7: ("Volume", "Lautstärke"), 8: ("Balance", "Balance"),
                                                10: ("Pan", "Panorama"), 11: ("Expression", "Expression"),
                                                71: ("Resonance", "Resonanz"), 72: ("Release", "Release"),
                                                73: ("Attack", "Attack"), 74: ("Cutoff", "Cutoff")]
        guard let nm = names[n] else { return "CC \(n)" }
        return "CC \(n) · " + e(nm.0, nm.1)
    }
    var automationAddCC: String { e("MIDI CC…", "MIDI-CC …") }
    func ccAutomationState(_ st: InstrumentRack.CCAutomationState) -> String? {
        switch st {
        case .active: return nil
        case .noInstrument: return e("no instrument", "kein Instrument")
        case .bypassed: return e("instrument bypassed", "Instrument umgangen")
        case .frozen: return e("frozen", "eingefroren")
        case .conflict: return e("pattern CC track wins", "Pattern-CC-Spur hat Vorrang")
        case .limit: return e("too many CC curves", "zu viele CC-Kurven")
        }
    }
    func ccAutomationOverLimit(_ n: Int) -> String {
        e("\(n) MIDI CC curve(s) over the limit of \(CCAutomationSnapshot.maxEntries) stay silent (later channels first).",
          "\(n) MIDI-CC-Kurve(n) über der Grenze von \(CCAutomationSnapshot.maxEntries) bleiben stumm (spätere Kanäle zuerst).")
    }
    var ccAutomationExportMissing: String {
        e("MIDI CC curves are not exported yet: ", "MIDI-CC-Kurven werden noch nicht exportiert: ")
    }
    var ccAutomationPatternWins: String {
        e("A CC track in a pattern sends this controller to the same instrument. It takes priority, so this curve stays silent.",
          "Eine CC-Spur in einem Pattern sendet diesen Regler an dasselbe Instrument. Sie hat Vorrang, diese Kurve bleibt stumm.")
    }
    /// VoiceOver: Punkte einer MIDI-CC-Kurve mit Lage (Takt/Schlag nicht bekannt: Pulse), Wert oder Ende (Codex 107-3).
    func ccAutomationSummary(_ pts: [(Double, Double?)]) -> String {
        guard !pts.isEmpty else { return e("empty", "leer") }
        let shown = pts.prefix(8).map { p in
            "\(Int(p.0)): " + (p.1.map { String(Int($0)) } ?? e("end", "Ende"))
        }
        return automationPoints(pts.count) + " — " + shown.joined(separator: ", ") + (pts.count > 8 ? " …" : "")
    }
    var automationEndHere: String { e("Automation Ends Here", "Automation endet hier") }
    var automationEndHereTip: String { e("From this point the curve sends nothing until the next point",
                                         "Ab diesem Punkt sendet die Kurve nichts bis zum nächsten Punkt") }
    var paramCCWins: String {
        e("A CC track or mapping owns this parameter, even when muted or in an unused pattern. Read is inactive.",
          "Eine CC-Spur oder Zuweisung belegt diesen Regler, auch stumm oder in einem unbenutzten Pattern. Read bleibt wirkungslos.")
    }
    var paramExportMissing: String { e("Plug-in curves omitted on channels — ", "Plug-in-Kurven ausgelassen auf Kanälen — ") }
    var paramUnavailable: String { e("No verified, separately restorable parameter", "Kein geprüft einzeln wiederherstellbarer Regler") }
    var paramLimit: String { e("Limit reached (32 lanes per channel)", "Grenze erreicht (32 Kurven pro Kanal)") }
    var paramSteps: String { e("Pulse steps", "Pulsstufen") }
    var paramProtected: String {
        e("Read uses the sound saved before automation. Turn Read off before editing the plug-in.",
          "Read sichert den Klang vor der Automation. Vor Änderungen im Plug-in Read ausschalten.")
    }
    var automationAddParameter: String { e("Plug-in Parameter…", "Plug-in-Regler …") }
    func automationParameterState(_ st: InstrumentRack.ParamAutomationState) -> String? {
        switch st {
        case .active: return nil
        case .offGrid: return e("move points to whole pulses", "Punkte auf ganze Pulse setzen")
        case .unresolved: return e("missing or unsupported", "fehlt oder ungeprüft")
        case .frozen: return e("frozen", "eingefroren")
        case .conflict: return e("CC or another envelope controls it", "CC oder andere Kurve steuert ihn")
        case .limit: return e("too many on this plug-in", "zu viele an diesem Plug-in")
        case .bypassed: return e("plug-in bypassed", "Plug-in überbrückt")
        case .pending: return e("connecting…", "wird verbunden …")
        }
    }
    var automationParameterStateTip: String {
        e("This envelope has no effect right now.", "Diese Hüllkurve wirkt gerade nicht.")
    }
    func freezeBlockedByAutomation(_ ch: String) -> String {
        e("\(ch): a plug-in parameter envelope is active — turn it off to freeze.",
          "\(ch): Eine Hüllkurve auf einem Plug-in-Regler ist aktiv — zum Einfrieren ausschalten.")
    }
    /// Hüllkurve eines Sends (v1.20.247), mit dem Namen des Busses.
    func automationSendName(_ bus: String) -> String { e("Send \(bus)", "Send \(bus)") }
    var automationOff: String { e("Off", "Aus") }
    var automationModeTip: String {
        e("Automation mode (like Logic). Read plays the envelope; Touch writes while you hold the fader; Latch keeps writing after release; Write overwrites from Play until Stop. Off: the fader applies.",
          "Automationsmodus (wie Logic). Read spielt die Hüllkurve; Touch schreibt, solange du den Fader hältst; Latch schreibt nach dem Loslassen weiter; Write überschreibt von Play bis Stopp. Aus: Es gilt der Fader.")
    }
    var recordOnlyPlayingPattern: String {
        e("Recording works only in the pattern that is playing", "Aufnahme nur im Pattern, das gerade spielt")
    }
    var songHasNoSection: String {
        e("No pattern in the arrangement yet — the pattern loops. Right-click the Patterns row to place one.",
          "Noch kein Pattern im Arrangement – das Pattern spielt in Schleife. Rechtsklick in die Pattern-Zeile setzt eines ein.")
    }
    var playModeSong: String { e("SONG", "SONG") }
    func playModePattern(_ name: String) -> String { e("PATTERN \(name)", "PATTERN \(name)") }
    var playModeTip: String {
        e("What Play plays: the song when the arrangement has focus, the shown pattern in a loop when the pattern has focus",
          "Was Play spielt: den Song, wenn das Arrangement den Fokus hat, das gezeigte Pattern in Schleife, wenn das Pattern den Fokus hat")
    }
    var automationNeedsSong: String {
        e("Automation plays only with the arrangement in focus — click into the timeline",
          "Automation spielt nur, wenn das Arrangement den Fokus hat – in den Zeitstrahl klicken")
    }
    var automationRemove: String { e("Remove Envelope", "Hüllkurve entfernen") }
    var automationLinear: String { e("Linear", "Linear") }
    var automationHold: String { e("Hold", "Halten") }
    var automationDeletePoint: String { e("Delete Point", "Punkt löschen") }
    var automationClear: String { e("Clear All Points", "Alle Punkte löschen") }
    var automationChangedMeanwhile: String {
        e("The automation changed meanwhile. Edit not applied.", "Die Automation wurde inzwischen geändert. Bearbeitung nicht übernommen.")
    }
    func automationPoints(_ n: Int) -> String { n == 1 ? e("1 point", "1 Punkt") : e("\(n) points", "\(n) Punkte") }
    var undoAutomation: String { e("Automation", "Automation") }
    var automationTooManyPoints: String {
        e("Automation not written: the envelope would exceed its point limit.",
          "Automation nicht geschrieben: Die Hüllkurve hätte zu viele Punkte.")
    }
    var undoAutomationWrite: String { e("Write Automation", "Automation schreiben") }
    func automationModeName(_ m: AutomationMode) -> String {
        switch m {
        case .read: return "Read"
        case .touch: return "Touch"
        case .latch: return "Latch"
        case .write: return "Write"
        }
    }
    var arrangementBars:     String { e("BAR", "TAKT") }
    var arrangementEmptyHint: String { e("No sections yet — + adds one. A section plays a pattern for a number of bars; every track of the pattern becomes a clip.",
                                         "Noch keine Abschnitte — + fügt einen hinzu. Ein Abschnitt spielt ein Pattern für eine Anzahl Takte; jede Spur des Patterns wird ein Clip.") }
    var catchTip: String {
        e("Catch: while the song plays and the arrangement has focus, the editor shows the playing pattern",
          "Mitlauf: Läuft der Song und hat das Arrangement den Fokus, zeigt der Editor das spielende Pattern")
    }
    var patternRename: String { e("Rename Pattern…", "Pattern umbenennen …") }
    func patternRenameTitle(_ letter: String) -> String { e("Name of pattern \(letter)", "Name von Pattern \(letter)") }
    func patternInsertShown(_ name: String) -> String { e("Insert Shown Pattern \(name)", "Gezeigtes Pattern \(name) einsetzen") }
    var patternNewHere: String { e("New Pattern Here", "Neues Pattern hier") }
    var patternInsertHere: String { e("Insert Pattern Here", "Pattern hier einsetzen") }
    var patternShow: String { e("Show Pattern in Editor", "Pattern im Editor zeigen") }
    var patternNone: String { e("No patterns yet", "Noch keine Patterns") }
    var tileDropInsideSong: String { e("Drop inside the song (within its sections)", "Innerhalb des Songs ablegen (in den Abschnitten)") }
    var clipUndoPlacePattern: String { e("Place Pattern", "Pattern einsetzen") }
    var arrangementSongOffHint: String { e("The pattern has focus — Play loops the pattern. Click into the timeline to play the song.",
                                           "Das Pattern hat den Fokus – Play wiederholt das Pattern. Klick in den Zeitstrahl spielt den Song.") }
    func arrangementClipTip(_ pattern: String, _ cycle: String?, spans: Int = 0) -> String {
        let c = cycle.map { e(" · cycle \($0)", " · Zyklus \($0)") } ?? ""
        let r = spans == 1 ? e(" · 1 range", " · 1 Bereich")
              : spans > 1 ? e(" · \(spans) ranges", " · \(spans) Bereiche") : ""
        return e("Pattern \(pattern)\(c)\(r) · drag: move (⌥ copy), edges: length, ⌫ delete, double-click: open in pattern view",
                 "Pattern \(pattern)\(c)\(r) · Ziehen: verschieben (⌥ kopieren), Ränder: Länge, ⌫ löschen, Doppelklick: in der Pattern-Ansicht öffnen")
    }
    // Pattern-Clips bearbeiten (L5b, v1.20.351)
    var clipUndoMove:     String { e("Move Clip", "Clip verschieben") }
    var clipUndoCopy:     String { e("Copy Clip", "Clip kopieren") }
    var clipUndoResize:   String { e("Resize Clip", "Cliplänge ändern") }
    var clipUndoDelete:   String { e("Delete Clip", "Clip löschen") }
    var clipUndoInsert:   String { e("Insert Bar", "Takt einsetzen") }
    var clipDelete:       String { e("Delete Clip", "Clip löschen") }
    func clipEditSection(_ n: Int) -> String { e("Section \(n): Choose Source…", "Abschnitt \(n): Quelle wählen…") }
    var clipMoveLeft:     String { e("Move One Bar Earlier", "Einen Takt früher") }
    var clipMoveRight:    String { e("Move One Bar Later", "Einen Takt später") }
    func clipAccessibility(_ pattern: String, _ from: Int, _ to: Int) -> String {
        e("Pattern \(pattern), bars \(from + 1) to \(to)", "Pattern \(pattern), Takt \(from + 1) bis \(to)")
    }
    var arrangementZoomIn:   String { e("Zoom in", "Vergrößern") }
    var arrangementZoom:     String { e("Arrangement width", "Breite des Arrangements") }
    var arrangementZoomFit:  String { e("Fit the whole piece", "Ganzes Stück einpassen") }
    var arrangementTrackHeight: String { e("Track height", "Spurhöhe") }
    var arrangementCycle:    String { e("Cycle", "Cycle") }
    func clipPhaseName(_ p: ClipPhase) -> String {
        switch p {
        case .clip:       return e("From clip", "Ab Clip")
        case .continuous: return e("Continuous", "Durchlaufend")
        case .resume:     return e("Resume", "Fortsetzen")
        }
    }
    func clipPhaseHeader(_ name: String) -> String { e("PHASE: \(name)", "PHASE: \(name)") }
    var clipPhaseDefaultTip: String { e("Phase of new clips: where a track's cycle stands when its clip starts. From clip: starts at the clip. Continuous: counts from bar 1 of the song. Resume: continues across back-to-back clips of the track.",
                                        "Phase neuer Clips: wo der Zyklus einer Spur steht, wenn ihr Clip beginnt. Ab Clip: beginnt am Clip. Durchlaufend: zählt ab Takt 1 des Stücks. Fortsetzen: läuft über direkt folgende Clips der Spur weiter.") }
    var arrangementGapTip: String { e("Click: choose what this track plays in this section · double-click: insert a bar here",
                                      "Klick: wählen, was diese Spur in diesem Abschnitt spielt · Doppelklick: hier einen Takt einsetzen") }
    var arrangementEmptyCellTip: String { e("Click: choose what this track plays in this section",
                                            "Klick: wählen, was diese Spur in diesem Abschnitt spielt") }
    var rowCellSourceHeader: String { e("PLAYS IN THIS SECTION", "SPIELT IN DIESEM ABSCHNITT") }
    var rowCellEmpty:        String { e("Empty", "Leer") }
    var transposeAllMenu:      String { e("Transpose All Steps", "Alle Steps transponieren") }
    var transposeSelectedMenu: String { e("Transpose Selected Steps", "Markierte Steps transponieren") }
    var undoTranspose:         String { e("Transpose", "Transponieren") }
    func transposeValue(_ v: Int) -> String {
        let sign = v > 0 ? "+" : "−"
        switch abs(v) {
        case 12: return e("\(sign)1 Octave", "\(sign)1 Oktave")
        case 7:  return e("\(sign)7 Semitones (Fifth)", "\(sign)7 Halbtöne (Quinte)")
        case 5:  return e("\(sign)5 Semitones (Fourth)", "\(sign)5 Halbtöne (Quarte)")
        case 1:  return e("\(sign)1 Semitone", "\(sign)1 Halbton")
        default: return e("\(sign)\(abs(v)) Semitones", "\(sign)\(abs(v)) Halbtöne")
        }
    }
    var octaveDown:            String { e("−OCT", "−OKT") }
    var octaveUp:              String { e("+OCT", "+OKT") }
    var cycleToRegion:       String { e("Set Cycle to Region", "Cycle auf Region setzen") }
    var regionToCycle:       String { e("Make Cycle in Arrangement", "Als Zyklus ins Arrangement") }
    var regionToCycleTip:    String { e("Turns this region into a new pattern MIDI track that loops in the section where the region starts; the region leaves the linear track.",
                                        "Macht aus der Region eine neue Pattern-MIDI-Spur, die im Abschnitt, an dessen Anfang die Region liegt, als Schleife spielt; die Region verlässt die lineare Spur.") }
    var regionToCycleNeedsSectionStart: String { e("The region must start at the beginning of a section.", "Die Region muss am Anfang eines Abschnitts liegen.") }
    var regionToCycleBeyondSection: String { e("The region extends past its section. Shorten it to the section first.",
                                               "Die Region ragt über ihren Abschnitt hinaus. Bitte zuerst auf den Abschnitt kürzen.") }
    var regionToCycleStopFirst: String { e("A region can only become a cycle while stopped. Stop playback first.",
                                           "Eine Region lässt sich nur im Stillstand zum Zyklus machen. Bitte zuerst die Wiedergabe anhalten.") }
    var regionToCycleTooLong: String { e("The region is longer than the longest MIDI loop (64 bars).", "Die Region ist länger als die längste MIDI-Schleife (64 Takte).") }
    // Performance aufnehmen (v1.20.258, Etappe 7)
    // Metronom und Einzähler (v1.20.333)
    var metronomeLabel: String { e("Metronome", "Metronom") }
    var metronomeTip: String { e("Metronome: click on every beat, accented on the one. Right-click: only while recording or always, volume.",
                                 "Metronom: Klick auf jeder Zählzeit, betont auf der Eins. Rechtsklick: nur bei Aufnahme oder immer, Lautstärke.") }
    var metronomeOnlyRecording: String { e("Only while recording", "Nur bei Aufnahme") }
    var metronomeAlways: String { e("Always", "Immer") }
    var metronomeQuiet: String { e("Volume: quiet", "Lautstärke: leise") }
    var metronomeMedium: String { e("Volume: medium", "Lautstärke: mittel") }
    var metronomeLoud: String { e("Volume: loud", "Lautstärke: laut") }
    var countInLabel: String { e("Count-in", "Einzähler") }
    var countInTip: String { e("Count-in: before a recording (a track armed), FoF counts in at the tempo and time signature of the start position. Right-click: 1 or 2 bars.",
                               "Einzähler: vor einer Aufnahme (eine Spur scharf) zählt FoF im Tempo und in der Taktart der Startstelle ein. Rechtsklick: 1 oder 2 Takte.") }
    func countInBars(_ n: Int) -> String { n == 1 ? e("1 bar", "1 Takt") : e("\(n) bars", "\(n) Takte") }
    var stateOn: String { e("on", "ein") }
    var stateOff: String { e("off", "aus") }

    var performanceTip: String { e("Record performance: while patterns play (song off), FoF records pattern changes and track mutes. On stop they are appended to the arrangement as sections and the song is switched on. A track muted now but heard in the recording is unmuted in its pattern; earlier sections keep it silent. Switching the key on while playing starts at the nearest bar; switching it off discards the recording.",
                                   "Performance aufnehmen: Während Patterns spielen (Song aus), schreibt FoF Patternwechsel und Stummschaltungen mit. Beim Stopp kommen sie als Abschnitte hinten ans Arrangement, und der Song wird eingeschaltet. Eine jetzt stumme Spur, die in der Aufnahme klang, wird im Pattern entstummt; frühere Abschnitte behalten sie stumm. Einschalten im Lauf beginnt am nächstgelegenen Taktstrich, Ausschalten verwirft die Aufnahme.") }
    var performanceSoloActive: String { e("Performance not added: a track in one of its patterns is soloed, so silent rows would change what earlier sections play. Clear solo and record again.",
                                          "Performance nicht übernommen: In einem ihrer Patterns ist eine Spur auf Solo. Stumme Zeilen würden ändern, was frühere Abschnitte spielen. Bitte Solo lösen und neu aufnehmen.") }
    var performanceTempoUnknown: String { e("Performance not added: the song has section tempos, and the tempo changed during the recording or came from an external clock. Record again at one fixed tempo with the internal clock.",
                                            "Performance nicht übernommen: Der Song hat Abschnittstempi, und das Tempo hat sich während der Aufnahme geändert oder kam von einer externen Clock. Bitte mit interner Clock in einem festen Tempo neu aufnehmen.") }
    var performanceWouldChangeArrangement: String { e("Performance not added: unmuting its tracks would change how earlier sections play (a track would start at a different point). Nothing was changed.",
                                                      "Performance nicht übernommen: Das Entstummen ihrer Spuren würde ändern, wie frühere Abschnitte spielen (eine Spur setzte an anderer Stelle ein). Es wurde nichts verändert.") }
    var performanceBlocksReplace: String { e("A performance is being recorded. Stop playback first, then open or create a project.",
                                             "Eine Performance wird aufgenommen. Bitte zuerst stoppen, dann ein Projekt öffnen oder neu anlegen.") }
    var performanceChangedAfterStop: String { e("Performance not added: a muted track it recorded was changed after stop. Your change was kept.",
                                                "Performance nicht übernommen: Eine Spur, deren Stummschaltung sie aufgenommen hat, wurde nach dem Stopp verändert. Deine Änderung bleibt.") }
    var performanceFrozen: String { e("Performance not added: frozen channels are not supported by performance recording yet.",
                                      "Performance nicht übernommen: Eingefrorene Kanäle werden von der Performance-Aufnahme noch nicht unterstützt.") }
    var freezeDuringPerformance: String { e("Freeze is not available while Record Performance is on. Switch it off first.",
                                            "Einfrieren geht nicht, solange „Performance aufnehmen“ an ist. Bitte zuerst ausschalten.") }
    var performanceDiscarded: String { e("Performance recording discarded.", "Performance-Aufnahme verworfen.") }
    var performanceLabel: String { e("Record Performance", "Performance aufnehmen") }
    var performanceStateOn: String { e("on", "an") }
    var performanceStateOff: String { e("off", "aus") }
    var performanceStateRecording: String { e("recording", "nimmt auf") }
    var undoPerformance: String { e("Record Performance", "Performance aufnehmen") }
    var performanceSongActive: String { e("The song is on: performance recording only works in pattern mode. Switch the song off first.",
                                          "Der Song ist an: Performance aufnehmen geht nur im Pattern-Modus. Bitte zuerst den Song ausschalten.") }
    func performanceAppended(_ n: Int) -> String { e("Performance: \(n) section(s) appended to the arrangement.",
                                                     "Performance: \(n) Abschnitt(e) an das Arrangement angehängt.") }
    func performanceDropped(_ n: Int) -> String { e("Performance: the arrangement is full, \(n) section(s) were left out.",
                                                    "Performance: Das Arrangement ist voll, \(n) Abschnitt(e) fehlen.") }
    var undoRegionToCycle:   String { e("Region to Cycle", "Region als Zyklus") }
    var rollOutClip:         String { e("Roll Out to Linear MIDI", "Auf lineare MIDI-Spur ausrollen") }
    var rollOutTip:          String { e("Writes exactly the notes this clip plays here (random choices fixed once) as a region on a linear MIDI track; the clip becomes empty.",
                                       "Schreibt genau die Noten, die dieser Clip hier spielt (Zufall einmal festgelegt), als Region auf eine lineare MIDI-Spur; der Clip wird leer.") }
    var rollOutNeedsSong:    String { e("Rolling out needs the song switched on.", "Ausrollen geht nur mit eingeschaltetem Song.") }
    var rowCellMultiHint:    String { e("This row has several clips here – edit them in the arrangement (right-click a clip to split or join).", "Diese Zeile hat hier mehrere Clips – bearbeite sie im Arrangement (Rechtsklick auf einen Clip zum Teilen oder Verbinden).") }
    var clipSplitHere:       String { e("Split at bar", "Teilen bei Takt") }
    var clipJoinNext:        String { e("Join with next", "Mit nächstem verbinden") }
    var clipUndoSplit:       String { e("Split Clip", "Clip teilen") }
    var clipUndoJoin:        String { e("Join Clips", "Clips verbinden") }
    var rollOutWouldShift:   String { e("This clip continues into the next section; rolling it out would move the notes there.", "Der Clip läuft im nächsten Abschnitt weiter; Ausrollen würde die Noten dort verschieben.") }
    var rollOutNotPossible:  String { e("Only step and MIDI tracks with a clip here can be rolled out.", "Ausrollen geht nur für Step- und MIDI-Spuren mit einem Clip an dieser Stelle.") }
    func rowCellLikeSection(_ p: String) -> String { e("Like section (\(p))", "Wie Abschnitt (\(p))") }
    var rowCellPhaseHeader:  String { e("PHASE OF A CLIP STARTING HERE", "PHASE EINES HIER BEGINNENDEN CLIPS") }
    var rowCellPhaseHint:    String { e("A clip lasts as long as the track plays the same pattern in consecutive sections.",
                                        "Ein Clip dauert, solange die Spur in aufeinanderfolgenden Abschnitten dasselbe Pattern spielt.") }
    var arrangementCycleOnTip: String { e("Cycle is on: playback repeats the yellow range · click: off",
                                          "Cycle ist an: die Wiedergabe wiederholt den gelben Bereich · Klick: aus") }
    var arrangementCycleOffTip: String { e("Cycle: repeat a range · drag in the ruler to set it",
                                           "Cycle: einen Bereich wiederholen · im Lineal ziehen, um ihn festzulegen") }
    var arrangementRulerTip: String { e("Upper half – cycle: drag to set, drag the middle to move, drag an edge to resize, click to turn on/off · lower half: click plays from this bar (while playing: jump at the next bar line)",
                                        "Obere Hälfte – Cycle: ziehen setzt, Mitte ziehen verschiebt, Rand ziehen ändert die Länge, Klick schaltet ein/aus · untere Hälfte: Klick spielt ab diesem Takt (während der Wiedergabe: Sprung am nächsten Taktstrich)") }
    var arrangementZoomOut:  String { e("Zoom out", "Verkleinern") }
    func patternSwitchTipNoKey(_ letter: String) -> String {
        e("Switch to Pattern \(letter) · switches at end of Track 1",
          "Pattern \(letter) wechseln · Wechsel erfolgt am Ende von Track 1")
    }
    var padWidthHelp:        String { e("Display width of this track's long steps. 1:1: true to time, lined up with the other tracks. ½: half as wide. Auto: compact, by length. Only changes the view, not the sound. Group steps (different lengths) always use Auto.",
                                        "Anzeigebreite der langen Steps dieser Spur. 1:1: zeitgetreu, passt unter die anderen Spuren. ½: halb so breit. Auto: kompakt nach Länge. Ändert nur die Ansicht, nicht den Klang. Steps mit Länge „Gruppe“ (verschieden lang) immer Auto.") }
    /// Wahl der Breite langer Steps (v1.20.23).
    func stepWidthChoice(_ w: Int) -> String {
        switch w {
        case LaneData.timeTrueWidth: return "1:1"
        case LaneData.halfWidth:     return "½"
        case 0:                      return stepWidthAuto
        default:                     return "\(w)"
        }
    }
    /// Kurzform im Spurkopf.
    func stepWidthShort(_ w: Int) -> String { w == 0 ? "A" : stepWidthChoice(w) }
    var fixedNoteLabel:      String { e("FIXED", "FEST") }
    var fixedNoteHelp:       String { e("Fixed note or chord for the whole track: every step plays it (e.g. a kick or a held chord). Switching on takes this step's notes; the keyboard then edits it. The steps keep their own notes and get them back when switched off.",
                                        "Fester Ton oder Akkord für die ganze Spur: Jeder Step spielt ihn (z. B. eine Kick oder einen Akkord). Einschalten übernimmt die Töne dieses Steps; die Klaviatur bearbeitet ihn dann. Die Steps behalten ihre eigenen Noten und bekommen sie beim Ausschalten zurück.") }
    var padRandomizeTooltip: String { e("RND: roll this track's long steps — every step sounds, legato (chords, single notes or mixed, as chosen with ▾).",
                                        "RND: die langen Steps dieser Spur würfeln — jeder Step klingt, legato (Akkorde, Einzeltöne oder gemischt, wie mit ▾ gewählt).") }
    var padChordSourceTooltip: String { e("RND settings: single notes, chords or mixed; chord source: progressions from Lizzio (Chord Progression Codex) and Callipari (Illustrierte Harmonie), a specific progression, or chords from the track's scale.",
                                          "RND-Einstellung: Einzeltöne, Akkorde oder gemischt; Akkordquelle: Folgen aus Lizzio (Chord Progression Codex) und Callipari (Illustrierte Harmonie), eine bestimmte Folge oder Akkorde aus der Skala des Tracks.") }
    var padChordsBooksAny:   String { e("Progressions from the books (random)", "Folgen aus den Büchern (zufällig)") }
    var padChordsFree:       String { e("Chords from the track's scale", "Akkorde aus der Skala des Tracks") }
    var padChordsBooksHeader: String { e("Lizzio · Callipari", "Lizzio · Callipari") }
    var padChordsMore: String { e("More from the books", "Mehr aus den Büchern") }
    var padChordsCharts: String { e("Like chart hits", "Wie in Chart-Hits") }
    var padChordsStyles: String { e("Like the style", "Wie im Stil") }
    var rndNotesHeader:      String { e("RND rolls", "RND würfelt") }
    var rndNotesSingle:      String { e("Single notes", "Einzeltöne") }
    var rndNotesChords:      String { e("Chords", "Akkorde") }
    var rndNotesMixed:       String { e("Mixed (single notes and chords)", "Gemischt (Einzeltöne und Akkorde)") }
    var rndChordSourceHeader: String { e("Chord source", "Akkordquelle") }
    var holdHelp:            String { e("Hold: this step plays no new note but extends the previous step's sound by its length. Several hold steps in a row extend further.",
                                        "Halten: Dieser Step schlägt nichts an, sondern verlängert den Klang des vorherigen Steps um seine Länge. Mehrere Halte-Steps hintereinander verlängern weiter.") }

    // MARK: - Step Button

    var stepTip:             String { e("Click: on/off · Right-click: edit · ⇧+Click: select · Drag ↕: pitch · ⌥+Drag ↕: velocity · Drag ↔: move",
                                        "Klick: an/aus · Rechtsklick: bearbeiten · ⇧+Klick: markieren · Ziehen ↕: Tonhöhe · ⌥+Ziehen ↕: Velocity · Ziehen ↔: verschieben") }
    var droneLabel:          String { e("DRONE", "DRONE") }
    var droneHelp:           String { e("Drone: the note holds for the whole track length and is not re-struck on the next pass. Gate and ratchet do not apply.",
                                        "Drone: Der Ton hält über die ganze Spurlänge und wird im nächsten Durchlauf nicht neu angeschlagen. Gate und Ratchet gelten nicht.") }
    var clearStep:           String { e("Clear Step",    "Step löschen") }

    // MARK: - Step Detail / Multi-Edit

    var active:              String { e("ACTIVE",   "AKTIV") }
    func stepHeader(_ n: Int) -> String { "STEP \(n)" }
    func bulkHeader(_ n: Int) -> String { e("\(n) STEPS — BULK EDIT", "\(n) STEPS — BULK EDIT") }
    var done:                String { e("DONE",      "FERTIG") }
    var allOn:               String { e("ALL ON",    "ALLE AN") }
    var allOff:              String { e("ALL OFF",   "ALLE AUS") }
    var copyBulk:            String { e("COPY",      "KOPIEREN") }
    var clearBulk:           String { e("CLEAR",     "LEEREN") }
    var drumSound:           String { e("DRUM SOUND", "DRUM SOUND") }
    func drumSoundBulk(_ n: Int) -> String {
        e("DRUM SOUND  →  all \(n) selected steps", "DRUM SOUND  →  alle \(n) markierten Steps")
    }
    func noteBulk(_ n: Int) -> String {
        e("NOTE  →  all \(n) selected steps", "NOTE  →  alle \(n) markierten Steps")
    }
    var unison:              String { "UNISON" }
    var noteModeSingle:      String { e("NOTE",  "TON") }
    var noteModeChord:       String { e("CHORD", "AKKORD") }
    var noteModeHelp:        String { e("NOTE: a click replaces the note · CHORD: a click adds or removes a chord note · ⇧-click always adds/removes",
                                        "TON: Klick ersetzt den Ton · AKKORD: Klick fügt einen Akkordton hinzu oder entfernt ihn · ⇧-Klick fügt immer hinzu/entfernt") }
    var undoBulkEdit:        String { e("Edit Steps", "Steps ändern") }
    var drumTrackMenu:       String { e("Drum Track (drum names and drum picker)", "Drum-Spur (Drum-Namen und Drum-Auswahl)") }
    var stepCountHeader:     String { e("STEP COUNT", "STEP-ANZAHL") }

    // MARK: - Mixer / Instrument Rack (v1.13.0, Kanalzüge v1.13.1)

    var mixerWindowTitle: String { e("Mixer", "Mixer") }
    var mixerOwnWindow: String { e("Mixer in Own Window", "Mixer im eigenen Fenster") }
    var mixerDockBack: String { e("Dock Mixer in Main Window", "Mixer ins Hauptfenster") }
    var rackAddChannelHelp:  String { e("Add an instrument channel (up to 16)", "Instrumentenkanal hinzufügen (bis zu 16)") }
    var rackRemoveChannel:   String { e("Delete Channel", "Kanal löschen") }
    func rackDefaultChannelName(_ n: Int) -> String { "Inst \(n)" }
    var rackEmptyHint:       String { e("No instrument channels yet.\nChoose +, a step or linear MIDI track, then New Instrument.",
                                        "Noch keine Instrumentenkanäle.\nWähle +, eine Step-Spur oder lineare MIDI-Spur und dann Neues Instrument.") }
    func rackEngineError(_ m: String) -> String { e("Audio output could not be started: \(m)",
                                                    "Audioausgabe konnte nicht gestartet werden: \(m)") }
    var rackVolume:          String { e("Level", "Pegel") }
    var rackMuteHelp:        String { e("Mute channel", "Kanal stummschalten") }
    var mixerChannel:        String { e("Channel", "Kanal") }
    var mixerSum:            String { e("SUM", "SUMME") }
    func mixerOpenEditorHelp(_ name: String) -> String { e("Open \(name)", "\(name) öffnen") }
    var mixerEmpty:          String { e("Empty", "Leer") }
    // Apple-Sampler (v1.18.16)
    var samplerLoad:         String { e("Apple Sampler: load instrument…", "Apple Sampler: Instrument laden …") }
    var samplerChoose:       String { e("Choose a sampler instrument (EXS, SoundFont, DLS, aupreset)",
                                        "Sampler-Instrument wählen (EXS, SoundFont, DLS, aupreset)") }
    var samplerGrantFolders: String { e("Share sample folder…", "Sample-Ordner freigeben …") }
    var samplerGrantMessage: String { e("Choose the folder that contains the instrument and its samples (for example Music). FIRSTofFIFTH only reads from shared folders.",
                                        "Ordner wählen, der Instrument und Samples enthält (z. B. Musik). FIRSTofFIFTH liest nur aus freigegebenen Ordnern.") }
    var samplerGrant:        String { e("Share", "Freigeben") }
    var samplerErrorTitle:   String { e("Sampler instrument not loaded", "Sampler-Instrument nicht geladen") }
    func samplerMissing(found: Int, missing: Int) -> String {
        missing == 0 && found == 0
            ? e("The samples could not be read. Share the folder that contains them.",
                "Die Samples sind nicht lesbar. Bitte den Ordner freigeben, in dem sie liegen.")
            : e("\(missing) of \(found + missing) samples could not be read. Share the folder that contains them.",
                "\(missing) von \(found + missing) Samples sind nicht lesbar. Bitte den Ordner freigeben, in dem sie liegen.")
    }
    var samplerUnsupported:  String { e("This file type cannot be loaded by the Apple Sampler.", "Diesen Dateityp lädt der Apple Sampler nicht.") }
    func samplerFailed(_ status: Int32) -> String { e("The Apple Sampler reported error \(status).", "Der Apple Sampler meldet Fehler \(status).") }
    var samplerCancel:       String { e("Cancel", "Abbrechen") }
    func mixerUnavailable(_ name: String) -> String { e("Not installed: \(name)", "Nicht installiert: \(name)") }
    var mixerNoAudioUnits:   String { e("No Audio Units found", "Keine Audio Units gefunden") }
    var mixerSlotOnHelp:     String { e("Turn on", "Einschalten") }
    var mixerSlotOffHelp:    String { e("Turn off", "Ausschalten") }
    func mixerSlotPower(_ name: String) -> String { e("\(name) on/off", "\(name) ein/aus") }
    var mixerChooseHelp:     String { e("Choose an instrument or effect for this slot", "Instrument oder Effekt für diesen Platz wählen") }
    var mixerPanHelp:        String { e("Drag vertically to pan (⌥ fine). Double-click to center.", "Senkrecht ziehen für Panorama (⌥ fein). Doppelklick stellt auf Mitte.") }
    var mixerFaderHelp:      String { e("Level. Drag (⌥ fine, Esc cancels), scroll, or double-click for 0 dB.", "Pegel. Ziehen (⌥ fein, Esc bricht ab), scrollen oder Doppelklick für 0 dB.") }
    var mixerMeterHelp:      String { e("Level after the fader, in dBFS. The red overload field clears itself after 2 s; click to clear it at once.", "Pegel nach dem Fader, in dBFS. Das rote Übersteuerungsfeld erlischt nach 2 s; Klick löscht es sofort.") }
    var mixerRename:         String { e("Rename…", "Umbenennen …") }
    var mixerSoloHelp:       String { e("Solo — only soloed channels are audible", "Solo — nur Kanäle auf Solo sind hörbar") }
    var mixerNameHelp:       String { e("Double-click to rename", "Doppelklick zum Umbenennen") }
    var mixerPanicHelp:      String { e("Release all notes on all instruments and MIDI outputs",
                                        "Alle Noten auf allen Instrumenten und MIDI-Ausgängen beenden") }
    var mixerDuplicateChannel: String { e("Duplicate Channel", "Kanal duplizieren") }
    // Multi-Out (v1.19.0)
    var mixerAuxAdd: String { e("Add Aux", "Aux hinzufügen") }
    func mixerAuxAddHelp(_ bus: String) -> String {
        e("New aux channel for the next output of this instrument (\(bus))",
          "Neuer Aux-Kanal für den nächsten Ausgang dieses Instruments (\(bus))")
    }
    var mixerAuxRetry: String { e("Reconnect", "Erneut verbinden") }
    var mixerAuxAllTaken: String { e("All outputs of this instrument have an aux channel", "Alle Ausgänge dieses Instruments haben einen Aux-Kanal") }
    var mixerAuxRackFull: String { e("Mixer is full", "Mixer ist voll") }
    var mixerAuxParentOff: String { e("off", "aus") }
    /// Zweigausgleich wartet auf den Stopp des Transports (Schritt 4).
    var mixerAuxCompPending: String { e("alignment after stop", "Ausgleich nach Stopp") }
    /// Latenzangabe eines Plug-ins oder Rate unbrauchbar: Zweige nicht ausgeglichen.
    var mixerAuxCompInvalid: String { e("not aligned (invalid latency)", "nicht ausgeglichen (Latenz ungültig)") }
    /// Unterschied über 250 ms: Zweige nicht ausgeglichen.
    func mixerAuxCompTooLarge(_ ms: Double) -> String {
        e(String(format: "not aligned (+%.0f ms)", ms), String(format: "nicht ausgeglichen (+%.0f ms)", ms))
    }
    func mixerAuxState(_ state: AuxRouting.State) -> String {
        switch state {
        case .connected:     return ""
        case .missing:       return e("no input", "kein Eingang")
        case .notInstrument: return e("no input", "kein Eingang")
        case .noInstrument:  return e("no instrument", "kein Instrument")
        case .busMissing:    return e("output missing", "Ausgang fehlt")
        case .duplicate:     return e("input taken", "Eingang belegt")
        case .format:        return e("format", "Format")
        case .failed:        return e("error", "Fehler")
        case .outOfService:  return e("audio off", "Audio aus")
        case .waiting:       return e("connecting …", "verbindet …")
        }
    }
    var mixerDeleteTitle:    String { e("Delete channel?", "Kanal löschen?") }
    func instrumentDeleteMessage(_ n: Int) -> String {
        e("\(n) track\(n == 1 ? "" : "s") will fall silent. Undo restores the channel.",
          "\(n) Spur\(n == 1 ? " verstummt" : "en verstummen"). Rückgängig stellt den Kanal wieder her.")
    }
    func instrumentRetained(_ name: String) -> String {
        e("Kept “\(name)” because it is frozen or still in use.",
          "„\(name)“ bleibt erhalten, weil der Kanal eingefroren ist oder noch verwendet wird.")
    }
    func mixerDeleteMessage(_ n: Int) -> String {
        e("\(n) track\(n == 1 ? "" : "s") play this channel and will go back to external MIDI. This cannot be undone.",
          "\(n) Spur\(n == 1 ? " spielt" : "en spielen") diesen Kanal und \(n == 1 ? "geht" : "gehen") zurück auf externes MIDI. Das lässt sich nicht rückgängig machen.")
    }
    var trackOutputMenu:     String { e("Output", "Ausgang") }
    var trackOutputMIDI:     String { e("External MIDI", "Externes MIDI") }
    var ccTargetChooseHelp:  String { e("Target: MIDI CC — click to choose a parameter of the instrument or an effect", "Ziel: MIDI-CC — klicken, um einen Parameter des Instruments oder eines Effekts zu wählen") }
    var ccTargetPlugin:      String { e("Plug-in", "Plug-in") }
    var ccTargetSearch:      String { e("Search parameters", "Parameter suchen") }
    var ccTargetNoMatch:     String { e("No matching parameter", "Kein passender Parameter") }
    var ccTargetNotLoaded:   String { e("not loaded", "nicht geladen") }
    var ccTargetNoPlugins:   String { e("No instrument or effect on this channel", "Kein Instrument und kein Effekt in diesem Kanal") }
    func ccTargetInstrument(_ n: String) -> String { e("Instrument: \(n)", "Instrument: \(n)") }
    func ccTargetEffect(_ i: Int, _ n: String) -> String { e("Effect \(i): \(n)", "Effekt \(i): \(n)") }
    func ccTargetCount(_ shown: Int, _ all: Int) -> String {
        shown == all ? e("\(all) parameters", "\(all) Parameter") : e("\(shown) of \(all) parameters", "\(shown) von \(all) Parametern")
    }
    func ccTargetParameterHelp(_ p: String, _ ch: String) -> String { e("Controls “\(p)” of “\(ch)”", "Steuert „\(p)“ von „\(ch)“") }
    func ccTargetUnresolvedHelp(_ p: String) -> String { e("“\(p)” is not available (instrument loading, replaced, or parameter missing) — the lane sends nothing. Click to choose a target.", "„\(p)“ ist nicht verfügbar (Instrument lädt, wurde getauscht oder der Parameter fehlt) — die Spur sendet nichts. Klicken, um ein Ziel zu wählen.") }
    func ccTargetMIDI(_ n: Int) -> String { e("MIDI CC \(n)", "MIDI-CC \(n)") }
    var ccLearnButton:       String { e("Learn", "Learn") }
    var mixerSleeping:       String { e("idle", "ruht") }
    // Budget je Puls (R28-05, v1.20.115)
    func midiBudgetDropped(_ t: String, _ n: Int) -> String {
        e("\(t): \(n) notes not played — at most \(MIDITime.maxNotesPerPulse) notes per moment (duplicates merged) and \(MIDITime.maxRawEventsPerLane) per track",
          "\(t): \(n) Noten werden nicht gespielt — höchstens \(MIDITime.maxNotesPerPulse) Noten auf einen Zeitpunkt (doppelte zusammengelegt) und \(MIDITime.maxRawEventsPerLane) je Spur")
    }
    func midiScanCapped(_ t: String) -> String {
        e("\(t): too many notes in its regions — FoF reads at most \(MIDITime.maxScanNotesPerLane), later regions may stay silent",
          "\(t): zu viele Noten in den Regionen — FoF liest höchstens \(MIDITime.maxScanNotesPerLane), spätere Regionen können stumm bleiben")
    }
    func tickBudgetDropped(_ n: Int) -> String {
        e("Too many MIDI notes at one moment: at most \(n) across all tracks, the rest was not played",
          "Zu viele MIDI-Noten auf einen Zeitpunkt: höchstens \(n) über alle Spuren, der Rest wurde nicht gespielt")
    }
    // Freeze wie in Logic (v1.20.113)
    var freezeMenu:          String { e("Freeze", "Einfrieren") }
    var freezeSourceMenu:    String { e("Freeze (Instrument Only)", "Einfrieren (nur Instrument)") }
    var thawMenu:            String { e("Unfreeze", "Auftauen") }
    var freezeCancelMenu:    String { e("Cancel Freezing", "Einfrieren abbrechen") }
    var mixerFrozen:         String { e("frozen", "eingefroren") }
    func mixerFreezing(_ p: Double) -> String { e("freezing \(Int(p * 100)) %", "friert ein \(Int(p * 100)) %") }
    var freezeUnavailable:   String { e("This channel cannot be frozen (instrument not ready, Aux outputs, or its own sample rate).",
                                        "Dieser Kanal lässt sich nicht einfrieren (Instrument nicht bereit, Aux-Ausgänge oder eigene Abtastrate).") }
    func freezeNoMemory(_ c: String, _ bytes: Int) -> String {
        let mb = bytes / 1_000_000
        return e("\(c): freezing would need about \(mb) MB — too much together with the other frozen channels.",
                 "\(c): Einfrieren bräuchte etwa \(mb) MB — zu viel zusammen mit den anderen eingefrorenen Kanälen.")
    }
    func freezeTooLong(_ p: String) -> String {
        e("Pattern \(p) is too long to freeze: its tracks only meet again after more than 64 bars.",
          "Pattern \(p) ist zu lang zum Einfrieren: seine Spuren treffen sich erst nach mehr als 64 Takten wieder.")
    }
    func freezeFailed(_ c: String, _ m: String) -> String { e("Freezing \(c) failed: \(m)", "Einfrieren von \(c) fehlgeschlagen: \(m)") }
    func freezeChanged(_ c: String) -> String { e("\(c) changed while freezing — not frozen", "\(c) wurde beim Einfrieren geändert — nicht eingefroren") }
    func freezeDone(_ c: String, _ bytes: Int) -> String {
        e("\(c) frozen (\(bytes / 1_048_576) MB) — the plug-in no longer computes", "\(c) eingefroren (\(bytes / 1_048_576) MB) — das Plug-in rechnet nicht mehr")
    }
    func freezeThawed(_ c: String) -> String { e("\(c) unfrozen — plays live again", "\(c) aufgetaut — spielt wieder live") }
    func freezeThawedForSection(_ c: String, _ n: Int, tempo: Bool = false) -> String {
        tempo ? e("\(c) unfrozen — section \(n) has a different tempo than the frozen take, so it plays live",
                  "\(c) aufgetaut — Abschnitt \(n) hat ein anderes Tempo als der eingefrorene Take, deshalb live") :
        e("\(c) unfrozen — section \(n) plays other tracks on this channel than its pattern, so it plays live",
          "\(c) aufgetaut — Abschnitt \(n) spielt auf diesem Kanal andere Spuren als sein Pattern, deshalb live")
    }
    func freezeAtStop(_ c: String) -> String {
        e("\(c) frozen take ready — it takes over at the next stop, until then the channel plays live",
          "\(c) eingefroren bereit — übernimmt beim nächsten Stopp, bis dahin spielt der Kanal live")
    }
    func freezeNoSlotLive(_ c: String) -> String {
        e("\(c) stays live — no free track slot in the running song",
          "\(c) bleibt live — im laufenden Song ist kein Spurplatz frei")
    }
    func freezeNoSlot(_ c: String) -> String {
        e("\(c) unfrozen — no free track slot in the running song, so it plays live",
          "\(c) aufgetaut — im laufenden Song ist kein Spurplatz frei, deshalb live")
    }
    func freezeThawedMixedPhase(_ c: String) -> String {
        e("\(c) unfrozen — its tracks run in different positions than the frozen take, so it plays live",
          "\(c) aufgetaut — seine Spuren laufen in anderer Lage als die eingefrorene Aufnahme, deshalb live")
    }
    func freezeBlockedBySection(_ c: String, _ n: Int, tempo: Bool = false) -> String {
        tempo ? e("\(c) stays live — section \(n) has a different tempo than the project",
                  "\(c) bleibt live — Abschnitt \(n) hat ein anderes Tempo als das Projekt") :
        e("\(c) stays live — section \(n) plays other tracks on this channel than its pattern",
          "\(c) bleibt live — Abschnitt \(n) spielt auf diesem Kanal andere Spuren als sein Pattern")
    }
    // Export für Logic (v1.20.112)
    var logicExportMenu:     String { e("Export for Logic…", "Für Logic exportieren…") }
    var logicExportChoose:   String { e("Export Here", "Hier exportieren") }
    var logicExportMessage:  String { e("Choose a folder. FoF creates a new folder with a MIDI file, plug-in presets, loops and an overview.",
                                        "Ordner wählen. FoF legt darin einen neuen Ordner mit MIDI-Datei, Plug-in-Presets, Loops und Übersicht an.") }
    func logicExportDone(_ t: Int, _ p: Int) -> String { e("Exported for Logic: \(t) tracks, \(p) presets", "Für Logic exportiert: \(t) Spuren, \(p) Presets") }
    func logicExportFailed(_ m: String) -> String { e("Export failed: \(m)", "Export fehlgeschlagen: \(m)") }
    // DAWproject (v1.20.217)
    var dawExportMenu: String { e("Export as DAWproject (Cubase, Bitwig, Studio One)…", "Als DAWproject exportieren (Cubase, Bitwig, Studio One)…") }
    var dawExportMessage: String { e("FoF writes notes, instruments, effects, mix, tempo and sections. Cubase does not load AU plug-ins; there the devices appear as missing.",
                                     "FoF schreibt Noten, Instrumente, Effekte, Mischung, Tempo und Abschnitte. Cubase lädt keine AU-Plug-ins; dort erscheinen die Geräte als fehlend.") }
    // Lineare MIDI-Spuren (v1.20.220)
    func linearMIDITrackName(_ n: Int) -> String { e("MIDI \(n)", "MIDI \(n)") }
    var addLinearMIDITrack: String { e("Add Linear MIDI Track", "Lineare MIDI-Spur hinzufügen") }
    var arrangementAddTrackTip: String { e("Add a linear audio or MIDI track", "Lineare Audio- oder MIDI-Spur hinzufügen") }
    var linearMIDIFrozenTarget: String { e("This channel is frozen — the linear track stays silent there until you unfreeze it.",
                                           "Dieser Kanal ist eingefroren — die lineare Spur bleibt dort stumm, bis du ihn auftaust.") }
    var linearMIDINewRegion: String { e("New Region", "Neue Region") }
    var linearMIDIRemoveTrack: String { deleteTrack }
    var linearMIDIOutput: String { trackOutputMenu }
    var linearMIDIExternal: String { e("External MIDI", "Externes MIDI") }
    func linearMIDIChannel(_ c: Int) -> String { e("Channel \(c)", "Kanal \(c)") }
    var linearMIDIEmptyTip: String { e("Double-click: new region · right-click: menu", "Doppelklick: neue Region · Rechtsklick: Menü") }
    var linearMIDIRegionTip: String { e("Drag: move (⌥ without grid) · right edge: length · double-click: Piano Roll · ⌫ removes",
                                        "Ziehen: verschieben (⌥ ohne Raster) · rechte Kante: Länge · Doppelklick: Piano Roll · ⌫ entfernt") }
    var linearMIDIFeedsFreeze: String { e("A linear MIDI track plays this channel — freezing is not possible yet.",
                                          "Eine lineare MIDI-Spur spielt diesen Kanal — Einfrieren geht dafür noch nicht.") }
    var linearMIDIRecordTip: String { e("Record from the keyboard while the song plays", "Vom Keyboard aufnehmen, während der Song läuft") }
    var undoLinearMIDI: String { e("Linear MIDI Track", "Lineare MIDI-Spur") }
    var dawImportMenu: String { e("Import DAWproject (Cubase, Bitwig, Studio One)…", "DAWproject importieren (Cubase, Bitwig, Studio One) …") }
    var dawImportMessage: String { e("Choose a DAWproject file. Its MIDI tracks become linear MIDI tracks of a new project.",
                                     "DAWproject-Datei wählen. Ihre MIDI-Spuren werden lineare MIDI-Spuren eines neuen Projekts.") }
    var dawImportRunning: String { e("Importing DAWproject…", "DAWproject wird importiert …") }
    func dawImportDone(_ name: String, _ tracks: Int, _ notes: Int) -> String {
        e("Imported \"\(name)\": \(tracks) tracks, \(notes) notes", "„\(name)“ importiert: \(tracks) Spuren, \(notes) Noten")
    }
    func dawImportProblem(_ p: DAWProjectImport.Problem) -> String {
        switch p {
        case .notAProject: return e("This file is not a readable DAWproject.", "Diese Datei ist kein lesbares DAWproject.")
        case .noTempo: return e("The project has no tempo.", "Das Projekt hat kein Tempo.")
        case .tempoChanges: return e("The project changes tempo. FIRSTofFIFTH can only import a fixed tempo so far (between 20 and 300 BPM); notes after a change would land in the wrong place.",
                                     "Das Projekt wechselt das Tempo. FIRSTofFIFTH kann bisher nur ein festes Tempo (20 bis 300 BPM) übernehmen; Töne nach einem Wechsel lägen an der falschen Stelle.")
        case .meterOffBar(let b): return e("A time signature change at beat \(String(format: "%.2f", b)) is not on a bar line.",
                                          "Ein Taktartwechsel bei Schlag \(String(format: "%.2f", b)) liegt nicht auf einem Taktstrich.")
        case .tooManyMeters: return e("More than 16 different time signatures.", "Mehr als 16 verschiedene Taktarten.")
        case .tooLong: return e("The project is too long for FIRSTofFIFTH (64 sections of up to 64 bars).",
                                "Das Projekt ist zu lang für FIRSTofFIFTH (64 Abschnitte zu höchstens 64 Takten).")
        case .tooManyNotes(let t): return e("Track \"\(t)\" has too many notes or clips.", "Spur „\(t)“ hat zu viele Noten oder Clips.")
        case .nothing: return e("The project contains no MIDI notes.", "Das Projekt enthält keine MIDI-Noten.")
        case .unsupportedMeter(let m, let b): return e("Time signature \(m) at beat \(String(format: "%.2f", b)) is not supported (numerator 1–16, denominator 2, 4, 8 or 16).",
                                                       "Die Taktart \(m) bei Schlag \(String(format: "%.2f", b)) wird nicht unterstützt (Zähler 1–16, Nenner 2, 4, 8 oder 16).")
        case .clipWithoutLength(let c): return e("Clip \"\(c)\" has no length.", "Clip „\(c)“ hat keine Länge.")
        case .unresolvedReference(let c): return e("Clip \"\(c)\" refers to content that is missing in the file.",
                                                   "Clip „\(c)“ verweist auf Inhalt, der in der Datei fehlt.")
        case .tooManyMeterPoints(let n): return e("More than \(n) time signature changes.", "Mehr als \(n) Taktartwechsel.")
        case .meterConflict(let b): return e("Two time signatures meet at beat \(String(format: "%.2f", b)).",
                                             "Zwei Taktarten treffen bei Schlag \(String(format: "%.2f", b)) aufeinander.")
        case .timelineTooLong: return e("The project is too long for the FIRSTofFIFTH timeline.",
                                        "Das Projekt ist zu lang für die Zeitachse von FIRSTofFIFTH.")
        }
    }
    func dawImportSkipped(_ k: Set<DAWProjectImport.Skipped>) -> String {
        var parts: [String] = []
        if k.contains(.devices) { parts.append(e("instruments and effects", "Instrumente und Effekte")) }
        if k.contains(.audioTracks) { parts.append(e("audio tracks", "Audiospuren")) }
        if k.contains(.automation) { parts.append(e("automation", "Automation")) }
        if k.contains(.controllers) { parts.append(e("controller curves", "Controller-Kurven")) }
        if k.contains(.extraTracks) { parts.append(e("tracks beyond 64", "Spuren über 64")) }
        if k.contains(.roundedNotes) { parts.append(e("notes at the very end of a clip (too short to place)",
                                                      "Noten ganz am Ende eines Clips (zu kurz zum Setzen)")) }
        if k.contains(.invalidChannels) { parts.append(e("MIDI channels outside 1–16 (played on channel 1)",
                                                         "MIDI-Kanäle außerhalb 1–16 (auf Kanal 1 gespielt)")) }
        if k.contains(.innerTracks) { parts.append(e("notes of other tracks inside clips", "Noten anderer Spuren innerhalb von Clips")) }
        if k.contains(.otherChannels) { parts.append(e("separate MIDI channels within a track (each track plays its most used channel)",
                                                       "getrennte MIDI-Kanäle innerhalb einer Spur (jede Spur spielt ihren häufigsten Kanal)")) }
        return e("Not imported: ", "Nicht übernommen: ") + parts.joined(separator: ", ") + "."
    }
    var dawExportRunning: String { e("Exporting DAWproject…", "DAWproject wird exportiert …") }
    func dawExportDone(_ t: Int) -> String { e("Exported as DAWproject: \(t) tracks", "Als DAWproject exportiert: \(t) Spuren") }
    var logicExportOverviewFile: String { e("Overview.txt", "Übersicht.txt") }
    func logicExportOverviewTitle(_ n: String) -> String { e("\(n) — export for Logic (FIRSTofFIFTH)", "\(n) — Export für Logic (FIRSTofFIFTH)") }
    func logicExportTempo(_ bpm: Double, _ swing: Double) -> String {
        e(String(format: "Tempo %.2f BPM · swing %.0f %% (already in the notes)", bpm, swing),
          String(format: "Tempo %.2f BPM · Swing %.0f %% (schon in den Noten)", bpm, swing))
    }
    /// Tempowechsel im Export (Etappe 8a): „Takt 5: 124 BPM“ je Wechsel.
    func logicExportTempoChanges(_ changes: [(bar: Int, bpm: Double)]) -> String {
        let list = changes.map { String(format: "%d: %.2f BPM", $0.bar, $0.bpm) }
        return e("Tempo changes (in the MIDI file) at bar " + list.joined(separator: " · "),
                 "Tempowechsel (in der MIDI-Datei) ab Takt " + list.joined(separator: " · "))
    }
    var logicExportInstrument: String { e("Instrument", "Instrument") }
    func logicExportEffect(_ i: Int) -> String { e("Effect \(i)", "Effekt \(i)") }
    var logicExportBypassed: String { e("bypassed", "überbrückt") }
    var logicExportBus: String { e("Bus: in Logic an Aux channel with a bus as input; route the sends below to that bus",
                                   "Bus: in Logic ein Aux-Kanal mit einem Bus als Eingang; die Sends unten auf diesen Bus legen") }
    func logicExportSend(_ bus: String, _ db: Double, pre: Bool = false) -> String {
        let tap = pre ? " (Pre Fader)" : ""
        return e("Send → \(bus): \(String(format: "%.1f", db)) dB\(tap)", "Send → \(bus): \(String(format: "%.1f", db)) dB\(tap)")
    }
    var logicExportMuted:    String { e("muted", "stumm") }
    func logicExportMix(_ db: Double, _ pan: Double) -> String {
        e(String(format: "Fader %.1f dB · pan %+.0f", db, pan * 64), String(format: "Fader %.1f dB · Panorama %+.0f", db, pan * 64))
    }
    func logicExportTrack(_ t: String) -> String { e("Track: \(t)", "Spur: \(t)") }
    func logicExportCCLane(_ t: String, _ cc: Int, _ target: String?) -> String {
        guard let target else { return e("CC lane: \(t) → CC \(cc)", "CC-Spur: \(t) → CC \(cc)") }
        return e("CC lane: \(t) → CC \(cc), in FoF controls \(target) — in Logic assign CC \(cc) to this control (MIDI Learn)",
                 "CC-Spur: \(t) → CC \(cc), steuert in FoF \(target) — in Logic CC \(cc) diesem Regler zuweisen (MIDI-Learn)")
    }
    func logicExportLoop(_ ch: String, _ bars: Int, _ bpm: Double, meter: LoopMeter? = nil) -> String {
        if let m = meter { return "\(ch) · \(m.label) · \(bpm) BPM" }
        return e(String(format: "Loop %@: Loops/%@.caf (%d bars, recorded at %.1f BPM)", ch, LogicExport.safe(ch), bars, bpm),
          String(format: "Loop %@: Loops/%@.caf (%d Takte, aufgenommen mit %.1f BPM)", ch, LogicExport.safe(ch), bars, bpm))
    }
    var logicExportHowTo:    String { e("""
        In Logic: drag the .mid file into the Tracks area (one track per FoF track). Load the same plug-in on each \
        track and choose Load… in the plug-in header to open its .aupreset from Presets. Set faders and pan from this \
        overview. Swing, track offset, ratchets and chance are already in the notes (chance rolled once).
        """, """
        In Logic: die .mid-Datei in den Spurbereich ziehen (je FoF-Spur eine Spur). Auf jeder Spur dasselbe Plug-in \
        laden und im Plug-in-Kopf „Laden…“ die passende .aupreset-Datei aus „Presets“ wählen. Fader und Panorama nach \
        dieser Übersicht setzen. Swing, Spurversatz, Ratchets und Wahrscheinlichkeit stecken schon in den Noten \
        (Wahrscheinlichkeit einmal ausgewürfelt).
        """) }
    var mixerInProcess:      String { e("Run in FoF's process (faster; a crash of the plug-in quits FoF)", "Im eigenen Prozess laden (schneller; stürzt das Plug-in ab, schließt FoF)") }
    var mixerInProcessEffect: String { e("Run in FoF's process (from next load; a crash quits FoF)", "Im eigenen Prozess laden (ab dem nächsten Laden; Absturz schließt FoF)") }
    var settingsInstrumentSleep: String { e("Let unused instruments rest", "Unbenutzte Instrumente ruhen lassen") }
    var settingsInstrumentSleepHelp: String { e("An instrument that no track plays in the current pattern, the queued pattern or the song stops computing after 3 s of silence and wakes up as soon as it is needed — saves CPU like in Logic.",
                                                "Ein Instrument, das keine Spur im laufenden oder vorgemerkten Pattern oder im Song spielt, rechnet nach 3 s Stille nicht mehr und wacht auf, sobald es gebraucht wird — spart Rechenleistung wie in Logic.") }
    var ccLearnWaiting:      String { e("Learn …", "Learn …") }
    var ccLearnHelp:         String { e("Learn: move a control in the instrument or an effect of this channel — it becomes the target of this lane. Esc cancels.",
                                        "Learn: einen Regler im Instrument oder einem Effekt dieses Kanals bewegen — er wird das Ziel dieser Spur. Esc bricht ab.") }
    var ccLearnWaitingHelp:  String { e("Waiting for a control in the plug-in — click or Esc to cancel", "Wartet auf einen Regler im Plug-in — Klick oder Esc bricht ab") }
    var ccLearnStart:        String { e("Learn: move the control you want in the plug-in (Esc cancels)", "Learn: den gewünschten Regler im Plug-in bewegen (Esc bricht ab)") }
    var ccLearnCancelled:    String { e("Learn cancelled", "Learn abgebrochen") }
    // Controller-Zuweisung (v1.20.453)
    var controllerWindowTitle: String { e("Controller Assignments", "Controller-Zuweisungen") }
    var controllerMenuItem: String { e("Controller Assignments…", "Controller-Zuweisungen …") }
    var controllerLearn: String { e("Learn", "Lernen") }
    var controllerAssignMenu: String { e("Assign Controller (Learn)", "Regler zuweisen (Lernen)") }
    var controllerLearnStop: String { e("Stop Learning", "Lernen beenden") }
    var controllerLearnHelp: String { e("Open the plug-in window, click Learn, move the control in the plug-in, then press the pedal or turn the knob.",
                                        "Plug-in-Fenster öffnen, „Lernen“ klicken, den Regler im Plug-in bewegen, dann das Pedal treten oder den Knopf drehen.") }
    var controllerLearnOpenPlugin: String { e("Open the plug-in window first, then learn", "Zuerst das Plug-in-Fenster öffnen, dann lernen") }
    var controllerLearnMoveParameter: String { e("Learn: move the control in the plug-in (Esc cancels)", "Lernen: den Regler im Plug-in bewegen (Esc bricht ab)") }
    func controllerLearnPress(_ p: String) -> String { e("Now press the pedal or move the controller for “\(p)” (Esc cancels)", "Jetzt das Pedal treten oder den Regler für „\(p)“ bewegen (Esc bricht ab)") }
    func controllerAssigned(_ cc: Int, _ p: String) -> String { e("CC \(cc) controls “\(p)”", "CC \(cc) steuert „\(p)“") }
    var controllerFull: String { e("This channel has the maximum number of assignments", "Dieser Kanal hat schon die Höchstzahl an Zuweisungen") }
    var controllerEmpty: String { e("No assignments yet.", "Noch keine Zuweisungen.") }
    var controllerNoTarget: String { e("no target", "ohne Ziel") }
    var controllerColController: String { e("Controller", "Regler") }
    var controllerColTarget: String { e("Target", "Ziel") }
    var controllerColMode: String { e("Behaviour", "Verhalten") }
    var controllerColValues: String { e("Values", "Werte") }
    var controllerColPass: String { e("Also to instrument", "Auch ans Instrument") }
    var controllerPassHelp: String { e("Also send the controller to the played instrument. Off: it only controls (a sustain pedal then holds no notes).",
                                       "Den Regler zusätzlich an das gespielte Instrument geben. Aus: er steuert nur (ein Haltepedal hält dann keine Noten).") }
    var controllerAllChannels: String { e("all ch.", "alle Kan.") }
    var controllerAllSources: String { e("all inputs", "alle Eingänge") }
    var controllerChannel: String { e("MIDI Channel", "MIDI-Kanal") }
    var controllerSource: String { e("Input", "Eingang") }
    var controllerDelete: String { e("Delete", "Löschen") }
    var controllerLiveBadge: String { e("Controlled live by a controller", "Wird live von einem Regler gesteuert") }
    func controllerModeName(_ m: ControllerMode) -> String {
        switch m {
        case .button: return e("Button", "Taster")
        case .toggle: return e("Toggle", "Umschalter")
        case .hold: return e("Hold", "Halten")
        case .continuous: return e("Continuous", "Stetig")
        }
    }
    var undoControllerAssign: String { e("Assign Controller", "Regler zuweisen") }
    // Looper-Pedal (v1.20.458)
    var pedalMigration: String { e("Multiple loop pedals found. The first pedal in mixer order now controls the selected loop track.",
                                     "Mehrere Loop-Pedale gefunden. Das erste Pedal im Mixer steuert jetzt die gewählte Loop-Spur.") }
    var looperFreeKey: String { e("Recording freely – press record again to close the loop", "Freie Aufnahme – Aufnahmetaste nochmal drücken schließt die Schleife") }
    var looperFreeRecordingBadge: String { e("REC FREE", "AUFNAHME FREI") }
    var pedalTarget: String { e("Select this loop track for the project pedal", "Diese Loop-Spur für das Projektpedal wählen") }
    var pedalFree: String { e("FREE", "FREI") }
    var pedalClose: String { e("CLOSE", "ENDE") }
    var pedalPlay: String { e("PLAY", "PLAY") }
    var pedalUnavailable: String { e("Pedal unavailable", "Pedal nicht verfügbar") }
    func pedalTempo(_ bpm: Int, _ bars: Int) -> String { e("\(bpm) · \(bars)B", "\(bpm) · \(bars)T") }
    var pedalOverflow: String { e("Pedal events lost. Release the pedal and try again.", "Pedalereignisse verloren. Pedal loslassen und erneut treten.") }
    var loopRecoveryFull: String { e("No room to restore the missing loop track.", "Kein Platz für die fehlende Loop-Spur.") }
    var loopLengthMenu: String { e("Length…", "Länge …") }
    var loopPassMenu: String { e("Undo / Redo Last Pass", "Letzten Durchlauf zurücknehmen / wiederholen") }
    var pedalWaiting: String { e("Press the pedal now.", "Jetzt das Pedal treten.") }
    func pedalDetected(_ cc: Int, _ channel: Int) -> String {
        e("Detected CC \(cc) on channel \(channel)", "CC \(cc) auf Kanal \(channel) erkannt")
    }
    var looperPedalName: String { e("Looper pedal", "Looper-Pedal") }
    var looperPedalLearnMenu: String { e("Learn Looper Pedal", "Looper-Pedal lernen") }
    var looperPedalRemoveMenu: String { e("Remove Project Pedal", "Projektpedal entfernen") }
    func looperPedalAssigned(_ cc: Int) -> String { e("Looper pedal: CC \(cc) – tap: record/play/overdub, double tap: stop, hold: clear",
                                                    "Looper-Pedal: CC \(cc) – Tippen: Aufnahme/Spielen/Overdub, doppelt: Stopp, halten: löschen") }
    var looperNoTrack: String { e("The loop channel has no track in the playing pattern", "Der Loop-Kanal hat keine Spur im laufenden Pattern") }
    var looperFreeRecording: String { e("Recording freely – tap again to close the loop", "Freie Aufnahme – nochmal tippen schließt die Schleife") }
    var looperFreeTooShort: String { e("Phrase too short for a tempo up to 300 BPM", "Phrase zu kurz für ein Tempo bis 300 BPM") }
    var looperFreeCancelled: String { e("Free recording discarded", "Freie Aufnahme verworfen") }
    var looperFreeFailed: String { e("The loop could not be taken over (input interrupted or too long)",
                                     "Schleife konnte nicht übernommen werden (Eingang unterbrochen oder zu lang)") }
    func looperFreeDone(_ bars: Int, _ bpm: Double) -> String {
        e("Loop: \(bars) bars, tempo \(String(format: "%.1f", bpm)) BPM", "Schleife: \(bars) Takte, Tempo \(String(format: "%.1f", bpm)) BPM")
    }
    var looperCleared: String { e("Clear Loop", "Schleife gelöscht") }
    var undoLooperPedal: String { e("Looper Pedal", "Looper-Pedal") }
    var undoControllerEdit: String { e("Change Controller Assignment", "Zuweisung ändern") }
    var undoControllerRemove: String { e("Delete Controller Assignment", "Zuweisung löschen") }
    var ccLearnNoPlugins:    String { e("Learn: no loaded instrument or effect on this channel", "Learn: kein geladenes Instrument und kein Effekt in diesem Kanal") }
    func ccLearned(_ p: String) -> String { e("Learned: “\(p)”", "Gelernt: „\(p)“") }
    var ccTargetNoParameters: String { e("No parameters (instrument not loaded)", "Keine Parameter (Instrument nicht geladen)") }
    var trackOutputNewChannel: String { e("New Instrument Channel…", "Neuer Instrumentenkanal …") }
    /// Eintrag im Untermenü „Externes MIDI“ (v1.18.33), zweistellig wie „Channel 05“.
    func trackOutputChannel(_ ch: Int) -> String {
        let n = String(format: "%02d", ch) + (ch == 10 ? " ◆" : "")
        return e("Channel \(n)", "Kanal \(n)")
    }
    func trackOutputChooseHelp(_ ch: Int) -> String { e("Output: external MIDI, channel \(ch) — click to choose MIDI channel or instrument channel", "Ausgang: externes MIDI, Kanal \(ch) — klicken, um MIDI-Kanal oder Instrumentenkanal zu wählen") }
    func trackOutputHelp(_ name: String) -> String { e("Plays instrument channel “\(name)”", "Spielt Instrumentenkanal „\(name)“") }

    // Drum groups
    var toms:                String { e("TOMS",          "TOMS") }
    var cymbal:              String { e("CYMBAL",        "CYMBAL") }

    // MARK: - Stretch Handle / Step Length Popover

    var ratioTapHelp:        String { e("↑↓ drag · click for input",
                                        "↑↓ ziehen · klicken für Eingabe") }
    var ratioStretchHelp:    String { e("↑↓ drag to stretch · click for input",
                                        "↑↓ ziehen zum Strecken · klicken für Eingabe") }
    var stepCountHelp:       String { e("Step count: ↑↓ drag · click for input",
                                        "Step-Anzahl: ↑↓ ziehen · klicken für Eingabe") }
    var ratioHeader:         String { e("STEP LENGTH", "STEP-LÄNGE") }
    var ratioReset:          String { e("RESET 1/16",           "ZURÜCK 1/16") }

    // MARK: - Main View / Add Track

    var addTrack:            String { e("ADD TRACK",         "SPUR HINZUFÜGEN") }

    // MARK: - Settings (v1.12.20)

    var settingsTitle:       String { e("SETTINGS", "EINSTELLUNGEN") }
    var close:               String { e("CLOSE", "SCHLIESSEN") }
    var settingsTracks:      String { e("TRACKS", "SPUREN") }
    var settingsTracksHint:  String { e("Use + / × buttons directly in the track list to add or remove tracks.",
                                        "Spuren direkt in der Spurliste über + / × hinzufügen oder entfernen.") }
    var settingsMIDIOutput:  String { e("MIDI OUTPUT", "MIDI-AUSGANG") }
    var settingsDevice:      String { e("Device", "Gerät") }
    var settingsNone:        String { e("None", "Keins") }
    var settingsVirtualClockInput: String { e("FIRSTofFIFTH (virtual input)", "FIRSTofFIFTH (virtueller Eingang)") }
    var settingsClock:       String { e("CLOCK", "CLOCK") }
    var settingsAudio:       String { e("AUDIO", "AUDIO") }
    var settingsFolder:      String { e("FOF FOLDER", "FOF-ORDNER") }
    // Busse und Sends (v1.20.158)
    func busName(_ n: Int) -> String { "Bus \(n)" }
    var busAddHelp:          String { e("Add a bus channel (send/return, e.g. one reverb for many channels)",
                                        "Bus-Kanal hinzufügen (Send/Return, z. B. ein Hall für viele Kanäle)") }
    var sendNone:            String { e("No Send", "Kein Send") }
    var sendNewBus:          String { e("New Bus", "Neuer Bus") }
    var sendChooseHelp:      String { e("Send: choose the bus", "Send: Bus wählen") }
    var sendLevelHelp:       String { e("Send level — drag, double-click 0 dB", "Sendpegel — ziehen, Doppelklick 0 dB") }
    var sendNoBuses:         String { e("No bus yet", "Noch kein Bus") }
    var sendPostFader:       String { e("Post Fader (follows the fader)", "Post-Fader (folgt dem Fader)") }
    var sendPreFader:        String { e("Pre Fader (independent of the fader)", "Pre-Fader (unabhängig vom Fader)") }
    func busInputTitle(_ n: Int) -> String { n == 1 ? e("1 send", "1 Send") : e("\(n) sends", "\(n) Sends") }
    /// Busausgleich (v1.20.238): Multi-Out-Instrument oder eingefrorener Kanal sendet auf den Bus.
    var busCompUnsupported: String { e("not aligned (multi-out, frozen or not connected)", "nicht ausgeglichen (Multi-Out, eingefroren oder nicht angeschlossen)") }
    var busInputHelp:        String { e("Bus input: sum of all sends to this bus", "Bus-Eingang: Summe aller Sends auf diesen Bus") }
    var settingsFolderChoose: String { e("Change…", "Ändern…") }
    var settingsFolderChoosePrompt: String { e("Use Folder", "Ordner verwenden") }
    var settingsFolderShow:  String { e("Show in Finder", "Im Finder zeigen") }
    var settingsFolderReset: String { e("Default", "Standard") }
    var settingsFolderHint:  String { e("Save, open, loop import/export and the Logic export start here, in the subfolders Projects, Loops and Logic Export. Existing files are not moved.",
                                        "Speichern, Öffnen, Loop-Import/-Export und der Logic-Export beginnen hier, in den Unterordnern Projekte, Loops und Logic-Export. Vorhandene Dateien werden nicht verschoben.") }
    var settingsSampleRate:  String { e("Sample rate", "Abtastrate") }
    var settingsSampleRateHint: String { e("Applies to the audio device (as in Logic). Audio files at another rate stay silent.",
                                           "Gilt für das Audiogerät (wie in Logic). Audiodateien mit anderer Rate bleiben still.") }
    func sampleRateLabel(_ r: Double) -> String {
        let k = r / 1000
        return k == k.rounded() ? "\(Int(k)) kHz" : String(format: "%.1f kHz", k)
    }
    var settingsIOBuffer:    String { e("I/O buffer", "Puffergröße") }
    var settingsIOBufferAuto: String { e("Device", "Gerät") }
    var settingsIOBufferStopped: String { e("Change only while stopped.", "Änderbar nur bei gestopptem Transport.") }
    func settingsIOBufferHint(_ ms: String) -> String {
        e("Smaller = less delay when monitoring and playing, more CPU load. \(ms)",
          "Kleiner = weniger Verzögerung beim Mithören und Spielen, mehr Rechenlast. \(ms)")
    }
    func settingsIOBufferMs(_ frames: Int, _ ms: Double) -> String {
        e("Device confirms \(frames) samples ≈ \(String(format: "%.1f", ms)) ms per direction.",
          "Gerät bestätigt \(frames) Samples ≈ \(String(format: "%.1f", ms)) ms je Richtung.")
    }
    var settingsClockSource: String { e("Source", "Quelle") }
    var settingsMenuItem:    String { e("Settings…", "Einstellungen …") }
    var diagnosticsRecord:   String { e("Record Audio Diagnostics", "Audio-Diagnose aufzeichnen") }
    var diagnosticsMark:     String { e("Set Diagnostics Marker", "Diagnose-Markierung setzen") }
    var diagnosticsReveal:   String { e("Show Diagnostics Folder", "Diagnose-Ordner zeigen") }
    var settingsMIDIInput:   String { e("MIDI INPUT  (clock sync)", "MIDI-EINGANG  (Clock-Sync)") }
    var settingsSource:      String { e("Source", "Quelle") }
    var settingsRefreshPorts: String { e("Refresh MIDI Ports", "MIDI-Ports aktualisieren") }
    var settingsCCRemote:    String { e("CC REMOTE CONTROL", "CC-FERNSTEUERUNG") }
    var settingsPatternCC:   String { e("Pattern switch CC#", "Pattern-Wechsel CC#") }
    var settingsPatternCCHint: String { e("Steps of 8: 0–7=A  8–15=B  16–23=C … 120–127=P",
                                          "Achterschritte: 0–7=A  8–15=B  16–23=C … 120–127=P") }
    func settingsMuteCC(_ n: Int) -> String { e("Mute Track \(n) CC#", "Spur \(n) stumm CC#") }
    var settingsOff:         String { e("Off", "Aus") }

    // MARK: - Notes

    var notesTitle:          String { e("NOTES", "NOTIZEN") }
    var notesEmpty:          String { e("No entries yet", "Noch keine Einträge") }
    func notesCreated(_ d: String) -> String { e("Created  \(d)", "Erstellt  \(d)") }
    func notesEdited(_ d: String)  -> String { e("Edited    \(d)", "Geändert  \(d)") }
    var notesDelete:         String { e("DELETE", "LÖSCHEN") }
    var notesUnsaved:        String { e("Unsaved changes", "Ungespeicherte Änderungen") }
    var notesSave:           String { e("SAVE", "SPEICHERN") }
    var notesSelectHint:     String { e("Select an entry to view or edit", "Eintrag zum Ansehen oder Bearbeiten wählen") }
    var quickCaptureTitle:   String { e("QUICK CAPTURE", "SCHNELLNOTIZ") }
    var quickCapturePlaceholder: String { e("Thoughts, ideas, bugs …", "Gedanken, Ideen, Bugs …") }
    var quickCaptureSaveHint: String { e("⌘↩ Save", "⌘↩ Speichern") }

    // MARK: - Track header / colors

    var namePlaceholder:     String { e("Name", "Name") }
    func colorName(_ n: Int) -> String { e("Color \(n)", "Farbe \(n)") }
    var trackColorWheel:     String { e("Color Wheel…", "Farbrad …") }

    // MARK: - Step length quick select (label, tooltip)

    // MARK: - Fehlermeldungen (Preset-I/O, MIDI)

    var errorTitle:          String { e("Error", "Fehler") }
    var ok:                  String { e("OK", "OK") }
    func errPresetLoad(_ reason: String) -> String { e("Preset could not be loaded: \(reason)",
                                                       "Preset konnte nicht geladen werden: \(reason)") }
    func errSongRegions(_ scene: Int) -> String { e("section \(scene) of the song has invalid clips", "Abschnitt \(scene) des Songs enthält ungültige Clips") }
    var errPresetNoPatterns: String { e("no patterns", "keine Patterns enthalten") }
    func errPresetTooManyChannels(_ n: Int, max: Int) -> String {
        e("\(n) channels, at most \(max) possible", "\(n) Kanäle, höchstens \(max) möglich")
    }
    func errPresetTrackOnLinear(_ track: String) -> String {
        e("track \"\(track)\" plays on a linear audio track", "Spur „\(track)“ spielt auf eine lineare Audiospur")
    }
    var linearRegionLimitTake: String { e("Linear track: region limit reached, the recording stays in the Audio Files folder",
                                          "Lineare Spur: Höchstzahl an Regionen erreicht, die Aufnahme bleibt im Ordner Audiodateien") }
    var versionChangedMeanwhile: String { e("The project changed while the version was being saved — nothing was restored",
                                            "Das Projekt hat sich beim Sichern der Version geändert — nichts wiederhergestellt") }
    var linearBusyReplace: String { e("A linear audio track is recording — stop the recording first",
                                      "Eine lineare Audiospur nimmt auf — erst die Aufnahme beenden") }
    var undoWhileLinearTake: String { e("Undo waits: an audio take is still being recorded or written",
                                        "Rückgängig wartet: eine Audioaufnahme läuft oder wird noch geschrieben") }
    var linearUnsettledTitle: String { e("Recording not completed", "Aufnahme nicht abgeschlossen") }
    var linearUnsettledMessage: String { e("A take of a linear audio track could not be completed in time. Its file stays in the Audio Files folder but may be incomplete and does not appear as a region.",
                                           "Ein Take einer linearen Audiospur ließ sich nicht rechtzeitig abschließen. Seine Datei bleibt im Ordner Audiodateien, kann aber unvollständig sein und erscheint nicht als Region.") }
    var linearUnsettledContinue: String { e("Continue anyway", "Trotzdem fortfahren") }
    // Beenden abgelehnt (v1.20.316): immer mit Grund.
    var quitRefusedTitle: String { e("FIRSTofFIFTH was not quit", "FIRSTofFIFTH wurde nicht beendet") }
    var quitRefusedPerformance: String { e("The performance recording could not be stopped within 5 seconds. Stop the transport and quit again.",
                                           "Die Performance-Aufnahme ließ sich nicht innerhalb von 5 Sekunden anhalten. Bitte den Transport anhalten und noch einmal beenden.") }
    var quitRefusedRecording: String { e("A recording on a linear track is still running. Disarm the track (REC) and quit again.",
                                         "Auf einer linearen Spur läuft noch eine Aufnahme. Bitte die Spur entschärfen (REC) und noch einmal beenden.") }
    var quitRefusedChangedWhileSaving: String { e("The project changed while saving (for example a new recording). Quit again to save the new state.",
                                                  "Das Projekt hat sich beim Speichern geändert (zum Beispiel durch eine neue Aufnahme). Bitte noch einmal beenden, damit der neue Stand gesichert wird.") }
    var quitRefusedNewPerformance: String { e("A performance was recorded while the dialog was open. Quit again to decide about it.",
                                              "Während der Abfrage kam eine Performance-Aufnahme dazu. Bitte noch einmal beenden, um darüber zu entscheiden.") }
    var quitWaitingPerformance: String { e("Quitting: finishing the performance recording …", "Beenden: Performance-Aufnahme wird abgeschlossen …") }
    var quitWaitingRecording: String { e("Quitting: finishing the recordings of the linear tracks …", "Beenden: Aufnahmen der linearen Spuren werden abgeschlossen …") }
    var linearCycleTooShort: String { e("Cycle shorter than 0.25 s: linear tracks may drop out and recordings miss passes",
                                        "Cycle kürzer als 0,25 s: lineare Spuren können aussetzen, Aufnahmen Durchgänge verlieren") }
    func errPresetTrackOnAux(_ track: String) -> String {
        e("track \"\(track)\" plays on an aux channel", "Spur „\(track)“ spielt auf einen Aux-Kanal")
    }
    func errPresetOpen(_ reason: String) -> String { e("Preset could not be opened: \(reason)",
                                                       "Preset konnte nicht geöffnet werden: \(reason)") }
    func errPresetSave(_ reason: String) -> String { e("Preset could not be saved: \(reason)",
                                                       "Preset konnte nicht gespeichert werden: \(reason)") }
    var errPresetEncode:     String { e("Preset could not be encoded", "Preset konnte nicht kodiert werden") }
    var errLoopEncode:       String { e("Audio loop material could not be encoded — the project was not saved.",
                                        "Audio-Loop-Material konnte nicht kodiert werden — das Projekt wurde nicht gespeichert.") }
    func errLoopRestore(_ n: Int) -> String { e("\(n) audio loop(s) could not be restored (damaged, too large or over the memory budget). The original data is kept and saved again unchanged.",
                                                "\(n) Audio-Loop(s) konnten nicht wiederhergestellt werden (beschädigt, zu groß oder über dem Speicherbudget). Die Originaldaten bleiben erhalten und werden unverändert mitgespeichert.") }
    var errMIDIOutputGone:   String { e("MIDI output device disconnected.", "MIDI-Ausgabegerät wurde getrennt.") }

    // MARK: - KI-Assistent (v1.20.54)

    var assistantSettings:   String { e("Way and server", "Weg und Server") }
    var assistantCheckServer: String { e("Check connection", "Verbindung prüfen") }
    var assistantPickModel:  String { e("Choose a model of the server", "Modell des Servers wählen") }
    var assistantNoModels:   String { e("Reachable, but the server lists no models.", "Erreichbar, aber der Server nennt keine Modelle.") }
    func assistantModelsFound(_ n: Int) -> String {
        e("Reachable: \(n) model(s). Choose one with the arrow next to the field.", "Erreichbar: \(n) Modell(e). Mit dem Pfeil neben dem Feld auswählen.")
    }
    var assistantCopyRecipe: String { e("Copy recipe", "Rezept kopieren") }
    func assistantExtendSlot(_ name: String) -> String { e("Extend pattern \(name)", "Pattern \(name) erweitern") }
    var assistantExtendHint: String { e("Adds or changes tracks; all other tracks stay. Undo (⌘Z) brings the pattern back.",
                                        "Fügt Spuren hinzu oder ändert sie; alle anderen bleiben. Rückgängig (⌘Z) holt das Pattern zurück.") }
    // Versionen (v1.20.78)
    var versionsMenu:        String { e("Versions …", "Versionen …") }
    var versionSaveMenu:     String { e("Save Version", "Version sichern") }
    var versionsTitle:       String { e("Versions (Total Recall)", "Versionen (Total Recall)") }
    var versionsEmpty:       String { e("No versions yet. FIRSTofFIFTH saves one before every AI change.",
                                        "Noch keine Versionen. FIRSTofFIFTH sichert vor jeder KI-Änderung eine.") }
    var versionsRestore:     String { e("Restore", "Wiederherstellen") }
    var versionsDelete:      String { e("Delete", "Löschen") }
    var versionSaveNow:      String { e("Save now", "Jetzt sichern") }
    var versionManual:       String { e("saved by hand", "von Hand gesichert") }
    var versionSaved:        String { e("Saved.", "Gesichert.") }
    var versionFailed:       String { e("Could not save the version.", "Version konnte nicht gesichert werden.") }
    var versionFailedBeforeAI: String { e("Could not save a version first — nothing was adopted.",
                                          "Vorher ließ sich keine Version sichern – nichts übernommen.") }
    var versionMissing:      String { e("The version file is missing.", "Die Datei der Version fehlt.") }
    var versionUntitled:     String { e("Untitled project", "Ungesichertes Projekt") }
    var versionsHint:        String { e("Restoring first saves the current state as a version, so you can always go back. Patterns, song, mixer, instruments with their sound and effects come back.",
                                        "Wiederherstellen sichert zuerst den jetzigen Stand als Version, du kommst also immer zurück. Patterns, Song, Mixer, Instrumente mit Klang und Effekte kommen zurück.") }
    func versionRestored(_ t: String) -> String { e("Restored: \(t)", "Wiederhergestellt: \(t)") }
    func versionBeforeRestore(_ t: String) -> String { e("before restoring „\(t)“", "vor Wiederherstellen von „\(t)“") }
    func versionBeforeAI(_ wish: String, target: AssistantTarget) -> String {
        let goal: String
        switch target {
        case .newProject: goal = e("new project", "neues Projekt")
        case .pattern(let i): goal = "Pattern \(Pattern.slotNames[max(0, min(Pattern.slotNames.count - 1, i))])"
        case .extendPattern(let i): goal = e("extend pattern ", "Pattern erweitern ") + Pattern.slotNames[max(0, min(Pattern.slotNames.count - 1, i))]
        }
        return e("before AI (\(goal)): \(wish)", "vor KI (\(goal)): \(wish)")
    }
    func assistantCorrection(_ c: RecipeCorrection) -> String {
        let where_ = "\(c.track) (Pattern \(Pattern.slotNames[max(0, min(Pattern.slotNames.count - 1, c.pattern))]))"
        switch c.kind {
        case .trimmedRests: return e("Corrected by FIRSTofFIFTH: \(where_) had \(c.wrote) instead of \(c.steps) steps — extra rests at the end removed.",
                                     "Von FIRSTofFIFTH korrigiert: \(where_) hatte \(c.wrote) statt \(c.steps) Schritte – überzählige Pausen am Ende entfernt.")
        case .paddedRests: return e("Corrected by FIRSTofFIFTH: \(where_) had \(c.wrote) instead of \(c.steps) steps — filled up with rests.",
                                    "Von FIRSTofFIFTH korrigiert: \(where_) hatte \(c.wrote) statt \(c.steps) Schritte – mit Pausen aufgefüllt.")
        }
    }
    // Mitlesen (v1.20.79)
    var assistantLiveShow:   String { e("Watch", "Mitlesen") }
    var assistantLiveHide:   String { e("Hide", "Ausblenden") }
    var assistantLiveHelp:   String { e("Shows what the AI is thinking and writing right now.", "Zeigt, was die KI gerade denkt und schreibt.") }
    var assistantLiveNothingYet: String { e("Nothing received yet — the AI is reading the request.", "Noch nichts empfangen – die KI liest die Anfrage.") }
    /// Uhr vorn (v1.20.84): bei schmalem Chat wird hinten gekürzt, die Zeit bleibt sichtbar.
    func assistantLivePhase(_ p: AssistantLivePhase, who: String, written: Int, seconds: Int) -> String {
        let t = String(format: "%d:%02d", seconds / 60, seconds % 60)
        let what: String
        switch p {
        case .starting: what = e("starting …", "startet …")
        case .waiting:  what = e("working, no answer yet …", "arbeitet, noch keine Antwort …")
        case .thinking: what = e("thinking …", "denkt nach …")
        case .writing:  what = e("writing the answer (\(written) characters) …", "schreibt die Antwort (\(written) Zeichen) …")
        }
        return "\(t) · \(who): \(what)"
    }
    var assistantForceShape: String { e("Force the recipe form (Ollama, llama.cpp)", "Rezeptform erzwingen (Ollama, llama.cpp)") }
    var assistantForceShapeHelp: String { e("The server lets the model write only text in the form of a recipe. If the server rejects the request, switch this off.",
                                            "Der Server lässt das Modell nur Text in der Form eines Rezepts schreiben. Lehnt der Server die Anfrage ab, schalte das aus.") }
    var assistantResizeWidth: String { e("Drag to change the width of the chat", "Ziehen ändert die Breite des Chats") }
    var assistantLiveResize: String { e("Drag to change the height", "Ziehen ändert die Höhe") }
    var assistantNotes:      String { e("Notes for the AI", "Hinweise für die KI") }
    var assistantNotesHint:  String { e("Sent with every wish, e.g. which instrument plays drums or what a plug-in is (not) good for.",
                                        "Gehen mit jedem Wunsch mit, z. B. welches Instrument die Drums spielt oder wofür ein Plug-in (nicht) taugt.") }
    // Klangsuche (v1.20.75)
    var soundSearchMenu:     String { e("Find sound …", "Klang suchen …") }
    var soundSearchTitle:    String { e("Find sound", "Klang suchen") }
    var soundSearchDone:     String { e("Done", "Fertig") }
    var soundSearchPlaceholder: String { e("e.g. dark bass, wide pad, Chariots", "z. B. dunkler Bass, breites Pad, Chariots") }
    var soundSearchThisSynth: String { e("Only this synth", "Nur dieser Synth") }
    var soundSearchAllSynths: String { e("All synths", "Alle Synths") }
    var soundSearchSimilar:  String { e("Similar sounds", "Ähnliche Klänge") }
    var soundSearchBack:     String { e("Back to the search", "Zurück zur Suche") }
    var soundSearchHint:     String { e("Arrow keys play each sound on this channel; Return keeps it.",
                                        "Mit den Pfeiltasten klingt jeder Treffer auf diesem Kanal an; Return behält ihn.") }
    var soundSearchNoCatalog: String { e("No sound catalog found in Documents/FoF Klangkatalog.",
                                         "Kein Klangkatalog in Dokumente/FoF Klangkatalog gefunden.") }
    var soundSearchNoResults: String { e("No sound found.", "Kein Klang gefunden.") }
    var soundSearchOnlySearch: String { e("search only", "nur Suche") }
    var soundSearchLoading:  String { e("Loading …", "Lädt …") }
    func soundSearchCount(_ n: Int) -> String { e("\(n) sounds", "\(n) Klänge") }
    func soundSearchLoaded(_ name: String) -> String { e("Plays „\(name)“", "Spielt „\(name)“") }
    func soundSearchFailed(_ name: String) -> String { e("„\(name)“ did not reach the instrument", "„\(name)“ kam nicht beim Instrument an") }
    func soundSearchNotInstalled(_ synth: String) -> String { e("\(synth) is not installed", "\(synth) ist nicht installiert") }
    func soundSearchSimilarTo(_ name: String) -> String { e("Similar to „\(name)“", "Ähnlich wie „\(name)“") }
    // Klangkarte und Schieber (v1.20.146)
    var soundSearchList: String { e("List", "Liste") }
    var soundSearchMap: String { e("Map", "Karte") }
    var soundSearchMapHint: String { e("Similar sounds lie close together. Click a coloured dot to play it; drag to move, pinch or +/− to zoom.",
                                       "Ähnliche Klänge liegen nah beieinander. Klick auf einen farbigen Punkt spielt ihn; Ziehen verschiebt, Zwei-Finger-Zoom oder +/− vergrößert.") }
    var soundMapFit: String { e("Show the whole map", "Ganze Karte zeigen") }
    var soundFilterTitle: String { e("Character", "Eigenschaften") }
    var soundFilterReset: String { e("Reset", "Zurücksetzen") }
    func soundValueLow(_ k: SoundValue) -> String {
        switch k {
        case .hell: return e("dark", "dunkel")
        case .einsatz: return e("fast attack", "schnell")
        case .laenge: return e("short", "kurz")
        case .bewegung: return e("static", "ruhig")
        case .breite: return e("mono", "mono")
        case .rauschen: return e("clean", "sauber")
        }
    }
    func soundValueHigh(_ k: SoundValue) -> String {
        switch k {
        case .hell: return e("bright", "hell")
        case .einsatz: return e("slow attack", "langsam")
        case .laenge: return e("sustained", "gehalten")
        case .bewegung: return e("moving", "bewegt")
        case .breite: return e("wide", "breit")
        case .rauschen: return e("noisy", "rauschig")
        }
    }
    func soundValueHelp(_ k: SoundValue) -> String {
        let what: String
        switch k {
        case .hell: what = e("Brightness (spectral centre at C3)", "Helligkeit (Klangschwerpunkt bei C3)")
        case .einsatz: what = e("Attack time", "Einsatz (Zeit bis zur vollen Lautstärke)")
        case .laenge: what = e("How long the sound holds and rings out", "Wie lange der Klang hält und ausklingt")
        case .bewegung: what = e("Movement of the volume over time", "Bewegung der Lautstärke über die Zeit")
        case .breite: what = e("Stereo width", "Stereobreite")
        case .rauschen: what = e("Noise share", "Rauschanteil")
        }
        return what + e(" — compared with all measured sounds. Both handles: from … to.", " — im Vergleich mit allen gemessenen Klängen. Beide Griffe: von … bis.")
    }
    func soundGroupName(_ g: String) -> String {
        guard !de else { return g }
        return ["Atmosphäre": "Atmosphere", "Arp/Sequenz": "Arp/Sequence", "Effekt": "FX", "Orgel": "Organ",
                "Streicher": "Strings", "Bläser": "Brass", "Stimme": "Vocal", "Glocke": "Bell"][g] ?? g
    }
    var assistantRouteClaudeNeedsMac13: String { e("Claude subscription (needs macOS 13)", "Claude-Abo (braucht macOS 13)") }
    var assistantNewChat:    String { e("New chat", "Neuer Chat") }
    var assistantClose:      String { e("Close the AI chat", "KI-Chat zuklappen") }
    var assistantTooltip:    String { e("AI assistant next to the mixer", "KI-Assistent neben dem Mixer") }
    var assistantPlaceholder: String { e("Describe your wish … (Return sends)", "Wunsch beschreiben … (Return sendet)") }
    var assistantPasteAnswer: String { e("Paste the AI's answer", "Antwort der KI einfügen") }
    func assistantRepairing(_ n: Int) -> String {
        e("The recipe had \(n) error(s); the AI is correcting it …", "Das Rezept hatte \(n) Fehler; die KI korrigiert es …")
    }
    func assistantInstrumentLine(_ i: AssistantPreview.Instrument) -> String {
        var t = e("\(i.channel)\(i.isNew ? " (new)" : ""): \(i.plugin)", "\(i.channel)\(i.isNew ? " (neu)" : ""): \(i.plugin)")
        if let p = i.preset { t += " · Preset „\(p)“" }
        if let k = i.sound { t += e(" · sound „\(k)“", " · Klang „\(k)“") }
        if let c = i.cardinal {
            t += e(" · Cardinal patch: \(c.modules) modules, \(c.cables) cables, \(c.voices) voice(s)",
                   " · Cardinal-Patch: \(c.modules) Module, \(c.cables) Kabel, \(c.voices) Stimme(n)")
            if !c.about.isEmpty { t += "\n" + c.about }
        }
        if i.parameters > 0 { t += e(" · \(i.parameters) controls", " · \(i.parameters) Regler") }
        if !i.effects.isEmpty { t += " · FX: " + i.effects.joined(separator: ", ") }
        return t
    }
    func assistantBusLine(_ b: AssistantPreview.Bus) -> String {
        var t = "Bus " + b.name + (b.isNew ? e(" (new)", " (neu)") : "")
        if let fx = b.effects { t += " · FX: " + (fx.isEmpty ? "–" : fx.joined(separator: ", ")) }
        return t
    }
    func assistantSendLine(_ snd: AssistantPreview.Send) -> String {
        "Send \(snd.from) → \(snd.to) · \(Int(snd.decibels.rounded())) dB · " + (snd.pre ? "Pre-Fader" : "Post-Fader")
    }
    func assistantSoundSet(_ r: AssistantSoundReport) -> String {
        var parts: [String] = []
        if let p = r.preset { parts.append("Preset „\(p)“") }
        if let k = r.catalogSound { parts.append(e("sound „\(k)“", "Klang „\(k)“")) }
        if r.cardinalPatch == true { parts.append(e("Cardinal patch", "Cardinal-Patch")) }
        if r.applied > 0 { parts.append(e("\(r.applied) controls", "\(r.applied) Regler")) }
        var t = e("Sound of \(r.channel): ", "Klang von \(r.channel): ") + (parts.isEmpty ? e("unchanged", "unverändert") : parts.joined(separator: ", "))
        if let m = r.missingPreset { t += e(" · preset „\(m)“ not found", " · Preset „\(m)“ nicht gefunden") }
        if let k = r.failedCatalogSound { t += e(" · sound „\(k)“ did not reach the instrument", " · Klang „\(k)“ kam nicht beim Instrument an") }
        if r.cardinalPatch == false { t += e(" · the Cardinal patch did not reach the instrument", " · der Cardinal-Patch kam nicht beim Instrument an") }
        if r.instrumentUnavailable { t += e(" · the instrument could not be loaded, the sound was not set", " · das Instrument ließ sich nicht laden, der Klang wurde nicht eingestellt") }
        if !r.missingParameters.isEmpty {
            t += e(" · not found: ", " · nicht gefunden: ") + r.missingParameters.prefix(8).joined(separator: ", ")
        }
        return t
    }
    var assistantTitle:      String { e("AI Assistant", "KI-Assistent") }
    var assistantIntro:      String { e("Describe the project or pattern you want. The AI writes a recipe, FIRSTofFIFTH checks it and shows a preview. Nothing is loaded before you click Adopt.",
                                        "Beschreibe das Projekt oder Pattern, das du willst. Die KI schreibt ein Rezept, FIRSTofFIFTH prüft es und zeigt eine Vorschau. Geladen wird erst, wenn du auf Übernehmen klickst.") }
    var assistantNewProject: String { e("New project", "Neues Projekt") }
    func assistantSlot(_ name: String, used: Bool) -> String {
        used ? e("Pattern \(name) (in use)", "Pattern \(name) (belegt)") : "Pattern \(name)"
    }
    var assistantNewProjectHint: String { e("Opens as a new, unsaved project with the instrument channels of this project.",
                                            "Öffnet sich als neues, ungesichertes Projekt mit den Instrumentenkanälen dieses Projekts.") }
    var assistantPatternHint: String { e("Replaces the pattern; Undo (⌘Z) brings it back. Tempo and swing stay.",
                                         "Ersetzt das Pattern; Rückgängig (⌘Z) holt es zurück. Tempo und Swing bleiben.") }
    var assistantRoute:      String { e("Way", "Weg") }
    var assistantRouteClaude: String { e("Claude subscription", "Claude-Abo") }
    var assistantRouteCodex: String { e("ChatGPT subscription", "ChatGPT-Abo") }
    var assistantRouteMistral: String { e("Mistral subscription (Vibe)", "Mistral-Abo (Vibe)") }
    /// Kurzname des Wegs für „Aktiv: …“ und die Warteanzeige (v1.20.81).
    func assistantRouteTitle(_ r: AssistantModel.Route) -> String {
        switch r {
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .mistral: return "Mistral Vibe"
        case .server: return assistantRouteServer
        case .copy: return assistantRouteCopy
        }
    }
    func assistantActive(_ who: String, model: String?) -> String {
        let m = model.map { " · \($0)" } ?? ""
        return e("Active: \(who)\(m)", "Aktiv: \(who)\(m)")
    }
    var assistantRouteServer: String { e("Own server", "Eigener Server") }

    // MARK: Einrichtung des KI-Wegs (v1.20.145)

    var setupOpen: String { e("Set up connection…", "Verbindung einrichten …") }
    var setupNeeded: String { e("The connection is not ready yet. The setup guide shows what is missing, step by step.",
                                "Die Verbindung ist noch nicht bereit. Die Einrichtung zeigt Schritt für Schritt, was fehlt.") }
    func setupTitle(_ route: String) -> String { e("Set up: \(route)", "Einrichten: \(route)") }
    func setupIntro(_ program: String, provider: String) -> String {
        e("FIRSTofFIFTH talks to \(provider) through the official program \(program). You install it and sign in once with your own subscription — FIRSTofFIFTH never installs anything itself and never sees your password.",
          "FIRSTofFIFTH spricht über das offizielle Programm \(program) mit \(provider). Du installierst es und meldest dich einmal mit deinem eigenen Abo an — FIRSTofFIFTH installiert nichts selbst und sieht dein Passwort nie.")
    }
    func setupStepTitle(_ kind: AssistantSetup.StepKind, program: String) -> String {
        switch kind {
        case .system:  return e("Suitable macOS", "Passendes macOS")
        case .install: return e("\(program) installed", "\(program) installiert")
        case .login:   return e("Signed in with your subscription", "Mit deinem Abo angemeldet")
        }
    }
    func setupStepHelp(_ step: AssistantSetup.Step, kind: AssistantCLIAdapter.Kind) -> String? {
        switch (step.kind, step.state) {
        case (.system, .blocked): return assistantError(.unsupportedSystem)
        case (.install, .todo):
            return e("Paste this command into Terminal, or click “Run in Terminal”. Then come back to FIRSTofFIFTH — it checks again by itself.",
                     "Füge diesen Befehl ins Terminal ein oder klicke auf „Im Terminal ausführen“. Danach zurück zu FIRSTofFIFTH — es prüft von selbst erneut.")
        case (.login, .blocked): return step.problem == nil ? e("First install the program.", "Zuerst das Programm installieren.") : nil
        case (.login, .todo):
            switch step.problem {
            case .notSignedIn?: return setupLoginHelp(kind)
            case .notSubscription?:
                return kind == .claudeCode
                    ? e("Claude Code is signed in with an API key. FIRSTofFIFTH only uses your subscription, so no API costs arise. Run `claude`, type /login and choose your Claude account with a subscription. If ANTHROPIC_API_KEY is set in your Terminal, remove it.",
                        "Claude Code ist mit einem API-Schlüssel angemeldet. FIRSTofFIFTH nutzt nur dein Abo, damit keine API-Kosten entstehen. Starte `claude`, gib /login ein und wähle dein Claude-Konto mit Abo. Ist ANTHROPIC_API_KEY in deinem Terminal gesetzt, entferne ihn.")
                    : assistantError(.notSubscription, program: kind.title) + " " + setupLoginHelp(kind)
            case let e?: return assistantError(e, program: kind.title)
            case nil: return nil
            }
        default: return nil
        }
    }
    private func setupLoginHelp(_ kind: AssistantCLIAdapter.Kind) -> String {
        switch kind {
        case .claudeCode:
            return e("Run `claude`, follow the sign-in in your browser and choose your Claude account with a subscription (Pro, Max, Team or Enterprise). Then quit with /exit.",
                     "Starte `claude`, folge der Anmeldung im Browser und wähle dein Claude-Konto mit Abo (Pro, Max, Team oder Enterprise). Danach mit /exit beenden.")
        case .codex:
            return e("`codex login` opens your browser; choose “Sign in with ChatGPT” and your account with a ChatGPT plan.",
                     "`codex login` öffnet den Browser; wähle „Sign in with ChatGPT“ und dein Konto mit ChatGPT-Abo.")
        case .mistral:
            return e("Run `vibe --setup` and sign in with your Mistral account.",
                     "Starte `vibe --setup` und melde dich mit deinem Mistral-Konto an.")
        }
    }
    var setupReady: String { e("All set — you can write your wish in the chat.", "Alles bereit — du kannst deinen Wunsch in den Chat schreiben.") }
    func setupGuide(_ provider: String) -> String { e("Instructions from \(provider)", "Anleitung von \(provider)") }
    var setupServer: String { e("For your own server, enter its address in the assistant settings (gear), click “Check server” and pick a model. It must offer an OpenAI-compatible interface, for example Ollama, LM Studio or vLLM.",
                                "Für einen eigenen Server trägst du in den Einstellungen des Assistenten (Zahnrad) seine Adresse ein, klickst auf „Server prüfen“ und wählst ein Modell. Er muss eine OpenAI-kompatible Schnittstelle anbieten, zum Beispiel Ollama, LM Studio oder vLLM.") }
    var setupCopyRoute: String { e("Copy and paste needs no setup: FIRSTofFIFTH copies the request, you paste it into any chat (free ones too) and paste the answer back.",
                                   "Kopieren und Einfügen braucht keine Einrichtung: FIRSTofFIFTH kopiert die Anfrage, du fügst sie in einen beliebigen Chat ein (auch kostenlose) und die Antwort zurück.") }
    var setupRecheck: String { e("Check again", "Erneut prüfen") }
    var setupDone: String { e("Done", "Fertig") }
    func setupCopy(_ command: String) -> String { e("Copy command", "Befehl kopieren") }
    var setupCopied: String { e("Copied", "Kopiert") }
    var setupRunInTerminal: String { e("Run in Terminal", "Im Terminal ausführen") }
    var setupRunInTerminalHelp: String { e("Opens Terminal with exactly this command.", "Öffnet das Terminal mit genau diesem Befehl.") }
    var setupTerminalNote: String { e("Done. Switch back to FIRSTofFIFTH — it checks again by itself. You can close this window.",
                                      "Fertig. Wechsle zurück zu FIRSTofFIFTH — es prüft von selbst erneut. Dieses Fenster kannst du schließen.") }
    var assistantRouteCopy:  String { e("Copy and paste", "Kopieren und Einfügen") }
    func assistantChecking(_ program: String) -> String { e("Checking \(program) …", "\(program) wird geprüft …") }
    func assistantReady(_ program: String) -> String { e("\(program) is signed in with your subscription.", "\(program) ist mit deinem Abo angemeldet.") }
    var assistantServerAddress: String { e("Server address", "Serveradresse") }
    var assistantServerModel: String { e("Model", "Modell") }
    var assistantModelDefault: String { e("empty = the program's default", "leer = Vorgabe des Programms") }
    var assistantClaudeModelHint: String { e("For example “opus”, “sonnet” or a full model name. Unknown names are reported by Claude Code.",
                                             "Zum Beispiel „opus“, „sonnet“ oder ein vollständiger Modellname. Unbekannte Namen meldet Claude Code.") }
    var assistantCodexModelHint: String { e("Model name as Codex knows it. Thinking longer gives better recipes but takes more time and more of your plan.",
                                            "Modellname, wie Codex ihn kennt. Längeres Nachdenken gibt bessere Rezepte, dauert aber länger und braucht mehr von deinem Abo.") }
    var assistantEffort: String { e("Thinking", "Nachdenken") }
    var assistantWorkflow: String { e("Way of working", "Arbeitsweise") }
    var assistantWorkflowAuto: String { e("Automatic", "Automatisch") }
    var assistantWorkflowOneShot: String { e("Recipe in one go", "Rezept in einem Zug") }
    var assistantWorkflowPlan: String { e("Plan first, then build", "Erst Plan, dann bauen") }
    var assistantWorkflowStepwise: String { e("Plan first, then pattern by pattern", "Erst Plan, dann Pattern für Pattern") }
    var assistantWorkflowHelp: String { e("For a new project. Automatic: own server plans and builds pattern by pattern, Claude, Codex and Mistral plan and build in one go. Patterns are always written in one go.",
                                          "Für ein neues Projekt. Automatisch: Der eigene Server plant und baut Pattern für Pattern, Claude, Codex und Mistral planen und bauen in einem Zug. Patterns entstehen immer in einem Zug.") }
    func assistantPlanTitle(_ name: String) -> String { e("Plan", "Plan") + (name.isEmpty ? "" : ": " + name) }
    func assistantPlanBasics(tempo: Double?, meter: String, swing: Double?) -> String {
        var parts: [String] = []
        if let tempo { parts.append("\(Int(tempo.rounded())) BPM") }
        if !meter.isEmpty { parts.append(meter) }
        if let swing, swing > 0 { parts.append("Swing \(Int(swing.rounded()))") }
        return parts.joined(separator: " · ")
    }
    var assistantPlanQuestions: String { e("Questions from the AI:", "Rückfragen der KI:") }
    func assistantPlanPattern(slot: String, name: String, bars: Int?) -> String {
        "\(slot) · \(name)" + (bars.map { e(" · \($0) bars", " · \($0) Takte") } ?? "")
    }
    func assistantPlanSong(_ scenes: [(String, Int)]) -> String {
        e("Song: ", "Ablauf: ") + scenes.map { "\($0.0) \($0.1)" + e(" bars", " T.") }.joined(separator: " → ")
    }
    func assistantPlanCandidates(_ names: [String]) -> String { e("Sounds: ", "Klänge: ") + names.joined(separator: ", ") }
    var assistantProposalHint: String { e("Not quite right? Write below what should change; the AI then revises this proposal.",
                                          "Nicht ganz richtig? Schreib unten, was anders sein soll; die KI überarbeitet dann diesen Vorschlag.") }
    var assistantPlanHint: String { e("Answer the questions or write changes in the field below; the AI then writes the plan again.",
                                      "Rückfragen beantworten oder Änderungen ins Feld unten schreiben; die KI schreibt den Plan dann neu.") }
    func assistantPlanBuild(stepwise: Bool) -> String { stepwise ? e("Build pattern by pattern", "Pattern für Pattern bauen") : e("Build", "Bauen") }
    var assistantPlanDiscard: String { e("Discard plan", "Plan verwerfen") }
    func assistantBuildingStep(_ k: Int, _ n: Int) -> String { e("Building pattern \(k) of \(n) …", "Baue Pattern \(k) von \(n) …") }
    var assistantReuseChannels: String { e("New project: reuse the open project's channels", "Neues Projekt: Kanäle des offenen Projekts weiterverwenden") }
    var assistantReuseChannelsHelp: String { e("Off: a new project gets its own channels, chosen for the music. Only the drum channel chosen below stays.",
                                               "Aus: Ein neues Projekt bekommt eigene Kanäle, passend zur Musik. Nur der unten gewählte Drum-Kanal bleibt.") }
    var assistantDrums: String { e("Drums", "Drums") }
    var assistantDrumsAI: String { e("The AI decides", "KI entscheidet") }
    var assistantDrumsHelp: String { e("A channel keeps its kit (e.g. Shortcircuit). An instrument is loaded into a new channel “Drums”.",
                                       "Ein Kanal behält sein Kit (z. B. Shortcircuit). Ein Instrument wird in einen neuen Kanal „Drums“ geladen.") }
    var assistantCodexOwn: String { e("Use the model and thinking set in Codex", "Modell und Nachdenken wie in Codex eingestellt") }
    func assistantCodexOwnValues(model: String, effort: String) -> String {
        e("Codex on this Mac: \(model.isEmpty ? "default model" : model), thinking \(effort)",
          "Codex auf diesem Mac: \(model.isEmpty ? "Vorgabemodell" : model), Nachdenken \(effort)")
    }
    var assistantEffortLow: String { e("short", "kurz") }
    var assistantEffortMedium: String { e("medium", "mittel") }
    var assistantEffortHigh: String { e("long", "lang") }
    var assistantEffortXHigh: String { e("very long", "sehr lang") }
    var assistantServerHint: String { e("An OpenAI-compatible server, e.g. Ollama: https://server:8443/v1. Plain http only on this Mac. Local models are slow; FIRSTofFIFTH waits up to 5 minutes. Choose a model with at least 32k context (with Ollama e.g. a variant with num_ctx 32768); a smaller context cuts the request off.",
                                        "Ein OpenAI-kompatibler Server, zum Beispiel Ollama: https://server:8443/v1. Unverschlüsseltes http nur auf diesem Mac. Lokale Modelle sind langsam; FIRSTofFIFTH wartet bis zu 5 Minuten. Wähle ein Modell mit mindestens 32k Kontext (bei Ollama z. B. eine Variante mit num_ctx 32768); ein kleinerer Kontext schneidet die Anfrage ab.") }
    var assistantWishExample: String { e("For example: Techno at 128 BPM in A minor, bass line in eighths, hi-hat with swing, two patterns and a song.",
                                         "Zum Beispiel: Techno mit 128 BPM in A-Moll, Bassline in Achteln, Hi-Hat mit Swing, zwei Patterns und ein Song.") }
    var assistantSend:       String { e("Send", "Senden") }
    var assistantCancel:     String { e("Stop", "Anhalten") }
    var assistantCopyRequest: String { e("Copy request", "Anfrage kopieren") }
    var meterStopFirst: String { e("The time signature can only change while stopped. Stop playback first.",
                                   "Die Taktart lässt sich nur im Stillstand ändern. Bitte zuerst die Wiedergabe anhalten.") }
    var patternSwitchBusy: String { e("Playback is starting or stopping. Please choose the pattern again.",
                                      "Die Wiedergabe startet oder stoppt gerade. Bitte das Pattern noch einmal wählen.") }
    var undoTransportBusy: String { e("Playback is starting or stopping. Please choose Undo again.",
                                      "Die Wiedergabe startet oder stoppt gerade. Bitte noch einmal Rückgängig wählen.") }
    var undoMenuPlain: String { e("Undo", "Widerrufen") }
    var redoMenuPlain: String { e("Redo", "Wiederholen") }
    var patternStopFirst: String { e("A whole pattern can only be pasted or adopted while stopped. Stop playback first.",
                                     "Ein ganzes Pattern lässt sich nur im Stillstand einfügen oder übernehmen. Bitte zuerst die Wiedergabe anhalten.") }
    var undoTrackOutput: String { e("Track Output", "Spurausgang") }
    var undoTakeFinishing: String { e("A loop recording is still being finished. Choose Undo again in a moment; it will remove the recording first.",
                                      "Eine Loop-Aufnahme wird noch abgeschlossen. Gleich erneut Rückgängig wählen; es nimmt zuerst die Aufnahme zurück.") }
    var undoAfterTake: String { e("Stopped: the loop recording was finished and is now the last step. Choose Undo again to remove it.",
                                  "Angehalten: Die Loop-Aufnahme wurde abgeschlossen und ist jetzt der letzte Schritt. Erneut Rückgängig nimmt sie zurück.") }
    var errTransportBusy: String { e("The transport is busy right now (the clock master is starting or a stop is still finishing). Nothing was changed; please try again.",
                                     "Der Transport ist gerade beschäftigt (der Clock-Master startet oder ein Stopp läuft noch). Nichts wurde geändert, bitte noch einmal versuchen.") }
    var assistantAdoptBusy: String { e("The clock master started while adopting. Nothing was replaced; stop and try again.",
                                       "Der Clock-Master hat beim Übernehmen gestartet. Nichts wurde ersetzt; bitte stoppen und noch einmal übernehmen.") }
    var assistantCheckingRecipe: String { e("Checking the recipe …", "Rezept wird geprüft …") }
    var assistantAdopting:   String { e("Adopting …", "Wird übernommen …") }
    func assistantCopied(_ used: Int) -> String {
        e("Request copied (\(used) of \(ProjectAssistant.maximumRequests)). Paste it into your AI, then paste its answer below.",
          "Anfrage kopiert (\(used) von \(ProjectAssistant.maximumRequests)). Füge sie in deine KI ein und die Antwort unten.")
    }
    func assistantRepairCopied(_ used: Int) -> String {
        e("Repair request copied (\(used) of \(ProjectAssistant.maximumRequests)). Paste the new answer below.",
          "Fehlerliste kopiert (\(used) von \(ProjectAssistant.maximumRequests)). Füge die neue Antwort unten ein.")
    }
    var assistantRepairTitle: String { e("The recipe has errors:", "Das Rezept hat Fehler:") }
    var assistantCopyRepair: String { e("Copy errors", "Fehler kopieren") }
    var assistantWishInvalid: String { e("Describe your wish in 1 to 4000 characters.", "Beschreibe deinen Wunsch mit 1 bis 4000 Zeichen.") }
    var assistantNeedRequest: String { e("Copy the request first.", "Kopiere zuerst die Anfrage.") }
    var assistantLimit:      String { e("Three requests used for this message. Write a new message to try again.", "Drei Anfragen für diese Nachricht verbraucht. Schreib eine neue Nachricht, um es noch einmal zu versuchen.") }
    var assistantSessionEnded: String { e("The running request was stopped.", "Die laufende Anfrage wurde beendet.") }
    var assistantCancelled:  String { e("Stopped. A request already sent still counts.", "Angehalten. Eine schon gesendete Anfrage zählt mit.") }
    var assistantChannelsChanged: String { e("The project changed since the check (instrument channels, time signature or new edits). Nothing was replaced. Please send again.",
                                             "Das Projekt hat sich seit der Prüfung geändert (Instrumentenkanäle, Taktart oder neue Änderungen). Nichts wurde ersetzt. Bitte neu senden.") }
    var assistantAdopted:    String { e("Adopted.", "Übernommen.") }
    var assistantAdoptFailed: String { e("The proposal could not be adopted.", "Der Vorschlag konnte nicht übernommen werden.") }
    var assistantAdopt:      String { e("Adopt", "Übernehmen") }
    var assistantDiscard:    String { e("Discard", "Verwerfen") }
    var assistantUndoPattern: String { e("AI Pattern", "KI-Pattern") }
    func assistantTempo(_ bpm: Double, swing: Double) -> String {
        let t = bpm == bpm.rounded() ? String(Int(bpm)) : String(format: "%.1f", bpm)
        return e("\(t) BPM · swing \(Int(swing.rounded()))", "\(t) BPM · Swing \(Int(swing.rounded()))")
    }
    func assistantSong(_ text: String) -> String { "Song: \(text)" }
    func assistantError(_ error: AssistantError, program p: String = "Claude Code") -> String {
        switch error {
        case .requestTooLarge:   return e("The request is larger than 1 MB — shorten the wish.", "Die Anfrage ist größer als 1 MB — kürze den Wunsch.")
        case .responseTooLarge:  return e("The answer was too large and was stopped.", "Die Antwort war zu groß und wurde abgebrochen.")
        case .timedOut:          return e("No complete answer in time; stopped.", "Keine vollständige Antwort in der Zeit; abgebrochen.")
        case .cancelled:         return assistantCancelled
        case .malformed:         return e("The answer came in an unexpected format.", "Die Antwort kam in unerwarteter Form.")
        case .truncated:         return e("The answer was cut off at the length limit; it is not used.", "Die Antwort wurde an der Längengrenze abgeschnitten und wird nicht verwendet.")
        case .refused:           return e("The model declined the request.", "Das Modell hat die Anfrage abgelehnt.")
        case .empty:             return e("The answer was empty.", "Die Antwort war leer.")
        case .programMissing:    return e("\(p) is not installed. Install it yourself and sign in once in Terminal.",
                                          "\(p) ist nicht installiert. Installiere es selbst und melde dich einmal im Terminal an.")
        case .unsupportedSystem: return e("Claude Code needs macOS 13 or later. On this Mac use the ChatGPT subscription, your own server or Copy and paste.",
                                          "Claude Code braucht macOS 13 oder neuer. Auf diesem Mac gehen ChatGPT-Abo, eigener Server oder Kopieren und Einfügen.")
        case .notSignedIn:       return e("\(p) is not signed in. Run `\(AssistantCLIAdapter.Kind.allCases.first { $0.title == p }?.loginCommand ?? "claude")` once in Terminal and sign in with your subscription.",
                                          "\(p) ist nicht angemeldet. Starte `\(AssistantCLIAdapter.Kind.allCases.first { $0.title == p }?.loginCommand ?? "claude")` einmal im Terminal und melde dich mit deinem Abo an.")
        case .notSubscription:   return e("\(p) is signed in with an API key or another provider, not your subscription. Nothing was sent.",
                                          "\(p) ist mit einem API-Schlüssel oder einem anderen Anbieter angemeldet, nicht mit deinem Abo. Nichts wurde gesendet.")
        case .programFailed:     return e("\(p) stopped with an error (for example the usage limit is reached). Try again later.",
                                          "\(p) hat mit einem Fehler aufgehört (zum Beispiel ist das Nutzungslimit erreicht). Versuche es später noch einmal.")
        case .programExited(let code, let detail):
            return e("\(p) stopped with error code \(code)." + (detail.isEmpty ? "" : " It said: „\(detail)“"),
                     "\(p) hat mit Fehlercode \(code) aufgehört." + (detail.isEmpty ? "" : " Meldung: „\(detail)“"))
        case .unexpectedContent: return e("The answer contained something other than text; it is not used.", "Die Antwort enthielt etwas anderes als Text und wird nicht verwendet.")
        case .invalidAddress:    return e("The server address is not usable: https://…/v1 (plain http only on this Mac), without user, password or query.",
                                          "Die Serveradresse ist nicht verwendbar: https://…/v1 (http nur auf diesem Mac), ohne Benutzer, Passwort oder Abfrage.")
        case .invalidModel:      return e("Enter the model name (letters, digits, . _ : / -).", "Gib den Modellnamen ein (Buchstaben, Ziffern, . _ : / -).")
        case .redirected:        return e("The server tried to send the request elsewhere; it was not followed.", "Der Server wollte die Anfrage umleiten; das wurde nicht befolgt.")
        case .unauthorized:      return e("The server refused access (HTTP 401/403).", "Der Server hat den Zugang verweigert (HTTP 401/403).")
        case .rateLimited:       return e("The server is busy (HTTP 429). Try again later.", "Der Server ist ausgelastet (HTTP 429). Versuche es später noch einmal.")
        case .rejected(let c):   return e("The server rejected the request (HTTP \(c)). Check the model name.", "Der Server hat die Anfrage abgelehnt (HTTP \(c)). Prüfe den Modellnamen.")
        case .server(let c):     return e("The server had an error (HTTP \(c)).", "Der Server hatte einen Fehler (HTTP \(c)).")
        case .transport:         return e("The server could not be reached.", "Der Server war nicht erreichbar.")
        }
    }
    func assistantUnreadable(_ error: ProjectAssistant.AnswerError) -> String {
        switch error {
        case .empty:         return e("The answer is empty.", "Die Antwort ist leer.")
        case .tooLarge:      return e("The answer is larger than 256 KB.", "Die Antwort ist größer als 256 KB.")
        case .noJSON:        return e("The answer holds no recipe (one JSON object, alone or in one ```json block).",
                                      "Die Antwort enthält kein Rezept (ein JSON-Objekt, allein oder in einem ```json-Block).")
        case .severalBlocks: return e("The answer holds more than one code block.", "Die Antwort enthält mehr als einen Codeblock.")
        case .notAnObject:   return e("The recipe must be one JSON object.", "Das Rezept muss ein JSON-Objekt sein.")
        }
    }
}

// MARK: - Plug-in-Regler und Effektmenü
extension Str {
    var effectCategoryAssign: String { e("Assign Category", "Kategorie zuordnen") }
    var effectCategoryAutomatic: String { e("Automatic", "Automatisch") }
    func effectCategory(_ category: EffectCategory) -> String {
        switch category {
        case .delay: return "Delay"
        case .reverb: return e("Reverb", "Hall")
        case .dynamics: return e("Dynamics", "Dynamik")
        case .eq: return "EQ"
        case .filter: return "Filter"
        case .distortion: return e("Distortion", "Verzerrung")
        case .modulation: return "Modulation"
        case .pitch: return e("Pitch", "Tonhöhe")
        case .utility: return e("Stereo / Utilities", "Stereo / Werkzeuge")
        case .other: return e("Other", "Sonstige")
        }
    }

    var auEmpty: String { e("No adjustable parameters", "Keine einstellbaren Parameter") }
    var auGeneral: String { e("General", "Allgemein") }
    func auSwitch(_ on: Bool) -> String { on ? e("On", "Ein") : e("Off", "Aus") }
    var auFine: String { e("⌥ drag for fine adjustment", "⌥-Ziehen für Feineinstellung") }
    var auReset: String { e("Double-click to reset", "Doppelklick für Grundwert") }

    // MARK: - Kanalausgang
    var channelOutput: String { e("Channel output", "Kanalausgang") }
    var channelSum: String { e("Master", "Summe") }
    var channelOutputFailed: String { e("Cannot connect channel output.", "Kanalausgang kann nicht verbunden werden.") }
    var channelOutputStop: String {
        e("Stop playback to change the output or remove a bus.",
          "Zum Ändern des Ausgangs oder Löschen eines Busses die Wiedergabe stoppen.")
    }
    func outputReset(_ names: String) -> String {
        e("Invalid output bus. Routed to master: " + names, "Ungültiger Ausgangsbus. Auf Summe gesetzt: " + names)
    }
    func busSourceCount(_ n: Int) -> String {
        n == 1 ? e("1 source", "1 Quelle") : e("\(n) sources", "\(n) Quellen")
    }
    var busSourcesHelp: String { e("Bus input from channel outputs and sends", "Bus-Eingang aus Kanalausgängen und Sends") }

    // MARK: - Bounce
    var bounceMenu: String { e("Bounce…", "Bounce …") }
    var bounceFormat: String { e("Format", "Format") }
    var bounceDepth: String { e("Bit depth", "Bittiefe") }
    func bounceCycleBars(_ a: Int, _ b: Int) -> String {
        a == b ? e("Cycle · bar \(a)", "Cycle · Takt \(a)") : e("Cycle · bars \(a)–\(b)", "Cycle · Takte \(a)–\(b)")
    }
    var bounceOffline: String { e("Rendering offline (faster than real time) …", "Offline-Berechnung (schneller als Echtzeit) …") }
    var bounceRange: String { e("Range", "Bereich") }
    var bounceAll: String { e("Entire arrangement", "Ganzes Arrangement") }
    var bounceStems: String { e("Include stems (channels, buses and aux)", "Stems einschließen (Kanäle, Busse und Aux)") }
    var bouncePeak: String { e("Normalize to master peak", "Auf Summenspitze normalisieren") }
    var bounceTail: String { e("Recording tail…", "Ausklang aufnehmen …") }
    var bounceWrite: String { e("Writing files…", "Dateien schreiben …") }
    var bounceWhyPlaying: String { e("Stop playback first.", "Erst die Wiedergabe stoppen.") }
    var bounceWhyClock: String { e("Set the clock to INT – bounce runs on the internal clock.", "Clock auf INT stellen – Bounce läuft mit der eigenen Clock.") }
    var bounceWhyArmed: String { e("A track is armed for recording – disarm it first.", "Eine Spur ist zur Aufnahme scharf – erst ausschalten.") }
    var bounceWhyFreeze: String { e("A freeze is still running.", "Ein Einfrieren läuft noch.") }
    var bounceWhyRunning: String { e("A bounce is already running.", "Ein Bounce läuft bereits.") }
    var bounceWhyEmpty: String { e("Nothing to bounce yet – the arrangement is empty.", "Noch nichts auszugeben – das Arrangement ist leer.") }
    var bounceWhyWrite: String { e("An automation lane is in Write mode – switch it to Read.", "Eine Automation steht auf Write – auf Read stellen.") }
    var bounceWhyDevice: String { e("No audio output is running.", "Kein Audioausgang aktiv.") }
    var bounceReady: String {
        e("Select the arrangement and stop playback. Use internal clock and an active audio output. Disarm recording and turn off Write automation.",
          "Arrangement auswählen und Wiedergabe stoppen. Interne Clock und aktiven Audioausgang verwenden. Aufnahmebereitschaft und Write-Automation ausschalten.")
    }
    func bounceDropReason(_ r: BounceDrop, sub: Int = 0) -> String {
        let text: String
        switch r {
        case .overload: text = e("The computer could not keep up (audio overload). Close other programs or raise the buffer size.",
                                 "Der Rechner kam nicht hinterher (Audio-Überlast). Andere Programme schließen oder Puffergröße erhöhen.")
        case .linearStream: text = e("An audio track could not be read from disk in time.",
                                     "Eine Audiospur kam nicht rechtzeitig von der Festplatte.")
        case .configuration, .device: text = e("The audio device or its settings changed.", "Audiogerät oder Einstellung hat sich geändert.")
        case .recovery: text = e("The audio engine had to restart.", "Die Audio-Engine musste neu starten.")
        case .tempoMap: text = e("The tempo map could not be resolved.", "Die Tempokarte ließ sich nicht auflösen.")
        case .transport: text = e("Playback was started or stopped from elsewhere.", "Die Wiedergabe wurde von anderer Stelle gestartet oder gestoppt.")
        case .stall, .naturalEnd: text = e("The audio output stalled.", "Der Audioausgang ist stehen geblieben.")
        default: text = e("The recorded audio was not continuous.", "Die Aufnahme war nicht lückenlos.")
        }
        return text + " (" + e("code", "Kennung") + " \(r.rawValue)" + (sub != 0 ? ".\(sub)" : "") + ")"
    }
    var bounceDrop: String { e("Bounce stopped. Check audio output, device and dropouts.",
                                "Bounce abgebrochen. Audioausgang, Gerät und Aussetzer prüfen.") }
    var bounceFile: String { e("Could not write bounce. Check free space, file size and folder permissions.",
                                "Bounce konnte nicht geschrieben werden. Freien Speicher, Dateigröße und Ordnerrechte prüfen.") }

    // MARK: - Punch and takes

    var punch: String { e("Punch", "Punch") }
    var punchTip: String {
        e("Record armed linear tracks only between the cycle markers. Turn Cycle on for repeated takes.",
          "Scharfe lineare Spuren nur zwischen den Cycle-Marken aufnehmen. Für mehrere Takes Cycle einschalten.")
    }
    var punchMissing: String { e("Set a cycle range first.", "Zuerst einen Cycle-Bereich setzen.") }
    var takeEditHint: String {
        e("To split or join, choose a take and delete the other takes first.",
          "Zum Teilen oder Verbinden zuerst einen Take wählen und die anderen Takes löschen.")
    }
    var chooseTake: String { e("Choose Take", "Take wählen") }
    var deleteOtherTakes: String { e("Delete Other Takes", "Andere Takes löschen") }
    func takeNumber(_ n: Int) -> String { e("Take \(n)", "Take \(n)") }
    func takeCounter<R>(_ t: RegionTakes<R>) -> String { "\(takeNumber(t.selected + 1))/\(t.count)" }
    func takeTitle<R>(_ name: String, _ takes: RegionTakes<R>?) -> String {
        guard let t = takes else { return name }
        return "\(takeCounter(t))  \(name)"
    }

    // MARK: Werkzeuge (v1.20.466)
    var newInstrument: String { e("New Instrument", "Neues Instrument") }
    var otherMaker: String { e("Other", "Sonstige") }
    var missingOutput: String { e("Output unavailable or mixer full. Choose a different output.", "Ausgang fehlt oder Mixer voll. Bitte anderen Ausgang wählen.") }
    var toolTempoFirst: String { e("Set the tempo and first downbeat before importing notes. Later tempo changes shift the notes against the recording.",
                                  "Erst Tempo und erste Eins festlegen, dann Noten übernehmen. Spätere Tempoänderungen verschieben die Noten gegenüber der Aufnahme.") }
    var toolsSelectOne: String { e("Select one audio region", "Eine Audioregion auswählen") }
    var toolsSetup: String { e("Set Up Tools…", "Werkzeuge einrichten …") }
    var toolSetupHelp: String {
        e("Copy a trusted tool folder including tool.json into Tools. Review the scripts before running the command in Terminal. FoF downloads nothing. Detection checks the description and executable only.",
          "Kopiere den vertrauenswürdigen Werkzeugordner samt tool.json nach Tools. Prüfe die Skripte vor dem Ausführen im Terminal. FoF lädt nichts herunter. Die Erkennung prüft nur Beschreibung und ausführbares Programm.")
    }
    var toolCopyCommand: String { e("Copy command", "Befehl kopieren") }
    var toolCopied: String { e("Copied", "Kopiert") }
    var toolRefresh: String { e("Scan again", "Erneut suchen") }
    var toolDetected: String { e("Detected", "Erkannt") }
    var toolMissing: String { e("Missing", "Fehlt") }
    func toolNeeds(_ name: String) -> String {
        switch name {
        case "liveBPM": return e("Use a liveBPM build with fof-tool support and its tool.json. Copy both into a subfolder. No bundled installer.",
                                 "Eine liveBPM-Version mit fof-tool und zugehöriger tool.json gemeinsam in einen Unterordner kopieren. Kein mitgelieferter Installer.")
        case "demucs": return e("Stem separation · Python 3.11–3.13 (Apple Silicon) or 3.9–3.12 (Intel), FFmpeg for the test. Internet required for setup and first use.",
                                "Stem-Trennung · Python 3.11–3.13 (Apple Silicon) oder 3.9–3.12 (Intel), FFmpeg für den Test. Internet für Einrichtung und ersten Start.")
        default: return (name == "drumsep" ? e("Separate drums", "Schlagzeug zerlegen") : e("Drums to MIDI", "Schlagzeug zu MIDI"))
            + e(" · Native Python 3.10–3.12 and internet for setup.", " · Natives Python 3.10–3.12 und Internet für die Einrichtung.")
        }
    }
    var loopDeleteAll: String { e("Delete Track in All Patterns", "Spur in allen Patterns löschen") }
    var loopNewTrack: String { e("New Track", "Neue Spur") }
    var loopReplace: String { e("Replace Recording", "Aufnahme ersetzen") }
    func loopAffected(_ names: String) -> String {
        e("Replacing the recording changes these patterns: \(names).", "Ersetzen ändert die Aufnahme in diesen Patterns: \(names).")
    }
    func loopPatternMute(_ p: String, muted: Bool, count: Int) -> String {
        let verb = muted ? e("Unmute in pattern \(p)", "In Pattern \(p) wiedergeben") : e("Mute in pattern \(p)", "In Pattern \(p) stummschalten")
        return verb + " · " + (count == 1 ? "1 Clip" : "\(count) Clips")
    }
    var loopAliasHelp: String { e("Click for pattern mute and affected clips. Double-click to edit the pattern.",
                                   "Klick zeigt die Stummschaltung und betroffene Clips. Doppelklick öffnet das Pattern.") }
    var toolsMenu: String { e("Tools", "Werkzeuge") }
    var toolsNone: String { e("No tools detected", "Keine Werkzeuge erkannt") }
    var toolsOpenFolder: String { e("Open Tools Folder", "Werkzeugordner öffnen") }
    var toolBusy: String { e("A tool is already running", "Ein Werkzeug läuft bereits") }
    var toolPreparing: String { e("Preparing input …", "Eingabe wird vorbereitet …") }
    var toolRunning: String { e("Running …", "Läuft …") }
    var toolCancel: String { e("Cancel", "Abbrechen") }
    var toolClose: String { e("Close", "Schließen") }
    var toolCancelled: String { e("Cancelled", "Abgebrochen") }
    func toolFailed(_ why: String) -> String { e("Tool failed: \(why)", "Werkzeug fehlgeschlagen: \(why)") }
    func toolApplied(_ name: String) -> String { e("Apply \(name)", "\(name) übernehmen") }
    func toolDone(_ name: String) -> String { e("\(name): applied", "\(name): übernommen") }
    func toolDoneSkipped(_ name: String, _ n: Int) -> String {
        e("\(name): applied, \(n) markers skipped", "\(name): übernommen, \(n) Marker übergangen")
    }
    var toolSourceChanged: String { e("the region was changed meanwhile", "die Region wurde inzwischen geändert") }
    func toolSummary(stems: Int, midi: Int, markers: Int) -> [String] {
        var out: [String] = []
        if stems > 0 { out.append(e("\(stems) new audio tracks", "\(stems) neue Audiospuren")) }
        if midi > 0 { out.append(e("\(midi) new MIDI tracks", "\(midi) neue MIDI-Spuren")) }
        if markers > 0 { out.append(e("\(markers) markers", "\(markers) Marker")) }
        return out
    }
    var toolBeat: String { e("Beat", "Schlag") }
    var toolAlignRegion: String { e("Move region so the first downbeat is on a bar", "Region so legen, dass der erste Taktanfang auf einem Takt liegt") }
    var toolApply: String { e("Apply", "Übernehmen") }
    var toolDiscard: String { e("Discard", "Verwerfen") }
    func toolTempoFound(_ bpm: Double, varies: Bool) -> String {
        let v = String(format: "%.1f", bpm)
        return varies ? e("Tempo: \(v) BPM (median, varies)", "Tempo: \(v) BPM (Mittel, schwankt)") : e("Tempo: \(v) BPM", "Tempo: \(v) BPM")
    }
    func toolDownbeatAt(_ sec: Double) -> String {
        let v = String(format: "%.2f", sec)
        return e("First downbeat at \(v) s", "Erster Taktanfang bei \(v) s")
    }
}

extension Str {
    var deleteLoopTitle: String { e("Delete loop channel and tracks?", "Loop-Kanal und Spuren löschen?") }
    var deleteLoopMessage: String {
        e("This removes all loop tracks using this channel across all patterns. You can undo this action.",
          "Alle Loop-Spuren dieses Kanals werden in allen Patterns gelöscht. Du kannst das rückgängig machen.")
    }
    var deleteLoopAction: String { e("Delete Loop Channel and Tracks", "Loop-Kanal und Spuren löschen") }
    var deleteAudioAction: String { e("Delete Audio Track and Channel", "Audiospur und Kanal löschen") }
    var quickNoteButton: String { e("New Quick Note", "Neue Kurznotiz") }
    var notesButton: String { e("All Notes", "Alle Notizen") }
    var patternArea: String { e("Pattern Editor", "Pattern-Editor") }
    var headerDivider: String { e("Track header width", "Breite der Spurköpfe") }
    var dockDivider: String { e("Mixer height", "Mixerhöhe") }
    func areaAction(_ name: String, visible: Bool) -> String {
        visible ? e("Hide \(name)", "\(name) ausblenden") : e("Show \(name)", "\(name) einblenden")
    }
}

extension Str {
    var stripSave: String { e("Save Channel Strip Setting…", "Kanalzug-Einstellung sichern…") }
    var stripLoad: String { e("Load Channel Strip Setting", "Kanalzug-Einstellung laden") }
    var auPresetSave: String { e("Save Preset…", "Preset sichern…") }
    var auPresetLoad: String { e("Load Preset", "Preset laden") }
    var presetFile: String { e("From File…", "Aus Datei…") }
    var presetFolder: String { e("Show Folder", "Ordner zeigen") }
    var presetFactory: String { e("Factory Presets", "Werkspresets") }
    var presetUser: String { e("User Presets", "Nutzer-Presets") }
    var presetInvalid: String { e("Invalid or unsupported setting.", "Ungültige oder nicht unterstützte Einstellung.") }
    var presetMismatch: String { e("This preset belongs to a different plug-in.", "Das Preset gehört zu einem anderen Plug-in.") }
    var presetUnavailable: String { e("Check that the channel is unfrozen and the plug-in is ready.",
                                      "Bitte prüfen, ob der Kanal aufgetaut und das Plug-in bereit ist.") }
    var stripPartial: String { e("Only compatible effects, EQ and sends were loaded.",
                                 "Nur passende Effekte, EQ und Sends wurden geladen.") }
    var stripBusWarning: String { e("Missing or ambiguous buses. Affected sends were skipped and an unresolved output was left unchanged.",
                                    "Fehlende oder mehrdeutige Busse. Betroffene Sends wurden ausgelassen, ein nicht zuordenbarer Ausgang blieb unverändert.") }
}
