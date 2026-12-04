import XCTest
@testable import PauseCore

/// Fixes from the full app review.
final class ReviewFixTests: XCTestCase {
    private func meeting(idle: TimeInterval) -> SchedulerInput {
        SchedulerInput(idleSeconds: idle, screenLocked: false, smartPause: .meeting)
    }

    func testSittingStillInAMeetingIsNotAway() {
        var h = Harness()
        h.run(100)
        for i in 1...600 {
            h.clock += 1
            h.events += h.s.tick(now: h.now, input: meeting(idle: TimeInterval(i)))
        }
        XCTAssertFalse(h.events.contains(.wentAway))
        if case .smartPaused = h.s.status {} else { XCTFail("expected smart pause, got \(h.s.status)") }
    }

    func testSnoozeWhileHeldMovesTheBreakBack() {
        var h = Harness()
        h.run(1300, input: meeting(idle: 0))
        XCTAssertEqual(h.s.status, .smartPaused(.meeting, remaining: 0, breakWaiting: true))
        let (result, _) = h.s.snooze(by: 900, now: h.now)
        XCTAssertEqual(result, .snoozed)
        h.run(1, input: meeting(idle: 0))
        XCTAssertEqual(h.s.status, .smartPaused(.meeting, remaining: 899, breakWaiting: false))
        h.run(1)   // call ends
        XCTAssertEqual(h.remaining, 898)
    }

    func testChangingAnotherSettingKeepsASnooze() {
        var h = Harness()
        h.run(1150)
        _ = h.s.snooze(by: 900, now: h.now)
        var changed = h.s.settings
        changed.soundsEnabled = false
        h.s.settings = changed
        XCTAssertEqual(h.remaining, 950)
        changed.workMinutes = 10
        h.s.settings = changed
        XCTAssertEqual(h.remaining, 600)
    }

    func testIdleAfterTimedPauseKeepsWorkFromBeforeIt() {
        var h = Harness()
        h.run(600)
        _ = h.s.pause(until: h.now.addingTimeInterval(60), now: h.now)
        h.run(60, input: idle(0))
        // Pause has ended; you were already idle for 10 minutes.
        h.clock += 1
        h.events += h.s.tick(now: h.now, input: idle(600))
        XCTAssertTrue(h.events.contains(.wentAway))
        XCTAssertEqual(h.s.currentStretch, 600)
    }

    func testLateWakeNoticeWithDarkScreenStillCountsAsAway() {
        var h = Harness()
        h.run(100)
        let dark = SchedulerInput(idleSeconds: 0, screenLocked: true, smartPause: nil)
        let out = h.jump(3600, input: dark)
        XCTAssertEqual(out, [.wentAway])
        XCTAssertEqual(h.s.status, .away(since: testBase.addingTimeInterval(100)))
    }

    func testBreakWaitsForAPauseInTyping() {
        var h = Harness()
        h.run(1199)
        let typing = SchedulerInput(idleSeconds: 0, screenLocked: false, smartPause: nil, secondsSinceTyping: 0.3)
        XCTAssertFalse(h.run(3, input: typing).contains(.breakStarted(.short, duration: 20)))
        let stopped = SchedulerInput(idleSeconds: 0, screenLocked: false, smartPause: nil, secondsSinceTyping: 3)
        XCTAssertEqual(h.run(1, input: stopped), [.warningEnded, .breakStarted(.short, duration: 20)])
    }

    func testTypingWaitHasALimit() {
        var h = Harness()
        h.run(1199)
        let typing = SchedulerInput(idleSeconds: 0, screenLocked: false, smartPause: nil, secondsSinceTyping: 0.3)
        let out = h.run(Int(BreakScheduler.maxTypingWait) + 2, input: typing)
        XCTAssertTrue(out.contains(.breakStarted(.short, duration: 20)))
    }

    func testUnreadableStatsFileIsKeptAside() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("stats.json")
        try Data("not json".utf8).write(to: url)
        XCTAssertEqual(StatsStore.load(from: url, now: testBase), StatsStore())
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let aside = dir.appendingPathComponent("stats-unreadable-\(Int(testBase.timeIntervalSince1970)).json")
        XCTAssertEqual(try Data(contentsOf: aside), Data("not json".utf8))
    }

    func testOldMeetingTriggerMovesToNewDefault() throws {
        let old = #"{"meetingTrigger":"camera"}"#
        let s = try JSONDecoder().decode(PauseSettings.self, from: Data(old.utf8))
        XCTAssertEqual(s.meetingTrigger, .cameraOrMic)
    }
}

final class BreakInterruptTests: XCTestCase {
    func testCallStartingMidBreakHoldsTheBreakForLater() {
        var h = Harness()
        h.run(1200)
        h.run(5)
        let call = SchedulerInput(idleSeconds: 0, screenLocked: false, smartPause: .meeting)
        XCTAssertEqual(h.run(1, input: call), [.breakEnded(.short, .interrupted, stretch: 1200),
                                               .smartPauseStarted(.meeting)])
        XCTAssertEqual(h.s.status, .smartPaused(.meeting, remaining: 0, breakWaiting: true))
        h.run(600, input: call)
        XCTAssertEqual(h.run(1), [.smartPauseEnded])
        XCTAssertEqual(h.remaining, 90)
        let rest = h.run(91)
        XCTAssertTrue(rest.contains(.breakStarted(.short, duration: 20)))
    }

    func testBreakStartedDuringACallStaysUp() {
        var h = Harness()
        let call = SchedulerInput(idleSeconds: 0, screenLocked: false, smartPause: .meeting)
        h.run(10, input: call)
        _ = h.s.startBreakNow(now: h.now)
        let out = h.run(5, input: call)
        XCTAssertFalse(out.contains { if case .breakEnded = $0 { return true } else { return false } })
    }
}
