import XCTest
@testable import PauseCore

/// Bugs found in the December app scan.
final class ScanFixTests: XCTestCase {
    func testDisplaySleepAfterIdleHandsBackTheIdleMinutes() {
        var h = Harness()
        h.run(600)
        // Idle for 2 minutes, then the display goes to sleep (before the 5-minute idle limit).
        for i in 1...119 { h.clock += 1; h.events += h.s.tick(now: h.now, input: idle(TimeInterval(i))) }
        h.clock += 1
        let dark = SchedulerInput(idleSeconds: 120, screenLocked: true, smartPause: nil)
        XCTAssertEqual(h.s.tick(now: h.now, input: dark), [.wentAway])
        XCTAssertEqual(h.s.currentStretch, 600)
        XCTAssertEqual(h.s.status, .away(since: testBase.addingTimeInterval(600)))
    }

    func testGoingIdleDoesNotCutASnoozeShort() {
        var s = PauseSettings(); s.countAwayAsBreak = false
        var h = Harness(s)
        h.run(1200 - 15 * 60)                       // 15 minutes left
        _ = h.s.snooze(by: 15 * 60, now: h.now)     // now 30 minutes left
        for i in 1...300 { h.clock += 1; h.events += h.s.tick(now: h.now, input: idle(TimeInterval(i))) }
        XCTAssertTrue(h.events.contains(.wentAway))
        h.run(1)
        // Back with the snoozed time, not cut down to the 20-minute interval.
        XCTAssertEqual(h.remaining ?? 0, 30 * 60 - 1, accuracy: 1)
    }
}
