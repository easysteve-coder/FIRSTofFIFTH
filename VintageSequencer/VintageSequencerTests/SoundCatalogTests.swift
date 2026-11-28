import Testing
import Atomics
import Foundation
import AudioToolbox
@testable import VintageSequencer

// MARK: - Klangkatalog (v1.20.75): SysEx-Zustellung, Katalog lesen und suchen, Rezeptschlüssel "sound"

struct SysExDeliveryTests {
    static let packet: [UInt8] = [0xF0, 0x00, 0x20, 0x33, 0x01, 0x10, 0xF7, 0xF0, 0x7F, 0x01, 0xF7]

    @Test func packetsMustBeCompleteMessages() {
        #expect(AUEventQueue.isSysExPacket(Self.packet))
        #expect(!AUEventQueue.isSysExPacket([]))
        #expect(!AUEventQueue.isSysExPacket([0xF0, 0x01]))                 // ohne Ende
        #expect(!AUEventQueue.isSysExPacket([0xF0, 0x90, 0xF7]))           // Statusbyte innen
        #expect(!AUEventQueue.isSysExPacket([0xF0, 0xF0, 0xF7]))           // verschachtelt
        #expect(!AUEventQueue.isSysExPacket([0xF0, 0x01, 0xF7, 0x01, 0xF0, 0xF7]))   // Daten zwischen Nachrichten
    }

    @Test func offerIsDeliveredOnceAsSeparateMessages() throws {
        let q = AUEventQueue()
        #expect(q.offerSysEx(Self.packet) == nil)                          // kein Instrument aktiv
        q.setActive(true)
        let t = try #require(q.offerSysEx(Self.packet))
        let t2 = try #require(q.offerSysEx(Self.packet))                   // vorgemerkt
        #expect(q.offerSysEx(Self.packet) == nil)                          // nur eins vorgemerkt
        #expect(q.sysExState(t) == .pending && q.sysExState(t2) == .pending)
        var sent: [[UInt8]] = []
        q.deliverSysEx { p, n in sent.append(Array(UnsafeBufferPointer(start: p, count: n))) }
        #expect(sent == [Array(Self.packet[0..<7]), Array(Self.packet[7...])])
        #expect(q.sysExState(t) == .delivered)
        #expect(q.sysExState(t) == .idle, "Ausgang einmal gemeldet")
        q.deliverSysEx { p, n in sent.append(Array(UnsafeBufferPointer(start: p, count: n))) }
        #expect(sent.count == 4 && q.sysExState(t2) == .delivered)
        q.deliverSysEx { _, _ in Issue.record("dritte Zustellung") }
    }

    @Test func aNewOccupancyDropsTheOffer() throws {
        let q = AUEventQueue()
        q.setActive(true)
        let t = try #require(q.offerSysEx(Self.packet))
        q.beginOccupancy()                                                 // Instrument getauscht
        q.deliverSysEx { _, _ in Issue.record("an die neue Belegung zugestellt") }
        #expect(q.sysExState(t) == .dropped)
    }

    /// R29w-03: ein auslaufender Empfänger (Belegung A) nimmt ein Paket für B weder ab noch
    /// quittiert er es — auch wenn B erst nach seiner Bindungsprüfung erscheint; B stellt genau einmal zu.
    @Test func aBoundReceiverLeavesThePacketOfTheNextOccupancy() throws {
        let q = AUEventQueue()
        q.setActive(true)
        let a = q.occupancyEpoch
        q.beginOccupancy()
        let t = try #require(q.offerSysEx(Self.packet))
        q.deliverSysEx(bound: a) { _, _ in Issue.record("A sendet nach dem Wechsel") }
        #expect(q.sysExState(t) == .pending)
        let q2 = AUEventQueue()
        q2.setActive(true)
        let a2 = q2.occupancyEpoch
        var t2: UInt64?
        q2._afterSysExBoundCheck = { q2._afterSysExBoundCheck = nil; q2.beginOccupancy(); t2 = q2.offerSysEx(Self.packet) }
        q2.deliverSysEx(bound: a2) { _, _ in Issue.record("A sendet im Wechsel") }
        let tb = try #require(t2)
        #expect(q2.sysExState(tb) == .pending)
        var sent = 0
        q2.deliverSysEx(bound: q2.occupancyEpoch) { _, _ in sent += 1 }
        #expect(sent == 2 && q2.sysExState(tb) == .delivered)
    }

    /// R29x-01: A steht beim Wechsel noch aus — das Paket von B wird angenommen (A zurückgezogen)
    /// und kommt genau einmal an; A meldet „verworfen“.
    @Test func switchWithAPendingPacketDeliversTheNewOneOnce() throws {
        let q = AUEventQueue()
        q.setActive(true)
        let ta = try #require(q.offerSysEx(Self.packet))
        q.invalidate(); let b = q.beginOccupancy()
        let tb = try #require(q.offerSysEx(Self.packet), "B nicht blockiert")
        #expect(q.sysExState(ta) == .dropped)
        var sent = 0
        q.deliverSysEx(bound: b) { _, _ in sent += 1 }
        q.deliverSysEx(bound: b) { _, _ in sent += 1 }
        #expect(sent == 2 && q.sysExState(tb) == .delivered)
    }

    /// R29x-01: A fragt verspätet nach bzw. läuft in seine Frist — weder quittiert noch zieht es B
    /// zurück; B kommt an und meldet sich bei seinem eigenen Auftrag.
    @Test func aLatePollOrDeadlineOfAOnlyTouchesA() throws {
        // A erledigt, B danach angeboten, A fragt erst dann.
        let q = AUEventQueue()
        q.setActive(true)
        let ta = try #require(q.offerSysEx(Self.packet))
        q.deliverSysEx { _, _ in }
        let tb = try #require(q.offerSysEx(Self.packet))
        #expect(q.sysExState(ta) == .delivered)
        #expect(q.withdrawSysEx(ta) == .idle, "Frist von A berührt B nicht")
        #expect(q.sysExState(tb) == .pending)
        var sent = 0
        q.deliverSysEx { _, _ in sent += 1 }
        #expect(sent == 2 && q.sysExState(tb) == .delivered)
        // A steht aus, B ist vorgemerkt; Frist von A zieht nur A zurück.
        let q2 = AUEventQueue()
        q2.setActive(true)
        let a2 = try #require(q2.offerSysEx(Self.packet))
        let b2 = try #require(q2.offerSysEx(Self.packet))
        #expect(q2.withdrawSysEx(a2) == .dropped)
        #expect(q2.sysExState(b2) == .pending)
        var sent2 = 0
        q2.deliverSysEx { _, _ in sent2 += 1 }
        #expect(sent2 == 2 && q2.sysExState(b2) == .delivered)
    }

    /// R29y-01: abgelegtes A und vorgemerktes B, dann Entwertung — beide fallen aus; ein danach
    /// angenommener Auftrag kommt an.
    @Test func aQueuedPacketDoesNotSurviveAnInvalidation() throws {
        let q = AUEventQueue()
        q.setActive(true)
        let ta = try #require(q.offerSysEx(Self.packet))
        let tb = try #require(q.offerSysEx(Self.packet))
        q.invalidate()
        q.deliverSysEx { _, _ in Issue.record("A nach der Entwertung") }
        q.deliverSysEx { _, _ in Issue.record("B nach der Entwertung") }
        #expect(q.sysExState(ta) == .dropped && q.sysExState(tb) == .dropped)
        let tc = try #require(q.offerSysEx(Self.packet))
        var sent = 0
        q.deliverSysEx { _, _ in sent += 1 }
        #expect(sent == 2 && q.sysExState(tc) == .delivered)
    }

    /// R29y-02: A ist schon vom Render-Durchlauf übernommen, eine zweite A-Vormerkung wartet — das
    /// Angebot für B nach dem Wechsel wird trotzdem angenommen und kommt an.
    @Test func anOldQueuedPacketDoesNotBlockTheNewInstrument() throws {
        let q = AUEventQueue()
        q.setActive(true)
        let a1 = try #require(q.offerSysEx(Self.packet))
        let a2 = try #require(q.offerSysEx(Self.packet))
        var tb: UInt64?
        q._afterSysExTaken = {
            q._afterSysExTaken = nil
            q.invalidate(); q.beginOccupancy()
            tb = q.offerSysEx(Self.packet)
        }
        q.deliverSysEx { _, _ in Issue.record("A nach dem Wechsel") }
        let b = try #require(tb, "B abgelehnt")
        #expect(q.sysExState(a1) == .dropped && q.sysExState(a2) == .dropped)
        var sent = 0
        q.deliverSysEx(bound: q.occupancyEpoch) { _, _ in sent += 1 }
        #expect(sent == 2 && q.sysExState(b) == .delivered)
    }

    /// R29y-03: überlappender Empfänger direkt nach dem Abholen des Angebots durch den alten — der
    /// zweite Aufruf wird abgewiesen; der erste zugelassene B-Block bekommt das Paket vor seiner Note.
    @Test func sysExAndMIDIShareTheConsumerEntry() throws {
        let q = AUEventQueue()
        q.setActive(true)
        let a = q.occupancyEpoch
        var tb: UInt64?
        var log: [String] = []
        q._afterSysExBoundCheck = {
            q._afterSysExBoundCheck = nil
            q.invalidate(); q.beginOccupancy()
            tb = q.offerSysEx(Self.packet)
            q.pushFromMain(0x90, 60, 100)
        }
        q._afterSysExTaken = {
            q._afterSysExTaken = nil
            q.render(bound: q.occupancyEpoch, hostStart: 0, hostValid: true, frames: 512, ticksPerFrame: 10,
                     sysEx: { _, _ in log.append("überlappt sx") }, emit: { _, _ in log.append("überlappt note") },
                     emitParameter: { _, _, _ in })
        }
        q.render(bound: a, hostStart: 0, hostValid: true, frames: 512, ticksPerFrame: 10,
                 sysEx: { _, _ in log.append("A sx") }, emit: { _, _ in log.append("A note") }, emitParameter: { _, _, _ in })
        #expect(log.isEmpty && q.consumerOverlaps.load(ordering: .relaxed) == 1, "\(log)")
        let b = try #require(tb)
        q.render(bound: q.occupancyEpoch, hostStart: 0, hostValid: true, frames: 512, ticksPerFrame: 10,
                 sysEx: { _, _ in log.append("sx") }, emit: { _, _ in log.append("note") }, emitParameter: { _, _, _ in })
        #expect(log == ["sx", "sx", "note"], "\(log)")
        #expect(q.sysExState(b) == .delivered)
    }

    /// R29y-04: jeder angenommene Auftrag behält seinen Ergebnisplatz — bei vollem Rückmeldespeicher
    /// wird nicht angenommen, statt ein Ergebnis still zu verwerfen.
    @Test func resultSlotsAreReservedPerTicket() throws {
        let q = AUEventQueue()
        q.setActive(true)
        var tickets: [UInt64] = []
        for _ in 0..<AUEventQueue.maxSysExTickets {
            tickets.append(try #require(q.offerSysEx(Self.packet)))
            q.deliverSysEx { _, _ in }
        }
        #expect(q.offerSysEx(Self.packet) == nil, "voll: nicht angenommen")
        #expect(q.sysExState(tickets[0]) == .delivered, "erstes Ergebnis noch da")
        #expect(q.offerSysEx(Self.packet) != nil, "Platz wieder frei")
        for t in tickets.dropFirst() { #expect(q.sysExState(t) == .delivered) }
    }

    /// R29z-01: A ist zugestellt, B nur vorgemerkt — der Rückzug von B lässt es nie beim
    /// Render-Durchlauf erscheinen; A behält seinen Ausgang.
    @Test func withdrawingAQueuedPacketNeverPublishesIt() throws {
        let q = AUEventQueue()
        q.setActive(true)
        let ta = try #require(q.offerSysEx(Self.packet))
        let tb = try #require(q.offerSysEx(Self.packet))
        var sent = 0
        q.deliverSysEx { _, _ in sent += 1 }                               // nur A
        #expect(sent == 2)
        let published = q._sysExPublished
        #expect(q.withdrawSysEx(tb) == .dropped)
        #expect(q._sysExPublished == published, "B während des Rückzugs veröffentlicht")
        q.deliverSysEx { _, _ in Issue.record("zurückgezogenes B zugestellt") }
        #expect(q.sysExState(ta) == .delivered && q.sysExState(tb) == .idle)
    }

    /// R29z-02: Arbeitsgrenze je Paket — 128 Nachrichten werden angenommen, 129 nicht; Bytes bis 32 KB.
    @Test func packetsAreLimitedPerBlock() {
        let one: [UInt8] = [0xF0, 0x01, 0xF7]
        #expect(AUEventQueue.isSysExPacket(Array(repeating: one, count: AUEventQueue.maxSysExMessages).flatMap { $0 }))
        #expect(!AUEventQueue.isSysExPacket(Array(repeating: one, count: AUEventQueue.maxSysExMessages + 1).flatMap { $0 }))
        let big = [UInt8(0xF0)] + Array(repeating: UInt8(0x01), count: AUEventQueue.maxSysExBytes - 2) + [0xF7]
        #expect(AUEventQueue.isSysExPacket(big))
        // Nur die Länge ändert sich: ein Datenbyte mehr vor dem abschließenden F7.
        let tooBig = [UInt8(0xF0)] + Array(repeating: UInt8(0x01), count: AUEventQueue.maxSysExBytes - 1) + [0xF7]
        #expect(tooBig.count == AUEventQueue.maxSysExBytes + 1 && !AUEventQueue.isSysExPacket(tooBig))
    }

    @Test func anUntakenOfferCanBeWithdrawn() throws {
        let q = AUEventQueue()
        q.setActive(true)
        let t = try #require(q.offerSysEx(Self.packet))
        #expect(q.withdrawSysEx(t) == .dropped)
        q.deliverSysEx { _, _ in Issue.record("zurückgezogenes Paket zugestellt") }
        #expect(q.sysExState(t) == .idle)
        #expect(q.offerSysEx(Self.packet) != nil)
    }
}

/// Katalogordner auf Zeit mit drei Klängen und Abdrücken.
func makeCatalog() throws -> (SoundCatalog, URL) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fof-catalog-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("klaenge/Osirus"), withIntermediateDirectories: true)
    let lines = [
        #"{"synth":"Osirus","name":"Deep Bass","gruppe":["Bass"],"eigenschaften":["dunkel","mono"],"quelle":"a.mid","bank":1,"programm":3,"au":"1-2-3","laden":"klaenge/Osirus/Deep Bass.syx"}"#,
        #"{"synth":"Osirus","name":"Glass Pad","gruppe":["Pad"],"eigenschaften":["hell","breit","aggressiv"],"quelle":"b.mid","au":"1-2-3","laden":"../evil.syx"}"#,
        #"{"synth":"Surge XT","name":"Wobble Bass","gruppe":["Bass"],"eigenschaften":[],"quelle":"Basses","au":"4-5-6","laden":null}"#,
        "kein json",
    ]
    try lines.joined(separator: "\n").write(to: dir.appendingPathComponent("katalog.jsonl"), atomically: true, encoding: .utf8)
    try #"{"eigenschaften":{"aggressiv":["aggressiv","angry"],"komplex":["complex"]},"gruppen":{"Pad":["teppich"]}}"#
        .write(to: dir.appendingPathComponent("begriffe.json"), atomically: true, encoding: .utf8)
    try Data(SysExDeliveryTests.packet).write(to: dir.appendingPathComponent("klaenge/Osirus/Deep Bass.syx"))
    // NumPy v1, '<f4', 3 × 2: Deep Bass ≈ Wobble Bass, Glass Pad senkrecht dazu.
    var header = "{'descr': '<f4', 'fortran_order': False, 'shape': (3, 2), }"
    while (10 + header.utf8.count + 1) % 64 != 0 { header += " " }
    header += "\n"
    var npy = Data([0x93] + Array("NUMPY".utf8) + [1, 0, UInt8(header.utf8.count & 0xFF), UInt8(header.utf8.count >> 8)])
    npy += Data(header.utf8)
    for v: Float in [1, 0, 0, 1, 0.9, 0.1] { withUnsafeBytes(of: v.bitPattern.littleEndian) { npy += Data($0) } }
    try npy.write(to: dir.appendingPathComponent("abdruecke.npy"))
    let c = SoundCatalog(folder: dir)
    c._loadNow()
    return (c, dir)
}

struct SoundCatalogTests {
    @Test func readsEntriesAndSkipsBrokenLines() throws {
        let (c, dir) = try makeCatalog()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(c.exists && c.sounds.count == 3 && c.hasPrints)
        #expect(c.sounds[0].isLoadable && c.sounds[0].bank == 1 && c.sounds[0].program == 3)
        #expect(c.sounds[1].loadPath == nil)                               // Pfad aus dem Ordner heraus abgelehnt
        #expect(!c.sounds[2].isLoadable)                                   // nur suchbar
        #expect(c.loadData(for: c.sounds[0]) == Data(SysExDeliveryTests.packet))
    }

    @Test func groupsSynthsTraitsAndNamesNarrowTheSearch() throws {
        let (c, dir) = try makeCatalog()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(c.search("Bass").map(\.name) == ["Deep Bass", "Wobble Bass"])
        #expect(c.search("dunkler Bass").map(\.name) == ["Deep Bass", "Wobble Bass"])   // die dunkle zuerst
        #expect(c.search("bass surge").map(\.name) == ["Wobble Bass"])
        #expect(c.search("glass").map(\.name) == ["Glass Pad"])
        #expect(c.search("Fläche").map(\.name) == ["Glass Pad"])
        #expect(c.search("", synth: "Osirus").count == 2)
        #expect(c.search("bass", loadableOnly: true).map(\.name) == ["Deep Bass"])
        #expect(c.search("zzzz").isEmpty)
    }

    @Test func wordsFromTheCatalogAndTyposAreUnderstood() throws {
        let (c, dir) = try makeCatalog()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(c.search("angry").map(\.name) == ["Glass Pad"])                // Wort aus begriffe.json
        #expect(c.search("agressiv").map(\.name) == ["Glass Pad"])             // ein Buchstabe fehlt
        #expect(c.search("aggresive").map(\.name) == ["Glass Pad"])            // zwei Vertipper bei langen Wörtern
        #expect(c.search("Teppich").map(\.name) == ["Glass Pad"])              // Gruppe aus begriffe.json
        #expect(c.search("Wobbel").map(\.name) == ["Wobble Bass"])             // Name mit Vertipper
        #expect(c.search("Bsas").map(\.name) == ["Deep Bass", "Wobble Bass"])  // vertauschte Buchstaben
        #expect(c.search("pad xyz").map(\.name) == ["Glass Pad"])
        #expect(SoundCatalog.distance("komplex", "kmoplex", limit: 2) == 1)
        #expect(SoundCatalog.distance("abc", "xyz", limit: 1) == nil)
    }

    @Test func similarSoundsFollowThePrints() throws {
        let (c, dir) = try makeCatalog()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(c.similar(to: c.sounds[0]).map(\.name) == ["Wobble Bass", "Glass Pad"])
        #expect(c.similar(to: c.sounds[0], synth: "Osirus").map(\.name) == ["Glass Pad"])
    }

    @Test func assistantPicksOnlyLoadableSoundsOfInstalledPlugins() throws {
        let (c, dir) = try makeCatalog()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(c.assistantPicks(for: "ein dunkler Bass", installedKeys: ["1-2-3"]).map(\.name) == ["Deep Bass"])
        #expect(c.assistantPicks(for: "ein dunkler Bass", installedKeys: []).isEmpty)
        #expect(c.assistantPicks(for: "mach einen Track", installedKeys: ["1-2-3"]).isEmpty)
    }

    @Test func missingFolderMeansNoCatalog() {
        let c = SoundCatalog(folder: URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)"))
        c._loadNow()
        #expect(!c.exists && !c.isAvailable && c.search("bass").isEmpty)
    }
}

@MainActor struct CatalogRecipeTests {
    static let synth = PluginRef(description: AudioComponentDescription(componentType: 0x61756d75, componentSubType: 0x53796e31,
                                                                       componentManufacturer: 0x41636d65, componentFlags: 0, componentFlagsMask: 0),
                                 name: "Synth One")
    static let other = PluginRef(description: AudioComponentDescription(componentType: 0x61756d75, componentSubType: 0x53796e32,
                                                                       componentManufacturer: 0x41636d65, componentFlags: 0, componentFlagsMask: 0),
                                 name: "Synth Two")

    func context() -> AssistantContext {
        var c = AssistantContext()
        c.installed = [.init(label: "Acme: Synth One", ref: Self.synth), .init(label: "Acme: Synth Two", ref: Self.other)]
        c.freeChannels = 2
        let sound = CatalogSound(id: 0, synth: "One", name: "Deep Bass", groups: ["Bass"], traits: ["dunkel"], categories: [],
                                 source: "a.mid", bank: nil, program: nil, componentKey: Self.synth.componentKey,
                                 loadPath: "klaenge/One/Deep Bass.syx", searchName: "deep bass", searchSource: "a.mid")
        c.catalog = [.init(sound: sound, data: Data(SysExDeliveryTests.packet))]
        return c
    }

    func recipe(_ instrument: String) -> String {
        #"{"version":1,"tempo":120,"instruments":["# + instrument
            + #"],"patterns":[{"tracks":[{"name":"B","type":"notes","output":"Bass","steps":4,"hits":"x..."}]}]}"#
    }

    @Test func soundFromTheCatalogCarriesItsPacket() throws {
        let json = recipe(#"{"channel":"Bass","plugin":"Acme: Synth One","sound":"Deep Bass","parameters":{"Cutoff":0.5}}"#)
        guard case .success(let c) = RecipeCompiler.compile(Data(json.utf8), context: context(), target: .newProject) else {
            Issue.record("abgelehnt"); return
        }
        let plan = try #require(c.instruments.first)
        #expect(plan.sound.catalogName == "Deep Bass" && plan.sound.sysex == Data(SysExDeliveryTests.packet))
        #expect(plan.sound.parameters.count == 1 && plan.sound.preset == nil && !plan.sound.isEmpty)
        #expect(AssistantPreview(c, context: context()).instruments.first?.sound == "Deep Bass")
    }

    @Test func wrongPluginUnknownSoundAndPresetTogetherAreRefused() {
        func problems(_ instrument: String) -> String {
            if case .failure(let p) = RecipeCompiler.compile(Data(recipe(instrument).utf8), context: context(), target: .newProject) {
                return p.lines.joined(separator: "\n")
            }
            return ""
        }
        #expect(problems(#"{"channel":"Bass","plugin":"Acme: Synth Two","sound":"Deep Bass"}"#)
            .contains("\"Deep Bass\" is a sound of \"Acme: Synth One\""))
        #expect(problems(#"{"channel":"Bass","plugin":"Acme: Synth One","sound":"Nope"}"#)
            .contains("\"Nope\" is not one of the catalog sounds listed"))
        #expect(problems(#"{"channel":"Bass","plugin":"Acme: Synth One","preset":"X","sound":"Deep Bass"}"#)
            .contains("use either \"preset\" or \"sound\""))
    }

    @Test func requestListsTheCatalogSoundsWithTheirPlugin() throws {
        guard case .success(let text) = ProjectAssistant.request(wish: "dunkler Bass", context: context(), target: .newProject) else {
            Issue.record("keine Anfrage"); return
        }
        #expect(text.contains("\"Deep Bass\" — plugin Acme: Synth One (Bass, dunkel)"))
        guard case .success(let plain) = ProjectAssistant.request(wish: "dunkler Bass", context: AssistantContext(), target: .newProject) else {
            Issue.record("keine Anfrage"); return
        }
        #expect(!plain.contains("sound catalog that fit"))
        #expect(!plain.contains("Notes from the user"))
        var noted = context()
        noted.notes = "  Krummbeat is no drum machine.  "
        guard case .success(let withNotes) = ProjectAssistant.request(wish: "Beat", context: noted, target: .newProject) else {
            Issue.record("keine Anfrage"); return
        }
        #expect(withNotes.contains("Notes from the user about the instruments and sounds (follow them):\nKrummbeat is no drum machine."))
    }
}
