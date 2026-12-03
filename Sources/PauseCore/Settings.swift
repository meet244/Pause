import Foundation

/// How firmly breaks are enforced.
public enum Strictness: String, Codable, CaseIterable, Sendable {
    case casual, balanced, hardcore

    /// Snoozes allowed for one upcoming break. `nil` = unlimited.
    public var snoozesPerBreak: Int? {
        switch self {
        case .casual: return nil
        case .balanced: return 1
        case .hardcore: return 0
        }
    }

    /// Snoozes allowed per day. `nil` = unlimited.
    public var snoozesPerDay: Int? {
        switch self {
        case .casual: return nil
        case .balanced: return 3
        case .hardcore: return 0
        }
    }

    /// Seconds into a break before Skip is available. `nil` = no Skip at all.
    public var skipDelay: TimeInterval? {
        switch self {
        case .casual: return 0
        case .balanced: return 5
        case .hardcore: return nil
        }
    }

    public var title: String {
        switch self {
        case .casual: return "Casual"
        case .balanced: return "Balanced"
        case .hardcore: return "Hardcore"
        }
    }
}

public enum NudgeKind: String, Codable, CaseIterable, CodingKeyRepresentable, Sendable {
    case blink, posture, water
}

public struct NudgeSetting: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var intervalMinutes: Int

    public init(enabled: Bool, intervalMinutes: Int) {
        self.enabled = enabled
        self.intervalMinutes = intervalMinutes
    }
}

public enum MeetingTrigger: String, Codable, CaseIterable, Sendable {
    case camera, cameraOrMic
}

public struct PauseSettings: Codable, Equatable, Sendable {
    public static let defaultNudges: [NudgeKind: NudgeSetting] = [
        .blink: NudgeSetting(enabled: true, intervalMinutes: 10),
        .posture: NudgeSetting(enabled: true, intervalMinutes: 30),
        .water: NudgeSetting(enabled: false, intervalMinutes: 45),
    ]

    public var workMinutes = 20
    public var shortBreakSeconds = 20
    public var longBreaksEnabled = true
    public var longBreakEvery = 4
    public var longBreakMinutes = 5
    /// Seconds before a break that the "almost time" pop-up appears. 0 = off.
    public var warningSeconds = 60
    public var keepBreakUntilBack = false
    public var strictness: Strictness = .balanced
    public var soundsEnabled = true
    public var soundVolume = 0.7
    public var menuBarShowsTime = true
    public var launchAtLogin = false
    public var nudges: [NudgeKind: NudgeSetting] = PauseSettings.defaultNudges
    public var pauseForMeetings = true
    public var meetingTrigger: MeetingTrigger = .camera
    public var pauseForScreenSharing = true
    public var pauseForVideo = false
    public var idleThresholdMinutes = 5
    public var countAwayAsBreak = true
    public var hasCompletedOnboarding = false
    /// Camera posture checks (off until you turn them on and calibrate).
    public var postureCoachEnabled = false
    public var postureCheckMinutes = 5
    public var postureSensitivity: PostureSensitivity = .normal
    /// Your "sitting well" posture, captured by Calibrate.
    public var postureBaseline: PostureMetrics?
    /// Camera checks also warn when you sit closer than this to the screen.
    public var checkScreenDistance = true
    public var minScreenDistanceCm = 50
    /// Testing aid: overrides the work interval in seconds.
    public var debugWorkSeconds: Int?

    public init() {}

    public var workInterval: TimeInterval {
        if let debug = debugWorkSeconds, debug > 0 { return TimeInterval(debug) }
        return TimeInterval(workMinutes * 60)
    }
    public var shortBreak: TimeInterval { TimeInterval(shortBreakSeconds) }
    public var longBreak: TimeInterval { TimeInterval(longBreakMinutes * 60) }
    public var idleThreshold: TimeInterval { TimeInterval(idleThresholdMinutes * 60) }

    public func nudge(_ kind: NudgeKind) -> NudgeSetting {
        nudges[kind] ?? PauseSettings.defaultNudges[kind]!
    }

    private enum CodingKeys: String, CodingKey {
        case workMinutes, shortBreakSeconds, longBreaksEnabled, longBreakEvery, longBreakMinutes
        case warningSeconds, keepBreakUntilBack, strictness, soundsEnabled, soundVolume
        case menuBarShowsTime, launchAtLogin, nudges, pauseForMeetings, meetingTrigger
        case pauseForScreenSharing, pauseForVideo, idleThresholdMinutes, countAwayAsBreak
        case hasCompletedOnboarding, debugWorkSeconds
        case postureCoachEnabled, postureCheckMinutes, postureSensitivity, postureBaseline
        case checkScreenDistance, minScreenDistanceCm
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        let d = PauseSettings()
        workMinutes = value(.workMinutes, d.workMinutes)
        shortBreakSeconds = value(.shortBreakSeconds, d.shortBreakSeconds)
        longBreaksEnabled = value(.longBreaksEnabled, d.longBreaksEnabled)
        longBreakEvery = value(.longBreakEvery, d.longBreakEvery)
        longBreakMinutes = value(.longBreakMinutes, d.longBreakMinutes)
        warningSeconds = value(.warningSeconds, d.warningSeconds)
        keepBreakUntilBack = value(.keepBreakUntilBack, d.keepBreakUntilBack)
        strictness = value(.strictness, d.strictness)
        soundsEnabled = value(.soundsEnabled, d.soundsEnabled)
        soundVolume = value(.soundVolume, d.soundVolume)
        menuBarShowsTime = value(.menuBarShowsTime, d.menuBarShowsTime)
        launchAtLogin = value(.launchAtLogin, d.launchAtLogin)
        let decodedNudges: [NudgeKind: NudgeSetting] = value(.nudges, [:])
        nudges = PauseSettings.defaultNudges.merging(decodedNudges) { _, new in new }
        pauseForMeetings = value(.pauseForMeetings, d.pauseForMeetings)
        meetingTrigger = value(.meetingTrigger, d.meetingTrigger)
        pauseForScreenSharing = value(.pauseForScreenSharing, d.pauseForScreenSharing)
        pauseForVideo = value(.pauseForVideo, d.pauseForVideo)
        idleThresholdMinutes = value(.idleThresholdMinutes, d.idleThresholdMinutes)
        countAwayAsBreak = value(.countAwayAsBreak, d.countAwayAsBreak)
        hasCompletedOnboarding = value(.hasCompletedOnboarding, d.hasCompletedOnboarding)
        debugWorkSeconds = value(.debugWorkSeconds, d.debugWorkSeconds)
        postureCoachEnabled = value(.postureCoachEnabled, d.postureCoachEnabled)
        postureCheckMinutes = value(.postureCheckMinutes, d.postureCheckMinutes)
        postureSensitivity = value(.postureSensitivity, d.postureSensitivity)
        postureBaseline = value(.postureBaseline, d.postureBaseline)
        checkScreenDistance = value(.checkScreenDistance, d.checkScreenDistance)
        minScreenDistanceCm = value(.minScreenDistanceCm, d.minScreenDistanceCm)
    }
}
