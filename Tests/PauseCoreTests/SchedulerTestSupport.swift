import Foundation
@testable import PauseCore

/// Fixed start: 2026-12-03 10:00:00 UTC.
let testBase = Date(timeIntervalSince1970: 1_796_292_000)

var utcCalendar: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}

/// Drives a scheduler one second at a time and collects every event.
struct Harness {
    var s: BreakScheduler
    var clock: TimeInterval = 0
    var events: [SchedulerEvent] = []

    init(_ settings: PauseSettings = PauseSettings(), start: Date = testBase) {
        s = BreakScheduler(settings: settings, now: start, calendar: utcCalendar)
        startDate = start
    }

    let startDate: Date
    var now: Date { startDate.addingTimeInterval(clock) }

    @discardableResult
    mutating func run(_ seconds: Int, input: SchedulerInput = .active) -> [SchedulerEvent] {
        var out: [SchedulerEvent] = []
        for _ in 0..<seconds {
            clock += 1
            out += s.tick(now: now, input: input)
        }
        events += out
        return out
    }

    /// One tick after a jump of `seconds` (e.g. the Mac slept).
    @discardableResult
    mutating func jump(_ seconds: TimeInterval, input: SchedulerInput = .active) -> [SchedulerEvent] {
        clock += seconds
        let out = s.tick(now: now, input: input)
        events += out
        return out
    }

    var remaining: TimeInterval? {
        switch s.status {
        case .working(let r, _, _): return r
        case .smartPaused(_, let r, _): return r
        default: return nil
        }
    }
}

func idle(_ seconds: TimeInterval) -> SchedulerInput {
    SchedulerInput(idleSeconds: seconds, screenLocked: false, smartPause: nil)
}
