import Foundation
import AVFoundation
import AudioToolbox
import CoreAudio
import Combine

// MARK: - Audiogeräte (v1.18.7)
//
// Welches Gerät eine laufende Engine tatsächlich benutzt, steht in ihrer Ein-/Ausgabe-Einheit
// (`kAudioOutputUnitProperty_CurrentDevice`), nicht im Systemstandard: der kann sich ändern,
// während die Engine noch am alten Gerät hängt. Nur Main; nichts davon im Render-Pfad.

enum AudioDevices {

    /// Gerät, an dem die Ein- bzw. Ausgabe-Einheit einer Engine gerade hängt.
    static func current(of unit: AudioUnit?) -> AudioDeviceID? {
        guard let unit else { return nil }
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let st = AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
                                      kAudioUnitScope_Global, 0, &id, &size)
        return st == noErr && id != kAudioObjectUnknown ? id : nil
    }

    /// Puffer eines Geräts in Sekunden (Rahmengröße / Nennrate, höchstens 100 ms), nil ohne Angabe.
    static func bufferSeconds(_ id: AudioDeviceID, input: Bool) -> Double? {
        var frames = UInt32(0); var fs = UInt32(MemoryLayout<UInt32>.size)
        var fa = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyBufferFrameSize,
                                            mScope: input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput,
                                            mElement: kAudioObjectPropertyElementMain)
        var rate = Float64(0); var rs = UInt32(MemoryLayout<Float64>.size)
        var ra = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(id, &fa, 0, nil, &fs, &frames) == noErr,
              AudioObjectGetPropertyData(id, &ra, 0, nil, &rs, &rate) == noErr, rate > 0, frames > 0
        else { return nil }
        return min(Double(frames) / rate, 0.1)
    }

    // MARK: Puffergröße (v1.20.41, wie Logic „E/A-Puffergröße“)

    /// Gewählte Puffergröße in Frames (0 = Gerät/System entscheidet). Benutzereinstellung.
    static let ioBufferKey = "audioIOBufferFrames"
    static let ioBufferChoices = [0, 64, 128, 256, 512, 1024]
    /// Gespeicherte Wahl (v1.20.53: die Wahl selbst, ohne Bestätigungsauftrag). Main.
    static var preferredIOBuffer: Int {
        let v = UserDefaults.standard.integer(forKey: ioBufferKey)
        return ioBufferChoices.contains(v) ? v : 0
    }

    /// Ursprüngliche Puffergröße je Gerät (nach stabiler Geräte-UID, über Neustarts von FoF
    /// hinweg), bevor FoF sie änderte — „Gerät“ stellt sie wieder her (v1.20.46, Codex R6-05).
    private static func originalKey(_ id: AudioDeviceID) -> String? { uid(id).map { "audioIOBufferOriginal." + $0 } }
    private static func original(_ id: AudioDeviceID) -> Int? {
        guard let k = originalKey(id) else { return nil }
        let v = UserDefaults.standard.integer(forKey: k); return v > 0 ? v : nil
    }
    private static func setOriginal(_ id: AudioDeviceID, _ v: Int?) {
        guard let k = originalKey(id) else { return }
        if let v { UserDefaults.standard.set(v, forKey: k) } else { UserDefaults.standard.removeObject(forKey: k) }
    }

    /// Stabile Kennung eines Geräts (`kAudioDevicePropertyDeviceUID`).
    static func uid(_ id: AudioDeviceID) -> String? {
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID,
                                           mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var s: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &s) == noErr, let v = s?.takeRetainedValue() else { return nil }
        return v as String
    }

    /// Ergebnis einer Umstellung: Wunsch, Status des Setzens, bestätigte Größe.
    struct IOBufferResult { var wanted: Int; var status: OSStatus; var confirmed: Int? }
    private(set) static var lastIOBufferResult: IOBufferResult?

    /// Aktuelle Puffergröße eines Geräts (Frames), nil ohne Angabe.
    static func ioBufferFrames(_ id: AudioDeviceID) -> Int? {
        var fa = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyBufferFrameSize,
                                            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var cur = UInt32(0); var cs = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &fa, 0, nil, &cs, &cur) == noErr, cur > 0 else { return nil }
        return Int(cur)
    }

    /// Nennrate eines Geräts.
    static func nominalRate(_ id: AudioDeviceID) -> Double? {
        var rate = Float64(0); var rs = UInt32(MemoryLayout<Float64>.size)
        var ra = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(id, &ra, 0, nil, &rs, &rate) == noErr, rate > 0 else { return nil }
        return rate
    }

    /// Übliche Abtastraten, die das Gerät anbietet (v1.20.482, Einstellungen wie in Logic).
    static func availableRates(_ id: AudioDeviceID) -> [Double] {
        var ra = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyAvailableNominalSampleRates,
                                            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(id, &ra, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ranges = [AudioValueRange](repeating: AudioValueRange(), count: Int(size) / MemoryLayout<AudioValueRange>.size)
        guard AudioObjectGetPropertyData(id, &ra, 0, nil, &size, &ranges) == noErr else { return [] }
        return [44_100.0, 48_000, 88_200, 96_000, 176_400, 192_000].filter { r in
            ranges.contains { $0.mMinimum - 0.5 <= r && r <= $0.mMaximum + 0.5 }
        }
    }

    /// Setzt die Abtastrate des Geräts (systemweit, wie Logic). Main, im Stillstand. Das Gerät meldet die Änderung
    /// danach als Konfigurationswechsel; der Graph verdrahtet sich dann neu.
    @discardableResult
    static func setNominalRate(_ rate: Double, on id: AudioDeviceID) -> Bool {
        if let cur = nominalRate(id), abs(cur - rate) < 0.5 { return true }
        var ra = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var want = Float64(rate)
        return AudioObjectSetPropertyData(id, &ra, 0, nil, UInt32(MemoryLayout<Float64>.size), &want) == noErr
    }

    /// Setzt die Puffergröße eines Geräts für dieses Programm, innerhalb des vom Gerät
    /// erlaubten Bereichs; `frames == 0` stellt den Wert vor der ersten Änderung durch FoF
    /// wieder her. Rückgabe: Größe laut Gerät danach (nil = keine Angabe). Main, im Stillstand.
    @discardableResult
    static func applyIOBuffer(_ frames0: Int, to id: AudioDeviceID) -> Int? {
        let before = ioBufferFrames(id)
        if frames0 > 0, original(id) == nil, let b = before { setOriginal(id, b) }
        let frames = frames0 > 0 ? frames0 : (original(id) ?? 0)
        guard frames > 0 else { return before }
        var range = AudioValueRange()
        var rs = UInt32(MemoryLayout<AudioValueRange>.size)
        var ra = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyBufferFrameSizeRange,
                                            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var want = UInt32(frames)
        if AudioObjectGetPropertyData(id, &ra, 0, nil, &rs, &range) == noErr, range.mMaximum > 0 {
            want = UInt32(min(range.mMaximum, max(range.mMinimum, Double(frames))))
        }
        var fa = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyBufferFrameSize,
                                            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var cur = UInt32(0); var cs = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectGetPropertyData(id, &fa, 0, nil, &cs, &cur) == noErr, cur == want { return Int(cur) }
        let status = AudioObjectSetPropertyData(id, &fa, 0, nil, UInt32(MemoryLayout<UInt32>.size), &want)
        // Das Gerät darf begrenzen, ablehnen oder später übernehmen: maßgeblich ist der Istwert,
        // den `IOBufferWatch` meldet (v1.20.53).
        let got = ioBufferFrames(id)
        lastIOBufferResult = IOBufferResult(wanted: Int(want), status: status, confirmed: got)
        return got
    }

    static func systemDefault(input: Bool) -> AudioDeviceID? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let st = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return st == noErr && id != kAudioObjectUnknown ? id : nil
    }

    static func name(_ id: AudioDeviceID) -> String? {
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &name) == noErr,
              let s = name?.takeRetainedValue() else { return nil }
        return s as String
    }

    /// Privates Sammelgerät, das AVAudioEngine anlegt, wenn Ein- und Ausgabe verschiedene Geräte
    /// sind („CADefaultDeviceAggregate-<pid>-<n>"). Angezeigt wurde bisher dessen Name
    /// („CADefau…" im Loop-Spurkopf, v1.18.40).
    static let engineAggregatePrefix = "CADefaultDeviceAggregate"

    /// Das echte Gerät einer Richtung: bei einem Sammelgerät der Engine dessen erstes aktives
    /// Untergerät mit Kanälen in dieser Richtung, sonst das Gerät selbst.
    static func resolved(_ id: AudioDeviceID, input: Bool) -> AudioDeviceID {
        guard name(id)?.hasPrefix(engineAggregatePrefix) == true else { return id }
        var addr = AudioObjectPropertyAddress(mSelector: kAudioAggregateDevicePropertyActiveSubDeviceList,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return id }
        var subs = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &subs) == noErr else { return id }
        return subs.first { channelCount($0, input: input) > 0 } ?? id
    }

    /// Kanäle eines Geräts in einer Richtung (Summe aller Streams).
    static func channelCount(_ id: AudioDeviceID, input: Bool) -> Int {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                              mScope: input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput,
                                              mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    /// Latenz + Sicherheitsabstand eines Geräts in einer Richtung (Frames).
    static func latencyFrames(_ id: AudioDeviceID, input: Bool) -> Int {
        let scope = input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput
        func read(_ sel: AudioObjectPropertySelector) -> Int {
            var v = UInt32(0); var s = UInt32(MemoryLayout<UInt32>.size)
            var a = AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
            return AudioObjectGetPropertyData(id, &a, 0, nil, &s, &v) == noErr ? Int(v) : 0
        }
        return read(kAudioDevicePropertyLatency) + read(kAudioDevicePropertySafetyOffset)
    }
}

/// Welche Geräte Aufnahme und Wiedergabe gerade benutzen (Anzeige im Spurkopf und im
/// Eingangs-Popover). Eigenes Zustandsobjekt (CLAUDE.md Regel 4): nur die Loop-Zeilen lesen es.
final class AudioDeviceState: ObservableObject {

    struct Endpoint: Equatable {
        /// Die Engine dieser Richtung läuft.
        var running = false
        /// Gerät der laufenden Engine (nil, solange sie nicht läuft).
        var device: String?
        var deviceID: AudioDeviceID?
        /// Kanäle des Geräts in dieser Richtung (laufend: Engineformat, sonst Systemstandard).
        var channels = 0
        var sampleRate: Double = 0
        /// Systemstandard dieser Richtung — wird beim nächsten Start benutzt.
        var systemDefault: String?
        var systemDefaultID: AudioDeviceID?
        /// Fehler beim letzten Start (z. B. kein Zugriff), sonst nil.
        var error: String?

        /// Die laufende Engine hängt an einem anderen Gerät als der aktuelle Systemstandard.
        var differsFromDefault: Bool {
            running && deviceID != nil && systemDefaultID != nil && deviceID != systemDefaultID
        }
    }

    @Published private(set) var input = Endpoint()
    @Published private(set) var output = Endpoint()

    /// Liefert den Ist-Zustand beider Richtungen (vom Besitzer gesetzt).
    var probe: (() -> (input: Endpoint, output: Endpoint))?

    private var listeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    init() {
        // Systemstandard, Geräteliste: Änderungen kommen auf Main.
        for sel in [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDefaultOutputDevice,
                    kAudioHardwarePropertyDevices] {
            var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal,
                                                  mElement: kAudioObjectPropertyElementMain)
            let block = CoreAudioListener.onMain { [weak self] in self?.refresh() }
            if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, CoreAudioListener.queue, block) == noErr {
                listeners.append((addr, block))
            }
        }
    }

    deinit {
        for (a, b) in listeners {
            var addr = a
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, CoreAudioListener.queue, b)
        }
    }

    /// Ist-Zustand neu lesen; veröffentlicht nur Änderungen (Main).
    func refresh() {
        guard let p = probe?() else { return }
        if p.input != input { input = p.input }
        if p.output != output { output = p.output }
    }

    /// Zustand einer Richtung aus der Einheit einer (ggf. laufenden) Engine.
    static func endpoint(unit: AudioUnit?, running: Bool, format: AVAudioFormat?, input: Bool,
                         error: String?) -> Endpoint {
        var e = Endpoint()
        e.running = running
        e.error = error
        if let d = AudioDevices.systemDefault(input: input) {
            e.systemDefaultID = d
            e.systemDefault = AudioDevices.name(d)
        }
        if running, let raw = AudioDevices.current(of: unit) {
            let id = AudioDevices.resolved(raw, input: input)
            e.deviceID = id
            e.device = AudioDevices.name(id)
            e.channels = Int(format?.channelCount ?? 0)
            e.sampleRate = format?.sampleRate ?? 0
        } else if let d = e.systemDefaultID {
            e.channels = AudioDevices.channelCount(d, input: input)
        }
        return e
    }
}

// MARK: - CoreAudioListener (v1.20.435)

/// Zustellung der CoreAudio-Eigenschaftsmeldungen. CoreAudio ruft einen Listener-Block synchron auf seiner Warteschlange
/// auf und wartet aus dem HAL-IO-Thread darauf. Läge der Block auf Main, während Main eine Audio-Einheit freigibt
/// (`AVAudioEngine`-Deinit wartet auf denselben HAL-Thread), stünden beide still. Daher: eigene serielle Warteschlange,
/// die nur asynchron an Main weiterreicht; die Argumente des Blocks werden nicht benutzt (gelten nur während des Aufrufs).
enum CoreAudioListener {
    static let queue = DispatchQueue(label: "fof.coreaudio-listeners")
    static func onMain(_ f: @escaping () -> Void) -> AudioObjectPropertyListenerBlock {
        { _, _ in DispatchQueue.main.async(execute: f) }
    }
}

// MARK: - IOBufferWatch (v1.20.53)

/// Beobachtet die tatsächliche Puffergröße der aktiven Geräte (Ausgang, Eingang). Jede Änderung —
/// auch eine, die das Gerät erst später übernimmt — meldet sie auf Main: Vorlauf und Anzeige
/// folgen so immer dem Istwert, nicht einem Auftrag (Codex R10-02/03: kein Bestätigungsbesitz).
final class IOBufferWatch {
    var onChange: (() -> Void)?
    private var watched: [AudioDeviceID] = []
    private lazy var listener: AudioObjectPropertyListenerBlock = CoreAudioListener.onMain { [weak self] in
        self?.onChange?()
    }
    private static var address = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyBufferFrameSize,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)

    /// Geräte setzen (Main); doppelte zählen einmal.
    func watch(_ ids: [AudioDeviceID?]) {
        var want: [AudioDeviceID] = []
        for case let id? in ids where !want.contains(id) { want.append(id) }
        guard want != watched else { return }
        for id in watched {
            AudioObjectRemovePropertyListenerBlock(id, &Self.address, CoreAudioListener.queue, listener)
        }
        watched = want
        for id in want {
            AudioObjectAddPropertyListenerBlock(id, &Self.address, CoreAudioListener.queue, listener)
        }
    }
    deinit { watch([]) }
}
