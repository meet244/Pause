import XCTest
@testable import PauseCore

final class DetectionRulesTests: XCTestCase {
    private let display = "PreventUserIdleDisplaySleep"

    func testVideoInFrontmostApp() {
        let a = [PowerAssertion(pid: 10, processName: "Brave Browser", type: display)]
        XCTAssertTrue(DetectionRules.isVideoPlaying(a, frontmostPID: 10, ownPID: 99))
        XCTAssertFalse(DetectionRules.isVideoPlaying(a, frontmostPID: 11, ownPID: 99))
        XCTAssertFalse(DetectionRules.isVideoPlaying(a, frontmostPID: nil, ownPID: 99))
    }

    func testAmphetamineAndSystemSleepAssertionsIgnored() {
        XCTAssertFalse(DetectionRules.isVideoPlaying(
            [PowerAssertion(pid: 5, processName: "Amphetamine", type: display)], frontmostPID: 5, ownPID: 99))
        XCTAssertFalse(DetectionRules.isVideoPlaying(
            [PowerAssertion(pid: 6, processName: "caffeinate", type: display)], frontmostPID: 6, ownPID: 99))
        XCTAssertFalse(DetectionRules.isVideoPlaying(
            [PowerAssertion(pid: 7, processName: "Claude", type: "NoIdleSleepAssertion")], frontmostPID: 7, ownPID: 99))
        XCTAssertFalse(DetectionRules.isVideoPlaying(
            [PowerAssertion(pid: 8, processName: "Safari", type: "PreventUserIdleSystemSleep")], frontmostPID: 8, ownPID: 99))
        XCTAssertFalse(DetectionRules.isVideoPlaying(
            [PowerAssertion(pid: 99, processName: "Pause", type: display)], frontmostPID: 99, ownPID: 99))
    }

    func testScreenSharing() {
        XCTAssertTrue(DetectionRules.isScreenSharing(runningProcessNames: ["CptHost", "Finder"]))
        XCTAssertTrue(DetectionRules.isScreenSharing(runningProcessNames: ["screensharingd"]))
        XCTAssertFalse(DetectionRules.isScreenSharing(runningProcessNames: ["Finder", "ScreenTimeAgent", "cameracaptured"]))
    }

    /// Safari plays video in a WebKit helper that asserts on behalf of the Safari app.
    func testVideoOnBehalfOfFrontmostApp() {
        let a = [PowerAssertion(pid: 50, processName: "com.apple.WebKit.GPU", type: display, onBehalfOf: 10)]
        XCTAssertTrue(DetectionRules.isVideoPlaying(a, frontmostPID: 10, ownPID: 99))
        XCTAssertFalse(DetectionRules.isVideoPlaying(a, frontmostPID: 11, ownPID: 99))
    }
}
