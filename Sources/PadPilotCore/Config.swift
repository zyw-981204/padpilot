import Foundation

/// 一个按键上可以绑三种手势，互不影响。
/// 任意按键都能绑任意手势 —— 没有"只有 L1/R1 才能长按"这种特殊规则。
public struct Binding: Equatable, Sendable {
    public var tap: Action?
    public var hold: Action?
    public var doubleTap: Action?

    public init(tap: Action? = nil, hold: Action? = nil, doubleTap: Action? = nil) {
        self.tap = tap
        self.hold = hold
        self.doubleTap = doubleTap
    }

    /// 是否需要为了识别双击而延迟单击。
    /// 只有真绑了 doubleTap 才付这个延迟代价，否则单击零延迟。
    public var needsDoubleTapWindow: Bool { doubleTap != nil }

    public var isEmpty: Bool { tap == nil && hold == nil && doubleTap == nil }
}

public struct InputConfig: Equatable, Sendable {
    /// 摇杆死区。探针实测静息漂移到过 0.144，取 0.20。
    public var deadzone: Double = 0.20
    /// 雷达菜单选中阈值，需明显高于死区以免误选。
    public var selectThreshold: Double = 0.50
    /// 长按判定毫秒。手柄按住期间零重复事件，只能靠定时器。
    public var holdMs: Int = 250
    /// 双击判定窗口毫秒。实测连击间隔 90~105ms。
    public var doubleTapMs: Int = 300
    /// 雷达菜单里换方向的【停留判定】毫秒：新方向要按住这么久，高亮才移过去。
    /// 8 项时每个扇区只有 45°，推到对角线上手一抖就串格；
    /// 加一道停留判定，抖动撑不过这段时间，就不会误跳。0 = 关掉，立刻响应。
    public var selectDwellMs: Int = 150

    /// 鼠标灵敏度：摇杆推到底时的像素/秒。
    public var mouseSpeed: Double = 1500
    /// 加速曲线指数。1 = 线性；越大则轻推越精细、推到底才快。
    public var mouseCurve: Double = 2.0
    /// 滚动灵敏度
    public var scrollSpeed: Double = 9

    /// 哪根摇杆管鼠标，另一根就管滚动。
    /// 雷达菜单打开时【左摇杆】恒定用来选向 —— 按住 L1/L2 的是左手食指，
    /// 用左拇指选最顺；这一条不跟着这里变。
    public var mouseStick: Stick = .left

    public init() {}

    public init(deadzone: Double, selectThreshold: Double, holdMs: Int, doubleTapMs: Int) {
        self.deadzone = deadzone
        self.selectThreshold = selectThreshold
        self.holdMs = holdMs
        self.doubleTapMs = doubleTapMs
    }

    public static let mouseSpeedRange: ClosedRange<Double> = 300...4000
    public static let mouseCurveRange: ClosedRange<Double> = 1.0...3.5
    public static let scrollSpeedRange: ClosedRange<Double> = 2...30
    public static let selectDwellMsRange: ClosedRange<Double> = 0...500
}

/// 会话状态 HUD：屏幕角上常驻一小条，列出队列里每个目标在跑还是在等你。
public struct HUDConfig: Equatable, Sendable {
    public var enabled: Bool = false
    public var corner: HUDCorner = .topRight
    /// 刷新间隔毫秒。每次刷新要走 AX 查一遍所有目标，别调太小。
    public var refreshMs: Int = 2000
    public init() {}
    public static let refreshMsRange: ClosedRange<Double> = 500...10000
}

public enum HUDCorner: String, Equatable, Sendable, CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight
}

/// 屏幕提示（OSD）相关设置
public struct OSDConfig: Equatable, Sendable {
    /// toast 停留毫秒。躺着看远处大屏时 1 秒太短，读不完就没了。
    public var toastMs: Int = 1800
    public init() {}
    public static let toastMsRange: ClosedRange<Double> = 600...6000
}

public struct MenuItem: Equatable, Sendable {
    public let label: String
    public let action: Action
    public init(label: String, action: Action) {
        self.label = label
        self.action = action
    }
}

public struct Config: Equatable, Sendable {
    public var input: InputConfig
    public var osd: OSDConfig
    public var hud = HUDConfig()
    public var bindings: [PadButton: Binding]
    public var menus: [String: [MenuItem]]

    public init(input: InputConfig = InputConfig(),
                osd: OSDConfig = OSDConfig(),
                bindings: [PadButton: Binding] = [:],
                menus: [String: [MenuItem]] = [:]) {
        self.input = input
        self.osd = osd
        self.bindings = bindings
        self.menus = menus
    }


    /// 雷达菜单最多 8 格（对应摇杆八方向）。windows 巡逻队列的容量也是这个数。
    public static let maxMenuItems = 8

    /// 内置菜单名 —— 配置里不许自己写，加载时现场生成。
    /// 手写的话就会出现「windows 加到第 6 项，bind 菜单却还是 4 个槽位、
    /// 后两项根本选不到」这种两边对不齐的坑。
    public static let builtinMenus: Set<String> = ["bind", "waiting"]

    /// 绑定菜单：槽位数量恒等于 maxMenuItems，每格标出当前占着谁。
    /// 长按扫一眼就知道这一下会覆盖掉什么，而不是对着「绑到 3」瞎猜。
    public static func bindMenu(windows: [MenuItem]) -> [MenuItem] {
        (1...maxMenuItems).map { slot in
            let occupant = slot <= windows.count ? windows[slot - 1].label : "空"
            return MenuItem(label: "\(slot) · \(occupant)", action: .bindFrontWindow(slot: slot))
        }
    }
}

public struct ConfigError: Error, CustomStringConvertible {
    public let description: String
    public init(_ message: String) { self.description = message }
}
