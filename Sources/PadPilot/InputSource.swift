import Foundation
import GameController
import PadPilotCore

/// 贴着 GameController.framework 的一层。
/// 职责：把原始手柄输入归一化成语义事件。死区、去抖、长按/双击判定全在这里做完，
/// Router 拿到的已经是干净的语义流。
final class InputSource {

    var onEvent: ((PadEvent) -> Void)?
    var onConnectionChange: ((Bool, String?) -> Void)?

    /// 哪些键绑了 doubleTap。只有这些键才付「延迟单击等第二下」的代价。
    var doubleTapButtons: Set<PadButton> = []
    var config: InputConfig = InputConfig()

    private var holdTimers: [PadButton: Timer] = [:]
    private var holdFired: Set<PadButton> = []
    private var pendingTapTimers: [PadButton: Timer] = [:]
    private var stickActive: [Stick: Bool] = [:]
    private var pollTimer: Timer?
    /// 已挂载的手柄。持强引用是为了能在断开时【清掉它的 handler】——
    /// 残留的 GCController 对象仍可能继续投递事件，
    /// 结果就是每个按键被处理两次（方向键走两格、雷达菜单状态错乱）。
    private var hooked: [ObjectIdentifier: GCController] = [:]

    // MARK: - 启动

    func start() {
        // ★ 没有这一行，后台 app 一个手柄事件都收不到，而且不会有任何报错。
        //   探针实测：不设置 → 后台 0 事件；设置 → 后台 111 事件。
        GCController.shouldMonitorBackgroundEvents = true

        NotificationCenter.default.addObserver(
            forName: .GCControllerDidConnect, object: nil, queue: .main
        ) { [weak self] note in
            // macOS 15.4 曾有回归 bug 让这个开关被重置，防御性重设，成本为零
            GCController.shouldMonitorBackgroundEvents = true
            guard let controller = note.object as? GCController else { return }
            self?.rehookAll()
            self?.onConnectionChange?(true, controller.vendorName)
        }

        NotificationCenter.default.addObserver(
            forName: .GCControllerDidDisconnect, object: nil, queue: .main
        ) { [weak self] note in
            self?.rehookAll()
            self?.cancelAllTimers()
            self?.onConnectionChange?(false, nil)
        }

        rehookAll()
        if let controller = GCController.controllers().first {
            onConnectionChange?(true, controller.vendorName)
        }
        GCController.startWirelessControllerDiscovery(completionHandler: {})
        startPolling()
    }

    var isConnected: Bool { !GCController.controllers().isEmpty }

    // MARK: - 挂载

    /// 按当前真实的手柄列表重建挂载：不在列表里的一律解绑。
    /// 只做「加」不做「减」的话，断开重连会留下会重复投递事件的僵尸对象。
    private func rehookAll() {
        let current = GCController.controllers()
        let currentIds = Set(current.map(ObjectIdentifier.init))
        for (id, controller) in hooked where !currentIds.contains(id) {
            unhook(controller)
            hooked[id] = nil
        }
        for controller in current { hook(controller) }
        if hooked.count > 1 {
            Log.write("警告：同时挂载了 \(hooked.count) 个手柄对象，事件可能重复")
        }
    }

    private func unhook(_ controller: GCController) {
        guard let pad = controller.extendedGamepad else { return }
        for input in [pad.buttonA, pad.buttonB, pad.buttonX, pad.buttonY,
                      pad.leftShoulder, pad.rightShoulder, pad.leftTrigger, pad.rightTrigger,
                      pad.dpad.up, pad.dpad.down, pad.dpad.left, pad.dpad.right] {
            input.pressedChangedHandler = nil
        }
        pad.leftThumbstickButton?.pressedChangedHandler = nil
        pad.rightThumbstickButton?.pressedChangedHandler = nil
        pad.buttonOptions?.pressedChangedHandler = nil
        pad.buttonMenu.pressedChangedHandler = nil
        pad.leftThumbstick.valueChangedHandler = nil
        pad.rightThumbstick.valueChangedHandler = nil
    }

    /// 手柄有没有陀螺仪/加速度计，只能问 GCMotion —— 硬件规格表不算数，
    /// 同一个手柄在不同档位（X / S 档）暴露的能力可能完全不同。
    /// 一次性打进日志，省得以后再猜。
    private func logMotionCapability(_ controller: GCController) {
        guard let motion = controller.motion else {
            Log.write("运动传感器: 无（\(controller.vendorName ?? "?") 这个档位不提供 GCMotion）")
            return
        }
        Log.write("运动传感器: 有 —— 姿态=\(motion.hasAttitude) 旋转速率=\(motion.hasRotationRate)"
                  + " 重力与用户加速度=\(motion.hasGravityAndUserAcceleration)"
                  + " 传感器可开关=\(motion.sensorsRequireManualActivation)")
    }

    private func hook(_ controller: GCController) {
        let id = ObjectIdentifier(controller)
        guard hooked[id] == nil else { return }
        hooked[id] = controller

        // 所有回调走主线程，Timer 才能正常调度
        controller.handlerQueue = .main
        guard let pad = controller.extendedGamepad else { return }

        logMotionCapability(controller)

        // 用类型化访问器而不是解析 localizedName —— 后者随系统语言变化
        bind(pad.buttonA, to: .a)
        bind(pad.buttonB, to: .b)
        bind(pad.buttonX, to: .x)
        bind(pad.buttonY, to: .y)
        bind(pad.leftShoulder, to: .l1)
        bind(pad.rightShoulder, to: .r1)
        bind(pad.leftTrigger, to: .l2)
        bind(pad.rightTrigger, to: .r2)
        if let l3 = pad.leftThumbstickButton  { bind(l3, to: .l3) }
        if let r3 = pad.rightThumbstickButton { bind(r3, to: .r3) }
        bind(pad.buttonMenu, to: .menu)
        if let o = pad.buttonOptions { bind(o, to: .options) }

        bind(pad.dpad.up, to: .dpadUp)
        bind(pad.dpad.down, to: .dpadDown)
        bind(pad.dpad.left, to: .dpadLeft)
        bind(pad.dpad.right, to: .dpadRight)

        // 摇杆【不用】valueChangedHandler ——
        // 它只在数值变化时触发，推住不动就不再有事件，光标会停住、滚动会一顿一顿。
        // 连续输入必须定频轮询，见 startPolling()。
        pad.leftThumbstick.valueChangedHandler = nil
        pad.rightThumbstick.valueChangedHandler = nil
    }

    private func bind(_ input: GCControllerButtonInput, to button: PadButton) {
        input.pressedChangedHandler = { [weak self] _, _, pressed in
            self?.handleButton(button, pressed: pressed)
        }
    }

    // MARK: - 按键时序

    private func handleButton(_ button: PadButton, pressed: Bool) {
        if pressed {
            // 手柄在按住期间【不发任何重复事件】（实测按住 1142ms 只有 2 个事件），
            // 所以长按只能靠定时器判定，不能等下一个事件。
            holdFired.remove(button)
            holdTimers[button]?.invalidate()
            holdTimers[button] = Timer.scheduledTimer(
                withTimeInterval: Double(config.holdMs) / 1000.0, repeats: false
            ) { [weak self] _ in
                guard let self else { return }
                self.holdFired.insert(button)
                self.emit(.holdBegan(button))
            }
        } else {
            holdTimers[button]?.invalidate()
            holdTimers[button] = nil

            if holdFired.remove(button) != nil {
                emit(.holdEnded(button))
                return
            }
            // 走短按分支
            guard doubleTapButtons.contains(button) else {
                emit(.tap(button))          // 没绑双击 → 零延迟
                return
            }
            if let pending = pendingTapTimers[button] {
                pending.invalidate()
                pendingTapTimers[button] = nil
                emit(.doubleTapDetected(button))
            } else {
                pendingTapTimers[button] = Timer.scheduledTimer(
                    withTimeInterval: Double(config.doubleTapMs) / 1000.0, repeats: false
                ) { [weak self] _ in
                    self?.pendingTapTimers[button] = nil
                    self?.emit(.tap(button))
                }
            }
        }
    }

    // MARK: - 摇杆（定频轮询）

    /// 120Hz 读一次两根摇杆的当前值。
    /// 事件驱动对连续输入是错的：推住不动 = 没有事件 = 光标停住。
    private func startPolling() {
        pollTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            self?.pollSticks()
        }
        // common modes：菜单跟踪、窗口拖动期间也要继续跑
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func pollSticks() {
        guard let pad = hooked.values.first?.extendedGamepad else { return }
        handleStick(.left,
                    x: Double(pad.leftThumbstick.xAxis.value),
                    y: Double(pad.leftThumbstick.yAxis.value))
        handleStick(.right,
                    x: Double(pad.rightThumbstick.xAxis.value),
                    y: Double(pad.rightThumbstick.yAxis.value))
    }

    // MARK: - 摇杆

    private func handleStick(_ stick: Stick, x: Double, y: Double) {
        let magnitude = (x * x + y * y).squareRoot()
        if magnitude >= config.deadzone {
            stickActive[stick] = true
            emit(.stickMoved(stick, x: x, y: y))
        } else if stickActive[stick] == true {
            stickActive[stick] = false
            emit(.stickCentered(stick))
        }
    }

    // MARK: -

    private func emit(_ event: PadEvent) {
        if Thread.isMainThread { onEvent?(event) }
        else { DispatchQueue.main.async { [weak self] in self?.onEvent?(event) } }
    }

    deinit { pollTimer?.invalidate() }

    private func cancelAllTimers() {
        holdTimers.values.forEach { $0.invalidate() }
        pendingTapTimers.values.forEach { $0.invalidate() }
        holdTimers.removeAll()
        pendingTapTimers.removeAll()
        holdFired.removeAll()
        stickActive.removeAll()
    }
}
