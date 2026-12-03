import Foundation

public enum BreakKind: String, Codable, Sendable {
    case short, long
}

public enum SmartPauseReason: String, Codable, Sendable {
    case meeting, screenSharing, video
}

/// What the outside world looks like on this tick.
public struct SchedulerInput: Equatable, Sendable {
    public var idleSeconds: TimeInterval
    public var screenLocked: Bool
    public var smartPause: SmartPauseReason?

    public init(idleSeconds: TimeInterval, screenLocked: Bool, smartPause: SmartPauseReason?) {
        self.idleSeconds = idleSeconds
        self.screenLocked = screenLocked
        self.smartPause = smartPause
    }

    public static let active = SchedulerInput(idleSeconds: 0, screenLocked: false, smartPause: nil)
}

public enum BreakEndReason: Equatable, Sendable {
    case completed, skipped, emergencyExit
}

public enum SchedulerEvent: Equatable, Sendable {
    case warningStarted
    case warningEnded
    case breakStarted(BreakKind, duration: TimeInterval)
    case breakCountdownFinished(BreakKind)
    /// `stretch` is the active work time the break closed.
    case breakEnded(BreakKind, BreakEndReason, stretch: TimeInterval)
    case snoozed(TimeInterval)
    case wentAway
    case returned(naturalBreak: Bool, awayFor: TimeInterval, stretch: TimeInterval)
    case pauseEnded
    case smartPauseStarted(SmartPauseReason)
    case smartPauseEnded
    case newDay
}

public enum SchedulerStatus: Equatable, Sendable {
    case working(remaining: TimeInterval, next: BreakKind, warning: Bool)
    case smartPaused(SmartPauseReason, remaining: TimeInterval, breakWaiting: Bool)
    /// `skipIn` is nil when skipping isn't allowed at all.
    case onBreak(BreakKind, remaining: TimeInterval, total: TimeInterval, skipIn: TimeInterval?)
    case breakDone(BreakKind)
    case paused(until: Date?)
    case away(since: Date)
}

public enum SnoozeResult: Equatable, Sendable {
    case snoozed, noneLeftForBreak, noneLeftToday, notAllowed
}

/// The break cycle as a tick-driven state machine. Time is always passed in.
public struct BreakScheduler {
    private struct ActiveBreak {
        var kind: BreakKind
        var total: TimeInterval
        var elapsed: TimeInterval = 0
        var done = false
    }

    public var settings: PauseSettings {
        didSet {
            if remaining > settings.workInterval { remaining = settings.workInterval }
        }
    }

    public private(set) var currentStretch: TimeInterval = 0
    /// Active work seconds counted by the most recent tick.
    public private(set) var lastTickActiveSeconds: TimeInterval = 0
    public private(set) var snoozesUsedToday = 0
    public private(set) var snoozesUsedThisBreak = 0

    private let calendar: Calendar
    private var lastTick: Date
    private var remaining: TimeInterval
    private var breaksStarted = 0
    private var warningShown = false
    private var activeBreak: ActiveBreak?

    public init(settings: PauseSettings, now: Date, calendar: Calendar = .current) {
        self.settings = settings
        self.calendar = calendar
        self.lastTick = now
        self.remaining = settings.workInterval
    }

    // MARK: - Derived state

    public var nextKind: BreakKind {
        guard settings.longBreaksEnabled, settings.longBreakEvery > 0 else { return .short }
        return (breaksStarted + 1) % settings.longBreakEvery == 0 ? .long : .short
    }

    public var status: SchedulerStatus {
        if let b = activeBreak {
            if b.done { return .breakDone(b.kind) }
            let skipIn = settings.strictness.skipDelay.map { max(0, $0 - b.elapsed) }
            return .onBreak(b.kind, remaining: max(0, b.total - b.elapsed), total: b.total, skipIn: skipIn)
        }
        return .working(remaining: max(0, remaining), next: nextKind, warning: warningShown)
    }

    public var snoozesLeftToday: Int? {
        settings.strictness.snoozesPerDay.map { max(0, $0 - snoozesUsedToday) }
    }

    public var canSnooze: Bool { snoozeBlocker == nil }

    public var nudgesAllowed: Bool {
        if case .working(let r, _, let warning) = status { return r > 60 && !warning }
        return false
    }

    // MARK: - Tick

    public mutating func tick(now: Date, input: SchedulerInput) -> [SchedulerEvent] {
        let dt = max(0, now.timeIntervalSince(lastTick))
        lastTick = now
        lastTickActiveSeconds = 0
        var events: [SchedulerEvent] = []

        if var b = activeBreak {
            guard !b.done else { return events }
            b.elapsed += dt
            activeBreak = b
            if b.elapsed >= b.total {
                if settings.keepBreakUntilBack {
                    activeBreak?.elapsed = b.total
                    activeBreak?.done = true
                    events.append(.breakCountdownFinished(b.kind))
                } else {
                    events += endBreak(.completed)
                }
            }
            return events
        }

        remaining -= dt
        currentStretch += dt
        lastTickActiveSeconds = dt

        if settings.warningSeconds > 0, !warningShown, remaining > 0,
           remaining <= TimeInterval(settings.warningSeconds) {
            warningShown = true
            events.append(.warningStarted)
        }
        if remaining <= 0 { events += beginBreak() }
        return events
    }

    // MARK: - Actions

    public mutating func startBreakNow(now: Date) -> [SchedulerEvent] {
        guard activeBreak == nil else { return [] }
        lastTick = now
        return beginBreak()
    }

    public mutating func snooze(by seconds: TimeInterval, now: Date) -> (SnoozeResult, [SchedulerEvent]) {
        if let blocker = snoozeBlocker { return (blocker, []) }
        var events: [SchedulerEvent] = []
        remaining += seconds
        snoozesUsedToday += 1
        snoozesUsedThisBreak += 1
        if warningShown, remaining > TimeInterval(settings.warningSeconds) {
            warningShown = false
            events.append(.warningEnded)
        }
        events.append(.snoozed(seconds))
        return (.snoozed, events)
    }

    public mutating func skipBreak(now: Date) -> [SchedulerEvent] {
        guard let b = activeBreak else { return [] }
        if b.done { return endBreak(.completed) }
        guard let delay = settings.strictness.skipDelay, b.elapsed >= delay else { return [] }
        return endBreak(.skipped)
    }

    public mutating func emergencyExit(now: Date) -> [SchedulerEvent] {
        guard let b = activeBreak else { return [] }
        return endBreak(b.done ? .completed : .emergencyExit)
    }

    /// "I'm back" after a held break screen.
    public mutating func finishBreak(now: Date) -> [SchedulerEvent] {
        guard let b = activeBreak, b.done else { return [] }
        return endBreak(.completed)
    }

    // MARK: - Internals

    private var snoozeBlocker: SnoozeResult? {
        let rules = settings.strictness
        if activeBreak != nil || (rules.snoozesPerBreak == 0 && rules.snoozesPerDay == 0) { return .notAllowed }
        if let perDay = rules.snoozesPerDay, snoozesUsedToday >= perDay { return .noneLeftToday }
        if let perBreak = rules.snoozesPerBreak, snoozesUsedThisBreak >= perBreak { return .noneLeftForBreak }
        return nil
    }

    private mutating func beginBreak() -> [SchedulerEvent] {
        var events: [SchedulerEvent] = []
        if warningShown {
            warningShown = false
            events.append(.warningEnded)
        }
        let kind = nextKind
        breaksStarted += 1
        let total = kind == .long ? settings.longBreak : settings.shortBreak
        activeBreak = ActiveBreak(kind: kind, total: total)
        events.append(.breakStarted(kind, duration: total))
        return events
    }

    private mutating func endBreak(_ reason: BreakEndReason) -> [SchedulerEvent] {
        guard let b = activeBreak else { return [] }
        let stretch = currentStretch
        activeBreak = nil
        currentStretch = 0
        remaining = settings.workInterval
        snoozesUsedThisBreak = 0
        warningShown = false
        return [.breakEnded(b.kind, reason, stretch: stretch)]
    }
}
