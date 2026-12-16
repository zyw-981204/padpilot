import AppKit
import CoreGraphics
import PadPilotCore

/// 执行动作。不知道按键从哪来，只管做。
final class Actuator {

    private let windows = WindowResolver()
    private let ownBundleId: String
    var orcaInventory: OrcaSessionInventory?
    var onOrcaInventoryChanged: ((OrcaSessionInventory?, String?) -> Void)?
    private struct Navigation {
        let target: WindowTarget
        let launchIfNeeded: Bool
        let completion: ((Bool) -> Void)?
    }
    private var queuedNavigation: Navigation?
    private var navigationInFlight = false
    private var navigationCursorLabel: String?

    /// 位置记忆：当前在哪、上一个在哪。
    /// 【为什么不用下标】用下标的话，雷达菜单直接跳过去时下标不更新，
    /// 巡逻就会从错误的位置继续 —— 这正是之前雷达菜单和巡逻脱节的原因。
    private var lastMouseMove = Date()
    private var position: SessionPosition
    var currentLabel: String? { position.current }
    var previousLabel: String? { position.previous }
    var onPositionChanged: ((String?) -> Void)?

    var onFeedback: ((String, FeedbackKind) -> Void)?
    /// 「窗口巡逻」用的有序列表，来自配置里的某个菜单
    var cycleTargets: [WindowTarget] = [] {
        didSet { windows.retainTargets(cycleTargets) }
    }
    /// 手感参数（鼠标灵敏度这些）。滑块拖动时会即时更新，不用等写盘。
    var input = InputConfig()
    /// 绑定回调：把某个窗口写进配置的第 slot 项
    var onBindWindow: ((Int, WindowTarget) -> Void)?
    /// 入队回调：由上层按 WindowQueue.plan 决定落在哪、要不要顶掉死项，
    /// 返回一句给用户看的话和它的性质。Actuator 只负责拿到最前窗口。
    var onPushWindow: ((WindowTarget) -> (String, FeedbackKind))?
    var onShowPanel: (() -> Void)?
    var onShowSessionPicker: (() -> Void)?
    var onSessionVisited: ((OrcaSessionTarget) -> Void)?
    var onToggleHUD: (() -> Void)?
    /// 待处理通知队列。取最新一条跳过去，跳完出队。
    var pendingNotifications: [AgentNotification] = []
    var onPendingChanged: (([AgentNotification]) -> Void)?
    /// 上层给出「现在谁在等你」，最近跑完的排最前
    var waitingProvider: (() -> [WaitingItem])?
    /// 跳过去之后把「刚跑完」的标记摘掉
    var onAcknowledge: ((String) -> Void)?

    struct WaitingItem: Equatable {
        let label: String
        let target: WindowTarget
    }

    enum FeedbackKind { case success, degraded, failure }

    init(ownBundleId: String) {
        self.ownBundleId = ownBundleId
        position = StateStore.load()
    }

    func perform(_ action: Action) {
        if navigationInFlight {
            switch action {
            case .hotkey, .doubleTapModifier, .holdKey, .keyDownOnly, .mouseClick:
                onFeedback?("正在切换会话，请稍候再输入。", .degraded)
                return
            case .scroll: return
            default: break
            }
        }
        switch action {
        case .hotkey(let hk):
            sendHotkey(hk)
        case .doubleTapModifier(let mod):
            sendDoubleTapModifier(mod)
        case .keyDownOnly(let hk):
            postKey(hk, down: true)          // 按住说话：按下去，保持
        case .keyUpOnly(let hk):
            postKey(hk, down: false)         // 松手：抬起来
        case .holdKey(let hk):
            sendHotkey(hk)                   // 兜底；正常由 Router 拆成上面两个
        case .activateWindow(let target):
            activate(target)
        case .cycleWindow(let dir):
            cycle(dir)
        case .backToPrevious:
            backToPrevious()
        case .gotoNotification:
            gotoNotification()
        case .moveMouse(let dx, let dy):
            moveMouse(dx: dx, dy: dy)
        case .mouseClick(let right):
            click(right: right)

        case .scroll(let dx, let dy):
            sendScroll(dx: dx, dy: dy)
        case .shell(let cmd):
            runShell(cmd)
        case .bindFrontWindow(let slot):
            bindFrontWindow(slot: slot)
        case .pushFrontWindow:
            pushFrontWindow()
        case .showPanel:
            onShowPanel?()
        case .showSessionPicker:
            onShowSessionPicker?()
        case .toggleHUD:
            onToggleHUD?()
        case .openRadial:
            break   // 由 Router 处理，不该走到这里
        }
    }

    // MARK: - 键盘

    /// 修饰键（含 Fn）本身的键码 → 对应的事件标志。
    /// 这类键必须以 flagsChanged 形式投递，用普通 keyDown 系统不认。
    private static func modifierMask(for keyCode: UInt16) -> CGEventFlags? {
        switch keyCode {
        case 0x3B, 0x3E: return .maskControl
        case 0x3A, 0x3D: return .maskAlternate
        case 0x38, 0x3C: return .maskShift
        case 0x37, 0x36: return .maskCommand
        case 0x3F:       return .maskSecondaryFn
        default:         return nil
        }
    }

    private func postKey(_ hotkey: Hotkey, down: Bool) {
        let source = CGEventSource(stateID: .combinedSessionState)
        guard let event = CGEvent(keyboardEventSource: source,
                                  virtualKey: hotkey.keyCode, keyDown: down) else { return }

        if let mask = Self.modifierMask(for: hotkey.keyCode) {
            // 绑的就是修饰键本身（例如「按住 Fn 说话」「双击 Control」）
            event.type = .flagsChanged
            event.flags = down ? mask : []
        } else {
            var flags: CGEventFlags = []
            if hotkey.modifiers.contains(.command)  { flags.insert(.maskCommand) }
            if hotkey.modifiers.contains(.shift)    { flags.insert(.maskShift) }
            if hotkey.modifiers.contains(.option)   { flags.insert(.maskAlternate) }
            if hotkey.modifiers.contains(.control)  { flags.insert(.maskControl) }
            if hotkey.modifiers.contains(.function) { flags.insert(.maskSecondaryFn) }
            event.flags = flags
        }
        event.post(tap: .cghidEventTap)
    }

    private func sendHotkey(_ hotkey: Hotkey) {
        postKey(hotkey, down: true)
        postKey(hotkey, down: false)
    }

    /// 双击手势（macOS 系统听写默认就是双击 Control 这类）
    private func sendDoubleTapModifier(_ modifier: Modifier) {
        let hotkey = Hotkey(keyCode: modifier.keyCode, modifiers: [], source: modifier.name)
        sendHotkey(hotkey)
        // 两次之间要有间隔，系统才认得出是「双击」而不是一次长按
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            self?.sendHotkey(hotkey)
        }
    }

    // MARK: - 鼠标

    /// 平方曲线做加速：轻推可精细微调，推到底才快。
    /// 位移按【真实时间差】算而不是按帧数，这样定时器抖动不会让手感忽快忽慢。
    private func moveMouse(dx: Double, dy: Double) {
        let now = Date()
        let dt = min(now.timeIntervalSince(lastMouseMove), 0.05)   // 卡顿时别一下子窜出去
        lastMouseMove = now

        // pow(|v|, curve) 保号：curve 越大，轻推越精细
        let curve = input.mouseCurve
        let stepX = copysign(pow(abs(dx), curve), dx) * input.mouseSpeed * dt
        let stepY = copysign(pow(abs(dy), curve), dy) * input.mouseSpeed * dt
        guard abs(stepX) > 0.01 || abs(stepY) > 0.01 else { return }

        let current = CGEvent(source: nil)?.location ?? .zero
        var point = CGPoint(x: current.x + stepX,
                            y: current.y - stepY)   // 摇杆向上为正，屏幕 y 向下增长

        // 夹在所有屏幕的并集里，别把光标推到不存在的地方
        let bounds = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        if !bounds.isNull {
            let maxY = bounds.height - 1
            point.x = min(max(point.x, bounds.minX), bounds.maxX - 1)
            point.y = min(max(point.y, 0), maxY)
        }

        let source = CGEventSource(stateID: .combinedSessionState)
        CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    private func click(right: Bool) {
        let source = CGEventSource(stateID: .combinedSessionState)
        let point = CGEvent(source: nil)?.location ?? .zero
        let down: CGEventType = right ? .rightMouseDown : .leftMouseDown
        let up: CGEventType = right ? .rightMouseUp : .leftMouseUp
        let button: CGMouseButton = right ? .right : .left
        CGEvent(mouseEventSource: source, mouseType: down,
                mouseCursorPosition: point, mouseButton: button)?.post(tap: .cghidEventTap)
        CGEvent(mouseEventSource: source, mouseType: up,
                mouseCursorPosition: point, mouseButton: button)?.post(tap: .cghidEventTap)
    }

    private func sendScroll(dx: Double, dy: Double) {
        let source = CGEventSource(stateID: .combinedSessionState)
        // 120Hz 轮询，每次给小步长，累积起来才顺滑
        let stepY = Int32(dy * abs(dy) * input.scrollSpeed)
        let stepX = Int32(-dx * abs(dx) * input.scrollSpeed)
        guard stepY != 0 || stepX != 0 else { return }
        guard let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel,
                                  wheelCount: 2, wheel1: stepY, wheel2: stepX, wheel3: 0)
        else { return }
        event.post(tap: .cghidEventTap)
    }

    // MARK: - 窗口

    private func activate(_ target: WindowTarget, launchIfNeeded: Bool = true,
                          completion: ((Bool) -> Void)? = nil) {
        queuedNavigation?.completion?(false)
        navigationCursorLabel = target.label
        queuedNavigation = Navigation(target: target, launchIfNeeded: launchIfNeeded, completion: completion)
        drainNavigation()
    }

    private func drainNavigation() {
        guard !navigationInFlight, let request = queuedNavigation else { return }
        queuedNavigation = nil
        navigationInFlight = true
        guard let orca = request.target.orca else {
            finishNavigation(request, success: activateNative(request.target, launchIfNeeded: request.launchIfNeeded))
            return
        }
        onFeedback?("正在切换到 \(request.target.label)…", .degraded)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var inventory: OrcaSessionInventory?
            let result: Swift.Result<Void, Error>
            do {
                let current = try OrcaCLI.inventory()
                inventory = current
                let terminal = try current.resolve(orca)
                try OrcaCLI.switchTo(terminal)
                result = .success(())
            } catch { result = .failure(error) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.orcaInventory = inventory
                let connectionError: String?
                if case .failure(let error) = result, inventory == nil { connectionError = error.localizedDescription }
                else { connectionError = nil }
                self.onOrcaInventoryChanged?(inventory, connectionError)
                switch result {
                case .success:
                    self.revealOrca(request)
                case .failure(let error):
                    self.onFeedback?(error.localizedDescription, .failure)
                    self.finishNavigation(request, success: false)
                }
            }
        }
    }

    private func revealOrca(_ request: Navigation) {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: OrcaSessionTarget.bundleId)
        guard apps.count == 1, let app = apps.first else {
            onFeedback?("未能确认 Orca 窗口，请打开 Orca 后重试。", .failure)
            finishNavigation(request, success: false)
            return
        }
        // CLI 切换内部会话后，还需要把 Orca 带到前台才能接收手柄输入。
        _ = app.activate(options: [.activateAllWindows])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            let active = app.isActive
            Log.write("Orca 前台确认=\(active) target=\(request.target.label)")
            if active {
                if let target = request.target.orca { self.onSessionVisited?(target) }
                self.recordPosition(request.target)
                self.onFeedback?("已切换到 \(request.target.label)", .success)
            } else {
                self.onFeedback?("Orca 尚未出现在前台，请重试。", .failure)
            }
            self.finishNavigation(request, success: active)
        }
    }

    private func finishNavigation(_ request: Navigation, success: Bool) {
        navigationInFlight = false
        request.completion?(success)
        drainNavigation()
    }

    private func activateNative(_ target: WindowTarget, launchIfNeeded: Bool) -> Bool {
        switch windows.activate(target, launchIfNeeded: launchIfNeeded) {
        case .exactWindow, .exactTab:
            recordPosition(target)
            onFeedback?(target.label, .success)
            return true
        case .appOnly(let label):
            guard target.titlePattern == nil, target.tabPattern == nil else {
                onFeedback?("\(label)：没有切到指定窗口，请重新选择", .failure)
                return false
            }
            recordPosition(target)
            onFeedback?(label, .success)
            return true
        case .launching(let label), .reopened(let label):
            onFeedback?("正在打开 \(label)…", .degraded)
            return false
        case .staleTab(let label):
            onFeedback?("\(label)：窗口已关闭或改名，请在窗口列表中重新选择", .failure)
            return false
        case .failed(let message):
            onFeedback?(message, .failure)
            return false
        }
    }

    /// 任何方式切过去都要更新位置：雷达菜单、巡逻、绑定跳转一视同仁。
    /// 这是雷达菜单和巡逻保持同步的关键。
    private func recordPosition(_ target: WindowTarget) {
        position.record(target)
        StateStore.save(position)
        onPositionChanged?(currentLabel)
    }

    /// 跳到「跑完了在等你」的那个会话。
    ///
    /// 两个来源，HUD 优先：
    ///   ① HUD 从终端标题看出来的 —— 目标就是你自己配的队列项，寻址一定成立
    ///   ② hook 收件箱 —— 精确，但它带的 tab 名是**目录名**，
    ///      而 Claude Code 会不停把终端标题改回自己的，所以经常匹配不上
    /// 所以能用 ① 就绝不用 ②。
    private func gotoNotification() {
        if let waiting = waitingProvider?().first {
            activate(waiting.target) { [weak self] success in
                if success { self?.onAcknowledge?(waiting.label) }
            }
            return
        }
        guard let latest = pendingNotifications.last else {
            onFeedback?("现在没有会话在等你", .failure)
            return
        }
        activate(latest.target) { [weak self] success in
            guard success, let self else { return }
            self.pendingNotifications.removeAll { $0.id == latest.id }
            self.onPendingChanged?(self.pendingNotifications)
        }
    }

    private func backToPrevious() {
        if let target = position.previousTarget { activate(target); return }
        guard let previous = previousLabel else {
            onFeedback?("还没有上一个位置", .failure)
            return
        }
        guard let target = cycleTargets.first(where: { $0.label == previous }) else {
            onFeedback?("上一个位置「\(previous)」已不在列表里", .failure)
            return
        }
        activate(target)
    }

    /// 巡逻：只在【已经开着】的目标之间翻。
    /// 翻到没开的 app 就把它启动起来，那是乱开软件，不是巡逻。
    /// 要拉起某个没开的 app，用雷达菜单主动选。
    private func cycle(_ dir: CycleDirection) {
        guard !cycleTargets.isEmpty else {
            onFeedback?("没有配置可巡逻的窗口", .failure)
            return
        }
        let orcaRunning = NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == OrcaSessionTarget.bundleId }
        let live = cycleTargets.enumerated().filter {
            guard let identity = $0.element.orca else { return windows.isPatrolable($0.element) }
            return orcaRunning && (orcaInventory == nil || (try? orcaInventory?.resolve(identity)) != nil)
        }
        guard !live.isEmpty else {
            onFeedback?("巡逻列表里没有可达的目标", .failure)
            return
        }
        // 连按从最新意图继续，避免异步切换期间一直选中同一项。
        let currentIndex = cycleTargets.firstIndex { $0.label == (navigationCursorLabel ?? currentLabel) } ?? -1
        let order = dir == .next ? live : live.reversed()
        let next = (dir == .next
                    ? order.first { $0.offset > currentIndex }
                    : order.first { $0.offset < currentIndex })
            ?? order.first { $0.offset != currentIndex }
            ?? order.first!
        Log.write("巡逻[\(dir.rawValue)] 从 #\(currentIndex)「\(currentLabel ?? "-")」→ #\(next.offset)「\(next.element.label)」"
                  + "  在跑的: \(live.map { "#\($0.offset)\($0.element.label)" }.joined(separator: " "))")
        activate(next.element, launchIfNeeded: false)
    }

    private func pushFrontWindow() {
        guard let target = windows.frontmostWindowTarget(excluding: ownBundleId) else {
            onFeedback?("拿不到当前最前窗口", .failure)
            return
        }
        guard let handler = onPushWindow else { return }
        let (message, kind) = handler(target)
        onFeedback?(message, kind)
    }

    private func bindFrontWindow(slot: Int) {
        guard let target = windows.frontmostWindowTarget(excluding: ownBundleId) else {
            onFeedback?("拿不到当前最前窗口", .failure)
            return
        }
        onBindWindow?(slot, target)
        onFeedback?("已绑定 \(target.label) → 槽位 \(slot)", .success)
    }

    // MARK: - shell

    private func runShell(_ command: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        do {
            try process.run()
        } catch {
            onFeedback?("命令执行失败: \(error.localizedDescription)", .failure)
        }
    }

    func invalidateWindowCache() { windows.invalidateCache() }

    func rememberDiscovered(_ item: DiscoveredTarget) { windows.remember(item) }

    /// 目标当前的忙闲，供 HUD 用
    func activity(of target: WindowTarget) -> SessionActivity {
        target.orca == nil ? windows.activity(of: target) : .plain
    }

    /// 每个目标当前的可达性，供雷达菜单和面板标注失效项
    func availabilities(of targets: [WindowTarget]) -> [WindowResolver.Availability] {
        targets.map { target in
            guard let orca = target.orca else { return windows.availability(of: target) }
            guard NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == OrcaSessionTarget.bundleId }) else { return .missing }
            return (try? orcaInventory?.resolve(orca)) != nil ? .ready : .appOnly
        }
    }

    /// 菜单项里失效的那些下标
    func staleIndices(in items: [MenuItem]) -> Set<Int> {
        var stale = Set<Int>()
        for (i, item) in items.enumerated() {
            guard case .activateWindow(let t) = item.action else { continue }
            if availabilities(of: [t]).first?.isStale == true { stale.insert(i) }
        }
        return stale
    }
}
