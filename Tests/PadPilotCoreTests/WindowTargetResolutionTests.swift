import XCTest
@testable import PadPilotCore

final class WindowTargetResolutionTests: XCTestCase {
    func test_同名不同应用或规则不能共享定位身份() {
        let first = WindowTarget(label: "任务", app: "terminal", titlePattern: "first")
        let second = WindowTarget(label: "任务", app: "browser", titlePattern: "first")
        let third = WindowTarget(label: "任务", app: "terminal", titlePattern: "second")
        let tab = WindowTarget(label: "任务", app: "terminal", titlePattern: nil, tabPattern: "first")
        XCTAssertEqual(Set([first, second, third, tab].map(WindowTargetIdentity.init)).count, 4)
    }

    func test_改展示名不丢失已有窗口身份() {
        let first = WindowTarget(label: "旧名", app: "terminal", titlePattern: nil, tabPattern: "task")
        let renamed = WindowTarget(label: "新名", app: "terminal", titlePattern: nil, tabPattern: "task")
        XCTAssertEqual(WindowTargetIdentity(first), WindowTargetIdentity(renamed))
    }

    func test_不存在的目标不选择其他窗口() {
        XCTAssertEqual(WindowTargetMatch.resolve(titles: ["other"], pattern: "^task$"), .missing)
    }

    func test_只选择唯一匹配并忽略忙闲前缀变化() {
        XCTAssertEqual(WindowTargetMatch.resolve(titles: ["other", "◐ task"], pattern: "^task$"), .unique(1))
    }

    func test_同名窗口和宽泛规则要求重新选择而不是选择第一项() {
        XCTAssertEqual(WindowTargetMatch.resolve(titles: ["task", "task"], pattern: "^task$"), .ambiguous)
        XCTAssertEqual(WindowTargetMatch.resolve(titles: ["task one", "task two"], pattern: "task"), .ambiguous)
    }
}
