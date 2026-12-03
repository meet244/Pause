import XCTest
@testable import PauseCore

final class ScreenScoreTests: XCTestCase {
    private func day(screen: TimeInterval, skipped: Int = 0, snoozes: Int = 0,
                     overruns: [TimeInterval] = [], longest: TimeInterval = 0) -> DayStats {
        var d = DayStats(day: "2026-12-03")
        d.screenTime = screen
        d.breaksSkipped = skipped
        d.snoozes = snoozes
        d.overruns = overruns
        d.longestStretch = longest
        return d
    }

    func testScoreNilUnder30Minutes() {
        let s = ScreenScore.compute(day(screen: 1799, skipped: 3), currentStretch: 0, interval: 1200)
        XCTAssertNil(s.value)
        XCTAssertEqual(s.verdict, "Not enough screen time to calculate the score yet.")
    }

    func testPerfectDay() {
        let s = ScreenScore.compute(day(screen: 7200), currentStretch: 600, interval: 1200)
        XCTAssertEqual(s.value, 100)
        XCTAssertEqual(s.penalties, [])
        XCTAssertEqual(s.verdict, "Your focus and breaks are in great balance today.")
    }

    func testScoreExample() {
        let s = ScreenScore.compute(day(screen: 7200, skipped: 4, overruns: [1200], longest: 2400),
                                    currentStretch: 0, interval: 1200)
        XCTAssertEqual(s.value, 76)
        XCTAssertEqual(s.penalties, [
            Penalty(kind: .skipped, label: "Skipped 4 breaks", points: 20),
            Penalty(kind: .overrun, label: "Spent 40m without a break", points: 4),
        ])
        XCTAssertEqual(s.verdict, "Good rhythm today. A few breaks slipped by.")
    }

    func testSingularLabels() {
        let s = ScreenScore.compute(day(screen: 7200, skipped: 1, snoozes: 1), currentStretch: 0, interval: 1200)
        XCTAssertEqual(s.penalties.map(\.label), ["Skipped 1 break", "Snoozed once"])
        let many = ScreenScore.compute(day(screen: 7200, snoozes: 3), currentStretch: 0, interval: 1200)
        XCTAssertEqual(many.penalties.map(\.label), ["Snoozed 3 times"])
    }

    func testScoreCapsAndFloor() {
        let s = ScreenScore.compute(day(screen: 7200, skipped: 10, snoozes: 10, overruns: [36000], longest: 37200),
                                    currentStretch: 0, interval: 1200)
        XCTAssertEqual(s.value, 30)
        XCTAssertEqual(s.penalties.map(\.points), [30, 30, 10])
        XCTAssertEqual(s.verdict, "A rough day for your eyes. Tomorrow is a fresh start.")
    }

    func testCurrentStretchCounts() {
        let s = ScreenScore.compute(day(screen: 7200), currentStretch: 2700, interval: 1200)
        XCTAssertEqual(s.value, 95)
        XCTAssertEqual(s.penalties, [Penalty(kind: .overrun, label: "Spent 45m without a break", points: 5)])
    }

    func testVerdictBands() {
        XCTAssertEqual(ScreenScore.verdict(for: 90), "Your focus and breaks are in great balance today.")
        XCTAssertEqual(ScreenScore.verdict(for: 75), "Good rhythm today. A few breaks slipped by.")
        XCTAssertEqual(ScreenScore.verdict(for: 50), "Your eyes could use a few more breaks.")
        XCTAssertEqual(ScreenScore.verdict(for: 49), "A rough day for your eyes. Tomorrow is a fresh start.")
    }

    func testMessagesHaveEnoughVariety() {
        XCTAssertGreaterThanOrEqual(Messages.shortTitles.count, 10)
        XCTAssertGreaterThanOrEqual(Messages.longTitles.count, 6)
        XCTAssertFalse(Messages.breakTitle(.short).isEmpty)
        XCTAssertFalse(Messages.breakSubtitle(.long).isEmpty)
        XCTAssertFalse(Messages.warningLine().isEmpty)
        for kind in NudgeKind.allCases { XCTAssertFalse(Messages.nudge(kind).text.isEmpty) }
        let all = (Messages.shortTitles + Messages.longTitles + Messages.warningLines).joined(separator: " ")
        XCTAssertFalse(all.localizedCaseInsensitiveContains("LookAway"))
    }

    func testBreakTitleNeverRepeatsThePreviousOne() {
        var last: String?
        for _ in 0..<200 {
            let title = Messages.breakTitle(.short, excluding: last)
            XCTAssertNotEqual(title, last)
            last = title
        }
        XCTAssertTrue(Messages.shortTitles.contains(last!))
    }

    func testTitlesAreStretchPrompts() {
        let all = (Messages.shortTitles + Messages.longTitles).joined(separator: " ").lowercased()
        for part in ["neck", "shoulder", "back", "spine", "hip", "leg", "wrist", "ankle"] {
            XCTAssertTrue(all.contains(part), "no prompt mentions \(part)")
        }
    }
}
