import XCTest
@testable import PauseCore

final class SettingsTests: XCTestCase {
    func testDefaults() {
        let s = PauseSettings()
        XCTAssertEqual(s.workInterval, 1200)
        XCTAssertEqual(s.shortBreak, 20)
        XCTAssertEqual(s.longBreak, 300)
        XCTAssertEqual(s.longBreakEvery, 4)
        XCTAssertTrue(s.longBreaksEnabled)
        XCTAssertEqual(s.warningSeconds, 60)
        XCTAssertEqual(s.strictness, .balanced)
        XCTAssertEqual(s.nudges[.blink], NudgeSetting(enabled: true, intervalMinutes: 10))
        XCTAssertEqual(s.nudges[.posture], NudgeSetting(enabled: true, intervalMinutes: 30))
        XCTAssertEqual(s.nudges[.water]?.enabled, false)
        XCTAssertEqual(s.nudges[.water]?.intervalMinutes, 45)
        XCTAssertTrue(s.pauseForMeetings)
        XCTAssertEqual(s.meetingTrigger, .cameraOrMic)
        XCTAssertTrue(s.pauseForScreenSharing)
        XCTAssertFalse(s.pauseForVideo)
        XCTAssertEqual(s.idleThreshold, 300)
        XCTAssertTrue(s.countAwayAsBreak)
        XCTAssertEqual(s.soundVolume, 0.7)
    }

    func testStrictnessRules() {
        XCTAssertNil(Strictness.casual.snoozesPerBreak)
        XCTAssertNil(Strictness.casual.snoozesPerDay)
        XCTAssertEqual(Strictness.casual.skipDelay, 0)
        XCTAssertEqual(Strictness.balanced.snoozesPerBreak, 1)
        XCTAssertEqual(Strictness.balanced.snoozesPerDay, 3)
        XCTAssertEqual(Strictness.balanced.skipDelay, 5)
        XCTAssertEqual(Strictness.hardcore.snoozesPerBreak, 0)
        XCTAssertEqual(Strictness.hardcore.snoozesPerDay, 0)
        XCTAssertNil(Strictness.hardcore.skipDelay)
    }

    func testDecodingMissingKeysUsesDefaults() throws {
        let json = #"{"workMinutes":30}"#.data(using: .utf8)!
        let s = try JSONDecoder().decode(PauseSettings.self, from: json)
        XCTAssertEqual(s.workMinutes, 30)
        XCTAssertEqual(s.shortBreakSeconds, 20)
        XCTAssertEqual(s.nudges[.blink]?.intervalMinutes, 10)
    }

    func testRoundTrip() throws {
        var s = PauseSettings()
        s.strictness = .hardcore
        s.nudges[.water] = NudgeSetting(enabled: true, intervalMinutes: 20)
        let back = try JSONDecoder().decode(PauseSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
    }

    func testDebugOverride() {
        var s = PauseSettings()
        s.debugWorkSeconds = 30
        XCTAssertEqual(s.workInterval, 30)
    }

    func testMenuBarStyleDefaultsToIconAndTime() {
        XCTAssertEqual(PauseSettings().menuBarStyle, .iconAndTime)
    }

    func testOldIconOnlySettingStillLoads() throws {
        let s = try JSONDecoder().decode(PauseSettings.self, from: Data(#"{"menuBarShowsTime":false}"#.utf8))
        XCTAssertEqual(s.menuBarStyle, .iconOnly)
    }

    func testTimeOnlyRoundTrip() throws {
        var s = PauseSettings()
        s.menuBarStyle = .timeOnly
        let back = try JSONDecoder().decode(PauseSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.menuBarStyle, .timeOnly)
    }
}
