import Foundation

/// Times the small wellness nudges (blink, posture, water) on active screen time.
public struct NudgeScheduler {
    /// Minimum active seconds between two nudges.
    public static let spacing: TimeInterval = 10

    private var accumulated: [NudgeKind: TimeInterval] = [:]
    private var sinceLastNudge: TimeInterval = .greatestFiniteMagnitude

    public init() {}

    /// Returns at most one nudge that is due and allowed right now.
    public mutating func tick(activeSeconds: TimeInterval, settings: PauseSettings, allowed: Bool) -> NudgeKind? {
        let active = max(0, activeSeconds)
        if sinceLastNudge < .greatestFiniteMagnitude { sinceLastNudge += active }
        for kind in NudgeKind.allCases {
            accumulated[kind] = settings.nudge(kind).enabled ? (accumulated[kind] ?? 0) + active : 0
        }
        guard allowed, sinceLastNudge >= Self.spacing else { return nil }
        for kind in NudgeKind.allCases {
            let interval = TimeInterval(settings.nudge(kind).intervalMinutes * 60)
            if settings.nudge(kind).enabled, interval > 0, (accumulated[kind] ?? 0) >= interval {
                accumulated[kind] = 0
                sinceLastNudge = 0
                return kind
            }
        }
        return nil
    }

    /// Called after any break: everything starts counting again.
    public mutating func resetAll() {
        accumulated = [:]
    }
}
