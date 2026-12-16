import Foundation

/// 一次按键最终要执行的事情。Actuator 消费它，但不知道它从哪个按键来。
public enum Action: Equatable, Sendable {
    /// 发一个键盘快捷键，例如 cmd+return
    case hotkey(Hotkey)
    /// 双击修饰键手势（macOS 系统听写默认就是「双击 Control」）
    case doubleTapModifier(Modifier)
    /// 切到某个具体窗口
    case activateWindow(WindowTarget)
    /// 在窗口列表里前后翻
    case cycleWindow(CycleDirection)
    /// 回到上一个待过的目标（在最近两个之间来回跳）
    case backToPrevious
    /// 跳到最新一条待处理通知的会话（agent 跑完了叫你回去）
    case gotoNotification
    /// 移动鼠标光标（右摇杆持续输出，每秒约 66 次）
    case moveMouse(dx: Double, dy: Double)
    /// 鼠标点击
    case mouseClick(right: Bool)
    /// 打开雷达菜单
    case openRadial(menu: String)
    /// 把当前最前窗口绑定到某个槽位（覆盖）
    case bindFrontWindow(slot: Int)
    /// 把当前最前窗口追加进巡逻队列（不用挑槽位）。
    /// 具体落在哪一项、要不要顶掉死项，由 WindowQueue.plan 决定。
    case pushFrontWindow
    /// 跑一条 shell 命令
    case shell(String)
    /// 滚动（摇杆持续输出，每秒约 66 次）
    case scroll(dx: Double, dy: Double)
    /// 打开控制面板
    case showPanel
    case showSessionPicker
    /// 开关会话状态 HUD
    case toggleHUD
    /// 按住说话：手柄键按住期间，目标键一直保持按下，松手才抬起。
    /// 适用于「按住某键说话」型的语音输入（发一次快捷键对这类工具无效）。
    case holdKey(Hotkey)
    /// holdKey 的分解，由 Router 产生，配置里写不出来
    case keyDownOnly(Hotkey)
    case keyUpOnly(Hotkey)
}

public enum CycleDirection: String, Equatable, Sendable {
    case next, prev
}

public struct WindowTarget: Hashable, Sendable, Codable {
    public let label: String
    /// bundle identifier，例如 com.mitchellh.ghostty
    public let app: String
    /// 窗口标题正则；nil 表示不挑窗口，激活 app 即可
    public let titlePattern: String?
    /// 窗口【内部】的 tab 标题正则。
    /// 像 Ghostty 这类应用，多个 tab 在 AX 里只对应 1 个窗口，
    /// 光靠窗口寻址切不过去，必须再往窗口里找 AXTabGroup。
    public let tabPattern: String?
    public let orca: OrcaSessionTarget?

    public init(label: String, app: String, titlePattern: String?, tabPattern: String? = nil,
                orca: OrcaSessionTarget? = nil) {
        self.label = label
        self.app = app
        self.titlePattern = titlePattern
        self.tabPattern = tabPattern
        self.orca = orca
    }
}

public struct Modifier: Equatable, Sendable {
    public let name: String
    public let keyCode: UInt16

    public static let control = Modifier(name: "control", keyCode: 0x3B)
    public static let fn      = Modifier(name: "fn",      keyCode: 0x3F)
    public static let command = Modifier(name: "command", keyCode: 0x37)
    public static let option  = Modifier(name: "option",  keyCode: 0x3A)
    public static let shift   = Modifier(name: "shift",   keyCode: 0x38)

    public static func named(_ s: String) -> Modifier? {
        switch s.lowercased() {
        case "control", "ctrl", "⌃": return .control
        case "fn", "function": return .fn
        case "command", "cmd", "⌘": return .command
        case "option", "alt", "opt", "⌥": return .option
        case "shift", "⇧": return .shift
        default: return nil
        }
    }
}

/// 一个键盘快捷键：主键 + 修饰键集合
public struct Hotkey: Equatable, Sendable {
    public let keyCode: UInt16
    public let modifiers: ModifierSet
    /// 原始字符串，用于日志和 OSD 展示
    public let source: String

    public init(keyCode: UInt16, modifiers: ModifierSet, source: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.source = source
    }
}

public struct ModifierSet: OptionSet, Equatable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let command = ModifierSet(rawValue: 1 << 0)
    public static let shift   = ModifierSet(rawValue: 1 << 1)
    public static let option  = ModifierSet(rawValue: 1 << 2)
    public static let control = ModifierSet(rawValue: 1 << 3)
    /// Fn / 地球键。macOS 上它不是普通修饰键，走 maskSecondaryFn。
    public static let function = ModifierSet(rawValue: 1 << 4)
}
