import Foundation
import Combine
import Accelerate

// MARK: - Klangkatalog (v1.20.75)
//
// Ein optionaler Ordner mit allen Klängen der Synths des Nutzers, erzeugt außerhalb von FoF
// (`werkzeuge/build.py` im Katalogordner). FoF liest ihn, sucht darin und lädt einen Klang über
// das SysEx-Paket aus `laden` in Part 1 des Plug-ins. Fehlt der Ordner, gibt es keinen Katalog,
// sonst ändert sich nichts.
//
// Format (`katalog.jsonl`, eine Zeile je Klang): synth, name, gruppe [String], eigenschaften
// [String], kategorie [String], quelle, bank, programm, au ("type-subType-manufacturer" wie
// `PluginRef.componentKey`), laden (Pfad relativ zum Ordner, nil = nur suchbar), gemessen.
// Optional `abdruecke.npy`: float32 [Zeilen × 512], gleiche Reihenfolge, für „ähnliche Klänge“.
// Optional `begriffe.json`: {"eigenschaften": {Eigenschaft: [Suchwörter]}, "gruppen": {Gruppe: [Suchwörter]}}
// ergänzt die eingebauten Suchwörter (v1.20.76).
// Lesen im Hintergrund, Suche auf Main (≤ 13 000 Einträge, ohne Allokation je Eintrag).

struct CatalogSound: Identifiable, Equatable, Sendable {
    /// Zeile im Katalog.
    let id: Int
    let synth: String
    let name: String
    let groups: [String]
    let traits: [String]
    let categories: [String]
    let source: String
    let bank: Int?
    let program: Int?
    let componentKey: String?
    /// SysEx-Paket relativ zum Katalogordner; nil = in FoF nicht ladbar.
    let loadPath: String?
    /// Gefaltet (klein, ohne Akzente) für die Suche; Wörter des Namens für die Vertippertoleranz.
    let searchName: String
    let searchSource: String
    var nameTokens: [String] = []

    var isLoadable: Bool { loadPath != nil && componentKey != nil }
}

final class SoundCatalog: ObservableObject {
    static let shared = SoundCatalog()

    /// Standardort: `~/Documents/FoF Klangkatalog`.
    static var defaultFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/FoF Klangkatalog", isDirectory: true)
    }

    /// Gelesener Katalog, unveränderlich: Suchen dürfen ihn im Hintergrund benutzen.
    @Published private(set) var index = CatalogIndex.empty
    @Published private(set) var isLoaded = false
    let folder: URL
    private var loading = false

    var sounds: [CatalogSound] { index.sounds }
    var hasPrints: Bool { index.width > 0 }
    var vocabulary: Vocabulary { index.vocabulary }

    init(folder: URL = SoundCatalog.defaultFolder) {
        self.folder = folder
        exists = FileManager.default.fileExists(atPath: folder.appendingPathComponent("katalog.jsonl").path)
    }

    /// Katalogdatei beim Start vorhanden (einmal geprüft): Menüeinträge erscheinen nur dann.
    let exists: Bool

    var isAvailable: Bool { !sounds.isEmpty }
    var synths: [String] { Array(Set(sounds.map(\.synth))).sorted() }

    /// Main: einmal im Hintergrund lesen (folgende Aufrufe tun nichts). `force` liest neu.
    func load(force: Bool = false, done: (() -> Void)? = nil) {
        guard force || (!isLoaded && !loading) else { done?(); return }
        loading = true
        let folder = folder
        DispatchQueue.global(qos: .utility).async {
            let parsed = Self.read(folder)
            DispatchQueue.main.async {
                self.index = parsed
                self.isLoaded = true; self.loading = false
                done?()
            }
        }
    }

    #if DEBUG
    /// Tests: synchron lesen.
    func _loadNow() {
        index = Self.read(folder); isLoaded = true
    }
    #endif

    // MARK: Lesen

    static let maxLineBytes = 64 * 1024
    static let maxSounds = 200_000

    static func read(_ folder: URL) -> CatalogIndex {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("katalog.jsonl")) else { return .empty }
        var out: [CatalogSound] = []
        for line in data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true) {
            guard out.count < maxSounds, line.count <= maxLineBytes,
                  let o = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                  let synth = o["synth"] as? String, let name = o["name"] as? String else { continue }
            let strings: (String) -> [String] = { (o[$0] as? [Any])?.compactMap { $0 as? String } ?? [] }
            let load = (o["laden"] as? String).flatMap { isSafeRelative($0) ? $0 : nil }
            let source = o["quelle"] as? String ?? ""
            let folded = fold(name)
            out.append(CatalogSound(id: out.count, synth: synth, name: name.trimmingCharacters(in: .whitespaces),
                                    groups: strings("gruppe"), traits: strings("eigenschaften"),
                                    categories: strings("kategorie"), source: source,
                                    bank: (o["bank"] as? NSNumber)?.intValue, program: (o["programm"] as? NSNumber)?.intValue,
                                    componentKey: o["au"] as? String, loadPath: load,
                                    searchName: folded, searchSource: fold(source), nameTokens: tokens(folded)))
        }
        let (p, w) = readPrints(folder.appendingPathComponent("abdruecke.npy"), rows: out.count)
        var vocab = Vocabulary.builtIn
        if let d = try? Data(contentsOf: folder.appendingPathComponent("begriffe.json")), d.count <= 1 << 20,
           let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
            vocab.add(traits: o["eigenschaften"] as? [String: Any], groups: o["gruppen"] as? [String: Any])
        }
        return CatalogIndex(sounds: out, prints: p, width: w, vocabulary: vocab)
    }

    /// Wörter eines gefalteten Textes (Buchstaben und Ziffern, ab drei Zeichen).
    static func tokens(_ folded: String) -> [String] {
        folded.split { !($0.isLetter || $0.isNumber) }.map(String.init).filter { $0.count >= 3 }
    }

    /// Nur Pfade im Ordner: relativ, ohne „..“.
    static func isSafeRelative(_ p: String) -> Bool {
        !p.isEmpty && !p.hasPrefix("/") && !p.split(separator: "/").contains("..")
    }

    /// NumPy-Datei (Version 1/2, '<f4', C-Ordnung, 2 Dimensionen) mit genau `rows` Zeilen.
    static func readPrints(_ url: URL, rows: Int) -> ([Float], Int) {
        guard rows > 0, let d = try? Data(contentsOf: url, options: .mappedIfSafe), d.count > 12,
              d.prefix(6) == Data([0x93] + Array("NUMPY".utf8)) else { return ([], 0) }
        let major = d[d.startIndex + 6]
        let headerLen: Int, start: Int
        if major == 1 { headerLen = Int(d[d.startIndex + 8]) | Int(d[d.startIndex + 9]) << 8; start = 10 }
        else { headerLen = (8...11).reduce(0) { $0 | Int(d[d.startIndex + $1]) << (8 * ($1 - 8)) }; start = 12 }
        guard start + headerLen <= d.count,
              let header = String(data: d.subdata(in: start..<start + headerLen), encoding: .ascii),
              header.contains("'<f4'"), header.contains("'fortran_order': False"),
              let open = header.range(of: "'shape': ("), let close = header[open.upperBound...].firstIndex(of: ")") else { return ([], 0) }
        let dims = header[open.upperBound..<close].split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard dims.count == 2, dims[0] == rows, dims[1] > 0, dims[1] <= 4096 else { return ([], 0) }
        let count = dims[0] * dims[1], offset = start + headerLen
        guard d.count - offset >= count * 4 else { return ([], 0) }
        var out = [Float](repeating: 0, count: count)
        _ = out.withUnsafeMutableBytes { d.copyBytes(to: $0, from: (d.startIndex + offset)..<(d.startIndex + offset + count * 4)) }
        return (out, dims[1])
    }

    /// SysEx-Paket eines Klangs (Main oder Hintergrund); nil, wenn die Datei fehlt oder kein
    /// gültiges Paket ist.
    func loadData(for sound: CatalogSound) -> Data? {
        guard let p = sound.loadPath, Self.isSafeRelative(p),
              let d = try? Data(contentsOf: folder.appendingPathComponent(p)),
              AUEventQueue.isSysExPacket([UInt8](d)) else { return nil }
        return d
    }

    // MARK: Suche

    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Suchwörter (gefaltet) → Synth, Gruppe oder Eigenschaft.
    struct Vocabulary: Equatable, Sendable {
        var synths: [String: [String]]
        var groups: [String: String]
        var traits: [String: String]

        static let synthWords: [String: [String]] = [
            "osirus": ["Osirus"], "ostirus": ["OsTIrus"], "ti": ["OsTIrus"], "virus": ["Osirus", "OsTIrus"],
            "vavra": ["Vavra"], "microq": ["Vavra"], "xenia": ["Xenia"], "xt": ["Xenia"],
            "je8086": ["JE8086"], "je-8086": ["JE8086"], "jp8000": ["JE8086"], "surge": ["Surge XT"], "odin": ["Odin 2"],
        ]
        static let groupWords: [String: String] = [
            "lead": "Lead", "leads": "Lead", "bass": "Bass", "basses": "Bass", "basse": "Bass", "pad": "Pad", "pads": "Pad",
            "flache": "Pad", "flachen": "Pad", "atmo": "Atmosphäre", "atmosphare": "Atmosphäre", "atmosphere": "Atmosphäre",
            "ambient": "Atmosphäre", "drone": "Atmosphäre", "arp": "Arp/Sequenz", "arpeggio": "Arp/Sequenz",
            "arpeggiator": "Arp/Sequenz", "sequenz": "Arp/Sequenz", "sequence": "Arp/Sequenz", "seq": "Arp/Sequenz",
            "fx": "Effekt", "effekt": "Effekt", "effect": "Effekt", "sfx": "Effekt", "drums": "Drums", "drum": "Drums",
            "perc": "Drums", "percussion": "Drums", "schlagzeug": "Drums", "pluck": "Pluck", "plucks": "Pluck",
            "keys": "Keys", "piano": "Keys", "klavier": "Keys", "epiano": "Keys", "orgel": "Orgel", "organ": "Orgel",
            "streicher": "Streicher", "strings": "Streicher", "string": "Streicher", "blaser": "Bläser", "brass": "Bläser",
            "stimme": "Stimme", "vocal": "Stimme", "voice": "Stimme", "chor": "Stimme", "choir": "Stimme",
            "vocoder": "Stimme", "glocke": "Glocke", "glocken": "Glocke", "bell": "Glocke", "bells": "Glocke",
        ]
        static let traitWords: [String: String] = [
            "hell": "hell", "helle": "hell", "heller": "hell", "helles": "hell", "bright": "hell",
            "hellem": "hell", "hellen": "hell",
            "dunkel": "dunkel", "dunkle": "dunkel", "dunkler": "dunkel", "dunkles": "dunkel", "dunklem": "dunkel",
            "dunklen": "dunkel", "dark": "dunkel",
            "rhythmisch": "rhythmisch", "rhythmic": "rhythmisch", "breit": "breit", "breiter": "breit", "wide": "breit",
            "mono": "mono", "langsam": "langsamer Einsatz", "slow": "langsamer Einsatz", "weich": "langsamer Einsatz",
            "kurz": "kurz", "kurzer": "kurz", "short": "kurz", "gehalten": "gehalten", "sustained": "gehalten",
            "rauschig": "rauschig", "noisy": "rauschig", "bewegt": "bewegt", "wabernd": "bewegt", "wabernder": "bewegt",
            "moving": "bewegt",
        ]


        static let builtIn = Vocabulary(synths: synthWords, groups: groupWords, traits: traitWords)

        /// Ergänzung aus `begriffe.json`; vorhandene Wörter bleiben (eingebaute gehen vor).
        mutating func add(traits t: [String: Any]?, groups g: [String: Any]?) {
            for (tag, words) in t ?? [:] {
                for w in (words as? [Any] ?? []).compactMap({ $0 as? String }).prefix(64) {
                    let k = SoundCatalog.fold(w)
                    if !k.isEmpty, k.count <= 40, traits[k] == nil, groups[k] == nil, synths[k] == nil { traits[k] = tag }
                }
                let own = SoundCatalog.fold(tag)
                if !own.isEmpty, traits[own] == nil, groups[own] == nil { traits[own] = tag }
            }
            for (group, words) in g ?? [:] {
                for w in (words as? [Any] ?? []).compactMap({ $0 as? String }).prefix(64) {
                    let k = SoundCatalog.fold(w)
                    if !k.isEmpty, k.count <= 40, groups[k] == nil, traits[k] == nil, synths[k] == nil { groups[k] = group }
                }
            }
        }

        enum Meaning: Equatable { case synth([String]), group(String), trait(String) }

        /// Bedeutung eines Wortes: genau, sonst das nächste Suchwort innerhalb der Vertippergrenze.
        func meaning(of word: String) -> Meaning? {
            if let s = synths[word] { return .synth(s) }
            if let g = groups[word] { return .group(g) }
            if let t = traits[word] { return .trait(t) }
            let limit = SoundCatalog.typoLimit(word)
            guard limit > 0 else { return nil }
            var best: (Int, String, Meaning)?
            func consider(_ k: String, _ m: Meaning) {
                guard let d = SoundCatalog.distance(word, k, limit: limit) else { return }
                if best == nil || d < best!.0 || (d == best!.0 && k < best!.1) { best = (d, k, m) }
            }
            for (k, v) in synths where k.count >= 4 { consider(k, .synth(v)) }
            for (k, v) in groups where k.count >= 4 { consider(k, .group(v)) }
            for (k, v) in traits where k.count >= 4 { consider(k, .trait(v)) }
            return best?.2
        }
    }

    /// Füllwörter eines Wunsches, die nie in Klangnamen gesucht werden.
    static let stopWords: Set<String> = [
        "der", "die", "das", "den", "dem", "des", "ein", "eine", "einen", "einem", "einer", "und", "oder", "mit",
        "fur", "auf", "von", "zum", "zur", "aus", "bei", "nach", "mach", "mache", "bau", "baue", "bitte", "ich",
        "mir", "uns", "als", "wie", "was", "noch", "auch", "dazu", "sound", "sounds", "klang", "klange", "track",
        "spur", "spuren", "pattern", "song", "projekt", "the", "and", "with", "for", "make", "some", "please",
        "patch", "preset", "neu", "neue", "neuen", "new", "takt", "takte", "bpm", "tempo",
    ]

    /// Erlaubte Vertipper: unter 4 Zeichen keine, bis 6 Zeichen einer, ab 7 zwei.
    static func typoLimit(_ w: String) -> Int { w.count < 4 ? 0 : w.count < 7 ? 1 : 2 }

    /// Abstand zweier Wörter (Einfügen, Löschen, Ersetzen, Vertauschen benachbarter Zeichen);
    /// nil, wenn er über `limit` liegt.
    static func distance(_ a: String, _ b: String, limit: Int) -> Int? {
        let x = Array(a), y = Array(b)
        guard abs(x.count - y.count) <= limit else { return nil }
        if x == y { return 0 }
        let n = x.count, m = y.count
        var prev2 = [Int](repeating: 0, count: m + 1), prev = Array(0...m), cur = [Int](repeating: 0, count: m + 1)
        for i in 1...max(n, 1) where n > 0 {
            cur[0] = i
            var rowMin = cur[0]
            for j in 1...max(m, 1) where m > 0 {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                var v = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
                if i > 1, j > 1, x[i - 1] == y[j - 2], x[i - 2] == y[j - 1] { v = min(v, prev2[j - 2] + 1) }
                cur[j] = v
                rowMin = min(rowMin, v)
            }
            if rowMin > limit { return nil }
            (prev2, prev, cur) = (prev, cur, prev2)
        }
        let d = prev[m]
        return d <= limit ? d : nil
    }

    struct Query: Equatable {
        var synths: Set<String> = []
        var groups: Set<String> = []
        /// Übrige Wörter (gefaltet), je mit der Eigenschaft, die sie meinen (falls eine).
        var terms: [Term] = []
        struct Term: Equatable { let word: String; let trait: String? }
        var isEmpty: Bool { synths.isEmpty && groups.isEmpty && terms.isEmpty }
        var traits: Set<String> { Set(terms.compactMap(\.trait)) }
    }

}

/// Gelesener Katalog (unveränderlich, `Sendable`): Klänge, Abdrücke und Suchwörter. Suche und
/// „ähnliche Klänge“ laufen hierauf, auch im Hintergrund.
struct CatalogIndex: Sendable {
    let sounds: [CatalogSound]
    /// Abdrücke, Zeile i = `sounds[i]`; leer ohne Datei.
    let prints: [Float]
    let width: Int
    /// Länge je Abdruck (0 = nicht gemessen).
    let norms: [Float]
    let vocabulary: SoundCatalog.Vocabulary

    init(sounds: [CatalogSound], prints: [Float], width: Int, vocabulary: SoundCatalog.Vocabulary) {
        self.sounds = sounds; self.prints = prints; self.width = width; self.vocabulary = vocabulary
        if width > 0, prints.count == sounds.count * width {
            norms = (0..<sounds.count).map { i in
                var v: Float = 0
                prints.withUnsafeBufferPointer { vDSP_svesq($0.baseAddress! + i * width, 1, &v, vDSP_Length(width)) }
                return v.squareRoot()
            }
        } else { norms = [] }
    }

    static let empty = CatalogIndex(sounds: [], prints: [], width: 0, vocabulary: .builtIn)

    func parse(_ text: String) -> SoundCatalog.Query {
        var q = SoundCatalog.Query()
        let tokens = SoundCatalog.fold(text).split { !($0.isLetter || $0.isNumber || $0 == "-" || $0 == "'" || $0 == "@") }.map(String.init)
        for t in tokens.prefix(32) where !t.isEmpty {
            if SoundCatalog.stopWords.contains(t) { continue }
            switch vocabulary.meaning(of: t) {
            case .synth(let s)?: q.synths.formUnion(s)
            case .group(let g)?: q.groups.insert(g)
            case .trait(let tr)?: q.terms.append(.init(word: t, trait: tr))
            case nil: if t.count >= 3, !t.allSatisfy(\.isNumber) { q.terms.append(.init(word: t, trait: nil)) }
            }
        }
        return q
    }

    /// Treffer, am besten passende zuerst. Synth und Gruppe grenzen hart ein. Jedes übrige Wort
    /// zählt, wenn der Klang die gemeinte Eigenschaft hat oder das Wort im Namen steht (auch mit
    /// Vertipper) bzw. in der Quelle; zuerst die Klänge, die die meisten Wörter erfüllen. Ohne
    /// Gruppe muss mindestens ein Wort passen. `synth` engt zusätzlich ein (Kanal mit diesem Synth).
    func search(_ text: String, synth: String? = nil, loadableOnly: Bool = false, limit: Int = 500) -> [CatalogSound] {
        let q = parse(text)
        var scored: [(hits: Int, score: Int, id: Int)] = []
        scored.reserveCapacity(min(sounds.count, 4096))
        let limits = q.terms.map { SoundCatalog.typoLimit($0.word) }
        for s in sounds {
            if let synth, s.synth != synth { continue }
            if loadableOnly && !s.isLoadable { continue }
            if !q.synths.isEmpty && !q.synths.contains(s.synth) { continue }
            if !q.groups.isEmpty && !s.groups.contains(where: q.groups.contains) { continue }
            var hits = 0, score = 0
            for (k, term) in q.terms.enumerated() {
                var got = 0
                if let tr = term.trait, s.traits.contains(tr) { got = 3 }
                if s.searchName.contains(term.word) { got = max(got, 5) }
                else if limits[k] > 0, s.nameTokens.contains(where: { SoundCatalog.distance(term.word, $0, limit: limits[k]) != nil }) { got = max(got, 4) }
                else if got == 0, s.searchSource.contains(term.word) { got = 1 }
                if got > 0 { hits += 1; score += got }
            }
            if !q.terms.isEmpty && hits == 0 && q.groups.isEmpty { continue }
            scored.append((hits, score, s.id))
        }
        scored.sort { $0.hits != $1.hits ? $0.hits > $1.hits : $0.score != $1.score ? $0.score > $1.score : $0.id < $1.id }
        return scored.prefix(limit).map { sounds[$0.id] }
    }

    /// Klanglich ähnlichste Einträge (Abdruck, Kosinus), ohne den Klang selbst.
    func similar(to sound: CatalogSound, synth: String? = nil, loadableOnly: Bool = false, limit: Int = 50) -> [CatalogSound] {
        let w = width, rows = sounds.count
        guard w > 0, prints.count == rows * w, norms.count == rows, sounds.indices.contains(sound.id), norms[sound.id] > 0 else { return [] }
        // Alle Skalarprodukte in einem Matrix-Vektor-Produkt (Accelerate).
        var dots = [Float](repeating: 0, count: rows)
        prints.withUnsafeBufferPointer { p in
            vDSP_mmul(p.baseAddress!, 1, p.baseAddress! + sound.id * w, 1, &dots, 1, vDSP_Length(rows), 1, vDSP_Length(w))
        }
        var out: [(Float, Int)] = []
        out.reserveCapacity(rows)
        for s in sounds where s.id != sound.id && norms[s.id] > 0 {
            if let synth, s.synth != synth { continue }
            if loadableOnly && !s.isLoadable { continue }
            out.append((dots[s.id] / (norms[sound.id] * norms[s.id]), s.id))
        }
        out.sort { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1 < $1.1 }
        return out.prefix(limit).map { sounds[$0.1] }
    }

    // MARK: KI-Assistent

    /// Kandidaten für einen Wunsch: nur ladbare Klänge installierter Instrumente, je Synth höchstens
    /// `perSynth`, zusammen höchstens `limit`. Leer ohne Treffer oder ohne Katalog.
    func assistantPicks(for wish: String, installedKeys: Set<String>, limit: Int = 24, perSynth: Int = 8) -> [CatalogSound] {
        guard !parse(wish).isEmpty else { return [] }
        var bySynth: [String: Int] = [:]
        var out: [CatalogSound] = []
        for s in search(wish, loadableOnly: true, limit: 5000) where installedKeys.contains(s.componentKey ?? "") {
            guard bySynth[s.synth, default: 0] < perSynth else { continue }
            bySynth[s.synth, default: 0] += 1
            out.append(s)
            if out.count >= limit { break }
        }
        return out
    }
}

extension SoundCatalog {
    func parse(_ text: String) -> Query { index.parse(text) }
    func search(_ text: String, synth: String? = nil, loadableOnly: Bool = false, limit: Int = 500) -> [CatalogSound] {
        index.search(text, synth: synth, loadableOnly: loadableOnly, limit: limit)
    }
    func similar(to sound: CatalogSound, synth: String? = nil, loadableOnly: Bool = false, limit: Int = 50) -> [CatalogSound] {
        index.similar(to: sound, synth: synth, loadableOnly: loadableOnly, limit: limit)
    }
    func assistantPicks(for wish: String, installedKeys: Set<String>, limit: Int = 24, perSynth: Int = 8) -> [CatalogSound] {
        index.assistantPicks(for: wish, installedKeys: installedKeys, limit: limit, perSynth: perSynth)
    }
}
