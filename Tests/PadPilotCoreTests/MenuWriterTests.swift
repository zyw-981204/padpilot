import XCTest
@testable import PadPilotCore

final class MenuWriterTests: XCTestCase {

    private let sample = """
    bindings:
      a: { action: hotkey, keys: "return" }

    menus:
      # 这个菜单是巡逻列表，顺序有意义
      windows:
        - { label: "Ghostty", app: "com.mitchellh.ghostty" }
        - { label: "VS Code", app: "com.microsoft.VSCode" }
      actions:
        - { label: "语音", action: hotkey, keys: "fn" }
    """

    private func target(_ label: String, tab: String? = nil) -> WindowTarget {
        WindowTarget(label: label, app: "com.mitchellh.ghostty", titlePattern: nil, tabPattern: tab)
    }

    func test_替换指定槽位() throws {
        let out = try MenuWriter.setItem(in: sample, menu: "windows", slot: 1,
                                         target: target("任务开发", tab: "任务开发"))
        XCTAssertTrue(out.contains(#"- { label: "任务开发", app: "com.mitchellh.ghostty", tab: "任务开发" }"#))
        XCTAssertFalse(out.contains(#"label: "Ghostty""#))
        XCTAssertTrue(out.contains(#"label: "VS Code""#), "其它槽位不该被动")
    }

    func test_保留注释和其它菜单() throws {
        let out = try MenuWriter.setItem(in: sample, menu: "windows", slot: 2, target: target("X"))
        XCTAssertTrue(out.contains("# 这个菜单是巡逻列表，顺序有意义"))
        XCTAssertTrue(out.contains(#"- { label: "语音", action: hotkey, keys: "fn" }"#))
        XCTAssertTrue(out.contains("bindings:"))
    }

    func test_槽位超出范围时追加到末尾() throws {
        let out = try MenuWriter.setItem(in: sample, menu: "windows", slot: 7, target: target("新增"))
        XCTAssertTrue(out.contains(#"label: "新增""#))
        XCTAssertNoThrow(try ConfigLoader.load(yaml: out))
        let config = try ConfigLoader.load(yaml: out)
        XCTAssertEqual(config.menus["windows"]?.count, 3)
        XCTAssertEqual(config.menus["windows"]?.last?.label, "新增")
    }

    func test_追加不会串到下一个菜单() throws {
        let out = try MenuWriter.appendItem(in: sample, menu: "windows", target: target("追加项"))
        let config = try ConfigLoader.load(yaml: out)
        XCTAssertEqual(config.menus["windows"]?.count, 3)
        XCTAssertEqual(config.menus["actions"]?.count, 1, "actions 菜单不该被污染")
    }

    func test_删除条目() throws {
        let out = try MenuWriter.removeItem(in: sample, menu: "windows", slot: 1)
        let config = try ConfigLoader.load(yaml: out)
        XCTAssertEqual(config.menus["windows"]?.count, 1)
        XCTAssertEqual(config.menus["windows"]?.first?.label, "VS Code")
    }

    func test_写回后仍能解析且tab字段保留() throws {
        let out = try MenuWriter.setItem(in: sample, menu: "windows", slot: 1,
                                         target: target("记忆调研", tab: "个人记忆系统调研"))
        let config = try ConfigLoader.load(yaml: out)
        guard case .activateWindow(let t)? = config.menus["windows"]?.first?.action else {
            return XCTFail("第一项不是 activateWindow")
        }
        XCTAssertEqual(t.tabPattern, "个人记忆系统调研")
    }

    func test_菜单不存在时报错而不是默默写坏() {
        XCTAssertThrowsError(try MenuWriter.setItem(
            in: sample, menu: "nope", slot: 1, target: target("X")))
    }

    func test_清空后还能添加第一个目标() throws {
        var yaml = try MenuWriter.removeItem(in: sample, menu: "windows", slot: 2)
        yaml = try MenuWriter.removeItem(in: yaml, menu: "windows", slot: 1)
        XCTAssertEqual(try ConfigLoader.load(yaml: yaml).menus["windows"]?.count, 0)
        let out = try MenuWriter.appendItem(in: yaml, menu: "windows", target: target("新的窗口"))
        let config = try ConfigLoader.load(yaml: out)
        XCTAssertEqual(config.menus["windows"]?.map(\.label), ["新的窗口"])
        XCTAssertEqual(config.menus["actions"]?.count, 1)
        XCTAssertTrue(out.contains("# 这个菜单是巡逻列表，顺序有意义"))
    }

    func test_空列表写法可以添加且不修改其他设置() throws {
        let yaml = """
        menus:
          windows: []
          actions:
            - { label: "保存", action: hotkey, keys: "cmd+s" }
        """
        let out = try MenuWriter.setItem(in: yaml, menu: "windows", slot: 1,
                                         target: target("窗口", tab: "\\(项目\\)"))
        let config = try ConfigLoader.load(yaml: out)
        XCTAssertEqual(config.menus["windows"]?.count, 1)
        XCTAssertEqual(config.menus["actions"]?.first?.label, "保存")
    }

    func test_标题里的控制字符不会破坏配置() throws {
        let title = "第一行\n第二行\t\"标题\""
        let out = try MenuWriter.setItem(in: sample, menu: "windows", slot: 1,
                                         target: target(title, tab: title))
        let config = try ConfigLoader.load(yaml: out)
        guard case .activateWindow(let saved)? = config.menus["windows"]?.first?.action else {
            return XCTFail("目标丢失")
        }
        XCTAssertEqual(saved.label, title)
        XCTAssertEqual(saved.tabPattern, title)
    }
}
