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

    public static func isScreenSharing(runningProcessNames: Set<String>) -> Bool {
        !runningProcessNames.isDisjoint(with: screenShareProcesses)
    }
}
