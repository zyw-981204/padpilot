import AppKit
import SwiftUI
import PadPilotCore

/// 浮层管理。
///
/// 【硬不变量】这些窗口永远不能成为 key window。
/// 松开按键的瞬间要「激活目标窗口 + 发快捷键」，若浮层持有焦点，
/// 快捷键就发给浮层了，整条链路是坏的。
/// `.nonactivatingPanel` + `becomesKeyOnlyIfNeeded` + 不可获得 key 状态，三重保证。
final class OverlayController {

    private var radialPanel: NSPanel?
    private var toastPanel: NSPanel?
    private var toastDismissWork: DispatchWorkItem?

    private let model = RadialModel()

    // MARK: - 雷达菜单

    func showRadial(items: [MenuItem], currentIndex: Int? = nil, stale: Set<Int> = []) {
        model.items = items
        model.selection = nil
        model.currentIndex = currentIndex
        model.staleIndices = stale
        let panel: NSPanel
        if let existing = radialPanel {
            panel = existing
        } else {
            panel = makePanel(size: NSSize(width: 680, height: 680))
            // 视图只建一次，之后靠 model 驱动更新，避免每次选中变化都重建
            let view = NSHostingView(rootView: RadialMenuView(model: model))
            view.frame = NSRect(origin: .zero, size: panel.frame.size)
            panel.contentView = view
            radialPanel = panel
        }
        center(panel)
        panel.orderFrontRegardless()
    }

    func updateRadialSelection(_ index: Int?) {
        guard radialPanel != nil else { return }
        model.selection = index
    }

    func hideRadial() {
        radialPanel?.orderOut(nil)
        model.items = []
        model.selection = nil
    }

    // MARK: - Toast

    /// 默认时长由配置决定（osd.toastMs）；个别场景可以显式覆盖
    var defaultToastDuration: TimeInterval = 1.8

    func showToast(_ text: String, kind: ToastView.Kind = .success, duration: TimeInterval? = nil) {
        let duration = duration ?? defaultToastDuration
        // 面板缩到刚好包住文字 —— 固定宽度会让短名字也撑满一条，很难看。
        // 阴影要留出边距，否则会被面板边缘裁掉。
        let content = ToastView.fittingSize(for: text)
        let margin: CGFloat = 40
        let size = NSSize(width: content.width + margin * 2, height: content.height + margin * 2)

        let panel = toastPanel ?? makePanel(size: size)
        toastPanel = panel
        panel.setContentSize(size)
        let view = NSHostingView(rootView: ToastView(text: text, kind: kind))
        view.frame = NSRect(origin: .zero, size: size)
        panel.contentView = view
        positionToast(panel)
        panel.alphaValue = 1
        panel.orderFrontRegardless()

        toastDismissWork?.cancel()
        let work = DispatchWorkItem { [weak panel] in
            guard let panel else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.26
                panel.animator().alphaValue = 0
            } completionHandler: {
                panel.orderOut(nil)
            }
        }
        toastDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    // MARK: - 面板构造

    private func makePanel(size: NSSize) -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .screenSaver
        panel.ignoresMouseEvents = true            // 不吃鼠标，底下的 app 照常可点
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        return panel
    }

    private func center(_ panel: NSPanel) {
        guard let screen = NSScreen.main else { return }
        let frame = screen.frame
        panel.setFrameOrigin(NSPoint(
            x: frame.midX - panel.frame.width / 2,
            y: frame.midY - panel.frame.height / 2))
    }

    private func positionToast(_ panel: NSPanel) {
        guard let screen = NSScreen.main else { return }
        let frame = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(
            x: frame.midX - panel.frame.width / 2,
            y: frame.minY + frame.height * 0.16))
    }
}
