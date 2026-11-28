import Testing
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

    @Test func offerIsDeliveredOnceAsSeparateMessages() {
        let q = AUEventQueue()
        #expect(!q.offerSysEx(Self.packet))                                // kein Instrument aktiv
        q.setActive(true)
        #expect(q.offerSysEx(Self.packet))
        #expect(!q.offerSysEx(Self.packet))                                // eins zur Zeit
        #expect(q.sysExState() == .pending)
        var sent: [[UInt8]] = []
        q.deliverSysEx { p, n in sent.append(Array(UnsafeBufferPointer(start: p, count: n))) }
        q.deliverSysEx { _, _ in Issue.record("zweite Zustellung") }
        #expect(sent == [Array(Self.packet[0..<7]), Array(Self.packet[7...])])
        #expect(q.sysExState() == .delivered)
        #expect(q.sysExState() == .idle)
        #expect(q.offerSysEx(Self.packet))                                 // danach wieder frei
    }

    @Test func aNewOccupancyDropsTheOffer() {
        let q = AUEventQueue()
        q.setActive(true)
        #expect(q.offerSysEx(Self.packet))
        q.beginOccupancy()                                                 // Instrument getauscht
        q.deliverSysEx { _, _ in Issue.record("an die neue Belegung zugestellt") }
        #expect(q.sysExState() == .dropped)
    }

    @Test func anUntakenOfferCanBeWithdrawn() {
        let q = AUEventQueue()
        q.setActive(true)
        #expect(q.offerSysEx(Self.packet))
        #expect(q.withdrawSysEx() == .dropped)
        q.deliverSysEx { _, _ in Issue.record("zurückgezogenes Paket zugestellt") }
        #expect(q.sysExState() == .idle)
        #expect(q.offerSysEx(Self.packet))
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
