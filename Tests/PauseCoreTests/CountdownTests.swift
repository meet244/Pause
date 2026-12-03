import XCTest
@testable import PauseCore

final class CountdownTests: XCTestCase {
    /// Redrawing on the anchor's whole seconds must show every number exactly once.
    func testAlignedTicksShowEveryNumber() {
        let endsAt = testBase.addingTimeInterval(46.37)
        let anchor = Countdown.anchor(endsAt: endsAt, now: testBase)
        XCTAssertLessThanOrEqual(anchor, testBase)
        // Redraw dates: anchor + k seconds, each delivered a little late (up to 0.4 s).
        // First draw happens immediately, then on each aligned second.
        var shown = [Format.breakClock(endsAt.timeIntervalSince(testBase))]
        var k = 0.0
        while true {
            let date = anchor.addingTimeInterval(k + Double(Int(k) % 5) * 0.08)
            k += 1
            guard date > testBase else { continue }
            let remaining = endsAt.timeIntervalSince(date)
            if remaining <= 0 { break }
            shown.append(Format.breakClock(remaining))
        }
        XCTAssertEqual(shown, (1...47).reversed().map(String.init))
    }

    func testAnchorIsWholeSecondsBeforeEnd() {
        let endsAt = testBase.addingTimeInterval(12.5)
        let anchor = Countdown.anchor(endsAt: endsAt, now: testBase.addingTimeInterval(3.2))
        let gap = endsAt.timeIntervalSince(anchor)
        XCTAssertEqual(gap, gap.rounded(), accuracy: 1e-9)
        XCTAssertLessThanOrEqual(anchor, testBase.addingTimeInterval(3.2))
    }
}
