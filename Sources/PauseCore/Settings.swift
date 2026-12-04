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

/// What the menu bar item shows.
public enum MenuBarStyle: String, Codable, CaseIterable, Sendable {
    case iconAndTime, iconOnly, timeOnly

    public var title: String {
        switch self {
        case .iconAndTime: return "Icon and time left"
        case .iconOnly: return "Icon only"
        case .timeOnly: return "Time only"
        }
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
    public var menuBarStyle: MenuBarStyle = .iconAndTime
    public var launchAtLogin = false
    public var nudges: [NudgeKind: NudgeSetting] = PauseSettings.defaultNudges
    public var pauseForMeetings = true
    public var meetingTrigger: MeetingTrigger = .cameraOrMic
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
        case menuBarStyle, menuBarShowsTime, launchAtLogin, nudges, pauseForMeetings
        // Stored under a new name so everyone moves to the new default (camera or a mic in use by a call app).
        case meetingTrigger = "meetingDetection"
        case pauseForScreenSharing, pauseForVideo, idleThresholdMinutes, countAwayAsBreak
        case hasCompletedOnboarding, debugWorkSeconds
        case postureCoachEnabled, postureCheckMinutes, postureSensitivity, postureBaseline
        case checkScreenDistance, minScreenDistanceCm
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(workMinutes, forKey: .workMinutes)
        try c.encode(shortBreakSeconds, forKey: .shortBreakSeconds)
        try c.encode(longBreaksEnabled, forKey: .longBreaksEnabled)
        try c.encode(longBreakEvery, forKey: .longBreakEvery)
        try c.encode(longBreakMinutes, forKey: .longBreakMinutes)
        try c.encode(warningSeconds, forKey: .warningSeconds)
        try c.encode(keepBreakUntilBack, forKey: .keepBreakUntilBack)
        try c.encode(strictness, forKey: .strictness)
        try c.encode(soundsEnabled, forKey: .soundsEnabled)
        try c.encode(soundVolume, forKey: .soundVolume)
        try c.encode(menuBarStyle, forKey: .menuBarStyle)
        try c.encode(launchAtLogin, forKey: .launchAtLogin)
        try c.encode(nudges, forKey: .nudges)
        try c.encode(pauseForMeetings, forKey: .pauseForMeetings)
        try c.encode(meetingTrigger, forKey: .meetingTrigger)
        try c.encode(pauseForScreenSharing, forKey: .pauseForScreenSharing)
        try c.encode(pauseForVideo, forKey: .pauseForVideo)
        try c.encode(idleThresholdMinutes, forKey: .idleThresholdMinutes)
        try c.encode(countAwayAsBreak, forKey: .countAwayAsBreak)
        try c.encode(hasCompletedOnboarding, forKey: .hasCompletedOnboarding)
        try c.encodeIfPresent(debugWorkSeconds, forKey: .debugWorkSeconds)
        try c.encode(postureCoachEnabled, forKey: .postureCoachEnabled)
        try c.encode(postureCheckMinutes, forKey: .postureCheckMinutes)
        try c.encode(postureSensitivity, forKey: .postureSensitivity)
        try c.encodeIfPresent(postureBaseline, forKey: .postureBaseline)
        try c.encode(checkScreenDistance, forKey: .checkScreenDistance)
        try c.encode(minScreenDistanceCm, forKey: .minScreenDistanceCm)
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
        // Older settings stored a yes/no "show time" flag.
        let oldShowsTime: Bool = value(.menuBarShowsTime, true)
        menuBarStyle = value(.menuBarStyle, oldShowsTime ? .iconAndTime : .iconOnly)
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
