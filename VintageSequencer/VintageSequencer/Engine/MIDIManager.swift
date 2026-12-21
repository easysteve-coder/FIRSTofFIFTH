import CoreMIDI
import Foundation
import Combine
import Darwin   // mach_absolute_time()
import Atomics  // ManagedAtomic (N2/RT-4c)

enum ClockMode: String, CaseIterable, Codable {
    case `internal` = "INT"
    case external   = "EXT"
}

// MARK: - MIDIManager

class MIDIManager: ObservableObject {
    private var client:  MIDIClientRef   = 0
    private var outPort: MIDIPortRef     = 0
    private var inPort:  MIDIPortRef     = 0
    private var virtSrc: MIDIEndpointRef = 0
    private var virtDst: MIDIEndpointRef = 0
    /// Keyboard-Eingang (v1.20.23): hört auf alle Quellen, spielt das Instrument der Spur im
    /// Fokus (`LiveKeys`). Getrennt vom Clock-Eingang aus den Einstellungen.
    private var keysPort: MIDIPortRef = 0
    private(set) var keySources: Set<MIDIEndpointRef> = []
    /// Ziel des Live-Spiels; vor `setup()` gesetzt, danach unverändert (Empfangsthread liest).
    var liveKeys: LiveKeys?
    /// Controller lernen (v1.20.453): Main schaltet mit einer Generation scharf (0 = aus), der Empfangsthread legt den
    /// ersten Regler in die Zelle dieser Generation. Zelle: Generation (20 Bit) << 44 | belegt (Bit 43) | Quelle << 11 |
    /// Kanal << 7 | Nummer. Ein Empfänger, der eine alte Generation las, findet ihre leere Zelle nicht mehr vor
    /// (Codex 166-8).
    let controllerCaptureArmed = ManagedAtomic<UInt64>(0)
    /// Hostzeit des Scharfschaltens: ältere Pakete zählen nicht (Codex 168).
    let controllerCaptureSince = ManagedAtomic<UInt64>(0)
    let controllerCapture = ManagedAtomic<UInt64>(0)
    private let capturePedal = ManagedAtomic<Bool>(false)
    private var captureGeneration: UInt64 = 0
    /// Main: Erfassung beginnen (neue Generation) bzw. beenden.
    func armControllerCapture(_ on: Bool, pedal: Bool = false) {
        guard on else { controllerCaptureArmed.store(0, ordering: .releasing); return }
        capturePedal.store(pedal, ordering: .releasing)
        captureGeneration = captureGeneration % 0xFFFFF + 1
        controllerCaptureSince.store(mach_absolute_time(), ordering: .releasing)
        controllerCapture.store(captureGeneration << 44, ordering: .releasing)
        controllerCaptureArmed.store(captureGeneration, ordering: .releasing)
    }
    /// Empfangsthread: Regler in die leere Zelle der Generation `g`, gelesen VOR der Verarbeitung der Ereignisliste
    /// (Codex 167: ein Regler, der vor dem Scharfschalten eintraf, gehört nicht zur neuen Erfassung).
    @inline(__always)
    private func captureController(_ g: UInt64, source: UInt32, channel: UInt8, cc: UInt8) -> Bool {
        guard g != 0 else { return false }
        let v = g << 44 | 1 << 43 | UInt64(source) << 11 | UInt64(channel & 0x0F) << 7 | UInt64(cc & 0x7F)
        return controllerCapture.compareExchange(expected: g << 44, desired: v, ordering: .acquiringAndReleasing).exchanged
    }
    /// Main: erfasster Regler der laufenden Generation (Quelle, Kanal 0 … 15, Nummer), einmal.
    func takeControllerCapture() -> (source: UInt32, channel: Int, cc: Int)? {
        let g = controllerCaptureArmed.load(ordering: .acquiring)
        let v = controllerCapture.load(ordering: .acquiring)
        guard g != 0, v >> 44 == g, v & (1 << 43) != 0,
              controllerCapture.compareExchange(expected: v, desired: g << 44, ordering: .acquiringAndReleasing).exchanged
        else { return nil }
        return (UInt32(truncatingIfNeeded: v >> 11), Int((v >> 7) & 0x0F), Int(v & 0x7F))
    }
    /// Main: nach jedem Abgleich der Keyboard-Quellen (Controller-Zuweisungen lösen ihre Quelle neu auf).
    var onKeySourcesUpdated: (() -> Void)?

    // RT-4c: atomarer Endpoint-Snapshot statt Trylock-Drop. Ein einzelnes
    // 32-Bit-Wort kann nicht zerreißen — Store/Load sind wait-free und
    // schlagen nie fehl. Der RT-Thread sieht immer entweder den alten oder
    // den neuen Endpoint, nie eine künstliche "kein Output"-Contention-0
    // (Ersatz für den bisherigen os_unfair_lock_trylock-Miss-Drop, s. N2).
    private let rtOutputAtomic = ManagedAtomic<MIDIEndpointRef>(0)
    /// Ausgangsport und virtuelle Quelle für den Sendepfad (v1.20.66, Codex R21-01): der Tick liest
    /// sie atomar, der Abbau setzt sie vor dem Entfernen auf 0.
    private let rtPortAtomic = ManagedAtomic<MIDIPortRef>(0)
    private let rtSrcAtomic = ManagedAtomic<MIDIEndpointRef>(0)
    /// Abgebaut: Empfangsblöcke und Sendepfad tun nichts mehr.
    private let closed = ManagedAtomic<Bool>(false)

    @Published var outputs:        [(ref: MIDIEndpointRef, name: String)] = []
    @Published var inputs:         [(ref: MIDIEndpointRef, name: String)] = []
    @Published var selectedOutput: MIDIEndpointRef = 0 {
        didSet {
            // RT-4c: atomarer Store statt Lock/Unlock — läuft auf Main Thread.
            // Nach dem Abbau bleibt der Sendepfad abgeklemmt (R22-03).
            rtOutputAtomic.store(closed.load(ordering: .relaxed) ? 0 : selectedOutput, ordering: .releasing)
            connectKeySources()
        }
    }
    @Published var selectedInput:  MIDIEndpointRef = 0

    // Callbacks — called from the MIDI read thread (clock pulse) or main thread
    /// 0xF8 mit der Host-Zeit des Pakets (CoreMIDI-Empfangszeitstempel; 0 → jetzt). Läuft
    /// direkt auf dem MIDI-Read-Thread.
    var onClockPulse:        ((UInt64) -> Void)?
    /// Externe Transportbefehle (v1.20.0, Transportbesitz): 0xFA/0xFB/0xFC wirken direkt auf
    /// dem MIDI-Read-Thread als Übergang des Transportwerts (RT-Pflicht). true = der Befehl hat
    /// den Zustand geändert; dann folgt `onTransportChanged` auf Main (inhaltslose Nachbereitung).
    var onTransportRT:       ((TransportCore.MIDIEvent) -> Bool)?
    /// Paketzeit eines 0xFA/0xFC, unmittelbar vor `onTransportRT` (MIDI-Thread, RT-sicher; R9d-06, R9f-04).
    var onTransportEdgeRT:   ((UInt64) -> Void)?
    var onTransportChanged:  (() -> Void)?
    var onCC:                ((Int, Int, Int) -> Void)?   // (channel 1-16, ccNumber, value)
    var onNoteOn:            ((Int, Int, Int) -> Void)?   // (channel 1-16, note, velocity)
    /// Learn-Ereignisse des Keyboard-Eingangs (alle Quellen), auf Main (v1.20.37/38).
    var onKeyNote:           ((LearnKeyEvent) -> Void)?
    /// Keyboard-Quellen haben sich geändert (Gerät weg): gehaltene Learn-Tasten verwerfen.
    var onKeySourcesChanged: (() -> Void)?
    let learnListening = ManagedAtomic<Bool>(false)
    /// Learn-Sitzung (v1.20.38, Codex R2-08): Ereignisse tragen sie; Main verwirft ältere.
    let learnGeneration = ManagedAtomic<Int>(0)
    /// Übergabe CoreMIDI-Thread (ein Produzent: der Keyboard-Port) → Main, fester Ring ohne
    /// Allokation je Note; Main wird über eine Dispatch-Quelle geweckt (Codex R2-09).
    let learnRing = LearnKeyRing()
    private var learnWake: DispatchSourceUserDataOr?
    /// C1: Wird aufgerufen (Main-Thread) wenn das aktuell gewählte Output-Device entfernt wird.
    var onOutputDisconnected: (() -> Void)?

    // MARK: - Setup

    func setup() {
        // Modern block-based client — no C-function-pointer, no Unmanaged dance.
        MIDIClientCreateWithBlock("FIRSTofFIFTH" as CFString, &client) { [weak self] _ in
            DispatchQueue.main.async { self?.refreshPorts() }
        }

        MIDIOutputPortCreate(client, "FIRSTofFIFTH Out" as CFString, &outPort)
        rtPortAtomic.store(outPort, ordering: .releasing)

        // Modern block-based input port (macOS 11+, deployment target: 14.6+).
        // Receives UMP-wrapped MIDI 1.0 events via MIDIEventList.
        // kMIDIProtocol_1_0 = 1 — Swift-Bridging-Name variiert je Xcode-Version; rawValue sicher.
        MIDIInputPortCreateWithProtocol(client, "FIRSTofFIFTH In" as CFString, MIDIProtocolID(rawValue: 1)!, &inPort) { [weak self] evtList, _ in
            self?.handleEventList(evtList, virtual: false)
        }

        if liveKeys != nil {
            MIDIInputPortCreateWithProtocol(client, "FIRSTofFIFTH Keys" as CFString, MIDIProtocolID(rawValue: 1)!, &keysPort) { [weak self] evtList, src in
                self?.handleKeys(evtList, source: UInt32(truncatingIfNeeded: UInt(bitPattern: src)))
            }
            let wake = DispatchSource.makeUserDataOrSource(queue: .main)
            wake.setEventHandler { [weak self] in
                guard let self else { return }
                self.learnRing.drain { self.onKeyNote?($0) }
                // Mehr als eine Füllung angefallen: gleich weiter (begrenzte Arbeit je Durchlauf).
                if self.learnRing.hasPending { self.learnWake?.or(data: 1) }
            }
            wake.resume()
            learnWake = wake
        }

        MIDISourceCreate(client, Self.virtualName as CFString, &virtSrc)
        Self.assignStableID(virtSrc, key: "midiVirtualSourceID")
        rtSrcAtomic.store(virtSrc, ordering: .releasing)

        // kMIDIProtocol_1_0 = 1
        MIDIDestinationCreateWithProtocol(client, Self.virtualName as CFString, MIDIProtocolID(rawValue: 1)!, &virtDst) { [weak self] evtList, _ in
            self?.handleEventList(evtList, virtual: true)
        }
        Self.assignStableID(virtDst, key: "midiVirtualDestinationID")

        // Clock-Eingang beim Start: der eigene virtuelle Eingang (wie bisher; R72-01).
        if virtDst != 0 {
            selectedInput = virtDst
            connectedInput = virtDst
            clockFromVirtual.store(true, ordering: .releasing)
        }
        refreshPorts()
    }

    /// Name der virtuellen Anschlüsse, wie ihn Logic & Co. anzeigen (bis v1.20.3: „Vintage Sequencer“).
    static let virtualName = "FIRSTofFIFTH"

    /// Feste CoreMIDI-Kennung je virtuellem Anschluss, damit Hosts (Logic) ihn nach einem
    /// Neustart wiedererkennen (Apple-Empfehlung für virtuelle Endpunkte).
    ///
    /// Gespeichert wird nur eine Kennung, die CoreMIDI tatsächlich angenommen hat (Codex AR-05).
    /// Beim ersten Start: bis zu acht Zufallswerte, der erste angenommene bleibt. Ist die
    /// gespeicherte Kennung belegt (zweite FoF-Instanz oder fremder Endpunkt), bleibt sie
    /// gespeichert — die erste Instanz behält ihre Wiedererkennung —, und dieser Endpunkt
    /// behält die automatisch vergebene Kennung.
    private static func assignStableID(_ endpoint: MIDIEndpointRef, key: String) {
        guard endpoint != 0 else { return }
        let defaults = UserDefaults.standard
        let stored = Int32(truncatingIfNeeded: defaults.integer(forKey: key))
        if stored != 0 {
            let st = MIDIObjectSetIntegerProperty(endpoint, kMIDIPropertyUniqueID, stored)
            if st != noErr {
                NSLog("FIRSTofFIFTH: MIDI-Kennung %d für %@ belegt (Status %d) — automatische Kennung", stored, key, st)
            }
            return
        }
        for _ in 0..<8 {
            let id = Int32.random(in: 1...Int32.max)
            if MIDIObjectSetIntegerProperty(endpoint, kMIDIPropertyUniqueID, id) == noErr {
                defaults.set(Int(id), forKey: key)
                return
            }
        }
    }

    func refreshPorts() {
        guard !closed.load(ordering: .relaxed) else { return }   // eingereihte Mitteilung nach dem Abbau
        // Aktuellen Output merken, bevor die Liste neu aufgebaut wird (C1).
        let prevOutput = selectedOutput

        let nDst = MIDIGetNumberOfDestinations()
        outputs = (0..<nDst).compactMap { i in
            let ep = MIDIGetDestination(i)
            guard ep != virtDst else { return nil }   // eigenen Eingang nicht als Ausgang anbieten
            return endpointName(ep).map { (ref: ep, name: $0) }
        }
        let nSrc = MIDIGetNumberOfSources()
        inputs = (0..<nSrc).compactMap { i in
            let ep = MIDIGetSource(i)
            guard ep != virtSrc else { return nil }   // eigenen Ausgang nicht als Eingang anbieten
            return endpointName(ep).map { (ref: ep, name: $0) }
        }

        // Clock-Eingang (R72-03): verschwindet das gewählte Gerät, wird es getrennt (neue Messung); kehrt es zurück,
        // wird es wieder angeschlossen. Der Wunsch in `selectedInput` bleibt.
        let wantIn = selectedInput
        applyInput(wantIn == 0 || wantIn == virtDst || inputs.contains(where: { $0.ref == wantIn }) ? wantIn : 0)

        // C1: Prüfen ob das gewählte Output-Device noch vorhanden ist.
        // Läuft auf dem Main-Thread (DispatchQueue.main.async im notify-Callback).
        // prevOutput == 0: kein Gerät gewählt — kein Disconnect möglich.
        if prevOutput != 0 && !outputs.contains(where: { $0.ref == prevOutput }) {
            selectedOutput = 0
            onOutputDisconnected?()
        }
        connectKeySources()
    }

    /// Alle Quellen am Keyboard-Eingang, außer der eigenen virtuellen und denen des gewählten
    /// Ausgangsgeräts: ein IAC-Bus als Ausgang käme sonst als Eingang zurück und spielte die
    /// Noten externer Spuren auf dem Instrument im Fokus.
    func connectKeySources() {
        guard keysPort != 0, !closed.load(ordering: .relaxed) else { return }
        var wanted = Set(inputs.map(\.ref).filter { Self.keySourceAllowed($0, output: selectedOutput) })
        let gone = !keySources.subtracting(wanted).isEmpty
        for ep in keySources.subtracting(wanted) { MIDIPortDisconnectSource(keysPort, ep) }
        // Quelle als Verbindungskontext: Learn unterscheidet Geräte (v1.20.38).
        for ep in wanted.subtracting(keySources) {
            if MIDIPortConnectSource(keysPort, ep, UnsafeMutableRawPointer(bitPattern: UInt(ep))) != noErr {
                wanted.remove(ep)     // Beim nächsten Abgleich erneut versuchen.
            }
        }
        keySources = wanted
        if gone { onKeySourcesChanged?() }
        onKeySourcesUpdated?()
    }

    static func keySourceAllowed(_ source: MIDIEndpointRef, output: MIDIEndpointRef) -> Bool {
        guard output != 0 else { return true }
        var a: MIDIEntityRef = 0, b: MIDIEntityRef = 0
        guard MIDIEndpointGetEntity(source, &a) == noErr, MIDIEndpointGetEntity(output, &b) == noErr,
              a != 0 else { return true }
        return a != b
    }

    /// Wirksamer Clock-Eingang (R71-01, R72-01/03, Main): 0, der eigene virtuelle Eingang (`virtualInput`) oder die
    /// tatsächlich am Eingangsport angeschlossene Quelle. Der Picker schreibt `selectedInput` (Wunsch des Nutzers) schon
    /// vor `connectInput`; getrennt wird daher immer diese Quelle, nicht der Wert der Property. Nur ein Eingang gibt
    /// Takt und Start/Stopp: der virtuelle Eingang reicht Systemnachrichten nur weiter, wenn er gewählt ist.
    private var connectedInput: MIDIEndpointRef = 0
    /// Virtueller Eingang als Clock-Quelle gewählt (MIDI-Thread liest).
    private let clockFromVirtual = ManagedAtomic<Bool>(false)
    /// Main: Clock-Eingang gewechselt (neuer Master, R71-02/R72-02) — vor dem Anschluss der neuen Quelle.
    var onInputChanged: (() -> Void)?

    /// Kennung des eigenen virtuellen Eingangs in der Eingangswahl.
    var virtualInput: MIDIEndpointRef { virtDst }

    /// Main: Clock-Eingang wählen (Picker, Tests).
    func connectInput(_ ep: MIDIEndpointRef) {
        guard !closed.load(ordering: .relaxed) else { return }
        if selectedInput != ep { selectedInput = ep }
        applyInput(ep)
    }

    /// Main: wirksamen Clock-Eingang herstellen, ohne den Wunsch zu ändern. Trennt die bisherige Quelle, meldet den
    /// Wechsel (neue Messung) und schließt erst danach die neue an. Ein gescheiterter Anschluss hinterlässt 0, damit
    /// ein späterer Versuch (Picker, Gerät kehrt zurück) erneut anschließt (R72-03).
    private func applyInput(_ ep: MIDIEndpointRef) {
        guard ep != connectedInput else { return }
        if connectedInput != 0, connectedInput != virtDst {
            let st = MIDIPortDisconnectSource(inPort, connectedInput)
            if st != noErr { NSLog("FIRSTofFIFTH: Clock-Eingang trennen: Status %d", st) }
        }
        clockFromVirtual.store(false, ordering: .releasing)
        connectedInput = 0
        onInputChanged?()
        if ep == virtDst, ep != 0 {
            connectedInput = ep
            clockFromVirtual.store(true, ordering: .releasing)
        } else if ep != 0 {
            let st = MIDIPortConnectSource(inPort, ep, nil)
            if st == noErr { connectedInput = ep }
            else { NSLog("FIRSTofFIFTH: Clock-Eingang anschließen: Status %d", st) }
        }
    }

    #if DEBUG
    var _connectedInput: MIDIEndpointRef { connectedInput }
    /// Tests: Systemnachricht so, als käme sie vom virtuellen bzw. vom physischen Eingang.
    func _receiveSystem(_ status: UInt8, time: UInt64, virtual: Bool) {
        handleUMPWord(0x1000_0000 | UInt32(status) << 16, time: time, virtual: virtual)
    }
    #endif

    // MARK: - Send helpers

    /// Sendet MIDI-Bytes mit optionalem Future-Timestamp (Mach absolute time).
    /// Nur für Non-RT-Aufrufe (Transport-Messages, Setup).
    /// timestamp == 0  →  sofort (mach_absolute_time() wird intern gesetzt).
    /// timestamp >  0  →  CoreMIDI liefert das Paket exakt zum angegebenen Zeitpunkt.
    func send(_ bytes: [UInt8], at timestamp: MIDITimeStamp = 0) {
        let bufSize  = 256
        let buf      = UnsafeMutableRawPointer.allocate(
            byteCount: bufSize,
            alignment: MemoryLayout<MIDIPacketList>.alignment)
        defer { buf.deallocate() }

        let pl  = buf.bindMemory(to: MIDIPacketList.self, capacity: 1)
        var pkt = MIDIPacketListInit(pl)
        let ts  = timestamp == 0 ? mach_absolute_time() : timestamp
        pkt = MIDIPacketListAdd(pl, bufSize, pkt, ts, bytes.count, bytes)

        // N2: Snapshot-Prinzip — selectedOutput einmal lesen, ausschließlich `out` verwenden.
        // send() läuft auf dem Main-Thread; selectedOutput wird nur dort geschrieben.
        // Kein Lock nötig — Snapshot verhindert Check/Use auf getrennten Reads.
        let out = closed.load(ordering: .relaxed) ? 0 : selectedOutput
        if out     != 0 { MIDISend(outPort, out, pl) }
        if virtSrc != 0, !closed.load(ordering: .relaxed) { MIDIReceived(virtSrc, pl) }
        #if DEBUG
        _testMainSendObserver?(bytes, ts)
        #endif
    }

    /// RT-sicherer Send-Kern für bis zu 3 MIDI-Bytes.
    /// Vollständig stack-basiert: kein allocate(), kein Array, kein Foundation.
    /// MIDIPacketList (~272 Bytes) liegt auf dem Stack.
    /// Aufrufbar vom Audio-Callback-Thread.
    @inline(__always)
    private func sendRTSafe(_ b0: UInt8, _ b1: UInt8 = 0, _ b2: UInt8 = 0,
                             count: Int, at timestamp: MIDITimeStamp) {
        #if DEBUG
        // Test-Naht am tatsächlichen Sendekern: vor dem Playback gesetzt, danach nur
        // gelesen. Im Release-Build nicht vorhanden.
        _testSendObserver?(b0, b1, b2, count, timestamp)
        #endif
        var bytes   = (b0, b1, b2)                       // 3 Bytes auf dem Stack
        var pktList = MIDIPacketList()                   // ~272 Bytes auf dem Stack
        // RT-4c: atomarer Snapshot statt Trylock — schlägt nie fehl, kein
        // Event wird mehr wegen Lock-Kontention still übersprungen.
        let out     = rtOutputAtomic.load(ordering: .acquiring)
        let src     = rtSrcAtomic.load(ordering: .acquiring)
        let port    = rtPortAtomic.load(ordering: .acquiring)
        withUnsafeMutablePointer(to: &pktList) { listPtr in
            let pkt = MIDIPacketListInit(listPtr)
            withUnsafeBytes(of: &bytes) { raw in
                _ = MIDIPacketListAdd(
                    listPtr,
                    MemoryLayout<MIDIPacketList>.size,
                    pkt,
                    timestamp,
                    count,
                    raw.baseAddress!.assumingMemoryBound(to: UInt8.self))
            }
            if out  != 0, port != 0 { MIDISend(port, out, listPtr) }
            if src  != 0 { MIDIReceived(src, listPtr) }
        }
    }

    #if DEBUG
    /// Beobachter aller über `sendRTSafe` gesendeten Nachrichten (Bytes, Länge, Timestamp).
    /// Nur setzen, solange kein Playback läuft.
    var _testSendObserver: ((UInt8, UInt8, UInt8, Int, MIDITimeStamp) -> Void)?
    /// Beobachter des Main-Sendewegs `send(_:at:)` (Start/Stop/Continue u. a., Codex TI-04).
    var _testMainSendObserver: (([UInt8], MIDITimeStamp) -> Void)?
    /// Zahl der `flushOutput`-Aufrufe (Tests).
    private(set) var _flushCount = 0
    // RT-4c: Test-Fenster auf den atomaren Endpoint-Snapshot — identischer
    // Lesepfad wie sendRTSafe() intern nutzt.
    func _rt4cReadOutputAtomic() -> MIDIEndpointRef { rtOutputAtomic.load(ordering: .acquiring) }
    #endif

    // MARK: Vorhören (Main, v1.20.70, Codex R25-01)
    //
    // Das Off einer Vorhörnote geht an genau den Ausgang, der das On bekam — auch wenn inzwischen
    // ein anderes Gerät oder keins gewählt ist. Die virtuelle Quelle bekommt beides.

    /// Sendet ein Vorhör-On über den gewählten Ausgang; Rückgabe: dieser Ausgang (0 = keiner).
    @discardableResult
    func previewOn(channel: Int, note: Int, velocity: Int) -> MIDIEndpointRef {
        let out = rtOutputAtomic.load(ordering: .acquiring)
        sendDirect(to: out, UInt8(0x90 | (channel - 1) & 0x0F), UInt8(note & 0x7F), UInt8(velocity & 0x7F))
        return out
    }

    /// Vorhör-Off an den Ausgang des Ons.
    func previewOff(channel: Int, note: Int, to out: MIDIEndpointRef) {
        sendDirect(to: out, UInt8(0x80 | (channel - 1) & 0x0F), UInt8(note & 0x7F), 0)
    }

    private func sendDirect(to out: MIDIEndpointRef, _ b0: UInt8, _ b1: UInt8, _ b2: UInt8) {
        #if DEBUG
        _testPreviewObserver?(b0, b1, out)
        #endif
        guard !isClosed else { return }
        var bytes = (b0, b1, b2)
        var pktList = MIDIPacketList()
        let src  = rtSrcAtomic.load(ordering: .acquiring)
        let port = rtPortAtomic.load(ordering: .acquiring)
        withUnsafeMutablePointer(to: &pktList) { listPtr in
            let pkt = MIDIPacketListInit(listPtr)
            withUnsafeBytes(of: &bytes) { raw in
                _ = MIDIPacketListAdd(listPtr, MemoryLayout<MIDIPacketList>.size, pkt, 0, 3,
                                      raw.baseAddress!.assumingMemoryBound(to: UInt8.self))
            }
            if out != 0, port != 0 { MIDISend(port, out, listPtr) }
            if src != 0 { MIDIReceived(src, listPtr) }
        }
    }

    #if DEBUG
    /// Beobachter des Vorhörwegs: Status, Ton, Ziel-Ausgang (vor der Prüfung von Port und Quelle).
    var _testPreviewObserver: ((UInt8, UInt8, MIDIEndpointRef) -> Void)?
    #endif

    /// RT-SAFE: Stack-only, direkter CoreMIDI-Call, keine Allokation.
    /// Aufrufbar vom Audio-Callback-Thread. RT-Audit abgeschlossen: 2026-03-26.
    func noteOn(channel: Int, note: Int, velocity: Int, at timestamp: MIDITimeStamp = 0) {
        sendRTSafe(UInt8(0x90 | (channel - 1) & 0x0F),
                   UInt8(note     & 0x7F),
                   UInt8(velocity & 0x7F),
                   count: 3, at: timestamp)
    }

    /// RT-SAFE: Stack-only, direkter CoreMIDI-Call, keine Allokation.
    /// Aufrufbar vom Audio-Callback-Thread. RT-Audit abgeschlossen: 2026-03-26.
    func noteOff(channel: Int, note: Int, at timestamp: MIDITimeStamp = 0) {
        sendRTSafe(UInt8(0x80 | (channel - 1) & 0x0F),
                   UInt8(note & 0x7F),
                   0,
                   count: 3, at: timestamp)
    }

    /// RT-SAFE: Stack-only, direkter CoreMIDI-Call, keine Allokation.
    /// Aufrufbar vom Audio-Callback-Thread. RT-Audit abgeschlossen: 2026-03-26.
    func cc(channel: Int, number: Int, value: Int, at timestamp: MIDITimeStamp = 0) {
        sendRTSafe(UInt8(0xB0 | (channel - 1) & 0x0F),
                   UInt8(number & 0x7F),
                   UInt8(value  & 0x7F),
                   count: 3, at: timestamp)
    }

    /// RT-SAFE: Stack-only, direkter CoreMIDI-Call, keine Allokation.
    /// 0xF8 = MIDI-Clock-Puls. Aufrufbar vom Audio-Callback-Thread.
    /// RT-Audit abgeschlossen: 2026-03-26.
    func sendClock(at timestamp: MIDITimeStamp) {
        sendRTSafe(0xF8, count: 1, at: timestamp)
    }

    /// RT-SAFE: Sendet MIDI-Start (0xFA) mit Future-Timestamp. Stack-only, keine Allokation.
    ///
    /// Arch-Slice-16b: Ermöglicht es, 0xFA vom Tick-Thread mit demselben
    /// Future-Timestamp wie der erste 0xF8 zu senden — eliminiert den Gap zwischen
    /// 0xFA (vorher: sofort bei play()) und erstem 0xF8 (erst nach Engine-Startup).
    /// Das externe Gerät erhält Start und ersten Clock-Puls gleichzeitig → kein Resync-Ruckeln.
    func sendStartRT(at timestamp: MIDITimeStamp) {
        sendRTSafe(0xFA, count: 1, at: timestamp)
    }

    /// RT-SAFE: MIDI-Stop (0xFC) mit Future-Timestamp — Songende aus dem Tick (v1.16.1).
    func sendStopRT(at timestamp: MIDITimeStamp) {
        sendRTSafe(0xFC, count: 1, at: timestamp)
    }

    /// Löscht alle noch ausstehenden Future-Timestamp-Events aus der CoreMIDI-Queue.
    /// Muss beim Stop aufgerufen werden, damit geplante Note-Offs nicht nach dem
    /// Stoppen noch feuern.
    func flushOutput() {
        // N2: Snapshot-Prinzip — einmal lesen, ausschließlich `out` verwenden.
        let out = selectedOutput
        if out != 0 { MIDIFlushOutput(out) }
        #if DEBUG
        _flushCount += 1
        #endif
        // Grenze: Ereignisse, die über die virtuelle Quelle (`MIDIReceived`) schon an Empfänger
        // ausgeliefert sind, lassen sich nicht zurückholen (offenes Gate, ENGINEERING
        // „Transportbesitz“).
    }

    func allNotesOff(channel: Int) { cc(channel: channel, number: 123, value: 0) }
    /// Non-RT-Wrapper (kein Timestamp). Für Kompatibilität erhalten.
    /// RT-Pfad: sendClock(at:) verwenden.
    func clock()      { sendClock(at: mach_absolute_time()) }
    func start()      { send([0xFA]) }
    func stop()       { send([0xFC]) }
    func `continue`() { send([0xFB]) }

    // MARK: - Receive

    /// Entry point for both the input port and virtual destination receive blocks.
    /// Called on CoreMIDI's internal read thread — must not block or allocate.
    private func handleEventList(_ evList: UnsafePointer<MIDIEventList>, virtual: Bool) {
        guard !closed.load(ordering: .acquiring) else { return }
        Self.forEachWord(evList) { word, time in handleUMPWord(word, time: time, virtual: virtual) }
    }

    /// Keyboard-Eingang: Kanalnachrichten (MIDI 1.0) an `LiveKeys`, alles andere fällt weg.
    func handleKeys(_ evList: UnsafePointer<MIDIEventList>, source: UInt32) {
        guard !closed.load(ordering: .acquiring), let keys = liveKeys else { return }
        let learn = learnListening.load(ordering: .relaxed)
        let gen = learnGeneration.load(ordering: .relaxed)
        let capture = controllerCaptureArmed.load(ordering: .acquiring)
        let pedal = capture != 0 && capturePedal.load(ordering: .acquiring)
        let captureSince = controllerCaptureSince.load(ordering: .acquiring)
        var queued = false
        Self.forEachWord(evList) { word, time in
            guard (word >> 28) & 0x0F == 0x2 else { return }
            let status = UInt8((word >> 16) & 0xFF), d1 = UInt8((word >> 8) & 0x7F), d2 = UInt8(word & 0x7F)
            keys.receive(status, d1, d2, source: source, time: time)
            // Controller lernen (v1.20.453): der erste Regler nach dem Scharfschalten.
            if status & 0xF0 == 0xB0, d1 < 120, time >= captureSince, !pedal || d2 >= 96 {
                if captureController(capture, source: source, channel: status, cc: d1), pedal {
                    keys.controls.markLearnedPress(source: source, channel: status & 0x0F, cc: d1, generation: UInt32(capture))
                }
            }
            // Learn (v1.20.37): bisher nur über den gewählten MIDI-Eingang — das Keyboard spielte,
            // lernte aber nichts, wenn es nicht genau dieser Eingang war.
            guard learn else { return }
            let kind = status & 0xF0
            let ev: LearnKeyEvent.Kind
            if kind == 0x90 && d2 > 0 { ev = .on }
            else if kind == 0x80 || kind == 0x90 { ev = .off }
            else if kind == 0xB0 && (d1 == 120 || d1 == 123) { ev = .panic }
            else { return }
            learnRing.push(LearnKeyEvent(kind: ev, source: source, channel: Int(status & 0x0F),
                                         note: Int(d1), velocity: Int(d2), generation: gen))
            queued = true
        }
        if queued { learnWake?.or(data: 1) }
    }

    /// Läuft über alle UMP-Wörter der Liste (ohne Heap).
    @inline(__always)
    private static func forEachWord(_ evList: UnsafePointer<MIDIEventList>, _ body: (UInt32, UInt64) -> Void) {
        let numPackets = Int(evList.pointee.numPackets)
        guard numPackets > 0 else { return }

        // Navigate to the first MIDIEventPacket via raw pointer arithmetic.
        // MIDIEventList layout: [protocol: Int32 (4)][numPackets: UInt32 (4)][packet[0]...]
        // Offset = 8 bytes; MIDIEventPacket is 8-byte aligned (starts with UInt64 timeStamp). ✓
        let headerStride = MemoryLayout<MIDIProtocolID>.size + MemoryLayout<UInt32>.size
        var pktPtr = UnsafeRawPointer(evList)
            .advanced(by: headerStride)
            .assumingMemoryBound(to: MIDIEventPacket.self)

        for i in 0..<numPackets {
            let stamp = pktPtr.pointee.timeStamp
            let packetTime = stamp != 0 ? stamp : mach_absolute_time()
            let wordCount = min(Int(pktPtr.pointee.wordCount), 64)   // clamp: guard against corrupt data
            for w in 0..<wordCount {
                // Read each UMP word inline — no heap allocation.
                let word: UInt32 = withUnsafeBytes(of: pktPtr.pointee.words) {
                    $0.load(fromByteOffset: w * 4, as: UInt32.self)
                }
                body(word, packetTime)
            }
            // Do not advance past the last packet (undefined memory beyond list end).
            if i < numPackets - 1 {
                pktPtr = UnsafePointer(MIDIEventPacketNext(pktPtr))
            }
        }
    }

    /// Parses one Universal MIDI Packet (UMP) word and dispatches to the appropriate callback.
    /// MIDI 1.0 protocol: all channel voice and real-time messages are single-word packets.
    private func handleUMPWord(_ word: UInt32, time: UInt64, virtual: Bool) {
        // UMP message type occupies the top 4 bits.
        let msgType = UInt8((word >> 28) & 0x0F)

        switch msgType {
        case 0x1:   // System Real-Time / System Common — 1 word
            // Takt und Start/Stopp nur vom gewählten Clock-Eingang (R72-01); der physische Port ist nur an ihn
            // angeschlossen, der virtuelle Eingang empfängt immer und reicht sie nur weiter, wenn er gewählt ist.
            if virtual, !clockFromVirtual.load(ordering: .acquiring) { return }
            let status = UInt8((word >> 16) & 0xFF)
            switch status {
            case 0xF8: onClockPulse?(time)   // direkt — Zeitbezug ist der Paketzeitstempel
            case 0xFA, 0xFB, 0xFC:
                let e: TransportCore.MIDIEvent = status == 0xFA ? .start : status == 0xFB ? .cont : .stop
                if e != .cont { onTransportEdgeRT?(time) }      // Zeit vor dem Übergang (R9f-04)
                if onTransportRT?(e) == true {
                    DispatchQueue.main.async { [weak self] in guard let self, !self.isClosed else { return }; self.onTransportChanged?() }
                }
            default:   break   // SysEx common, MTC, SPP, etc. — not used, silently ignored
            }

        case 0x2:   // MIDI 1.0 Channel Voice — 1 word
            let status = UInt8((word >> 16) & 0xFF)
            let data1  = UInt8((word >>  8) & 0x7F)
            let data2  = UInt8( word        & 0x7F)

            switch status {
            case 0x90...0x9F:   // Note On
                guard data2 > 0 else { break }   // velocity 0 = Note Off — not handled here
                let ch   = Int(status & 0x0F) + 1
                let note = Int(data1)
                let vel  = Int(data2)
                DispatchQueue.main.async { [weak self] in guard let self, !self.isClosed else { return }; self.onNoteOn?(ch, note, vel) }

            case 0xB0...0xBF:   // Control Change
                let ch  = Int(status & 0x0F) + 1
                let num = Int(data1)
                let val = Int(data2)
                DispatchQueue.main.async { [weak self] in guard let self, !self.isClosed else { return }; self.onCC?(ch, num, val) }

            default: break   // Note Off, Poly AT, Program Change, etc. — silently ignored
            }

        default:
            break   // MIDI 2.0 extended types (0x4+), SysEx 8 (0x5), etc. — silently ignored
        }
    }

    // MARK: - Cleanup

    /// Anschlüsse beim Abbau schließen (v1.20.27): sonst liefert CoreMIDI weiter an einen
    /// Empfänger ohne Engine.
    deinit { cleanup() }

    var isClosed: Bool { closed.load(ordering: .relaxed) }
    #if DEBUG
    var _closed: Bool { isClosed }
    #endif

    func cleanup() {
        // Einmalig (auch bei zweitem Aufruf aus `deinit`).
        guard !closed.exchange(true, ordering: .acquiringAndReleasing) else { return }
        // Zuerst den Sendepfad abklemmen; Empfangsblöcke sehen `closed` und tun nichts mehr.
        rtPortAtomic.store(0, ordering: .releasing)
        rtSrcAtomic.store(0, ordering: .releasing)
        rtOutputAtomic.store(0, ordering: .releasing)
        // Felder bleiben stehen (der Empfangsblock liest `learnWake` ohne Sperre); der Weckruf wird
        // erst nach den Eingängen beendet (R21-01).
        let refs = (virtSrc, virtDst, outPort, keysPort, inPort, client)
        let wake = learnWake
        let dispose = {
            if refs.3 != 0 { MIDIPortDispose(refs.3) }
            if refs.4 != 0 { MIDIPortDispose(refs.4) }
            if refs.1 != 0 { MIDIEndpointDispose(refs.1) }
            wake?.cancel()
            if refs.0 != 0 { MIDIEndpointDispose(refs.0) }
            if refs.2 != 0 { MIDIPortDispose(refs.2) }
            if refs.5 != 0 { MIDIClientDispose(refs.5) }
        }
        // Der letzte Verweis kann im Empfangsblock enden (`self?` hält kurz fest): dann dort nie
        // abbauen — CoreMIDI hält beim Zustellen dieselbe Sperre wie beim Entfernen (Verklemmung
        // mit Main, v1.20.65). Auf Main nachholen.
        if Thread.isMainThread { dispose() } else { DispatchQueue.main.async(execute: dispose) }
    }

    // MARK: - Private

    private func endpointName(_ ep: MIDIEndpointRef) -> String? {
        var prop: Unmanaged<CFString>?
        MIDIObjectGetStringProperty(ep, kMIDIPropertyDisplayName, &prop)
        return prop?.takeRetainedValue() as String?
    }
}

// MARK: - Learn-Ereignisse (v1.20.38/39)

struct LearnKeyEvent: Equatable {
    /// `abort`: nur vom Ring selbst (Überlauf) — beendet die Sitzung, unabhängig von der Generation.
    enum Kind: UInt8 { case on, off, panic, abort }
    var kind: Kind
    var source: UInt32
    var channel: Int
    var note: Int
    var velocity: Int
    var generation: Int
}

/// Begrenzte Übergabe der Learn-Ereignisse an Main (v1.20.39, Codex R3-04/R3-10). Mehrere
/// Produzenten erlaubt (CoreMIDI sichert keine Serialisierung der Lese-Callbacks über mehrere
/// Quellen eines Ports zu), ein Konsument (Main). Gebundene MPMC-Warteschlange nach Vyukov: je
/// Platz eine Sequenznummer, Produzenten reservieren per CAS, kein Lock, keine Allokation.
/// Voll: das Ereignis fällt weg und `overflowed` wird gesetzt; der nächste Abruf verwirft alles
/// Anstehende und liefert genau ein `abort` (keine halbe Folge aus der abgebrochenen Sitzung).
final class LearnKeyRing {
    static let capacity = 256                       // Zweierpotenz
    private let seq = UnsafeMutablePointer<UnsafeAtomic<Int>>.allocate(capacity: LearnKeyRing.capacity)
    private let payload = UnsafeMutablePointer<UInt64>.allocate(capacity: LearnKeyRing.capacity)
    private let sources = UnsafeMutablePointer<UInt32>.allocate(capacity: LearnKeyRing.capacity)
    private let head = UnsafeAtomic<Int>.create(0)  // Produzenten
    private var tail = 0                            // nur Main
    let overflowed = ManagedAtomic<Bool>(false)

    init() {
        for i in 0..<Self.capacity { (seq + i).initialize(to: .create(i)) }
        payload.initialize(repeating: 0, count: Self.capacity)
        sources.initialize(repeating: 0, count: Self.capacity)
    }
    deinit {
        for i in 0..<Self.capacity { seq[i].destroy() }
        seq.deallocate(); payload.deallocate(); sources.deallocate(); head.destroy()
    }

    /// RT-sicher, mehrere Produzenten.
    func push(_ e: LearnKeyEvent) {
        let packed = UInt64(e.kind.rawValue) | UInt64(e.channel & 0xF) << 8 | UInt64(e.note & 0x7F) << 12
            | UInt64(e.velocity & 0x7F) << 19 | UInt64(UInt32(truncatingIfNeeded: e.generation)) << 32
        var pos = head.load(ordering: .relaxed)
        while true {
            let slot = pos & (Self.capacity - 1)
            let s = seq[slot].load(ordering: .acquiring)
            if s == pos {
                let (ok, cur) = head.weakCompareExchange(expected: pos, desired: pos + 1, ordering: .relaxed)
                if ok {
                    payload[slot] = packed; sources[slot] = e.source
                    seq[slot].store(pos + 1, ordering: .releasing)
                    return
                }
                pos = cur
            } else if s < pos {
                overflowed.store(true, ordering: .releasing); return      // voll
            } else {
                pos = head.load(ordering: .relaxed)
            }
        }
    }

    private func pop() -> LearnKeyEvent? {
        let slot = tail & (Self.capacity - 1)
        guard seq[slot].load(ordering: .acquiring) == tail + 1 else { return nil }
        let p = payload[slot], src = sources[slot]
        seq[slot].store(tail + Self.capacity, ordering: .releasing)
        tail += 1
        return LearnKeyEvent(kind: LearnKeyEvent.Kind(rawValue: UInt8(p & 0xFF)) ?? .off, source: src,
                             channel: Int((p >> 8) & 0xF), note: Int((p >> 12) & 0x7F),
                             velocity: Int((p >> 19) & 0x7F), generation: Int(Int32(truncatingIfNeeded: p >> 32)))
    }

    var hasPending: Bool {
        overflowed.load(ordering: .relaxed) || seq[tail & (Self.capacity - 1)].load(ordering: .acquiring) == tail + 1
    }

    /// Main. Begrenzt auf eine Ringfüllung je Aufruf.
    func drain(_ body: (LearnKeyEvent) -> Void) {
        if overflowed.exchange(false, ordering: .acquiring) {
            while pop() != nil {}
            body(LearnKeyEvent(kind: .abort, source: 0, channel: 0, note: 0, velocity: 0, generation: 0))
            return
        }
        for _ in 0..<Self.capacity {
            guard let e = pop() else { return }
            body(e)
        }
    }
}
