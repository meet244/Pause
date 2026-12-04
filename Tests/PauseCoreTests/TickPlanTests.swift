import XCTest
@testable import PauseCore

final class TickPlanTests: XCTestCase {
    private func plan(_ s: SchedulerStatus, watching: Bool = false) -> TimeInterval {
        TickPlan.interval(for: s, warningSeconds: 60, watching: watching, now: testBase)
    }

    func testSlowWhileFarFromABreak() {
        XCTAssertEqual(plan(.working(remaining: 1000, next: .short, warning: false)), 5)
    }

    func testTickLandsWhenTheMenuBarMinuteChanges() {
        XCTAssertEqual(plan(.working(remaining: 482, next: .short, warning: false)), 3.05, accuracy: 1e-9)
        XCTAssertEqual(plan(.smartPaused(.meeting, remaining: 482, breakWaiting: false)), 3.05, accuracy: 1e-9)
    }

    func testSlowTickNeverOvershootsTheFastZone() {
        XCTAssertEqual(plan(.working(remaining: 68, next: .short, warning: false)), 2)
        XCTAssertEqual(plan(.working(remaining: 66, next: .short, warning: false)), 1)
        XCTAssertEqual(plan(.working(remaining: 30, next: .short, warning: true)), 1)
    }

    func testFastOnABreak() {
        XCTAssertEqual(plan(.onBreak(.short, remaining: 10, total: 20, skipIn: 0)), 1)
        XCTAssertEqual(plan(.breakDone(.short)), 1)
    }

    func testAwayIsFastOnlyWhileWatched() {
        XCTAssertEqual(plan(.away(since: testBase), watching: true), 1)
        XCTAssertEqual(plan(.away(since: testBase)), 2)
    }

    func testTimedPauseEndsOnTime() {
        XCTAssertEqual(plan(.paused(until: testBase.addingTimeInterval(3))), 3)
        XCTAssertEqual(plan(.paused(until: testBase.addingTimeInterval(600))), 5)
        XCTAssertEqual(plan(.paused(until: nil)), 5)
    }
}
