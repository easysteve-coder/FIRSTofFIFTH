import Foundation

/// Only the active material lives in the lane. The other passes stay in recording order,
/// with a gap at selected. This keeps playback, export and older readers on the same take.
struct RegionTakes<R: TakeRegion>: Codable, Equatable, Sendable {
    var selected: Int
    var others: [R]
    var count: Int { others.count + 1 }

    init(selected: Int, others: [R]) {
        self.selected = selected
        self.others = others
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        selected = try c.decode(Int.self, forKey: .selected)
        var list = try c.nestedUnkeyedContainer(forKey: .others)
        others = []
        while !list.isAtEnd {
            guard others.count < R.takeLimit - 1 else { throw invalidTakes(decoder) }
            let r = try list.decode(R.self)
            guard r.validAlternative else { throw invalidTakes(decoder) }
            others.append(r)
        }
        guard !others.isEmpty, (0...others.count).contains(selected) else { throw invalidTakes(decoder) }
    }
}

func invalidTakes(_ d: Decoder) -> DecodingError {
    .dataCorrupted(.init(codingPath: d.codingPath, debugDescription: "Invalid region takes"))
}

protocol TakeRegion: Codable, Equatable, Sendable {
    static var takeLimit: Int { get }
    var id: UUID { get set }
    var takes: RegionTakes<Self>? { get set }
    var validAlternative: Bool { get }
    mutating func place(like region: Self)
}

extension AudioRegionRef: TakeRegion {
    static var takeLimit: Int { LinearAudioSettings.maxRegions }
    var validAlternative: Bool { isValid }
    mutating func place(like region: Self) { /* Audio passes retain their own sample position. */ }
}

extension MIDIRegion: TakeRegion {
    static var takeLimit: Int { MIDITime.maxRegionsPerLane }
    var validAlternative: Bool {
        (0...MIDITime.maxLinearTicks).contains(start)
        && (MIDITime.ticksPerSixteenth...MIDITime.maxLinearTicks).contains(length)
        && notes.allSatisfy {
            (0...MIDITime.maxLinearTicks).contains($0.start) && (1...MIDITime.maxLinearTicks).contains($0.length)
            && (0...127).contains($0.pitch) && (1...127).contains($0.velocity)
        }
    }
    mutating func place(like region: Self) { start = region.start; isMuted = region.isMuted }
}

extension TakeRegion {
    mutating func readTakes<K: CodingKey>(_ key: K, from c: KeyedDecodingContainer<K>, decoder: Decoder) throws {
        guard c.contains(key) else { return }
        guard !decoder.codingPath.contains(where: { $0.stringValue == key.stringValue }),
              validAlternative else { throw invalidTakes(decoder) }
        takes = try c.decode(RegionTakes<Self>.self, forKey: key)
    }

    private var allPasses: [Self] {
        var list = takes?.others ?? []
        var active = self
        active.takes = nil
        list.insert(active, at: takes?.selected ?? 0)
        return list
    }

    mutating func appendPass(_ pass: Self) {
        let list = allPasses
        let identity = id
        self = pass
        id = identity
        takes = RegionTakes(selected: list.count, others: list)
    }

    /// nil discards the alternatives. Keep the region identity for selection and open editors.
    mutating func choosePass(_ index: Int?) {
        guard let takes else { return }
        guard let index else { self.takes = nil; return }
        guard index != takes.selected, (0..<takes.count).contains(index) else { return }
        var list = allPasses
        var next = list.remove(at: index)
        next.place(like: self)
        next.id = id
        next.takes = RegionTakes(selected: index, others: list)
        self = next
    }
}

extension Array where Element: TakeRegion {
    var passCount: Int { reduce(0) { $0 + ($1.takes?.count ?? 1) } }
}
