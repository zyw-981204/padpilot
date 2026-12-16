import AppKit
import ApplicationServices
import GameController
import PadPilotCore

final class AppDelegate: NSObject, NSApplicationDelegate {

    static let bundleId = "dev.evan.padpilot"

    private let store = ConfigStore()
    private let input = InputSource()
    private let overlay = OverlayController()
    private let hud = SessionHUDController()
    private let sessions = SessionTracker()
    private var hudPollTimer: Timer?
    private var hudTickTimer: Timer?
    private let haptics = Haptics()
    private lazy var actuator = Actuator(ownBundleId: Self.bundleId)
    private lazy var router = Router(config: store.config)
    private var menuBar: MenuBarController?
    private let state = AppState()
    private var panel: ControlPanelController?
    private let keyCapture = KeyCapture()
    private var tuneWork: DispatchWorkItem?
    private let inbox = NotificationInbox()
    private let quickPicker = QuickSessionController()
    private var sessionMetadata: [SessionMetadata] = []
    private var sessionHistory = StateStore.loadHistory()
    private var sessionPollTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.startSession()
        guard SingleInstance.acquire(bundleId: Self.bundleId) else {
            NSApp.terminate(nil)
            return
        }
        guard ensureAccessibilityPermission() else {
            Log.write("辅助功能权限缺失，退出")
            return
        }
        Log.write("辅助功能权限 OK；配置文件 \(ConfigStore.file.path)")

        setupPanel()
        menuBar = MenuBarController()
        wireMenuBar()
        wireActuator()
        wireConfig()
        wireInput()

        applyConfig(store.config)
        // ConfigStore 在启动横幅打出【之前】就构造好了，所以解析结果由这里记 ——
        // 记在横幅之前的话，任何「看最后一次启动之后的日志」的检查都会漏掉它。
        if let error = store.startupError {
            Log.write("⚠️ 配置解析失败，本次运行退回【内置默认配置】：\(error)")
        } else {
            Log.write("配置解析成功（启动）")
        }
        // 立刻让用户看见 —— 否则他只会发现「我配的目标都没了」
        if let error = store.startupError {
            state.configError = error
            overlay.showToast("配置解析失败，本次用的是内置默认配置：\(error)",
                              kind: .failure, duration: 6)
        }
        state.config = store.config
        state.windowsHealth = actuator.availabilities(of: windowTargets())
        // 恢复上次的位置记忆
        router.currentTargetLabel = actuator.currentLabel
        state.currentPosition = actuator.currentLabel
        store.startWatching()
        input.start()
        refreshOrcaSessions()
        let sessionTimer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            guard let self, self.quickPicker.isOpen || self.state.isBrowsingSessions else { return }
            self.refreshOrcaSessions()
            if self.quickPicker.isOpen { self.refreshQuickApplications() }
        }
        RunLoop.main.add(sessionTimer, forMode: .common)
        sessionPollTimer = sessionTimer
        wireInbox()
        inbox.start()

        overlay.showToast("PadPilot 已启动", kind: .success, duration: 1.4)

        // 自检入口：PADPILOT_TEST_TARGET="标签" 启动即尝试切到该目标并记日志。
        // 用来在没有手柄的情况下验证窗口/tab 寻址链路。
        if let label = ProcessInfo.processInfo.environment["PADPILOT_TEST_TARGET"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self else { return }
                let targets = (self.store.config.menus["windows"] ?? []).compactMap { item -> WindowTarget? in
                    if case .activateWindow(let t) = item.action { return t }
                    return nil
                }
                guard let target = targets.first(where: { $0.label.contains(label) }) else {
                    Log.write("自检：找不到标签含「\(label)」的目标。可用：\(targets.map(\.label))")
                    return
                }
                Log.write("自检：尝试切到「\(target.label)」 app=\(target.app) title=\(target.titlePattern ?? "-") tab=\(target.tabPattern ?? "-")")
                self.actuator.perform(.activateWindow(target))
            }
        }

        // 自检：PADPILOT_TEST_CYCLE="prev:5" 模拟连按 N 次巡逻键，每步都记日志
        if let spec = ProcessInfo.processInfo.environment["PADPILOT_TEST_CYCLE"] {
            let parts = spec.split(separator: ":")
            let dir: CycleDirection = parts.first == "next" ? .next : .prev
            let count = Int(parts.count > 1 ? parts[1] : "3") ?? 3
            for i in 0..<count {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 + Double(i) * 1.2) { [weak self] in
                    self?.actuator.perform(.cycleWindow(dir))
                }
            }
        }

        if ProcessInfo.processInfo.environment["PADPILOT_PREVIEW"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.previewRadial(duration: 6)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        haptics.detach()
    }

    /// 双击 ~/Applications/PadPilot.app（app 已在运行）会走到这里 ——
    /// 这是不依赖菜单栏的可靠入口。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if quickPicker.isOpen { quickPicker.focus() }
        else { panel?.show() }
        return true
    }

    private func setupPanel() {
        panel = ControlPanelController(state: state) { [weak self] in
            ControlPanelView(
                state: self?.state ?? AppState(),
                onReloadConfig: { self?.store.reloadNow() },
                onOpenConfig: { NSWorkspace.shared.open(ConfigStore.file) },
                onPreviewRadial: { self?.previewRadial(duration: 4) },
                onOpenLog: {
                    NSWorkspace.shared.open(URL(fileURLWithPath: Log.path))
                },
                onStartRecording: { self?.startRecording() },
                onCancelRecording: { self?.cancelRecording() },
                onSaveRecording: { self?.saveRecording() },
                onScan: { self?.scanWindows() },
                onQuickSelect: { self?.quickPicker.show() },
                onSaveTarget: { target, mode, name in self?.saveTarget(target, mode: mode, name: name) ?? false },
                onActivateTarget: { target in self?.actuator.perform(.activateWindow(target)) },
                onRemoveMenuItem: { slot in self?.removeMenuItem(slot: slot) },
                onRecorderKindChanged: { kind in self?.recorderKindChanged(kind) },
                onTuneInput: { key, value in self?.tuneInput(key, value) },
                onSetMouseStick: { stick in self?.setMouseStick(stick) },
                onRefreshHealth: { self?.refreshHealth(); self?.refreshOrcaSessions() },
                onToggleHUD: { self?.toggleHUD() })
        }
    }

    // MARK: - 权限

    /// 辅助功能是唯一必需的权限（AX 枚举窗口 + CGEvent 发按键）。
    /// 走 GameController 读手柄不需要「输入监控」。
    private func ensureAccessibilityPermission() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        if AXIsProcessTrustedWithOptions(options as CFDictionary) { return true }

        let alert = NSAlert()
        alert.messageText = "PadPilot 需要「辅助功能」权限"
        alert.informativeText = """
        用来切换窗口和发送键盘快捷键。

        请在刚打开的「隐私与安全性 → 辅助功能」里把 PadPilot 打开，然后重新启动本 app。
        """
        alert.alertStyle = .warning
        alert.addButton(withTitle: "去设置")
        alert.addButton(withTitle: "退出")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(URL(string:
                "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        }
        NSApp.terminate(nil)
        return false
    }

    // MARK: - 接线

    private func wireInput() {
        input.onEvent = { [weak self] event in
            guard let self else { return }
            // 面板上的实时按键指示：按哪个亮哪个，用来一眼确认手柄通不通
            switch event {
            case .tap(let b), .holdBegan(let b), .holdEnded(let b), .doubleTapDetected(let b):
                self.state.markPressed(b)
                if b == .a {
                    Log.write("A 键：\(event)，快速选择=\(self.quickPicker.isOpen)，主面板=\(self.panel?.isFocused == true)")
                }
            default: break
            }
            // 录制中：手柄按下的键就是要绑定的对象，不执行它原本的动作
            if case .waitingButton = self.state.recorder {
                // 快按（tap，松手时触发）和按住（holdBegan，250ms）都算数，
                // 谁先到用谁 —— 否则快按一下会没反应
                switch event {
                case .tap(let button), .holdBegan(let button):
                    self.captureButton(button)
                default:
                    break
                }
                return
            }
            // 面板聚焦时只指示、不执行 —— 否则一按键就把焦点切走，没法在面板里测手柄。
            // 面板开着但你切到别的 app 时，一切照常工作。
            if self.quickPicker.isOpen {
                if case .holdEnded = event {
                    for output in self.router.handle(event) {
                        if case .perform(.keyUpOnly) = output { self.execute(output) }
                    }
                }
                self.quickPicker.handle(event)
                return
            }
            if self.quickPicker.isCreating {
                // Do not let a lost-focus creation leak gamepad commands into the previous session.
                if case .holdEnded = event {
                    for output in self.router.handle(event) {
                        if case .perform(.keyUpOnly) = output { self.execute(output) }
                    }
                }
                return
            }
            if self.panel?.isFocused == true {
                // 首页允许打开快速选择；设置和收藏 sheet 继续保留配置时的输入隔离。
                if self.panel?.hasAttachedSheet == false {
                    let action: Action?
                    switch event {
                    case .tap(let button): action = self.store.config.bindings[button]?.tap
                    case .holdBegan(let button): action = self.store.config.bindings[button]?.hold
                    case .doubleTapDetected(let button): action = self.store.config.bindings[button]?.doubleTap
                    default: action = nil
                    }
                    if action == .showSessionPicker { self.quickPicker.show() }
                }
                return
            }
            let outputs = self.router.handle(event)
            // 摇杆 66Hz 会刷爆日志，只记非摇杆事件
            if case .stickMoved = event {} else if !outputs.isEmpty || !self.isNoise(event) {
                Log.write("事件 \(event) → \(outputs)")
            }
            for output in outputs { self.execute(output) }
        }
        input.onConnectionChange = { [weak self] connected, name in
            guard let self else { return }
            Log.write("手柄连接变化: connected=\(connected) name=\(name ?? "-")")
            if connected, let controller = GCController.controllers().first {
                self.haptics.attach(to: controller)
                self.overlay.showToast("手柄已连接", kind: .success)
            } else {
                self.haptics.detach()
                self.overlay.showToast("手柄已断开", kind: .degraded, duration: 1.6)
            }
            self.state.padConnected = connected
            self.state.padName = name
            self.state.hapticsAvailable = self.haptics.isAvailable
            self.menuBar?.update(connected: connected, name: name,
                                 haptics: self.haptics.isAvailable)
        }
    }

    private func wireActuator() {
        quickPicker.onRefresh = { [weak self] in
            self?.refreshQuickApplications()
            self?.refreshOrcaSessions()
        }
        quickPicker.onChoose = { [weak self] target in
            self?.actuator.perform(.activateWindow(target))
        }
        actuator.onShowSessionPicker = { [weak self] in self?.quickPicker.show() }
        actuator.onSessionVisited = { [weak self] target in
            guard let self else { return }
            self.sessionHistory.record(target, at: Date().timeIntervalSince1970)
            StateStore.saveHistory(self.sessionHistory)
            self.sessionMetadata.removeAll { $0.kind == "active" }
            self.sessionMetadata.append(SessionMetadata(kind: "active", workspace: target.worktreeId,
                                                        host: target.hostId, tab: target.tabId,
                                                        usedAt: Date().timeIntervalSince1970))
        }
        actuator.onOrcaInventoryChanged = { [weak self] inventory, error in
            self?.applyOrcaInventory(inventory, error: error)
        }
        actuator.onFeedback = { [weak self] message, kind in
            guard let self else { return }
            Log.write("反馈[\(kind)] \(message)")
            self.state.targetFeedback = message
            self.state.targetFeedbackFailed = kind == .failure
            if kind == .failure { self.refreshHealth() }
            switch kind {
            case .success:
                self.overlay.showToast(message, kind: .success)
                self.haptics.success()
            case .degraded:
                self.overlay.showToast(message, kind: .degraded,
                                       duration: self.overlay.defaultToastDuration * 1.3)
                self.haptics.degraded()
            case .failure:
                self.overlay.showToast(message, kind: .failure,
                                       duration: self.overlay.defaultToastDuration * 1.6)
                self.haptics.failure()
            }
        }
        actuator.onShowPanel = { [weak self] in self?.panel?.show() }
        actuator.onToggleHUD = { [weak self] in self?.toggleHUD() }
        actuator.waitingProvider = { [weak self] in self?.waitingItems() ?? [] }
        actuator.onAcknowledge = { [weak self] label in
            self?.sessions.acknowledge(label: label)
            self?.refreshHUD()
        }
        // 「谁在等你」的雷达菜单：内容运行时才知道，走 Router 的动态菜单口子
        router.dynamicMenu = { [weak self] name in
            guard name == "waiting", let self else { return nil }
            return self.waitingItems().map {
                MenuItem(label: $0.label, action: .activateWindow($0.target))
            }
        }
        // 位置变了要同步给 Router，雷达菜单才能标出「你现在在这」，
        // 巡逻也才能从真实位置继续
        actuator.onPositionChanged = { [weak self] label in
            self?.router.currentTargetLabel = label
            self?.state.currentPosition = label
            if let label { self?.sessions.acknowledge(label: label) }
            self?.refreshHUD()
        }
        // 统一走 MenuWriter —— 它是唯一会把 tab: 字段一起写出去的写入器。
        // 之前这里用的老写法只写 app/title，绑 Ghostty 的 tab 会丢寻址信息。
        actuator.onBindWindow = { [weak self] slot, target in
            self?.writeConfig {
                try MenuWriter.setItem(in: $0, menu: "windows", slot: slot, target: target)
            }
            Log.write("绑定 \(target.label) → 槽位 \(slot)")
        }
        actuator.onPushWindow = { [weak self] target in
            self?.pushWindow(target) ?? ("内部错误：AppDelegate 已释放", .failure)
        }
    }

    /// 一键入队：落在哪、要不要顶掉死项，全部交给 WindowQueue.plan 判断。
    private func pushWindow(_ target: WindowTarget) -> (String, Actuator.FeedbackKind) {
        let existing = windowTargets()
        let staleSlots = Set(actuator.availabilities(of: existing).enumerated()
            .compactMap { $0.element.isStale ? $0.offset + 1 : nil })
        let plan = WindowQueue.plan(existing: existing, staleSlots: staleSlots,
                                    incoming: target, capacity: Config.maxMenuItems)
        Log.write("入队计划 \(target.label) → \(plan)（现有 \(existing.count) 项，失效 \(staleSlots.sorted())）")
        switch plan {
        case .append(let slot):
            writeConfig { try MenuWriter.appendItem(in: $0, menu: "windows", target: target) }
            return ("已入队 \(target.label) · 第 \(slot) 项", .success)
        case .duplicate(let slot):
            return ("已经在第 \(slot) 项了", .degraded)
        case .replaceStale(let slot, let oldLabel):
            writeConfig { try MenuWriter.setItem(in: $0, menu: "windows", slot: slot, target: target) }
            return ("队列已满，顶掉失效的「\(oldLabel)」→ 第 \(slot) 项", .degraded)
        case .full:
            return ("队列已满（\(Config.maxMenuItems) 项）且都还有效，先去面板清一个", .failure)
        }
    }

    private func wireConfig() {
        store.onChange = { [weak self] newConfig, errorMessage in
            guard let self else { return }
            self.state.configError = errorMessage
            if let message = errorMessage {
                // 配置有错时保留旧配置继续跑，只报错，不让 app 变砖
                self.overlay.showToast("配置有误，仍用旧配置：\(message)", kind: .failure, duration: 3.5)
                return
            }
            guard let newConfig else { return }
            Log.write("配置已重载：\(newConfig.bindings.count) 个按键绑定，\(newConfig.menus.count) 个菜单，toastMs=\(newConfig.osd.toastMs)，windows \(newConfig.menus["windows"]?.count ?? 0)/\(Config.maxMenuItems) 项")
            for output in self.router.reload(newConfig) { self.execute(output) }
            self.applyConfig(newConfig)
            self.state.config = newConfig
            self.state.windowsHealth = self.actuator.availabilities(of: self.windowTargets())
        }
    }

    private func wireMenuBar() {
        menuBar?.onReload = { [weak self] in self?.store.reloadNow() }
        menuBar?.onOpenConfig = { NSWorkspace.shared.open(ConfigStore.file) }
        menuBar?.onQuit = { NSApp.terminate(nil) }
        menuBar?.onBindSlot = { [weak self] slot in
            self?.actuator.perform(.bindFrontWindow(slot: slot))
        }
        menuBar?.onPreview = { [weak self] in self?.previewRadial(duration: 4) }
        menuBar?.onShowPanel = { [weak self] in self?.panel?.show() }
        menuBar?.onQuickSelect = { [weak self] in self?.quickPicker.show() }
        menuBar?.onToggleHUD = { [weak self] in self?.toggleHUD() }
        menuBar?.isHUDVisible = { [weak self] in self?.hud.isVisible ?? false }
    }

    // MARK: - 配置生效

    private func applyConfig(_ config: Config) {
        input.config = config.input
        actuator.input = config.input
        router.config.input = config.input
        state.liveInput = config.input
        state.liveOSD = config.osd
        overlay.defaultToastDuration = Double(config.osd.toastMs) / 1000.0
        applyHUD(config)
        // 只有真绑了 doubleTap 的键才做双击判定，其余键单击零延迟
        input.doubleTapButtons = Set(
            config.bindings.compactMap { $0.value.needsDoubleTapWindow ? $0.key : nil })
        // 「窗口巡逻」的列表就是 windows 菜单里那些切窗口的项
        actuator.cycleTargets = (config.menus["windows"] ?? []).compactMap {
            if case .activateWindow(let target) = $0.action { return target }
            return nil
        }
    }

    private func isNoise(_ event: PadEvent) -> Bool {
        if case .stickCentered = event { return true }
        return false
    }

    /// 不用手柄也能看一眼雷达菜单长什么样 —— 用来校准字号和对比度
    private func previewRadial(duration: TimeInterval) {
        let items = store.config.menus["windows"] ?? [
            MenuItem(label: "示例 1", action: .shell("true")),
            MenuItem(label: "示例 2", action: .shell("true")),
        ]
        overlay.showRadial(items: items)
        Log.write("预览雷达菜单：\(items.count) 项")
        // 演示一下选中态，好判断高亮够不够显眼
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.overlay.updateRadialSelection(0)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { [weak self] in
            self?.overlay.updateRadialSelection(2)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            self?.overlay.hideRadial()
        }
    }

    // MARK: - agent 通知

    private func wireInbox() {
        inbox.onReceived = { [weak self] notification in
            guard let self else { return }
            self.actuator.pendingNotifications.append(notification)
            self.state.pending = self.actuator.pendingNotifications
            self.haptics.notify()
            let count = self.actuator.pendingNotifications.count
            self.overlay.showToast(
                count > 1 ? "✅ \(notification.message)（待处理 \(count)）" : "✅ \(notification.message)",
                kind: .success, duration: 2.4)
        }
        actuator.onPendingChanged = { [weak self] list in self?.state.pending = list }
    }

    // MARK: - 手感参数

    /// 配置里是整数的那些键，滑块拖出来的小数必须先取整
    private static let integerTunables: Set<String> = ["toastMs", "holdMs", "doubleTapMs", "selectDwellMs"]

    /// 滑块拖动：立刻生效（不然一边推摇杆一边调根本感觉不出来），写盘防抖 400ms。
    /// 摇杆分工是个枚举，不是滑块，单独一条写入路径
    private func setMouseStick(_ stick: Stick) {
        state.liveInput.mouseStick = stick
        router.config.input.mouseStick = stick
        writeConfig { try InputWriter.setString(in: $0, key: "mouseStick", value: stick.rawValue) }
        overlay.showToast(stick == .left ? "左摇杆管鼠标，右摇杆管滚动"
                                         : "右摇杆管鼠标，左摇杆管滚动", kind: .success)
    }

    private func tuneInput(_ key: String, _ rawValue: Double) {
        // 整数型设置要先取整再往下走：内存取整、文件却写 2508.06 的话，
        // 热重载读回来会跟内存对不上（历史上这里就是「一调就被还原」的来源）。
        let value = Self.integerTunables.contains(key) ? rawValue.rounded() : rawValue
        switch key {
        case "mouseSpeed": state.liveInput.mouseSpeed = value
        case "mouseCurve": state.liveInput.mouseCurve = value
        case "scrollSpeed": state.liveInput.scrollSpeed = value
        case "selectDwellMs": state.liveInput.selectDwellMs = Int(value)
        case "toastMs":
            state.liveOSD.toastMs = Int(value)
            overlay.defaultToastDuration = value / 1000.0
            // 拖动时立刻演示一下，不然看不出改了多久
            overlay.showToast("提示停留 \(Int(value)) 毫秒 —— 这样够看清吗？", kind: .success)
        default: return
        }
        actuator.input = state.liveInput

        let section = key == "toastMs" ? "osd" : "input"
        tuneWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.writeConfig {
                try InputWriter.setValue(in: $0, section: section, key: key, value: value)
            }
        }
        tuneWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    // MARK: - 谁在等你

    /// 跑完了还没去看的会话，最近跑完的排最前。
    /// 目标直接取自队列配置 —— 它们是你自己配的，寻址一定成立，
    /// 不像 hook 通知那样可能带一个匹配不上的 tab 名。
    private func waitingItems() -> [Actuator.WaitingItem] {
        let targets = windowTargets()
        let byLabel = Dictionary(targets.map { ($0.label, $0) }, uniquingKeysWith: { a, _ in a })
        return sessions.finishedLabelsNewestFirst().compactMap { label in
            byLabel[label].map { Actuator.WaitingItem(label: label, target: $0) }
        }
    }

    // MARK: - 会话状态 HUD

    private func toggleHUD() {
        let on = hud.toggle(corner: store.config.hud.corner)
        state.hudEnabled = on
        on ? startHUDTimers() : stopHUDTimers()
        if on { refreshHUD() }
        writeConfig { try HUDWriter.setEnabled(in: $0, enabled: on) }
        overlay.showToast(on ? "会话状态 HUD 已开" : "会话状态 HUD 已关", kind: .success)
    }

    private func applyHUD(_ config: Config) {
        state.hudEnabled = config.hud.enabled
        if config.hud.enabled {
            hud.show(corner: config.hud.corner)
            startHUDTimers()
            refreshHUD()
        } else {
            hud.hide()
            stopHUDTimers()
        }
    }

    private func startHUDTimers() {
        stopHUDTimers()
        let interval = Double(store.config.hud.refreshMs) / 1000.0
        let poll = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.refreshHUD()
        }
        RunLoop.main.add(poll, forMode: .common)
        hudPollTimer = poll
        // 时长文字每秒走一格，不用为此再查一遍 AX
        let tick = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.hud.tick() }
        RunLoop.main.add(tick, forMode: .common)
        hudTickTimer = tick
    }

    private func stopHUDTimers() {
        hudPollTimer?.invalidate(); hudPollTimer = nil
        hudTickTimer?.invalidate(); hudTickTimer = nil
    }

    /// 查一轮所有目标的忙闲。每次都要走 AX，所以顺带把耗时记下来 ——
    /// 目标多了如果开始卡，日志里能直接看出来是不是这儿的锅。
    private func refreshHUD() {
        guard hud.isVisible else { return }
        let started = ProcessInfo.processInfo.systemUptime
        let targets = windowTargets()
        let observations = targets.map {
            (label: $0.label, activity: actuator.activity(of: $0))
        }
        let snapshots = sessions.update(observations, now: ProcessInfo.processInfo.systemUptime)
        hud.update(snapshots: snapshots, current: state.currentPosition,
                   corner: store.config.hud.corner)
        state.unattendedCount = sessions.unattendedCount()

        let cost = (ProcessInfo.processInfo.systemUptime - started) * 1000
        if cost > 250 {
            Log.write(String(format: "HUD 刷新耗时 %.0fms（%d 个目标）—— 偏慢", cost, targets.count))
        }
    }

    // MARK: - 失效检测与清理

    private func windowTargets() -> [WindowTarget] {
        (store.config.menus["windows"] ?? []).compactMap {
            if case .activateWindow(let t) = $0.action { return t }
            return nil
        }
    }

    private func refreshHealth() {
        state.windowsHealth = actuator.availabilities(of: windowTargets())
    }

    // MARK: - 手动扫描目标

    private func scanWindows() {
        refreshOrcaSessions()
        guard !state.isScanning else { return }
        state.isScanning = true
        state.scanMessage = nil
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let found = WindowScanner.scan(excluding: Self.bundleId)
            DispatchQueue.main.async {
                guard let self else { return }
                self.state.discovered = found + self.state.discovered.filter { $0.orcaSession != nil }
                self.state.hasScanned = true
                self.state.isScanning = false
                Log.write("扫描到 \(found.count) 个应用/窗口/标签页")
            }
        }
    }

    private func refreshQuickApplications() {
        let favorites = windowTargets().filter { $0.orca == nil && $0.app != Self.bundleId }
        let health = actuator.availabilities(of: favorites)
        var seen = Set<WindowTargetIdentity>()
        var entries: [QuickApplicationEntry] = []
        func entry(_ target: WindowTarget, name: String, detail: String, available: Bool) -> QuickApplicationEntry {
            let parts = [target.app, target.titlePattern.map { "title:" + $0 } ?? "app", target.tabPattern.map { "tab:" + $0 } ?? "window"]
            let id = parts.map { "\($0.utf8.count):\($0)" }.joined()
            return QuickApplicationEntry(id: id, name: name, detail: detail, target: target, isAvailable: available)
        }
        for (index, target) in favorites.enumerated() where seen.insert(WindowTargetIdentity(target)).inserted {
            let available = health[index] == .ready
            let detail = available ? (target.titlePattern == nil && target.tabPattern == nil ? "常用应用" : "常用窗口 / 标签页") : "常用目标 · 暂不可用"
            entries.append(entry(target, name: target.label, detail: detail, available: available))
        }
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.bundleIdentifier != nil && $0.bundleIdentifier != Self.bundleId
        }.sorted { ($0.localizedName ?? "").localizedStandardCompare($1.localizedName ?? "") == .orderedAscending }
        for app in apps {
            guard let bundle = app.bundleIdentifier else { continue }
            let name = app.localizedName ?? bundle
            let target = WindowTarget(label: name, app: bundle, titlePattern: nil)
            if seen.insert(WindowTargetIdentity(target)).inserted {
                entries.append(entry(target, name: name, detail: "已打开的应用", available: true))
            }
        }
        quickPicker.switcher.applications.refresh(entries)
    }

    private func refreshOrcaSessions() {
        guard !state.isLoadingOrca else { return }
        state.isLoadingOrca = true
        state.orcaError = nil
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Swift.Result { try OrcaCLI.inventory() }
            let metadata = OrcaDesktopMetadata.read()
            let shortcuts = OrcaDesktopMetadata.readQuickCommands()
            DispatchQueue.main.async {
                guard let self else { return }
                self.sessionMetadata = metadata ?? []
                self.quickPicker.switcher.shortcuts = shortcuts
                self.state.sessionCatalogNotice = metadata == nil
                    ? "部分分组信息暂不可用，按工作区显示；最近记录来自 PadPilot。" : nil
                self.state.isLoadingOrca = false
                switch result {
                case .success(let inventory): self.applyOrcaInventory(inventory, error: nil)
                case .failure(let error): self.applyOrcaInventory(nil, error: error.localizedDescription)
                }
            }
        }
    }

    private func applyOrcaInventory(_ inventory: OrcaSessionInventory?, error: String?) {
        actuator.orcaInventory = inventory
        state.orcaError = error
        state.discovered = state.discovered.filter { $0.orcaSession == nil }
            + (inventory?.selectable.compactMap(DiscoveredTarget.orca) ?? [])
        state.sessionGroups = inventory.map {
            SessionCatalog.groups(in: $0, metadata: sessionMetadata, history: sessionHistory, favorites: windowTargets())
        } ?? []
        quickPicker.model.receive(state.sessionGroups, error: error, notice: state.sessionCatalogNotice)
        Log.write("Orca 会话目录：\(inventory?.selectable.count ?? 0) 个会话，\(max(0, state.sessionGroups.count - 1)) 个分组")
        refreshHealth()
    }

    private func saveTarget(_ item: DiscoveredTarget, mode: TargetPickerMode, name: String) -> Bool {
        let selected = item.windowTarget
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { state.scanMessage = "给会话起个名字后再保存。"; return false }
        let target = WindowTarget(label: label, app: selected.app,
                                  titlePattern: selected.titlePattern, tabPattern: selected.tabPattern, orca: selected.orca)
        let saved = writeConfig { text in
            let config = try ConfigLoader.load(yaml: text)
            let entries = config.menus["windows"] ?? []
            let replacedSlot: Int?
            if case .replace(let slot, _) = mode { replacedSlot = slot } else { replacedSlot = nil }
            guard !entries.enumerated().contains(where: { index, entry in
                index + 1 != replacedSlot && entry.label == label
            }) else { throw ConfigError("已存在同名会话，请换一个容易区分的名字。") }
            switch mode {
            case .add:
                guard entries.count < Config.maxMenuItems else {
                    throw ConfigError("最多保存 \(Config.maxMenuItems) 个目标，请先移除一个。")
                }
                guard !entries.contains(where: {
                    guard case .activateWindow(let existing) = $0.action else { return false }
                    return WindowTargetIdentity(existing) == WindowTargetIdentity(target)
                }) else {
                    throw ConfigError("这个目标已经在列表里了。")
                }
                return try MenuWriter.appendItem(in: text, menu: "windows", target: target)
            case .replace(let slot, let expected):
                guard entries.indices.contains(slot - 1),
                      entries[slot - 1].action == .activateWindow(expected) else {
                    throw ConfigError("列表已发生变化，请关闭选择窗口后重试。")
                }
                return try MenuWriter.setItem(in: text, menu: "windows", slot: slot, target: target)
            }
        }
        guard saved else { return false }
        store.reloadNow()
        actuator.rememberDiscovered(item)
        refreshHealth()
        state.targetFeedback = "已保存 \(target.label)，可以切换试试。"
        state.targetFeedbackFailed = false
        return true
    }

    private func removeMenuItem(slot: Int) {
        writeConfig { text in
            try MenuWriter.removeItem(in: text, menu: "windows", slot: slot)
        }
    }

    /// 统一的配置写入：改完先自己解析一遍确认合法，再落盘（落盘会触发热重载）
    @discardableResult
    private func writeConfig(_ transform: (String) throws -> String) -> Bool {
        do {
            let text = try String(contentsOf: ConfigStore.file, encoding: .utf8)
            let updated = try transform(text)
            _ = try ConfigLoader.load(yaml: updated)
            if updated != text {
                let backup = ConfigStore.file.deletingLastPathComponent()
                    .appendingPathComponent("config.before-last-edit.yaml")
                try text.write(to: backup, atomically: true, encoding: .utf8)
                try updated.write(to: ConfigStore.file, atomically: true, encoding: .utf8)
            }
            state.scanMessage = nil
            return true
        } catch {
            state.scanMessage = "写入配置失败：\(error)"
            Log.write("配置写入失败: \(error)")
            return false
        }
    }

    // MARK: - 录制绑定

    private func startRecording() {
        keyCapture.stop()
        state.recorder = .waitingButton
        state.recorderMessage = nil
        panel?.show()
        Log.write("开始录制绑定")
    }

    private func cancelRecording() {
        keyCapture.stop()
        state.recorder = .idle
        state.recorderMessage = nil
    }

    /// 手柄键录到了。
    private func captureButton(_ button: PadButton) {
        state.recorder = .configuring(button)
        state.recorderMessage = nil
        Log.write("录制：手柄键 = \(button.rawValue)")
        if state.recorderActionKind.needsKeyCapture { armKeyCapture() }
    }

    /// 动作类型换了：键盘按键要开捕获，其它类型不需要
    private func recorderKindChanged(_ kind: AppState.ActionKind) {
        guard case .configuring = state.recorder else { return }
        state.recorderMessage = nil
        if kind.needsKeyCapture { armKeyCapture() } else { keyCapture.stop() }
    }

    private func armKeyCapture() {
        keyCapture.onCaptured = { [weak self] hotkey in
            guard let self, let button = self.state.recorderButton else { return }
            self.keyCapture.stop()
            self.state.recorder = .captured(button, hotkey)
            self.state.recorderMessage = nil
            Log.write("录制：快捷键 = \(hotkey.source)")
        }
        keyCapture.onFailed = { [weak self] message in
            self?.state.recorderMessage = message
        }
        keyCapture.start()
    }

    private func saveRecording() {
        guard let button = state.recorderButton else { return }

        // 非键盘类动作：直接按类型构造，不需要录键
        if state.recorderActionKind != .key {
            let action: Action
            switch state.recorderActionKind {
            case .radial:
                guard store.config.menus[state.recorderMenu] != nil else {
                    state.recorderMessage = "菜单「\(state.recorderMenu)」不存在"
                    return
                }
                action = .openRadial(menu: state.recorderMenu)
            case .cycle:
                action = .cycleWindow(state.recorderCycleNext ? .next : .prev)
            case .back:
                action = .backToPrevious
            case .panel:
                action = .showPanel
            case .quickSelect:
                action = .showSessionPicker
            case .click:
                action = .mouseClick(right: state.recorderClickRight)
            case .key:
                return
            }
            commitBinding(button: button, action: action)
            return
        }

        guard case .captured(_, let hotkey) = state.recorder else {
            state.recorderMessage = "还没录到键盘键"
            return
        }

        let action: Action
        switch state.recorderSendMode {
        case .once:
            action = .hotkey(hotkey)
        case .hold:
            action = .holdKey(hotkey)
        case .doubleTap:
            // 双击只对修饰键有意义（系统听写就是这么触发的）
            guard let modifier = Modifier.named(hotkey.source) else {
                state.recorderMessage = "「双击」只对修饰键有意义（Control / Fn / ⌘ / ⌥ / ⇧）。" +
                                        "\(Keycodes.describe(hotkey)) 请改用「按一下发送」。"
                return
            }
            action = .doubleTapModifier(modifier)
        }

        // 「按住不放」必须绑在长按手势上：短按没有"按住期间"可言
        if case .holdKey = action, state.recorderGesture != .hold {
            state.recorderGesture = .hold
            state.recorderMessage = "「按住不放」已自动改绑到【长按】手势 —— 短按没有按住期间可言。"
        }
        commitBinding(button: button, action: action)
    }

    /// 把动作写进配置的公共出口
    private func commitBinding(button: PadButton, action: Action) {
        var binding = store.config.bindings[button] ?? Binding()
        switch state.recorderGesture {
        case .tap: binding.tap = action
        case .hold: binding.hold = action
        case .doubleTap: binding.doubleTap = action
        }

        do {
            let text = try String(contentsOf: ConfigStore.file, encoding: .utf8)
            let updated = try BindingWriter.setBinding(in: text, button: button, binding: binding)
            // 先自己解析一遍确认合法，再落盘
            _ = try ConfigLoader.load(yaml: updated)
            if updated != text {
                let backup = ConfigStore.file.deletingLastPathComponent()
                    .appendingPathComponent("config.before-last-edit.yaml")
                try text.write(to: backup, atomically: true, encoding: .utf8)
                try updated.write(to: ConfigStore.file, atomically: true, encoding: .utf8)
            }

            keyCapture.stop()
            let gesture = state.recorderGesture
            state.recorder = .idle
            let prefix = state.recorderMessage?.hasPrefix("「按住不放」") == true
                ? (state.recorderMessage ?? "") + " " : ""
            state.recorderMessage = prefix + "已保存：\(button.displayName) \(gesture.label) → \(ActionDescription.text(action))"
            Log.write("录制已保存 \(button.rawValue).\(gesture.rawValue) = \(ActionDescription.text(action))")
        } catch {
            state.recorderMessage = "保存失败：\(error)"
            Log.write("录制保存失败: \(error)")
        }
    }

    // MARK: - 执行 Router 的产出

    private func execute(_ output: RouterOutput) {
        switch output {
        case .perform(let action):
            actuator.perform(action)
        case .showRadial(_, let items, let currentIndex):
            // 弹出前实时算一遍哪些目标已经失效，直接标在菜单上
            overlay.showRadial(items: items, currentIndex: currentIndex,
                               stale: actuator.staleIndices(in: items))
        case .radialSelection(let index):
            overlay.updateRadialSelection(index)
        case .hideRadial:
            overlay.hideRadial()
        case .toast(let text):
            overlay.showToast(text, kind: .success)
        }
    }
}
