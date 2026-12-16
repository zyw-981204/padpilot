import XCTest
@testable import PadPilotCore

final class RouterTests: XCTestCase {

    // MARK: - helpers

    private func hotkey(_ s: String) -> Action { .hotkey(try! Keycodes.parse(s)) }

    private func makeConfig(
        bindings: [PadButton: Binding] = [:],
        menus: [String: [MenuItem]] = [:]
    ) -> Config {
        var input = InputConfig()
        // 这一组测的是扇区几何和粘性选中，跟停留判定是两码事。
        // 关掉它才能直接断言「推过去就选中」；停留判定本身在 RadialDwellTests 里测。
        input.selectDwellMs = 0
        return Config(input: input, bindings: bindings, menus: menus)
    }

    private var windowsMenu: [MenuItem] {
        [
            MenuItem(label: "Claude Code", action: .activateWindow(WindowTarget(label: "Claude Code", app: "com.mitchellh.ghostty", titlePattern: "claude"))),
            MenuItem(label: "Chrome", action: .activateWindow(WindowTarget(label: "Chrome", app: "com.google.Chrome", titlePattern: nil))),
            MenuItem(label: "VS Code", action: .activateWindow(WindowTarget(label: "VS Code", app: "com.microsoft.VSCode", titlePattern: nil))),
            MenuItem(label: "GoLand", action: .activateWindow(WindowTarget(label: "GoLand", app: "com.jetbrains.goland", titlePattern: nil))),
        ]
    }

    // MARK: - 基本手势

    func test_短按触发绑定的动作() {
        let router = Router(config: makeConfig(bindings: [.a: Binding(tap: hotkey("return"))]))
        XCTAssertEqual(router.handle(.tap(.a)), [.perform(hotkey("return"))])
    }

    func test_只有短按动作的键按得稍久仍然执行一次() {
        let router = Router(config: makeConfig(bindings: [.a: Binding(tap: hotkey("return"))]))
        XCTAssertEqual(router.handle(.holdBegan(.a)), [.perform(hotkey("return"))])
        XCTAssertEqual(router.handle(.holdEnded(.a)), [])
    }

    func test_选择器确认后松开A不会再次发送回车() {
        let router = Router(config: makeConfig(bindings: [.a: Binding(tap: hotkey("return"))]))
        var picker = SessionSelectionInput()
        XCTAssertEqual(picker.handle(.holdBegan(.a), at: 1), .confirm)
        XCTAssertEqual(router.handle(.holdEnded(.a)), [])
    }

    func test_没绑的键短按什么也不做() {
        let router = Router(config: makeConfig())
        XCTAssertEqual(router.handle(.tap(.a)), [])
    }

    func test_任意键都能绑长按_不只是肩键() {
        // 用户明确要求：长按要对所有键开放
        for button in [PadButton.a, .b, .x, .y, .dpadUp, .l3, .r2] {
            let router = Router(config: makeConfig(bindings: [button: Binding(hold: hotkey("cmd+return"))]))
            XCTAssertEqual(router.handle(.holdBegan(button)), [.perform(hotkey("cmd+return"))],
                           "\(button.rawValue) 的长按没生效")
        }
    }

    func test_非雷达长按在满时长瞬间触发_松手时不重复触发() {
        let router = Router(config: makeConfig(bindings: [.a: Binding(hold: hotkey("cmd+return"))]))
        XCTAssertEqual(router.handle(.holdBegan(.a)), [.perform(hotkey("cmd+return"))])
        XCTAssertEqual(router.handle(.holdEnded(.a)), [], "松手时不该再触发一次")
    }

    func test_同一个键的短按和长按互不干扰() {
        let router = Router(config: makeConfig(bindings: [
            .a: Binding(tap: hotkey("return"), hold: hotkey("cmd+return"))
        ]))
        XCTAssertEqual(router.handle(.tap(.a)), [.perform(hotkey("return"))])
        XCTAssertEqual(router.handle(.holdBegan(.a)), [.perform(hotkey("cmd+return"))])
    }

    func test_双击触发独立的动作() {
        let router = Router(config: makeConfig(bindings: [
            .a: Binding(tap: hotkey("return"), doubleTap: .shell("echo hi"))
        ]))
        XCTAssertEqual(router.handle(.doubleTapDetected(.a)), [.perform(.shell("echo hi"))])
    }

    // MARK: - 雷达菜单

    func test_长按打开雷达菜单并进入radial状态() {
        let router = Router(config: makeConfig(
            bindings: [.l1: Binding(hold: .openRadial(menu: "windows"))],
            menus: ["windows": windowsMenu]))

        let out = router.handle(.holdBegan(.l1))
        XCTAssertEqual(out, [.showRadial(menu: "windows", items: windowsMenu, currentIndex: nil),
                             .radialSelection(nil)])
        XCTAssertTrue(router.state.isRadialOpen)
    }

    func test_菜单开着时推摇杆更新选中项() {
        let router = openRadial()
        // 正上方 = 第 0 项
        XCTAssertEqual(router.handle(.stickMoved(.left, x: 0, y: 1)), [.radialSelection(0)])
        // 4 项菜单，正右方 = 第 1 项
        XCTAssertEqual(router.handle(.stickMoved(.left, x: 1, y: 0)), [.radialSelection(1)])
        // 正下方 = 第 2 项
        XCTAssertEqual(router.handle(.stickMoved(.left, x: 0, y: -1)), [.radialSelection(2)])
        // 正左方 = 第 3 项
        XCTAssertEqual(router.handle(.stickMoved(.left, x: -1, y: 0)), [.radialSelection(3)])
    }

    func test_选中项不变时不重复发事件() {
        let router = openRadial()
        XCTAssertEqual(router.handle(.stickMoved(.left, x: 0, y: 1)), [.radialSelection(0)])
        // 66Hz 的摇杆流里绝大多数事件方向没变，必须去重，否则 UI 会被刷爆
        XCTAssertEqual(router.handle(.stickMoved(.left, x: 0.05, y: 0.99)), [])
    }

    func test_摇杆未过阈值时不选中() {
        let router = openRadial()
        // 幅度 0.3 < selectThreshold 0.5
        XCTAssertEqual(router.handle(.stickMoved(.left, x: 0, y: 0.3)), [])
        XCTAssertEqual(router.state, .radial(menu: "windows", items: windowsMenu, trigger: .l1, selection: nil))
    }

    func test_松手时执行选中项并关闭菜单() {
        let router = openRadial()
        _ = router.handle(.stickMoved(.left, x: 1, y: 0))   // 选中第 1 项 Chrome
        let out = router.handle(.holdEnded(.l1))
        XCTAssertEqual(out, [.hideRadial, .perform(windowsMenu[1].action), .toast("Chrome")])
        XCTAssertEqual(router.state, .idle)
    }

    func test_选中是粘性的_摇杆回中不丢失选中() {
        // 手柄摇杆松手会物理自动回中。若回中即取消，用户就得一边捏摇杆一边按触发键。
        let router = openRadial()
        _ = router.handle(.stickMoved(.left, x: 1, y: 0))     // 选中第 1 项
        XCTAssertEqual(router.handle(.stickCentered(.left)), [], "回中不该清空选中")
        // 松手时仍然执行刚才选的那一项
        XCTAssertEqual(router.handle(.holdEnded(.l1)),
                       [.hideRadial, .perform(windowsMenu[1].action), .toast("Chrome")])
    }

    func test_没推过摇杆就松手什么都不做() {
        let router = openRadial()
        XCTAssertEqual(router.handle(.holdEnded(.l1)), [.hideRadial])
        XCTAssertEqual(router.state, .idle)
    }

    func test_菜单开着时按B取消() {
        let router = openRadial()
        _ = router.handle(.stickMoved(.left, x: 1, y: 0))
        XCTAssertEqual(router.handle(.tap(.b)), [.hideRadial, .toast("已取消")])
        XCTAssertEqual(router.state, .idle, "取消后应回到 idle，且不执行任何动作")
    }

    func test_推到新方向会更新选中() {
        let router = openRadial()
        XCTAssertEqual(router.handle(.stickMoved(.left, x: 1, y: 0)), [.radialSelection(1)])
        XCTAssertEqual(router.handle(.stickCentered(.left)), [])
        XCTAssertEqual(router.handle(.stickMoved(.left, x: -1, y: 0)), [.radialSelection(3)])
    }

    func test_菜单开着时除取消键外其它键一律忽略() {
        let router = openRadial()
        XCTAssertEqual(router.handle(.tap(.a)), [])
        XCTAssertEqual(router.handle(.holdBegan(.y)), [])
        XCTAssertTrue(router.state.isRadialOpen, "其它键不该把菜单关掉")
    }

    func test_不是触发键的松开不会关闭菜单() {
        let router = openRadial()
        XCTAssertEqual(router.handle(.holdEnded(.r1)), [])
        XCTAssertTrue(router.state.isRadialOpen)
    }

    func test_菜单开着时右摇杆不影响选中() {
        let router = openRadial()
        XCTAssertEqual(router.handle(.stickMoved(.right, x: 1, y: 0)), [])
    }

    func test_引用了空菜单时给出提示而不是崩溃() {
        let router = Router(config: makeConfig(
            bindings: [.l1: Binding(hold: .openRadial(menu: "nope"))],
            menus: [:]))
        XCTAssertEqual(router.handle(.holdBegan(.l1)), [.toast("菜单 \"nope\" 不存在或为空")])
        XCTAssertEqual(router.state, .idle)
    }

    func test_热重载会关闭开着的菜单() {
        let router = openRadial()
        let out = router.reload(makeConfig())
        XCTAssertEqual(out, [.hideRadial, .toast("配置已重载")])
        XCTAssertEqual(router.state, .idle)
    }

    // MARK: - idle 状态下的摇杆

    func test_两根摇杆分工固定_不需要模式切换() {
        let router = Router(config: makeConfig())
        // 默认：左 = 鼠标，右 = 滚动。随时都在，没有模式要切。
        XCTAssertEqual(router.handle(.stickMoved(.left, x: 0.6, y: 0.3)),
                       [.perform(.moveMouse(dx: 0.6, dy: 0.3))])
        XCTAssertEqual(router.handle(.stickMoved(.right, x: 0, y: -0.8)),
                       [.perform(.scroll(dx: 0, dy: -0.8))])
    }

    func test_mouseStick_可以把两根摇杆的分工换过来() {
        var config = makeConfig()
        config.input.mouseStick = .right
        let router = Router(config: config)
        XCTAssertEqual(router.handle(.stickMoved(.right, x: 0.6, y: 0.3)),
                       [.perform(.moveMouse(dx: 0.6, dy: 0.3))])
        XCTAssertEqual(router.handle(.stickMoved(.left, x: 0, y: -0.8)),
                       [.perform(.scroll(dx: 0, dy: -0.8))])
    }

    func test_雷达菜单打开时另一根摇杆安静() {
        // 选菜单时光标乱跑会很干扰
        let router = openRadial()
        XCTAssertEqual(router.handle(.stickMoved(.right, x: 1, y: 0)), [])
    }

    func test_雷达菜单打开时左摇杆只选向_不动鼠标() {
        // 默认左摇杆管鼠标，但菜单一开它就只负责选向 ——
        // 否则你一边选菜单一边把光标甩到屏幕角落里去了
        let router = openRadial()
        let out = router.handle(.stickMoved(.left, x: 0, y: 1))
        XCTAssertFalse(out.contains { output in
            if case .perform(.moveMouse) = output { return true }
            return false
        }, "菜单期间左摇杆不该动光标")
    }

    // MARK: -

    private func openRadial(currentLabel: String? = nil) -> Router {
        let router = Router(config: makeConfig(
            bindings: [.l1: Binding(hold: .openRadial(menu: "windows"))],
            menus: ["windows": windowsMenu]))
        router.currentTargetLabel = currentLabel
        _ = router.handle(.holdBegan(.l1))
        return router
    }

    func test_雷达菜单会标出当前所在位置() {
        let router = Router(config: makeConfig(
            bindings: [.l1: Binding(hold: .openRadial(menu: "windows"))],
            menus: ["windows": windowsMenu]))
        router.currentTargetLabel = "VS Code"   // 第 2 项
        let out = router.handle(.holdBegan(.l1))
        XCTAssertEqual(out.first, .showRadial(menu: "windows", items: windowsMenu, currentIndex: 2))
    }

    func test_当前位置不在菜单里时不标() {
        let router = Router(config: makeConfig(
            bindings: [.l1: Binding(hold: .openRadial(menu: "windows"))],
            menus: ["windows": windowsMenu]))
        router.currentTargetLabel = "不在菜单里的东西"
        let out = router.handle(.holdBegan(.l1))
        XCTAssertEqual(out.first, .showRadial(menu: "windows", items: windowsMenu, currentIndex: nil))
    }
}

// MARK: - Fn 与「按住说话」

final class HoldKeyAndFnTests: XCTestCase {

    func test_fn可以被解析为主键() throws {
        let fn = try Keycodes.parse("fn")
        XCTAssertEqual(fn.keyCode, 0x3F)
        XCTAssertTrue(fn.modifiers.isEmpty)
        // 别名
        XCTAssertEqual(try Keycodes.parse("globe").keyCode, 0x3F)
    }

    func test_修饰键可以当主键绑定() throws {
        // 「双击 Control」「按住 Fn 说话」都需要修饰键本身可绑
        XCTAssertEqual(try Keycodes.parse("ctrl").keyCode, 0x3B)
        XCTAssertEqual(try Keycodes.parse("cmd").keyCode, 0x37)
        XCTAssertEqual(try Keycodes.parse("shift").keyCode, 0x38)
    }

    func test_fn可以作为组合键的修饰键() throws {
        let hk = try Keycodes.parse("fn+f1")
        XCTAssertTrue(hk.modifiers.contains(.function))
    }

    func test_按住说话在按下时按下目标键_松手时抬起() throws {
        let hold = try Keycodes.parse("fn")
        let config = Config(bindings: [.l2: Binding(hold: .holdKey(hold))])
        let router = Router(config: config)

        // 按住手柄键满 250ms → 目标键按下去，保持
        XCTAssertEqual(router.handle(.holdBegan(.l2)), [.perform(.keyDownOnly(hold))])
        // 松手 → 目标键抬起
        XCTAssertEqual(router.handle(.holdEnded(.l2)), [.perform(.keyUpOnly(hold))])
    }

    func test_普通长按动作松手时不会多发一次() throws {
        let hk = try Keycodes.parse("cmd+return")
        let config = Config(bindings: [.a: Binding(hold: .hotkey(hk))])
        let router = Router(config: config)
        XCTAssertEqual(router.handle(.holdBegan(.a)), [.perform(.hotkey(hk))])
        XCTAssertEqual(router.handle(.holdEnded(.a)), [], "只有 holdKey 才在松手时有动作")
    }

    func test_holdKey能被配置解析和写回() throws {
        let yaml = """
        bindings:
          l2: { action: holdKey, keys: "fn" }
        """
        let config = try ConfigLoader.load(yaml: yaml)
        XCTAssertEqual(config.bindings[.l2]?.tap, .holdKey(try Keycodes.parse("fn")))

        let written = try BindingWriter.setBinding(
            in: yaml, button: .l2,
            binding: Binding(hold: .holdKey(try Keycodes.parse("ctrl"))))
        XCTAssertTrue(written.contains(#"{ action: holdKey, keys: "ctrl" }"#))
        XCTAssertNoThrow(try ConfigLoader.load(yaml: written))
    }
}

// MARK: - 雷达菜单的停留判定

/// 8 项时每个扇区只有 45°，推到交界处手一抖就来回串格。
/// 新方向要连续按住 selectDwellMs 高亮才移动 —— 抖动撑不过这段时间。
final class RadialDwellTests: XCTestCase {

    /// 可控时钟，免得测试去睡真的时间
    private final class Clock {
        var t: Double = 0
        func advance(ms: Double) { t += ms / 1000 }
    }

    private func makeRouter(dwellMs: Int, itemCount: Int = 8) -> (Router, Clock) {
        var config = Config()
        config.input.selectDwellMs = dwellMs
        config.bindings[.l1] = Binding(hold: .openRadial(menu: "m"))
        config.menus["m"] = (1...itemCount).map {
            MenuItem(label: "第\($0)项", action: .hotkey(try! Keycodes.parse("a")))
        }
        let router = Router(config: config)
        let clock = Clock()
        router.now = { clock.t }
        _ = router.handle(.holdBegan(.l1))
        return (router, clock)
    }

    /// 正上方 = 第 0 项；正下方 = 第 4 项（8 项时）
    private func push(_ router: Router, x: Double, y: Double) -> [RouterOutput] {
        router.handle(.stickMoved(.left, x: x, y: y))
    }

    func testSelectionWaitsForDwell() {
        let (router, clock) = makeRouter(dwellMs: 150)

        XCTAssertTrue(push(router, x: 0, y: 1).isEmpty, "刚推过去不该立刻选中")
        clock.advance(ms: 100)
        XCTAssertTrue(push(router, x: 0, y: 1).isEmpty, "还没熬满 150ms")
        clock.advance(ms: 60)
        XCTAssertEqual(push(router, x: 0, y: 1), [.radialSelection(0)], "熬满了才移动高亮")
    }

    func testJitterAcrossBoundaryDoesNotFlip() {
        let (router, clock) = makeRouter(dwellMs: 150)
        // 先稳稳选中第 0 项
        _ = push(router, x: 0, y: 1)
        clock.advance(ms: 200)
        XCTAssertEqual(push(router, x: 0, y: 1), [.radialSelection(0)])

        // 手抖：在相邻格之间来回，每次都撑不过停留时间
        for _ in 0..<10 {
            clock.advance(ms: 40)
            XCTAssertTrue(push(router, x: 0.7, y: 0.7).isEmpty)
            clock.advance(ms: 40)
            XCTAssertTrue(push(router, x: -0.7, y: 0.7).isEmpty)
        }
        // 选中的还是第 0 项，没被抖走
        guard case .radial(_, _, _, let selection) = router.state else {
            return XCTFail("菜单应该还开着")
        }
        XCTAssertEqual(selection, 0)
    }

    func testDeliberateMoveStillGoesThrough() {
        let (router, clock) = makeRouter(dwellMs: 150)
        _ = push(router, x: 0, y: 1)
        clock.advance(ms: 200)
        _ = push(router, x: 0, y: 1)

        // 推到正下方并按住
        XCTAssertTrue(push(router, x: 0, y: -1).isEmpty)
        clock.advance(ms: 200)
        XCTAssertEqual(push(router, x: 0, y: -1), [.radialSelection(4)])
    }

    /// 回中后再推同一个方向，要重新计时，不能沿用上一次的
    func testRecenterResetsDwell() {
        let (router, clock) = makeRouter(dwellMs: 150)
        _ = push(router, x: 0, y: 1)
        clock.advance(ms: 140)
        _ = router.handle(.stickCentered(.left))
        clock.advance(ms: 140)
        XCTAssertTrue(push(router, x: 0, y: 1).isEmpty, "回中后要重新计时")
        clock.advance(ms: 160)
        XCTAssertEqual(push(router, x: 0, y: 1), [.radialSelection(0)])
    }

    func testZeroDwellIsImmediate() {
        let (router, _) = makeRouter(dwellMs: 0)
        XCTAssertEqual(push(router, x: 0, y: 1), [.radialSelection(0)], "设成 0 就该立刻响应")
    }

    /// 低于选中阈值的轻推不该产生任何候选
    func testBelowThresholdDoesNothing() {
        let (router, clock) = makeRouter(dwellMs: 150)
        XCTAssertTrue(push(router, x: 0, y: 0.3).isEmpty)
        clock.advance(ms: 500)
        XCTAssertTrue(push(router, x: 0, y: 0.3).isEmpty)
    }
}

// MARK: - 运行时才知道内容的菜单

final class DynamicMenuTests: XCTestCase {

    private func router(waiting: [String]) -> Router {
        var config = Config()
        config.input.selectDwellMs = 0
        config.bindings[.options] = Binding(hold: .openRadial(menu: "waiting"))
        let router = Router(config: config)
        router.dynamicMenu = { name in
            guard name == "waiting" else { return nil }
            return waiting.map {
                MenuItem(label: $0, action: .activateWindow(
                    WindowTarget(label: $0, app: "com.mitchellh.ghostty", titlePattern: nil)))
            }
        }
        return router
    }

    func testDynamicMenuSuppliesItemsAtOpenTime() {
        let r = router(waiting: ["会话一", "会话二"])
        let out = r.handle(.holdBegan(.options))
        guard case .showRadial(_, let items, _)? = out.first else {
            return XCTFail("应该弹出菜单，实际是 \(out)")
        }
        XCTAssertEqual(items.map(\.label), ["会话一", "会话二"])
    }

    /// 没人在等你的时候，提示要说人话，不能报「菜单不存在」
    func testEmptyDynamicMenuSaysNobodyIsWaiting() {
        let r = router(waiting: [])
        XCTAssertEqual(r.handle(.holdBegan(.options)), [.toast("现在没有会话在等你")])
    }

    /// 静态菜单不受影响
    func testStaticMenuStillWorks() {
        var config = Config()
        config.input.selectDwellMs = 0
        config.bindings[.l1] = Binding(hold: .openRadial(menu: "actions"))
        config.menus["actions"] = [MenuItem(label: "保存", action: .hotkey(try! Keycodes.parse("cmd+s")))]
        let r = Router(config: config)
        r.dynamicMenu = { _ in nil }
        guard case .showRadial(_, let items, _)? = r.handle(.holdBegan(.l1)).first else {
            return XCTFail("静态菜单应该照常弹出")
        }
        XCTAssertEqual(items.map(\.label), ["保存"])
    }
}
