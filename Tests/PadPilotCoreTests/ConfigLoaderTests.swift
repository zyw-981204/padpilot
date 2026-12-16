import XCTest
@testable import PadPilotCore

/// 面板滑块产生的是【小数】，配置里的整数键必须能收下小数并四舍五入，
/// 否则解析静默跳过、退回默认值，用户看到的就是「设置完又被还原」。
final class ConfigLoaderTests: XCTestCase {

    func testToastMsAcceptsFractionalValue() throws {
        let config = try ConfigLoader.load(yaml: "osd:\n  toastMs: 2508.06\n")
        XCTAssertEqual(config.osd.toastMs, 2508)
    }

    func testToastMsAcceptsInteger() throws {
        let config = try ConfigLoader.load(yaml: "osd:\n  toastMs: 2500\n")
        XCTAssertEqual(config.osd.toastMs, 2500)
    }

    /// 写错类型必须报错，不能当没看见然后偷偷用默认值
    func testToastMsRejectsNonNumber() {
        XCTAssertThrowsError(try ConfigLoader.load(yaml: "osd:\n  toastMs: \"久一点\"\n"))
    }

    func testHoldMsAcceptsFractionalValue() throws {
        let config = try ConfigLoader.load(yaml: "input:\n  holdMs: 260.4\n")
        XCTAssertEqual(config.input.holdMs, 260)
    }

    func testDoubleTapMsRejectsNonNumber() {
        XCTAssertThrowsError(try ConfigLoader.load(yaml: "input:\n  doubleTapMs: fast\n"))
    }
}

// MARK: - 内置 bind 菜单

extension ConfigLoaderTests {

    private var windowsYAML: String {
        """
        menus:
          windows:
            - { label: "会话一", app: "com.mitchellh.ghostty", tab: "一" }
            - { label: "会话二", app: "com.mitchellh.ghostty", tab: "二" }
        """
    }

    /// 槽位数量必须恒等于 windows 的容量，否则后面几格永远选不到
    func testBindMenuAlwaysHasFullCapacity() throws {
        let config = try ConfigLoader.load(yaml: windowsYAML)
        XCTAssertEqual(config.menus["bind"]?.count, Config.maxMenuItems)
    }

    /// 每一格要标出当前占着谁，长按时才知道会覆盖掉什么
    func testBindMenuLabelsShowOccupants() throws {
        let config = try ConfigLoader.load(yaml: windowsYAML)
        let labels = config.menus["bind"]?.map(\.label) ?? []
        XCTAssertEqual(labels.first, "1 · 会话一")
        XCTAssertEqual(labels.dropFirst().first, "2 · 会话二")
        XCTAssertEqual(labels.last, "\(Config.maxMenuItems) · 空")
    }

    func testBindMenuActionsAreSlotsInOrder() throws {
        let config = try ConfigLoader.load(yaml: windowsYAML)
        let slots = (config.menus["bind"] ?? []).map { item -> Int in
            if case .bindFrontWindow(let slot) = item.action { return slot }
            return -1
        }
        XCTAssertEqual(slots, Array(1...Config.maxMenuItems))
    }

    /// 手写 bind 菜单必须报错 —— 否则就会出现两边槽位数对不齐
    func testHandWrittenBindMenuIsRejected() {
        let yaml = """
        menus:
          windows:
            - { label: "会话一", app: "com.mitchellh.ghostty" }
          bind:
            - { label: "绑到 1", action: bindWindow, slot: 1 }
        """
        XCTAssertThrowsError(try ConfigLoader.load(yaml: yaml))
    }

    func testBindMenuExistsEvenWithoutWindowsMenu() throws {
        let config = try ConfigLoader.load(yaml: "menus:\n  actions:\n    - { label: \"存\", action: hotkey, keys: \"cmd+s\" }\n")
        XCTAssertEqual(config.menus["bind"]?.count, Config.maxMenuItems)
        XCTAssertEqual(config.menus["bind"]?.first?.label, "1 · 空")
    }

    func testPushWindowActionParses() throws {
        let config = try ConfigLoader.load(yaml: "bindings:\n  r2: { action: pushWindow }\n")
        XCTAssertEqual(config.bindings[.r2]?.tap, .pushFrontWindow)
    }
}

// MARK: - 内置模板自检

extension ConfigLoaderTests {
    /// 内置模板是「配置解析失败」时的兜底，它自己必须永远能解析。
    /// 之前它连一条测试都没有 —— 往里加字段时只有 Swift 编译器在挡，
    /// YAML 层面写错会一路溜到用户机器上。
    func testDefaultConfigTemplateParses() throws {
        let config = try ConfigLoader.load(yaml: DefaultConfig.yaml)
        XCTAssertFalse(config.bindings.isEmpty, "模板里得有按键绑定")
        XCTAssertNotNil(config.menus["windows"], "模板里得有 windows 队列")
        XCTAssertEqual(config.menus["bind"]?.count, Config.maxMenuItems)
    }

    /// 模板里凡是引用了菜单的绑定，那个菜单必须存在（validate 会拦，这里做双保险）
    func testDefaultConfigMenuReferencesResolve() throws {
        let config = try ConfigLoader.load(yaml: DefaultConfig.yaml)
        for (_, binding) in config.bindings {
            for action in [binding.tap, binding.hold, binding.doubleTap].compactMap({ $0 }) {
                if case .openRadial(let menu) = action {
                    // 内置菜单（bind 在加载时生成、waiting 在打开时现算）不在 config.menus 里
                    guard !Config.builtinMenus.contains(menu) else { continue }
                    XCTAssertNotNil(config.menus[menu], "模板引用了不存在的菜单 \(menu)")
                }
            }
        }
    }
}
