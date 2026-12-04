import Foundation

/// How long until the app should look at the world again.
/// Once a second only when something on screen counts seconds or a break is close; otherwise every 5 seconds.
/// Countdowns on screen redraw on their own, so a slower tick never makes them skip.
public enum TickPlan {
    public static let fast: TimeInterval = 1
    public static let slow: TimeInterval = 5
    /// Extra room before the warning (or the last minute) so the switch to fast ticks is never late.
    static let margin: TimeInterval = 6

    /// Lands just after the menu bar's minute changes, so "9m" turns into "8m" on time.
    static func toMinuteChange(_ remaining: TimeInterval) -> TimeInterval {
        Format.secondsToNextMenuBarChange(remaining) + 0.05
    }

    /// `watching` = a view that counts up from the clock is open (the menu bar panel).
    public static func interval(for status: SchedulerStatus, warningSeconds: Int, watching: Bool,
                                now: Date) -> TimeInterval {
        switch status {
        case .onBreak, .breakDone:
            return fast
        case let .working(remaining, _, _):
            // The menu bar shows seconds in the last minute; the warning needs to start on time.
            let fastFrom = max(TimeInterval(warningSeconds), 60) + margin
            if remaining <= fastFrom { return fast }
            return min(max(fast, min(slow, remaining - fastFrom)), toMinuteChange(remaining))
        case .away:
            return watching ? fast : 2
        case let .paused(until):
            guard let until else { return slow }
            return max(fast, min(slow, until.timeIntervalSince(now)))
        case let .smartPaused(_, remaining, waiting):
            return waiting || remaining <= 0 ? slow : min(slow, toMinuteChange(remaining))
        }
    }
}
