import Foundation

// MARK: - Export als DAWproject (v1.20.217)
//
// Stephan: „können wir auch Cubase Import-/Export implementieren?“ — `.cpr` ist nicht offengelegt; Cubase (ab 14),
// Bitwig und Studio One lesen das offene Austauschformat DAWproject (Bitwig, MIT-Lizenz): ein Zip mit `project.xml`,
// `metadata.xml` und den Plug-in-Zuständen. Der Export nimmt dieselben Noten wie der Logic-Export (`LogicExport`,
// also genau das, was der Tick spielen würde) und schreibt:
//   - Tempo und Taktart, Taktartwechsel und Abschnitte als Marker;
//   - je Instrumentenkanal eine Notenspur mit Instrument und Effekten (AU, Zustand als `.aupreset`), Fader,
//     Panorama, Stumm; Spuren auf externes MIDI je Zeile eine eigene Notenspur ohne Gerät;
//   - CC-Spuren als Controller-Kurven im Clip;
//   - Hüllkurven (v1.20.255): Lautstärke, Panorama und Plug-in-Regler als Automation der Spur (`Points` mit Ziel
//     auf den Parameter des Kanals bzw. Geräts). Sends fehlen mit den Bussen.
// Cubase lädt keine AU-Plug-ins: dort kommen Noten, Spuren und Mischung an, die Geräte erscheinen als fehlend.
// Audio-Loops und lineare Audiospuren gehören nicht zu diesem ersten Schritt (Logic-Export bzw. später).

struct DAWProjectExport {

    struct Device { var name: String; var ref: PluginRef; var role: String }
    /// Hüllkurve einer Spur in Vierteln (Song-Lage / 24); Werte in der Einheit des Ziels.
    struct Envelope {
        enum Target: Equatable {
            case volume                     // linear 0 … 2
            case pan                        // −1 … 1
            case parameter(device: Int, address: UInt64, name: String)      // normiert 0 … 1
        }
        var target: Target
        var points: [(beat: Double, value: Double, hold: Bool)]
        /// Wert ohne Automation (Plug-in-Regler: Handwert), für die Parameterangabe am Gerät; nil = unbekannt
        /// (R30-06: dann ohne `value`, kein scheinbar bewusster Reglerwert).
        var rest: Double? = nil
    }
    struct TrackOut {
        var busID: UUID? = nil
        var outputBus: UUID? = nil
        var name: String
        var devices: [Device] = []
        var volume: Double = 1, pan: Double = 0, muted = false, solo = false
        var notes: [LogicExport.Note] = []
        var controls: [LogicExport.Control] = []
        var color: String? = nil
        var envelopes: [Envelope] = []
    }

    var title: String
    var appVersion: String
    var bpm: Double
    /// Taktart, wenn kein Abschnitt Inhalt hat (10a-13).
    var meter: TimeSignature = .common
    var masterVolume: Double = 1
    var sections: [LogicExport.Section]
    var endTick: Int
    var tracks: [TrackOut]
    /// Tempowechsel (Etappe 8a); leer oder ein Eintrag = festes Tempo `bpm`.
    var tempos: [LogicExport.Tempo] = []
    /// Eigene Listen (Z2a-4); nil = aus `sections` abgeleitet (bisheriger Weg).
    var markers: [LogicExport.Marker]? = nil
    var meterChanges: [LogicExport.MeterChange]? = nil

    private var markerList: [LogicExport.Marker] { markers ?? sections.map { .init(tick: $0.tick, name: $0.name) } }
    private var meterList: [LogicExport.MeterChange] {
        if let meterChanges { return meterChanges }
        var out: [LogicExport.MeterChange] = []
        for s in sections where out.last?.meter != s.meter { out.append(.init(tick: s.tick, meter: s.meter)) }
        return out
    }

    static let ppq = Double(LogicExport.ppq)

    // MARK: XML

    static func esc(_ s: String) -> String {
        // Je Unicode-Skalar (10a-09): „&“ mit Kombinationszeichen bleibt geschützt; in XML 1.0 verbotene Zeichen fallen weg.
        var o = String.UnicodeScalarView()
        for c in s.unicodeScalars {
            switch c {
            case "&": o.append(contentsOf: "&amp;".unicodeScalars)
            case "<": o.append(contentsOf: "&lt;".unicodeScalars)
            case ">": o.append(contentsOf: "&gt;".unicodeScalars)
            case "\"": o.append(contentsOf: "&quot;".unicodeScalars)
            case "'": o.append(contentsOf: "&apos;".unicodeScalars)
            default:
                let v = c.value
                guard v == 0x9 || v == 0xA || v == 0xD || (0x20...0xD7FF).contains(v)
                        || (0xE000...0xFFFD).contains(v) || (0x10000...0x10FFFF).contains(v) else { continue }
                o.append(c)
            }
        }
        return String(o)
    }
    static func num(_ v: Double) -> String { String(format: "%.6f", v) }
    static func fourCC(_ v: UInt32) -> String {
        let b = [24, 16, 8, 0].map { UInt8((v >> UInt32($0)) & 0xFF) }
        let s = String(bytes: b, encoding: .macOSRoman) ?? ""
        return s.count == 4 && b.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) ? s : String(format: "%08X", v)
    }
    static func deviceID(_ r: PluginRef) -> String {
        "\(fourCC(r.type)):\(fourCC(r.subType)):\(fourCC(r.manufacturer))"
    }

    /// `project.xml` und die Zustandsdateien (Pfad im Zip → Inhalt).
    func build() -> (project: String, metadata: String, files: [String: Data]) {
        var nextID = 0
        func id() -> String { defer { nextID += 1 }; return "id\(nextID)" }
        var files: [String: Data] = [:]
        var x = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<Project version=\"1.0\">\n"
        x += "  <Application name=\"FIRSTofFIFTH\" version=\"\(Self.esc(appVersion))\"/>\n"
        let meter = meterList.first?.meter ?? self.meter
        x += "  <Transport>\n"
        let tempoID = id()
        x += "    <Tempo id=\"\(tempoID)\" name=\"Tempo\" unit=\"bpm\" min=\"20\" max=\"666\" value=\"\(Self.num(tempos.first?.bpm ?? bpm))\"/>\n"
        let tsID = id()
        x += "    <TimeSignature id=\"\(tsID)\" name=\"Time Signature\" numerator=\"\(meter.numerator)\" denominator=\"\(meter.denominator)\"/>\n"
        x += "  </Transport>\n"

        let masterID = id()
        var structure = ""
        var lanes = ""
        var buses: [UUID: String] = [:]
        for t in tracks { if let bus = t.busID { buses[bus] = id() } }
        for t in tracks {
            let trackID = id(), channelID = t.busID.flatMap { buses[$0] } ?? id()
            let destination = t.outputBus.flatMap { buses[$0] } ?? masterID
            let content = t.busID == nil ? "notes" : "audio"
            let role = t.busID == nil ? "regular" : "effect"
            structure += "    <Track id=\"\(trackID)\" name=\"\(Self.esc(t.name))\" contentType=\"\(content)\" loaded=\"true\""
                + (t.color.map { " color=\"\($0)\"" } ?? "") + ">\n"
            structure += "      <Channel id=\"\(channelID)\" role=\"\(role)\" audioChannels=\"2\" destination=\"\(destination)\""
                + (t.solo ? " solo=\"true\"" : "") + ">\n"
            // Ziele der Hüllkurven: Parameter-IDs je Kanalwert bzw. Geräteregler.
            var targetIDs: [Int: String] = [:]          // Index in `t.envelopes` → Parameter-ID
            if !t.devices.isEmpty {
                structure += "        <Devices>\n"
                for (di, d) in t.devices.enumerated() {
                    structure += "        <AuPlugin id=\"\(id())\" name=\"\(Self.esc(d.name))\" deviceName=\"\(Self.esc(d.ref.name))\""
                        + " deviceID=\"\(Self.esc(Self.deviceID(d.ref)))\" deviceRole=\"\(d.role)\" loaded=\"true\">\n"
                    // Automatisierte Regler dieses Geräts (Schema: Parameters vor Enabled und State).
                    let mine = t.envelopes.enumerated().filter {
                        if case .parameter(let dev, _, _) = $0.element.target { return dev == di }; return false
                    }
                    if !mine.isEmpty {
                        structure += "          <Parameters>\n"
                        for (ei, e) in mine {
                            guard case .parameter(_, let address, let name) = e.target else { continue }
                            let pid = id()
                            targetIDs[ei] = pid
                            // `parameterID` ist im Schema ein vorzeichenbehaftetes 32-Bit-int (R30-04): größere AU-Adressen
                            // ohne Kennung (Kurve bleibt am Namen), nie abgeschnitten oder umgedeutet.
                            let pidAttr = address <= UInt64(Int32.max) ? " parameterID=\"\(address)\"" : ""
                            structure += "            <RealParameter id=\"\(pid)\" name=\"\(Self.esc(name))\"\(pidAttr)"
                                + " unit=\"normalized\" min=\"0\" max=\"1\""
                                + (e.rest.map { " value=\"\(Self.num($0))\"" } ?? "") + "/>\n"
                        }
                        structure += "          </Parameters>\n"
                    }
                    structure += "          <Enabled id=\"\(id())\" name=\"On/Off\" value=\"\(d.ref.bypassed ? "false" : "true")\"/>\n"
                    if let p = LogicExport.aupreset(d.ref.state) {
                        let path = "plugins/\(UUID().uuidString).aupreset"
                        files[path] = p
                        structure += "          <State path=\"\(path)\"/>\n"
                    }
                    structure += "        </AuPlugin>\n"
                }
                structure += "        </Devices>\n"
            }
            structure += "        <Mute id=\"\(id())\" name=\"Mute\" value=\"\(t.muted)\"/>\n"
            let panID = id(), volID = id()
            structure += "        <Pan id=\"\(panID)\" name=\"Pan\" unit=\"normalized\" min=\"0\" max=\"1\" value=\"\(Self.num((t.pan + 1) / 2))\"/>\n"
            structure += "        <Volume id=\"\(volID)\" name=\"Volume\" unit=\"linear\" min=\"0\" max=\"2\" value=\"\(Self.num(t.volume))\"/>\n"
            structure += "      </Channel>\n    </Track>\n"
            for (ei, e) in t.envelopes.enumerated() {
                if e.target == .volume { targetIDs[ei] = volID }
                if e.target == .pan { targetIDs[ei] = panID }
            }
            let automation = t.envelopes.enumerated().filter { targetIDs[$0.offset] != nil && !$0.element.points.isEmpty }

            guard !t.notes.isEmpty || !t.controls.isEmpty || !automation.isEmpty else { continue }
            lanes += "      <Lanes id=\"\(id())\" track=\"\(trackID)\">\n"
            // Hüllkurven der Spur (Ziel: Kanalwert bzw. Geräteregler).
            for (ei, e) in automation {
                let unit: String
                switch e.target { case .volume: unit = "linear"; default: unit = "normalized" }
                lanes += "        <Points id=\"\(id())\" unit=\"\(unit)\">\n"
                lanes += "          <Target parameter=\"\(targetIDs[ei] ?? "")\"/>\n"
                // FoF hält den ersten Kurvenwert ab Songbeginn (R30 Zeitbasis): ausdrücklicher Startpunkt.
                var pts = e.points
                if let f = pts.first, f.beat > 0 { pts.insert((beat: 0, value: f.value, hold: true), at: 0) }
                for p in pts {
                    let v: Double
                    switch e.target {
                    case .volume: v = max(0, min(2, p.value))
                    case .pan: v = (max(-1, min(1, p.value)) + 1) / 2
                    case .parameter: v = max(0, min(1, p.value))
                    }
                    lanes += "          <RealPoint time=\"\(Self.num(p.beat))\" value=\"\(Self.num(v))\" interpolation=\"\(p.hold ? "hold" : "linear")\"/>\n"
                }
                lanes += "        </Points>\n"
            }
            guard !t.notes.isEmpty || !t.controls.isEmpty else { lanes += "      </Lanes>\n"; continue }
            let end = max(t.notes.map { $0.tick + $0.length }.max() ?? 0, t.controls.map(\.tick).max() ?? 0, endTick)
            let dur = Double(end) / Self.ppq
            lanes += "        <Clips id=\"\(id())\">\n"
            lanes += "          <Clip time=\"0.0\" duration=\"\(Self.num(dur))\" playStart=\"0.0\" name=\"\(Self.esc(t.name))\">\n"
            lanes += "            <Lanes id=\"\(id())\">\n"
            if !t.notes.isEmpty {
                lanes += "              <Notes id=\"\(id())\">\n"
                for n in t.notes.sorted(by: { ($0.tick, $0.pitch) < ($1.tick, $1.pitch) }) {
                    let v = Double(max(1, min(127, n.velocity))) / 127
                    lanes += "                <Note time=\"\(Self.num(Double(n.tick) / Self.ppq))\" duration=\"\(Self.num(Double(max(1, n.length)) / Self.ppq))\""
                        + " channel=\"\(max(0, min(15, n.channel - 1)))\" key=\"\(max(0, min(127, n.pitch)))\" vel=\"\(Self.num(v))\"/>\n"
                }
                lanes += "              </Notes>\n"
            }
            // CC-Spuren: je Controller und Kanal eine Kurve.
            let groups = Dictionary(grouping: t.controls, by: { "\($0.number):\($0.channel)" })
            for key in groups.keys.sorted() {
                guard let first = groups[key]?.first else { continue }
                lanes += "              <Points id=\"\(id())\" unit=\"normalized\">\n"
                lanes += "                <Target expression=\"channelController\" controller=\"\(first.number)\" channel=\"\(max(0, min(15, first.channel - 1)))\"/>\n"
                for c in (groups[key] ?? []).sorted(by: { $0.tick < $1.tick }) {
                    lanes += "                <RealPoint time=\"\(Self.num(Double(c.tick) / Self.ppq))\" value=\"\(Self.num(Double(max(0, min(127, c.value))) / 127))\" interpolation=\"hold\"/>\n"
                }
                lanes += "              </Points>\n"
            }
            lanes += "            </Lanes>\n          </Clip>\n        </Clips>\n      </Lanes>\n"
        }
        structure += "    <Track id=\"\(id())\" name=\"Master\" contentType=\"audio notes\" loaded=\"true\">\n"
        structure += "      <Channel id=\"\(masterID)\" role=\"master\" audioChannels=\"2\">\n"
        structure += "        <Volume id=\"\(id())\" name=\"Volume\" unit=\"linear\" min=\"0\" max=\"2\" value=\"\(Self.num(masterVolume))\"/>\n"
        structure += "      </Channel>\n    </Track>\n"

        x += "  <Structure>\n" + structure + "  </Structure>\n"
        x += "  <Arrangement id=\"\(id())\">\n"
        // Reihenfolge nach Schema: Lanes, Markers, TempoAutomation, TimeSignatureAutomation.
        x += "    <Lanes id=\"\(id())\" timeUnit=\"beats\">\n" + lanes + "    </Lanes>\n"
        if !markerList.isEmpty {
            x += "    <Markers id=\"\(id())\">\n"
            for s in markerList {
                x += "      <Marker time=\"\(Self.num(Double(s.tick) / Self.ppq))\" name=\"\(Self.esc(s.name))\"/>\n"
            }
            x += "    </Markers>\n"
        }
        // Tempowechsel als Treppe (hold) auf den Tempo-Parameter, wie die Taktarten (Schema: vor TimeSignatureAutomation).
        if tempos.count > 1 {
            x += "    <TempoAutomation id=\"\(id())\" unit=\"bpm\" timeUnit=\"beats\">\n"
                + "      <Target parameter=\"\(tempoID)\"/>\n"
            for t in tempos {
                x += "      <RealPoint time=\"\(Self.num(Double(t.tick) / Self.ppq))\" value=\"\(Self.num(t.bpm))\" interpolation=\"hold\"/>\n"
            }
            x += "    </TempoAutomation>\n"
        }
        var meters = ""
        for s in meterList {
            meters += "      <TimeSignaturePoint time=\"\(Self.num(Double(s.tick) / Self.ppq))\" numerator=\"\(s.meter.numerator)\" denominator=\"\(s.meter.denominator)\"/>\n"
        }
        if meterList.count > 1 {
            x += "    <TimeSignatureAutomation id=\"\(id())\" timeUnit=\"beats\">\n"
                + "      <Target parameter=\"\(tsID)\"/>\n" + meters + "    </TimeSignatureAutomation>\n"
        }
        x += "  </Arrangement>\n</Project>\n"

        let meta = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<MetaData>\n  <Title>\(Self.esc(title))</Title>\n"
            + "  <Comment>FIRSTofFIFTH \(Self.esc(appVersion))</Comment>\n</MetaData>\n"
        return (x, meta, files)
    }

    /// Schreibt das Zip nach `url` (Inhalt im Wurzelverzeichnis, wie DAWproject es verlangt).
    func write(to url: URL) throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("fof-dawproject-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        let (project, metadata, files) = build()
        try Data(project.utf8).write(to: tmp.appendingPathComponent("project.xml"))
        try Data(metadata.utf8).write(to: tmp.appendingPathComponent("metadata.xml"))
        for (path, data) in files {
            let f = tmp.appendingPathComponent(path)
            try fm.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: f)
        }
        // Erst neben dem Ziel fertig schreiben, dann ersetzen (10a-01): ein Fehler lässt eine vorhandene Datei stehen.
        let part = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).part")
        defer { try? fm.removeItem(at: part) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-c", "-k", "--norsrc", tmp.path, part.path]
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw NSError(domain: "DAWproject", code: Int(p.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: "zip (\(p.terminationStatus))"])
        }
        if fm.fileExists(atPath: url.path) { _ = try fm.replaceItemAt(url, withItemAt: part) }
        else { try fm.moveItem(at: part, to: url) }
    }
}
