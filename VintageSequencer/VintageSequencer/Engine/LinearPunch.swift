import Foundation

/// One atomic word for the input callback. Cycle edges are bar anchors, so BarClock.segment
/// has already cut the latency-compensated input at the exact first sample of each side.
struct LinearPunch: Equatable {
    let bits: UInt64
    init(bits: UInt64) { self.bits = bits }
    init(range: Range<Int>?, punch: Bool) {
        // Beyond the representable linear recording domain never wrap to a different bar.
        let r = range.flatMap { $0.lowerBound >= 0 && $0.upperBound <= Int(Int32.max) ? $0 : nil } ?? 0..<0
        bits = (punch ? 1 << 63 : 0) | UInt64(r.lowerBound) << 32 | UInt64(r.upperBound)
    }
    var lower: Int { Int((bits >> 32) & 0x7fff_ffff) }
    var upper: Int { Int(bits & 0xffff_ffff) }
    func inside(_ pulse: Int) -> Bool { pulse >= lower && pulse < upper }
    func allows(_ pulse: Int) -> Bool { bits >> 63 == 0 || inside(pulse) }
}

extension SequencerEngine {
    func linearPunch(layout: ArrangementLayout? = nil) -> LinearPunch {
        var c = playSong.cycle
        guard c != nil else { return LinearPunch(range: nil, punch: songState.punch) }
        // A disabled loop still supplies the two locators for a single pass.
        if songState.punch { c?.enabled = true }
        return LinearPunch(range: (layout ?? playbackLayout()).cyclePulses(c), punch: songState.punch)
    }

    func changeTake(_ target: RegionTarget, index: Int?, actionName: String, expectedCount: Int? = nil) {
        // AppKit can run the completion queue while the menu is open. Never discard an unseen pass.
        switch target.kind {
        case .audio:
            guard !rack.linear.gestureActive, var list = rack.channel(target.track)?.audioLinear?.regions,
                  let i = list.firstIndex(where: { $0.id == target.id }) else { return }
            guard let takes = list[i].takes, expectedCount == nil || takes.count == expectedCount,
                  index == nil || index != takes.selected else { return }
            list[i].choosePass(index)
            setLinearRegionsUndoable(target.track, list, actionName: actionName)
        case .midi:
            guard let t = linearMIDITrack(target.track), t.lane.regionsFree(for: self),
                  let i = t.lane.regions.firstIndex(where: { $0.id == target.id }) else { return }
            var list = t.lane.regions
            guard let takes = list[i].takes, expectedCount == nil || takes.count == expectedCount,
                  index == nil || index != takes.selected else { return }
            list[i].choosePass(index)
            guard list != t.lane.regions else { return }
            ModelWriter().apply(.setRegions(trackID: t.id, old: t.lane.regions, new: list, actionName: actionName),
                                to: t, undoManager: undoManager)
        }
    }
}
