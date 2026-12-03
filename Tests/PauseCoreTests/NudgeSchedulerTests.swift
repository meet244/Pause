import XCTest
@testable import PauseCore

final class NudgeSchedulerTests: XCTestCase {
    private func run(_ n: inout NudgeScheduler, _ seconds: Int, settings: PauseSettings = PauseSettings(),
                     allowed: Bool = true) -> [(Int, NudgeKind)] {
        var fired: [(Int, NudgeKind)] = []
        for i in 1...seconds {
            if let k = n.tick(activeSeconds: 1, settings: settings, allowed: allowed) { fired.append((i, k)) }
        }
        return fired
    }

    func testBlinkEveryTenMinutes() {
        var n = NudgeScheduler()
        let fired = run(&n, 600)
        XCTAssertEqual(fired.count, 1)
        XCTAssertEqual(fired.first?.0, 600)
        XCTAssertEqual(fired.first?.1, .blink)
    }

    func testWaitsWhileNotAllowed() {
        var n = NudgeScheduler()
        XCTAssertTrue(run(&n, 700, allowed: false).isEmpty)
        XCTAssertEqual(n.tick(activeSeconds: 1, settings: PauseSettings(), allowed: true), .blink)
        XCTAssertNil(n.tick(activeSeconds: 1, settings: PauseSettings(), allowed: true))
    }

    func testDisabledKindNeverFires() {
        var n = NudgeScheduler()
        let fired = run(&n, 3700)
        XCTAssertFalse(fired.contains { $0.1 == .water })
        XCTAssertEqual(fired.filter { $0.1 == .blink }.count, 6)
        XCTAssertEqual(fired.filter { $0.1 == .posture }.count, 2)
    }

    func testEnabledWaterFires() {
        var s = PauseSettings()
        s.nudges[.water] = NudgeSetting(enabled: true, intervalMinutes: 45)
        var n = NudgeScheduler()
        XCTAssertTrue(run(&n, 2800, settings: s).contains { $0.1 == .water })
    }

    func testNoTwoWithinTenSeconds() {
        var s = PauseSettings()
        s.nudges[.posture] = NudgeSetting(enabled: true, intervalMinutes: 10)
        var n = NudgeScheduler()
        let fired = run(&n, 700, settings: s)
        XCTAssertEqual(fired.map(\.1), [.blink, .posture])
        XCTAssertEqual(fired[0].0, 600)
        XCTAssertGreaterThanOrEqual(fired[1].0, 610)
    }

    func testResetAll() {
        var n = NudgeScheduler()
        XCTAssertTrue(run(&n, 590).isEmpty)
        n.resetAll()
        XCTAssertTrue(run(&n, 590).isEmpty)
    }

    func testNegativeActiveSecondsIgnored() {
        var n = NudgeScheduler()
        _ = n.tick(activeSeconds: -300, settings: PauseSettings(), allowed: true)
        XCTAssertEqual(run(&n, 600).first?.0, 600)
    }
}
