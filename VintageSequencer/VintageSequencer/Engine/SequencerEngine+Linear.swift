import Foundation
import AVFoundation
import AppKit
import UniformTypeIdentifiers

// MARK: - Lineare Audiospuren (Etappe 3b, ab v1.20.175)
//
// Schreibwege (ENGINEERING „Schreibwege und Undo-Vertrag“): Anlegen und Entfernen einer linearen Spur sowie
// Regionen setzen (Import) laufen über das Rack mit Dokument-Undo. Die Dateien bleiben bei Undo liegen.

extension SequencerEngine {

    /// Zeitstrahl für die linearen Spuren (Main): Tempo, Startposition, Cycle, Schleife, Stücklänge.
    func linearTimeline() -> LinearTimeline? {
        let song = playSong                        // mit stillem Nachlauf (Zeitachse Z1a)
        guard song.isActive else { return nil }
        let layout = playbackLayout()
        // Startposition außerhalb des Stücks (nach Kürzen): Takt 1, wie der Start des Transports (Codex 9b).
        let sp = layout.pulse(ofBar: songState.startBar)
        // Kartenpfad nur mit der Karte der laufenden Sitzung (erfasst beim Sitzungsbeginn, verworfen im Stopp).
        return LinearTimeline(bpm: bpm, map: sessionTempiCaptured ? sessionTempoMap : nil,
                              startPulse: sp < layout.totalPulses ? sp : 0,
                              cycle: layout.cyclePulses(song.cycle).map { $0.lowerBound..<$0.upperBound },
                              songLoops: song.loops, totalPulses: layout.totalPulses, punch: linearPunch(layout: layout))
    }

    /// Abtastrate, in die importiert wird: die der linearen Wiedergabe, sonst die des Ausgangs. Das erste Hineinziehen in
    /// ein frisches Projekt geschieht vor dem ersten Kanal (Zeitachse Z1a, Codex 108-6/109-7): dann wird die Audio-Engine
    /// angelegt (nicht gestartet) und ihre Ausgangsrate gilt — dieselbe, mit der die neue Spur später liest. 0 ohne Gerät.
    var linearImportRate: Double {
        // Die Rate der linearen Wiedergabe nur, solange eine lineare Spur sie trägt (Codex 110-6): ohne Spur kann sich der
        // Ausgang seitdem geändert haben; die neue Quelle übernimmt dann die Rate des Ausgangs.
        if rack.linear.rate > 0, rack.channels.contains(where: { $0.source.isAudioLinear }) { return rack.linear.rate }
        if let r = rack.preparedOutputSampleRate(), r > 0 { return r }
        return 0
    }

    /// Nummer einer neuen linearen Spur: kleinste freie über die Kanalnamen.
    private func linearOrdinal(_ s: Str) -> Int {
        let taken = Set(rack.channels.map(\.name))
        var n = 1
        while taken.contains(s.linearTrackName(n)) { n += 1 }
        return n
    }

    /// Neue lineare Audiospur (eigener Kanal) mit Undo.
    @discardableResult
    func addLinearAudioTrackUndoable(actionName: String, name: String? = nil) -> UUID? {
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        guard let id = rack.addLinearChannel(name: name ?? s.linearTrackName(linearOrdinal(s))) else { return nil }
        guard let um = undoManager else { return id }
        final class Taken { var value: (data: InstrumentChannelData, index: Int)? }
        let taken = Taken()
        registerReversibleUndo(um: um, target: self, actionName: actionName,
                               forward: { e in
                                   if let t = taken.value { e.rack.putLinearChannel(t.data, index: t.index); taken.value = nil }
                               },
                               backward: { e in taken.value = e.rack.takeLinearChannel(id) })
        return id
    }

    /// Lineare Spur entfernen mit Undo (Dateien bleiben).
    func removeLinearAudioTrackUndoable(_ id: UUID, actionName: String) {
        guard let t = rack.takeLinearChannel(id) else { return }
        guard let um = undoManager else { return }
        final class Taken { var value: (data: InstrumentChannelData, index: Int)? }
        let taken = Taken()
        registerReversibleUndo(um: um, target: self, actionName: actionName,
                               forward: { e in taken.value = e.rack.takeLinearChannel(id) },
                               backward: { e in
                                   let v = taken.value ?? t
                                   e.rack.putLinearChannel(v.data, index: v.index); taken.value = nil
                               })
    }

    /// Regionen eines linearen Kanals setzen mit Undo.
    func setLinearRegionsUndoable(_ id: UUID, _ regions: [AudioRegionRef], actionName: String) {
        guard let old = rack.channel(id)?.audioLinear?.regions else { return }
        applyLinearRegions(regions, for: id)
        guard let um = undoManager, let new = rack.channel(id)?.audioLinear?.regions, new != old else { return }
        // Undo/Redo setzen nur die Regionen, die Eingangswahl bleibt, wie sie inzwischen ist (R9e-09).
        registerReversibleUndo(um: um, target: self, actionName: actionName,
                               forward: { e in e.applyLinearRegions(new, for: id) },
                               backward: { e in e.applyLinearRegions(old, for: id) })
    }

    private func applyLinearRegions(_ regions: [AudioRegionRef], for id: UUID) {
        guard var settings = rack.channel(id)?.audioLinear else { return }
        settings.regions = regions
        timelineEdit { rack.setLinearSettings(settings, for: id) }
    }

    /// Ungeklärte Aufnahme (Zeitgrenze beim Abschließen erreicht): fragen, ob trotzdem weiter (R9e-06).
    func confirmUnsettledRecording() -> Bool {
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        let alert = NSAlert()
        alert.messageText = s.linearUnsettledTitle
        alert.informativeText = s.linearUnsettledMessage
        alert.addButton(withTitle: s.linearUnsettledContinue)
        alert.addButton(withTitle: s.cancel)
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        rack.linear.acceptedOpen = rack.linear.mark            // genau dieser offene Stand ist bestätigt (R9h-06)
        return true
    }

    /// Fertiger Take der Aufnahme (v1.20.176): Cycle-Durchgänge teilen eine Region, ein Undo-Schritt je Take.
    /// Fehlt die Spur gerade (entfernt), wartet der Take auf ihr Wiedereinsetzen (Codex R9b-02).
    func addLinearTake(_ id: UUID, _ region: AudioRegionRef) {
        guard let settings = rack.channel(id)?.audioLinear else { rack.linear.holdOrphan(id, region); return }
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        guard settings.regions.passCount < LinearAudioSettings.maxRegions else { showTransportHint(s.linearRegionLimitTake); return }
        var regions = settings.regions
        if let i = regions.firstIndex(where: { $0.id == region.id }) {
            regions[i].appendPass(region)
        } else {
            regions.append(region)
        }
        setLinearRegionsUndoable(id, regions, actionName: s.undoLinearTake)
    }

    // MARK: Regionen bearbeiten (Etappe 3b-3, v1.20.183)

    /// Geänderte Lage, Dateianfang und Länge einer Region (nil = unverändert).
    struct LinearRegionEdit: Equatable {
        var start: Double?
        var offset: Int?
        var length: Int?
        var fadeIn: Int?
        var fadeOut: Int?
        var gain: Float?
    }

    /// Eine Region per Spur- und Regionskennung gegen den aktuellen Stand ändern — ein Schreibvorgang, ein
    /// Undo-Schritt, der nur diese Region (Lage, Dateianfang, Länge) zurücksetzt. Andere Regionen, ihre Reihenfolge
    /// (Überdeckung) und die Eingangswahl bleiben, wie sie inzwischen sind. Ungültiges (Länge ≤ 0, außerhalb der
    /// Datei, Lage < 0) wird abgelehnt. Gibt zurück, ob sich etwas geändert hat.
    @discardableResult
    func editLinearRegion(_ id: UUID, region: UUID, _ change: LinearRegionEdit, actionName: String) -> Bool {
        editLinearRegion(id, region: region, actionName: actionName) { _, _ in change }
    }

    /// Änderung aus der Region und der Dateilänge rechnen lassen: genau ein frisches Lesen, mit dem gerechnet und
    /// geprüft wird (R9m-03).
    @discardableResult
    func editLinearRegion(_ id: UUID, region: UUID, actionName: String,
                          compute: (AudioRegionRef, Int?) -> LinearRegionEdit) -> Bool {
        guard let settings = rack.channel(id)?.audioLinear,
              let old = settings.regions.first(where: { $0.id == region }) else { return false }
        let fileFrames = linearFileFrames(old.file, fresh: true)    // Grenze aus der aktuellen Datei (R9j-05)
        let change = compute(old, fileFrames)
        var new = old
        if let v = change.start { new.start = max(0, v) }
        if let v = change.offset { new.offset = v }
        if let v = change.length { new.length = v }
        if let v = change.fadeIn { new.fadeIn = v }
        if let v = change.fadeOut { new.fadeOut = v }
        if let v = change.gain { new.gain = v }
        new.fitFades()                                               // Kürzen nimmt die Blenden mit
        guard new.isValid, new != old, fileFrames.map({ new.offset + new.length <= $0 }) ?? true else { return false }
        applyLinearRegion(new, for: id)
        if let um = undoManager {
            registerReversibleUndo(um: um, target: self, actionName: actionName,
                                   forward: { e in e.applyLinearRegion(new, for: id) },
                                   backward: { e in e.applyLinearRegion(old, for: id) })
        }
        return true
    }

    /// Nur die Region mit dieser Kennung ersetzen (an ihrem Platz in der Liste); fehlt sie, nichts.
    private func applyLinearRegion(_ r: AudioRegionRef, for id: UUID) {
        guard var settings = rack.channel(id)?.audioLinear,
              let i = settings.regions.firstIndex(where: { $0.id == r.id }) else { return }
        settings.regions[i] = r
        timelineEdit { rack.setLinearSettings(settings, for: id) }
    }

    /// Frames der Datei (Kopf gelesen); zwischengespeichert je Pfad, Änderungsdatum und Größe — eine am selben Pfad
    /// ersetzte Datei wird neu gelesen (R9i-07). nil = nicht lesbar.
    func linearFileFrames(_ path: String, fresh: Bool = false) -> Int? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let stamp = FileStamp(modified: attrs?[.modificationDate] as? Date, size: (attrs?[.size] as? NSNumber)?.int64Value)
        if !fresh, let c = Self.fileFramesCache[path], c.stamp == stamp { return c.frames }
        guard let f = try? AVAudioFile(forReading: URL(fileURLWithPath: path)) else { Self.fileFramesCache[path] = nil; return nil }
        let n = Int(f.length)
        Self.fileFramesCache[path] = (stamp, n)
        return n
    }
    private struct FileStamp: Equatable { let modified: Date?; let size: Int64? }
    nonisolated(unsafe) private static var fileFramesCache: [String: (stamp: FileStamp, frames: Int)] = [:]   // nur Main

    /// Region nach Kennung entfernen, gegen den aktuellen Stand (nicht gegen eine Ansichtskopie, R9d-11).
    func removeLinearRegion(_ id: UUID, region: UUID) {
        guard let settings = rack.channel(id)?.audioLinear, settings.regions.contains(where: { $0.id == region }) else { return }
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        setLinearRegionsUndoable(id, settings.regions.filter { $0.id != region }, actionName: s.undoRemoveRegion)
    }

    /// Scharfschalten der linearen Spur (Aufnahme, solange der Song läuft).
    func toggleLinearArm(_ id: UUID) {
        timelineEdit { rack.linear.setArmed(id, !rack.linear.isArmed(id)) }
    }

    /// Eingang der linearen Spur (0-basiert; Stereo: dazu der folgende). Kanaleinstellung ohne Undo (wie Loop-Eingang).
    func setLinearInput(_ id: UUID, input: Int, stereo: Bool) {
        guard var settings = rack.channel(id)?.audioLinear else { return }
        settings.input = input; settings.stereo = stereo
        rack.setLinearSettings(settings, for: id)
    }

    /// Farbe der linearen Spur (15.12.2026). Kanaleinstellung ohne Undo (wie Eingang und Mithören).
    func setLinearColor(_ id: UUID, _ index: Int) {
        guard var settings = rack.channel(id)?.audioLinear, settings.colorIndex != index else { return }
        settings.colorIndex = index
        rack.setLinearSettings(settings, for: id)
    }

    /// Mithören des Eingangs auf der linearen Spur (v1.20.321). Kanaleinstellung ohne Undo (wie bei der Loop-Spur).
    func setLinearMonitor(_ id: UUID, _ on: Bool) {
        guard var settings = rack.channel(id)?.audioLinear, settings.monitor != on else { return }
        settings.monitor = on
        rack.setLinearSettings(settings, for: id)
    }

    /// Gate der linearen Spur (v1.20.321): am Eingang, vor oder nach dem Fader. Ohne Undo (wie bei der Loop-Spur).
    func setLinearGate(_ id: UUID, _ gate: GateSettings) {
        guard var settings = rack.channel(id)?.audioLinear else { return }
        var g = gate; g.clamp()
        guard settings.gate != g else { return }
        settings.gate = g
        rack.setLinearSettings(settings, for: id)
    }

    /// Audiodatei wählen und als Region an der Startposition einsetzen. Die Datei wird in die Rate des
    /// Ausgangs umgerechnet und im FoF-Ordner „Audiodateien“ abgelegt (im Hintergrund).
    func importLinearAudio(into id: UUID) {
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = false
        panel.message = s.linearImportMessage
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importLinearAudio([url], into: id, atPulse: Double(linearTimeline()?.startPulse ?? 0))
    }

    /// Gescheiterter Import (Stephan 15.12.2026: „nur eine Nachricht unten im Fenster“): Statuszeile und ein Fenster mit
    /// Dateinamen und Grund, als Blatt am Hauptfenster (blockiert nichts). In Tests nur die Statuszeile.
    func reportImportFailure(_ urls: [URL], _ errors: [Error?]) {
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        showTransportHint(s.linearImportFailed)
        guard !ProjectVersions.isTesting, let window = NSApp.mainWindow ?? NSApp.windows.first(where: \.isVisible) else { return }
        let lines = zip(urls, errors).map { url, err in "\(url.lastPathComponent): \(s.importFailureReason(err))" }
        let a = NSAlert()
        a.messageText = s.linearImportFailed
        a.informativeText = lines.joined(separator: "\n")
        a.alertStyle = .warning
        a.beginSheetModal(for: window)
    }

    /// Audiodateien als Regionen ab Puls `atPulse` einsetzen, lückenlos hintereinander (v1.20.319: auch durch
    /// Hineinziehen). Umrechnen im Hintergrund, danach ein Undo-Schritt für alle. Nicht lesbare Dateien fehlen
    /// (Hinweis), die übrigen werden eingesetzt. `done` meldet die Zahl der eingesetzten Regionen (Tests).
    func importLinearAudio(_ urls: [URL], into id: UUID, atPulse: Double, done: ((Int) -> Void)? = nil) {
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        guard !urls.isEmpty else { done?(0); return }
        let rate = linearImportRate
        guard rate > 0, let folder = FoFFolders.folder(.audio, german: FoFFolders.german) else {
            reportImportFailure(urls, urls.map { _ in rate > 0 ? LinearAudioImport.Failure.noFolder : LinearAudioImport.Failure.noOutput })
            done?(0); return
        }
        guard (rack.channel(id)?.audioLinear?.regions.count ?? 0) + urls.count <= LinearAudioSettings.maxRegions else {
            showTransportHint(s.linearRegionLimit); done?(0); return
        }
        // Bindung an diese Belegung der Spur (Projektwechsel, Entfernen) und an die Rate (Codex R9b-10).
        let token = rack.linear.bindingToken(id)
        Task { @MainActor [weak self] in
            let converted = await Task.detached(priority: .userInitiated) {
                urls.map { url in Result { try LinearAudioImport.convert(url, rate: rate, into: folder) } }
            }.value
            let files = converted.compactMap { try? $0.get() }
            let failed = zip(urls, converted).compactMap { url, r -> (URL, Error)? in
                if case .failure(let e) = r { return (url, e) } else { return nil } }
            guard let self else { return }
            let current = self.linearImportRate
            guard !files.isEmpty, token != nil, self.rack.linear.bindingToken(id) == token, abs(current - rate) < 0.5,
                  let settings = self.rack.channel(id)?.audioLinear,
                  settings.regions.count + files.count <= LinearAudioSettings.maxRegions else {
                for f in files { try? FileManager.default.removeItem(at: f.url) }
                // Spur oder Projekt inzwischen ersetzt: keine Meldung im fremden Projekt (Codex 104-3).
                guard token != nil, self.rack.linear.bindingToken(id) == token else { done?(0); return }
                if failed.isEmpty { self.showTransportHint(s.linearImportFailed) }
                else { self.reportImportFailure(failed.map(\.0), failed.map(\.1)) }
                done?(0); return
            }
            // Hintereinander unter den Abschnittstempi, wie die Regionen im Arrangement liegen.
            let layout = self.arrangementLayout()
            let time = RegionTime(bpm: self.bpm, map: self.displayTempoMap(layout, song: self.song))
            var at = max(0, atPulse)
            var regions = settings.regions
            for f in files {
                regions.append(AudioRegionRef(file: f.url.path, start: at, length: f.frames, sampleRate: rate))
                at += time.pulses(Double(f.frames), at: at, rate: rate)
            }
            self.setLinearRegionsUndoable(id, regions, actionName: s.undoLinearImport)
            if !failed.isEmpty { self.reportImportFailure(failed.map(\.0), failed.map(\.1)) }
            done?(files.count)
        }
    }

    /// Audiodatei als neue lineare Spur (v1.20.322, Codex R74-08): erst umrechnen, dann Spur und Region in einem
    /// Undo-Schritt anlegen — so gibt es nie eine Spur im Verlauf, deren Inhalt noch aussteht. `document`: das Projekt
    /// beim Ablegen; ist inzwischen ein anderes geladen, entsteht nichts (R74-09). `done` meldet die neue Spur (Tests).
    func importLinearAudioAsNewTrack(_ url: URL, atPulse: Double, name: String, document: UInt64,
                                     done: ((UUID?) -> Void)? = nil) {
        let s = Str(UserDefaults.standard.string(forKey: "appLanguage") ?? "en")
        let rate = linearImportRate
        guard rate > 0, let folder = FoFFolders.folder(.audio, german: FoFFolders.german) else {
            reportImportFailure([url], [rate > 0 ? LinearAudioImport.Failure.noFolder : LinearAudioImport.Failure.noOutput])
            done?(nil); return
        }
        Task { @MainActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try LinearAudioImport.convert(url, rate: rate, into: folder) }
            }.value
            let converted = try? result.get()
            guard let self else { return }
            let current = self.linearImportRate
            guard let f = converted, self.rack.linear.document == document, abs(current - rate) < 0.5 else {
                if let f = converted { try? FileManager.default.removeItem(at: f.url) }
                if converted == nil, self.rack.linear.document == document, case .failure(let e) = result {
                    self.reportImportFailure([url], [e])       // nur im Projekt, in dem abgelegt wurde (Codex 104-3)
                }
                done?(nil); return
            }
            guard self.rack.canAddChannel else {
                try? FileManager.default.removeItem(at: f.url)
                self.showTransportHint(s.dropNoMoreTracks); done?(nil); return
            }
            let um = self.undoManager
            um?.beginUndoGrouping()
            defer { um?.setActionName(s.undoDropFiles); um?.endUndoGrouping() }
            guard let id = self.addLinearAudioTrackUndoable(actionName: s.undoDropFiles, name: name) else {
                try? FileManager.default.removeItem(at: f.url)
                self.showTransportHint(s.dropNoMoreTracks); done?(nil); return
            }
            let region = AudioRegionRef(file: f.url.path, start: max(0, atPulse), length: f.frames, sampleRate: rate)
            self.setLinearRegionsUndoable(id, [region], actionName: s.undoDropFiles)
            done?(id)
        }
    }
}
