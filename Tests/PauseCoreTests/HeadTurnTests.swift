import XCTest
@testable import PauseCore

final class HeadTurnTests: XCTestCase {
    private func sample(noseX: Double?) -> PostureSample {
        PostureSample(leftEye: Point2(x: 0.45, y: 0.6), rightEye: Point2(x: 0.55, y: 0.6),
                      leftShoulder: Point2(x: 0.3, y: 0.3), rightShoulder: Point2(x: 0.7, y: 0.3),
                      aspect: 16 / 9, nose: noseX.map { Point2(x: $0, y: 0.55) })
    }

    func testNoseBetweenTheEyesIsFacingTheCamera() throws {
        let m = PostureMetrics(sample: sample(noseX: 0.5))
        XCTAssertEqual(try XCTUnwrap(m.turn), 0, accuracy: 1e-9)
    }

    func testTurnIsMeasuredInEyeSpacings() throws {
        let m = PostureMetrics(sample: sample(noseX: 0.53))
        XCTAssertEqual(try XCTUnwrap(m.turn), 0.3, accuracy: 1e-9)
        XCTAssertNil(PostureMetrics(sample: sample(noseX: nil)).turn)
    }

    func testTurnedAwayComparedWithCalibration() {
        let baseline = PostureMetrics(sample: sample(noseX: 0.505))   // calibrated slightly turned
        XCTAssertFalse(PostureEvaluator.isTurnedAway(PostureMetrics(sample: sample(noseX: 0.51)), baseline: baseline))
        XCTAssertTrue(PostureEvaluator.isTurnedAway(PostureMetrics(sample: sample(noseX: 0.53)), baseline: baseline))
        XCTAssertTrue(PostureEvaluator.isTurnedAway(PostureMetrics(sample: sample(noseX: 0.48)), baseline: baseline))
        // No nose found: can't tell, so the frame counts.
        XCTAssertFalse(PostureEvaluator.isTurnedAway(PostureMetrics(sample: sample(noseX: nil)), baseline: baseline))
    }

    func testOldCalibrationLeavesNothingOut() {
        let old = PostureMetrics(eyeY: 0.6, faceSize: 0.17, headTilt: 0, headHeight: nil, shoulderTilt: nil)
        XCTAssertFalse(PostureEvaluator.isTurnedAway(PostureMetrics(sample: sample(noseX: 0.55)), baseline: old))
    }

    func testOldBaselineWithoutTurnStillDecodes() throws {
        let old = #"{"eyeY":0.6,"faceSize":0.17,"headTilt":0}"#
        let m = try JSONDecoder().decode(PostureMetrics.self, from: Data(old.utf8))
        XCTAssertNil(m.turn)
    }

    func testRetrySoonAfterLookingAway() {
        var clock = PostureCheckClock()
        clock.retry(in: 60, intervalMinutes: 5)
        XCTAssertFalse(clock.tick(activeSeconds: 59, intervalMinutes: 5, allowed: true))
        XCTAssertTrue(clock.tick(activeSeconds: 1, intervalMinutes: 5, allowed: true))
    }
}
