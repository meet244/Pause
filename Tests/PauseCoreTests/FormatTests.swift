import XCTest
@testable import PauseCore

final class FormatTests: XCTestCase {
    func testMenuBar() {
        XCTAssertEqual(Format.menuBar(725), "12m")
        XCTAssertEqual(Format.menuBar(539), "8m")
        XCTAssertEqual(Format.menuBar(480), "8m")
        XCTAssertEqual(Format.menuBar(479.5), "8m")   // the panel's clock shows 08:00 here
        XCTAssertEqual(Format.menuBar(479), "7m")
        XCTAssertEqual(Format.secondsToNextMenuBarChange(481.5), 2.5, accuracy: 1e-9)
        XCTAssertEqual(Format.secondsToNextMenuBarChange(478), 59, accuracy: 1e-9)
        XCTAssertEqual(Format.menuBar(60), "1m")
        XCTAssertEqual(Format.menuBar(45), "45s")
        XCTAssertEqual(Format.menuBar(0.4), "1s")
    }

    func testClock() {
        XCTAssertEqual(Format.clock(73), "01:13")
        XCTAssertEqual(Format.clock(3723), "1:02:03")
        XCTAssertEqual(Format.clock(0), "00:00")
        XCTAssertEqual(Format.clock(59.2), "01:00")
    }

    func testFriendly() {
        XCTAssertEqual(Format.friendly(1560), "26 mins")
        XCTAssertEqual(Format.friendly(60), "1 min")
        XCTAssertEqual(Format.friendly(45), "45 secs")
        XCTAssertEqual(Format.friendly(1), "1 sec")
        XCTAssertEqual(Format.friendly(4200), "1h 10m")
        XCTAssertEqual(Format.friendly(3600), "1h")
    }

    func testCompact() {
        XCTAssertEqual(Format.compact(18720), "5h 12m")
        XCTAssertEqual(Format.compact(2880), "48m")
        XCTAssertEqual(Format.compact(20), "20s")
        XCTAssertEqual(Format.compact(0), "0m")
    }

    func testBreakClock() {
        XCTAssertEqual(Format.breakClock(17), "17")
        XCTAssertEqual(Format.breakClock(16.2), "17")
        XCTAssertEqual(Format.breakClock(0), "0")
        XCTAssertEqual(Format.breakClock(60), "1:00")
        XCTAssertEqual(Format.breakClock(272), "4:32")
    }
}
