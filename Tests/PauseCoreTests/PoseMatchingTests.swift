import XCTest
@testable import PauseCore

/// Eyes and shoulders can come from different detections: make sure they're the same person.
final class PoseMatchingTests: XCTestCase {
    private let aspect = 16.0 / 9
    // You, close to the camera (as in a real frame: eyes ~0.07 of the width apart).
    private let leftEye = Point2(x: 0.43, y: 0.52)
    private let rightEye = Point2(x: 0.49, y: 0.52)

    private func fits(_ l: Point2, _ r: Point2) -> Bool {
        PoseMatching.shouldersFit(leftEye: leftEye, rightEye: rightEye, leftShoulder: l, rightShoulder: r,
                                  aspect: aspect)
    }

    func testYourOwnShouldersFit() {
        XCTAssertTrue(fits(Point2(x: 0.30, y: 0.12), Point2(x: 0.62, y: 0.12)))
        // Leaning a little to one side still fits.
        XCTAssertTrue(fits(Point2(x: 0.36, y: 0.14), Point2(x: 0.66, y: 0.10)))
    }

    func testShouldersOfSomeoneBehindYouDontFit() {
        // The person lying on the bed behind you: small, off to the side.
        XCTAssertFalse(fits(Point2(x: 0.66, y: 0.30), Point2(x: 0.69, y: 0.28)))
    }

    func testShouldersFarToTheSideDontFit() {
        // Someone your size sitting next to you.
        XCTAssertFalse(fits(Point2(x: 0.70, y: 0.12), Point2(x: 0.98, y: 0.12)))
    }

    func testShouldersAboveTheEyesDontFit() {
        XCTAssertFalse(fits(Point2(x: 0.30, y: 0.70), Point2(x: 0.62, y: 0.70)))
    }

    func testNoseMustBeOnTheSameFace() {
        XCTAssertTrue(PoseMatching.noseFits(Point2(x: 0.465, y: 0.47), leftEye: leftEye, rightEye: rightEye,
                                            aspect: aspect))
        XCTAssertFalse(PoseMatching.noseFits(Point2(x: 0.67, y: 0.31), leftEye: leftEye, rightEye: rightEye,
                                             aspect: aspect))
    }
}
