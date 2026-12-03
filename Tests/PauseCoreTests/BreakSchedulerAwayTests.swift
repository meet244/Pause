import XCTest
@testable import PauseCore

final class BreakSchedulerAwayTests: XCTestCase {
    /// Ticks `count` seconds where input stopped `startIdle` seconds before the first tick.
    private func runIdle(_ h: inout Harness, _ count: Int, from startIdle: TimeInterval = 0) {
        for i in 1...count {
            h.clock += 1
            h.events += h.s.tick(now: h.now, input: idle(startIdle + TimeInterval(i)))
        }
    }

    func testIdleBeyondThresholdGoesAway() {
        var h = Harness()
        h.run(600)
        runIdle(&h, 299)
        XCTAssertFalse(h.events.contains(.wentAway))
        runIdle(&h, 1, from: 299)
        XCTAssertTrue(h.events.contains(.wentAway))
        XCTAssertEqual(h.s.status, .away(since: testBase.addingTimeInterval(600)))
        // The idle minutes before the threshold are handed back.
        XCTAssertEqual(h.s.currentStretch, 600)
        XCTAssertEqual(h.s.lastTickActiveSeconds, -299)
        runIdle(&h, 100, from: 300)
        XCTAssertEqual(h.s.status, .away(since: testBase.addingTimeInterval(600)))
    }

    func testReturnAfterAwayIsNaturalBreak() {
        var h = Harness()
        h.run(100)
        runIdle(&h, 600)
        let out = h.run(1)
        XCTAssertEqual(out, [.returned(naturalBreak: true, awayFor: 601, stretch: 100)])
        XCTAssertEqual(h.remaining, 1200)
        XCTAssertEqual(h.s.currentStretch, 0)
    }

    func testReturnWithoutCountingKeepsTimer() {
        var s = PauseSettings(); s.countAwayAsBreak = false
        var h = Harness(s)
        h.run(100)
        runIdle(&h, 600)
        XCTAssertEqual(h.run(1), [.returned(naturalBreak: false, awayFor: 601, stretch: 100)])
        XCTAssertEqual(h.remaining, 1100)
    }

    func testLongAbsenceResetsLongBreakCycle() {
        var h = Harness()
        for _ in 0..<3 { h.s.startBreakNow(now: h.now); h.run(20) }
        runIdle(&h, 400)
        h.run(1)
        XCTAssertEqual(h.s.startBreakNow(now: h.now), [.breakStarted(.short, duration: 20)])
    }

    func testLockedScreenIsAwayImmediately() {
        var h = Harness()
        h.run(10)
        let locked = SchedulerInput(idleSeconds: 0, screenLocked: true, smartPause: nil)
        XCTAssertEqual(h.run(1, input: locked), [.wentAway])
        XCTAssertEqual(h.s.status, .away(since: h.now))
    }

    func testAwayHidesWarning() {
        var h = Harness()
        h.run(1150)
        XCTAssertTrue(h.events.contains(.warningStarted))
        let locked = SchedulerInput(idleSeconds: 0, screenLocked: true, smartPause: nil)
        XCTAssertEqual(h.run(1, input: locked), [.warningEnded, .wentAway])
    }

    func testSleepGapCountsAsNaturalBreak() {
        var h = Harness()
        h.run(100)
        let slept = SchedulerInput(idleSeconds: 0, screenLocked: false, smartPause: nil, sleptSinceLastTick: true)
        let out = h.jump(7200, input: slept)
        XCTAssertEqual(out, [.wentAway, .returned(naturalBreak: true, awayFor: 7200, stretch: 100)])
        XCTAssertFalse(h.events.contains { if case .breakStarted = $0 { return true } else { return false } })
        XCTAssertEqual(h.remaining, 1200)
    }

    func testSleepGapDuringBreakEndsIt() {
        var h = Harness()
        h.run(1200)
        XCTAssertEqual(h.jump(600), [.breakEnded(.short, .completed, stretch: 1200)])
    }

    func testSmartPauseHoldsBreak() {
        var h = Harness()
        let meeting = SchedulerInput(idleSeconds: 0, screenLocked: false, smartPause: .meeting)
        XCTAssertEqual(h.run(1, input: meeting), [.smartPauseStarted(.meeting)])
        h.run(1299, input: meeting)
        XCTAssertFalse(h.events.contains { if case .breakStarted = $0 { return true } else { return false } })
        XCTAssertFalse(h.events.contains(.warningStarted))
        XCTAssertEqual(h.s.status, .smartPaused(.meeting, remaining: 0, breakWaiting: true))
        XCTAssertEqual(h.run(1), [.smartPauseEnded])
        XCTAssertEqual(h.remaining, 90)
        XCTAssertEqual(h.run(30), [.warningStarted])
        XCTAssertTrue(h.run(60).contains(.breakStarted(.short, duration: 20)))
    }

    func testSmartPauseHidesWarning() {
        var h = Harness()
        h.run(1150)
        let sharing = SchedulerInput(idleSeconds: 0, screenLocked: false, smartPause: .screenSharing)
        XCTAssertEqual(h.run(1, input: sharing), [.warningEnded, .smartPauseStarted(.screenSharing)])
    }

    func testManualPauseFreezesAndAutoResumes() {
        var h = Harness()
        h.run(100)
        XCTAssertEqual(h.s.pause(until: h.now.addingTimeInterval(1800), now: h.now), [])
        XCTAssertEqual(h.s.status, .paused(until: h.now.addingTimeInterval(1800)))
        h.run(600, input: idle(0))
        XCTAssertEqual(h.s.lastTickActiveSeconds, 0)
        XCTAssertTrue(h.run(1200).contains(.pauseEnded))
        h.run(1)
        XCTAssertEqual(h.remaining, 1099)
    }

    func testPauseUntilResumed() {
        var h = Harness()
        h.run(1170)
        XCTAssertEqual(h.s.pause(until: nil, now: h.now), [.warningEnded])
        h.run(5000)
        XCTAssertEqual(h.s.status, .paused(until: nil))
        XCTAssertEqual(h.s.resume(now: h.now), [.pauseEnded])
        XCTAssertEqual(h.remaining, 30)
    }

    func testPausedIgnoresIdle() {
        var h = Harness()
        h.s.pause(until: nil, now: h.now)
        XCTAssertEqual(h.run(10, input: idle(1000)), [])
    }

    func testStartBreakNowClearsPause() {
        var h = Harness()
        h.s.pause(until: nil, now: h.now)
        XCTAssertEqual(h.s.startBreakNow(now: h.now), [.breakStarted(.short, duration: 20)])
        h.run(20)
        XCTAssertEqual(h.remaining, 1200)
    }

    func testShorterIntervalClampsRemaining() {
        var s = PauseSettings(); s.workMinutes = 60
        var h = Harness(s)
        h.run(900)
        h.s.settings.workMinutes = 10
        XCTAssertEqual(h.remaining, 600)
    }

    func testSnoozeCountResetsAtMidnight() {
        let lateEvening = testBase.addingTimeInterval(13 * 3600 + 58 * 60) // 23:58 UTC
        var h = Harness(PauseSettings(), start: lateEvening)
        XCTAssertEqual(h.s.snooze(by: 60, now: h.now).0, .snoozed)
        h.s.startBreakNow(now: h.now); h.run(20)
        XCTAssertEqual(h.s.snooze(by: 60, now: h.now).0, .snoozed)
        XCTAssertEqual(h.s.snoozesUsedToday, 2)
        h.run(120)
        XCTAssertTrue(h.events.contains(.newDay))
        XCTAssertEqual(h.s.snoozesUsedToday, 0)
        XCTAssertEqual(h.s.snoozesLeftToday, 3)
    }

    /// A late timer (App Nap) is not sleep: the time counts as work, no "welcome back".
    func testGapWithoutSleepCountsAsWork() {
        var h = Harness()
        h.run(100)
        XCTAssertEqual(h.jump(40), [])
        XCTAssertEqual(h.remaining, 1060)
        XCTAssertEqual(h.s.currentStretch, 140)
    }

    /// Watching a video without touching anything is still screen time, not time away.
    func testVideoPlayingPreventsAway() {
        var h = Harness()
        for i in 1...400 {
            h.clock += 1
            let watching = SchedulerInput(idleSeconds: TimeInterval(i), screenLocked: false, smartPause: nil,
                                          videoPlaying: true)
            h.events += h.s.tick(now: h.now, input: watching)
        }
        XCTAssertFalse(h.events.contains(.wentAway))
        XCTAssertEqual(h.remaining, 800)
    }

    func testLockedScreenIsAwayEvenWithVideo() {
        var h = Harness()
        h.run(10)
        let lockedWithVideo = SchedulerInput(idleSeconds: 0, screenLocked: true, smartPause: nil, videoPlaying: true)
        XCTAssertEqual(h.run(1, input: lockedWithVideo), [.wentAway])
    }
}
