import XCTest
@testable import VintageSequencer

final class MainWindowFrameTests: XCTestCase {
    func testInitialFrameFillsMostOfTheScreenCentered() {
        let visible = NSRect(x: 0, y: 25, width: 2560, height: 1415)
        let f = MainWindowFrame.initialFrame(visible: visible, minSize: NSSize(width: 920, height: 540))
        XCTAssertEqual(f.width, (2560 * 0.92).rounded())
        XCTAssertEqual(f.height, (1415 * 0.92).rounded())
        XCTAssertEqual(f.midX, visible.midX, accuracy: 1)
        XCTAssertEqual(f.midY, visible.midY, accuracy: 1)
        XCTAssertTrue(visible.contains(f))
    }

    func testInitialFrameRespectsMinimumButNeverExceedsTheScreen() {
        let small = NSRect(x: 0, y: 0, width: 960, height: 560)
        let f = MainWindowFrame.initialFrame(visible: small, minSize: NSSize(width: 920, height: 540))
        XCTAssertEqual(f.width, 920)
        XCTAssertEqual(f.height, 540)
        let tiny = NSRect(x: 0, y: 0, width: 800, height: 500)
        let g = MainWindowFrame.initialFrame(visible: tiny, minSize: NSSize(width: 920, height: 540))
        XCTAssertTrue(tiny.contains(g))
    }
}
