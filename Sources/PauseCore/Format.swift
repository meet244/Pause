import Foundation

/// Text formatting for durations shown in the UI.
public enum Format {
    /// Menu bar title: whole minutes left, matching the clock in the panel ("8:42" → "8m"); "45s" under a minute.
    public static func menuBar(_ remaining: TimeInterval) -> String {
        let total = Int(max(0, remaining).rounded(.up))   // the same seconds the panel's clock shows
        if total >= 60 { return "\(total / 60)m" }
        return "\(max(1, total))s"
    }

    /// Seconds until `menuBar(remaining)` shows a different minute.
    public static func secondsToNextMenuBarChange(_ remaining: TimeInterval) -> TimeInterval {
        (max(0, remaining) + 1).truncatingRemainder(dividingBy: 60)
    }

    /// Countdown clock: "01:13", or "1:02:03" from an hour up. Seconds round up.
    public static func clock(_ t: TimeInterval) -> String {
        let total = Int(max(0, t).rounded(.up))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }

    /// Break screen countdown: just seconds under a minute ("17"), otherwise "4:32".
    public static func breakClock(_ t: TimeInterval) -> String {
        let total = Int(max(0, t).rounded(.up))
        if total < 60 { return "\(total)" }
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// Words for rows: "26 mins", "1 min", "45 secs", "1h 10m".
    public static func friendly(_ t: TimeInterval) -> String {
        let total = Int(max(0, t).rounded())
        if total < 60 { return total == 1 ? "1 sec" : "\(total) secs" }
        if total < 3600 {
            let m = total / 60
            return m == 1 ? "1 min" : "\(m) mins"
        }
        let h = total / 3600, m = (total % 3600) / 60
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    /// Short stat values: "5h 12m", "48m", "20s".
    public static func compact(_ t: TimeInterval) -> String {
        let total = Int(max(0, t).rounded())
        if total >= 3600 { return "\(total / 3600)h \((total % 3600) / 60)m" }
        if total >= 60 || total == 0 { return "\(total / 60)m" }
        return "\(total)s"
    }
}
