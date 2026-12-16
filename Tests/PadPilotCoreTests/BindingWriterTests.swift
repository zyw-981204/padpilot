import XCTest
@testable import PadPilotCore

final class BindingWriterTests: XCTestCase {

    private func hotkey(_ s: String) -> Action { .hotkey(try! Keycodes.parse(s)) }

    private let sample = """
    input:
      deadzone: 0.20

    bindings:
      a:  { action: hotkey, keys: "return" }
      # X 是语音输入，别乱改
      x:  { action: doubleTapModifier, modifier: "control" }
      l1:
        tap:  { action: cycleWindow, dir: prev }
        hold: { action: radial, menu: windows }

    menus:
      windows:
        - { label: "Ghostty", app: "com.mitchellh.ghostty" }
    """

    func test_替换已存在的简写条目() throws {
        let out = try BindingWriter.setBinding(
            in: sample, button: .a, binding: Binding(tap: hotkey("cmd+return")))
        XCTAssertTrue(out.contains(#"  a: { action: hotkey, keys: "cmd+return" }"#))
        XCTAssertFalse(out.contains(#"keys: "return" }"#))
    }

    func test_替换时保留其它条目和注释() throws {
        let out = try BindingWriter.setBinding(
            in: sample, button: .a, binding: Binding(tap: hotkey("escape")))
        XCTAssertTrue(out.contains("# X 是语音输入，别乱改"), "注释不该被冲掉")
        XCTAssertTrue(out.contains("modifier: \"control\""), "其它条目不该被动")
        XCTAssertTrue(out.contains("menus:"), "bindings 以外的段不该被动")
        XCTAssertTrue(out.contains("deadzone: 0.20"))
    }

    func test_多手势会展开成嵌套写法() throws {
        let out = try BindingWriter.setBinding(
            in: sample, button: .a,
            binding: Binding(tap: hotkey("return"), hold: hotkey("cmd+return")))
        XCTAssertTrue(out.contains("  a:\n"))
        XCTAssertTrue(out.contains(#"    tap: { action: hotkey, keys: "return" }"#))
        XCTAssertTrue(out.contains(#"    hold: { action: hotkey, keys: "cmd+return" }"#))
    }

    func test_替换多行嵌套条目不会串到下一条() throws {
        let out = try BindingWriter.setBinding(
            in: sample, button: .l1, binding: Binding(tap: hotkey("space")))
        XCTAssertTrue(out.contains(#"  l1: { action: hotkey, keys: "space" }"#))
        XCTAssertFalse(out.contains("menu: windows"), "旧的 hold 行应被一并替换掉")
        XCTAssertTrue(out.contains("menus:"), "同名前缀的 menus: 段不能被误伤")
        XCTAssertTrue(out.contains(#"- { label: "Ghostty""#))
    }

    func test_新按键会被追加进去() throws {
        let out = try BindingWriter.setBinding(
            in: sample, button: .y, binding: Binding(tap: hotkey("cmd+c")))
        XCTAssertTrue(out.contains(#"  y: { action: hotkey, keys: "cmd+c" }"#))
        XCTAssertTrue(out.contains("menus:"))
        // 追加后仍然能被解析
        XCTAssertNoThrow(try ConfigLoader.load(yaml: out))
    }

    func test_写回后的配置仍然能被解析() throws {
        var text = sample
        text = try BindingWriter.setBinding(in: text, button: .b, binding: Binding(tap: hotkey("escape")))
        text = try BindingWriter.setBinding(in: text, button: .a,
            binding: Binding(tap: hotkey("return"), hold: hotkey("cmd+return")))
        let config = try ConfigLoader.load(yaml: text)
        XCTAssertEqual(config.bindings[.b]?.tap, hotkey("escape"))
        XCTAssertEqual(config.bindings[.a]?.hold, hotkey("cmd+return"))
        XCTAssertEqual(config.bindings[.x]?.tap, .doubleTapModifier(.control))
    }

    func test_空绑定等于删除条目() throws {
        let out = try BindingWriter.setBinding(in: sample, button: .a, binding: Binding())
        XCTAssertFalse(out.contains("  a:"))
        XCTAssertNoThrow(try ConfigLoader.load(yaml: out))
    }

    func test_按别名书写的条目也能被替换() throws {
        let withAlias = sample.replacingOccurrences(of: "  l1:", with: "  lb:")
        let out = try BindingWriter.setBinding(
            in: withAlias, button: .l1, binding: Binding(tap: hotkey("space")))
        XCTAssertTrue(out.contains(#"  l1: { action: hotkey, keys: "space" }"#))
        XCTAssertFalse(out.contains("  lb:"))
    }
}
