import Foundation

/// Router 的产出。上层照单执行，Router 自己不碰任何系统 API。
public enum RouterOutput: Equatable, Sendable {
    case perform(Action)
    /// currentIndex 是「你现在就在这一项」的下标，用于在菜单里标出当前位置
    case showRadial(menu: String, items: [MenuItem], currentIndex: Int?)
    /// 雷达菜单当前高亮项，nil 表示回中未选
    case radialSelection(Int?)
    case hideRadial
    case toast(String)
}

public enum RouterState: Equatable, Sendable {
    case idle
    case radial(menu: String, items: [MenuItem], trigger: PadButton, selection: Int?)

    public var isRadialOpen: Bool {
        if case .radial = self { return true }
        return false
    }
}

/// 纯逻辑状态机：语义事件 + 配置 → 要执行的动作。
/// 不 import 任何系统框架，因此可以完整单测。
public final class Router {
    /// 雷达菜单开着时的取消键。选中是粘性的，所以必须有显式取消。
    public static let cancelButton: PadButton = .b

    public private(set) var state: RouterState = .idle
    public var config: Config
    /// 当前所在目标的 label。由上层在每次成功切换后写入，
    /// 让雷达菜单能标出「你现在在这」，也让巡逻从真实位置继续。
    public var currentTargetLabel: String?

    /// 运行时才知道内容的菜单（比如「谁在等你」）。返回 nil 表示这个名字不是动态菜单，
    /// 走 config.menus 的静态定义。
    ///
    /// 【为什么这里可以动态】静态菜单坚持不自动生成，是为了位置固定、留住肌肉记忆。
    /// 但「谁在等你」这种菜单，内容本身就是你要的信息，没有位置记忆可言 —— 是例外，不是破例。
    public var dynamicMenu: ((String) -> [MenuItem]?)?

    /// 单调时钟，秒。停留判定要用；做成可替换的，单测才能控制时间。
    public var now: () -> Double = { ProcessInfo.processInfo.systemUptime }

    /// 停留判定用的候选方向：刚推过去、还没熬满 selectDwellMs 的那个。
    private var pendingSelection: Int?
    private var pendingSince: Double = 0

    public init(config: Config) {
        self.config = config
    }

    /// 配置热重载。若此时雷达菜单开着，先关掉，避免菜单项和新配置对不上。
    public func reload(_ newConfig: Config) -> [RouterOutput] {
        config = newConfig
        if state.isRadialOpen {
            state = .idle
            clearPending()
            return [.hideRadial, .toast("配置已重载")]
        }
        return [.toast("配置已重载")]
    }

    private func clearPending() {
        pendingSelection = nil
        pendingSince = 0
    }

    public func handle(_ event: PadEvent) -> [RouterOutput] {
        switch state {
        case .idle:
            return handleIdle(event)
        case .radial(let menu, let items, let trigger, let selection):
            return handleRadial(event, menu: menu, items: items, trigger: trigger, selection: selection)
        }
    }

    // MARK: - idle

    private func handleIdle(_ event: PadEvent) -> [RouterOutput] {
        switch event {
        case .tap(let button):
            guard let action = config.bindings[button]?.tap else { return [] }
            return [.perform(action)]

        case .doubleTapDetected(let button):
            guard let action = config.bindings[button]?.doubleTap else { return [] }
            return [.perform(action)]

        case .holdBegan(let button):
            guard let binding = config.bindings[button] else { return [] }
            guard let action = binding.hold else {
                return binding.tap.map { [.perform($0)] } ?? []
            }
            // 长按绑的是雷达菜单 → 开菜单，等松手才执行
            if case .openRadial(let menuName) = action {
                let resolved = dynamicMenu?(menuName) ?? config.menus[menuName]
                guard let items = resolved, !items.isEmpty else {
                    return [.toast(Config.builtinMenus.contains(menuName)
                                   ? "现在没有会话在等你"
                                   : "菜单 \"\(menuName)\" 不存在或为空")]
                }
                let currentIndex = items.firstIndex { item in
                    if case .activateWindow(let t) = item.action { return t.label == currentTargetLabel }
                    return false
                }
                state = .radial(menu: menuName, items: items, trigger: button, selection: nil)
                clearPending()
                return [.showRadial(menu: menuName, items: items, currentIndex: currentIndex),
                        .radialSelection(nil)]
            }
            // 按住说话：按下时把目标键按下去，一直保持到松手
            if case .holdKey(let hotkey) = action {
                return [.perform(.keyDownOnly(hotkey))]
            }
            // 其它长按动作 → 满 250ms 立即执行，手上马上有反馈
            return [.perform(action)]

        case .holdEnded(let button):
            // 按住说话：松手时把目标键抬起来
            if case .holdKey(let hotkey)? = config.bindings[button]?.hold {
                return [.perform(.keyUpOnly(hotkey))]
            }
            // 其它长按动作已在 holdBegan 执行过了
            return []

        case .stickMoved(let stick, let x, let y):
            // 两根摇杆分工固定，不需要任何模式切换。谁管鼠标由 input.mouseStick 决定，
            // 另一根就管滚动。雷达菜单打开时左摇杆变成选向，见 handleRadial。
            return [.perform(stick == config.input.mouseStick
                             ? .moveMouse(dx: x, dy: y)
                             : .scroll(dx: x, dy: y))]

        case .stickCentered:
            return []
        }
    }

    // MARK: - radial

    private func handleRadial(_ event: PadEvent,
                              menu: String,
                              items: [MenuItem],
                              trigger: PadButton,
                              selection: Int?) -> [RouterOutput] {
        switch event {
        case .stickMoved(let stick, let x, let y):
            guard stick == .left else { return [] }
            // 【粘性选中】只在推出新方向时更新，不因为摇杆回中而清空。
            // 手柄摇杆松手会物理自动回中，若回中即取消，用户就必须一边捏着摇杆
            // 一边按着触发键才能执行，两只手指同时较劲，完全不符合直觉。
            guard let candidate = RadialGeometry.sector(
                x: x, y: y, count: items.count, threshold: config.input.selectThreshold)
            else { return [] }
            guard candidate != selection else { clearPending(); return [] }

            // 【停留判定】8 项时每个扇区只有 45°，推到两格交界处手一抖就来回串。
            // 要求新方向连续按住 selectDwellMs 才真的移动高亮 —— 抖动撑不过这段时间。
            let dwell = Double(config.input.selectDwellMs) / 1000.0
            if dwell > 0 {
                let t = now()
                if candidate != pendingSelection {
                    pendingSelection = candidate
                    pendingSince = t
                    return []
                }
                guard t - pendingSince >= dwell else { return [] }
            }
            clearPending()
            state = .radial(menu: menu, items: items, trigger: trigger, selection: candidate)
            return [.radialSelection(candidate)]

        case .stickCentered:
            // 粘性：摇杆回中不动选中状态。但候选要清掉，
            // 否则「推出去→回中→再推同一个方向」会沿用上一次的计时，等于没有停留判定。
            clearPending()
            return []

        case .holdEnded(let button):
            guard button == trigger else { return [] }
            state = .idle
            clearPending()
            guard let index = selection, items.indices.contains(index) else {
                // 一次都没推过摇杆就松手 = 什么都不做
                return [.hideRadial]
            }
            let item = items[index]
            return [.hideRadial, .perform(item.action), .toast(item.label)]

        case .tap(let button):
            // 选中已经粘住了，所以需要一个显式取消键
            if button == Router.cancelButton {
                state = .idle
                clearPending()
                return [.hideRadial, .toast("已取消")]
            }
            return []

        case .holdBegan, .doubleTapDetected:
            return []
        }
    }
}
