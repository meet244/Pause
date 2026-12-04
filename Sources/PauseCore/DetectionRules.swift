import Foundation

/// A power assertion held by a process (from IOKit).
public struct PowerAssertion: Equatable, Sendable {
    public var pid: Int32
    public var processName: String
    public var type: String
    /// Set when a helper process holds the assertion for an app (e.g. Safari's WebKit GPU process).
    public var onBehalfOf: Int32?

    public init(pid: Int32, processName: String, type: String, onBehalfOf: Int32? = nil) {
        self.pid = pid
        self.processName = processName
        self.type = type
        self.onBehalfOf = onBehalfOf
    }
}

/// Pure rules behind smart pause, kept apart from the system calls so they can be tested.
public enum DetectionRules {
    /// Apps that keep the display awake all the time, not because a video is playing.
    public static let ignoredAssertionOwners: Set<String> = ["Amphetamine", "caffeinate", "Pause"]

    /// Helper processes that only run while the screen is being shared or recorded.
    public static let screenShareProcesses: Set<String> = [
        "CptHost",          // Zoom screen sharing
        "screensharingd",   // someone is viewing this Mac via Screen Sharing
        "screencaptureui",  // macOS screenshot / screen recording toolbar
    ]

    public static func isVideoPlaying(_ assertions: [PowerAssertion], frontmostPID: Int32?, ownPID: Int32) -> Bool {
        guard let front = frontmostPID else { return false }
        return assertions.contains {
            $0.type == "PreventUserIdleDisplaySleep"
                && ($0.pid == front || $0.onBehalfOf == front)
                && $0.pid != ownPID
                && !ignoredAssertionOwners.contains($0.processName)
        }
    }

    /// Only apps count as recording: system services (Siri, audio history, dictation…) live under these
    /// folders and keep the mic open on their own. FaceTime, in /System/Applications, still counts.
    /// An unreadable path is a system service too.
    public static func isAppRecording(executablePath path: String?, name: String) -> Bool {
        guard let path, !path.isEmpty else { return false }
        if path.hasPrefix("/System/Applications/") { return true }
        let systemFolders = ["/System/", "/usr/", "/Library/Apple/", "/sbin/", "/bin/"]
        if systemFolders.contains(where: path.hasPrefix) { return false }
        return !ignoredMicProcesses.contains(name)
    }

    public static let ignoredMicProcesses: Set<String> = [
        "corespeechd", "corespeechd_system", "assistantd", "Siri", "SiriNCService", "coreaudiod",
        "localspeechrecognition", "historicalaudiod", "DictationIM", "VoiceOver", "heard", "Pause",
    ]

    public static func isScreenSharing(runningProcessNames: Set<String>) -> Bool {
        !runningProcessNames.isDisjoint(with: screenShareProcesses)
    }
}

/// The microphone only means a call once it has stayed on for a while:
/// dictation and voice apps open it for a few seconds, calls keep it open.
public struct MicSteadiness: Sendable {
    /// On this long (with gaps no longer than `allowedGap`) before it counts as a call.
    public static let required: TimeInterval = 60
    public static let allowedGap: TimeInterval = 12

    private var onSince: Date?
    private var lastOn: Date?

    public init() {}

    public mutating func update(micOn: Bool, now: Date) -> Bool {
        if micOn {
            if let last = lastOn, now.timeIntervalSince(last) > Self.allowedGap { onSince = nil }
            if onSince == nil { onSince = now }
            lastOn = now
        } else if let last = lastOn, now.timeIntervalSince(last) > Self.allowedGap {
            onSince = nil
            lastOn = nil
        }
        guard let since = onSince, let last = lastOn, now.timeIntervalSince(last) <= Self.allowedGap else {
            return false
        }
        return now.timeIntervalSince(since) >= Self.required
    }
}
