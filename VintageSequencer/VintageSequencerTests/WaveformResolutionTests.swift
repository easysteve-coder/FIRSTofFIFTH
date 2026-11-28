import Foundation
import Testing
@testable import VintageSequencer

/// Wellenform in Bildpunktauflösung (v1.20.28, Stephan: auf dem 5K-iMac gröber als am MacBook).
@MainActor
struct WaveformResolutionTests {

    @Test func bucketsFollowPixelWidthAndRequestRefresh() {
        let d = AudioLoopDisplay(channelID: UUID(), core: AudioLoopCore(barClock: BarClock()),
                                 settings: AudioLoopSettings())
        var asked = 0
        d.requestRefresh = { asked += 1 }
        #expect(d.wantedBuckets == 400)
        d.setWantedBuckets(2 * 1800)                       // 1800 pt auf Retina
        #expect(d.wantedBuckets == 3600 && asked == 1)
        d.setWantedBuckets(3600)
        #expect(asked == 1, "gleiche Breite: nichts neu rechnen")
        d.setWantedBuckets(99_999)
        #expect(d.wantedBuckets == AudioLoopDisplay.bucketRange.upperBound)
        d.setWantedBuckets(3)
        #expect(d.wantedBuckets == AudioLoopDisplay.bucketRange.lowerBound)
    }
}
