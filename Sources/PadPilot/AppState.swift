import Foundation
import SwiftUI
import PadPilotCore

/// 控制面板的数据源。AppDelegate 往里写，SwiftUI 读。
final class AppState: ObservableObject {
    @Published var padConnected = false
    @Published var padName: String?
    @Published var hapticsAvailable = false
    @Published var config = Config()
    @Published var configError: String?
    /// 最近按下的键 → 时间戳。面板据此做实时高亮，用来一眼确认手柄通不通。
    @Published var recentlyPressed: [PadButton: Date] = [:]
    /// 当前所在目标的 label（位置记忆）
    @Published var currentPosition: String?
    /// 录制「鼠标点击」时选左键还是右键
    @Published var recorderClickRight = false

    /// 手感参数的实时值。滑块直接改它，即时生效；写盘是防抖的。
    @Published var liveInput = InputConfig()
    @Published var liveOSD = OSDConfig()
    @Published var hudEnabled = false
    /// 有几个会话跑完了还没去看
    @Published var unattendedCount = 0
    /// 待处理的 agent 通知队列
    @Published var pending: [AgentNotification] = []
    /// windows 菜单每一项当前的可达性，面板据此标状态
    @Published var windowsHealth: [WindowResolver.Availability] = []

    // MARK: - 手动扫描

    @Published var discovered: [DiscoveredTarget] = []
    @Published var hasScanned = false
    @Published var isScanning = false
    @Published var isLoadingOrca = false
    @Published var orcaError: String?
    @Published var sessionGroups: [SessionGroup] = []
    @Published var sessionCatalogNotice: String?
    var isBrowsingSessions = false
    @Published var scanMessage: String?
    @Published var targetFeedback: String?
    @Published var targetFeedbackFailed = false
    /// 面板聚焦时为 true —— 此时手柄只指示不执行
    @Published var isTestMode = false

    func buttonName(_ button: PadButton) -> String {
        guard padName?.localizedCaseInsensitiveContains("xbox") == true else {
            return button.displayName
        }
        switch button {
        case .l1: return "LB"
        case .r1: return "RB"
        case .l2: return "LT"
        case .r2: return "RT"
        case .menu: return "Menu"
        case .options: return "View"
        default: return button.displayName
        }
    }

    // MARK: - 录制绑定

    enum RecorderPhase: Equatable {
        case idle
        /// 等你按手柄上要绑定的键
        case waitingButton
        /// 已选好手柄键，正在配动作（选类型 / 等键盘按键）
        case configuring(PadButton)
        /// 键录好了，等选发送方式并保存
        case captured(PadButton, Hotkey)
    }

    /// 这个按键要绑什么类型的动作。
    /// 不只是键盘快捷键 —— 雷达菜单、巡逻这些内置动作也要能在面板里绑，
    /// 否则想把「长按开菜单」挪到别的键就只能手改 YAML。
    enum ActionKind: String, CaseIterable {
        case key = "键盘按键"
        case radial = "雷达菜单"
        case cycle = "窗口巡逻"
        case back = "回到上一个"
        case panel = "控制面板"
        case quickSelect = "快速选择会话"
        case click = "鼠标点击"

        var needsKeyCapture: Bool { self == .key }
    }

    /// 录到键之后，怎么把它发出去
    enum SendMode: String, CaseIterable {
        case once = "按一下发送"
        case doubleTap = "双击"
        case hold = "按住不放"

        var hint: String {
            switch self {
            case .once: return "普通快捷键"
            case .doubleTap: return "系统听写那种双击手势；只对修饰键有意义"
            case .hold: return "手柄键按住期间目标键一直保持按下 —— 用于「按住说话」型语音输入"
            }
        }
    }

    @Published var recorder: RecorderPhase = .idle
    @Published var recorderGesture: BindingWriter.Gesture = .tap
    @Published var recorderSendMode: SendMode = .once
    @Published var recorderActionKind: ActionKind = .key
    @Published var recorderMenu: String = "windows"
    @Published var recorderCycleNext: Bool = true
    @Published var recorderMessage: String?

    var recorderButton: PadButton? {
        switch recorder {
        case .configuring(let b): return b
        case .captured(let b, _): return b
        default: return nil
        }
    }

    func markPressed(_ button: PadButton) {
        let now = Date()
        recentlyPressed[button] = now
        // 到期后清掉，才能触发一次重绘把高亮熄掉
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            if self.recentlyPressed[button] == now { self.recentlyPressed[button] = nil }
        }
    }
}

enum TargetPickerMode: Identifiable {
    case add
    case replace(slot: Int, expected: WindowTarget)

    var id: Int {
        switch self {
        case .add: return 0
        case .replace(let slot, _): return slot
        }
    }

    var title: String {
        switch self {
        case .add: return "添加切换目标"
        case .replace: return "重新选择目标"
        }
    }
}

/// 把 Action 渲染成人话
enum ActionDescription {
    static func text(_ action: Action) -> String {
        switch action {
        case .hotkey(let hk):
            return Keycodes.describe(hk)
        case .doubleTapModifier(let m):
            return "双击 \(m.name)"
        case .activateWindow(let t):
            return "切到 \(t.label)"
        case .cycleWindow(let dir):
            return dir == .next ? "下一个窗口" : "上一个窗口"
        case .backToPrevious:
            return "回到上一个"
        case .gotoNotification:
            return "跳到完成的会话"
        case .moveMouse:
            return "移动鼠标"
        case .mouseClick(let right):
            return right ? "鼠标右键" : "鼠标左键"
        case .openRadial(let menu):
            return "雷达菜单：\(menu)"
        case .bindFrontWindow(let slot):
            return "绑定到槽位 \(slot)"
        case .pushFrontWindow:
            return "当前窗口入队"
        case .shell(let cmd):
            return "命令：\(cmd.prefix(28))"
        case .scroll:
            return "滚动"
        case .showPanel:
            return "打开控制面板"
        case .showSessionPicker:
            return "快速选择会话"
        case .toggleHUD:
            return "开关会话状态 HUD"
        case .holdKey(let hk):
            return "按住 \(Keycodes.describe(hk))"
        case .keyDownOnly(let hk), .keyUpOnly(let hk):
            return "按住 \(Keycodes.describe(hk))"
        }
    }
}

extension PadButton {
    /// 面板上显示的名字
    var displayName: String {
        switch self {
        case .a: return "A"
        case .b: return "B"
        case .x: return "X"
        case .y: return "Y"
        case .l1: return "L1"
        case .r1: return "R1"
        case .l2: return "L2"
        case .r2: return "R2"
        case .l3: return "左摇杆按下"
        case .r3: return "右摇杆按下"
        case .dpadUp: return "十字键 ↑"
        case .dpadDown: return "十字键 ↓"
        case .dpadLeft: return "十字键 ←"
        case .dpadRight: return "十字键 →"
        case .menu: return "Start"
        case .options: return "Select"
        }
    }

    /// 面板里的排列顺序
    static let displayOrder: [PadButton] = [
        .a, .b, .x, .y,
        .l1, .r1, .l2, .r2,
        .dpadUp, .dpadDown, .dpadLeft, .dpadRight,
        .l3, .r3, .menu, .options,
    ]
}
