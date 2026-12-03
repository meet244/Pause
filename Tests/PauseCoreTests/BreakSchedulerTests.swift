import XCTest
@testable import PauseCore

final class BreakSchedulerTests: XCTestCase {
    func testCountsDownWhileActive() {
        var h = Harness()
        h.run(60)
        XCTAssertEqual(h.s.status, .working(remaining: 1140, next: .short, warning: false))
        XCTAssertEqual(h.s.currentStretch, 60)
        XCTAssertEqual(h.s.lastTickActiveSeconds, 1)
    }

    func testWarningThenBreakStarts() {
        var h = Harness()
        XCTAssertFalse(h.run(1139).contains(.warningStarted))
        XCTAssertEqual(h.run(1), [.warningStarted])
        XCTAssertTrue(h.run(60).contains(.breakStarted(.short, duration: 20)))
        XCTAssertEqual(h.events.filter { $0 == .warningStarted }.count, 1)
    }

    func testNoWarningWhenTurnedOff() {
        var s = PauseSettings(); s.warningSeconds = 0
        var h = Harness(s)
        h.run(1200)
        XCTAssertFalse(h.events.contains(.warningStarted))
        XCTAssertTrue(h.events.contains(.breakStarted(.short, duration: 20)))
    }

    func testBreakAutoEnds() {
        var h = Harness()
        h.run(1200)
        XCTAssertEqual(h.s.status, .onBreak(.short, remaining: 20, total: 20, skipIn: 5))
        let out = h.run(20)
        XCTAssertTrue(out.contains(.breakEnded(.short, .completed, stretch: 1200)))
        XCTAssertEqual(h.s.status, .working(remaining: 1200, next: .short, warning: false))
        XCTAssertEqual(h.s.currentStretch, 0)
    }

    func testKeepUntilBackWaits() {
        var s = PauseSettings(); s.keepBreakUntilBack = true
        var h = Harness(s)
        h.run(1200)
        XCTAssertTrue(h.run(20).contains(.breakCountdownFinished(.short)))
        XCTAssertEqual(h.s.status, .breakDone(.short))
        h.run(100)
        XCTAssertEqual(h.s.status, .breakDone(.short))
        XCTAssertEqual(h.s.finishBreak(now: h.now), [.breakEnded(.short, .completed, stretch: 1200)])
        XCTAssertEqual(h.remaining, 1200)
    }

    func testEveryFourthBreakIsLong() {
        var h = Harness()
        for _ in 0..<3 {
            XCTAssertEqual(h.s.startBreakNow(now: h.now), [.breakStarted(.short, duration: 20)])
            h.run(20)
        }
        if case .working(_, let next, _) = h.s.status { XCTAssertEqual(next, .long) } else { XCTFail() }
        XCTAssertEqual(h.s.startBreakNow(now: h.now), [.breakStarted(.long, duration: 300)])
        h.run(300)
        XCTAssertEqual(h.s.startBreakNow(now: h.now), [.breakStarted(.short, duration: 20)])
    }

    func testLongBreaksOff() {
        var s = PauseSettings(); s.longBreaksEnabled = false
        var h = Harness(s)
        for _ in 0..<5 {
            XCTAssertEqual(h.s.startBreakNow(now: h.now), [.breakStarted(.short, duration: 20)])
            h.run(20)
        }
    }

    func testBalancedSnoozeLimits() {
        var h = Harness()
        h.run(100)
        XCTAssertEqual(h.s.snooze(by: 300, now: h.now).0, .snoozed)
        XCTAssertEqual(h.remaining, 1400)
        XCTAssertEqual(h.s.snoozesLeftToday, 2)
        XCTAssertEqual(h.s.snooze(by: 300, now: h.now).0, .noneLeftForBreak)
        XCTAssertFalse(h.s.canSnooze)
        // Two more breaks, each snoozed once.
        for _ in 0..<2 {
            h.s.startBreakNow(now: h.now); h.run(20)
            XCTAssertEqual(h.s.snooze(by: 60, now: h.now).0, .snoozed)
        }
        h.s.startBreakNow(now: h.now); h.run(20)
        XCTAssertEqual(h.s.snoozesLeftToday, 0)
        XCTAssertEqual(h.s.snooze(by: 60, now: h.now).0, .noneLeftToday)
    }

    func testCasualSnoozesUnlimited() {
        var s = PauseSettings(); s.strictness = .casual
        var h = Harness(s)
        for _ in 0..<10 { XCTAssertEqual(h.s.snooze(by: 60, now: h.now).0, .snoozed) }
        XCTAssertNil(h.s.snoozesLeftToday)
        XCTAssertTrue(h.s.canSnooze)
    }

    func testHardcoreCannotSnooze() {
        var s = PauseSettings(); s.strictness = .hardcore
        var h = Harness(s)
        XCTAssertEqual(h.s.snooze(by: 60, now: h.now).0, .notAllowed)
        XCTAssertEqual(h.remaining, 1200)
        XCTAssertFalse(h.s.canSnooze)
    }

    func testSnoozeDuringWarningEndsWarning() {
        var h = Harness()
        h.run(1170)
        XCTAssertEqual(h.s.status, .working(remaining: 30, next: .short, warning: true))
        let (result, events) = h.s.snooze(by: 60, now: h.now)
        XCTAssertEqual(result, .snoozed)
        XCTAssertEqual(events, [.warningEnded, .snoozed(60)])
        XCTAssertEqual(h.s.status, .working(remaining: 90, next: .short, warning: false))
        XCTAssertEqual(h.run(30), [.warningStarted])
    }

    func testBalancedSkipAfterFiveSeconds() {
        var h = Harness()
        h.s.startBreakNow(now: h.now)
        h.run(2)
        XCTAssertEqual(h.s.status, .onBreak(.short, remaining: 18, total: 20, skipIn: 3))
        XCTAssertEqual(h.s.skipBreak(now: h.now), [])
        h.run(3)
        XCTAssertEqual(h.s.status, .onBreak(.short, remaining: 15, total: 20, skipIn: 0))
        XCTAssertEqual(h.s.skipBreak(now: h.now), [.breakEnded(.short, .skipped, stretch: 0)])
        XCTAssertEqual(h.remaining, 1200)
    }

    func testCasualSkipImmediately() {
        var s = PauseSettings(); s.strictness = .casual
        var h = Harness(s)
        h.run(50)
        h.s.startBreakNow(now: h.now)
        XCTAssertEqual(h.s.skipBreak(now: h.now), [.breakEnded(.short, .skipped, stretch: 50)])
    }

    func testHardcoreCannotSkipButEmergencyExitEnds() {
        var s = PauseSettings(); s.strictness = .hardcore
        var h = Harness(s)
        h.s.startBreakNow(now: h.now)
        h.run(10)
        XCTAssertEqual(h.s.status, .onBreak(.short, remaining: 10, total: 20, skipIn: nil))
        XCTAssertEqual(h.s.skipBreak(now: h.now), [])
        XCTAssertEqual(h.s.emergencyExit(now: h.now), [.breakEnded(.short, .emergencyExit, stretch: 0)])
        XCTAssertEqual(h.remaining, 1200)
    }

    func testStartBreakNowIgnoredDuringBreak() {
        var h = Harness()
        h.s.startBreakNow(now: h.now)
        XCTAssertEqual(h.s.startBreakNow(now: h.now), [])
    }

    func testNudgesAllowedOnlyWhileWorkingFarFromBreak() {
        var h = Harness()
        XCTAssertTrue(h.s.nudgesAllowed)
        h.run(1140)
        XCTAssertFalse(h.s.nudgesAllowed)
        h.run(60)
        XCTAssertFalse(h.s.nudgesAllowed)
    }
}
