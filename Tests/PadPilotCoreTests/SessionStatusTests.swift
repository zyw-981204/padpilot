import XCTest
@testable import PadPilotCore

final class SessionActivityTests: XCTestCase {

    func testRunningSpinnerGlyphs() {
        for glyph in ["◐", "◓", "◑", "◒"] {
            XCTAssertEqual(SessionStatus.activity(ofTitle: "\(glyph) 正在思考…"), .running, glyph)
        }
    }

    func testBrailleSpinnersCountAsRunning() {
        for glyph in ["⠋", "⠙", "⠹", "⣾", "⣷"] {
            XCTAssertEqual(SessionStatus.activity(ofTitle: "\(glyph) building"), .running, glyph)
        }
    }

    func testIdleGlyph() {
        XCTAssertEqual(SessionStatus.activity(ofTitle: "✳ 个人记忆系统调研"), .idle)
    }

    /// 认不出来的开头一律 plain —— 宁可少报，不要把普通标题当成状态
    func testPlainTitles() {
        XCTAssertEqual(SessionStatus.activity(ofTitle: "个人记忆系统调研"), .plain)
        XCTAssertEqual(SessionStatus.activity(ofTitle: "~/Projects/demo"), .plain)
        XCTAssertEqual(SessionStatus.activity(ofTitle: ""), .plain)
        XCTAssertEqual(SessionStatus.activity(ofTitle: nil), .plain)
        XCTAssertEqual(SessionStatus.activity(ofTitle: "★ 收藏"), .plain)
    }

    func testLeadingWhitespaceIsIgnored() {
        XCTAssertEqual(SessionStatus.activity(ofTitle: "   ◐ 跑着呢"), .running)
    }
}

final class SessionTrackerTests: XCTestCase {

    private func feed(_ tracker: SessionTracker,
                      _ pairs: [(String, SessionActivity)],
                      at now: Double) -> [SessionSnapshot] {
        tracker.update(pairs.map { (label: $0.0, activity: $0.1) }, now: now)
    }

    func testTimerKeepsRunningWhileStateUnchanged() {
        let tracker = SessionTracker()
        _ = feed(tracker, [("A", .running)], at: 100)
        let snaps = feed(tracker, [("A", .running)], at: 160)
        XCTAssertEqual(snaps.first?.since, 100, "状态没变就不该重置计时，否则「跑了多久」永远是 0")
    }

    func testStateChangeResetsTimer() {
        let tracker = SessionTracker()
        _ = feed(tracker, [("A", .running)], at: 100)
        let snaps = feed(tracker, [("A", .idle)], at: 160)
        XCTAssertEqual(snaps.first?.since, 160)
    }

    func testRunningToIdleMarksJustFinished() {
        let tracker = SessionTracker()
        _ = feed(tracker, [("A", .running)], at: 100)
        let snaps = feed(tracker, [("A", .idle)], at: 160)
        XCTAssertTrue(snaps.first?.justFinished == true)
        XCTAssertEqual(tracker.unattendedCount(), 1)
    }

    /// 「刚跑完」要一直亮着，不能下一轮轮询就自己消失
    func testJustFinishedIsSticky() {
        let tracker = SessionTracker()
        _ = feed(tracker, [("A", .running)], at: 100)
        _ = feed(tracker, [("A", .idle)], at: 160)
        let snaps = feed(tracker, [("A", .idle)], at: 220)
        XCTAssertTrue(snaps.first?.justFinished == true)
    }

    func testAcknowledgeClearsJustFinished() {
        let tracker = SessionTracker()
        _ = feed(tracker, [("A", .running)], at: 100)
        _ = feed(tracker, [("A", .idle)], at: 160)
        tracker.acknowledge(label: "A")
        let snaps = feed(tracker, [("A", .idle)], at: 220)
        XCTAssertFalse(snaps.first?.justFinished == true)
        XCTAssertEqual(tracker.unattendedCount(), 0)
    }

    /// 一开始就是 idle（没经历过 running）不算「刚跑完」
    func testIdleFromColdStartIsNotJustFinished() {
        let tracker = SessionTracker()
        let snaps = feed(tracker, [("A", .idle)], at: 100)
        XCTAssertFalse(snaps.first?.justFinished == true)
    }

    /// 又开始跑了，就不该再显示「刚跑完」
    func testRestartClearsJustFinished() {
        let tracker = SessionTracker()
        _ = feed(tracker, [("A", .running)], at: 100)
        _ = feed(tracker, [("A", .idle)], at: 160)
        let snaps = feed(tracker, [("A", .running)], at: 200)
        XCTAssertFalse(snaps.first?.justFinished == true)
        XCTAssertEqual(tracker.unattendedCount(), 0)
    }

    /// 从队列里删掉的项不该继续占着记忆
    func testDroppedLabelIsForgotten() {
        let tracker = SessionTracker()
        _ = feed(tracker, [("A", .running), ("B", .running)], at: 100)
        _ = feed(tracker, [("A", .running)], at: 160)
        let snaps = feed(tracker, [("A", .running), ("B", .idle)], at: 220)
        XCTAssertEqual(snaps.last?.since, 220, "B 回来时应该是全新的，不带旧计时")
        XCTAssertFalse(snaps.last?.justFinished == true, "也不该凭空算成刚跑完")
    }

    func testOrderFollowsInput() {
        let tracker = SessionTracker()
        let snaps = feed(tracker, [("C", .idle), ("A", .running), ("B", .plain)], at: 100)
        XCTAssertEqual(snaps.map(\.label), ["C", "A", "B"])
    }
}

extension SessionTrackerTests {
    /// 按 Select 要先跳最近跑完的那个
    func testFinishedLabelsAreNewestFirst() {
        let tracker = SessionTracker()
        _ = tracker.update([("A", .running), ("B", .running)], now: 100)
        _ = tracker.update([("A", .idle), ("B", .running)], now: 150)
        _ = tracker.update([("A", .idle), ("B", .idle)], now: 200)
        XCTAssertEqual(tracker.finishedLabelsNewestFirst(), ["B", "A"])
    }

    func testFinishedLabelsExcludeAcknowledged() {
        let tracker = SessionTracker()
        _ = tracker.update([("A", .running), ("B", .running)], now: 100)
        _ = tracker.update([("A", .idle), ("B", .idle)], now: 150)
        tracker.acknowledge(label: "A")
        XCTAssertEqual(tracker.finishedLabelsNewestFirst(), ["B"])
    }

    func testNothingWaitingIsEmpty() {
        let tracker = SessionTracker()
        _ = tracker.update([("A", .running)], now: 100)
        XCTAssertTrue(tracker.finishedLabelsNewestFirst().isEmpty)
    }
}
