import XCTest
@testable import PadPilotCore

final class WindowQueueTests: XCTestCase {

    private func target(_ label: String, app: String = "com.mitchellh.ghostty",
                        tab: String? = nil, title: String? = nil) -> WindowTarget {
        WindowTarget(label: label, app: app, titlePattern: title, tabPattern: tab)
    }

    func testAppendsWhenRoomLeft() {
        let plan = WindowQueue.plan(
            existing: [target("A", tab: "a"), target("B", tab: "b")],
            staleSlots: [], incoming: target("C", tab: "c"), capacity: 8)
        XCTAssertEqual(plan, .append(slot: 3))
    }

    func testAppendsIntoEmptyQueue() {
        let plan = WindowQueue.plan(
            existing: [], staleSlots: [], incoming: target("A", tab: "a"), capacity: 8)
        XCTAssertEqual(plan, .append(slot: 1))
    }

    func testDetectsDuplicateByPatternNotLabel() {
        // label 不同（标题带了 spinner），但寻址用的 app + tab 正则一样 → 算同一个
        let existing = [target("A", tab: "a"), target("◐ 正在跑", tab: "b")]
        let plan = WindowQueue.plan(
            existing: existing, staleSlots: [], incoming: target("B", tab: "b"), capacity: 8)
        XCTAssertEqual(plan, .duplicate(slot: 2))
    }

    func testDifferentAppSameTabIsNotDuplicate() {
        let existing = [target("A", app: "com.google.Chrome", tab: "x")]
        let plan = WindowQueue.plan(
            existing: existing, staleSlots: [],
            incoming: target("A", app: "com.mitchellh.ghostty", tab: "x"), capacity: 8)
        XCTAssertEqual(plan, .append(slot: 2))
    }

    func testReplacesFirstStaleWhenFull() {
        let existing = (1...4).map { target("T\($0)", tab: "t\($0)") }
        let plan = WindowQueue.plan(
            existing: existing, staleSlots: [4, 2],
            incoming: target("新会话", tab: "new"), capacity: 4)
        XCTAssertEqual(plan, .replaceStale(slot: 2, oldLabel: "T2"))
    }

    func testFullWhenNothingStale() {
        let existing = (1...4).map { target("T\($0)", tab: "t\($0)") }
        let plan = WindowQueue.plan(
            existing: existing, staleSlots: [],
            incoming: target("新会话", tab: "new"), capacity: 4)
        XCTAssertEqual(plan, .full)
    }

    /// 重复判定优先于「满了」：已经在队列里就该提示它在第几项，而不是报满
    func testDuplicateWinsOverFull() {
        let existing = (1...4).map { target("T\($0)", tab: "t\($0)") }
        let plan = WindowQueue.plan(
            existing: existing, staleSlots: [1],
            incoming: target("别的名字", tab: "t3"), capacity: 4)
        XCTAssertEqual(plan, .duplicate(slot: 3))
    }

    /// staleSlots 里混进了越界的槽位不能崩，直接忽略
    func testIgnoresOutOfRangeStaleSlots() {
        let existing = (1...2).map { target("T\($0)", tab: "t\($0)") }
        let plan = WindowQueue.plan(
            existing: existing, staleSlots: [7],
            incoming: target("新", tab: "new"), capacity: 2)
        XCTAssertEqual(plan, .full)
    }
}
