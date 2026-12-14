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

final class CleanupTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_000_000_000)
    func clip(_ name: String, daysAgo: Double, gb: Int64, lume: Bool = true, keep: Bool = false) -> Clip {
        Clip(url: URL(fileURLWithPath: "/clips/\(name).mp4"), date: now.addingTimeInterval(-daysAgo * 86400),
             bytes: gb * 1_000_000_000, savedByLume: lume, keep: keep)
    }

    func testOffDeletesNothing() {
        XCTAssertEqual(ClipLibrary.toDelete([clip("a", daysAgo: 400, gb: 9)], now: now, maxAgeDays: nil, maxBytes: nil), [])
    }

    func testAgeDeletesOnlyOldUnpinnedLumeClips() {
        let clips = [clip("old", daysAgo: 40, gb: 1), clip("kept", daysAgo: 50, gb: 1, keep: true),
                     clip("mine", daysAgo: 60, gb: 1, lume: false), clip("new", daysAgo: 2, gb: 1)]
        XCTAssertEqual(ClipLibrary.toDelete(clips, now: now, maxAgeDays: 30, maxBytes: nil).map(\.url.lastPathComponent), ["old.mp4"])
    }

    func testSizeDeletesOldestUntilUnder() {
        // 10 GB folder, limit 6: the oldest Lume clips a (1 GB) and b (3 GB) go; the pinned and foreign files stay.
        let clips = [clip("d", daysAgo: 1, gb: 1), clip("c", daysAgo: 2, gb: 2), clip("b", daysAgo: 3, gb: 3),
                     clip("pin", daysAgo: 9, gb: 2, keep: true), clip("x", daysAgo: 8, gb: 1, lume: false), clip("a", daysAgo: 4, gb: 1)]
        XCTAssertEqual(ClipLibrary.toDelete(clips, now: now, maxAgeDays: nil, maxBytes: 6_000_000_000).map(\.url.lastPathComponent),
                       ["a.mp4", "b.mp4"])
    }

    func testScreenshotsAreNeverDeleted() {
        let shot = Clip(url: URL(fileURLWithPath: "/pics/old.png"), date: now.addingTimeInterval(-400 * 86400),
                        bytes: 9_000_000_000, savedByLume: true, keep: false)
        XCTAssertEqual(ClipLibrary.toDelete([shot], now: now, maxAgeDays: 30, maxBytes: 1), [])
    }
}
