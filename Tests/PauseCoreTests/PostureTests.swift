import XCTest
@testable import PauseCore

final class PostureTests: XCTestCase {
    /// Eyes at y 0.6, shoulders at y 0.3, square frame.
    private func upright(aspect: Double = 1) -> PostureSample {
        PostureSample(leftEye: Point2(x: 0.4, y: 0.6), rightEye: Point2(x: 0.6, y: 0.6),
                      leftShoulder: Point2(x: 0.3, y: 0.3), rightShoulder: Point2(x: 0.7, y: 0.3), aspect: aspect)
    }

    private var baseline: PostureMetrics { PostureMetrics(sample: upright()) }

    // MARK: Measurements

    func testMetricsFromSample() {
        let m = baseline
        XCTAssertEqual(m.eyeY, 0.6, accuracy: 1e-9)
        XCTAssertEqual(m.faceSize, 0.2, accuracy: 1e-9)
        XCTAssertEqual(m.headTilt, 0, accuracy: 1e-9)
        XCTAssertEqual(m.headHeight!, 0.75, accuracy: 1e-9)
        XCTAssertEqual(m.shoulderTilt!, 0, accuracy: 1e-9)
    }

    func testTiltUsesAspectRatio() {
        // On a 16:9 frame a 0.1 x-step is wider than a 0.1 y-step.
        var s = upright(aspect: 16.0 / 9.0)
        s.rightEye = Point2(x: 0.6, y: 0.6 + 0.2 * 16.0 / 9.0 * tan(10 * .pi / 180))
        XCTAssertEqual(PostureMetrics(sample: s).headTilt, 10, accuracy: 0.01)
    }

    func testFaceOnlySampleHasNoShoulderMetrics() {
        var s = upright()
        s.leftShoulder = nil
        s.rightShoulder = nil
        let m = PostureMetrics(sample: s)
        XCTAssertNil(m.headHeight)
        XCTAssertNil(m.shoulderTilt)
    }

    func testMedianIgnoresOutlier() {
        var odd = upright()
        odd.leftEye.y = 0.2
        odd.rightEye.y = 0.2
        let all = [upright(), upright(), odd].map(PostureMetrics.init(sample:))
        XCTAssertEqual(PostureMetrics.median(all)!.eyeY, 0.6, accuracy: 1e-9)
        XCTAssertNil(PostureMetrics.median([]))
    }

    // MARK: Verdict

    func testSamePostureIsPerfect() {
        let v = PostureEvaluator.evaluate(baseline, baseline: baseline, sensitivity: .normal)
        XCTAssertEqual(v.score, 100)
        XCTAssertEqual(v.issues, [])
        XCTAssertTrue(v.isGood)
    }

    func testSlouchingIsCaught() {
        var s = upright()
        s.leftEye.y = 0.54   // head sinks toward the shoulders: 0.75 → 0.6 shoulder widths
        s.rightEye.y = 0.54
        let v = PostureEvaluator.evaluate(PostureMetrics(sample: s), baseline: baseline, sensitivity: .normal)
        XCTAssertEqual(v.issues.first, .slouching)
        XCTAssertLessThan(v.score, 85)
        XCTAssertFalse(v.isGood)
    }

    func testGentleIgnoresSmallSlouchStrictCatchesIt() {
        var s = upright()
        s.leftEye.y = 0.57   // 10% lower head
        s.rightEye.y = 0.57
        let m = PostureMetrics(sample: s)
        XCTAssertFalse(PostureEvaluator.evaluate(m, baseline: baseline, sensitivity: .gentle).issues.contains(.slouching))
        XCTAssertTrue(PostureEvaluator.evaluate(m, baseline: baseline, sensitivity: .strict).issues.contains(.slouching))
    }

    func testLeaningInIsCaught() {
        var s = upright()
        s.leftEye.x = 0.375   // eyes 25% further apart: face closer to the screen
        s.rightEye.x = 0.625
        let v = PostureEvaluator.evaluate(PostureMetrics(sample: s), baseline: baseline, sensitivity: .normal)
        XCTAssertTrue(v.issues.contains(.leaningIn))
    }

    func testTiltedHeadIsCaught() {
        var s = upright()
        s.rightEye.y = 0.6 + 0.2 * tan(16 * .pi / 180)
        let v = PostureEvaluator.evaluate(PostureMetrics(sample: s), baseline: baseline, sensitivity: .normal)
        XCTAssertTrue(v.issues.contains(.headTilted))
    }

    func testUnevenShouldersAreCaught() {
        var s = upright()
        s.rightShoulder!.y = 0.3 + 0.4 * tan(12 * .pi / 180)
        let v = PostureEvaluator.evaluate(PostureMetrics(sample: s), baseline: baseline, sensitivity: .normal)
        XCTAssertTrue(v.issues.contains(.shouldersUneven))
    }

    func testFaceOnlySlouchUsesEyeHeight() {
        var s = upright()
        s.leftShoulder = nil
        s.rightShoulder = nil
        s.leftEye.y = 0.5
        s.rightEye.y = 0.5
        let v = PostureEvaluator.evaluate(PostureMetrics(sample: s), baseline: baseline, sensitivity: .normal)
        XCTAssertEqual(v.issues.first, .slouching)
    }

    func testWorstIssueComesFirst() {
        var s = upright()
        s.leftEye = Point2(x: 0.35, y: 0.5)   // big slouch and leaning in
        s.rightEye = Point2(x: 0.65, y: 0.5)
        let v = PostureEvaluator.evaluate(PostureMetrics(sample: s), baseline: baseline, sensitivity: .normal)
        XCTAssertEqual(Set(v.issues), [.slouching, .leaningIn])
        XCTAssertGreaterThanOrEqual(v.score, 0)
    }

    func testAdvice() {
        XCTAssertEqual(PostureIssue.slouching.advice, "Sit up straight")
        XCTAssertEqual(PostureIssue.leaningIn.advice, "Lean back from the screen")
        XCTAssertEqual(PostureIssue.headTilted.advice, "Level your head")
        XCTAssertEqual(PostureIssue.shouldersUneven.advice, "Even out your shoulders")
    }

    // MARK: Check timing

    func testCheckDueAfterIntervalOfActiveTime() {
        var clock = PostureCheckClock()
        var due: [Int] = []
        for i in 1...700 where clock.tick(activeSeconds: 1, intervalMinutes: 5, allowed: true) { due.append(i) }
        XCTAssertEqual(due, [300, 600])
    }

    func testCheckWaitsWhileNotAllowed() {
        var clock = PostureCheckClock()
        for _ in 0..<400 { XCTAssertFalse(clock.tick(activeSeconds: 1, intervalMinutes: 5, allowed: false)) }
        XCTAssertTrue(clock.tick(activeSeconds: 1, intervalMinutes: 5, allowed: true))
    }

    func testCheckClockReset() {
        var clock = PostureCheckClock()
        for _ in 0..<290 { _ = clock.tick(activeSeconds: 1, intervalMinutes: 5, allowed: true) }
        clock.reset()
        for _ in 0..<290 { XCTAssertFalse(clock.tick(activeSeconds: 1, intervalMinutes: 5, allowed: true)) }
    }

    // MARK: Storage

    func testSettingsDefaultsAndDecoding() throws {
        let s = PauseSettings()
        XCTAssertFalse(s.postureCoachEnabled)
        XCTAssertEqual(s.postureCheckMinutes, 5)
        XCTAssertEqual(s.postureSensitivity, .normal)
        XCTAssertNil(s.postureBaseline)
        var changed = s
        changed.postureBaseline = baseline
        let back = try JSONDecoder().decode(PauseSettings.self, from: JSONEncoder().encode(changed))
        XCTAssertEqual(back.postureBaseline, baseline)
    }

    func testOldStatsFilesStillLoad() throws {
        let json = #"{"days":{"2026-12-03":{"day":"2026-12-03","screenTime":60,"breaksTaken":1,"naturalBreaks":0,"breaksSkipped":0,"snoozes":0,"overruns":[],"longestStretch":60}}}"#
        let store = try JSONDecoder().decode(StatsStore.self, from: Data(json.utf8))
        XCTAssertEqual(store.day("2026-12-03").breaksTaken, 1)
        XCTAssertEqual(store.day("2026-12-03").postureChecks, 0)
        XCTAssertEqual(store.day("2026-12-03").postureGood, 0)
    }

    // MARK: Really bad posture and recovery

    func testVeryCloseToScreenIsSevere() {
        var s = upright()
        s.leftEye.x = 0.36    // eyes 40% further apart: face much closer
        s.rightEye.x = 0.64
        let v = PostureEvaluator.evaluate(PostureMetrics(sample: s), baseline: baseline, sensitivity: .normal)
        XCTAssertEqual(v.issues.first, .leaningIn)
        XCTAssertTrue(v.isSevere)
    }

    func testMildSlouchIsNotSevere() {
        var s = upright()
        s.leftEye.y = 0.54
        s.rightEye.y = 0.54
        let v = PostureEvaluator.evaluate(PostureMetrics(sample: s), baseline: baseline, sensitivity: .normal)
        XCTAssertFalse(v.isGood)
        XCTAssertFalse(v.isSevere)
    }

    func testGoodPostureIsNeverSevere() {
        XCTAssertFalse(PostureEvaluator.evaluate(baseline, baseline: baseline, sensitivity: .normal).isSevere)
    }

    private func verdict(good: Bool) -> PostureVerdict {
        good ? PostureVerdict(score: 95, issues: [], severity: 0)
             : PostureVerdict(score: 40, issues: [.leaningIn], severity: 2.2)
    }

    func testRecoveredAfterHoldingGoodPosture() {
        var r = PostureRecovery(started: testBase)
        XCTAssertEqual(r.update(verdict(good: false), at: testBase.addingTimeInterval(1)), .correcting)
        XCTAssertEqual(r.update(verdict(good: true), at: testBase.addingTimeInterval(2)), .correcting)
        XCTAssertEqual(r.update(verdict(good: true), at: testBase.addingTimeInterval(3.0)), .correcting)
        XCTAssertEqual(r.update(verdict(good: true), at: testBase.addingTimeInterval(3.6)), .recovered)
    }

    func testSlippingBackRestartsTheHold() {
        var r = PostureRecovery(started: testBase)
        _ = r.update(verdict(good: true), at: testBase.addingTimeInterval(1))
        _ = r.update(verdict(good: false), at: testBase.addingTimeInterval(2))
        XCTAssertEqual(r.update(verdict(good: true), at: testBase.addingTimeInterval(2.2)), .correcting)
        XCTAssertEqual(r.update(verdict(good: true), at: testBase.addingTimeInterval(3.0)), .correcting)
        XCTAssertEqual(r.update(verdict(good: true), at: testBase.addingTimeInterval(3.8)), .recovered)
    }

    func testRecoveryGivesUpAfterNinetySeconds() {
        var r = PostureRecovery(started: testBase)
        XCTAssertEqual(r.update(verdict(good: false), at: testBase.addingTimeInterval(89)), .correcting)
        XCTAssertEqual(r.update(verdict(good: false), at: testBase.addingTimeInterval(90)), .timedOut)
    }

    func testProgressTowardGoodPosture() {
        XCTAssertEqual(PostureRecovery.progress(of: verdict(good: true)), 1, accuracy: 1e-9)
        XCTAssertEqual(PostureRecovery.progress(of: PostureVerdict(score: 40, issues: [.leaningIn], severity: 2)), 0, accuracy: 1e-9)
        XCTAssertEqual(PostureRecovery.progress(of: PostureVerdict(score: 70, issues: [.leaningIn], severity: 1.5)), 0.5, accuracy: 1e-9)
    }

    // MARK: Distance from the screen

    /// Eyes `spacing` apart (share of frame width) on a 4:3 frame seen through a 70° camera.
    private func atDistance(spacing: Double) -> PostureMetrics {
        PostureMetrics(sample: PostureSample(
            leftEye: Point2(x: 0.5 - spacing / 2, y: 0.6), rightEye: Point2(x: 0.5 + spacing / 2, y: 0.6),
            leftShoulder: Point2(x: 0.3, y: 0.3), rightShoulder: Point2(x: 0.7, y: 0.3),
            aspect: 4.0 / 3.0, horizontalFOV: 70))
    }

    func testDistanceFromEyeSpacing() {
        // 6.3 cm eyes, 70° view: 0.09 of the frame width ≈ 50 cm away.
        XCTAssertEqual(atDistance(spacing: 0.09).distanceCm!, 50.0, accuracy: 0.2)
        XCTAssertEqual(atDistance(spacing: 0.045).distanceCm!, 100.0, accuracy: 0.4)
    }

    func testNoFieldOfViewMeansNoDistance() {
        XCTAssertNil(baseline.distanceCm)
    }

    func testTooCloseIsSevere() {
        let base = atDistance(spacing: 0.075)          // ~60 cm when calibrated
        let close = atDistance(spacing: 0.1184)        // ~38 cm now
        XCTAssertEqual(close.distanceCm!, 38, accuracy: 0.5)
        let v = PostureEvaluator.evaluate(close, baseline: base, sensitivity: .normal, minDistanceCm: 50)
        XCTAssertTrue(v.issues.contains(.tooClose))
        XCTAssertTrue(v.isSevere)
        XCTAssertEqual(PostureIssue.tooClose.advice, "Move back from the screen")
    }

    func testJustTooCloseStillCounts() {
        let base = atDistance(spacing: 0.0918)         // ~49 cm, calibrated the same
        let v = PostureEvaluator.evaluate(base, baseline: base, sensitivity: .normal, minDistanceCm: 50)
        XCTAssertEqual(v.issues, [.tooClose])
        XCTAssertTrue(v.isSevere)
    }

    func testFarEnoughIsFine() {
        let base = atDistance(spacing: 0.075)          // ~60 cm
        let v = PostureEvaluator.evaluate(base, baseline: base, sensitivity: .normal, minDistanceCm: 50)
        XCTAssertTrue(v.isGood)
    }

    func testDistanceCheckOff() {
        let close = atDistance(spacing: 0.1184)
        let v = PostureEvaluator.evaluate(close, baseline: close, sensitivity: .normal, minDistanceCm: nil)
        XCTAssertFalse(v.issues.contains(.tooClose))
    }

    func testDistanceSettingsDefaults() {
        let s = PauseSettings()
        XCTAssertTrue(s.checkScreenDistance)
        XCTAssertEqual(s.minScreenDistanceCm, 50)
    }

    // MARK: Level shoulders

    private func shoulders(tilt degrees: Double) -> PostureMetrics {
        var s = upright()
        s.rightShoulder!.y = 0.3 + 0.4 * tan(degrees * .pi / 180)
        s.leftEye.y = 0.6 + 0.2 * tan(degrees * .pi / 180) / 2   // keep the head height about the same
        s.rightEye.y = s.leftEye.y
        return PostureMetrics(sample: s)
    }

    /// Sitting straight means level shoulders, even if they were tilted when you calibrated.
    func testTiltedShouldersCountEvenIfCalibratedTilted() {
        let tilted = shoulders(tilt: 10)
        let v = PostureEvaluator.evaluate(tilted, baseline: tilted, sensitivity: .normal)
        XCTAssertTrue(v.issues.contains(.shouldersUneven))
    }

    func testNearlyLevelShouldersAreFine() {
        let v = PostureEvaluator.evaluate(shoulders(tilt: 3), baseline: baseline, sensitivity: .normal)
        XCTAssertFalse(v.issues.contains(.shouldersUneven))
    }

    func testLevelThresholdFollowsSensitivity() {
        let seven = shoulders(tilt: 7)
        XCTAssertTrue(PostureEvaluator.evaluate(seven, baseline: seven, sensitivity: .normal).issues.contains(.shouldersUneven))
        XCTAssertFalse(PostureEvaluator.evaluate(seven, baseline: seven, sensitivity: .gentle).issues.contains(.shouldersUneven))
        let four = shoulders(tilt: 4)
        XCTAssertTrue(PostureEvaluator.evaluate(four, baseline: four, sensitivity: .strict).issues.contains(.shouldersUneven))
    }

    // MARK: Backing off when nobody is in view

    /// Seconds of allowed active time until the next check comes due.
    private func secondsUntilDue(_ clock: inout PostureCheckClock, interval: Int = 5) -> Int {
        var n = 0
        repeat { n += 1 } while !clock.tick(activeSeconds: 1, intervalMinutes: interval, allowed: true) && n < 10_000
        return n
    }

    func testEachMissDoublesTheWait() {
        var clock = PostureCheckClock()
        XCTAssertEqual(secondsUntilDue(&clock), 300)
        clock.nobodySeen()
        XCTAssertEqual(secondsUntilDue(&clock), 600)
        clock.nobodySeen()
        XCTAssertEqual(secondsUntilDue(&clock), 1200)
        clock.nobodySeen()
        XCTAssertEqual(secondsUntilDue(&clock), 2400)
    }

    func testBackoffStopsAtAnHour() {
        var clock = PostureCheckClock()
        for _ in 0..<6 { clock.nobodySeen() }
        XCTAssertEqual(secondsUntilDue(&clock), 3600)
        XCTAssertEqual(clock.currentIntervalMinutes(base: 5), 60)
    }

    func testSeeingYouAgainResetsTheWait() {
        var clock = PostureCheckClock()
        clock.nobodySeen()
        clock.nobodySeen()
        clock.personSeen()
        XCTAssertEqual(secondsUntilDue(&clock), 300)
        XCTAssertEqual(clock.currentIntervalMinutes(base: 5), 5)
    }

    func testRemainingTimeUntilNextCheck() {
        var clock = PostureCheckClock()
        clock.nobodySeen()
        for _ in 0..<120 { _ = clock.tick(activeSeconds: 1, intervalMinutes: 5, allowed: true) }
        XCTAssertEqual(clock.secondsUntilNext(intervalMinutes: 5), 480)
    }

    // MARK: Distance from calibration

    func testCalibrationSuggestsMinimumDistance() {
        XCTAssertEqual(PostureEvaluator.suggestedMinimumDistance(calibratedAt: 62), 55)
        XCTAssertEqual(PostureEvaluator.suggestedMinimumDistance(calibratedAt: 45), 40)
        XCTAssertEqual(PostureEvaluator.suggestedMinimumDistance(calibratedAt: 80), 70)
    }

    func testSuggestedMinimumStaysInRange() {
        XCTAssertEqual(PostureEvaluator.suggestedMinimumDistance(calibratedAt: 27), 30)
        XCTAssertEqual(PostureEvaluator.suggestedMinimumDistance(calibratedAt: 120), 80)
        XCTAssertNil(PostureEvaluator.suggestedMinimumDistance(calibratedAt: nil))
    }
}
