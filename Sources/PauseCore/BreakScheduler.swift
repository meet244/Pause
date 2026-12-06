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
    /// A video is playing in the front app: sitting still then is watching, not being away.
    public var videoPlaying: Bool
    /// The Mac reported sleeping since the previous tick (a long gap without this is just a late timer).
    public var sleptSinceLastTick: Bool
    /// Seconds since the last key press, so a break can wait for a pause in typing.
    public var secondsSinceTyping: TimeInterval

    public init(idleSeconds: TimeInterval, screenLocked: Bool, smartPause: SmartPauseReason?,
                videoPlaying: Bool = false, sleptSinceLastTick: Bool = false,
                secondsSinceTyping: TimeInterval = .infinity) {
        self.idleSeconds = idleSeconds
        self.screenLocked = screenLocked
        self.smartPause = smartPause
        self.videoPlaying = videoPlaying
        self.sleptSinceLastTick = sleptSinceLastTick
        self.secondsSinceTyping = secondsSinceTyping
    }

    public static let active = SchedulerInput(idleSeconds: 0, screenLocked: false, smartPause: nil)
}

public enum BreakEndReason: Equatable, Sendable {
    case completed, skipped, emergencyExit
    /// A call or screen share started mid-break: the break steps aside and comes back after it.
    case interrupted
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
            // Only a shorter work interval cuts the countdown; other changes leave a snooze alone.
            if settings.workInterval != oldValue.workInterval {
                // Idle seconds counted under the old interval aren't handed back into the new one.
                countedSinceGap = 0
                if remaining > settings.workInterval { remaining = settings.workInterval }
            }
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
    private var isPaused = false
    private var pausedUntil: Date?
    private var awaySince: Date?
    private var smartReason: SmartPauseReason?
    private var breakWaiting = false
    /// Seconds counted since the last pause, break, sleep or time away: the most an idle refund can hand back.
    private var countedSinceGap: TimeInterval = 0
    /// Seconds a due break has already waited for typing to stop.
    private var typingWait: TimeInterval = 0

    /// Seconds to wait after a smart pause ends before a held break's warning.
    public static let smartPauseCooldown: TimeInterval = 30
    /// A tick gap longer than this means the Mac was asleep.
    public static let sleepGap: TimeInterval = 30
    /// A due break waits while you type, until this many seconds pass without a key press...
    public static let typingPause: TimeInterval = 2
    /// ...but never longer than this.
    public static let maxTypingWait: TimeInterval = 15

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
        if isPaused { return .paused(until: pausedUntil) }
        if let since = awaySince { return .away(since: since) }
        if let reason = smartReason {
            return .smartPaused(reason, remaining: max(0, remaining), breakWaiting: breakWaiting)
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
        var dt = max(0, now.timeIntervalSince(lastTick))
        let previous = lastTick
        lastTick = now
        lastTickActiveSeconds = 0
        var events: [SchedulerEvent] = []

        if !calendar.isDate(now, inSameDayAs: previous) {
            snoozesUsedToday = 0
            events.append(.newDay)
        }

        if var b = activeBreak {
            guard !b.done else { return events }
            // A call or screen share that starts during the break: get out of its way, hold the break for later.
            if let reason = input.smartPause, reason != .video, smartReason == nil {
                activeBreak = nil
                breaksStarted -= 1
                smartReason = reason
                breakWaiting = true
                remaining = 0
                events.append(.breakEnded(b.kind, .interrupted, stretch: currentStretch))
                events.append(.smartPauseStarted(reason))
                return events
            }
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

        if isPaused {
            if let until = pausedUntil, now >= until {
                isPaused = false
                pausedUntil = nil
                countedSinceGap = 0
                events.append(.pauseEnded)
            }
            return events
        }

        // A long gap between ticks means the Mac slept: treat it as time away.
        // The wake notice can arrive after the first tick, so a locked or dark screen counts too.
        if dt > Self.sleepGap, awaySince == nil, input.sleptSinceLastTick || input.screenLocked {
            awaySince = previous
            countedSinceGap = 0
            events += hideWarning()
            events.append(.wentAway)
            dt = 0
        }

        // Sitting still is not being away while watching a video or on a call.
        let idleNow = input.screenLocked
            || (input.idleSeconds >= settings.idleThreshold && !input.videoPlaying && input.smartPause == nil)
        if awaySince == nil, idleNow {
            // A display that slept after a few idle minutes: those minutes were time away too.
            let idleFor = input.idleSeconds
            awaySince = now.addingTimeInterval(-idleFor)
            // Hand back the idle seconds already counted before the threshold (never work from before a pause).
            let refund = min(max(0, idleFor - dt), currentStretch, countedSinceGap)
            countedSinceGap = 0
            currentStretch -= refund
            // Exactly what those seconds took off (a snooze may have put it past the work interval).
            remaining += refund
            lastTickActiveSeconds = -refund
            events += hideWarning()
            events.append(.wentAway)
            return events
        }
        if let since = awaySince {
            if idleNow { return events }
            events.append(returnFromAway(since: since, now: now))
            return events
        }

        remaining -= dt
        currentStretch += dt
        countedSinceGap += dt
        lastTickActiveSeconds = dt

        if input.smartPause != smartReason {
            if let reason = input.smartPause {
                events += hideWarning()
                smartReason = reason
                events.append(.smartPauseStarted(reason))
            } else {
                smartReason = nil
                events.append(.smartPauseEnded)
                if breakWaiting || remaining <= 0 {
                    breakWaiting = false
                    remaining = Self.smartPauseCooldown + TimeInterval(settings.warningSeconds)
                }
            }
        }
        if smartReason != nil {
            if remaining <= 0 {
                remaining = 0
                breakWaiting = true
            }
            return events
        }

        if settings.warningSeconds > 0, !warningShown, remaining > 0,
           remaining <= TimeInterval(settings.warningSeconds) {
            warningShown = true
            events.append(.warningStarted)
        }
        if remaining <= 0 {
            // Let a sentence finish: wait for a short pause in typing before the screen goes dark.
            if input.secondsSinceTyping < Self.typingPause, typingWait < Self.maxTypingWait {
                typingWait += max(dt, 1)
                return events
            }
            events += beginBreak()
        }
        return events
    }

    // MARK: - Actions

    public mutating func startBreakNow(now: Date) -> [SchedulerEvent] {
        guard activeBreak == nil else { return [] }
        lastTick = now
        isPaused = false
        pausedUntil = nil
        awaySince = nil
        breakWaiting = false
        return beginBreak()
    }

    public mutating func snooze(by seconds: TimeInterval, now: Date) -> (SnoozeResult, [SchedulerEvent]) {
        if let blocker = snoozeBlocker { return (blocker, []) }
        var events: [SchedulerEvent] = []
        // A break held by a meeting moves back too, instead of coming 30 seconds after the call.
        breakWaiting = false
        typingWait = 0
        remaining = max(0, remaining) + seconds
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

    /// Pauses everything until `until`, or until `resume` when nil.
    public mutating func pause(until: Date?, now: Date) -> [SchedulerEvent] {
        guard activeBreak == nil else { return [] }
        isPaused = true
        pausedUntil = until
        awaySince = nil
        lastTick = now
        return hideWarning()
    }

    public mutating func resume(now: Date) -> [SchedulerEvent] {
        guard isPaused else { return [] }
        isPaused = false
        pausedUntil = nil
        countedSinceGap = 0
        lastTick = now
        return [.pauseEnded]
    }

    // MARK: - Internals

    private var snoozeBlocker: SnoozeResult? {
        let rules = settings.strictness
        if activeBreak != nil || (rules.snoozesPerBreak == 0 && rules.snoozesPerDay == 0) { return .notAllowed }
        if let perDay = rules.snoozesPerDay, snoozesUsedToday >= perDay { return .noneLeftToday }
        if let perBreak = rules.snoozesPerBreak, snoozesUsedThisBreak >= perBreak { return .noneLeftForBreak }
        return nil
    }

    private mutating func hideWarning() -> [SchedulerEvent] {
        guard warningShown else { return [] }
        warningShown = false
        return [.warningEnded]
    }

    private mutating func returnFromAway(since: Date, now: Date) -> SchedulerEvent {
        awaySince = nil
        countedSinceGap = 0
        let awayFor = now.timeIntervalSince(since)
        let stretch = currentStretch
        let natural = settings.countAwayAsBreak && awayFor >= settings.shortBreak
        if natural {
            currentStretch = 0
            remaining = settings.workInterval
            snoozesUsedThisBreak = 0
            breakWaiting = false
            if awayFor >= settings.longBreak { breaksStarted = 0 }
        }
        return .returned(naturalBreak: natural, awayFor: awayFor, stretch: stretch)
    }

    private mutating func beginBreak() -> [SchedulerEvent] {
        var events = hideWarning()
        let kind = nextKind
        breaksStarted += 1
        typingWait = 0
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
        countedSinceGap = 0
        remaining = settings.workInterval
        snoozesUsedThisBreak = 0
        warningShown = false
        breakWaiting = false
        return [.breakEnded(b.kind, reason, stretch: stretch)]
    }
}
