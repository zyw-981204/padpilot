import AppKit
import SwiftUI
import PadPilotCore

/// 控制面板窗口。
/// 这是个 LSUIElement app，平时没有窗口也不进 Dock；
/// 打开面板时需要临时把自己激活到前台 —— 这是用户主动发起的，不影响手柄链路。
final class ControlPanelController: NSObject, NSWindowDelegate {

    private var window: NSWindow?
    private let state: AppState
    private let makeView: () -> ControlPanelView

    init(state: AppState, makeView: @escaping () -> ControlPanelView) {
        self.state = state
        self.makeView = makeView
        super.init()
    }

    /// 面板是否正处于聚焦状态。
    /// 聚焦时手柄只点亮指示、不执行动作，否则一按键就把焦点切走，没法测。
    var isFocused: Bool {
        guard let window else { return false }
        return window.isKeyWindow || window.attachedSheet?.isKeyWindow == true
    }
    var hasAttachedSheet: Bool { window?.attachedSheet != nil }

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: makeView())
            let w = NSWindow(contentViewController: hosting)
            w.title = "PadPilot"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.setContentSize(NSSize(width: 720, height: 640))
            w.center()
            w.isReleasedWhenClosed = false
            w.delegate = self
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // 面板关掉后退回后台，别继续占着前台
        NSApp.setActivationPolicy(.accessory)
    }
}
