import XCTest
@testable import PauseCore

final class StatsTests: XCTestCase {
    func testRecordStretch() {
        var d = DayStats(day: "2026-12-03")
        d.recordStretch(4200, interval: 1200)
        d.recordStretch(600, interval: 1200)
        XCTAssertEqual(d.overruns, [3000, 0])
        XCTAssertEqual(d.longestStretch, 4200)
    }

    func testKeyFormat() {
        XCTAssertEqual(StatsStore.key(for: testBase, calendar: utcCalendar), "2026-12-03")
    }

    func testModifyCreatesNewDayKey() {
        var store = StatsStore()
        let lateDec3 = testBase.addingTimeInterval(13 * 3600 + 59 * 60)
        store.modify(on: lateDec3, calendar: utcCalendar) { $0.breaksTaken += 1 }
        store.modify(on: lateDec3.addingTimeInterval(120), calendar: utcCalendar) { $0.breaksTaken += 2 }
        XCTAssertEqual(store.day("2026-12-03").breaksTaken, 1)
        XCTAssertEqual(store.day("2026-12-04").breaksTaken, 2)
        XCTAssertEqual(store.day("2026-12-04").day, "2026-12-04")
        XCTAssertEqual(store.day("2026-01-01"), DayStats(day: "2026-01-01"))
    }

    func testPruneKeeps30Days() {
        var store = StatsStore()
        for i in 0..<40 {
            store.modify(on: testBase.addingTimeInterval(-Double(i) * 86400), calendar: utcCalendar) { $0.snoozes = i }
        }
        store.prune(keepingDays: 30, now: testBase, calendar: utcCalendar)
        XCTAssertEqual(store.days.count, 30)
        XCTAssertNotNil(store.days["2026-12-03"])
        XCTAssertNotNil(store.days["2026-11-04"])
        XCTAssertNil(store.days["2026-11-03"])
    }

    func testSortedKeys() {
        var store = StatsStore()
        store.modify(on: testBase, calendar: utcCalendar) { _ in }
        store.modify(on: testBase.addingTimeInterval(-86400 * 2), calendar: utcCalendar) { _ in }
        XCTAssertEqual(store.sortedKeys, ["2026-12-01", "2026-12-03"])
    }

    func testSaveLoadRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = dir.appendingPathComponent("stats.json")
        var store = StatsStore()
        store.modify(on: testBase, calendar: utcCalendar) { $0.screenTime = 3600; $0.recordStretch(1500, interval: 1200) }
        try store.save(to: url)
        XCTAssertEqual(StatsStore.load(from: url), store)
    }

    func testLoadCorruptFileReturnsEmpty() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        try Data("not json".utf8).write(to: url)
        XCTAssertEqual(StatsStore.load(from: url), StatsStore())
        XCTAssertEqual(StatsStore.load(from: url.appendingPathExtension("missing")), StatsStore())
    }
}
