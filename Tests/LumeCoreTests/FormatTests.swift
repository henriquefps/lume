@testable import LumeCore
import XCTest

final class FormatTests: XCTestCase {
    // The card's list, as measured: two 1080p formats offer 120, others top out at 60 or 30.
    let card = FormatOption.sorted([
        .init(width: 1920, height: 1080, fps: 120), .init(width: 1920, height: 1080, fps: 60),
        .init(width: 1920, height: 1080, fps: 120), .init(width: 2560, height: 1440, fps: 60),
        .init(width: 3840, height: 2160, fps: 30), .init(width: 1280, height: 720, fps: 60),
    ])

    func testSortedIsUniqueBiggestFirst() {
        XCTAssertEqual(card.map(\.key), ["3840x2160@30", "2560x1440@60", "1920x1080@120", "1920x1080@60", "1280x720@60"])
    }

    func testDefaultIs1080pAtHighestRate() {
        XCTAssertEqual(FormatOption.pick(card, saved: nil)?.key, "1920x1080@120")
        XCTAssertEqual(FormatOption.pick(card, saved: "gone@1")?.key, "1920x1080@120")
    }

    func testSavedChoiceWins() {
        XCTAssertEqual(FormatOption.pick(card, saved: "2560x1440@60")?.key, "2560x1440@60")
    }

    func testWithout1080pPicksMostPixelsPerSecond() {
        let cam = [FormatOption(width: 1280, height: 720, fps: 60), .init(width: 640, height: 480, fps: 120)]
        XCTAssertEqual(FormatOption.pick(cam, saved: nil)?.key, "1280x720@60")
        XCTAssertNil(FormatOption.pick([], saved: nil))
    }

    func testBitrateAbout20MbpsAt1080p120() {
        XCTAssertEqual(ReplayRecorder.bitrate(for: .init(width: 1920, height: 1080, fps: 120)), 19_906_560)
    }
}
