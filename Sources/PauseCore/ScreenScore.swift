import Foundation

public struct Penalty: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case skipped, snoozed, overrun }
    public var kind: Kind
    public var label: String
    public var points: Int

    public init(kind: Kind, label: String, points: Int) {
        self.kind = kind
        self.label = label
        self.points = points
    }
}

/// How healthy today's screen habits were, out of 100.
public struct ScreenScore: Equatable, Sendable {
    public static let minimumScreenTime: TimeInterval = 1800
    public static let notEnoughTime = "Not enough screen time to calculate the score yet."

    /// nil until there is at least 30 minutes of screen time.
    public let value: Int?
    /// Only penalties that cost points, biggest first.
    public let penalties: [Penalty]
    public let verdict: String

    public static func compute(_ stats: DayStats, currentStretch: TimeInterval, interval: TimeInterval) -> ScreenScore {
        guard stats.screenTime >= minimumScreenTime else {
            return ScreenScore(value: nil, penalties: [], verdict: notEnoughTime)
        }
        let skipped = stats.breaksSkipped
        let snoozes = stats.snoozes
        let allOverruns = stats.overruns + [max(0, currentStretch - interval)]
        let overrunPoints = min(30, allOverruns.reduce(0) { $0 + Int($1 / 300) })
        let longest = max(stats.longestStretch, currentStretch)

        let penalties = [
            Penalty(kind: .skipped, label: skipped == 1 ? "Skipped 1 break" : "Skipped \(skipped) breaks",
                    points: min(30, 5 * skipped)),
            Penalty(kind: .snoozed, label: snoozes == 1 ? "Snoozed once" : "Snoozed \(snoozes) times",
                    points: min(10, 2 * snoozes)),
            Penalty(kind: .overrun, label: "Spent \(Format.compact(longest)) without a break",
                    points: overrunPoints),
        ]
        .filter { $0.points > 0 }
        .enumerated()
        .sorted { $0.element.points != $1.element.points ? $0.element.points > $1.element.points : $0.offset < $1.offset }
        .map(\.element)

        let value = max(0, 100 - penalties.reduce(0) { $0 + $1.points })
        return ScreenScore(value: value, penalties: penalties, verdict: verdict(for: value))
    }

    public static func verdict(for value: Int) -> String {
        switch value {
        case 90...: return "Your focus and breaks are in great balance today."
        case 75..<90: return "Good rhythm today. A few breaks slipped by."
        case 50..<75: return "Your eyes could use a few more breaks."
        default: return "A rough day for your eyes. Tomorrow is a fresh start."
        }
    }
}
