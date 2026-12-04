import Foundation

/// One day's record.
public struct DayStats: Codable, Equatable, Sendable {
    public var day: String
    public var screenTime: TimeInterval = 0
    public var breaksTaken = 0
    public var naturalBreaks = 0
    public var breaksSkipped = 0
    public var snoozes = 0
    /// For each finished work stretch: how far it ran past the break interval.
    public var overruns: [TimeInterval] = []
    public var longestStretch: TimeInterval = 0
    /// Camera posture checks run today, and how many found good posture.
    public var postureChecks = 0
    public var postureGood = 0

    public init(day: String) {
        self.day = day
    }

    private enum CodingKeys: String, CodingKey {
        case day, screenTime, breaksTaken, naturalBreaks, breaksSkipped, snoozes, overruns, longestStretch
        case postureChecks, postureGood
    }

    /// Fields added later default to zero, so older stats files keep loading.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        day = try c.decode(String.self, forKey: .day)
        screenTime = try c.decodeIfPresent(TimeInterval.self, forKey: .screenTime) ?? 0
        breaksTaken = try c.decodeIfPresent(Int.self, forKey: .breaksTaken) ?? 0
        naturalBreaks = try c.decodeIfPresent(Int.self, forKey: .naturalBreaks) ?? 0
        breaksSkipped = try c.decodeIfPresent(Int.self, forKey: .breaksSkipped) ?? 0
        snoozes = try c.decodeIfPresent(Int.self, forKey: .snoozes) ?? 0
        overruns = try c.decodeIfPresent([TimeInterval].self, forKey: .overruns) ?? []
        longestStretch = try c.decodeIfPresent(TimeInterval.self, forKey: .longestStretch) ?? 0
        postureChecks = try c.decodeIfPresent(Int.self, forKey: .postureChecks) ?? 0
        postureGood = try c.decodeIfPresent(Int.self, forKey: .postureGood) ?? 0
    }

    public mutating func recordStretch(_ length: TimeInterval, interval: TimeInterval) {
        overruns.append(max(0, length - interval))
        longestStretch = max(longestStretch, length)
    }
}

/// All stored days, keyed "yyyy-MM-dd".
public struct StatsStore: Codable, Equatable, Sendable {
    public var days: [String: DayStats] = [:]

    public init() {}

    public static func key(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public func day(_ key: String) -> DayStats {
        days[key] ?? DayStats(day: key)
    }

    public var sortedKeys: [String] { days.keys.sorted() }

    public mutating func modify(on date: Date, calendar: Calendar = .current, _ change: (inout DayStats) -> Void) {
        let key = Self.key(for: date, calendar: calendar)
        var d = day(key)
        change(&d)
        days[key] = d
    }

    /// Keeps today and the previous `keepingDays - 1` days.
    public mutating func prune(keepingDays: Int, now: Date, calendar: Calendar = .current) {
        guard let oldest = calendar.date(byAdding: .day, value: -(keepingDays - 1), to: now) else { return }
        let cutoff = Self.key(for: oldest, calendar: calendar)
        days = days.filter { $0.key >= cutoff }
    }

    /// A missing file gives an empty store. An unreadable one is moved aside first
    /// (to `stats-unreadable-<time>.json`), so saving the new store never wipes it.
    public static func load(from url: URL, now: Date = Date()) -> StatsStore {
        guard let data = try? Data(contentsOf: url) else { return StatsStore() }
        if let store = try? JSONDecoder().decode(StatsStore.self, from: data) { return store }
        let stamp = Int(now.timeIntervalSince1970)
        let aside = url.deletingLastPathComponent().appendingPathComponent("stats-unreadable-\(stamp).json")
        try? FileManager.default.moveItem(at: url, to: aside)
        return StatsStore()
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}
