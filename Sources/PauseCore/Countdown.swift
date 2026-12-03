import Foundation

/// Keeps on-screen countdowns in step with their own seconds.
///
/// Redrawing from a 1-second app timer that isn't lined up with the countdown can jump a number
/// (46 → 44) when one tick lands just after a second boundary and the next lands a little late.
/// Redrawing on `anchor + n` seconds instead puts every redraw right after a boundary.
public enum Countdown {
    /// A start date, not later than `now`, that sits a whole number of seconds before `endsAt`.
    public static func anchor(endsAt: Date, now: Date) -> Date {
        let left = max(0, endsAt.timeIntervalSince(now))
        return endsAt.addingTimeInterval(-(left.rounded(.up) + 1))
    }
}
