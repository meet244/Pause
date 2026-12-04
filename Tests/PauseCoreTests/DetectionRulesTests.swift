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

final class MicRulesTests: XCTestCase {
    func testSystemServicesNeverCountAsACall() {
        XCTAssertFalse(DetectionRules.isAppRecording(executablePath: "/usr/libexec/historicalaudiod", name: "historicalaudiod"))
        XCTAssertFalse(DetectionRules.isAppRecording(
            executablePath: "/System/Library/PrivateFrameworks/CoreSpeech.framework/corespeechd", name: "corespeechd"))
        XCTAssertFalse(DetectionRules.isAppRecording(executablePath: nil, name: ""))
        XCTAssertTrue(DetectionRules.isAppRecording(
            executablePath: "/System/Applications/FaceTime.app/Contents/MacOS/FaceTime", name: "FaceTime"))
        XCTAssertTrue(DetectionRules.isAppRecording(
            executablePath: "/Applications/zoom.us.app/Contents/MacOS/zoom.us", name: "zoom.us"))
    }

    func testShortMicUseIsNotACall() {
        var mic = MicSteadiness()
        let t = Date(timeIntervalSince1970: 0)
        for s in stride(from: 0, through: 30, by: 5) {
            XCTAssertFalse(mic.update(micOn: true, now: t.addingTimeInterval(TimeInterval(s))))
        }
        XCTAssertFalse(mic.update(micOn: false, now: t.addingTimeInterval(50)))
        XCTAssertFalse(mic.update(micOn: true, now: t.addingTimeInterval(55)))
        XCTAssertFalse(mic.update(micOn: true, now: t.addingTimeInterval(100)))
    }

    func testMicOnForAMinuteIsACall() {
        var mic = MicSteadiness()
        let t = Date(timeIntervalSince1970: 0)
        var last = false
        for s in stride(from: 0, through: 60, by: 5) { last = mic.update(micOn: true, now: t.addingTimeInterval(TimeInterval(s))) }
        XCTAssertTrue(last)
        // One missed poll doesn't end the call...
        XCTAssertTrue(mic.update(micOn: false, now: t.addingTimeInterval(65)))
        // ...but a long silence does.
        XCTAssertFalse(mic.update(micOn: false, now: t.addingTimeInterval(80)))
    }
}
